import Foundation

@main struct LibrarySearchTests {
    static func main() {
        precondition(LocalSearchScope("@Tabs  draft file")?.term == "draft file")
        precondition(LocalSearchScope("@书签")?.source == .bookmarks)
        precondition(LocalSearchScope("@history  搜索")?.source == .history)
        precondition(LocalSearchScope("@tabs.example.com") == nil)
        let service = LibrarySearchService()
        let bookmarks = [Bookmark(title: "Suye shared bookmark", url: "https://example.test/shared", folder: "资料"), Bookmark(title: "Suye bookmark", url: "https://example.test/bookmark", folder: "资料")]
        let history = [HistoryEntry(title: "Suye older visit", url: "https://example.test/shared", date: Date(timeIntervalSince1970: 1)), HistoryEntry(title: "Suye latest visit", url: "https://example.test/recent", date: Date(timeIntervalSince1970: 20)), HistoryEntry(title: "Suye shared visit", url: "https://example.test/shared", date: Date(timeIntervalSince1970: 10))]
        func search(_ query: String, bookmarksEnabled: Bool = true, historyEnabled: Bool = true, limit: Int = 40, historyFirst: Bool = true) -> LibrarySearchPage {
            var result: LibrarySearchPage?
            service.search(query, revision: .init(bookmarks: 1, history: 1), bookmarks: bookmarks, history: history, includeBookmarks: bookmarksEnabled, includeHistory: historyEnabled, limit: limit, uniqueURLs: true, historyFirst: historyFirst) { result = $0 }
            let deadline = Date().addingTimeInterval(5)
            while result == nil && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
            precondition(result != nil, "Search must finish asynchronously")
            return result!
        }
        let empty = search("")
        precondition(empty.rows.map(\.title) == ["Suye latest visit", "Suye shared visit", "Suye bookmark"])
        precondition(empty.rows[1].date != nil && empty.rows[2].date == nil, "History wins a shared URL before bookmark deduplication")
        let matching = search("SUYE")
        precondition(matching.rows.map(\.url) == empty.rows.map(\.url))
        let capped = search("Suye", limit: 2)
        precondition(capped.rows.map(\.url) == Array(empty.rows.prefix(2)).map(\.url) && capped.hasMore)
        precondition(search("Suye", bookmarksEnabled: false).rows.count == 2)
        precondition(search("Suye", historyEnabled: false).rows.map(\.title) == bookmarks.map(\.title))
        precondition(search("Suye", bookmarksEnabled: false, historyEnabled: false).rows.isEmpty)
        precondition(search("Suye", historyFirst: false).rows.first?.title == "Suye shared bookmark", "Existing bookmark-first callers retain their ordering")
        precondition(search("not-present").rows.isEmpty)
        print("PASS: empty and typed history-first suggestions, newest visit ordering, cross-source deduplication, limits and source switches")

        let opusBookmarks = [
            Bookmark(title: "Opus 編碼規範", url: "https://rfc.example/codec", folder: "Café"),
            Bookmark(title: "Opus RTP Payload", url: "https://rfc.example/payload", folder: ""),
            Bookmark(title: "Opus duplicate", url: "https://notes.example/recent", folder: "")
        ]
        let opusHistory = [
            HistoryEntry(title: "Opus RTP notes", url: "https://NOTES.example:443/recent?utm_source=share#intro", date: Date(timeIntervalSince1970: 20)),
            HistoryEntry(title: "Opus setup", url: "https://notes.example/setup", date: Date(timeIntervalSince1970: 10))
        ]
        func commandSearch(_ query: String, limit: Int = 40, bookmarks: [Bookmark] = opusBookmarks,
                           history: [HistoryEntry] = opusHistory, revision: UInt64 = 4) -> LibrarySearchPage {
            var result: LibrarySearchPage?
            service.search(query, revision: .init(bookmarks: revision, history: revision), bookmarks: bookmarks, history: history,
                           includeBookmarks: true, includeHistory: true, limit: limit, uniqueURLs: true,
                           debounce: false, commandBar: true) { result = $0 }
            let deadline = Date().addingTimeInterval(5)
            while result == nil && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
            return result!
        }
        precondition(commandSearch("ＯＰＵＳ").rows.map(\.title) ==
                     ["Opus 編碼規範", "Opus duplicate", "Opus RTP Payload", "Opus setup"],
                     "The command bar emits each URL once and prefers a matching bookmark to its visit")
        precondition(commandSearch("opus rtp notes").rows.first?.date == opusHistory[0].date,
                     "A bookmark that did not match must not hide a matching history result")
        precondition(commandSearch("codec 編碼 opu cafe").rows.first?.url == opusBookmarks[0].url,
                     "Every term can match a different indexed field, regardless of order or case")
        precondition(commandSearch("opu missing").rows.isEmpty && commandSearch("opuz").rows.isEmpty)
        precondition(commandSearch("opus", limit: 1).hasMore)
        let commandAddress = LibrarySearchRow.commandAddressKey
        precondition(commandAddress("https://Example.test:443#intro") == commandAddress("https://example.test/"))
        precondition(commandAddress("https://example.test/docs?page=2&utm_source=share") == commandAddress("https://example.test/docs?page=2"))
        precondition(commandAddress("https://example.test/docs?page=1") != commandAddress("https://example.test/docs?page=2"))
        precondition(commandAddress("https://example.test/#/reports") != commandAddress("https://example.test/#/settings"))
        precondition(commandAddress("https://example.test:8443/") != commandAddress("https://example.test/"))
        precondition(commandAddress("https://example.test/doc?signature=a&utm_source=share") != commandAddress("https://example.test/doc?signature=a"))
        print("PASS: command bar word matching, normalization, mixed sources, URL deduplication and limits")

        // This lands exactly on a wall-clock half-hour boundary. The reloads
        // below straddle it and must still count as one visit.
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func visit(_ url: String, days: Double, title: String = "VIA") -> HistoryEntry {
            HistoryEntry(title: title, url: url, date: now.addingTimeInterval(-days * 86400))
        }
        let reports = (1...60).map { visit("https://via.example/report/\($0)?view=full", days: Double($0), title: "VIA 报表") }
        let reportHistory = reports + [
            visit("https://www.via.example/report/61?view=compact&utm_source=mail", days: 0, title: " ＶＩＡ报表 "),
            visit("https://via.example/report/summary", days: 61, title: "VIA 汇总"),
            visit("https://team.via.example/report/1", days: 62, title: "VIA 报表"),
            visit("https://via.example:8443/report/1", days: 63, title: "VIA 报表"),
            visit("https://other.example/report/1", days: 64, title: "VIA 报表")
        ]
        func reportSearch(_ query: String, limit: Int = 40) -> LibrarySearchPage {
            commandSearch(query, limit: limit, bookmarks: [], history: reportHistory, revision: 5)
        }
        let grouped = reportSearch("via")
        precondition(grouped.rows.map(\.url) == reportHistory.suffix(5).map(\.url) && !grouped.hasMore,
                     "Only the newest matching visit per site and title survives, before applying the result limit")
        precondition(grouped.rows.filter(\.hasRelatedHistory).map(\.url) == [reportHistory[60].url])
        precondition(reportSearch("via.example/report", limit: 2).rows.map(\.title) == [" ＶＩＡ报表 ", "VIA 汇总"])
        precondition(reportSearch("via.example/report", limit: 2).hasMore)
        precondition(reportSearch("报表 /report/59").rows.map(\.url) == [reports[58].url])
        let filtered = reportSearch("via view=full", limit: 1)
        precondition(filtered.rows.map(\.url) == [reports[0].url] && !filtered.hasMore,
                     "Search suffixes before grouping, and never count hidden variants as more results")
        let savedReports = reports.prefix(2).map { Bookmark(title: $0.title, url: $0.url, folder: "") }
        let mixed = commandSearch("报表", bookmarks: savedReports, history: reports, revision: 6)
        precondition(mixed.rows.filter { $0.date == nil }.map(\.url) == savedReports.map(\.url))
        precondition(mixed.rows.compactMap(\.date) == [reports[2].date],
                     "Explicit bookmarks keep their own destinations and do not consume the history slot")
        let variants = [visit("https://via.example/docs?id=2", days: 0), visit("https://via.example/docs?id=1", days: 1),
                        visit("https://via.example/#/archived", days: 2)]
        func variantSearch(_ query: String) -> [String] {
            commandSearch(query, bookmarks: [], history: variants, revision: 7).rows.map(\.url)
        }
        precondition(variantSearch("via") == [variants[0].url])
        precondition(variantSearch("via id=1") == [variants[1].url] && variantSearch("archived") == [variants[2].url])
        let placeholders = [visit("https://via.example/new", days: 0, title: "https://via.example/new"),
                            visit("https://via.example/old", days: 1, title: "via.example/old"),
                            visit("https://via.example/start", days: 2, title: "")]
        precondition(commandSearch("via", bookmarks: [], history: placeholders, revision: 8).rows.map(\.url) == [placeholders[0].url])
        print("PASS: command history groups repeated titles by site after matching, preserves distinct sites and bookmarks, and fills past URL variants")

        let visits = [visit("https://via.example/work", days: 1), visit("https://via.example/work", days: 2),
                      visit("https://www.via.example/other?x=1", days: 3), visit("http://via.example:80/work#section", days: 4),
                      visit("https://via.example/new?x=2", days: 0.01), visit("https://recent.example/", days: 0),
                      visit("https://old.example/", days: 91), visit("https://future.example/", days: -3),
                      visit("file:///tmp/check.html", days: 0)]
            + (0..<50).map { visit("https://reload.example/\($0)", days: Double($0) / 86400) }
        func recommendations(_ query: String = "", enabled: Bool = true, limit: Int = 5) -> LibrarySearchPage {
            var result: LibrarySearchPage?
            // A new revision checks invalidation, not just the first cached index.
            service.search(query, revision: .init(bookmarks: 1, history: 2), bookmarks: bookmarks, history: visits,
                           includeBookmarks: true, includeHistory: enabled, limit: limit,
                           uniqueURLs: true, historyFirst: true, recommendSites: true, now: now) { result = $0 }
            let deadline = Date().addingTimeInterval(5)
            while result == nil && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
            precondition(result != nil)
            return result!
        }
        let sites = recommendations()
        precondition(sites.rows.map(\.id) == ["site:via.example", "site:recent.example", "site:reload.example"],
                     "Repeat visits beat a one-off latest page; reload bursts count once and old/future/internal pages are omitted")
        precondition(sites.rows.first?.url == "https://via.example/work", "Open the most used actual page, not the newest deep link or a fabricated root")
        precondition(Set(sites.rows.map(\.id)).count == sites.rows.count && sites.rows[0].id == "site:via.example")
        precondition(recommendations(enabled: false).rows.isEmpty, "Disabling history cannot leak default sites through bookmarks")
        let limitedSites = recommendations(limit: 2)
        precondition(limitedSites.rows.count == 2 && limitedSites.hasMore)
        let typed = recommendations("via.example")
        precondition(typed.rows.count == 4 && Set(typed.rows.map(\.title)) == ["VIA"], "Typing retains specific page titles and paths rather than site grouping")
        precondition(SiteSuggestions.site(for: "https://WWW.Example.com.:443/a?q=1") == "example.com")
        precondition(SiteSuggestions.site(for: "https://example.com:8443/a") == "example.com:8443")
        precondition(SiteSuggestions.site(for: "https://team.example.com") == "team.example.com")
        precondition(SiteSuggestions.site(for: "about:blank") == nil)
        precondition(SiteSuggestions.displayAddress("https://name:password@via.example/work?a=2") == "via.example/work?a=2",
                     "Visible destination details must omit embedded credentials")
        let decayed = SiteSuggestions.rank((0..<20).map {
            LibrarySearchRow(id: "old\($0)", title: "Old", url: "https://old.example/", folder: "", date: now.addingTimeInterval(-Double(65 + $0) * 86400))
        } + [LibrarySearchRow(id: "new", title: "New", url: "https://new.example/", folder: "", date: now)], now: now)
        precondition(decayed.first?.id == "site:new.example", "Long-unused sites decay below recent use")
        let named = SiteSuggestions.rank([
            LibrarySearchRow(id: "loading", title: "https://named.example/docs", url: "https://named.example/docs", folder: "", date: now),
            LibrarySearchRow(id: "named", title: "  使用指南 · 示例网站  ", url: "https://named.example/docs", folder: "", date: now.addingTimeInterval(-3600)),
            LibrarySearchRow(id: "other", title: "Other page", url: "https://named.example/other", folder: "", date: now.addingTimeInterval(-7200)),
            LibrarySearchRow(id: "blank", title: " \n ", url: "https://blank.example/", folder: "", date: now),
            LibrarySearchRow(id: "host", title: "www.host.example", url: "https://www.host.example/", folder: "", date: now)
        ], now: now)
        precondition(named.first?.title == "使用指南 · 示例网站" && named.first?.url == "https://named.example/docs",
                     "Use a real title from the same destination, including when the latest visit only saved its address")
        precondition(named.first(where: { $0.id == "site:blank.example" })?.title == "blank.example")
        precondition(named.first(where: { $0.id == "site:host.example" })?.title == "host.example")
        print("PASS: frequent sites display page names, preserve destinations and fall back safely for missing/loading titles")
        precondition(SiteSuggestions.rank([], now: now).isEmpty)
        var cleared: LibrarySearchPage?
        service.search("", revision: .init(bookmarks: 1, history: 3), bookmarks: bookmarks, history: [], includeBookmarks: true, includeHistory: true,
                       limit: 5, recommendSites: true, now: now) { cleared = $0 }
        let deadline = Date().addingTimeInterval(5)
        while cleared == nil && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
        precondition(cleared?.rows.isEmpty == true, "Clearing history invalidates site suggestions and does not substitute bookmarks")
        print("PASS: frequent sites combine frequency/recency, collapse www/path/query variants, suppress reload bursts, select real destinations and respect limits/source toggles")
        print("PASS: recommendation expiry/decay, stable identity, distinct subdomains/ports, credential-free address labels, typed page search and cleared-history invalidation")

        let emptyQuery = CommandSuggestionState.Query(text: "", includeBookmarks: true, includeHistory: true)
        var panel = CommandSuggestionState()
        let initial = panel.begin(emptyQuery)
        precondition(panel.rows(for: emptyQuery).isEmpty)
        panel.complete(sites, request: initial)
        precondition(panel.rows(for: emptyQuery).map(\.id) == sites.rows.map(\.id))
        let refresh = panel.begin(emptyQuery)
        precondition(panel.rows(for: emptyQuery).count == sites.rows.count, "Keep matching results during refresh")
        precondition(!panel.complete(LibrarySearchPage(rows: [], hasMore: false), request: initial), "An earlier callback must not clear the current suggestions")
        panel.complete(sites, request: refresh)
        let typedQuery = CommandSuggestionState.Query(text: "new query", includeBookmarks: true, includeHistory: true)
        precondition(panel.rows(for: typedQuery).isEmpty, "Old rows must be unusable even before SwiftUI dispatches the text change")
        let typedRequest = panel.begin(typedQuery)
        precondition(panel.rows(for: typedQuery).isEmpty)
        panel.complete(typed, request: typedRequest)
        let disabledQuery = CommandSuggestionState.Query(text: "new query", includeBookmarks: true, includeHistory: false)
        let disabled = panel.begin(disabledQuery)
        precondition(panel.rows(for: disabledQuery).isEmpty, "Disabling a source removes its actions immediately")
        panel.invalidate()
        precondition(!panel.complete(typed, request: disabled), "Closing the popup rejects in-flight callbacks")
        var noHistory = CommandSuggestionState()
        let noHistoryRequest = noHistory.begin(emptyQuery)
        noHistory.complete(LibrarySearchPage(rows: [], hasMore: false), request: noHistoryRequest)
        precondition(noHistory.rows(for: emptyQuery).isEmpty)
        print("PASS: stable command suggestions, stale-query/source rejection and dismiss invalidation")
    }
}
