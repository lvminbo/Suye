import Foundation

struct BrowserImportItemResult: Identifiable {
    var kind: BrowserImportKind
    var count: Int
    var error: String?
    var warning: String? = nil
    var id: String { kind.rawValue }
}
struct BrowserImportPreview {
    var profileID: String
    var kinds: Set<BrowserImportKind>
    var sidebarProfileID: String?
    var sidebarItem: BrowserImportItemResult?
    var bookmarks: [Bookmark] = []
    var history: [HistoryEntry] = []
    var arcSidebar: [ArcSidebarLink] = []
    var items: [BrowserImportItemResult] = []
    var hasRecords: Bool { !bookmarks.isEmpty || !history.isEmpty || !arcSidebar.isEmpty }
}
enum BrowserImportReader {
    static func records(at file: URL, kind: BrowserImportKind) throws -> [[String: Any]] {
        if kind == .bookmarks && ["EncryptedBookmarks2", "EncryptedAccountBookmarks2", "EncryptedBookmarks", "EncryptedAccountBookmarks"].contains(file.lastPathComponent) { throw BrowserImportFailure.protectedBookmarks }
        return try BrowserImportSnapshot.withFile(file) { local in
            if kind == .bookmarks && local.pathExtension.lowercased() == "md" {
                let size = try local.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size <= 8 * 1024 * 1024 else { throw BrowserImportFailure.tooLarge }
                return try arcLinks(String(contentsOf: local, encoding: .utf8))
            }
            if kind == .bookmarks && local.lastPathComponent == "StorableSidebar.json" {
                let size = try local.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size <= 8 * 1024 * 1024 else { throw BrowserImportFailure.tooLarge }
                return try arcSidebar(try Data(contentsOf: local))
            }
            return try readSnapshot(local, kind: kind)
        }
    }

    static func arcSidebarLinks(_ rows: [[String: Any]]) -> [ArcSidebarLink] {
        var seen: Set<[String]> = []
        return rows.compactMap { row in
            guard let rawRole = row["arcRole"] as? String, let role = ArcSidebarRole(rawValue: rawRole),
                  let address = row["url"] as? String, let url = URL(string: address), isWebLink(url) else { return nil }
            let path = role == .pinned ? (row["arcFolderPath"] as? [String] ?? []) : []
            let link = ArcSidebarLink(role: role, url: address, title: row["title"] as? String ?? url.host ?? address, folderPath: path)
            guard seen.insert([rawRole, address] + link.destinationPath.map { $0.lowercased() }).inserted else { return nil }
            return link
        }
    }

