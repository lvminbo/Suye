import Foundation
import SQLite3

@main enum BrowserImportTests {
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("suye-import-tests-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        func write(_ value: String, _ file: URL) throws {
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(value.utf8).write(to: file)
        }
        let arcExport = root.appendingPathComponent("Arc Data Export.md")
        let arcMarkdown = """
            # Arc Data Export
            ## 设计
            ### Favorites
            - https://example.test/first?x=1#section
            ### Pinned Tabs
            - **资料/草稿**
              - [示例 **网页**](https://example.test/a_(b))
              - <https://example.test/second>
            - [同网址另一位置](https://example.test/first?x=1#section)
            - [Blocked](javascript:alert(1))
            - https://private:token@example.test/
            ## 新 Space
            https://example.test/last
            """
        try write(arcMarkdown, arcExport)
        let arcRows = try BrowserImportReader.records(at: arcExport, kind: .bookmarks)
        let arcBookmarks = BrowserImportReader.bookmarks(arcRows)
        precondition(arcBookmarks.map(\.url) == ["https://example.test/first?x=1#section", "https://example.test/a_(b)", "https://example.test/second", "https://example.test/first?x=1#section", "https://example.test/last"])
        precondition(arcBookmarks[0].folderPath == ["Arc", "设计", "Favorites"])
        precondition(arcBookmarks[1].title == "示例 网页" && arcBookmarks[1].folderPath == ["Arc", "设计", "Pinned Tabs", "资料/草稿"])
        precondition(arcBookmarks[3].folderPath == ["Arc", "设计", "Pinned Tabs"])
        precondition(arcBookmarks[4].folderPath == ["Arc", "新 Space"])
        precondition(BrowserImportReader.arcSidebarLinks(arcRows).map(\.role) == [.favorite, .pinned, .pinned, .pinned])
        precondition(BrowserImportReader.arcSidebarLinks(arcRows)[1].destinationPath == ["设计", "资料/草稿"])
        let unchangedArc = try String(contentsOf: arcExport, encoding: .utf8)
        precondition(unchangedArc == arcMarkdown)
        print("PASS: Arc Markdown links, names, order, nested folders, unsafe URL rejection and read-only source")
        let arcSidebar = root.appendingPathComponent("StorableSidebar.json")
        let sidebar = """
        {"sidebar":{"containers":[{}, {
          "topAppsContainerIDs":["global"],
          "spaces":["work",{"title":"Work","newContainerIDs":[{"pinned":{}},"pinned",{"unpinned":{}},"today"]}],
          "items":["global",{"childrenIds":["fav"]},"fav",{"data":{"tab":{"savedURL":"https://arc.example/fav","savedTitle":"Favorite"}}},
            "pinned",{"childrenIds":["folder"]},"folder",{"title":"Design","data":{"list":{}},"childrenIds":["p","folder"]},
            "p",{"title":"Custom title","data":{"tab":{"_0":{"savedURL":"https://arc.example/pin","savedTitle":"Original"}}}},
            "today",{"childrenIds":["t","unsafe"]},"t",{"data":{"tab":{"savedURL":"https://arc.example/today"}}},
            "unsafe",{"data":{"tab":{"savedURL":"file:///secret"}}}]
        }]}}
        """
        try write(sidebar, arcSidebar)
        let sidebarRows = try BrowserImportReader.records(at: arcSidebar, kind: .bookmarks)
        let sidebarLinks = BrowserImportReader.arcSidebarLinks(sidebarRows)
        precondition(sidebarLinks.map(\.role) == [.favorite, .pinned, .open])
        precondition(sidebarLinks[1].destinationPath == ["Work", "Design"])
        precondition(sidebarLinks[1].title == "Custom title" && BrowserImportReader.bookmarks(sidebarRows)[1].folderPath == ["Arc", "Work", "Pinned Tabs", "Design"])
        let unchangedSidebar = try String(contentsOf: arcSidebar, encoding: .utf8)
        precondition(unchangedSidebar == sidebar)
        let modernSidebar = """
        {"sidebar":{"containers":[{},{
          "topAppsContainerIDs":[{"default":{}},"global",{"custom":{"_0":{"directoryBasename":"Profile 1"}}},"personal"],
          "spaces":["work",{"title":"Work","containerIDs":["pinned","pin"]}],
          "items":[
            {"id":"global","childrenIds":["two","one"]},
            {"id":"personal","childrenIds":["one","three"]},
            {"id":"one","title":"","data":{"tab":{"savedURL":"https://arc.example/one","savedTitle":"First"}}},
            {"id":"two","title":"Renamed","data":{"tab":{"savedURL":"https://arc.example/two","savedTitle":"Second"}}},
            {"id":"three","data":{"tab":{"_0":{"savedURL":"https://arc.example/three","savedTitle":"Third"}}}},
            {"id":"pin","childrenIds":["one"]}
          ]
        }]}}
        """
        let modernFile = root.appendingPathComponent("modern/StorableSidebar.json")
        try write(modernSidebar, modernFile)
        let modernLinks = BrowserImportReader.arcSidebarLinks(try BrowserImportReader.records(at: modernFile, kind: .bookmarks))
        precondition(modernLinks.map(\.role) == [.favorite, .favorite, .favorite, .pinned])
        precondition(modernLinks.map(\.title) == ["Renamed", "First", "Third", "First"])
        precondition(modernLinks.last?.destinationPath == ["Work"])
        print("PASS: Arc sidebar JSON categorizes favorites, pinned and open tabs, retaining nested folder metadata and skipping cycles and unsafe URLs")
        func database(_ file: URL, _ sql: String, keepOpen: Bool = false) throws -> OpaquePointer? {
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            var db: OpaquePointer?
            precondition(sqlite3_open(file.path, &db) == SQLITE_OK)
            precondition(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK, String(cString: sqlite3_errmsg(db)))
            if !keepOpen { sqlite3_close(db); return nil }; return db
        }
        let home = root.appendingPathComponent("home")
        let chromeRoot = BrowserImportSource.chrome.roots(home: home)[0]
        let chrome = chromeRoot.appendingPathComponent("Default")
        try write(#"{"roots":{"bookmark_bar":{"type":"folder","name":"常用","children":[{"type":"url","name":"资料","url":"https://example.com"},{"type":"url","name":"Unsafe","url":"javascript:alert(1)"}]}}}"#, chrome.appendingPathComponent("Bookmarks"))
        let live = try database(chrome.appendingPathComponent("History"), "PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0; CREATE TABLE urls(id INTEGER PRIMARY KEY,url TEXT,title TEXT); CREATE TABLE visits(url INTEGER,visit_time INTEGER); INSERT INTO urls VALUES(1,'https://example.com','Example'); INSERT INTO visits VALUES(1,13344473600000000),(1,13344473601000000);", keepOpen: true)
        defer { sqlite3_close(live) }
        try write(#"{"roots":{}}"#, chromeRoot.appendingPathComponent("Profile 2/Bookmarks"))
        try write(#"{"profile":{"info_cache":{"Default":{"name":"个人"},"Profile 2":{"name":"工作"},"../../escape":{"name":"Reject"}}}}"#, chromeRoot.appendingPathComponent("Local State"))
        let discovery = BrowserProfileDiscovery.discover(.chrome, home: home)
        let profiles = discovery.profiles
        precondition(!discovery.accessDenied)
        precondition(Set(profiles.map(\.name)) == Set(["个人", "工作"]))
        let chosen = profiles.first { $0.name == "个人" }!
        precondition(chosen.availableKinds == [.bookmarks, .history])
        func contents(_ directory: URL) throws -> [String: Data] {
            var result: [String: Data] = [:]
            for file in try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) { result[file.lastPathComponent] = try Data(contentsOf: file) }
            return result
        }
        let before = try contents(chrome)
        let preview = BrowserImportReader.preview(chosen, kinds: Set(BrowserImportKind.allCases))
        precondition(preview.bookmarks.filter { !$0.url.isEmpty }.count == 1 && preview.bookmarks.last?.folderPath == ["常用"] && preview.history.count == 2)
        precondition(abs(preview.history[0].date.timeIntervalSince1970 - 1700000001) < 0.01)
        let after = try contents(chrome)
        precondition(after == before, "Source DB, WAL, SHM, bookmarks and directory entries must be byte-for-byte unchanged")
        print("PASS: Chromium multi-profile discovery, real WAL snapshot, Unicode folders, URL filtering and zero source writes")
        let merged = BrowserImportMerge.merge(bookmarks: preview.bookmarks, history: preview.history, incomingBookmarks: preview.bookmarks, incomingHistory: preview.history)
        precondition(merged.added.total == 0 && merged.history.count == 2)
        let partial = BrowserImportReader.preview(profiles.first { $0.name == "工作" }!, kinds: Set(BrowserImportKind.allCases))
        precondition(partial.items.first { $0.kind == .bookmarks }?.error == nil && partial.items.first { $0.kind == .history }?.error != nil)
        print("PASS: repeat imports are deduplicated, distinct visits survive, empty bookmarks and per-item failures stay explicit")

        let firefoxRoot = BrowserImportSource.firefox.roots(home: home)[0]
        let places = firefoxRoot.appendingPathComponent("Profiles/test.default/places.sqlite")
        _ = try database(places, "CREATE TABLE moz_places(id INTEGER PRIMARY KEY,url TEXT,title TEXT); CREATE TABLE moz_bookmarks(id INTEGER PRIMARY KEY,type INTEGER,parent INTEGER,title TEXT,fk INTEGER,position INTEGER); CREATE TABLE moz_historyvisits(place_id INTEGER,visit_date INTEGER); INSERT INTO moz_places VALUES(1,'https://mozilla.org','Mozilla'),(2,'javascript:alert(1)','Unsafe'); INSERT INTO moz_bookmarks VALUES(1,2,0,'',NULL,0),(2,2,1,'旅行',NULL,0),(3,1,2,'中文资料',1,0),(4,1,2,'Unsafe',2,1),(5,2,5,'Cycle',NULL,0),(6,1,5,'Cycle link',1,0); INSERT INTO moz_historyvisits VALUES(1,1700000000000000);")
        try write("[Profile0]\nName=Firefox 个人资料\nIsRelative=1\nPath=Profiles/test.default\n", firefoxRoot.appendingPathComponent("profiles.ini"))
        let firefox = BrowserProfileDiscovery.discover(.firefox, home: home).profiles
        precondition(firefox.count == 1 && firefox[0].name == "Firefox 个人资料")
        let foxPreview = BrowserImportReader.preview(firefox[0], kinds: Set(BrowserImportKind.allCases))
        precondition(foxPreview.bookmarks.filter { !$0.url.isEmpty }.count == 1 && foxPreview.bookmarks.contains { $0.folderPath == ["旅行"] } && !foxPreview.bookmarks.contains { $0.title == "Cycle link" } && foxPreview.history.count == 1)
        let safariRoot = BrowserImportSource.safari.roots(home: home)[0]
        try fm.createDirectory(at: safariRoot, withIntermediateDirectories: true)
        let safariPlist: [String: Any] = ["Children": [["WebBookmarkType": "WebBookmarkTypeList", "Title": "收藏夹", "Children": [["WebBookmarkType": "WebBookmarkTypeLeaf", "URLString": "https://apple.com", "URIDictionary": ["title": "Apple"]], ["WebBookmarkType": "WebBookmarkTypeLeaf", "URLString": "javascript:alert(1)"]]]]]
        try PropertyListSerialization.data(fromPropertyList: safariPlist, format: .binary, options: 0).write(to: safariRoot.appendingPathComponent("Bookmarks.plist"))
        _ = try database(safariRoot.appendingPathComponent("History.db"), "CREATE TABLE history_items(id INTEGER PRIMARY KEY,url TEXT); CREATE TABLE history_visits(history_item INTEGER,title TEXT,visit_time REAL); INSERT INTO history_items VALUES(1,'https://apple.com'); INSERT INTO history_visits VALUES(1,'Apple',721692800);")
        let safari = BrowserProfileDiscovery.discover(.safari, home: home).profiles
        let safariPreview = BrowserImportReader.preview(safari[0], kinds: Set(BrowserImportKind.allCases))
        precondition(safariPreview.bookmarks.filter { !$0.url.isEmpty }.count == 1 && safariPreview.bookmarks.last?.folderPath == ["收藏夹"] && safariPreview.history.count == 1)
        precondition(safariPreview.history[0].date.timeIntervalSince1970 == 1700000000)
        print("PASS: Firefox profiles.ini, places bookmarks/folder cycles/history, Safari binary plist/history and unsafe URL rejection")
        for source in [BrowserImportSource.arc, .edge, .brave, .chromium] {
            let directory = source.roots(home: home)[0].appendingPathComponent("Default")
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            try fm.copyItem(at: chrome.appendingPathComponent("Bookmarks"), to: directory.appendingPathComponent("Bookmarks"))
            precondition(BrowserProfileDiscovery.discover(source, home: home).profiles.count == 1)
        }
        let arcRoot = BrowserImportSource.arc.roots(home: home)[1]
        try write(sidebar, arcRoot.appendingPathComponent("StorableSidebar.json"))
        let arcHistory = BrowserImportSource.arc.roots(home: home)[0].appendingPathComponent("Default/History")
        _ = try database(arcHistory, "CREATE TABLE urls(id INTEGER PRIMARY KEY,url TEXT,title TEXT); CREATE TABLE visits(url INTEGER,visit_time INTEGER); INSERT INTO urls VALUES(1,'https://arc.example/history','Arc history'); INSERT INTO visits VALUES(1,13344473600000000);")
        let arcProfiles = BrowserProfileDiscovery.discover(.arc, home: home).profiles
        precondition(arcProfiles.count == 2 && arcProfiles[0].isArcSidebar && arcProfiles[0].availableKinds == [.bookmarks])
        let sidebarPreview = BrowserImportReader.preview(arcProfiles[0], kinds: [.bookmarks])
        precondition(sidebarPreview.arcSidebar.map(\.role) == [.favorite, .pinned, .open])
        precondition(sidebarPreview.bookmarks.map(\.url) == ["https://arc.example/fav", "https://arc.example/pin"])
        let combined = BrowserImportReader.preview(arcProfiles[1], kinds: [.history], includingSidebar: arcProfiles[0])
        precondition(combined.history.map(\.url) == ["https://arc.example/history"])
        precondition(combined.bookmarks.map(\.url) == sidebarPreview.bookmarks.map(\.url))
        precondition(combined.sidebarProfileID == arcProfiles[0].id && combined.sidebarItem?.count == 2)
        let profileOnly = BrowserImportReader.preview(arcProfiles[1], kinds: [.history])
        precondition(profileOnly.history.count == 1 && profileOnly.bookmarks.isEmpty && profileOnly.arcSidebar.isEmpty)
        let zenRoot = BrowserImportSource.zen.roots(home: home)[0].appendingPathComponent("Profiles/zen.default")
        try fm.createDirectory(at: zenRoot, withIntermediateDirectories: true)
        try fm.copyItem(at: places, to: zenRoot.appendingPathComponent("places.sqlite"))
        precondition(BrowserProfileDiscovery.discover(.zen, home: home).profiles.count == 1)
        let missing = BrowserImportProfile(source: .chrome, directory: root.appendingPathComponent("Missing"), name: "missing")
        let unavailable = BrowserImportReader.preview(missing, kinds: Set(BrowserImportKind.allCases))
        precondition(!unavailable.hasRecords && unavailable.items.allSatisfy { $0.error != nil })
        var token = ImportRequestState(); let old = token.begin(kind: chosen.id); _ = token.begin(kind: missing.id)
        precondition(!token.accepts(old, kind: chosen.id)); token.invalidate(); precondition(token.token == nil)
        let accountHome = root.appendingPathComponent("AccountHome")
        let accountRoot = BrowserImportSource.chrome.roots(home: accountHome)[0]
        let accountProfile = accountRoot.appendingPathComponent("Default")
        let accountJSON = #"{"roots":{"bookmark_bar":{"type":"folder","name":"书签栏","children":[{"type":"url","name":"账号书签","url":"https://account.example/only"},{"type":"folder","name":"A/B","children":[{"type":"url","name":"重复","url":"https://account.example/shared"}]}]}}}"#
        try write(accountJSON, accountProfile.appendingPathComponent("AccountBookmarks"))
        let accountOnly = BrowserProfileDiscovery.discover(.chrome, home: accountHome).profiles
        precondition(accountOnly.count == 1 && accountOnly[0].availableKinds == [.bookmarks], "Account-only profiles must be discoverable and selectable")
        let accountBefore = try contents(accountProfile)
        let accountPreview = BrowserImportReader.preview(accountOnly[0], kinds: [.bookmarks])
        precondition(accountPreview.bookmarks.filter { !$0.url.isEmpty }.count == 2 && accountPreview.items[0].error == nil)
        precondition(accountPreview.bookmarks.contains { $0.folderPath == ["书签栏", "A/B"] }, "Slash folder names must remain one component")
        let accountAfter = try contents(accountProfile)
        precondition(accountAfter == accountBefore, "Account import must not modify the Chrome source")
        try write(accountJSON, accountProfile.appendingPathComponent("Bookmarks"))
        let mergedAccount = BrowserImportReader.preview(accountOnly[0], kinds: [.bookmarks])
        precondition(mergedAccount.bookmarks.filter { !$0.url.isEmpty }.count == 2, "Duplicate local/account entries must not double the preview")
        try write("{invalid", accountProfile.appendingPathComponent("Bookmarks"))
        let partialAccount = BrowserImportReader.preview(accountOnly[0], kinds: [.bookmarks])
        precondition(partialAccount.bookmarks.filter { !$0.url.isEmpty }.count == 2 && partialAccount.items[0].warning != nil)
        let encrypted = accountRoot.appendingPathComponent("Profile 1")
        try write("protected fixture", encrypted.appendingPathComponent("EncryptedAccountBookmarks2"))
        let protectedProfiles = BrowserProfileDiscovery.discover(.chrome, home: accountHome).profiles
        guard let encryptedProfile = protectedProfiles.first(where: { $0.name == "Profile 1" }) else {
            preconditionFailure("Protected profile missing from discovery: \(protectedProfiles.map(\.name))")
        }
        precondition(encryptedProfile.availableKinds == [.bookmarks])
        let protectedPreview = BrowserImportReader.preview(encryptedProfile, kinds: [.bookmarks])
        precondition(!protectedPreview.hasRecords && protectedPreview.items[0].error == BrowserImportFailure.protectedBookmarks.errorDescription,
                     "Protected data must ask for HTML export rather than reporting a successful empty import")
        try write("protected fixture", accountProfile.appendingPathComponent("EncryptedAccountBookmarks2"))
        let readableProtected = BrowserImportReader.preview(accountOnly[0], kinds: [.bookmarks])
        precondition(readableProtected.bookmarks.filter { !$0.url.isEmpty }.count == 2 && readableProtected.items[0].warning != nil)
        print("PASS: Chrome account-only discovery, local/account union, source immutability, duplicate suppression, partial failures and protected-data guidance")
        let channelHome = root.appendingPathComponent("ChannelHome")
        let betaRoot = channelHome.appendingPathComponent("Library/Application Support/Google/Chrome Beta")
        let absent = BrowserProfileDiscovery.discover(.chrome, home: channelHome)
        precondition(absent.profiles.isEmpty && !absent.accessDenied)
        try write(accountJSON, betaRoot.appendingPathComponent("Profile 4/AccountBookmarks"))
        try write(#"{"profile":{"info_cache":{"Profile 4":{"name":"工作"}}}}"#, betaRoot.appendingPathComponent("Local State"))
        let accountFile = betaRoot.appendingPathComponent("Profile 4/AccountBookmarks")
        if getuid() != 0 {
            try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: accountFile.path)
            let denied = BrowserProfileDiscovery.discover(.chrome, home: channelHome)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: accountFile.path)
            precondition(denied.profiles.isEmpty && denied.accessDenied, "A denied file must be distinguished from missing data")
        }
        let retried = BrowserProfileDiscovery.discover(.chrome, home: channelHome)
        precondition(!retried.accessDenied && retried.profiles.map(\.name) == ["工作 · Chrome Beta"])
        let betaPreview = BrowserImportReader.preview(retried.profiles[0], kinds: [.bookmarks])
        precondition(betaPreview.items.first?.count == 2)
        print("PASS: eight browser sources, Arc sidebar discovery, Chrome channel detection, denied/missing distinction and retry, stale/dismissed previews")
    }
}
