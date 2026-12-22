import Foundation

struct LocalSearchScope: Equatable {
    enum Source: String { case tabs, history, bookmarks }
    let source: Source
    let term: String

    init?(_ text: String) {
        let parts = text.split(maxSplits: 1, whereSeparator: \.isWhitespace)
        switch parts.first?.lowercased() {
        case "@tabs", "@标签": source = .tabs
        case "@history", "@历史": source = .history
        case "@bookmarks", "@书签": source = .bookmarks
        default: return nil
        }
        term = parts.count == 2 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
    }
}

struct LibrarySearchRow: Identifiable {
    var id: String
    var title: String
    var url: String
    var folder: String
    var date: Date?
    var hasRelatedHistory = false

    static func commandAddressKey(_ address: String) -> String {
        guard AddressCopyText.isWebLink(address),
              var url = URLComponents(string: AddressCopyText.cleanLink(address)),
              let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased() else { return address }
        url.scheme = scheme
        url.host = host
        if (scheme == "https" && url.port == 443) || (scheme == "http" && url.port == 80) { url.port = nil }
        if url.percentEncodedPath.isEmpty { url.percentEncodedPath = "/" }
        if url.percentEncodedQuery == "" { url.percentEncodedQuery = nil }
        // Text anchors and hash routes can open different content in the same document.
        if let fragment = url.fragment, !fragment.hasPrefix("/"), !fragment.hasPrefix("!"), !fragment.contains(":~:") {
            url.fragment = nil
        }
        return url.string ?? address
    }
}

// For presentation only. URL identity still determines which tab to switch to
// and which bookmark, if any, represents a visit.
struct CommandPageGroup: Hashable {
    let site: String
    let title: String

    init?(title: String, address: String) {
        guard let site = SiteSuggestions.site(for: address) else { return nil }
        self.site = site
        let name = Self.pageTitle(title, address: address) ?? site
        self.title = LibrarySearchQuery.normalize(name).filter { !$0.isWhitespace }
    }

    static func pageTitle(_ title: String, address: String) -> String? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != address else { return nil }
        if address.hasSuffix(trimmed), trimmed == SiteSuggestions.displayAddress(address) { return nil }
        return trimmed
    }
}

struct LibrarySearchPage {
    var rows: [LibrarySearchRow]
    var hasMore: Bool
}

/// Keep input and navigation independent of asynchronous library suggestions.
struct CommandSuggestionState {
    struct Query: Equatable {
        var text: String
        var includeBookmarks: Bool
        var includeHistory: Bool
    }
    private var rows: [LibrarySearchRow] = []
    private var query: Query?
    private var request: UUID?

    mutating func begin(_ next: Query) -> UUID {
        // Never execute rows belonging to an old query or a disabled source.
        if query != next { rows = [] }
        query = next
        let token = UUID(); request = token
        return token
    }
    @discardableResult
    mutating func complete(_ page: LibrarySearchPage, request token: UUID) -> Bool {
        guard request == token else { return false }
        rows = page.rows
        return true
    }
    func rows(for current: Query) -> [LibrarySearchRow] { query == current ? rows : [] }
    func isCurrent(_ token: UUID) -> Bool { request == token }
    mutating func invalidate() { request = nil }
}

enum SiteSuggestions {
    private static func pageTitle(_ row: LibrarySearchRow) -> String? {
        let title = row.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty,
              title.caseInsensitiveCompare(row.url) != .orderedSame,
              title.caseInsensitiveCompare(site(for: row.url) ?? "") != .orderedSame,
              title.caseInsensitiveCompare(URL(string: row.url)?.host ?? "") != .orderedSame else { return nil }
        return title
    }

    // Keep subdomains and nonstandard ports distinct; only the conventional www
    // alias is folded. Guessing a registrable domain would merge unrelated sites.
    static func site(for address: String) -> String? {
        guard let parts = URLComponents(string: address),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              var host = parts.host?.lowercased(), !host.isEmpty else { return nil }
        if host.hasSuffix(".") { host.removeLast() }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        let port = parts.port.flatMap { $0 == (scheme == "https" ? 443 : 80) ? nil : $0 }
        return host + (port.map { ":\($0)" } ?? "")
    }

    static func displayAddress(_ address: String) -> String? {
        guard var parts = URLComponents(string: address), site(for: address) != nil else { return nil }
        parts.user = nil; parts.password = nil
        let prefix = (parts.scheme ?? "https") + "://"
        return parts.string.map { $0.hasPrefix(prefix) ? String($0.dropFirst(prefix.count)) : $0 }
    }

