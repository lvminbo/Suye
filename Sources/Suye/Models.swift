import Foundation
import CoreGraphics
import Combine

enum SplitEdge: String, CaseIterable { case left, right, top, bottom }
enum FavoriteFolderPlacement: Equatable {
    case relative(UUID, after: Bool)
    case inside(UUID?)
}

struct FavoriteReveal: Equatable {
    let folderID: UUID
    let tabID: UUID?
    let id = UUID()
}
enum TabDropAction: Equatable {
    case split(target: UUID, edge: SplitEdge)
    case tab(window: UUID, before: UUID?)
    case resident(window: UUID, before: ResidentReference?)
    case favorite(window: UUID, before: UUID?, folder: UUID? = nil)
    case detach
}
struct TabDragPreviewState: Equatable {
    var item: ResidentReference
    var action: TabDropAction
}
enum TabDropGeometry {
    static let minimumPane = CGSize(width: 180, height: 140)
    static let dividerThickness: CGFloat = 9
    // Screen coordinates have a bottom-left origin. Keep a 12 pt hysteresis
    // band so a preview stays put when the pointer jitters near its boundary.
    static func edge(at point: CGPoint, in rect: CGRect, retaining previous: SplitEdge? = nil) -> SplitEdge? {
        guard rect.contains(point), rect.width > 0, rect.height > 0 else { return nil }
        let x = point.x - rect.minX, y = point.y - rect.minY
        let horizontal = min(96, max(36, rect.width * 0.22))
        let vertical = min(80, max(32, rect.height * 0.22))
        let distances: [(SplitEdge, CGFloat, CGFloat)] = [(.left,x,horizontal),(.right,rect.width-x,horizontal),(.bottom,y,vertical),(.top,rect.height-y,vertical)]
        if let previous, let item = distances.first(where: { $0.0 == previous }), item.1 <= item.2 + 12 { return previous }
        return distances.filter { $0.1 <= $0.2 }.min { $0.1 / $0.2 < $1.1 / $1.2 }?.0
    }
    static func pageSplitEdge(at point: CGPoint, in rect: CGRect, retaining previous: SplitEdge? = nil,
                              allowCenter: Bool) -> SplitEdge? {
        guard rect.contains(point) else { return nil }
        return edge(at: point, in: rect, retaining: previous) ?? (allowCenter ? .right : nil)
    }
    static func sidebarSplitEdge(at point: CGPoint, in rect: CGRect) -> SplitEdge? {
        guard rect.insetBy(dx: 0, dy: rect.height / 4).contains(point) else { return nil }
        let ratio = (point.x - rect.minX) / rect.width
        if ratio <= 0.18 { return .left }
        if ratio >= 0.82 { return .right }
        return nil
    }
    static func fits(_ edge: SplitEdge, in rect: CGRect) -> Bool {
        if edge == .left || edge == .right { return rect.width >= minimumPane.width * 2 + dividerThickness && rect.height >= minimumPane.height }
        return rect.height >= minimumPane.height * 2 + dividerThickness && rect.width >= minimumPane.width
    }
    static func preview(_ edge: SplitEdge, in rect: CGRect) -> CGRect {
        let halfWidth = max(0, (rect.width - dividerThickness) / 2)
        let halfHeight = max(0, (rect.height - dividerThickness) / 2)
        switch edge {
        case .left: return CGRect(x: rect.minX, y: rect.minY, width: halfWidth, height: rect.height)
        case .right: return CGRect(x: rect.maxX - halfWidth, y: rect.minY, width: halfWidth, height: rect.height)
        case .top: return CGRect(x: rect.minX, y: rect.maxY - halfHeight, width: rect.width, height: halfHeight)
        case .bottom: return CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: halfHeight)
        }
    }
}
indirect enum PageLayout: Codable, Equatable {
    case page(UUID)
    case split(vertical: Bool, first: PageLayout, second: PageLayout)
    var ids: [UUID] {
        switch self {
        case .page(let id): return [id]
        case .split(_, let first, let second): return first.ids + second.ids
        }
    }
    func removing(_ id: UUID) -> PageLayout? {
        switch self {
        case .page(let value): return value == id ? nil : self
        case .split(let vertical, let first, let second):
            let a = first.removing(id), b = second.removing(id)
            if let a, let b { return .split(vertical: vertical, first: a, second: b) }
            return a ?? b
        }
    }
    func replacing(_ id: UUID, with replacement: UUID) -> PageLayout {
        switch self {
        case .page(let value): return .page(value == id ? replacement : value)
        case .split(let vertical, let first, let second):
            return .split(vertical: vertical, first: first.replacing(id, with: replacement), second: second.replacing(id, with: replacement))
        }
    }
    func remapping(_ ids: [UUID: UUID]) -> PageLayout {
        switch self {
        case .page(let id): return .page(ids[id] ?? id)
        case .split(let vertical, let first, let second):
            return .split(vertical: vertical, first: first.remapping(ids), second: second.remapping(ids))
        }
    }
    func inserting(_ id: UUID, beside target: UUID, edge: SplitEdge) -> PageLayout {
        switch self {
        case .page(let value):
            guard value == target else { return self }
            let before = edge == .left || edge == .top
            return .split(vertical: edge == .top || edge == .bottom,
                          first: before ? .page(id) : self, second: before ? self : .page(id))
        case .split(let vertical, let first, let second):
            return .split(vertical: vertical, first: first.inserting(id, beside: target, edge: edge), second: second.inserting(id, beside: target, edge: edge))
        }
    }
}
struct SavedTab: Codable {
    var id: UUID; var url: String; var title: String
    var customTitle: String? = nil
    var pinned: Bool? = nil
    var pinnedURL: String? = nil
    var customIcon: ResidentIcon? = nil
    var favoriteID: UUID? = nil
    var contentColorHex: String? = nil
    var lastUsedAt: Date? = nil
    // Keep the existing session key for copies created from a resident entry.
    var openedFromResidentDrag: Bool? = nil
    var residentPageClosed: Bool? = nil
}
struct ArchivedTab: Codable, Identifiable {
    var id = UUID()
    var tab: SavedTab
    var date: Date
    var recoveryID: UUID?
}
enum InactiveTabMode: String, CaseIterable, Identifiable {
    case off, fade, fold
    var id: Self { self }
    var label: String {
        switch self {
        case .off: return "已关闭"
        case .fade: return "仅淡化"
        case .fold: return "淡化并收纳"
        }
    }
}

enum AutoArchiveInterval: String, CaseIterable, Identifiable {
    case off, halfDay, day, week
    var id: Self { self }
    var label: String {
        switch self {
        case .off: return "关闭"
        case .halfDay: return "12 小时"
        case .day: return "24 小时"
        case .week: return "7 天"
        }
    }
    var seconds: TimeInterval? {
        switch self {
        case .off: return nil
        case .halfDay: return 12 * 3600
        case .day: return 24 * 3600
        case .week: return 7 * 24 * 3600
        }
    }
}
struct ClosedTab: Codable, Identifiable {
    struct RemovedFavorite: Codable {
        var definition: BrowserShortcut
        var orderIndex: Int?
    }
    var id = UUID()
    var tab: SavedTab
    var windowID: UUID
    var layout: PageLayout
    var index: Int
    var previewOf: UUID?
    var removedFavorite: RemovedFavorite? = nil
}
struct ClearedTabsBatch: Codable, Identifiable {
    var id: UUID
    var window: SavedWindow
    var entries: [ClosedTab]
    var deduplicated: Bool? = nil
    var isDeduplication: Bool { deduplicated == true }
}
struct SavedWindowFrame: Codable, Equatable {
    var x: Double; var y: Double; var width: Double; var height: Double
    var rect: CGRect? {
        guard [x, y, width, height].allSatisfy({ $0.isFinite }), width >= 820, height >= 550 else { return nil }
        return CGRect(x: x, y: y, width: width, height: height)
    }
    init(_ rect: CGRect) { x = rect.minX; y = rect.minY; width = rect.width; height = rect.height }
}
struct SavedWindow: Codable, Equatable {
    var id: UUID; var groups: [PageLayout]; var active: UUID?
    var frame: SavedWindowFrame? = nil
    var splitFractions: [String: Double]? = nil
    var spaceID: UUID? = nil
    var tabCollections: [TabCollection]? = nil
    var name: String? = nil
    var number: Int? = nil
}
struct TabCollection: Codable, Identifiable, Equatable {
    enum Tint: String, Codable, CaseIterable, Identifiable {
        case blue, green, violet, orange, red, gray
        var id: Self { self }
        var label: String {
            switch self {
            case .blue: return "蓝色"
            case .green: return "绿色"
            case .violet: return "紫色"
            case .orange: return "橙色"
            case .red: return "红色"
            case .gray: return "灰色"
            }
        }
    }
    struct Appearance: Codable, Equatable {
        var title: String
        var tint: Tint = .blue
    }
    var id = UUID()
    var appearance: Appearance
    var members: [UUID]
    var collapsed = false

    static func repaired(_ items: [Self], eligible: Set<UUID>) -> [Self] {
        var seen = Set<UUID>(), identifiers = Set<UUID>()
        return items.filter { identifiers.insert($0.id).inserted }.compactMap { item in
            var result = item
            result.members = item.members.filter { eligible.contains($0) && seen.insert($0).inserted }
            return result.members.isEmpty ? nil : result
        }
    }
}
struct SavedTabCollection: Codable, Equatable, Identifiable {
    let id: UUID
    var appearance: TabCollection.Appearance
    var urls: [String]
}
struct BrowserSpace: Codable, Equatable, Identifiable {
    var id = UUID()
    var title: String
    var appearance: SidebarAppearance
}
struct SavedSplit: Codable, Identifiable {
    var id = UUID()
    var title: String
    let layout: PageLayout
    let addresses: [UUID: String]
    let active: UUID
    let fractions: [String: Double]
}
struct ReadingItem: Codable, Identifiable {
    var id = UUID()
    let url: String
    var title: String
    var read = false
}
enum BrowserShelf: String, Identifiable {
    case savedSplits, readingList, saveSplit, feeds
    var id: Self { self }
}
struct FeedEntry: Codable, Identifiable {
    var id: String { url }
    let title: String
    let url: String
}
struct FeedSubscription: Codable, Identifiable {
    var id: String { url }
    let url: String
    var entries: [FeedEntry] = []
}
struct BrowserLibrary: Codable {
    var bookmarks: [Bookmark] = []
    var history: [HistoryEntry] = []
}
struct TabSwitcherGeometry {
    static let padding: CGFloat = 12
    static let captionHeight: CGFloat = 34
    private static let spacing: CGFloat = 10
    private let count: Int
    private let columns: Int
    let thumbnail: CGSize
    let grid: CGSize

