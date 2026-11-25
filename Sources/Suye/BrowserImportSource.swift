import Foundation

enum BrowserImportSource: String, CaseIterable, Identifiable {
    case chrome, safari, arc, edge, firefox, zen, brave, chromium
    var id: String { rawValue }
    var title: String { [.chrome: "Google Chrome", .safari: "Safari", .arc: "Arc", .edge: "Microsoft Edge", .firefox: "Firefox", .zen: "Zen", .brave: "Brave", .chromium: "Chromium"][self]! }
    var bundleIDs: [String] {
        switch self {
        case .chrome: return ["com.google.Chrome"]
        case .safari: return ["com.apple.Safari"]
        case .arc: return ["company.thebrowser.Browser"]
        case .edge: return ["com.microsoft.edgemac"]
        case .firefox: return ["org.mozilla.firefox"]
        case .zen: return ["app.zen-browser.zen", "org.mozilla.zen", "app.zen-browser.zen-browser"]
        case .brave: return ["com.brave.Browser"]
        case .chromium: return ["org.chromium.Chromium"]
        }
    }
    var isPlaces: Bool { self == .firefox || self == .zen }
    func roots(home: URL) -> [URL] {
        let paths: [String]
        switch self {
        case .chrome: paths = ["Chrome", "Chrome Beta", "Chrome Dev", "Chrome Canary", "Chrome for Testing"].map { "Library/Application Support/Google/" + $0 }
        case .safari: paths = ["Library/Safari", "Library/Containers/com.apple.Safari/Data/Library/Safari"]
        case .arc: paths = ["Library/Application Support/Arc/User Data", "Library/Application Support/Arc"]
        case .edge: paths = ["Library/Application Support/Microsoft Edge"]
        case .firefox: paths = ["Library/Application Support/Firefox", "Library/Group Containers/43AQ936H96.org.mozilla.firefox.browserprofiles/Library/Application Support"]
        case .zen: paths = ["Library/Application Support/zen", "Library/Application Support/Zen"]
        case .brave: paths = ["Library/Application Support/BraveSoftware/Brave-Browser"]
        case .chromium: paths = ["Library/Application Support/Chromium"]
        }
        return paths.map { home.appendingPathComponent($0, isDirectory: true) }
    }
}
enum BrowserImportKind: String, CaseIterable, Hashable {
    case bookmarks, history
    var title: String { self == .bookmarks ? "书签" : "访问历史记录" }
}
struct BrowserImportProfile: Identifiable, Equatable {
    var source: BrowserImportSource
    var directory: URL
    var name: String
    var availableKinds: Set<BrowserImportKind> = []
    var isArcSidebar = false
    var id: String { directory.standardizedFileURL.path }
    func file(for kind: BrowserImportKind) -> URL {
        let name: String
        if isArcSidebar && kind == .bookmarks { name = "StorableSidebar.json" }
        else if source.isPlaces { name = "places.sqlite" }
        else if source == .safari { name = kind == .bookmarks ? "Bookmarks.plist" : "History.db" }
        else { name = kind == .bookmarks ? "Bookmarks" : "History" }
        return directory.appendingPathComponent(name)
    }
    var usesChromiumBookmarks: Bool { !source.isPlaces && source != .safari && !isArcSidebar }
    func files(for kind: BrowserImportKind) -> [URL] {
        if kind == .bookmarks && usesChromiumBookmarks {
            return ["Bookmarks", "AccountBookmarks"].map { directory.appendingPathComponent($0) }
        }
        return [file(for: kind)]
    }
    var protectedBookmarkFiles: [URL] {
        guard usesChromiumBookmarks else { return [] }
        return ["EncryptedBookmarks2", "EncryptedAccountBookmarks2", "EncryptedBookmarks", "EncryptedAccountBookmarks"].map { directory.appendingPathComponent($0) }
    }
}

enum BrowserImportEnvironment {
    // Fixture roots are accepted only by the separate QA app, never a release.
    static var fixtureHome: URL? {
        guard Bundle.main.bundleIdentifier?.hasSuffix(".qa") == true,
              let value = CommandLine.arguments.first(where: { $0.hasPrefix("--import-home=") }) else { return nil }
        return URL(fileURLWithPath: String(value.dropFirst(14)), isDirectory: true)
    }
    static var home: URL { fixtureHome ?? FileManager.default.homeDirectoryForCurrentUser }
}

struct BrowserProfileDiscovery {
    private(set) var profiles: [BrowserImportProfile] = []
    private(set) var accessDenied = false