    private static func arcRole(_ label: String) -> ArcSidebarRole? {
        switch label.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "*_:"))).lowercased() {
        case "favorites", "favourites", "常用网站", "收藏夹", "常驻方块": return .favorite
        case "pinned tabs", "pinned", "固定标签", "固定区": return .pinned
        case "today", "unpinned tabs", "open tabs", "other tabs", "打开的标签", "普通标签": return .open
        default: return nil
        }
    }

    private static func arcRow(_ url: URL, title: String?, path: [String], role: ArcSidebarRole?, folderPath: [String]) -> [String: Any] {
        var row: [String: Any] = ["title": title.flatMap { $0.isEmpty ? nil : $0 } ?? url.host ?? url.absoluteString,
                                  "url": url.absoluteString, "path": path]
        if let role { row["arcRole"] = role.rawValue }
        if !folderPath.isEmpty { row["arcFolderPath"] = folderPath }
        return row
    }

    private static func arcLinks(_ markdown: String) throws -> [[String: Any]] {
        var rows: [[String: Any]] = []
        var headings: [(level: Int, title: String)] = []
        var folders: [(indent: Int, title: String)] = []
        var fence: Character?
        let root = "Arc"
        for line in markdown.split(whereSeparator: \.isNewline) {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("```") || text.hasPrefix("~~~") {
                if fence == nil { fence = text.first }
                else if fence == text.first { fence = nil }
                continue
            }
            guard fence == nil, !text.isEmpty else { continue }
            let level = text.prefix(while: { $0 == "#" }).count
            if (1...6).contains(level), text.dropFirst(level).first?.isWhitespace == true {
                let title = text.dropFirst(level).trimmingCharacters(in: .whitespaces)
                while let previous = headings.last, previous.level >= level { headings.removeLast() }
                if title.caseInsensitiveCompare("Arc Data Export") != .orderedSame { headings.append((level, title)) }
                folders.removeAll()
                continue
            }
            let bullet = ["- ", "* ", "+ "].contains { text.hasPrefix($0) }
            let item = bullet ? String(text.dropFirst(2)) : text
            let indent = line.prefix(while: \.isWhitespace).reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            while let folder = folders.last, folder.indent >= indent { folders.removeLast() }
            let address = item.hasPrefix("<") && item.hasSuffix(">") ? String(item.dropFirst().dropLast()) : item
            let path = [root] + headings.map(\.title) + folders.map(\.title)
            let headingTitles = headings.map(\.title)
            let labels = headingTitles + folders.map(\.title)
            let roleSection = headingTitles.lastIndex { arcRole($0) != nil } ?? labels.lastIndex { arcRole($0) != nil }
            let role = roleSection.flatMap { arcRole(labels[$0]) }
            let folderPath = role == .pinned ? labels.enumerated().compactMap { $0.offset == roleSection ? nil : $0.element } : []
            if !address.contains(where: \.isWhitespace), let url = URL(string: address), isWebLink(url) {
                rows.append(arcRow(url, title: nil, path: path, role: role, folderPath: folderPath))
            } else if item.contains("]("), let attributed = try? AttributedString(markdown: item, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
                for (link, range) in attributed.runs[\.link] {
                    guard let link, isWebLink(link) else { continue }
                    let title = String(attributed[range].characters)
                    rows.append(arcRow(link, title: title, path: path, role: role, folderPath: folderPath))
                }
            } else if bullet && !item.contains("://") {
                let title = item.trimmingCharacters(in: CharacterSet(charactersIn: "*_: ").union(.whitespaces))
                if !title.isEmpty { folders.append((indent, title)) }
            }
        }
        guard !rows.isEmpty else { throw BrowserImportFailure.unreadable }
        return rows
    }

    private static func arcSidebar(_ data: Data) throws -> [[String: Any]] {
        typealias Object = [String: Any]
        let document = try JSONSerialization.jsonObject(with: data) as? Object
        guard let containers = (document?["sidebar"] as? Object)?["containers"] as? [Object] else { throw BrowserImportFailure.unreadable }

        var rows: [[String: Any]] = []
        for container in containers {
            let entries = container["items"] as? [Any] ?? []
            let indexed: [(String, Object)] = entries.enumerated().compactMap { index, value in
                guard let item = value as? Object,
                      let id = item["id"] as? String ?? (index > 0 ? entries[index - 1] as? String : nil) else { return nil }
                return (id, item)
            }
            let items = Dictionary(indexed, uniquingKeysWith: { first, _ in first })
            var visited: [ArcSidebarRole: Set<String>] = [:]
            func visit(_ id: String, path: [String], role: ArcSidebarRole, depth: Int) {
                guard depth < 64, rows.count < 10_000, let item = items[id],
                      visited[role, default: []].insert(id).inserted else { return }
                let content = item["data"] as? Object ?? [:]
                if let tabData = content["tab"] as? Object {
                    let tab = tabData["_0"] as? Object ?? tabData
                    if let address = tab["savedURL"] as? String, let url = URL(string: address), isWebLink(url) {
                        let title = [item["title"], tab["savedTitle"]].compactMap { $0 as? String }.first { !$0.isEmpty }
                        let folderPath = role == .pinned ? [path[1]] + path.dropFirst(3) : []
                        rows.append(arcRow(url, title: title, path: path, role: role, folderPath: folderPath))
                    }
                }
                var childPath = path
                if content["list"] != nil, let title = item["title"] as? String, !title.isEmpty { childPath.append(title) }
                for child in item["childrenIds"] as? [String] ?? [] { visit(child, path: childPath, role: role, depth: depth + 1) }
            }
            // Arc stores profile descriptors alongside the Favorites container IDs.
            let favorites = (container["topAppsContainerIDs"] as? [Any] ?? []).compactMap { $0 as? String }
            if !favorites.isEmpty && !favorites.contains(where: { items[$0] != nil }) {
                DiagnosticLog.shared.record(.warning, "import.arc_favorites_root_missing", ["reference_count": String(favorites.count)])
            }
            for favorite in favorites {
                visit(favorite, path: ["Arc", "Favorites"], role: .favorite, depth: 0)
            }
            for space in (container["spaces"] as? [Any] ?? []).compactMap({ $0 as? Object }) {
                let title = (space["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Space"
                let roots = (space["newContainerIDs"] as? [Any]).flatMap { $0.isEmpty ? nil : $0 }
                    ?? (space["containerIDs"] as? [Any] ?? [])
                for index in stride(from: 0, to: roots.count - roots.count % 2, by: 2) {
                    guard let id = roots[index + 1] as? String else { continue }
                    let type = roots[index] as? Object
                    let label = roots[index] as? String
                    if type?["pinned"] != nil || label == "pinned" { visit(id, path: ["Arc", title, "Pinned Tabs"], role: .pinned, depth: 0) }
                    else if type?["unpinned"] != nil || label == "unpinned" { visit(id, path: ["Arc", title, "Today"], role: .open, depth: 0) }
                }
            }
        }
        guard !rows.isEmpty else { throw BrowserImportFailure.unreadable }
        return rows
    }

    private static func isWebLink(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else { return false }
        return url.host?.isEmpty == false && url.user == nil && url.password == nil
    }
    private static func readSnapshot(_ local: URL, kind: BrowserImportKind) throws -> [[String: Any]] {
            var failure: NSError?
            let result = kind == .bookmarks ? PBReadBookmarkItems(local.path, &failure) : PBReadHistory(local.path, &failure)
            if let failure { throw failure }
            guard let records = result as? [[String: Any]] else { throw BrowserImportFailure.unreadable }
            return records
    }
    private static func profileBookmarks(_ profile: BrowserImportProfile) throws -> (rows: [[String: Any]], warning: String?) {
        if profile.isArcSidebar {
            let rows = try records(at: profile.file(for: .bookmarks), kind: .bookmarks)
            return (rows, nil)
        }
        let files = profile.files(for: .bookmarks).filter { FileManager.default.fileExists(atPath: $0.path) }
        let protected = profile.protectedBookmarkFiles.contains { FileManager.default.fileExists(atPath: $0.path) }
        guard !files.isEmpty else { throw protected ? BrowserImportFailure.protectedBookmarks : BrowserImportFailure.missing }
        return try BrowserImportSnapshot.withFiles(files) { snapshots in
            var rows: [[String: Any]] = [], failures: [String] = []
            var seen = Set<Data>()
            for file in snapshots {
                do {
                    for row in try readSnapshot(file, kind: .bookmarks) {
                        // Local and account stores can contain the same entry.
                        // Keep distinct directories and titles, including slash
                        // characters within a single folder name.
                        let path = row["path"] as? [String] ?? [row["folder"] as? String ?? ""]
                        let key = try JSONSerialization.data(withJSONObject: [path, row["url"] as? String ?? "", row["title"] as? String ?? ""])
                        if seen.insert(key).inserted { rows.append(row) }
                    }
                } catch { failures.append(file.lastPathComponent + ": " + error.localizedDescription) }
            }
            if protected && !rows.contains(where: { !($0["url"] as? String ?? "").isEmpty }) { throw BrowserImportFailure.protectedBookmarks }
            if rows.isEmpty && !failures.isEmpty { throw BrowserImportFailure.unreadable }
            var notices = failures
            if protected { notices.append("检测到受保护的书签文件；当前只能读取部分资料。完整书签请在 Chrome 导出 HTML 后导入。") }
            return (rows, notices.isEmpty ? nil : notices.joined(separator: "\n"))
        }
    }
    static func preview(_ profile: BrowserImportProfile, kinds: Set<BrowserImportKind>,
                        includingSidebar sidebar: BrowserImportProfile? = nil) -> BrowserImportPreview {
        var preview = BrowserImportPreview(profileID: profile.id, kinds: kinds)
        for kind in BrowserImportKind.allCases where kinds.contains(kind) {
            do {
                let result = kind == .bookmarks ? try profileBookmarks(profile) : (rows: try records(at: profile.file(for: kind), kind: kind), warning: nil as String?)
                let rows = result.rows
                let count: Int
                if kind == .bookmarks {
                    if profile.isArcSidebar { preview.arcSidebar = arcSidebarLinks(rows) }
                    preview.bookmarks = bookmarks(rows)
                    count = profile.isArcSidebar ? preview.arcSidebar.count : preview.bookmarks.filter { !$0.url.isEmpty }.count
                } else {
                    preview.history = history(rows)
                    count = preview.history.count
                }
                preview.items.append(BrowserImportItemResult(kind: kind, count: count, warning: result.warning))
            } catch {
                DiagnosticLog.shared.record(.warning, "import.preview_failed",
                    ["source": profile.source.rawValue, "kind": profile.isArcSidebar ? "arc_sidebar" : kind.rawValue],
                    error: error)
                preview.items.append(BrowserImportItemResult(kind: kind, count: 0, error: error.localizedDescription))
            }
        }
        if let sidebar, profile.source == .arc, !profile.isArcSidebar, sidebar.isArcSidebar {
            let side = self.preview(sidebar, kinds: [.bookmarks])
            preview.sidebarProfileID = sidebar.id
            preview.sidebarItem = side.items.first
            preview.bookmarks += side.bookmarks
            preview.arcSidebar = side.arcSidebar
        }
        DiagnosticLog.shared.record(.info, "import.preview_completed",
            ["source": profile.source.rawValue, "bookmarks": String(preview.bookmarks.count),
             "history": String(preview.history.count), "arc_tiles": String(preview.arcSidebar.filter { $0.role == .favorite }.count)])
        return preview
    }
    static func bookmarks(_ rows: [[String: Any]]) -> [Bookmark] {
        rows.compactMap { row in
            let role = (row["arcRole"] as? String).flatMap(ArcSidebarRole.init(rawValue:))
            guard role != .favorite, role != .open else { return nil }
            if row["url"] as? String == "", let path = row["path"] as? [String], !path.isEmpty {
                return Bookmark(title: row["title"] as? String ?? "", url: "", folder: row["folder"] as? String ?? "", folderPath: path)
            }
            guard let url = row["url"] as? String, let scheme = URL(string: url)?.scheme?.lowercased(), ["https", "http", "file"].contains(scheme) else { return nil }
            return Bookmark(title: row["title"] as? String ?? url, url: url, folder: row["folder"] as? String ?? "", folderPath: row["path"] as? [String])
        }
    }
    static func history(_ rows: [[String: Any]]) -> [HistoryEntry] {
        rows.compactMap { row in
            guard let url = row["url"] as? String, let scheme = URL(string: url)?.scheme?.lowercased(), ["https", "http"].contains(scheme),
                  let time = row["time"] as? Double, time.isFinite, abs(time) < 1e12 else { return nil }
            return HistoryEntry(title: row["title"] as? String ?? url, url: url, date: Date(timeIntervalSince1970: time))
        }
    }
}