    init(count: Int, window: CGSize) {
        self.count = count
        let available = CGRect(origin: .zero, size: window).insetBy(dx: Self.padding + 20, dy: Self.padding + 20)
        let gap = Self.spacing
        // Prefer one strip. Balance two rows when the previews would get too small.
        let rows = count > 2 && available.width + gap < CGFloat(count) * (180 + gap) ? 2 : 1
        columns = max(1, (count + rows - 1) / rows)
        let width = max(1, min(264, floor((available.width + gap) / CGFloat(columns) - gap)))
        let height = max(1, min(floor(width * 0.625), floor((available.height + gap) / CGFloat(rows) - gap - Self.captionHeight)))
        thumbnail = CGSize(width: width, height: height)
        grid = CGSize(width: CGFloat(columns) * (width + gap) - gap,
                      height: CGFloat(rows) * (height + Self.captionHeight + gap) - gap)
    }

    func center(at index: Int) -> CGPoint {
        let row = index / columns
        let items = min(columns, count - row * columns)
        let offset = CGFloat(index % columns) - CGFloat(items - 1) / 2
        let height = thumbnail.height + Self.captionHeight
        return CGPoint(x: grid.width / 2 + offset * (thumbnail.width + Self.spacing),
                       y: height / 2 + CGFloat(row) * (height + Self.spacing))
    }
}
struct SidebarSectionBudget {
    var residents: Double; var favorites: Double
    static func resolve(height: Double) -> SidebarSectionBudget {
        // Reserve navigation, address, new-tab, footer, padding and at least
        // three ordinary rows. The two upper lists share the remaining space.
        let available = max(0, height - 330)
        let scale = min(1, available / 404)
        return SidebarSectionBudget(residents: 224 * scale, favorites: 180 * scale)
    }
}
extension PageLayout {
    static func tiled(_ ids: [UUID]) -> PageLayout? {
        guard (2...4).contains(ids.count), Set(ids).count == ids.count else { return nil }
        let pair = PageLayout.split(vertical: false, first: .page(ids[0]), second: .page(ids[1]))
        switch ids.count {
        case 2: return pair
        case 3: return .split(vertical: false, first: .page(ids[0]),
                              second: .split(vertical: true, first: .page(ids[1]), second: .page(ids[2])))
        default: return .split(vertical: true, first: pair,
                               second: .split(vertical: false, first: .page(ids[2]), second: .page(ids[3])))
        }
    }
    var transposed: PageLayout {
        guard case .split(let vertical, let first, let second) = self else { return self }
        return .split(vertical: !vertical, first: first.transposed, second: second.transposed)
    }
    // Equalize consecutive rows or columns. A perpendicular split occupies a
    // single slot, so the large pane of a three-page T stays half the window.
    private func slots(vertical: Bool) -> Int {
        guard case .split(let axis, let a, let b) = self, axis == vertical else { return 1 }
        return a.slots(vertical: vertical) + b.slots(vertical: vertical)
    }
    func evenFractions(in size: CGSize?) -> [String: Double] {
        guard case .split(let vertical, let a, let b) = self else { return [:] }
        let gap = TabDropGeometry.dividerThickness
        let left = Double(a.slots(vertical: vertical)), right = Double(b.slots(vertical: vertical))
        let bounds = size ?? minimumSize
        let available = max(1, (vertical ? bounds.height : bounds.width) - gap)
        // Each branch gets one gap less than its slot count.
        let unit = (available + 2 * gap) / (left + right)
        let first = max(0, unit * left - gap)
        var x = bounds, y = bounds
        if vertical { x.height = first; y.height = available - first }
        else { x.width = first; y.width = available - first }
        var result = a.evenFractions(in: x).merging(b.evenFractions(in: y)) { _, value in value }
        if left != right { result[storageKey] = first / available }
        return result
    }
    var dividerKeys: [String] {
        guard case .split(_, let first, let second) = self else { return [] }
        return [storageKey] + first.dividerKeys + second.dividerKeys
    }
    var storageKey: String {
        switch self {
        case .page(let id): return id.uuidString
        case .split(let vertical, let first, let second): return (vertical ? "v:" : "h:") + first.storageKey + "/" + second.storageKey
        }
    }
    var minimumSize: CGSize {
        switch self {
        case .page: return TabDropGeometry.minimumPane
        case .split(let vertical, let a, let b):
            let x = a.minimumSize, y = b.minimumSize
            return vertical ? CGSize(width: max(x.width, y.width), height: x.height + y.height + TabDropGeometry.dividerThickness)
                : CGSize(width: x.width + y.width + TabDropGeometry.dividerThickness, height: max(x.height, y.height))
        }
    }
}
struct Bookmark: Codable, Identifiable {
    var id = UUID(); var title: String; var url: String; var folder: String
    var engineID: String? = nil
    var folderPath: [String]? = nil
}
struct HistoryEntry: Codable, Identifiable { var id = UUID(); var title: String; var url: String; var date: Date }
struct BrowserSession: Codable {
    var version = 1
    var tabs: [SavedTab] = []
    var windows: [SavedWindow] = []
    var bookmarks: [Bookmark] = []
    var history: [HistoryEntry] = []
    var shortcuts: [BrowserShortcut]? = nil
    var extensions: [ImportedExtension]? = nil
    var closedTabs: [ClosedTab]? = nil
    var clearedTabBatches: [ClearedTabsBatch]? = nil
    var residentOrder: [ResidentReference]? = nil
    var residentTabs: [SavedTab]? = nil
    var downloads: [BrowserDownload]? = nil
    var libraryStoredSeparately: Bool? = nil
    var favoriteFolders: [FavoriteFolder]? = nil
    var archivedTabs: [ArchivedTab]? = nil
    var savedSplits: [SavedSplit]? = nil
    var readingList: [ReadingItem]? = nil
    var feeds: [FeedSubscription]? = nil
    var spaces: [BrowserSpace]? = nil
    var tabCollections: [SavedTabCollection]? = nil
}
struct FavoriteFolder: Codable, Identifiable, Equatable {
    static let maximumDepth = 3
    var id = UUID()
    var title: String
    var parentID: UUID? = nil
    var collapsed = false
    var githubRepository: String? = nil
    var githubSearch: GitHubPullSearch? = nil
    var isLive: Bool { githubRepository != nil || githubSearch != nil }

    static func repaired(_ folders: [Self]) -> [Self] {
        var ids = Set<UUID>()
        let unique = folders.filter { ids.insert($0.id).inserted }
        let byID = Dictionary(unique.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return unique.map { folder in
            var folder = folder
            var ancestors: Set<UUID> = [folder.id]
            var parentID = folder.parentID
            while let id = parentID {
                guard let parent = byID[id], ancestors.insert(id).inserted, ancestors.count <= maximumDepth else {
                    folder.parentID = nil
                    break
                }
                parentID = parent.parentID
            }
            return folder
        }
    }
}
struct GitHubRepository: Equatable {
    let path: String

    init?(_ input: String) {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let path: String
        if value.contains("://") {
            guard let url = URLComponents(string: value), url.scheme?.lowercased() == "https",
                  url.host?.lowercased() == "github.com", url.user == nil, url.password == nil,
                  url.port == nil, url.query == nil, url.fragment == nil,
                  url.percentEncodedPath.hasPrefix("/") else { return nil }
            path = String(url.percentEncodedPath.dropFirst())
        } else { path = value }
        let name = path.hasSuffix("/") ? String(path.dropLast()) : path
        let parts = name.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].count <= 39, parts[1].count <= 100,
              parts[0].range(of: "^[a-zA-Z0-9]+(-[a-zA-Z0-9]+)*$", options: .regularExpression) != nil,
              parts[1].range(of: "^[a-zA-Z0-9_.-]+$", options: .regularExpression) != nil,
              parts[1] != ".", parts[1] != ".." else { return nil }
        self.path = name.lowercased()
    }
    var request: URLRequest {
        var url = URLComponents()
        url.scheme = "https"
        url.host = "api.github.com"
        url.path = "/repos/\(path)/pulls"
        url.queryItems = [URLQueryItem(name: "state", value: "open"), URLQueryItem(name: "sort", value: "updated"),
                          URLQueryItem(name: "direction", value: "desc"), URLQueryItem(name: "per_page", value: "20")]
        var request = URLRequest(url: url.url!, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("Suye", forHTTPHeaderField: "User-Agent")
        return request
    }
    func pullURL(_ number: Int) -> String { "https://github.com/\(path)/pull/\(number)" }
}
struct GitHubPullSearch: Codable, Equatable, Hashable {
    enum Mode: String, Codable, CaseIterable {
        case authored, reviewRequested, teamReview

        var title: String {
            switch self {
            case .authored: return "我创建的拉取请求"
            case .reviewRequested: return "等待我审查"
            case .teamReview: return "等待团队审查"
            }
        }
    }

    let mode: Mode
    let repository: String?
    let team: String?

    init?(mode: Mode, repository: String, team: String) {
        let repository = repository.trimmingCharacters(in: .whitespacesAndNewlines)
        let team = team.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let parsed = GitHubRepository(repository)
        guard repository.isEmpty || parsed != nil else { return nil }
        let parts = team.split(separator: "/", omittingEmptySubsequences: false)
        if mode == .teamReview {
            guard parts.count == 2, parts.allSatisfy(Self.validName) else { return nil }
        }
        self.mode = mode
        self.repository = parsed?.path
        self.team = mode == .teamReview ? team : nil
    }

    private static func validName(_ value: Substring) -> Bool {
        !value.isEmpty && value.utf8.count <= 100 && value.utf8.allSatisfy {
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
        }
    }

    static func apiRequest(path: String, token: String, query: [URLQueryItem] = []) -> URLRequest {
        var url = URLComponents()
        url.scheme = "https"
        url.host = "api.github.com"
        url.path = path
        if !query.isEmpty { url.queryItems = query }
        var request = URLRequest(url: url.url!, timeoutInterval: 15)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("Suye", forHTTPHeaderField: "User-Agent")
        return request
    }

    func request(login: String, token: String) -> URLRequest? {
        guard let validated = Self(mode: mode, repository: repository ?? "", team: team ?? ""),
              validated == self, Self.validName(login[...]) else { return nil }
        let qualifier: String
        switch mode {
        case .authored: qualifier = "author:" + login
        case .reviewRequested: qualifier = "review-requested:" + login
        case .teamReview: qualifier = "team-review-requested:" + (team ?? "")
        }
        let terms = ["is:pr", "is:open", qualifier] + (repository.map { ["repo:" + $0] } ?? [])
        return Self.apiRequest(path: "/search/issues", token: token, query: [
            URLQueryItem(name: "q", value: terms.joined(separator: " ")),
            URLQueryItem(name: "sort", value: "updated"),
            URLQueryItem(name: "per_page", value: "20")
        ])
    }
}
struct LivePullRequest: Decodable, Identifiable {
    let number: Int
    let title: String
    let html_url: String?
    var id: String { html_url ?? String(number) }