    static func rank(_ history: [LibrarySearchRow], now: Date) -> [LibrarySearchRow] {
        let day: TimeInterval = 86400
        var sites: [String: [LibrarySearchRow]] = [:]
        for row in history {
            guard let date = row.date else { continue }
            let age = now.timeIntervalSince(date)
            guard age >= -300 && age <= 90 * day, let site = site(for: row.url) else { continue }
            sites[site, default: []].append(row)
        }
        // Count at most once in each half-hour window anchored to an actual
        // visit, so reloads across a wall-clock boundary still count just once.
        func score(_ rows: [LibrarySearchRow]) -> Double {
            var lastCounted: Date?
            var total = 0.0
            for row in rows.sorted(by: { $0.date! > $1.date! }) {
                let date = row.date!
                if let lastCounted, lastCounted.timeIntervalSince(date) < 1800 { continue }
                let weight = pow(0.5, max(0, now.timeIntervalSince(date)) / (14 * day))
                total += weight; lastCounted = date
            }
            return total
        }
        func newer(_ lhs: LibrarySearchRow, _ rhs: LibrarySearchRow) -> Bool {
            if lhs.date != rhs.date { return lhs.date! > rhs.date! }
            return lhs.url < rhs.url
        }
        let ranked = sites.map { site, visits -> (row: LibrarySearchRow, score: Double) in
            // Open an actual visited page, choosing its frequency/recency rather
            // than constructing a homepage which might not exist (intranets).
            let pages = Dictionary(grouping: visits, by: \.url).values.map { rows in
                (row: rows.max { newer($1, $0) }!, visits: rows, score: score(rows))
            }
            let best = pages.max {
                $0.score == $1.score ? newer($1.row, $0.row) : $0.score < $1.score
            }!
            var row = best.row
            // Keep the selected destination's real title. A later visit may
            // have saved only its address before the page finished loading.
            let namedVisit = best.visits.sorted(by: newer).lazy.compactMap(pageTitle).first
            row.id = "site:" + site; row.title = namedVisit ?? site
            row.date = visits.compactMap(\.date).max()
            return (row, score(visits))
        }.sorted {
            $0.score == $1.score ? newer($0.row, $1.row) : $0.score > $1.score
        }
        return ranked.map(\.row)
    }
}

struct LibrarySearchRevision: Equatable {
    var bookmarks: UInt64 = 0
    var history: UInt64 = 0
}

struct LibrarySearchQuery {
    private let terms: [String]

    init(_ text: String, matchAllWords: Bool = true) {
        let folded = Self.normalize(text.trimmingCharacters(in: .whitespacesAndNewlines))
        terms = matchAllWords ? folded.split(whereSeparator: { $0.isWhitespace }).map(String.init)
                              : (folded.isEmpty ? [] : [folded])
    }

    static func normalize(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
    }

    func matches(_ text: String) -> Bool { matchesIndexed(Self.normalize(text)) }
    func matchesIndexed(_ text: String) -> Bool { terms.allSatisfy { text.contains($0) } }
}

final class LibrarySearchService {
    // Only the serial search queue touches the index. A common title can match
    // thousands of visits, so parse a matching URL once per library revision.
    private final class IndexedRow {
        let row: LibrarySearchRow
        let search: String
        lazy var commandAddress = LibrarySearchRow.commandAddressKey(row.url)
        lazy var commandGroup = CommandPageGroup(title: row.title, address: row.url)

