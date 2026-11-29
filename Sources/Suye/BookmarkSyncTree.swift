import CryptoKit
import Foundation

struct BookmarkSyncItem: Codable, Equatable {
    var id: String
    var parent: String
    var title: String
    var url: String?
    var order: Int
}

enum BookmarkSyncError: Error {
    case invalidTree, interrupted, accountChanged, cloudReset, cloudRejected
}

struct BookmarkSyncTree: Codable, Equatable {
    static let roots: Set<String> = ["@bookmarks-bar", "@other", "@mobile"]
    static let fallback = "@other"
    static let maximumBytes = 16 * 1024 * 1024
    var version = 1
    var items: [BookmarkSyncItem] = []

    init(items: [BookmarkSyncItem] = []) {
        self.items = items.sorted { $0.id < $1.id }
    }

    func validated() throws -> Self {
        guard version == 1, items.count <= 50_000 else { throw BookmarkSyncError.invalidTree }
        var lookup: [String: BookmarkSyncItem] = [:]
        for item in items {
            guard UUID(uuidString: item.id) != nil, lookup[item.id] == nil, item.order >= 0,
                  item.title.utf8.count <= 64_000,
                  item.url.map({ $0.utf8.count <= 2_097_152 && URLComponents(string: $0)?.scheme != nil }) ?? true
            else { throw BookmarkSyncError.invalidTree }
            lookup[item.id] = item
        }
        var checked = Self.roots
        for item in items {
            var path = Set<String>()
            var current = item
            while !checked.contains(current.id) {
                guard path.count < 128, path.insert(current.id).inserted else { throw BookmarkSyncError.invalidTree }
                if Self.roots.contains(current.parent) { break }
                guard let parent = lookup[current.parent], parent.url == nil else { throw BookmarkSyncError.invalidTree }
                current = parent
            }
            checked.formUnion(path)
        }
        return Self(items: items)
    }

    static func capture(_ local: [BookmarkSyncItem], bindings: [String: String], firstSync: Bool) throws
        -> (tree: Self, bindings: [String: String]) {
        var mapped = Self.roots.reduce(into: [String: String]()) { $0[$1] = $1 }
        var used = Set<String>()
        var counts: [String: Int] = [:]
        let encoder = JSONEncoder()
        let items = try local.map { node -> BookmarkSyncItem in
            guard let parent = mapped[node.parent], mapped[node.id] == nil else { throw BookmarkSyncError.invalidTree }
            // Match equivalent copies on two devices at their first sync.
            let signature = firstSync ? try encoder.encode([parent, node.title, node.url]).base64EncodedString() : ""
            let ordinal = counts[signature, default: 0]
            counts[signature] = ordinal + 1
            var id = bindings[node.id] ?? (firstSync ? initialID(signature, ordinal: ordinal) : UUID().uuidString)
            if !used.insert(id).inserted {
                id = UUID().uuidString
                used.insert(id)
            }
            mapped[node.id] = id
            return BookmarkSyncItem(id: id, parent: parent, title: node.title, url: node.url, order: node.order)
        }
        for root in Self.roots { mapped.removeValue(forKey: root) }
        return (try Self(items: items).validated(), mapped)
    }

    private static func initialID(_ signature: String, ordinal: Int) -> String {
        let bytes = Array(SHA256.hash(data: Data(("Suye.BookmarkSync.1/" + signature + "/" + String(ordinal)).utf8)).prefix(16))
        return UUID(uuid: (bytes[0],bytes[1],bytes[2],bytes[3],bytes[4],bytes[5],bytes[6],bytes[7],
                           bytes[8],bytes[9],bytes[10],bytes[11],bytes[12],bytes[13],bytes[14],bytes[15])).uuidString
    }

    static func merge(base: Self, local: Self, remote: Self) throws -> Self {
        func index(_ tree: Self) -> [String: BookmarkSyncItem] {
            Dictionary(uniqueKeysWithValues: tree.items.map { ($0.id, $0) })
        }
        func changed<T: Equatable>(_ base: T, _ local: T, _ remote: T) -> T {
            // The latest committed cloud value wins when both edited the same field.
            remote == base ? local : remote
        }
        let previous = index(base), here = index(local), there = index(remote)
        var merged: [String: BookmarkSyncItem] = [:]
        for id in Set(here.keys).union(there.keys) {
            guard let old = previous[id] else {
                merged[id] = there[id] ?? here[id]
                continue
            }
            // A deletion wins over an edit to the same entry.
            guard let left = here[id], let right = there[id] else { continue }
            let parent = changed(old.parent, left.parent, right.parent)
            let order = left.parent == right.parent ? changed(old.order, left.order, right.order)
                : (parent == right.parent ? right.order : left.order)
            merged[id] = BookmarkSyncItem(id: id, parent: parent,
                title: changed(old.title, left.title, right.title), url: changed(old.url, left.url, right.url), order: order)
        }
        // Keep surviving children when their parent was deleted, and break
        // cycles that can result from individually valid concurrent moves.
        for id in merged.keys.sorted() {
            var path = Set([id])
            var parent = merged[id]?.parent
            while let next = parent, !Self.roots.contains(next) {
                guard let folder = merged[next], folder.url == nil, path.insert(next).inserted,
                      path.count <= 128 else { merged[id]?.parent = Self.fallback; break }
                parent = folder.parent
            }
        }
        let groups = Dictionary(grouping: merged.values, by: \.parent)
        for siblings in groups.values {
            let sorted = siblings.sorted { ($0.order, $0.id) < ($1.order, $1.id) }
            for (position, item) in sorted.enumerated() { merged[item.id]?.order = position }
        }
        return try Self(items: Array(merged.values)).validated()
    }
}