    var address: String? {
        guard let html_url, let url = URLComponents(string: html_url), url.scheme == "https",
              url.host == "github.com", url.port == nil, url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil else { return nil }
        let pieces = url.percentEncodedPath.split(separator: "/")
        guard pieces.count == 4, pieces[2] == "pull", Int(pieces[3]) == number,
              let repository = GitHubRepository(pieces[0] + "/" + pieces[1]) else { return nil }
        return repository.pullURL(number)
    }
}
private struct GitHubSearchResponse: Decodable { let items: [LivePullRequest] }
struct LiveFolderContent {
    var pulls: [LivePullRequest] = []
    var lastAttempt: Date?
    var retryAfter: Date?
    var loading = false
    var status = "正在等待刷新"

    mutating func accept(_ data: Data, response: URLResponse, now: Date = Date(), search: Bool = false) {
        guard let http = response as? HTTPURLResponse, http.url?.host == "api.github.com" else {
            status = "暂时无法获取拉取请求"
            return
        }
        let retry = http.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init)
        let remaining = http.value(forHTTPHeaderField: "X-RateLimit-Remaining")
        if http.statusCode == 429 || (http.statusCode == 403 && (remaining == "0" || retry != nil)) {
            let reset = http.value(forHTTPHeaderField: "X-RateLimit-Reset").flatMap(TimeInterval.init)
                .map { Date(timeIntervalSince1970: $0).timeIntervalSince(now) }
            retryAfter = now.addingTimeInterval(max(60, retry ?? reset ?? 600))
            status = "GitHub 限流，稍后再试"
        } else if search && [401, 403, 422].contains(http.statusCode) {
            pulls = []
            status = "GitHub 授权无效或无权读取匹配的仓库"
        } else if http.statusCode == 404 {
            status = "找不到公开仓库"
        } else if http.statusCode == 200, data.count <= 2_000_000 {
            let entries = search ? (try? JSONDecoder().decode(GitHubSearchResponse.self, from: data).items)
                : (try? JSONDecoder().decode([LivePullRequest].self, from: data))
            if let entries {
                var seen = Set<String>()
                pulls = Array(entries.filter { $0.number > 0 && (!search || $0.address != nil) && seen.insert($0.id).inserted }.prefix(20))
                status = pulls.isEmpty ? "暂无打开的拉取请求" : ""
            } else { status = "暂时无法获取拉取请求" }
        } else {
            status = "暂时无法获取拉取请求"
        }
    }
}
struct BrowserShortcut: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var url: String
    var mark: String
    var customIcon: ResidentIcon? = nil
    var favoriteRow: Bool? = nil
    var favoriteTitleIsCustom: Bool? = nil
    var favoriteCustomTitle: String? { favoriteTitleIsCustom == true ? title : nil }
    // Stable page identity, independent of redirects and subsequent navigation.
    var openedTabID: UUID? = nil
    var folderID: UUID? = nil
    var importedFromArc: Bool? = nil
    var isBuiltIn: Bool? = nil
    static let defaults = [
        BrowserShortcut(title: "Wikipedia", url: "https://www.wikipedia.org", mark: "W", isBuiltIn: true),
        BrowserShortcut(title: "GitHub", url: "https://github.com", mark: "chevron.left.forwardslash.chevron.right", isBuiltIn: true),
        BrowserShortcut(title: "MDN", url: "https://developer.mozilla.org", mark: "M", isBuiltIn: true),
        BrowserShortcut(title: "V8", url: "https://v8.dev", mark: "V8", isBuiltIn: true)
    ]
    // Local suggestions only; rendering the guide never contacts these websites.
    static let suggestions = [
        BrowserShortcut(title: "Google", url: "https://www.google.com", mark: "G"),
        BrowserShortcut(title: "百度", url: "https://www.baidu.com", mark: "度"),
        BrowserShortcut(title: "哔哩哔哩", url: "https://www.bilibili.com", mark: "哔"),
        BrowserShortcut(title: "YouTube", url: "https://www.youtube.com", mark: "play.fill"),
        BrowserShortcut(title: "飞书", url: "https://www.feishu.cn", mark: "paperplane.fill"),
        BrowserShortcut(title: "知乎", url: "https://www.zhihu.com", mark: "知")
    ] + defaults

    var isUnmodifiedBuiltIn: Bool {
        guard favoriteRow != true, importedFromArc != true, customIcon == nil else { return false }
        return isBuiltIn ?? Self.defaults.contains { $0.url == url && $0.title == title && $0.mark == mark }
    }

    var suggestionKey: String {
        guard var parts = URLComponents(string: url) else { return url }
        parts.host = parts.host?.lowercased()
        if parts.host?.hasPrefix("www.") == true { parts.host = String(parts.host!.dropFirst(4)) }
        if parts.path == "/" { parts.path = "" }
        return parts.string ?? url
    }
    func matchesSuggestion(_ site: BrowserShortcut) -> Bool {
        favoriteRow != true && (site.importedFromArc == true ? url == site.url : suggestionKey == site.suggestionKey)
    }
}
enum ResidentReference: Codable, Hashable, Identifiable {
    case shortcut(UUID)
    case tab(UUID)
    var id: String { switch self { case .shortcut(let id): return "shortcut:" + id.uuidString; case .tab(let id): return "tab:" + id.uuidString } }
    var value: UUID { switch self { case .shortcut(let id), .tab(let id): return id } }
}
enum ResidentIcon: Codable, Equatable {
    case symbol(String)
    case text(String)
    case image(Data)
}
struct ResidentGridGeometry {
    static let sidebarInset: CGFloat = 16
    static let defaultHeight: CGFloat = 32
    static let spacing: CGFloat = 4
    let columns: Int
    let cellWidth: CGFloat
    let cellHeight: CGFloat

    init(width: CGFloat, height: CGFloat = Self.defaultHeight, spacing: CGFloat = Self.spacing) {
        // Keep at least three columns for large custom tiles on narrow sidebars.
        let minimumWidth = max(40, height)
        columns = max(3, Int((width + spacing) / (minimumWidth + spacing)))
        cellWidth = max(1, (width - CGFloat(columns - 1) * spacing) / CGFloat(columns))
        cellHeight = min(height, cellWidth)
    }
    // Screen coordinates have a bottom-left origin; insertion follows reading
    // order, including the empty cells after the final row.
    static func insertion(at point: CGPoint, cells: [(ResidentReference, CGRect)], spacing gap: CGFloat = ResidentGridGeometry.spacing) -> (before: ResidentReference?, rect: CGRect)? {
        let rows = cells.sorted { a, b in abs(a.1.midY - b.1.midY) > 4 ? a.1.midY > b.1.midY : a.1.minX < b.1.minX }
        guard let last = rows.last else { return nil }
        let next = rows.first { cell in
            point.y > cell.1.maxY + gap / 2 || (point.y >= cell.1.minY - gap / 2 && point.x < cell.1.midX)
        }
        let rect = next?.1 ?? last.1
        return (next?.0, CGRect(x: next == nil ? rect.maxX + 2 : rect.minX - 4, y: rect.minY + 4, width: 3, height: max(1, rect.height - 8)))
    }
}
struct ImportedExtension: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var version: String
    var folder: String? = nil
    var permissions: [String]? = nil
    var enabled: Bool? = nil
    var sourceID: String? = nil
    var pinnedToAddressBar: Bool? = nil
    var siteMatches: [String]? = nil
}
struct ExtensionSettings: Codable, Equatable {
    var enabled: Bool
    var pinnedToAddressBar: Bool

    init(_ extensionRecord: ImportedExtension) {
        enabled = extensionRecord.enabled != false
        pinnedToAddressBar = extensionRecord.pinnedToAddressBar == true
    }

    static func applying(_ settings: [String: Self]?, to records: [ImportedExtension]) -> [ImportedExtension] {
        records.map { record in
            guard let setting = settings?[record.id] else { return record }
            var record = record
            record.enabled = setting.enabled
            record.pinnedToAddressBar = setting.pinnedToAddressBar
            return record
        }
    }
}
struct SidebarAppearance: Codable, Equatable {
    static let editableTransparency = 0.0...1.0
    static let defaultColorHex = "9EAFCB"
    private static let defaultOpacity = 0.76
    private static let defaultGrain = 0.02

    var colorHex = Self.defaultColorHex
    var opacity = Self.defaultOpacity
    var grain = Self.defaultGrain
    var followPage = false
    // Optional additions preserve single-color themes saved by earlier builds.
    var gradientEnabled: Bool? = nil
    var gradientColorHex: String? = nil
    var gradientAngle: Double? = nil
    var themePoints: [ThemeColorPoint]? = nil
    var colorHarmony: String? = nil
    var usesGradient: Bool { !followPage && (themePoints == nil ? gradientEnabled == true : resolvedThemePoints.count > 1) }
    var resolvedThemePoints: [ThemeColorPoint] {
        if let themePoints { return Array(themePoints.filter { $0.isValid }.prefix(3)) }
        var points = [ThemeColorPoint(hex: colorHex)]
        if gradientEnabled == true { points.append(ThemeColorPoint(hex: resolvedGradientColorHex)) }
        return points
    }
    mutating func setThemePoints(_ points: [ThemeColorPoint], harmony: String? = nil) {
        themePoints = Array(points.filter { $0.isValid }.prefix(3))
        if let harmony { colorHarmony = harmony }
        colorHex = themePoints?.first?.hex ?? colorHex
        gradientEnabled = (themePoints?.count ?? 0) > 1
        gradientColorHex = themePoints?.dropFirst().first?.hex ?? gradientColorHex
        followPage = false
    }
    var resolvedGradientColorHex: String { gradientColorHex.flatMap { BrowserColor.rgb($0) == nil ? nil : $0 } ?? "527EF2" }
    var safeGradientAngle: Double { gradientAngle.flatMap { $0.isFinite ? min(360, max(0, $0)) : nil } ?? 45 }
    var safeOpacity: Double { opacity.isFinite ? min(1, max(0, opacity)) : Self.defaultOpacity }
    var backgroundTransparency: Double {
        get { 1 - safeOpacity }
        set { opacity = 1 - newValue }
    }
    var safeGrain: Double { grain.isFinite ? min(1, max(0, grain)) : Self.defaultGrain }
}