        init(row: LibrarySearchRow, search: String) {
            self.row = row
            self.search = search
        }
    }
    private let queue = DispatchQueue(label: "app.suye.library-search", qos: .userInitiated)
    private var bookmarkRevision: UInt64?
    private var historyRevision: UInt64?
    private var bookmarkRows: [IndexedRow] = []
    private var bookmarksByCommandAddress: [String: [IndexedRow]] = [:]
    private var historyRows: [IndexedRow] = []
    private var recommendations: (revision: UInt64, evaluatedAt: Date, fixedTime: Bool, rows: [LibrarySearchRow], total: Int)?
    @discardableResult
    func search(_ query: String, revision: LibrarySearchRevision, bookmarks: [Bookmark], history: [HistoryEntry],
                includeBookmarks: Bool, includeHistory: Bool, limit: Int, uniqueURLs: Bool = false, historyFirst: Bool = false,
                recommendSites: Bool = false, now: Date? = nil, debounce: Bool = true, commandBar: Bool = false, host: String? = nil,
                completion: @escaping (LibrarySearchPage) -> Void) -> DispatchWorkItem {
        let task = DispatchWorkItem { [self] in
            let matcher = LibrarySearchQuery(query, matchAllWords: commandBar)
            if recommendSites && query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let result = includeHistory ? recommendedSites(history, revision: revision.history, now: now, limit: limit) : LibrarySearchPage(rows: [], hasMore: false)
                DispatchQueue.main.async { completion(result) }
                return
            }
            if includeBookmarks && bookmarkRevision != revision.bookmarks {
                bookmarkRows = bookmarks.map { item in
                    IndexedRow(row: LibrarySearchRow(id: item.id.uuidString, title: item.title, url: item.url, folder: item.folder),
                               search: LibrarySearchQuery.normalize(item.title + "\n" + item.url + "\n" + item.folder))
                }
                bookmarksByCommandAddress = Dictionary(grouping: bookmarkRows, by: \.commandAddress)
                bookmarkRevision = revision.bookmarks
            }
            if includeHistory && historyRevision != revision.history {
                historyRows = history.sorted { $0.date > $1.date }.map { item in
                    IndexedRow(row: LibrarySearchRow(id: item.id.uuidString, title: item.title, url: item.url, folder: "", date: item.date),
                               search: LibrarySearchQuery.normalize(item.title + "\n" + item.url))
                }
                historyRevision = revision.history
            }
            var rows: [LibrarySearchRow] = []
            var more = false
            var seen = Set<String>()
            var historyGroups: [CommandPageGroup: Int] = [:]
            let groupHistory = commandBar && uniqueURLs && !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            var bookmarks = (includeBookmarks ? bookmarkRows : []).lazy.filter { matcher.matchesIndexed($0.search) }.makeIterator()
            var history = (includeHistory ? historyRows : []).lazy.filter { item in
                matcher.matchesIndexed(item.search) && (host == nil || URL(string: item.row.url)?.host?.lowercased() == host)
            }.makeIterator()
            var preferHistory = historyFirst
            while let item = preferHistory ? (history.next() ?? bookmarks.next()) : (bookmarks.next() ?? history.next()) {
                let key = uniqueURLs && commandBar ? item.commandAddress : item.row.url
                if uniqueURLs && !seen.insert(key).inserted { continue }
                var row = item.row
                if commandBar, uniqueURLs, includeBookmarks, item.row.date != nil,
                   let bookmark = bookmarksByCommandAddress[key]?.first(where: { matcher.matchesIndexed($0.search) }) {
                    row = bookmark.row
                }
                // Visits are newest first. Filter by the entire input before grouping
                // so a path or query parameter can still find an older destination.
                if groupHistory, row.date != nil, let group = item.commandGroup {
                    if let index = historyGroups[group] {
                        rows[index].hasRelatedHistory = true
                        continue
                    }
                    historyGroups[group] = rows.count
                }
                if rows.count >= limit { more = true; break }
                rows.append(row)
                if commandBar { preferHistory.toggle() }
            }
            let result = LibrarySearchPage(rows: rows, hasMore: more)
            DispatchQueue.main.async { completion(result) }
        }
        // Initial presentation and default suggestions have no typing burst to debounce.
        let delay = debounce && !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.08 : 0.0
        queue.asyncAfter(deadline: .now() + delay, execute: task)
        return task
    }

    private func recommendedSites(_ history: [HistoryEntry], revision: UInt64, now: Date?, limit: Int) -> LibrarySearchPage {
        let time = now ?? Date()
        let fixedTime = now != nil
        if let recommendations, recommendations.revision == revision, recommendations.fixedTime == fixedTime,
           recommendations.rows.count >= min(limit, recommendations.total) {
            let age = time.timeIntervalSince(recommendations.evaluatedAt)
            if fixedTime ? age == 0 : (0..<60).contains(age) {
                return LibrarySearchPage(rows: Array(recommendations.rows.prefix(limit)), hasMore: recommendations.total > limit)
            }
        }
        let rows = history.map { LibrarySearchRow(id: "", title: $0.title, url: $0.url, folder: "", date: $0.date) }
        let ranked = SiteSuggestions.rank(rows, now: time)
        recommendations = (revision, time, fixedTime, Array(ranked.prefix(max(limit, 5))), ranked.count)
        return LibrarySearchPage(rows: Array(ranked.prefix(limit)), hasMore: ranked.count > limit)
    }
}
