import Foundation

// A read-only projection. Chromium keeps every folder, node ID and position;
// the quick picker omits empty branches and lifts known wrapper folders.
struct BookmarkQuickList {
    struct Row: Identifiable {
        let node: BookmarkNode
        let depth: Int
        var detail: String? = nil
        var id: String { node.id }
    }
    let roots: [BookmarkNode]
    let bookmarks: [BookmarkNode]
    private let counts: [String: Int]
    private let children: [String: [BookmarkNode]]
    private let paths: [String: (full: String, folder: String?)]

    init(roots source: [BookmarkNode], migrationFolderTitle: String? = nil) {
        var counts: [String: Int] = [:], children: [String: [BookmarkNode]] = [:]
        var paths: [String: (full: String, folder: String?)] = [:], bookmarks: [BookmarkNode] = []
        func visit(_ node: BookmarkNode, path: [String]) -> Int {
            paths[node.id] = (path.joined(separator: " / "), path.last)
            if !node.isFolder { bookmarks.append(node); counts[node.id] = 1; return 1 }
            children[node.id] = node.children ?? []
            let count = (node.children ?? []).reduce(0) { $0 + visit($1, path: path + [node.displayTitle]) }
            counts[node.id] = count
            return count
        }
        for node in source { _ = visit(node, path: []) }
        func visible(_ nodes: [BookmarkNode]) -> [BookmarkNode] {
            nodes.filter { counts[$0.id, default: 0] > 0 }
        }
        let top = source.flatMap { $0.permanent ? ($0.children ?? []) : [$0] }
        let wrappers = source.filter(\.permanent).flatMap { $0.children ?? [] }
            .filter { $0.isFolder && $0.unmodifiable == nil && $0.title == migrationFolderTitle }
        let wrapperID = wrappers.count == 1 ? wrappers.first?.id : nil
        self.roots = visible(top.flatMap { $0.id == wrapperID ? ($0.children ?? []) : [$0] })
        self.bookmarks = bookmarks
        self.counts = counts
        self.paths = paths
        self.children = children.mapValues(visible)
    }
    func count(in node: BookmarkNode) -> Int { counts[node.id, default: 0] }
    func path(of node: BookmarkNode) -> String { paths[node.id]?.full ?? "" }

    func searchRows(_ query: String) -> [Row] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = term.isEmpty ? bookmarks : bookmarks.filter {
            ($0.displayTitle + " " + ($0.url ?? "") + " " + path(of: $0)).localizedStandardContains(term)
        }
        let groups = Dictionary(grouping: matches) { Self.displayKey($0.displayTitle) }
        var details: [String: String] = [:]
        for group in groups.values where group.count > 1 {
            let folders = group.map { paths[$0.id]?.folder ?? "" }
            let hosts = group.map { $0.url.flatMap { URL(string: $0)?.host } ?? "" }
            let fullPaths = group.map { path(of: $0) }
            let urls = group.map { $0.url ?? "" }
            let locations = zip(fullPaths, hosts).map { path, host in Self.location(path, host) }
            let fullLocations = zip(fullPaths, urls).map { path, url in Self.location(path, url) }
            let candidates = [folders, hosts, fullPaths, locations, urls, fullLocations]
            let labels = candidates.first { labels in
                !labels.contains("") && Set(labels.map(Self.displayKey)).count == group.count
            } ?? fullLocations
            for (node, label) in zip(group, labels) { details[node.id] = label }
        }
        return matches.map { Row(node: $0, depth: 0, detail: details[$0.id]) }
    }

    private static func displayKey(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
    }

    private static func location(_ path: String, _ address: String) -> String {
        [path, address].filter { !$0.isEmpty }.joined(separator: " · ")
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