// Normalized picker positions, independent of view size. The coordinate/color
// relationship and harmony angles match the installed Zen 1.24b editor.
struct ThemeColorPoint: Codable, Equatable {
    var x: Double
    var y: Double
    var hex: String
    var mode: String
    var lightness: Double
    var isValid: Bool { x.isFinite && y.isFinite && lightness.isFinite && (0...1).contains(x) && (0...1).contains(y) && (0...1).contains(lightness) && BrowserColor.rgb(hex) != nil }
    init(hex: String) {
        self.hex = BrowserColor.rgb(hex) == nil ? SidebarAppearance.defaultColorHex : hex
        let hsl = ThemeColorMath.hsl(self.hex)
        let radius = min(0.5, (hsl.s < 0.001 ? hsl.l : 1 - hsl.s) * 194 / 360)
        x = 0.5 + cos(hsl.h * .pi / 180) * radius
        y = 0.5 + sin(hsl.h * .pi / 180) * radius
        mode = hsl.s < 0.001 ? "gray" : "custom"; lightness = hsl.l
    }
    init(x: Double, y: Double, mode: String = "auto", lightness: Double = 0.5) {
        self.x = x; self.y = y; self.mode = mode; self.lightness = lightness; hex = "000000"
        updateColor()
    }
    mutating func move(x: Double, y: Double) {
        guard x.isFinite, y.isFinite else { return }
        let dx = x - 0.5, dy = y - 0.5, distance = hypot(dx, dy)
        let scale = distance > 0.5 ? 0.5 / distance : 1
        self.x = min(1, max(0, 0.5 + dx * scale)); self.y = min(1, max(0, 0.5 + dy * scale))
        if mode == "custom" { mode = "explicit" }
        updateColor()
    }
    mutating func updateColor() {
        let dx = (x - 0.5) * 360, dy = (y - 0.5) * 360
        let distance = max(0, min(1, (hypot(dx, dy) - 0.2) / 194))
        var saturation = 1 - distance
        if mode == "auto" { saturation = 0.9 + distance * 0.1; lightness = (distance * 100).rounded() / 100 }
        if mode == "gray" { saturation = 0; lightness = (distance * 100).rounded() / 100 }
        hex = ThemeColorMath.hex(hue: atan2(dy, dx) * 180 / .pi, saturation: saturation, lightness: lightness)
    }
}
enum ThemeColorMath {
    static func hex(hue: Double, saturation: Double, lightness: Double) -> String {
        let h = (hue.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 60
        let s = min(1, max(0, saturation)), l = min(1, max(0, lightness))
        let c = (1 - abs(2 * l - 1)) * s, x = c * (1 - abs(h.truncatingRemainder(dividingBy: 2) - 1)), m = l - c / 2
        let rgb: [Double]
        switch h { case ..<1: rgb = [c,x,0]; case ..<2: rgb = [x,c,0]; case ..<3: rgb = [0,c,x]; case ..<4: rgb = [0,x,c]; case ..<5: rgb = [x,0,c]; default: rgb = [c,0,x] }
        return rgb.map { String(format: "%02X", Int((($0 + m) * 255).rounded())) }.joined()
    }
    static func hsl(_ hex: String) -> (h: Double, s: Double, l: Double) {
        guard let (r,g,b) = BrowserColor.rgb(hex) else { return (0,0,0.5) }
        let high = max(r,g,b), low = min(r,g,b), delta = high - low, l = (high + low) / 2
        guard delta > 0 else { return (0,0,l) }
        let h = high == r ? ((g-b) / delta).truncatingRemainder(dividingBy: 6) : high == g ? (b-r) / delta + 2 : (r-g) / delta + 4
        return ((h * 60 + 360).truncatingRemainder(dividingBy: 360), delta / (1 - abs(2*l-1)), l)
    }
    static func harmonized(_ points: [ThemeColorPoint], algorithm: String) -> [ThemeColorPoint] {
        guard let primary = points.first, points.count > 1 else { return points }
        let angles: [Double]
        switch algorithm {
        case "complementary": angles = [180]
        case "singleAnalogous": angles = [310]
        case "splitComplementary": angles = [150,210]
        case "analogous": angles = [50,310]
        case "triadic": angles = [120,240]
        default: return points
        }
        guard angles.count + 1 == points.count else { return points }
        let angle = atan2(primary.y - 0.5, primary.x - 0.5), radius = min(0.5, hypot(primary.x - 0.5, primary.y - 0.5))
        return [primary] + angles.map { offset in
            ThemeColorPoint(x: 0.5 + cos(angle + offset * .pi / 180) * radius,
                            y: 0.5 + sin(angle + offset * .pi / 180) * radius,
                            mode: primary.mode == "custom" ? "explicit" : primary.mode, lightness: primary.lightness)
        }
    }
}
enum BrowserColor {
    static func rgb(_ hex: String) -> (Double, Double, Double)? {
        let cleaned = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard cleaned.count == 6, cleaned.allSatisfy({ $0.isHexDigit }), let value = UInt32(cleaned, radix: 16) else { return nil }
        return (Double((value >> 16) & 255)/255, Double((value >> 8) & 255)/255, Double(value & 255)/255)
    }
}
enum BrowserAppIcon: String, CaseIterable, Identifiable {
    case dusk
    case mist

    var id: String { rawValue }
    var resourceName: String { self == .dusk ? "SuyeDusk" : "SuyeMist" }
    var titleKey: String { self == .dusk ? "深蓝紫" : "浅雾紫" }
}

enum SidebarDensity: String, CaseIterable {
    case compact, comfortable, custom
}

struct WindowBorderAppearance: Codable, Equatable {
    static let widthRange: ClosedRange<Double> = 1...24
    static let defaultWidth = 6.0
    var isVisible = true
    var width = Self.defaultWidth
    var colorHex: String?

    var resolvedWidth: Double { PreferencesData.bound(width, fallback: Self.defaultWidth, range: Self.widthRange) }
    var inset: Double { isVisible ? resolvedWidth : 0 }
}

struct PreferencesData: Codable {
    enum LaunchMode: String, Codable, CaseIterable {
        case restore, blank, websites
        var title: String {
            switch self {
            case .restore: return "继续上次的网页和布局"
            case .blank: return "打开地址输入框"
            case .websites: return "打开指定网页"
            }
        }
    }
    var extensionSettings: [String: ExtensionSettings]?
    var websitePreferences: WebsitePreferences?
    var siteAppearances: [String: SiteAppearance]? = nil
    var websites: WebsitePreferences { get { websitePreferences ?? WebsitePreferences() } set { websitePreferences = newValue } }
    var bookmarkPinnedToAddressBar: Bool? = nil
    var showsBookmarkAddressBarIcon: Bool { bookmarkPinnedToAddressBar != false }
    // nil belongs to a profile created before the welcome flow was introduced.
    var onboardingCompleted: Bool?
    var language = Locale.preferredLanguages.first?.hasPrefix("zh") == true ? "zh-Hans" : "en"
    var theme = "system"
    // Optional storage keeps older preference files compatible; unknown future
    // values also fall back without discarding the user's other settings.
    var appIcon: String?
    var selectedAppIcon: BrowserAppIcon { BrowserAppIcon(rawValue: appIcon ?? "") ?? .dusk }
    var restoreSession = true
    var launchMode: LaunchMode? = nil
    var launchPages: [String]? = nil
    var homePage: String? = nil
    var resolvedLaunchMode: LaunchMode { launchMode ?? (restoreSession ? .restore : .blank) }
    mutating func setLaunchMode(_ mode: LaunchMode) {
        launchMode = mode
        restoreSession = mode == .restore
    }
    static func webAddress(_ input: String) -> String? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= 8192, !text.contains(where: \.isWhitespace) else { return nil }
        let address = text.contains("://") ? text : "https://" + text
        guard let components = URLComponents(string: address), let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              ["https", "http"].contains(components.scheme?.lowercased() ?? ""),
              components.port.map({ (1...65535).contains($0) }) ?? true else { return nil }
        return components.url?.absoluteString
    }
    var zoom = 100
    var sidebarWidth = 252.0
    var sidebarFavoriteHeight: Double?
    var sidebarAppearance: SidebarAppearance?
    var windowBorderAppearance: WindowBorderAppearance?
    var windowBorder: WindowBorderAppearance {
        get { windowBorderAppearance ?? WindowBorderAppearance() }
        set { windowBorderAppearance = newValue }
    }
    var fullWidthWindowDrag: Bool?
    var enablesFullWidthWindowDrag: Bool {
        get { fullWidthWindowDrag ?? true }
        set { fullWidthWindowDrag = newValue }
    }
    var sidebarButtonPosition: SidebarButtonPosition?
    var tabSpacing: Double?
    var showTabCloseButton: Bool?
    var tabRowHeight: Double?
    var residentHeight: Double?
    var residentSpacing: Double?
    // Keep an explicit custom choice even when its dimensions match a preset.
    // Missing/unknown values retain dimension-based detection for older profiles.
    var sidebarDensity: String?
    var resolvedSidebarDensity: SidebarDensity {
        if sidebarDensity == SidebarDensity.custom.rawValue { return .custom }
        let dimensions = [resolvedResidentHeight, resolvedResidentSpacing, resolvedTabRowHeight, resolvedTabSpacing]
        if dimensions == [32, 4, 30, 1] || dimensions == [32, 6, 30, 1] || dimensions == [38, 6, 30, 1] { return .compact }
        if dimensions == [40, 8, 37, 6] { return .comfortable }
        return .custom
    }
    mutating func selectSidebarDensity(_ density: SidebarDensity) {
        sidebarDensity = density.rawValue
        guard density != .custom else { return }
        let compact = density == .compact
        residentHeight = compact ? ResidentGridGeometry.defaultHeight : 40
        residentSpacing = compact ? ResidentGridGeometry.spacing : 8
        tabRowHeight = compact ? 30 : 37
        tabSpacing = compact ? 1 : 6
    }
    var commandPanelStyle: FloatingPanelStyle?
    var previewPanelStyle: FloatingPanelStyle?
    var resolvedTabRowHeight: Double { Self.bound(tabRowHeight, fallback: 32, range: 28...40) }
    var resolvedResidentHeight: Double { Self.bound(residentHeight, fallback: ResidentGridGeometry.defaultHeight, range: 32...56) }
    var resolvedResidentSpacing: Double { Self.bound(residentSpacing, fallback: ResidentGridGeometry.spacing, range: 2...12) }
    var resolvedCommandPanelStyle: FloatingPanelStyle { commandPanelStyle ?? .command }
    var resolvedPreviewPanelStyle: FloatingPanelStyle { previewPanelStyle ?? .preview }
    static func bound(_ value: Double?, fallback: Double, range: ClosedRange<Double>) -> Double {
        guard let value, value.isFinite else { return fallback }; return min(range.upperBound, max(range.lowerBound, value))
    }
    var resolvedSidebarAppearance: SidebarAppearance { sidebarAppearance ?? SidebarAppearance() }
    var resolvedTabSpacing: Double { guard let value = tabSpacing, value.isFinite else { return 2 }; return min(16, max(0, value)) }
    var resolvedCloseButton: Bool { showTabCloseButton ?? false }
    var resolvedSidebarWidth: Double { sidebarWidth.isFinite ? min(360, max(210, sidebarWidth)) : 252 }
    var sidebarVisible = true
    var dragSplit = true
    var peek = true
    var browserOptions: BrowsingOptions?
    var browsing: BrowsingOptions { get { browserOptions ?? BrowsingOptions() } set { browserOptions = newValue } }
    var searchEngine = "Google"
    var downloadDirectory = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?.path ?? NSHomeDirectory() + "/Downloads"
    // The original askDownload key stored the old opt-out default as well as explicit choices.
    var downloadLocationPrompt: Bool?
    var askDownload: Bool {
        get { downloadLocationPrompt ?? false }
        set { downloadLocationPrompt = newValue }
    }
    var downloadOpenRules: [String: DownloadOpenDestination]?
}
enum SitePalette: String, Codable, CaseIterable, Identifiable {
    case original, paper, mist, charcoal
    var id: Self { self }
    var title: String {
        switch self {
        case .original: return "原始配色"
        case .paper: return "暖白"
        case .mist: return "雾松"
        case .charcoal: return "炭黑"
        }
    }
    var scheme: String? {
        switch self {
        case .original: return nil
        case .paper, .mist: return "light"
        case .charcoal: return "dark"
        }
    }
    fileprivate var colors: (background: String, foreground: String, link: String)? {
        switch self {
        case .original: return nil
        case .paper: return ("#f8f3e8", "#28241d", "#344b7c")
        case .mist: return ("#eaf3ee", "#172e25", "#205a47")
        case .charcoal: return ("#202226", "#eeeeea", "#aac8ff")
        }
    }
}
struct SiteAppearance: Codable, Equatable {
    enum Font: String, Codable, CaseIterable {
        case original, sans, serif, monospace

