import Foundation

private func require(_ condition: @autoclosure () -> Bool, _ description: String) {
    if !condition() { fatalError(description) }
}

func tr(_ key: String) -> String { key }

@main enum NotesTests {
    static func main() throws {
        try markdown()
        try localFiles()
        try migrationAndDrafts()
        print("Notes: Markdown, import, migration, autosave conflicts, and document selection passed.")
    }

    static func markdown() throws {
        let text = "# 项目 🧪\n\n## Release\n- [x] Tested\n\n| Key | Value |\n| :--- | ---: |\n| `a\\|b` | 1 |\n\n~~~~plantuml\n@startuml\n# not a heading\n@enduml\n~~~~"
        let parsed = NotesMarkdown.parse(text)
        require(parsed.filter { if case .heading = $0.kind { return true }; return false }.count == 2, "Fenced code must be excluded from the outline")
        guard let release = parsed.first(where: { $0.raw == "## Release" }), let changed = NotesMarkdown.replace(release.range, with: "## 发布", in: text) else {
            fatalError("Missing heading range")
        }
        require(changed.hasPrefix("# 项目 🧪\n\n## 发布"), "Ranges must use UTF-16 offsets")
        require(parsed.contains { $0.kind == .list("•", "Tested", true) }, "Task marker")
        guard let block = parsed.first(where: { if case .table = $0.kind { return true }; return false }),
              case .table(var table) = block.kind else { fatalError("Table parsed as text") }
        require(table.rows[1][0] == "`a|b`", "Escaped table pipe")
        table.rows[1][1] = "folder\\path | 值"
        require(NotesMarkdown.parse(table.markdown).first?.kind == .table(table), "Table cells should round-trip after editing")
        require(NotesMarkdown.parse("Title\n=====").first?.kind == .heading(1, "Title"), "Setext outline heading")
        require(NotesMarkdown.parse(NotesMarkdown.fenced(language: "swift", body: "```\n1")).first?.kind == .code("swift", "```\n1"), "Fences should wrap nested backticks")
    }

    static func localFiles() throws {
        let manager = FileManager.default
        let sandbox = NotesFiles.canonical(LocalFiles.directory)
        let source = sandbox.appendingPathComponent("Source", isDirectory: true)
        let folder = sandbox.appendingPathComponent("Destination", isDirectory: true)
        let child = source.appendingPathComponent("Nested", isDirectory: true)
        try manager.createDirectory(at: child, withIntermediateDirectories: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let note = child.appendingPathComponent("Guide.md")
        try Data([0xEF, 0xBB, 0xBF] + Array("# Title\r\n\r\nBody".utf8)).write(to: note)
        try Data([1, 2, 3]).write(to: child.appendingPathComponent("image.png"))
        try manager.createSymbolicLink(at: source.appendingPathComponent("Alias.md"), withDestinationURL: note)
        let first = try NotesFiles.importFolder(source, into: folder)
        let again = try NotesFiles.importFolder(source, into: folder)
        require(first.noteCount == 1 && again.folder.lastPathComponent == "Source (2)", "Same-name import must create a separate folder")
        let copied = first.folder.appendingPathComponent("Nested/Guide.md")
        require(manager.fileExists(atPath: first.folder.appendingPathComponent("Nested/image.png").path), "Relative attachment must be copied")
        require(!manager.fileExists(atPath: first.folder.appendingPathComponent("Alias.md").path), "Aliases must not be followed")
        let original = try NotesFiles.contents(at: copied, in: folder)
        let updated = try NotesFiles.write("# Changed\n\nValue", expected: original, to: copied, in: folder)
        require(updated.hasBOM && updated.newline == "\r\n", "Preserve UTF-8 BOM and CRLF")
        do {
            _ = try NotesFiles.write("Overwrite", expected: original, to: copied, in: folder)
            fatalError("Stale save overwrote disk content")
        } catch NotesFileError.changedOnDisk {}
        let originalSource = try NotesFiles.contents(at: note, in: source)
        require(originalSource.text == "# Title\n\nBody", "Leave import source intact")
    }

    static func migrationAndDrafts() throws {
        try LocalFiles.write([StickyNote(title: "旧笔记", text: "原始内容"), StickyNote(title: "旧笔记", text: "另一个正文")], name: "StickyNotes.json")
        let library = NotesLibrary()
        let files = try NotesFiles.list(in: library.managed)
        require(Set(files.map(\.name)) == ["旧笔记", "旧笔记 (2)"], "Legacy notes must both be migrated")
        let restored = NotesLibrary()
        let reopened = try NotesFiles.list(in: restored.managed)
        require(reopened.map(\.url) == files.map(\.url), "Migration should be idempotent")
        let session = NotesSession()
        library.setFolded(true, path: "")
        require(library.open(files[0].url, in: session) && library.open(files[1].url, in: session), "Open migrated notes")
        require(!library.folded.contains(""), "Reveal an opened note through a collapsed root")
        session.step(backwards: false)
        require(session.active == files[0].url, "Switch opened notes")
        guard let document = library.documents[files[0].url] else { fatalError("Document must exist") }
        require(library.update(document, from: document.text, to: "# 草稿"), "Update document")
        try Data("# External".utf8).write(to: document.id, options: .atomic)
        require(library.flush(recover: true), "Retain a draft when its original is changed")
        let disk = try NotesFiles.contents(at: document.id, in: library.managed)
        require(disk.text == "# External" && document.status == .changedOnDisk, "Do not overwrite external edits")
        let recovery = try NotesFiles.list(in: library.managed).filter { $0.relativePath.hasPrefix("恢复的笔记/") }
        require(recovery.count == 1, "Write a recovery copy")
        require(library.flush(recover: true), "Repeated quit attempt")
        let repeated = try NotesFiles.list(in: library.managed).filter { $0.relativePath.hasPrefix("恢复的笔记/") }
        require(repeated == recovery, "Don't create repeated copies of one draft")
    }
}
