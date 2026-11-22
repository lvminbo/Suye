import Foundation

// A read-only projection. Chromium keeps every folder, node ID and position;
// the quick picker omits empty branches and promotes single-folder wrappers.
struct BookmarkQuickList {
    struct Row: Identifiable {
        let node: BookmarkNode
        let depth: Int
        var id: String { node.id }
    }
    let roots: [BookmarkNode]
    let bookmarks: [BookmarkNode]
    private let counts: [String: Int]
    private let children: [String: [BookmarkNode]]
    private let paths: [String: String]

    init(roots source: [BookmarkNode]) {
        var counts: [String: Int] = [:], children: [String: [BookmarkNode]] = [:]
        var paths: [String: String] = [:], bookmarks: [BookmarkNode] = []
        func visit(_ node: BookmarkNode, path: [String]) -> Int {
            paths[node.id] = path.joined(separator: " / ")
            if !node.isFolder { bookmarks.append(node); counts[node.id] = 1; return 1 }
            children[node.id] = node.children ?? []
            let count = (node.children ?? []).reduce(0) { $0 + visit($1, path: path + [node.displayTitle]) }
            counts[node.id] = count
            return count
        }
        for node in source { _ = visit(node, path: []) }
        func visible(_ nodes: [BookmarkNode]) -> [BookmarkNode] {
            nodes.filter { counts[$0.id, default: 0] > 0 }.map { original in
                var node = original
                while node.isFolder {
                    let next = (children[node.id] ?? []).filter { counts[$0.id, default: 0] > 0 }
                    guard next.count == 1, let only = next.first, only.isFolder else { break }
                    node = only
                }
                return node
            }
        }
        var top = source.flatMap { $0.permanent ? ($0.children ?? []) : [$0] }
        top = visible(top)
        while top.count == 1, let only = top.first, only.isFolder { top = visible(children[only.id] ?? []) }
        self.roots = top
        self.bookmarks = bookmarks
        self.counts = counts
        self.paths = paths
        self.children = children.mapValues(visible)
    }
    func count(in node: BookmarkNode) -> Int { counts[node.id, default: 0] }
    func path(of node: BookmarkNode) -> String { paths[node.id] ?? "" }
    func matches(_ query: String) -> [BookmarkNode] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return bookmarks }
        return bookmarks.filter { ($0.displayTitle + " " + ($0.url ?? "") + " " + path(of: $0)).localizedStandardContains(term) }
    }
    func rows(expanded: Set<String>) -> [Row] {
        var result: [Row] = []
        func append(_ nodes: [BookmarkNode], depth: Int) {
            for node in nodes {
                result.append(Row(node: node, depth: depth))
                if node.isFolder && expanded.contains(node.id) { append(children[node.id] ?? [], depth: depth + 1) }
            }
        }
        append(roots, depth: 0)
        return result
    }
}