        var title: String {
            switch self {
            case .original: return "原始字体"
            case .sans: return "无衬线"
            case .serif: return "衬线"
            case .monospace: return "等宽"
            }
        }

        var css: String? {
            switch self {
            case .original: return nil
            case .sans: return "system-ui, sans-serif"
            case .serif: return "Georgia, serif"
            case .monospace: return "ui-monospace, monospace"
            }
        }
    }

    static let maximumHiddenElements = 32
    var palette: SitePalette = .original
    var hiddenSelectors: [String] = []
    var backgroundHex: String?
    var textHex: String?
    var linkHex: String?
    var font: Font?
    var fontPercent: Int?
    var stylesheet: String?
    var isEmpty: Bool {
        palette == .original && hiddenSelectors.isEmpty &&
            backgroundHex == nil && textHex == nil && linkHex == nil &&
            (font ?? .original) == .original && (fontPercent ?? 100) == 100 && (stylesheet ?? "").isEmpty
    }

    static func isPlainHex(_ value: String) -> Bool {
        value.utf8.count == 6 && value.utf8.allSatisfy { (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }
    }

    var hasValidCustomStyle: Bool {
        [backgroundHex, textHex, linkHex].compactMap { $0 }.allSatisfy(Self.isPlainHex) &&
            (80...150).contains(fontPercent ?? 100) && Self.isValidStylesheet(stylesheet ?? "")
    }

    static func isValidStylesheet(_ css: String) -> Bool {
        guard css.utf8.count <= 12_000, !css.contains("\\"),
              !css.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) && ![9, 10, 13].contains($0.value) }) else { return false }
        let normalized = css.replacingOccurrences(of: #"/\*[\s\S]*?\*/"#, with: "", options: .regularExpression)
        let external = #"(?i)@\s*(import|font-face)\b|\b(url|src|image|image-set|-webkit-image-set)\s*\("#
        return normalized.range(of: external, options: .regularExpression) == nil
    }

    func resolvedColor(_ key: KeyPath<Self, String?>, fallback: String) -> String {
        if let value = self[keyPath: key], Self.isPlainHex(value) { return "#" + value }
        let colors = palette.colors
        switch key {
        case \.backgroundHex: return colors?.background ?? fallback
        case \.textHex: return colors?.foreground ?? fallback
        case \.linkHex: return colors?.link ?? fallback
        default: return fallback
        }
    }

    static func isSafeSelector(_ selector: String) -> Bool {
        guard selector.utf8.count <= 1_024 else { return false }
        let parts = selector.components(separatedBy: " > ")
        guard !parts.isEmpty, parts.count <= 24 else { return false }
        return parts.enumerated().allSatisfy { index, part in
            let pattern = index == 0 && part.hasPrefix("#") ?
                "^#[A-Za-z_][A-Za-z0-9_-]{0,127}$" : "^[a-z][a-z0-9-]{0,63}:nth-of-type\\([1-9][0-9]{0,5}\\)$"
            return part.range(of: pattern, options: .regularExpression) == (part.startIndex..<part.endIndex)
        }
    }
    var css: String {
        var rules: [String] = []
        let background = resolvedColor(\.backgroundHex, fallback: "")
        let text = resolvedColor(\.textHex, fallback: "")
        let link = resolvedColor(\.linkHex, fallback: "")
        if !background.isEmpty { rules.append("html, body { background-color: \(background) !important; }") }
        if !text.isEmpty { rules.append("html, body, :is(main, article) :is(p, li, blockquote, h1, h2, h3, h4, h5, h6) { color: \(text) !important; }") }
        if !link.isEmpty { rules.append("a:any-link { color: \(link) !important; }") }
        if let family = font?.css {
            rules.append("html, body, :is(main, article) :is(p, li, blockquote, h1, h2, h3, h4, h5, h6) { font-family: \(family) !important; }")
        }
        if let size = fontPercent, size != 100, (80...150).contains(size) {
            rules.append("html { font-size: \(size)% !important; }")
        }
        if let stylesheet, Self.isValidStylesheet(stylesheet) { rules.append(stylesheet) }
        for selector in hiddenSelectors.filter(Self.isSafeSelector).prefix(Self.maximumHiddenElements) {
            rules.append(selector + " { display: none !important; }")
        }
        return rules.joined(separator: "\n")
    }
}
enum OnboardingPolicy {
    static func shouldPresent(completed: Bool?, existingProfile: Bool) -> Bool {
        completed == false || (completed == nil && !existingProfile)
    }
}
enum SidebarAddress {
    static func displayText(for address: String?, showsFullAddress: Bool) -> String? {
        guard let address, address != "about:blank" else { return nil }
        if showsFullAddress { return address }
        guard let url = URL(string: address), let host = url.host, !host.isEmpty else { return address }
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              host.prefix(4).lowercased() == "www." else { return host }
        let shortenedHost = host.dropFirst(4)
        guard shortenedHost.split(separator: ".").count >= 2 else { return host }
        return String(shortenedHost)
    }
}
enum AddressResolver {
    static func resolve(_ input: String, engine: String) -> String? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if value == "about:blank" { return value }
        if let url = URL(string: value), ["http", "https", "file"].contains(url.scheme?.lowercased() ?? "") { return url.absoluteString }
        if !value.contains(where: { $0.isWhitespace }), value.contains(".") || value.hasPrefix("localhost") || value.hasPrefix("127.0.0.1") {
            let local = value.hasPrefix("localhost") || value.hasPrefix("127.0.0.1")
            if let url = URL(string: (local ? "http://" : "https://") + value), url.host != nil { return url.absoluteString }
        }
        return search(value, engine: engine)
    }

    static func search(_ value: String, engine: String) -> String? {
        let bases = ["Google": "https://www.google.com/search", "Bing": "https://www.bing.com/search", "百度": "https://www.baidu.com/s", "DuckDuckGo": "https://duckduckgo.com/"]
        var components = URLComponents(string: bases[engine] ?? bases["Bing"]!)!
        components.queryItems = [URLQueryItem(name: engine == "百度" ? "wd" : "q", value: value)]
        return components.url?.absoluteString
    }
}
enum LocalFiles {
    static func defaultDirectory(in applicationSupport: URL) -> URL {
        let current = applicationSupport.appendingPathComponent("Suye", isDirectory: true)
        let legacy = applicationSupport.appendingPathComponent("Pace", isDirectory: true)
        var isDirectory: ObjCBool = false
        if !FileManager.default.fileExists(atPath: current.path),
           FileManager.default.fileExists(atPath: legacy.path, isDirectory: &isDirectory),
           isDirectory.boolValue {
            return legacy
        }
        return current
    }

