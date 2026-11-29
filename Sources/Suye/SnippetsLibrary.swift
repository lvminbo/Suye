import Combine
import Foundation

enum SnippetKind: String, Codable, CaseIterable, Identifiable {
    case text, link, table

    var id: Self { self }
    var titleKey: String {
        switch self {
        case .text: return "文本"
        case .link: return "链接"
        case .table: return "表格"
        }
    }
    var symbol: String {
        switch self {
        case .text: return "text.alignleft"
        case .link: return "link"
        case .table: return "tablecells"
        }
    }
}

struct SnippetTable: Codable, Equatable {
    let headings: [String]
    let rows: [[String]]

    init?(paste source: String, permitsQuotedColumn: Bool = false) {
        let text = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let allowsTSV = text.contains("\t") || (permitsQuotedColumn && text.hasPrefix("\"") && text.hasSuffix("\""))
        guard let grid = Self.parseMarkdown(text) ?? (allowsTSV ? Self.parseTSV(text) : nil) else { return nil }
        self.init(grid: grid)
    }

    init?(clipboardHTML data: Data) {
        guard data.count <= 4 * 1024 * 1024,
              let html = String(data: data, encoding: .utf8),
              let document = try? XMLDocument(xmlString: html, options: [.documentTidyHTML, .nodeLoadExternalEntitiesNever]),
              let table = try? document.nodes(forXPath: "(//table)[1]").first,
              let sourceRows = try? table.nodes(forXPath: "./tr | ./thead/tr | ./tbody/tr | ./tfoot/tr"),
              sourceRows.count <= 1000 else { return nil }
        var grid = Array(repeating: [Int: String](), count: sourceRows.count)
        for (row, source) in sourceRows.enumerated() {
            guard let cells = try? source.nodes(forXPath: "./th | ./td") else { return nil }
            var column = 0
            for case let cell as XMLElement in cells {
                while grid[row][column] != nil { column += 1 }
                let width = Int(cell.attribute(forName: "colspan")?.stringValue ?? "") ?? 1
                let height = Int(cell.attribute(forName: "rowspan")?.stringValue ?? "") ?? 1
                guard width > 0, width <= 128 - column, height > 0, height <= grid.count - row else { return nil }
                for r in row..<(row + height) {
                    for c in column..<(column + width) {
                        guard grid[r][c] == nil else { return nil }
                        grid[r][c] = r == row && c == column
                            ? Self.cellText(cell).trimmingCharacters(in: .whitespacesAndNewlines) : ""
                    }
                }
                column += width
            }
        }
        guard let last = grid.lazy.compactMap({ $0.keys.max() }).max() else { return nil }
        self.init(grid: grid.map { row in (0...last).map { row[$0] ?? "" } })
    }

    private init?(grid: [[String]]) {
        guard let first = grid.first, !first.isEmpty,
              grid.contains(where: { $0.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }),
              grid.allSatisfy({ $0.count == first.count }) else { return nil }
        headings = first
        rows = Array(grid.dropFirst())
    }

    var clipboardText: String {
        ([headings] + rows).map { row in
            row.map { field in
                guard field.contains(where: { $0 == "\"" || $0 == "\t" || $0 == "\n" }) else { return field }
                return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }.joined(separator: "\t")
        }.joined(separator: "\n")
    }

    var editorText: String {
        guard headings.count == 1 else { return clipboardText }
        // Quote every cell to preserve single-column boundaries on re-edit.
        return ([headings] + rows).map { row in
            "\"" + row[0].replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }.joined(separator: "\n")
    }

    private static func cellText(_ node: XMLNode) -> String {
        if node.kind == .text { return node.stringValue ?? "" }
        if node.name?.lowercased() == "br" { return "\n" }
        return (node.children ?? []).map(cellText).joined()
    }

