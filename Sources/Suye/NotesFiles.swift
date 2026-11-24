import Foundation

struct NoteFile: Equatable, Identifiable {
    let url: URL
    let relativePath: String
    let modified: Date
    var id: URL { url }
    var name: String { url.deletingPathExtension().lastPathComponent }
}

enum NotesFileError: Error, Equatable {
    case noMarkdown, invalidFolder, overlappingFolders, notText, changedOnDisk
}

struct NoteFileContents {
    let data: Data
    let text: String
    let newline: String
    let hasBOM: Bool

    init(_ data: Data) throws {
        let bom = Data([0xEF, 0xBB, 0xBF])
        hasBOM = data.starts(with: bom)
        guard let value = String(data: hasBOM ? Data(data.dropFirst(3)) : data, encoding: .utf8), !value.contains("\0") else {
            throw NotesFileError.notText
        }
        self.data = data
        newline = value.contains("\r\n") ? "\r\n" : value.contains("\r") ? "\r" : "\n"
        text = value.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    func encoding(_ text: String) -> Data {
        var data = hasBOM ? Data([0xEF, 0xBB, 0xBF]) : Data()
        data.append(contentsOf: text.replacingOccurrences(of: "\n", with: newline).utf8)
        return data
    }
}

enum NotesFiles {
    static let markdownExtensions: Set<String> = ["md", "markdown", "mdown", "mkd"]
    private static let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isPackageKey, .contentModificationDateKey]

    static func canonical(_ url: URL) -> URL { url.standardizedFileURL.resolvingSymlinksInPath() }

    static func relative(_ url: URL, in root: URL) -> String? {
        let base = root.standardizedFileURL.pathComponents
        let components = url.standardizedFileURL.pathComponents
        guard components.count > base.count, components.starts(with: base) else { return nil }
        return components.dropFirst(base.count).joined(separator: "/")
    }

    static func directory(_ url: URL) throws -> URL {
        let root = canonical(url)
        let values = try root.resourceValues(forKeys: keys)
        guard values.isDirectory == true, values.isPackage != true else { throw NotesFileError.invalidFolder }
        return root
    }

    private static func walk(_ root: URL, visit: (URL, URLResourceValues) throws -> Void) throws {
        var enumerationError: Error?
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants], errorHandler: { _, error in enumerationError = error; return false }) else {
            throw NotesFileError.invalidFolder
        }
        for case let url as URL in enumerator {
            let values = try url.resourceValues(forKeys: keys)
            // DirectoryEnumerator already avoids following symbolic links, and
            // skips package contents above. Skip their rows without pruning siblings.
            if values.isSymbolicLink == true || values.isPackage == true { continue }
            try visit(url, values)
        }
        if let enumerationError { throw enumerationError }
    }

    static func list(in folder: URL) throws -> [NoteFile] {
        let root = try directory(folder)
        var files: [NoteFile] = []
        try walk(root) { url, values in
            guard values.isRegularFile == true, markdownExtensions.contains(url.pathExtension.lowercased()),
                  let path = relative(url, in: root) else { return }
            files.append(NoteFile(url: url.standardizedFileURL, relativePath: path, modified: values.contentModificationDate ?? .distantPast))
        }
        return files.sorted { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
    }

    static func checkedFile(_ url: URL, in root: URL) throws -> URL {
        let path = url.standardizedFileURL
        let values = try path.resourceValues(forKeys: keys)
        guard path.isFileURL, relative(path, in: root) != nil, canonical(path).path == path.path,
              values.isRegularFile == true, values.isSymbolicLink != true else { throw CocoaError(.fileReadNoPermission) }
        return path
    }

    static func contents(at url: URL, in root: URL) throws -> NoteFileContents {
        try NoteFileContents(Data(contentsOf: checkedFile(url, in: root)))
    }

    static func write(_ text: String, expected: NoteFileContents, to url: URL, in root: URL) throws -> NoteFileContents {
        let target = try checkedFile(url, in: root)
        var coordinationError: NSError?
        var result: Result<NoteFileContents, Error>?
        NSFileCoordinator().coordinate(writingItemAt: target, options: .forReplacing, error: &coordinationError) { coordinated in
            result = Result {
                let file = try checkedFile(coordinated, in: root)
                guard try Data(contentsOf: file) == expected.data else { throw NotesFileError.changedOnDisk }
                let updated = try NoteFileContents(expected.encoding(text))
                try updated.data.write(to: file, options: .atomic)
                return updated
            }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw CocoaError(.fileWriteUnknown) }
        return try result.get()
    }

    static func availableName(_ stem: String, extension suffix: String = "", in folder: URL, reserving: Set<String> = []) throws -> URL {
        let existing = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        let taken = Set(existing.map { $0.precomposedStringWithCanonicalMapping.lowercased() }).union(reserving)
        let cleaned = stem.components(separatedBy: CharacterSet(charactersIn: "/:\0\n\r").union(.controlCharacters)).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        let base = cleaned.isEmpty ? "Note" : String(cleaned.prefix(70))
        var number = 1
        while true {
            let name = base + (number == 1 ? "" : " (\(number))") + (suffix.isEmpty ? "" : "." + suffix)
            if !taken.contains(name.precomposedStringWithCanonicalMapping.lowercased()) { return folder.appendingPathComponent(name) }
            number += 1
        }
    }

    static func create(_ text: String, at url: URL) throws {
        try Data(text.utf8).write(to: url, options: .withoutOverwriting)
    }

    struct ImportResult {
        let folder: URL
        let noteCount: Int
    }

    static func importFolder(_ source: URL, into destination: URL) throws -> ImportResult {
        let source = try directory(source), root = try directory(destination)
        guard source.path != root.path, relative(root, in: source) == nil else { throw NotesFileError.overlappingFolders }
        let manager = FileManager.default
        let stage = root.appendingPathComponent(".suye-import-\(UUID())", isDirectory: true)
        try manager.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: stage) }
        var notes = 0
        try walk(source) { url, values in
            guard let path = relative(url, in: source) else { return }
            let target = stage.appendingPathComponent(path, isDirectory: values.isDirectory == true)
            if values.isDirectory == true {
                try manager.createDirectory(at: target, withIntermediateDirectories: true)
            } else if values.isRegularFile == true {
                try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try manager.copyItem(at: url, to: target)
                if markdownExtensions.contains(url.pathExtension.lowercased()) { notes += 1 }
            }
        }
        guard notes > 0 else { throw NotesFileError.noMarkdown }
        let target = try availableName(source.lastPathComponent, in: root)
        try manager.moveItem(at: stage, to: target)
        return ImportResult(folder: target, noteCount: notes)
    }
}