    static let namedProfileID = CommandLine.arguments.first { $0.hasPrefix("--suye-profile-id=") }
        .flatMap { UUID(uuidString: String($0.dropFirst("--suye-profile-id=".count))) }
    private static let requestedProfileRoot: URL? = CommandLine.arguments.first { $0.hasPrefix("--suye-profile-root=") }.flatMap {
        let path = String($0.dropFirst("--suye-profile-root=".count))
        return path.hasPrefix("/") ? URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL : nil
    }
    static var profileRoot: URL { namedProfileID == nil ? directory : requestedProfileRoot ?? defaultDirectory(in: applicationSupport) }
    private static var applicationSupport: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0] }
    static func namedProfileDirectory(_ id: UUID, under root: URL) -> URL {
        root.appendingPathComponent("Profiles", isDirectory: true).appendingPathComponent(id.uuidString, isDirectory: true)
    }
    static var restartProfileArguments: [String] {
        if let id = namedProfileID { return ["--suye-profile-id=" + id.uuidString, "--suye-profile-root=" + profileRoot.path] }
        if let explicit = CommandLine.arguments.first(where: { $0.hasPrefix("--profile=") }) { return [explicit] }
        return []
    }

    static let directory: URL = {
        let argument = CommandLine.arguments.first { $0.hasPrefix("--profile=") }
        let variables = ProcessInfo.processInfo.environment
        let environment = variables["SUYE_PROFILE_DIR"] ?? variables["PACE_PROFILE_DIR"]
        let root = requestedProfileRoot ?? defaultDirectory(in: applicationSupport)
        let url = namedProfileID.map { namedProfileDirectory($0, under: root) }
            ?? argument.map { URL(fileURLWithPath: String($0.dropFirst(10)), isDirectory: true) }
            ?? environment.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? defaultDirectory(in: applicationSupport)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return url
    }()

    static func chromiumProfile(in profile: URL, bundleIdentifier: String? = Bundle.main.bundleIdentifier) throws
        -> (directory: URL, keychainAccount: String?) {
        let dedicated = profile.appendingPathComponent("Chromium-Suye", isDirectory: true)
        let legacy = profile.appendingPathComponent("Chromium", isDirectory: true)
        // The directory binds the profile to its keychain entry across launches.
        // Prefer dedicated data if both exist, for example after opening an older build.
        if try !profileEntryExists(dedicated) && profileEntryExists(legacy) {
            return (legacy, nil)
        }
        let qaIdentifier = bundleIdentifier.flatMap { $0.hasSuffix(".qa") ? $0 : nil }
        return (dedicated, qaIdentifier ?? "Suye")
    }

    private static func profileEntryExists(_ url: URL) throws -> Bool {
        do {
            _ = try FileManager.default.attributesOfItem(atPath: url.path)
            return true
        } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
            return false
        }
    }

    private final class FileState {
        let lock = NSRecursiveLock()
        var unreadable = false
        var blocked = false
    }
    private static let registryLock = NSLock()
    private static var fileStates: [String: FileState] = [:]
    private static var notices: [String] = []
    static var recoveryNotices: [String] {
        registryLock.lock(); defer { registryLock.unlock() }; return notices
    }
    private static func recordNotice(_ message: String) {
        registryLock.lock(); defer { registryLock.unlock() }
        if !notices.contains(message) { notices.append(message) }
    }
    private static func state(for name: String) -> FileState {
        registryLock.lock(); defer { registryLock.unlock() }
        if let state = fileStates[name] { return state }
        let state = FileState(); fileStates[name] = state; return state
    }
    static func read<T: Decodable>(_ type: T.Type, name: String) -> T? {
        let state = state(for: name)
        state.lock.lock(); defer { state.lock.unlock() }
        let url = directory.appendingPathComponent(name)
        let backup = directory.appendingPathComponent(name + ".bak")
        if let data = try? Data(contentsOf: url), let value = try? JSONDecoder().decode(type, from: data) { return value }
        let exists = FileManager.default.fileExists(atPath: url.path)
        if exists {
            state.unreadable = true
            // Keep the unreadable bytes for recovery. Never replace them with
            // defaults or promote them over a known-good backup.
            let preserved = directory.appendingPathComponent(name + ".unreadable-" + UUID().uuidString)
            do { try FileManager.default.copyItem(at: url, to: preserved) }
            catch {
                DiagnosticLog.shared.record(.error, "storage.recovery_copy_failed", ["store": name], error: error)
                state.blocked = true; recordNotice(name + ": " + error.localizedDescription); return nil
            }
        }
        if let data = try? Data(contentsOf: backup), let value = try? JSONDecoder().decode(type, from: data) {
            DiagnosticLog.shared.record(.warning, "storage.load_recovered", ["store": name])
            recordNotice(name + " → " + name + ".bak")
            return value
        }
        if exists {
            DiagnosticLog.shared.record(.error, "storage.load_failed", ["store": name])
            recordNotice(name)
        }
        return nil
    }
    static func replaceRecoveryCopies(name: String) throws {
        let state = state(for: name)
        state.lock.lock(); defer { state.lock.unlock() }
        let url = directory.appendingPathComponent(name)
        let data = try Data(contentsOf: url)
        _ = try JSONSerialization.jsonObject(with: data)
        let backup = directory.appendingPathComponent(name + ".bak")
        try data.write(to: backup, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path)
        for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            where file.lastPathComponent.hasPrefix(name + ".unreadable-") {
            try FileManager.default.removeItem(at: file)
        }
    }
    static func write<T: Encodable>(_ value: T, name: String) throws {
        let state = state(for: name)
        state.lock.lock(); defer { state.lock.unlock() }
        do {
            if state.blocked { throw CocoaError(.fileWriteNoPermission) }
            let data = try JSONEncoder().encode(value)
            let url = directory.appendingPathComponent(name)
            if !state.unreadable, let previous = try? Data(contentsOf: url),
               (try? JSONSerialization.jsonObject(with: previous, options: .fragmentsAllowed)) != nil {
                let backup = directory.appendingPathComponent(name + ".bak")
                try previous.write(to: backup, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path)
            }
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            state.unreadable = false
        } catch {
            DiagnosticLog.shared.record(.error, "storage.write_failed", ["store": name], error: error)
            throw error
        }
    }
}

// Optional envelope and keyed values allow future additions without dropping older preferences.
struct BrowsingOptions: Codable, Equatable {
    var flags: [String: Bool] = [:]
    var choices: [String: String] = [:]
    var engines: [SearchProvider] = []
    var shortcuts: [String: BrowserShortcutKey]?
    var recentSearches: [String]?
    var externalLinkRules: [ExternalLinkRule]?
    var externalLinkDestination: ExternalLinkDestination {
        get { ExternalLinkDestination(rawValue: choices["externalLinkDestination"] ?? "") ?? .currentWindow }
        set { choices["externalLinkDestination"] = newValue.rawValue }
    }
    var inactiveTabMode: InactiveTabMode {
        get { InactiveTabMode(rawValue: choices["inactiveTabMode"] ?? "") ?? .fold }
        set { choices["inactiveTabMode"] = newValue.rawValue }
    }
    var archiveInterval: AutoArchiveInterval {
        get { AutoArchiveInterval(rawValue: choices["archiveInterval"] ?? "") ?? .off }
        set { choices["archiveInterval"] = newValue.rawValue }
    }
    var sleepInterval: Int {
        get {
            let minutes = Int(choices["sleepInterval"] ?? "") ?? 0
            return [15, 30, 60].contains(minutes) ? minutes : 0
        }
        set { choices["sleepInterval"] = String(newValue) }
    }
    func enabled(_ option: BrowsingFlag) -> Bool {
        if let value = flags[option.rawValue] { return value }
        if option == .newTabOnTop, flags[BrowsingFlag.newTabAdjacent.rawValue] != nil { return false }
        return option.defaultValue
    }
    mutating func set(_ option: BrowsingFlag, _ value: Bool) { flags[option.rawValue] = value }
    func choice(_ key: String, default fallback: String) -> String { choices[key] ?? fallback }
    var doubleClickCloses: Bool { enabled(.doubleClickClose) }
    var previewModifier: String { choice("previewModifier", default: "shift") }
}
enum ExternalLinkDestination: String, Codable, CaseIterable, Identifiable {
    case currentWindow, quickWindow, newWindow
    var id: Self { self }
    var label: String {
        switch self {
        case .currentWindow: return "当前浏览窗口"
        case .quickWindow: return "临时浏览窗口"
        case .newWindow: return "新建浏览窗口"
        }
    }
}
struct ExternalLinkRule: Codable, Equatable, Identifiable {
    var domain: String
    var destination: ExternalLinkDestination
    var profileID: UUID? = nil
    var id: String { domain }
    static func normalizedDomain(_ input: String) -> String? {
        let input = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let name = input.hasSuffix(".") ? String(input.dropLast()) : input
        guard !name.isEmpty, name.count <= 253,
              !name.contains(where: { $0.isWhitespace || "/:@?#%[]\\".contains($0) }),
              let domain = URL(string: "https://" + name)?.host?.lowercased(), domain.utf8.count <= 253 else { return nil }
        let labels = domain.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.allSatisfy({ label in
            !label.isEmpty && label.utf8.count <= 63 && label.first != "-" && label.last != "-" &&
            label.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
        }) else { return nil }
        return domain
    }
    static func destination(for url: URL, options: BrowsingOptions) -> ExternalLinkDestination {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.host.flatMap(normalizedDomain) != nil else { return .currentWindow }
        return matchingDestination(for: url, options: options) ?? options.externalLinkDestination
    }
    static func matchingDestination(for url: URL, options: BrowsingOptions) -> ExternalLinkDestination? {
        matchingRule(for: url, options: options)?.destination
    }
    static func matchingRule(for url: URL, options: BrowsingOptions) -> ExternalLinkRule? {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host.flatMap(normalizedDomain) else { return nil }
        return (options.externalLinkRules ?? []).filter { host == $0.domain || host.hasSuffix("." + $0.domain) }
            .max { $0.domain.count < $1.domain.count }
    }
    static func isMeetingLink(_ url: URL) -> Bool {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host.flatMap(normalizedDomain) else { return false }
        let path = url.path.lowercased()
        if host == "meet.google.com" {
            return path.range(of: "^/[a-z]{3}-[a-z]{4}-[a-z]{3}/?$", options: .regularExpression) != nil
        }
        if host == "vc.feishu.cn" || host == "vc.larksuite.com" {
            return path.hasPrefix("/j/")
        }
        if host == "zoom.us" || host.hasSuffix(".zoom.us") || host == "zoom.com" || host.hasSuffix(".zoom.com") {
            return path == "/join" || ["/j/", "/my/", "/wc/join/"].contains(where: { path.hasPrefix($0) })
        }
        if ["teams.microsoft.com", "teams.cloud.microsoft", "teams.live.com"].contains(host) {
            return ["/l/meetup-join/", "/meet/"].contains(where: { path.hasPrefix($0) })
        }
        return false
    }
}
enum BrowsingFlag: String, CaseIterable {
    case tabHoverPreview, tabPageColor, fullAddress, compactHover, compactFlash, floatingSidebarButton, rememberDraft, newTabOverlay, newTabOnTop, newTabAdjacent
    case foregroundLinks, popupsInTabs, middleClickClose, doubleClickClose, recentTabCycle, skipUnloaded, skipPinned
    case recentOnClose, closeOnBack, resetPinnedOnOpen, previewPinnedLinks
    case suggestTabs, suggestBookmarks, suggestHistory, suggestClipboard, suggestRecentSearches, searchEngineSuggestions
    case iconSidebar, globalBrowsingShortcuts, automaticPictureInPicture, horizontalTabs, followSystemLowPowerMode
    var defaultValue: Bool {
        switch self {
        case .tabHoverPreview, .compactHover, .compactFlash, .newTabOverlay, .newTabOnTop, .foregroundLinks, .popupsInTabs,
             .middleClickClose, .recentTabCycle, .recentOnClose, .suggestTabs, .suggestBookmarks, .suggestHistory, .suggestRecentSearches, .searchEngineSuggestions: return true
        default: return false
        }
    }
}
struct SearchProvider: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var keyword: String
    var template: String
    var valid: Bool {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty, !keyword.isEmpty,
              !keyword.contains(where: { $0.isWhitespace }), template.contains("%s"),
              let url = URL(string: template.replacingOccurrences(of: "%s", with: "test")) else { return false }
        return url.scheme == "https" && url.host != nil
    }
    func resolve(_ query: String) -> String? {
        guard valid else { return nil }
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        guard let escaped = query.addingPercentEncoding(withAllowedCharacters: safe) else { return nil }
        return template.replacingOccurrences(of: "%s", with: escaped)
    }
}
extension AddressResolver {
    static func search(_ query: String, preferences: PreferencesData) -> String? {
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        let engine = preferences.searchEngine
        return preferences.browsing.engines.first(where: { $0.id.uuidString == engine })?.resolve(clean) ?? search(clean, engine: engine)
    }

    static func isAddress(_ value: String) -> Bool {
        let scheme = URL(string: value)?.scheme?.lowercased() ?? ""
        return value == "about:blank" || ["http", "https", "file"].contains(scheme) || (!value.contains(where: { $0.isWhitespace }) && (value.contains(".") || value.hasPrefix("localhost") || value.hasPrefix("127.0.0.1")))
    }
    static func resolve(_ input: String, preferences: PreferencesData) -> String? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let space = value.firstIndex(where: { $0.isWhitespace }),
           let engine = preferences.browsing.engines.first(where: { $0.keyword.caseInsensitiveCompare(String(value[..<space])) == .orderedSame }) {
            return engine.resolve(String(value[value.index(after: space)...]).trimmingCharacters(in: .whitespaces))
        }
        if let engine = preferences.browsing.engines.first(where: { $0.id.uuidString == preferences.searchEngine }) {
            if !isAddress(value) { return engine.resolve(value) }
        }
        return resolve(value, engine: preferences.searchEngine)
    }
}

