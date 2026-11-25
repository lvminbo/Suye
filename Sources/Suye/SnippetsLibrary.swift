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

    init?(paste source: String) {
        let text = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let blocks = NotesMarkdown.parse(text).filter { $0.kind != .blank }
        let grid: [[String]]
        if blocks.count == 1, let block = blocks.first, case .table(let table) = block.kind {
            grid = table.rows
        } else if text.contains("\t"), let tsv = Self.parseTSV(text) {
            grid = tsv
        } else { return nil }
        guard let first = grid.first, first.count >= 2, grid.count > 1,
              grid.allSatisfy({ $0.count == first.count }) else { return nil }
        headings = first; rows = Array(grid.dropFirst())
    }

    var clipboardText: String {
        ([headings] + rows).map { row in
            row.map { field in
                guard field.contains(where: { $0 == "\"" || $0 == "\t" || $0 == "\n" }) else { return field }
                return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }.joined(separator: "\t")
        }.joined(separator: "\n")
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
        body = entry.content.clipboardText; source = entry.source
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
            guard let table = SnippetTable(paste: body) else { throw SnippetError.invalidTable }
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
