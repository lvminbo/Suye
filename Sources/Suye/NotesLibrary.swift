import AppKit
import Combine

struct NotesPreferences: Codable, Equatable {
    enum Density: String, Codable, CaseIterable { case compact, comfortable }
    enum Order: String, Codable, CaseIterable { case name, modified }
    enum Width: String, Codable, CaseIterable { case narrow, normal, wide
        var points: CGFloat { switch self { case .narrow: return 530; case .normal: return 670; case .wide: return 810 } }
    }
    enum Trigger: String, Codable, CaseIterable { case both, backslash, slash
        func allows(_ key: Character) -> Bool { (key == "\\" && self != .slash) || (key == "/" && self != .backslash) }
    }
    var density = Density.compact
    var order = Order.name
    var foldersFirst = true
    var showExtensions = false
    var revealCurrent = true
    var fontSize = 15
    var width = Width.normal
    var trigger = Trigger.both
    var resolvedFontSize: CGFloat { CGFloat(min(max(fontSize, 12), 24)) }
}

final class NotesSession: ObservableObject {
    @Published private(set) var open: [URL] = []
    @Published private(set) var active: URL?
    @Published var showsOutline = true
    var readingPositions: [URL: Int] = [:]

    func select(_ url: URL) {
        if !open.contains(url) { open.append(url) }
        active = url
    }

    func close(_ url: URL) {
        guard let index = open.firstIndex(of: url) else { return }
        let remaining = open.filter { $0 != url }
        open = remaining
        if active == url { active = remaining.isEmpty ? nil : remaining[min(index, remaining.count - 1)] }
    }

    func retain(in folder: URL) {
        open.filter { NotesFiles.relative($0, in: folder) == nil }.forEach(close)
    }

    func select(index: Int) {
        guard !open.isEmpty else { return }
        select(open[min(max(0, index), open.count - 1)])
    }

    func step(backwards: Bool) {
        guard let active, let index = open.firstIndex(of: active), open.count > 1 else { return }
        select(index: (index + (backwards ? open.count - 1 : 1)) % open.count)
    }

    func replace(_ old: URL, with new: URL) {
        open = open.map { $0 == old ? new : $0 }
        if active == old { active = new }
        readingPositions[new] = readingPositions.removeValue(forKey: old)
    }
}

final class NoteDocument: ObservableObject, Identifiable {
    enum SaveStatus: Equatable { case saved, editing, changedOnDisk, failed }
    let id: URL
    @Published fileprivate(set) var text: String
    @Published fileprivate(set) var status = SaveStatus.saved
    fileprivate var disk: NoteFileContents
    fileprivate var recoveryText: String?
    var dirty: Bool { text != disk.text }

    init(url: URL, contents: NoteFileContents) {
        id = url; disk = contents; text = contents.text
    }
}

struct NoteTreeEntry: Identifiable {
    let path: String
    let file: NoteFile?
    var children: [NoteTreeEntry] = []
    var modified: Date = .distantPast
    var id: String { path }
    var name: String { path.split(separator: "/").last.map(String.init) ?? path }
    var isFolder: Bool { file == nil }

    static func build(files: [NoteFile], preferences: NotesPreferences) -> [Self] {
        let groups = Dictionary(grouping: files) { $0.relativePath.components(separatedBy: "/")[0] }
        return children(of: "", files: groups, preferences: preferences)
    }

    private static func children(of prefix: String, files: [String: [NoteFile]], preferences: NotesPreferences) -> [Self] {
        files.map { name, members -> Self in
            let path = prefix + name
            if let file = members.first, file.relativePath == path {
                return Self(path: path, file: file, modified: file.modified)
            }
            let nested = path + "/"
            let groups = Dictionary(grouping: members) { String($0.relativePath.dropFirst(nested.count).prefix { $0 != "/" }) }
            return Self(path: path, file: nil, children: children(of: nested, files: groups, preferences: preferences),
                        modified: members.map(\.modified).max() ?? .distantPast)
        }.sorted { first, second in
            if preferences.foldersFirst && first.isFolder != second.isFolder { return first.isFolder }
            if preferences.order == .modified && first.modified != second.modified { return first.modified > second.modified }
            let left = first.file?.name ?? first.name, right = second.file?.name ?? second.name
            let order = left.localizedStandardCompare(right)
            return order == .orderedSame ? first.path < second.path : order == .orderedAscending
        }
    }
}