struct BrowserShortcutKey: Codable, Equatable {
    var key: String
    // Portable bits: Command=1, Option=2, Shift=4, Control=8.
    var modifiers: Int
    static let unassigned = BrowserShortcutKey(key: "", modifiers: 0)
    var label: String {
        guard !key.isEmpty else { return "—" }
        return (modifiers & 8 != 0 ? "⌃" : "") + (modifiers & 2 != 0 ? "⌥" : "") + (modifiers & 4 != 0 ? "⇧" : "") + (modifiers & 1 != 0 ? "⌘" : "") + (key == "\t" ? "Tab" : key.uppercased())
    }
}
struct KeyboardAction: Identifiable {
    var title: String
    var key: String
    var modifiers = 1
    var storedID: String? = nil
    var id: String { storedID ?? title }
    var defaultKey: BrowserShortcutKey { BrowserShortcutKey(key: key, modifiers: modifiers) }
    static let toggleFavorite = KeyboardAction(title: "移入或移出固定区", key: "d", storedID: "移到收藏区")
    static let addBookmark = KeyboardAction(title: "添加书签…", key: "", modifiers: 0)
    static let pastePlainText = KeyboardAction(title: "粘贴为纯文本", key: "v", modifiers: 5)
    static let focusNextPane = KeyboardAction(title: "聚焦下一个分屏", key: "]", modifiers: 3)
    static let focusPreviousPane = KeyboardAction(title: "聚焦上一个分屏", key: "[", modifiers: 3)
    static let all: [KeyboardAction] = [
        .init(title: "新标签页", key: "t"), .init(title: "访问地址栏", key: "l"), .init(title: "新建窗口", key: "n"),
        .init(title: "转为标签", key: "o"),
        .init(title: "复制净化链接", key: "c", modifiers: 5, storedID: "复制网址"),
        .init(title: "关闭标签页", key: "w"), .init(title: "关闭窗口", key: "w", modifiers: 5),
        .init(title: "恢复最近关闭的标签", key: "t", modifiers: 5), .init(title: "显示或隐藏侧栏", key: "s"),
        .init(title: "刷新", key: "r"), .init(title: "在网页中查找", key: "f"), .init(title: "下一个匹配", key: "g"),
        .init(title: "上一个匹配", key: "g", modifiers: 5), .init(title: "打印网页…", key: "p"),
        .init(title: "放大网页", key: "+"), .init(title: "缩小网页", key: "-"), .init(title: "实际大小", key: "0"),
        .init(title: "访问历史记录", key: "h", modifiers: 5), .init(title: "管理书签…", key: "b", modifiers: 3),
        .init(title: "下载", key: "j", modifiers: 5), .init(title: "开发者工具", key: "i", modifiers: 3),
        .init(title: "撤销布局更改", key: "z", modifiers: 3), toggleFavorite, addBookmark, pastePlainText, focusNextPane, focusPreviousPane
    ]
    static func migratingFavorites(_ overrides: [String: BrowserShortcutKey]?) -> [String: BrowserShortcutKey]? {
        guard var keys = overrides else { return nil }
        let legacyBookmark = keys.removeValue(forKey: "收藏当前网页")
        if keys[addBookmark.id] == nil { keys[addBookmark.id] = legacyBookmark }
        if keys[addBookmark.id] == toggleFavorite.defaultKey { keys.removeValue(forKey: addBookmark.id) }
        // Keep intentional bindings for other commands when introducing the new default.
        if keys[toggleFavorite.id] == nil, conflict(toggleFavorite.defaultKey, for: toggleFavorite.id, overrides: keys) != nil {
            keys[toggleFavorite.id] = .unassigned
        }
        return keys.isEmpty ? nil : keys
    }
    static func conflict(_ candidate: BrowserShortcutKey, for action: String, overrides: [String: BrowserShortcutKey]) -> String? {
        guard !candidate.key.isEmpty else { return nil }
        if candidate.modifiers == 1 && ["q", "h", "m", "\t", " ", ",", "c", "x", "v", "a", "z", "1", "2", "3", "4", "5", "6", "7", "8", "9"].contains(candidate.key) { return "系统与编辑快捷键" }
        if candidate.key == "\t" && candidate.modifiers & 8 != 0 { return "切换最近使用的标签" }
        return all.first { $0.id != action && (overrides[$0.id] ?? $0.defaultKey) == candidate }?.title
    }
    static func preservingExistingShortcuts(_ overrides: [String: BrowserShortcutKey]?) -> [String: BrowserShortcutKey]? {
        guard var keys = supportedOverrides(overrides) else { return nil }
        for action in [pastePlainText, focusNextPane, focusPreviousPane] where keys[action.id] == nil {
            if conflict(action.defaultKey, for: action.id, overrides: keys) != nil { keys[action.id] = .unassigned }
        }
        return keys
    }
    static func supportedOverrides(_ overrides: [String: BrowserShortcutKey]?) -> [String: BrowserShortcutKey]? {
        guard let overrides else { return nil }
        let supportedIDs = Set(all.map(\.id))
        let keys = overrides.filter { supportedIDs.contains($0.key) }
        return keys.isEmpty ? nil : keys
    }
}


enum FloatingPanelPosition: String, Codable, CaseIterable, Identifiable {
    case top, center, leading, trailing, bottom
    var id: String { rawValue }
    var title: String { switch self { case .top: return "顶部"; case .center: return "居中"; case .leading: return "左侧"; case .trailing: return "右侧"; case .bottom: return "底部" } }
    var symbol: String { switch self { case .top: return "rectangle.topthird.inset.filled"; case .center: return "rectangle.center.inset.filled"; case .leading: return "rectangle.leadingthird.inset.filled"; case .trailing: return "rectangle.trailingthird.inset.filled"; case .bottom: return "rectangle.bottomthird.inset.filled" } }
}
enum FloatingPanelBackground: String, Codable, CaseIterable, Identifiable {
    case system, light, dark, custom
    var id: String { rawValue }
    var title: String { switch self { case .system: return "跟随系统"; case .light: return "浅雾"; case .dark: return "深夜"; case .custom: return "自定义" } }
}
struct FloatingPanelStyle: Codable, Equatable {
    var width: Double?
    var height: Double?
    var position: String?
    var background: String?
    var colorHex: String?
    var opacity: Double?
    var dimming: Double?
    var automaticPreviewSize: Bool?
    static let command = FloatingPanelStyle(width: 760, height: 440, position: "center", background: "system", opacity: 0.98, dimming: 0.10)
    static let preview = FloatingPanelStyle(width: 900, height: 640, position: "center", background: "system", opacity: 0.98, dimming: 0.22)
    static let previewActionSize: CGFloat = 30
    static let previewActionGap: CGFloat = 8
    var usesAutomaticPreviewSize: Bool {
        automaticPreviewSize ?? (width == Self.preview.width && height == Self.preview.height)
    }
    var safeWidth: Double { PreferencesData.bound(width, fallback: 560, range: 320...1100) }
    var safeHeight: Double { PreferencesData.bound(height, fallback: 440, range: 220...850) }
    var safeOpacity: Double { PreferencesData.bound(opacity, fallback: 0.98, range: 0.40...1) }
    var safeDimming: Double { PreferencesData.bound(dimming, fallback: 0.10, range: 0...0.50) }
    var safePosition: FloatingPanelPosition { FloatingPanelPosition(rawValue: position ?? "") ?? .center }
    var safeBackground: FloatingPanelBackground { FloatingPanelBackground(rawValue: background ?? "") ?? .system }
    var safeColor: String { BrowserColor.rgb(colorHex ?? "") != nil ? colorHex! : "E9E3F7" }
    func frame(in available: CGSize) -> CGRect {
        let margin = min(16, max(0, (min(available.width, available.height) - 1) / 2))
        let bounds = CGRect(origin: .zero, size: available).insetBy(dx: margin, dy: margin)
        let w = min(CGFloat(safeWidth), max(1, bounds.width))
        let h = min(CGFloat(safeHeight), max(1, bounds.height))
        var x = bounds.midX - w / 2, y = bounds.midY - h / 2
        switch safePosition { case .top: y = 72; case .bottom: y = bounds.maxY - h; case .leading: x = bounds.minX; case .trailing: x = bounds.maxX - w; case .center: break }
        return CGRect(x: min(max(bounds.minX, x), bounds.maxX - w), y: min(max(bounds.minY, y), bounds.maxY - h), width: w, height: h)
    }

    func previewFrame(in viewport: CGRect) -> CGRect {
        let sideRoom = Self.previewActionSize + Self.previewActionGap + 6
        let horizontalInset = min(sideRoom, max(0, (viewport.width - 1) / 2))
        let verticalInset = min(12, max(0, (viewport.height - 1) / 2))
        let bounds = viewport.insetBy(dx: horizontalInset, dy: verticalInset)
        let automatic = usesAutomaticPreviewSize
        let w = min(max(1, bounds.width), automatic ? max(1, floor(viewport.width * 0.83)) : safeWidth)
        let h = min(max(1, bounds.height), automatic ? max(1, floor(viewport.height * 0.85)) : safeHeight)

        let x: CGFloat
        switch safePosition {
        case .leading: x = bounds.minX
        case .trailing: x = bounds.maxX - w
        default: x = bounds.midX - w / 2
        }

        let y: CGFloat
        switch safePosition {
        case .top: y = bounds.minY
        case .bottom: y = bounds.maxY - h
        default: y = bounds.midY - h / 2
        }
        return CGRect(x: x, y: y, width: w, height: h)
    }

    func commandFrame(in available: CGSize, contentHeight: CGFloat) -> CGRect {
        var rect = frame(in: available)
        // Place the input from the configured bounds. Results use the space below it.
        rect.size.height = min(rect.height, contentHeight)
        return rect
    }
}

enum DownloadStatus: String, Codable { case running, paused, complete, failed, cancelled }
enum DownloadOpenDestination: String, Codable, CaseIterable, Identifiable {
    case system, finder, browser
    var id: Self { self }
    var title: String {
        switch self {
        case .system: return "系统默认应用"
        case .finder: return "在访达中显示"
        case .browser: return "在 Suye 中打开"
        }
    }
    static let browserFormats: Set<String> = ["pdf", "png", "jpg", "jpeg", "webp", "gif", "txt"]
    static func extensionKey(_ text: String) -> String? {
        let ext = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let key = ext.hasPrefix(".") ? String(ext.dropFirst()) : ext
        guard (1...12).contains(key.count),
              key.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) }) else { return nil }
        return key
    }
}
struct DownloadEngineIdentity: Codable, Equatable {
    let id: UInt32
    let started: Int64
}
struct BrowserDownload: Codable, Identifiable {
    var id = UUID()
    var engineID: UInt32?
    var engineStartMilliseconds: Int64?
    var restartResumeIdentity: DownloadEngineIdentity?
    var url: String
    var name: String
    var path = ""
    var received: Int64 = 0
    var total: Int64 = 0
    var status = DownloadStatus.running
    var resumable: Bool?
    var failure: String?
    var date = Date()
    // Older completed records have no open state.
    var opened: Bool?
    var isUnopened: Bool { status == .complete && opened == false }
    var isTransferring: Bool { status == .running || status == .paused }
    var liveIdentity: DownloadEngineIdentity? {
        guard let engineID, engineID > 0, let engineStartMilliseconds, engineStartMilliseconds > 0 else { return nil }
        return DownloadEngineIdentity(id: engineID, started: engineStartMilliseconds)
    }
}