    // Called only after the user chooses a source, on a background queue.
    static func discover(_ source: BrowserImportSource, home: URL) -> Self {
        var discovery = Self()
        var seen = Set<String>()
        for root in source.roots(home: home) {
            let profiles = discovery.scan(source, in: root)
            discovery.profiles += profiles.filter { seen.insert($0.id).inserted }
        }
        if let index = discovery.profiles.firstIndex(where: \.isArcSidebar), index != 0 {
            let sidebar = discovery.profiles.remove(at: index)
            discovery.profiles.insert(sidebar, at: 0)
        }
        return discovery
    }

    private mutating func read<T>(_ operation: () throws -> T) -> T? {
        do { return try operation() }
        catch {
            if Self.isAccessDenied(error as NSError) { accessDenied = true }
            return nil
        }
    }

    private static func isAccessDenied(_ error: NSError) -> Bool {
        if error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoPermissionError { return true }
        if error.domain == NSPOSIXErrorDomain && [Int(EACCES), Int(EPERM)].contains(error.code) { return true }
        return (error.userInfo[NSUnderlyingErrorKey] as? NSError).map(isAccessDenied) ?? false
    }

    private mutating func probe(_ profile: BrowserImportProfile) -> BrowserImportProfile? {
        var profile = profile
        let kinds = profile.isArcSidebar ? [.bookmarks] : BrowserImportKind.allCases
        for kind in kinds {
            let candidates = profile.files(for: kind) + (kind == .bookmarks ? profile.protectedBookmarkFiles : [])
            for file in candidates {
                // Opening without reading distinguishes macOS privacy denials from missing files.
                let readable = read {
                    guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { return false }
                    let handle = try FileHandle(forReadingFrom: file)
                    try handle.close()
                    return true
                }
                if readable == true { profile.availableKinds.insert(kind) }
            }
        }
        return profile.availableKinds.isEmpty ? nil : profile
    }

    private mutating func scan(_ source: BrowserImportSource, in root: URL) -> [BrowserImportProfile] {
        let manager = FileManager.default
        if source == .arc && root.lastPathComponent == "Arc" {
            let sidebar = BrowserImportProfile(source: source, directory: root, name: "Arc 侧栏", isArcSidebar: true)
            return probe(sidebar).map { [$0] } ?? []
        }
        if source == .safari {
            let profile = BrowserImportProfile(source: source, directory: root, name: "默认个人资料")
            return probe(profile).map { [$0] } ?? []
        }
        guard let entries = read({ try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) }) else { return [] }
        var names: [String: String] = [:]
        var candidates: [URL] = [root]
        if source.isPlaces {
            // profiles.ini may name custom or externally located profiles.
            if let text = read({ try String(contentsOf: root.appendingPathComponent("profiles.ini"), encoding: .utf8) }), text.utf8.count < 1_000_000 {
                var section: [String: String] = [:]
                func appendSection() {
                    guard let path = section["Path"], !path.isEmpty else { return }
                    let url = section["IsRelative"] == "0" ? URL(fileURLWithPath: path, isDirectory: true) : root.appendingPathComponent(path, isDirectory: true)
                    candidates.append(url); names[url.standardizedFileURL.path] = section["Name"] ?? url.lastPathComponent
                }
                for line in text.components(separatedBy: .newlines) {
                    let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    if value.hasPrefix("[") { appendSection(); section = [:] }
                    else if let split = value.firstIndex(of: "=") { section[String(value[..<split])] = String(value[value.index(after: split)...]) }
                }
                appendSection()
            }
            let parent = root.appendingPathComponent("Profiles", isDirectory: true)
            candidates += (read { try manager.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) } ?? []).prefix(128)
            candidates += entries.prefix(128)
        } else {
            let localState = root.appendingPathComponent("Local State")
            if let values = read({ try localState.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]) }),
               values.isRegularFile == true, let size = values.fileSize, size < 5_000_000,
               let data = read({ try Data(contentsOf: localState) }), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let profile = json["profile"] as? [String: Any], let cache = profile["info_cache"] as? [String: [String: Any]] {
                for (folder, info) in cache.prefix(128) where !folder.contains("/") && folder != ".." && !folder.hasPrefix(".") {
                    let path = root.appendingPathComponent(folder, isDirectory: true)
                    candidates.append(path); names[path.standardizedFileURL.path] = info["name"] as? String ?? folder
                }
            }
            candidates += entries.filter { $0.lastPathComponent == "Default" || $0.lastPathComponent.hasPrefix("Profile ") }.prefix(128)
        }
        var seen = Set<String>()
        return candidates.filter { seen.insert($0.standardizedFileURL.path).inserted }.compactMap { folder in
            var name = names[folder.standardizedFileURL.path] ?? folder.lastPathComponent
            if source == .chrome && root.lastPathComponent != "Chrome" { name += " · " + root.lastPathComponent }
            return probe(BrowserImportProfile(source: source, directory: folder, name: name))
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

enum BrowserImportFailure: Error, LocalizedError {
    case changed, tooLarge, missing, unreadable, protectedBookmarks
    var errorDescription: String? {
        switch self {
        case .changed: return "源资料正在变化，请退出源浏览器后重试。"
        case .tooLarge: return "资料文件过大，请改用导出文件分批导入。"
        case .missing: return "未找到这项资料，或 macOS 尚未允许访问。"
        case .unreadable: return "无法读取这项资料，请检查授权或使用文件导入。"
        case .protectedBookmarks: return "Chrome 的书签受保护，无法直接读取。请在 Chrome 的书签管理器中导出 HTML，再从文件导入。"
        }
    }
}

enum BrowserImportSnapshot {
    private struct Stamp: Equatable { var size: UInt64; var modified: Date; var inode: UInt64 }
    // Never open a live source database with SQLite: even a read-only SQLite
    // connection can create or change -shm files. Operate on a private copy.
    static func withFile<T>(_ file: URL, read: (URL) throws -> T) throws -> T {
        try withFiles([file]) { try read($0[0]) }
    }
    static func withFiles<T>(_ files: [URL], read: ([URL]) throws -> T) throws -> T {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appendingPathComponent("suye-import-" + UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: folder) }
        let candidates = files.flatMap { file in [file, URL(fileURLWithPath: file.path + "-wal"), URL(fileURLWithPath: file.path + "-journal")] }
        func stamps() throws -> [String: Stamp] {
            var result: [String: Stamp] = [:]
            for source in candidates where manager.fileExists(atPath: source.path) {
                let attributes = try manager.attributesOfItem(atPath: source.path)
                guard attributes[.type] as? FileAttributeType == .typeRegular,
                      let size = (attributes[.size] as? NSNumber)?.uint64Value,
                      let modified = attributes[.modificationDate] as? Date,
                      let inode = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value else { throw BrowserImportFailure.unreadable }
                guard size <= 512 * 1024 * 1024 else { throw BrowserImportFailure.tooLarge }
                result[source.path] = Stamp(size: size, modified: modified, inode: inode)
            }
            guard files.allSatisfy({ result[$0.path] != nil }) else { throw BrowserImportFailure.missing }
            return result
        }
        let before = try stamps()
        for source in candidates where before[source.path] != nil {
            let destination = folder.appendingPathComponent(source.lastPathComponent)
            try manager.copyItem(at: source, to: destination)
            try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
        }
        guard try stamps() == before else { throw BrowserImportFailure.changed }
        return try read(files.map { folder.appendingPathComponent($0.lastPathComponent) })
    }
}