final class NotesLibrary: ObservableObject {
    private struct Storage: Codable {
        var bookmark: Data?
        var folderPath: String?
        var foldedByFolder: [String: Set<String>] = [:]
        var migrationNames: [UUID: String] = [:]
        var migrationComplete = false
    }

    @Published private(set) var root: URL
    @Published private(set) var files: [NoteFile] = []
    @Published private(set) var folded: Set<String> = []
    @Published private(set) var busy = false
    @Published private(set) var documents: [URL: NoteDocument] = [:]
    @Published var message: String?
    @Published var notice: String?
    @Published var preferences: NotesPreferences {
        didSet { try? LocalFiles.write(preferences, name: "NotesPreferences.json") }
    }
    let managed: URL
    private var storage: Storage
    private var scanGeneration = 0
    private var pending: [URL: DispatchWorkItem] = [:]
    private let filesQueue = DispatchQueue(label: "app.suye.notes.files", qos: .userInitiated)

    init() {
        managed = NotesFiles.canonical(LocalFiles.directory.appendingPathComponent("Notes", isDirectory: true))
        storage = LocalFiles.read(Storage.self, name: "NotesIndex.json") ?? Storage()
        preferences = LocalFiles.read(NotesPreferences.self, name: "NotesPreferences.json") ?? NotesPreferences()
        var remembered = storage.folderPath.map { URL(fileURLWithPath: $0, isDirectory: true) }
        if let bookmark = storage.bookmark {
            var stale = false
            if let resolved = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &stale) {
                remembered = resolved
            }
        }
        root = remembered.map(NotesFiles.canonical) ?? managed
        folded = storage.foldedByFolder[root.path] ?? []
        do {
            try FileManager.default.createDirectory(at: managed, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try migrateLegacy()
        } catch { report(error) }
        refresh()
    }

    private func persistIndex() throws { try LocalFiles.write(storage, name: "NotesIndex.json") }

    private func migrateLegacy() throws {
        guard !storage.migrationComplete,
              let legacy = LocalFiles.read([StickyNote].self, name: "StickyNotes.json"), !legacy.isEmpty else { return }
        var reserved = Set(storage.migrationNames.values.map { $0.precomposedStringWithCanonicalMapping.lowercased() })
        for note in legacy where storage.migrationNames[note.id] == nil {
            let title = note.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let target = try NotesFiles.availableName(title.isEmpty ? tr("未命名笔记") : title, extension: "md", in: managed, reserving: reserved)
            storage.migrationNames[note.id] = target.lastPathComponent
            reserved.insert(target.lastPathComponent.precomposedStringWithCanonicalMapping.lowercased())
        }
        try persistIndex()
        for note in legacy {
            guard let name = storage.migrationNames[note.id], name == URL(fileURLWithPath: name).lastPathComponent else { continue }
            let target = managed.appendingPathComponent(name)
            guard !FileManager.default.fileExists(atPath: target.path) else { continue }
            let title = note.title.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
            try NotesFiles.create(title.isEmpty ? note.text : "# " + title + "\n\n" + note.text, at: target)
            try? FileManager.default.setAttributes([.modificationDate: note.updated], ofItemAtPath: target.path)
        }
        storage.migrationComplete = true
        try persistIndex()
    }

    func refresh() {
        let folder = root
        scanGeneration &+= 1
        let generation = scanGeneration
        filesQueue.async { [weak self] in
            let result = Result { try NotesFiles.list(in: folder) }
            DispatchQueue.main.async { [weak self] in
                guard let self, generation == self.scanGeneration else { return }
                switch result {
                case .success(let files): self.files = files
                case .failure(let error): self.report(error)
                }
            }
        }
    }

    func chooseFolder(importing: Bool) {
        guard !busy else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
        panel.title = tr(importing ? "导入笔记目录" : "打开本地文件夹")
        panel.prompt = tr(importing ? "导入" : "打开")
        let complete: (NSApplication.ModalResponse) -> Void = { [weak self] result in
            guard result == .OK, let url = panel.url, let self else { return }
            if importing { self.importFolder(url) } else { self.useFolder(url) }
        }
        if let window = NSApp.keyWindow { panel.beginSheetModal(for: window, completionHandler: complete) }
        else { panel.begin(completionHandler: complete) }
    }