enum SplitProportion {
    static func resolve(_ value: Double, length: Double, firstMinimum: Double, secondMinimum: Double) -> Double {
        guard length.isFinite, length > 0 else { return 0.5 }
        // A nested branch can need more than half the space. If the window
        // shrinks below both minima, keep every pane inside the content area.
        if firstMinimum + secondMinimum > length { return firstMinimum / (firstMinimum + secondMinimum) }
        let lower = firstMinimum / length, upper = 1 - secondMinimum / length
        return min(upper, max(lower, value.isFinite ? value : 0.5))
    }
}
struct ImportRequestState {
    private(set) var token: UUID?
    private(set) var kind = ""
    mutating func begin(kind: String) -> UUID { let id = UUID(); token = id; self.kind = kind; return id }
    func accepts(_ id: UUID, kind: String) -> Bool { token == id && self.kind == kind }
    mutating func invalidate() { token = nil }
}

struct SidebarButtonPosition: Codable, Equatable {
    var x: Double = 0
    var y: Double = 0
}
enum SidebarButtonGeometry {
    static let size: Double = 40
    private static func travel(in available: CGSize, fullScreen: Bool) -> CGRect {
        let left = min(8, max(0, available.width - size))
        let top = min(fullScreen ? 8 : 44, max(0, available.height - size))
        return CGRect(x: left, y: top, width: max(0, available.width - size - left - 8), height: max(0, available.height - size - top - 8))
    }
    static func frame(in available: CGSize, fullScreen: Bool, position: SidebarButtonPosition?) -> CGRect {
        let travel = travel(in: available, fullScreen: fullScreen), saved = position ?? SidebarButtonPosition()
        let x = saved.x.isFinite ? min(1, max(0, saved.x)) : 0
        let y = saved.y.isFinite ? min(1, max(0, saved.y)) : 0
        return CGRect(x: travel.minX + travel.width * x, y: travel.minY + travel.height * y, width: size, height: size)
    }
    static func clamp(_ origin: CGPoint, in available: CGSize, fullScreen: Bool) -> CGPoint {
        let bounds = travel(in: available, fullScreen: fullScreen)
        return CGPoint(x: min(bounds.maxX, max(bounds.minX, origin.x.isFinite ? origin.x : bounds.minX)),
                       y: min(bounds.maxY, max(bounds.minY, origin.y.isFinite ? origin.y : bounds.minY)))
    }
    static func position(for origin: CGPoint, in available: CGSize, fullScreen: Bool) -> SidebarButtonPosition {
        let bounds = travel(in: available, fullScreen: fullScreen), point = clamp(origin, in: available, fullScreen: fullScreen)
        return SidebarButtonPosition(x: bounds.width > 0 && point.x > bounds.minX + 24 ? (point.x - bounds.minX) / bounds.width : 0,
                                     y: bounds.height > 0 ? (point.y - bounds.minY) / bounds.height : 0)
    }
}

// Website policies use exact origins: scheme and non-default port are part of identity.
enum WebsitePermission: String, Codable, CaseIterable, Identifiable {
    case camera, microphone, location, notifications, clipboard, localNetwork, loopbackNetwork, popups
    var id: String { rawValue }
    var title: String {
        switch self {
        case .camera: return "摄像头"
        case .microphone: return "麦克风"
        case .location: return "位置"
        case .notifications: return "通知"
        case .clipboard: return "读取剪贴板"
        case .localNetwork: return "访问本地网络"
        case .loopbackNetwork: return "访问此 Mac 上的服务"
        case .popups: return "弹出窗口"
        }
    }
}
enum WebsiteOrigin {
    static func parse(_ input: String) -> String? {
        guard var parts = URLComponents(string: input.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.host?.lowercased(), !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.port.map({ (0...65535).contains($0) }) != false else { return nil }
        parts.scheme = scheme; parts.host = host
        if parts.port == (scheme == "https" ? 443 : 80) { parts.port = nil }
        parts.path = ""; parts.query = nil; parts.fragment = nil
        return parts.url?.absoluteString
    }
}
struct WebsitePreferences: Codable, Equatable {
    enum SecureDNS: String, Codable, CaseIterable {
        case system, automatic, cloudflare, google
        var title: String {
            switch self {
            case .system: return "使用系统 DNS"
            case .automatic: return "自动使用安全 DNS"
            case .cloudflare: return "Cloudflare"
            case .google: return "Google Public DNS"
            }
        }
    }
    var rules: [String: [String: String]] = [:]
    var defaults: [String: String] = [:]
    var blockThirdPartyCookies: Bool?
    var blockKnownTrackers: Bool?
    var contentBlockingExceptions: [String]?
    var sleepExceptions: [String]?
    var thirdPartyCookieExceptions: [String]?
    var sessionOnlyCookies: Bool?
    var clearWebsiteDataOnQuit: Bool?
    var requireHTTPS: Bool?
    var secureDNS: SecureDNS?
    var externalProtocols: [String: String]?
    var appearance = "system"
    var languages: [String] = []
    var recordHistory = true
    var resetPinnedOnStartup = false
    init() {}
    private enum CodingKeys: String, CodingKey {
        case rules, defaults, blockThirdPartyCookies, appearance, languages, recordHistory, resetPinnedOnStartup
        case blockKnownTrackers, contentBlockingExceptions, sleepExceptions, thirdPartyCookieExceptions, sessionOnlyCookies, clearWebsiteDataOnQuit, externalProtocols
        case requireHTTPS, secureDNS
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rules = try c.decodeIfPresent([String: [String: String]].self, forKey: .rules) ?? [:]
        defaults = try c.decodeIfPresent([String: String].self, forKey: .defaults) ?? [:]
        blockThirdPartyCookies = try c.decodeIfPresent(Bool.self, forKey: .blockThirdPartyCookies)
        blockKnownTrackers = try c.decodeIfPresent(Bool.self, forKey: .blockKnownTrackers)
        contentBlockingExceptions = try c.decodeIfPresent([String].self, forKey: .contentBlockingExceptions)
        sleepExceptions = try c.decodeIfPresent([String].self, forKey: .sleepExceptions)
        thirdPartyCookieExceptions = try c.decodeIfPresent([String].self, forKey: .thirdPartyCookieExceptions)
        sessionOnlyCookies = try c.decodeIfPresent(Bool.self, forKey: .sessionOnlyCookies)
        clearWebsiteDataOnQuit = try c.decodeIfPresent(Bool.self, forKey: .clearWebsiteDataOnQuit)
        requireHTTPS = try c.decodeIfPresent(Bool.self, forKey: .requireHTTPS)
        secureDNS = try c.decodeIfPresent(SecureDNS.self, forKey: .secureDNS)
        externalProtocols = try c.decodeIfPresent([String: String].self, forKey: .externalProtocols)
        appearance = try c.decodeIfPresent(String.self, forKey: .appearance) ?? "system"
        languages = try c.decodeIfPresent([String].self, forKey: .languages) ?? []
        recordHistory = try c.decodeIfPresent(Bool.self, forKey: .recordHistory) ?? true
        resetPinnedOnStartup = try c.decodeIfPresent(Bool.self, forKey: .resetPinnedOnStartup) ?? false
    }
    var resolvedAppearance: String { ["system", "light", "dark"].contains(appearance) ? appearance : "system" }
    var resolvedLanguages: [String] {
        let source = languages.isEmpty ? Locale.preferredLanguages : languages
        var seen = Set<String>()
        var result: [String] = []
        for language in source {
            // Feishu Minutes falls back to English when macOS sends zh-Hans-CN.
            let code = language.caseInsensitiveCompare("zh-Hans-CN") == .orderedSame ? "zh-CN" : language
            guard code.range(of: #"^[A-Za-z]{2,3}(-[A-Za-z0-9]{2,8}){0,3}\z"#, options: .regularExpression) != nil,
                  seen.insert(code.lowercased()).inserted else { continue }
            let candidate = result + [code]
            guard Self.acceptLanguageByteCount(candidate) <= 128 else { break }
            result = candidate
        }
        return result.isEmpty ? ["en-US"] : result
    }
    static func acceptLanguageByteCount(_ languages: [String]) -> Int {
        // Chromium adds each missing primary subtag and serializes every range
        // after the first with a comma and a six-byte quality weight.
        var ranges = Set(languages)
        for code in languages {
            if let primary = code.split(separator: "-").first { ranges.insert(String(primary)) }
        }
        return ranges.reduce(max(0, ranges.count - 1) * 7) { $0 + $1.utf8.count }
    }
    func policy(_ kind: WebsitePermission, origin: String? = nil) -> String {
        if let origin, let valid = WebsiteOrigin.parse(origin), let rule = rules[valid]?[kind.rawValue], ["allow", "block"].contains(rule) { return rule }
        return defaults[kind.rawValue] == "block" || (kind == .popups && defaults[kind.rawValue] != "allow") ? "block" : kind == .popups ? "allow" : "ask"
    }
    mutating func setPolicy(_ policy: String, kind: WebsitePermission, origin: String? = nil) {
        guard ["allow", "block", "ask", "default"].contains(policy) else { return }
        if let origin {
            guard let origin = WebsiteOrigin.parse(origin) else { return }
            if policy == "default" || policy == "ask" { rules[origin]?[kind.rawValue] = nil }
            else { rules[origin, default: [:]][kind.rawValue] = policy }
            if rules[origin]?.isEmpty == true { rules[origin] = nil }
        } else if kind == .popups || policy != "allow" { defaults[kind.rawValue] = policy }
    }
}
enum BrowsingDataPeriod: String, CaseIterable, Identifiable {
    case hour, day, week, month, all
    var id: String { rawValue }
    var title: String { switch self { case .hour: return "最近一小时"; case .day: return "最近一天"; case .week: return "最近七天"; case .month: return "最近四周"; case .all: return "所有时间" } }
    func since(now: Date = Date()) -> Date? {
        let seconds: Double
        switch self { case .hour: seconds = 3600; case .day: seconds = 86400; case .week: seconds = 604800; case .month: seconds = 2419200; case .all: return nil }
        return now.addingTimeInterval(-seconds)
    }
}