    private static func parseMarkdown(_ text: String) -> [[String]]? {
        let lines = text.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n")
        let rows = lines.compactMap(markdownCells)
        guard rows.count >= 2, rows.count == lines.count,
              rows[0].count == rows[1].count,
              rows[1].allSatisfy({
                  let rule = $0.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
                  return !rule.isEmpty && rule.allSatisfy { $0 == "-" }
              }) else { return nil }
        let headings = rows[0]
        return [headings] + rows.dropFirst(2).map { row in
            headings.indices.map { row.indices.contains($0) ? row[$0] : "" }
        }
    }

    private static func markdownCells(_ line: String) -> [String]? {
        let text = line.trimmingCharacters(in: .whitespaces)
        guard text.contains("|") else { return nil }
        var cells: [String] = [], field = "", escaped = false
        for character in text {
            if escaped {
                if character != "|" && character != "\\" { field.append("\\") }
                field.append(character)
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == "|" {
                cells.append(field.trimmingCharacters(in: .whitespaces))
                field = ""
            } else { field.append(character) }
        }
        if escaped { field.append("\\") }
        cells.append(field.trimmingCharacters(in: .whitespaces))
        if text.hasPrefix("|") { cells.removeFirst() }
        if text.hasSuffix("|"), cells.last?.isEmpty == true { cells.removeLast() }
        return cells.isEmpty ? nil : cells
    }

    func rowMatches(_ row: [String], query: LibrarySearchQuery) -> Bool {
        query.matches(row.joined(separator: " "))
    }

    private enum FieldState { case plain, quoted, afterQuote }

    private static func parseTSV(_ text: String) -> [[String]]? {
        var rows: [[String]] = [], row: [String] = [], field = ""
        var state = FieldState.plain
        for character in text {
            if state == .quoted {
                if character == "\"" { state = .afterQuote }
                else { field.append(character) }
                continue
            }
            if state == .afterQuote, character == "\"" {
                field.append(character); state = .quoted
                continue
            }
            switch character {
            case "\t", "\n":
                row.append(field); field = ""; state = .plain
                if character == "\n" { rows.append(row); row = [] }
            case "\"" where field.isEmpty && state == .plain:
                state = .quoted
            default:
                guard state == .plain else { return nil }
                field.append(character)
            }
        }
        guard state != .quoted else { return nil }
        if !row.isEmpty || !field.isEmpty || state == .afterQuote {
            row.append(field); rows.append(row)
        }
        return rows
    }
}

struct Snippet: Codable, Equatable, Identifiable {
    enum Content: Codable, Equatable {
        case text(String), link(String), table(SnippetTable)

        var kind: SnippetKind {
            switch self {
            case .text: return .text
            case .link: return .link
            case .table: return .table
            }
        }
        var clipboardText: String {
            switch self {
            case .text(let text), .link(let text): return text
            case .table(let table): return table.clipboardText
            }
        }
    }

    var id = UUID()
    var title: String
    var content: Content
    var source: String?
    var pinned = false
    var added = Date()
    var lastUsed: Date?

    static func webURL(_ text: String) -> URL? {
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              ["https", "http"].contains(scheme), let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil else { return nil }
        return url
    }
}

struct SnippetDraft {
    var id: UUID?
    var kind = SnippetKind.text
    var title = ""
    var body = ""
    var source: String?

    init() {}

    init(selection: String, source: String?, asLink: Bool) {
        let trimmed = selection.trimmingCharacters(in: .whitespacesAndNewlines)
        let link = Snippet.webURL(trimmed)
        kind = asLink || link != nil ? .link : SnippetTable(paste: selection) != nil ? .table : .text
        if let link { title = link.host ?? "" }
        else { title = String((trimmed.split(whereSeparator: \.isNewline).first ?? "").prefix(80)) }
        body = selection
        self.source = source.flatMap { Snippet.webURL($0)?.absoluteString }
    }

    init(_ entry: Snippet) {
        id = entry.id; kind = entry.content.kind; title = entry.title
        if case .table(let table) = entry.content { body = table.editorText }
        else { body = entry.content.clipboardText }
        source = entry.source
    }

