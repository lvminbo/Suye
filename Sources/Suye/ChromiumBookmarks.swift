import Foundation
import Combine
import CryptoKit

struct BookmarkNode: Codable, Identifiable, Equatable {
    var id: String
    var parentId: String?
    var index: Int?
    var title: String
    var url: String?
    var folderType: String?
    var unmodifiable: String?
    var children: [BookmarkNode]?
    var isFolder: Bool { url == nil }
    var displayTitle: String {
        switch folderType {
        case "bookmarks-bar": return tr("书签栏")
        case "other": return tr("其他书签")
        case "mobile": return tr("移动书签")
        default: return title.isEmpty ? (url ?? tr("未命名文件夹")) : title
        }
    }
    var permanent: Bool { folderType != nil || parentId == "0" || id == "0" }
    var editable: Bool { !permanent && unmodifiable == nil }
    static func localID(_ id: String) -> UUID {
        // The original namespace is part of the ID stored for existing bookmarks.
        let bytes = Array(SHA256.hash(data: Data(("Pace.Bookmark." + id).utf8)).prefix(16))
        return UUID(uuid: (bytes[0],bytes[1],bytes[2],bytes[3],bytes[4],bytes[5],bytes[6],bytes[7],bytes[8],bytes[9],bytes[10],bytes[11],bytes[12],bytes[13],bytes[14],bytes[15]))
    }
}
struct BookmarkFolder: Identifiable {
    var id: String; var title: String; var depth: Int; var path: String
}
struct BookmarkMigration: Codable {
    var completed = false
    var rows: [Bookmark]
    var title = "Suye · Imported Bookmarks"
}
final class ChromiumBookmarks: ObservableObject {
    @Published private(set) var roots: [BookmarkNode] = []
    @Published private(set) var bookmarkNodes: [BookmarkNode] = []
    @Published private(set) var quickList = BookmarkQuickList(roots: [])
    @Published private(set) var loading = false
    @Published private(set) var busy = false
    @Published private(set) var ready = false
    @Published var error: String?
    private(set) var started = false
    private(set) var migrationCompleted = false
    var onSnapshot: (([Bookmark]) -> Void)?
    private var observer: Any?
    private var refreshTask: DispatchWorkItem?
    private var operations = 0
    private var legacy: [Bookmark] = []
    private var migrationFolderTitle: String?
    deinit { if let observer { NotificationCenter.default.removeObserver(observer) }; refreshTask?.cancel() }
    var folders: [BookmarkFolder] {
        var result: [BookmarkFolder] = []
        func walk(_ rows: [BookmarkNode], depth: Int, path: String, writable: Bool) {
            for row in rows where row.isFolder {
                let next = path.isEmpty ? row.displayTitle : path + " / " + row.displayTitle
                let allowed = writable && row.unmodifiable == nil
                if allowed { result.append(BookmarkFolder(id: row.id, title: row.displayTitle, depth: depth, path: next)) }
                walk(row.children ?? [], depth: depth + 1, path: next, writable: allowed)
            }
        }
        walk(roots, depth: 0, path: "", writable: true); return result
    }
    var defaultFolder: String? { roots.first { $0.folderType == "other" && $0.unmodifiable == nil }?.id ?? folders.first?.id }
    func node(_ id: String) -> BookmarkNode? {
        func find(_ rows: [BookmarkNode]) -> BookmarkNode? {
            for row in rows { if row.id == id { return row }; if let child = find(row.children ?? []) { return child } }; return nil
        }
        return find(roots)
    }
    func ancestors(of id: String) -> [BookmarkNode] {
        var result: [BookmarkNode] = [], current = node(id), seen = Set<String>()
        while let row = current, seen.insert(row.id).inserted { result.insert(row, at: 0); current = row.parentId.flatMap(node) }
        return result
    }
    func matches(_ query: String) -> [BookmarkNode] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var found: [BookmarkNode] = []
        func walk(_ rows: [BookmarkNode]) {
            for row in rows {
                if (row.displayTitle + " " + (row.url ?? "")).localizedStandardContains(term) { found.append(row) }
                walk(row.children ?? [])
            }
        }
        walk(roots); return found
    }
    func start(legacy: [Bookmark]) {
        guard !started else { return }; started = true; self.legacy = legacy
        observer = NotificationCenter.default.addObserver(forName: NSNotification.Name("SuyeBookmarksChanged"), object: nil, queue: .main) { [weak self] _ in self?.scheduleRefresh() }
        retry()
    }
    func retry() {
        guard started, !loading, !busy else { return }
        loading = true; error = nil
        Task { @MainActor in
            do {
                _ = try await call(["op": "tree"])
                var journal = LocalFiles.read(BookmarkMigration.self, name: "BookmarkMigration.json") ?? BookmarkMigration(rows: legacy)
                if !journal.completed {
                    // Save original records before writing to Chromium. Partial
                    // imports reuse this dedicated folder on the next launch.
                    try LocalFiles.write(journal, name: "BookmarkMigration.json")
                    if !journal.rows.isEmpty {
                        _ = try await call(["op": "import", "rows": Self.importRows(journal.rows), "batchTitle": journal.title])
                    }
                    journal.completed = true
                    try LocalFiles.write(journal, name: "BookmarkMigration.json")
                }
                migrationFolderTitle = journal.rows.isEmpty ? nil : journal.title
                migrationCompleted = true
                try await refresh()
                ready = true; loading = false; error = nil
            } catch {
                DiagnosticLog.shared.record(.error, "bookmarks.start_failed", error: error)
                self.error = error.localizedDescription; loading = false
            }
        }
    }
    @MainActor func call(_ payload: [String: Any]) async throws -> Any {
        try await withCheckedThrowingContinuation { continuation in
            PBEngine.bookmarkRequest(payload) { response, failure in
                if let failure { continuation.resume(throwing: NSError(domain: "Suye.Bookmarks", code: 1, userInfo: [NSLocalizedDescriptionKey: failure])) }
                else { continuation.resume(returning: response?["result"] ?? [:]) }
            }
        }
    }
    @MainActor func refresh() async throws {
        let value = try await call(["op": "tree"])
        let data = try JSONSerialization.data(withJSONObject: value)
        let tree = try JSONDecoder().decode([BookmarkNode].self, from: data)
        guard let root = tree.first, root.id == "0" else { throw CocoaError(.coderReadCorrupt) }
        let nextRoots = root.children ?? []
        var nodes: [BookmarkNode] = []
        var flat: [Bookmark] = []
        func walk(_ rows: [BookmarkNode], path: [String]) {
            for row in rows {
                if let url = row.url {
                    nodes.append(row)
                    flat.append(Bookmark(id: BookmarkNode.localID(row.id), title: row.title, url: url, folder: path.joined(separator: "/"), engineID: row.id, folderPath: path))
                } else { walk(row.children ?? [], path: path + [row.displayTitle]) }
            }
        }
        walk(nextRoots, path: [])
        quickList = BookmarkQuickList(roots: nextRoots, migrationFolderTitle: migrationFolderTitle)
        bookmarkNodes = nodes; roots = nextRoots; onSnapshot?(flat)
    }
    private func scheduleRefresh() {
        guard ready, operations == 0 else { return }
        refreshTask?.cancel()
        let task = DispatchWorkItem { [weak self] in
            guard let self else { return }
            Task { @MainActor in do { try await self.refresh() } catch { self.error = error.localizedDescription } }
        }
        refreshTask = task; DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: task)
    }
    func perform(_ payload: [String: Any], completion: @escaping (Result<Any, Error>) -> Void = { _ in }) {
        batch([payload], completion: completion)
    }
    func batch(_ requests: [[String: Any]], completion: @escaping (Result<Any, Error>) -> Void = { _ in }) {
        guard ready else { completion(.failure(CocoaError(.fileReadUnknown))); return }
        operations += 1; busy = true; error = nil
        Task { @MainActor in
            do {
                var result: Any = [:]
                for request in requests { result = try await call(request) }
                try await refresh()
                operations -= 1; busy = operations > 0; completion(.success(result))
            } catch {
                // Chromium may already have committed a mutation. Read its
                // authoritative state even when a later step failed.
                try? await refresh()
                DiagnosticLog.shared.record(.error, "bookmarks.operation_failed", ["operation_count": String(requests.count)], error: error)
                operations -= 1; busy = operations > 0; self.error = error.localizedDescription; completion(.failure(error))
            }
        }
    }
    static func importRows(_ rows: [Bookmark]) -> [[String: Any]] {
        rows.map { ["title": $0.title, "url": $0.url, "path": $0.folderPath ?? $0.folder.split(separator: "/").map(String.init)] }
    }
    static func exportHTML(_ roots: [BookmarkNode]) -> Data {
        func escape(_ text: String) -> String {
            text.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
        }
        var html = """
            <!DOCTYPE NETSCAPE-Bookmark-file-1>
            <META HTTP-EQUIV="Content-Type" CONTENT="text/html; charset=UTF-8">
            <TITLE>Bookmarks</TITLE>
            <H1>Bookmarks</H1>
            <DL><p>

            """
        func append(_ nodes: [BookmarkNode]) {
            for node in nodes {
                let title = escape(node.displayTitle)
                if let address = node.url {
                    guard let url = URL(string: address), let scheme = url.scheme?.lowercased(),
                          ["http", "https", "file"].contains(scheme) else { continue }
                    html += "<DT><A HREF=\"\(escape(address))\">\(title)</A>\n"
                } else {
                    html += "<DT><H3>\(title)</H3>\n<DL><p>\n"
                    append(node.children ?? [])
                    html += "</DL><p>\n"
                }
            }
        }
        append(roots)
        html += "</DL><p>\n"
        return Data(html.utf8)
    }
}