    func useFolder(_ url: URL) {
        guard !busy else { return }
        do {
            let target = try NotesFiles.directory(url)
            guard target != root else { refresh(); return }
            guard flush(recover: true) else { return }
            let previous = storage
            storage.folderPath = target == managed ? nil : target.path
            storage.bookmark = target == managed ? nil : try? target.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
            do { try persistIndex() } catch { storage = previous; throw error }
            root = target
            folded = storage.foldedByFolder[target.path] ?? []
            documents = [:]; files = []
            notice = nil
            refresh()
        } catch { report(error) }
    }

    func importFolder(_ url: URL) {
        guard !busy else { return }
        let destination = root
        busy = true
        notice = nil
        filesQueue.async { [weak self] in
            let result = Result { try NotesFiles.importFolder(url, into: destination) }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.busy = false
                switch result {
                case .success(let imported):
                    if let path = NotesFiles.relative(imported.folder, in: destination) { self.setFolded(false, path: path) }
                    self.notice = String(format: tr("已导入 %lld 篇笔记"), Int64(imported.noteCount))
                    self.refresh()
                case .failure(let error): self.report(error)
                }
            }
        }
    }

    func setFolded(_ hidden: Bool, path: String) {
        var next = folded
        if hidden { next.insert(path) } else { next.remove(path) }
        updateFolded(next)
    }

    func reveal(_ url: URL) {
        guard preferences.revealCurrent, let path = NotesFiles.relative(url, in: root) else { return }
        let parts = path.split(separator: "/")
        var next = folded
        next.remove("")
        for count in 1..<max(1, parts.count) { next.remove(parts.prefix(count).joined(separator: "/")) }
        updateFolded(next)
    }

    private func updateFolded(_ next: Set<String>) {
        guard next != folded else { return }
        folded = next
        storage.foldedByFolder[root.path] = next
        try? persistIndex()
    }

    @discardableResult func open(_ url: URL, in session: NotesSession) -> Bool {
        do {
            let target = try NotesFiles.checkedFile(url, in: root)
            if let existing = documents[target] {
                if !existing.dirty { try reload(existing) }
            } else {
                documents[target] = NoteDocument(url: target, contents: try NotesFiles.contents(at: target, in: root))
            }
            reveal(target)
            session.select(target)
            return true
        } catch { report(error); return false }
    }

    func reload(_ document: NoteDocument) throws {
        let contents = try NotesFiles.contents(at: document.id, in: root)
        pending.removeValue(forKey: document.id)?.cancel()
        document.disk = contents; document.text = contents.text; document.status = .saved
    }

    func newNote(in session: NotesSession, folder: URL? = nil) {
        do {
            let destination = try NotesFiles.directory(folder ?? root)
            guard destination == root || NotesFiles.relative(destination, in: root) != nil else { throw NotesFileError.invalidFolder }
            let url = try NotesFiles.availableName(tr("未命名笔记"), extension: "md", in: destination)
            try NotesFiles.create("", at: url)
            open(url, in: session)
            refresh()
        } catch { report(error) }
    }

    func trash(_ url: URL, in session: NotesSession) {
        do {
            let file = try NotesFiles.checkedFile(url, in: root)
            if let document = documents[file] { try save(document) }
            try FileManager.default.trashItem(at: file, resultingItemURL: nil)
            session.close(file)
            documents.removeValue(forKey: file)
            refresh()
        } catch { report(error) }
    }

    func rename(_ url: URL, to name: String, in session: NotesSession) {
        do {
            let source = try NotesFiles.checkedFile(url, in: root)
            let requested = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !requested.isEmpty else { return }
            let suffix = source.pathExtension
            let stem = requested.lowercased().hasSuffix("." + suffix.lowercased()) ? String(requested.dropLast(suffix.count + 1)) : requested
            guard source.deletingPathExtension().lastPathComponent != stem else { return }
            if let document = documents[source] { try save(document) }
            let destination = try NotesFiles.availableName(stem, extension: suffix, in: source.deletingLastPathComponent())
            let contents = try NotesFiles.contents(at: source, in: root)
            try FileManager.default.moveItem(at: source, to: destination)
            if documents[source] != nil {
                documents[destination] = NoteDocument(url: destination, contents: contents)
                session.replace(source, with: destination)
                documents.removeValue(forKey: source)
            }
            refresh()
        } catch { report(error) }
    }

    @discardableResult func update(_ document: NoteDocument, from previous: String, to text: String) -> Bool {
        guard document.text == previous, documents[document.id] === document else { return false }
        guard previous != text else { return true }
        document.text = text
        pending[document.id]?.cancel()
        if document.status != .changedOnDisk { document.status = .editing }
        let job = DispatchWorkItem { [weak self, weak document] in
            guard let self, let document else { return }
            do { try self.save(document) } catch { self.markFailed(document, error: error) }
        }
        pending[document.id] = job
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: job)
        return true
    }

    func registerUndo(_ document: NoteDocument, previous: String, current: String, manager: UndoManager) {
        manager.registerUndo(withTarget: self) { [weak manager, weak document] library in
            guard let manager, let document, library.update(document, from: current, to: previous) else { return }
            library.registerUndo(document, previous: current, current: previous, manager: manager)
        }
    }

    func save(_ document: NoteDocument) throws {
        pending.removeValue(forKey: document.id)?.cancel()
        if document.dirty {
            document.disk = try NotesFiles.write(document.text, expected: document.disk, to: document.id, in: root)
            if let index = files.firstIndex(where: { $0.url == document.id }) {
                files[index] = NoteFile(url: document.id, relativePath: files[index].relativePath, modified: Date())
            }
        }
        document.status = .saved
    }

    func retry(_ document: NoteDocument) {
        do { try save(document) } catch { markFailed(document, error: error) }
    }

    private func markFailed(_ document: NoteDocument, error: Error) {
        document.status = (error as? NotesFileError) == .changedOnDisk ? .changedOnDisk : .failed
    }

    private func recoveryCopy(_ document: NoteDocument, in folder: URL) throws -> URL {
        let name = document.id.deletingPathExtension().lastPathComponent + " " + tr("已恢复")
        let url = try NotesFiles.availableName(name, extension: "md", in: folder)
        try NotesFiles.create(document.text, at: url)
        return url
    }

    func resolveWithCopy(_ document: NoteDocument, in session: NotesSession) {
        do {
            let url = try recoveryCopy(document, in: root)
            document.recoveryText = document.text
            if (try? reload(document)) == nil {
                pending.removeValue(forKey: document.id)?.cancel()
                session.close(document.id)
                documents.removeValue(forKey: document.id)
            }
            open(url, in: session)
            refresh()
        } catch { report(error) }
    }

    func flush(recover: Bool) -> Bool {
        guard !busy else { message = tr("正在导入笔记，请稍候"); return false }
        for document in documents.values where document.dirty {
            do { try save(document) }
            catch {
                markFailed(document, error: error)
                guard recover else { report(error); return false }
                if document.recoveryText == document.text { continue }
                do {
                    let folder = managed.appendingPathComponent(tr("恢复的笔记"), isDirectory: true)
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    _ = try recoveryCopy(document, in: folder)
                    document.recoveryText = document.text
                    notice = tr("草稿已保存到恢复的笔记")
                } catch { report(error); return false }
            }
        }
        return true
    }

    func search(_ query: String) async -> Set<URL> {
        let files = self.files, root = self.root
        let drafts = documents.mapValues(\.text)
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let work = Task.detached(priority: .userInitiated) {
            var matches: Set<URL> = []
            for file in files {
                if Task.isCancelled { break }
                if file.relativePath.localizedStandardContains(query) ||
                    (drafts[file.url] ?? (try? NotesFiles.contents(at: file.url, in: root).text))?.localizedStandardContains(query) == true {
                    matches.insert(file.url)
                }
            }
            return matches
        }
        return await withTaskCancellationHandler(operation: { await work.value }, onCancel: { work.cancel() })
    }

    func report(_ error: Error) {
        switch error as? NotesFileError {
        case .noMarkdown: message = tr("所选目录中没有 Markdown 笔记")
        case .invalidFolder: message = tr("无法打开笔记目录")
        case .overlappingFolders: message = tr("请选择当前笔记目录之外的来源")
        case .notText: message = tr("这篇笔记不是有效的 UTF-8 文本")
        case .changedOnDisk: message = tr("文件已在 Suye 外修改")
        case nil: message = error.localizedDescription
        }
    }
}