    func content() throws -> Snippet.Content {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !trimmed.isEmpty else {
            throw SnippetError.missingFields
        }
        switch kind {
        case .text: return .text(body)
        case .link:
            guard Snippet.webURL(trimmed) != nil else { throw SnippetError.invalidLink }
            return .link(trimmed)
        case .table:
            guard let table = SnippetTable(paste: body, permitsQuotedColumn: true) else { throw SnippetError.invalidTable }
            return .table(table)
        }
    }
}

enum SnippetError: Error {
    case missingFields, invalidLink, invalidTable, missingEntry

    var titleKey: String {
        switch self {
        case .missingFields: return "请填写标题和内容。"
        case .invalidLink: return "请输入完整的 HTTP 或 HTTPS 地址。"
        case .invalidTable: return "请粘贴带表头、各行列数一致的表格。"
        case .missingEntry: return "这条速查已被删除。"
        }
    }
}

struct SnippetsPresentation: Identifiable {
    let id = UUID()
    var draft: SnippetDraft? = nil
}

final class SnippetsLibrary: ObservableObject {
    private struct Archive: Codable {
        var version = 1
        var entries: [Snippet] = []
    }
    private struct SearchEntry {
        let title: String
        let content: String
        init(_ entry: Snippet) {
            title = LibrarySearchQuery.normalize(entry.title)
            content = title + "\n" + LibrarySearchQuery.normalize(entry.content.clipboardText)
        }
    }
    private static let file = "Snippets.json"
    @Published private(set) var entries: [Snippet] = []
    private var searchIndex: [UUID: SearchEntry] = [:]

    init() {
        let archive = LocalFiles.read(Archive.self, name: Self.file)
        if let archive, archive.version == 1 { entries = archive.entries }
        rebuildSearchIndex()
    }

    private func rebuildSearchIndex() {
        searchIndex = Dictionary(entries.map { ($0.id, SearchEntry($0)) }, uniquingKeysWith: { first, _ in first })
    }

    private func commit(_ next: [Snippet], contentChanged: Bool = true) throws {
        try LocalFiles.write(Archive(entries: next), name: Self.file)
        if contentChanged {
            searchIndex = Dictionary(next.map { ($0.id, SearchEntry($0)) }, uniquingKeysWith: { first, _ in first })
        }
        entries = next
    }

    func save(_ draft: SnippetDraft) throws -> Snippet {
        let content = try draft.content()
        let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        var next = entries
        let entry: Snippet
        if let id = draft.id {
            guard let index = next.firstIndex(where: { $0.id == id }) else { throw SnippetError.missingEntry }
            next[index].title = title; next[index].content = content
            entry = next[index]
        } else {
            entry = Snippet(title: title, content: content, source: draft.source)
            next.append(entry)
        }
        try commit(next)
        return entry
    }

    func delete(_ id: UUID) throws {
        guard entries.contains(where: { $0.id == id }) else { return }
        try commit(entries.filter { $0.id != id })
    }

    func togglePin(_ id: UUID) throws {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { throw SnippetError.missingEntry }
        var next = entries
        next[i].pinned.toggle()
        try commit(next, contentChanged: false)
    }

    func markUsed(_ id: UUID, date: Date = Date()) throws {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return }
        var next = entries
        next[i].lastUsed = date
        try commit(next, contentChanged: false)
    }

    func matching(_ text: String) -> [Snippet] {
        let hasQuery = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let query = LibrarySearchQuery(text)
        return entries.compactMap { entry -> (Snippet, Int)? in
            guard hasQuery else { return (entry, entry.pinned ? 1 : 0) }
            guard let index = searchIndex[entry.id], query.matchesIndexed(index.content) else { return nil }
            return (entry, query.matchesIndexed(index.title) ? 2 : entry.pinned ? 1 : 0)
        }.sorted {
            if $0.1 != $1.1 { return $0.1 > $1.1 }
            let first = $0.0.lastUsed ?? $0.0.added, second = $1.0.lastUsed ?? $1.0.added
            if first != second { return first > second }
            return $0.0.id.uuidString < $1.0.id.uuidString
        }.map(\.0)
    }
}