struct BrowserImportCounts {
    var bookmarks: Int
    var history: Int
    var total: Int { bookmarks + history }
}
enum ArcSidebarRole: String, CaseIterable {
    case favorite, pinned, open

    var label: String {
        switch self {
        case .favorite: return "常驻方块"
        case .pinned: return "固定区"
        case .open: return "普通标签"
        }
    }
}

struct ArcSidebarLink {
    let role: ArcSidebarRole
    let url: String
    let title: String
    var folderPath: [String] = []

    var destinationPath: [String] {
        let path = folderPath.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let depth = FavoriteFolder.maximumDepth
        guard path.count > depth else { return path }
        return Array(path.prefix(depth - 1)) + [path.dropFirst(depth - 1).joined(separator: " › ")]
    }
}
enum BrowserImportMerge {
    static func merge(bookmarks: [Bookmark], history: [HistoryEntry], incomingBookmarks: [Bookmark], incomingHistory: [HistoryEntry]) -> (bookmarks: [Bookmark], history: [HistoryEntry], added: BrowserImportCounts) {
        var mergedBookmarks = bookmarks, mergedHistory = history
        var bookmarkKeys = Set(bookmarks.map { $0.folder + "\u{0}" + $0.url })
        for row in incomingBookmarks where bookmarkKeys.insert(row.folder + "\u{0}" + row.url).inserted { mergedBookmarks.append(row) }
        func key(_ row: HistoryEntry) -> String { row.url + "\u{0}" + String(Int64(row.date.timeIntervalSince1970 * 1000)) }
        var historyKeys = Set(history.filter { $0.date.timeIntervalSince1970.isFinite && abs($0.date.timeIntervalSince1970) < 1e12 }.map(key))
        for row in incomingHistory where row.date.timeIntervalSince1970.isFinite && abs(row.date.timeIntervalSince1970) < 1e12 {
            if historyKeys.insert(key(row)).inserted { mergedHistory.append(row) }
        }
        if !incomingHistory.isEmpty { mergedHistory.sort { $0.date > $1.date } }
        return (mergedBookmarks, mergedHistory, BrowserImportCounts(bookmarks: mergedBookmarks.count - bookmarks.count, history: mergedHistory.count - history.count))
    }
}
