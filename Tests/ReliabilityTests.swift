import Foundation
import AppKit

@main enum ReliabilityTests {
    static func pump(until condition: () -> Bool, timeout: Double = 15) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        precondition(condition(), "Asynchronous operation timed out")
    }
    static func main() throws {
        _ = NSApplication.shared
        let preferences = Preferences(), store = BrowserStore(preferences: preferences)
        store.newWindow(url: "https://example.org/a")
        let window = store.windows[0], a = window.active!
        store.newTab(url: "https://example.org/b", in: window)
        let b = window.active!
        store.split(b, beside: a, edge: .right)
        store.newTab(url: "https://example.org/c", in: window)
        let c = window.active!, object = store.tabs[c]
        store.newWindow(url: "https://example.org/d")
        let extra = store.windows.last!, d = extra.active!
        store.newWindow()
        let inputWindow = store.windows.last!
        store.undoLayout()
        precondition(window.groups.contains(.page(a)) && window.groups.contains(.page(b)))
        precondition(store.owner(of: c) === window && store.tabs[c] === object)
        precondition(store.owner(of: d) === extra && store.tabs.count == 4)
        precondition(store.windows.contains { $0 === inputWindow } && inputWindow.showCommand && inputWindow.ids.isEmpty, "Undo must preserve a later window awaiting its first URL")
        store.saveNow()
        let restored = BrowserStore(preferences: Preferences())
        precondition(Set(restored.windows.flatMap(\.ids)) == Set([a,b,c,d]), "Undo must preserve newly opened tabs/windows across restart")
        print("PASS: undo preserves later tabs, later windows, browser identity and restart ownership")

        store.beginQuitting()
        precondition(store.isQuitting)
        store.cancelQuitting()
        store.newTab(url: "https://example.org/after-cancel", in: window)
        let afterCancel = window.active!
        store.saveNow()
        precondition(!store.isQuitting && LocalFiles.read(BrowserSession.self, name: "Session.json")!.tabs.contains { $0.id == afterCancel })
        print("PASS: cancelled quit re-enables session persistence")
        let externalAddress = URL(string: "https://example.org/after-cancel")!
        var activatedWindow: UUID?
        store.activateWindow = { activatedWindow = $0 }
        let existingTabs = store.tabs.count
        store.openExternalURL(externalAddress, in: extra)
        precondition(window.active == afterCancel && activatedWindow == window.id && store.tabs.count == existingTabs)
        let secondAddress = URL(string: "https://example.org/from-terminal")!
        store.openExternalURL(secondAddress, in: extra)
        precondition(activatedWindow == extra.id && extra.active.flatMap { store.tabs[$0]?.url } == secondAddress.absoluteString)
        preferences.values.browsing.externalLinkDestination = .quickWindow
        store.openExternalURL(secondAddress, in: extra)
        let quick = store.windows.last!
        precondition(quick.isQuickLink)
        store.openExternalURL(secondAddress, in: extra)
        precondition(activatedWindow == quick.id && store.windows.last === quick)
        preferences.values.browsing.externalLinkDestination = .currentWindow
        quick.closing = true
        store.close(quick.active!)

        let picked = BrowserShortcut.suggestions[0]
        store.setSuggestedShortcut(picked, selected: true)
        let libraryShortcut = BrowserShortcut.defaults[1]
        precondition(store.editResident(.shortcut(libraryShortcut.id), title: "My GitHub", icon: nil))
        let openDefault = BrowserShortcut.defaults[0]
        store.openShortcut(openDefault, in: window)
        let existingDefaultTab = window.active!
        store.selectTab(afterCancel)
        let migration = [ArcSidebarLink(role: .favorite, url: "https://arc.example/fav", title: "Favorite"),
                         ArcSidebarLink(role: .favorite, url: "https://developer.mozilla.org", title: "Arc MDN"),
                         ArcSidebarLink(role: .pinned, url: "https://arc.example/pin", title: "Pinned", folderPath: ["Work", "Reference"]),
                         ArcSidebarLink(role: .pinned, url: "https://arc.example/pin", title: "Pinned again", folderPath: ["Home", "Reference"]),
                         ArcSidebarLink(role: .open, url: "https://arc.example/open", title: "Open")]
        precondition(store.importArcSidebar(migration) == [.favorite: 2, .pinned: 2, .open: 1])
        precondition(store.importArcSidebar(migration) == [:] && window.active == afterCancel)
        precondition(store.tabs[existingDefaultTab]?.url == openDefault.url && store.residentShortcut(for: existingDefaultTab) == nil)
        precondition(store.shortcuts.filter { $0.favoriteRow != true }.map(\.title) ==
                     ["My GitHub", picked.title, "Favorite", "Arc MDN"])
        let persisted = LocalFiles.read(BrowserSession.self, name: "Session.json")!
        precondition(persisted.shortcuts?.contains(where: { $0.url == migration[0].url && $0.importedFromArc == true }) == true)
        precondition(persisted.tabs.contains { $0.customTitle == "Pinned" && $0.pinnedURL == migration[2].url })
        precondition(persisted.tabs.contains { $0.url == migration[4].url && $0.pinned != true })
        let favoritePins = store.favoriteDefinitions.filter { $0.url == migration[2].url }
        precondition(favoritePins.count == 2 && store.residentItems.allSatisfy { item in
            if case .tab(let id) = item { return store.tabs[id]?.url != migration[2].url }
            return true
        })
        precondition(Set(favoritePins.map { store.favoriteFolderPath($0.folderID) }) == Set([["Work", "Reference"], ["Home", "Reference"]]))
        print("PASS: Arc sidebar import preserves selection, maps shortcut and tabs, and deduplicates retries")
        let additionalTile = ArcSidebarLink(role: .favorite, url: "https://arc.example/extra", title: "Extra Favorite")
        precondition(!store.bookmarkService.ready)
        var partialImport: (BrowserImportCounts?, [ArcSidebarRole: Int], String)?
        store.importBrowserData(bookmarks: [Bookmark(title: additionalTile.title, url: additionalTile.url, folder: "Arc")],
                                history: [], sidebar: [additionalTile]) { partialImport = ($0, $1, $2) }
        precondition(partialImport?.0?.total == 0 && partialImport?.1 == [.favorite: 1] && partialImport?.2.isEmpty == false)
        precondition(LocalFiles.read(BrowserSession.self, name: "Session.json")?.shortcuts?.contains {
            $0.url == additionalTile.url && $0.importedFromArc == true
        } == true)
        print("PASS: Arc tiles are saved even when Chromium bookmarks are temporarily unavailable")

        let sessionFile = LocalFiles.directory.appendingPathComponent("Session.json")
        let beforePrivate = try Data(contentsOf: sessionFile)
        let privateStore = BrowserStore(preferences: preferences, isPrivate: true)
        precondition(privateStore.windows.isEmpty && privateStore.tabs.isEmpty && privateStore.shortcuts.isEmpty)
        privateStore.newWindow(url: "https://private.example/visit")
        let privateWindow = privateStore.windows[0], privateID = privateWindow.active!
        privateStore.recordVisit(privateStore.tabs[privateID]!)
        precondition(!privateStore.canDrop(privateID, action: .tab(window: window.id, before: nil)))
        privateStore.close(privateID)
        precondition(privateStore.history.isEmpty && privateStore.closedTabs.isEmpty && privateStore.saveNow())
        let afterPrivate = try Data(contentsOf: sessionFile)
        precondition(beforePrivate == afterPrivate)
        print("PASS: private windows do not load or persist the normal browser session, history, closed tabs or cross-profile drags")

        var request = ImportRequestState()
        let old = request.begin(kind: "history")
        precondition(!request.accepts(old, kind: "bookmarks"))
        request.invalidate()
        precondition(!request.accepts(old, kind: "history"))
        let new = request.begin(kind: "bookmarks")
        precondition(!request.accepts(old, kind: "history") && request.accepts(new, kind: "bookmarks"))
        print("PASS: import rejects changed-type, stale-task and dismissed-panel results")

        for height in [550.0, 600, 780, 1000] {
            let budget = SidebarSectionBudget.resolve(height: height)
            precondition(budget.residents <= 224 && budget.favorites <= 180)
            precondition(height - budget.residents - budget.favorites >= 330)
        }
        let dual = PageLayout.page(a).inserting(b, beside: a, edge: .right)
        window.groups = [dual, .page(c), .page(afterCancel)]
        window.splitFractions[dual.storageKey] = 0.68
        window.savedFrame = SavedWindowFrame(CGRect(x: -1000, y: 80, width: 1100, height: 700))
        store.saveNow()
        let geometry = BrowserStore(preferences: Preferences()).windows.first { $0.id == window.id }!
        precondition(geometry.splitFractions[dual.storageKey] == 0.68 && geometry.savedFrame?.rect?.minX == -1000)
        precondition(SplitProportion.resolve(.nan, length: 1000, firstMinimum: 180, secondMinimum: 180) == 0.5)
        precondition(abs(SplitProportion.resolve(0.99, length: 1000, firstMinimum: 180, secondMinimum: 180) - 0.82) < 0.000001)
        print("PASS: short-sidebar budgets, split minimums and persisted split/window geometry")

        struct Recovery: Codable, Equatable { var value: Int }
        try LocalFiles.write(Recovery(value: 1), name: "Recovery.json")
        try LocalFiles.write(Recovery(value: 2), name: "Recovery.json")
        let recovery = LocalFiles.directory.appendingPathComponent("Recovery.json")
        let bad = Data("{\"wrong-schema\":3}".utf8)
        try bad.write(to: recovery)
        precondition(LocalFiles.read(Recovery.self, name: "Recovery.json") == Recovery(value: 1))
        let preserved = try FileManager.default.contentsOfDirectory(at: LocalFiles.directory, includingPropertiesForKeys: nil).filter { $0.lastPathComponent.hasPrefix("Recovery.json.unreadable-") }
        precondition(preserved.count == 1 && (try! Data(contentsOf: preserved[0])) == bad)
        try LocalFiles.write(Recovery(value: 3), name: "Recovery.json")
        precondition(LocalFiles.read(Recovery.self, name: "Recovery.json.bak") == Recovery(value: 1), "Unreadable primary cannot replace a valid backup")
        print("PASS: schema-corrupt primary preserved byte-for-byte, valid backup recovered and retained")

        store.history = (0..<100000).map { HistoryEntry(title: "网页 \($0)", url: "https://example.org/page/\($0)", date: Date(timeIntervalSince1970: Double(1700000000 + $0))) }
        store.bookmarks = [Bookmark(title: "Café 中文", url: "https://example.org/cafe", folder: "资料")]
        store.saveNow()
        let libraryURL = LocalFiles.directory.appendingPathComponent("Library.json")
        let before = try Data(contentsOf: libraryURL)
        let dateBefore = try FileManager.default.attributesOfItem(atPath: libraryURL.path)[.modificationDate] as! Date
        let start = CFAbsoluteTimeGetCurrent()
        store.selectTab(a); store.saveNow()
        let elapsed = CFAbsoluteTimeGetCurrent() - start
        let small = try Data(contentsOf: LocalFiles.directory.appendingPathComponent("Session.json"))
        precondition(small.count < 20000)
        precondition((try! Data(contentsOf: libraryURL)) == before)
        precondition((try! FileManager.default.attributesOfItem(atPath: libraryURL.path)[.modificationDate] as! Date) == dateBefore)
        precondition(BrowserStore(preferences: Preferences()).history.count == 100000)
        print("PASS: 100k history stays separate; ordinary save \(String(format: "%.4f", elapsed))s, session \(small.count) bytes, library untouched")
        var results: LibrarySearchPage?
        store.librarySearch.search("cafe 中文", revision: store.searchRevision, bookmarks: store.bookmarks, history: store.history, includeBookmarks: true, includeHistory: true, limit: 200) { results = $0 }
        pump(until: { results != nil })
        precondition(results!.rows.count == 1 && results!.rows.first!.title == "Café 中文")
        results = nil
        store.librarySearch.search("example.org/page", revision: store.searchRevision, bookmarks: store.bookmarks, history: store.history, includeBookmarks: false, includeHistory: true, limit: 200) { results = $0 }
        pump(until: { results != nil })
        precondition(results!.rows.count == 200 && results!.hasMore)
        print("PASS: asynchronous normalized bilingual library search and bounded pagination over 100k visits")

        store.updateDownload(["id": NSNumber(value: 1), "url": "https://example.org/file", "name": "file.zip", "received": NSNumber(value: 50), "total": NSNumber(value: 100), "status": "running"])
        precondition(store.downloads[0].received == 50 && store.downloads[0].status == .running)
        precondition(store.downloadActivity.count == 1 && store.downloadActivity.fraction == 0.5)
        store.updateDownload(["id": NSNumber(value: 1), "url": "https://example.org/file", "name": "", "path": "/private/tmp/file.zip", "status": "running"])
        precondition(store.downloads[0].name == "file.zip", "Missing suggested names must fall back to the actual path")
        var unknown = BrowserDownload(url: "https://example.org/unknown", name: "unknown", path: "/tmp/unknown.crdownload", received: 8)
        precondition(DownloadActivity([store.downloads[0], unknown]).fraction == nil)
        unknown.total = 50
        precondition(DownloadActivity([store.downloads[0], unknown]).fraction == 58.0 / 150.0)
        unknown.status = .paused
        precondition(DownloadActivity([store.downloads[0], unknown]).fraction == 0.5)
        store.updateDownload(["id": NSNumber(value: 1), "url": "https://example.org/file", "status": "failed", "failure": "网络连接已断开"])
        precondition(store.downloads.count == 1 && store.downloads[0].failure == "网络连接已断开")
        store.updateDownload(["id": NSNumber(value: 2), "url": "https://example.org/other", "status": "running"])
        store.saveNow()
        let resumed = BrowserStore(preferences: Preferences())
        precondition(resumed.downloads.count == 2 && resumed.downloads.allSatisfy { $0.engineID == nil && $0.status == .failed })
        let downloadStart = Int64(1795827600312)
        let partial: [String: Any] = ["id": 3, "startMilliseconds": downloadStart, "url": "https://example.org/resume",
            "status": "paused", "path": "/tmp/resume.zip.crdownload", "received": 1024, "total": 4096, "resumable": true]
        store.updateDownload(partial)
        let id = store.downloads.last!.id
        precondition(store.downloads.last?.name == "resume.zip")
        store.saveNow()
        let reopened = BrowserStore(preferences: Preferences())
        precondition(reopened.downloads.last?.id == id && reopened.downloads.last?.engineID == nil &&
            reopened.downloads.last?.status == .failed && reopened.downloads.last?.resumable != true)
        precondition(reopened.downloads.last?.restartResumeIdentity == DownloadEngineIdentity(id: 3, started: downloadStart))
        reopened.updateDownload(partial.merging(["startMilliseconds": downloadStart + 100]) { _, v in v }, existingID: id)
        precondition(reopened.downloads.last?.status == .failed)
        reopened.updateDownload(partial.merging(["status": "running"]) { _, v in v }, existingID: id)
        precondition(reopened.downloads.last?.status == .running && reopened.downloads.last?.engineID == 3)
        store.updateDownload(partial.merging(["startMilliseconds": downloadStart + 100]) { _, v in v }, existingID: id)
        precondition(store.downloads.count == 3 && store.downloads.last?.status == .paused)
        let downloadFile = LocalFiles.directory.appendingPathComponent("resume.txt")
        let completion = partial.merging(["status": "complete", "path": downloadFile.path, "received": 4096]) { _, v in v }
        store.updateDownload(completion, existingID: id)
        store.updateDownload(partial, existingID: id)
        precondition(store.downloads.last?.status == .complete && store.downloads.last?.received == 4096)
        print("PASS: download identity, interrupted restart history and stale progress rejection")
        let startedAt = Date(timeIntervalSince1970: Double(downloadStart) / 1000)
        precondition(store.downloads.last?.isUnopened == true && store.downloads.last?.date == startedAt)
        store.saveNow()
        precondition(BrowserStore(preferences: preferences).downloads.last?.isUnopened == true)
        window.showDownloads = true
        store.openCompletedDownload(id, in: window)
        precondition(store.downloads.last?.isUnopened == true && window.showDownloads && window.transientNotice != nil)
        try Data("download fixture".utf8).write(to: downloadFile)
        preferences.values.downloadOpenRules = ["txt": .browser]
        store.openCompletedDownload(id, in: window)
        precondition(store.downloads.last?.opened == true && !window.showDownloads)
        precondition(store.focusedTab(in: window)?.url == downloadFile.absoluteString)
        store.updateDownload(completion, existingID: id)
        precondition(store.downloads.last?.opened == true)
        store.saveNow()
        let restoredDownload = BrowserStore(preferences: preferences).downloads.last
        precondition(restoredDownload?.id == id && restoredDownload?.opened == true && restoredDownload?.date == startedAt)
        print("PASS: completed downloads retain their start time and opened state across restart")
        store.removeDownload(id, in: window)
        store.updateDownload(completion)
        precondition(!store.downloads.contains { $0.engineID == 3 } && FileManager.default.fileExists(atPath: downloadFile.path))
        let next = partial.merging(["startMilliseconds": downloadStart + 100]) { _, new in new }
        store.updateDownload(next)
        let removingID = store.downloads.last!.id
        store.pendingDownloadRemovals[removingID] = UUID()
        store.updateDownload(next)
        precondition(store.downloads.last?.id == removingID)
        store.updateDownload(next.merging(["status": "cancelled"]) { _, new in new })
        store.updateDownload(next)
        precondition(store.pendingDownloadRemovals.isEmpty && !store.downloads.contains { $0.engineID == 3 })
        precondition(store.saveNow())
        precondition(BrowserStore(preferences: preferences).downloads.allSatisfy { $0.url != partial["url"] as? String })
        print("PASS: removing downloads preserves saved files and blocks late updates after cancellation")
        precondition(store.clearHistory())
        precondition(LocalFiles.read(BrowserLibrary.self, name: "Library.json.bak")!.history.isEmpty)
        precondition(LocalFiles.read(BrowserSession.self, name: "Session.json.bak")!.closedTabs?.isEmpty != false)
        print("PASS: deliberate history clear also clears recovery copies")
        let legacyDownload = BrowserDownload(url: "https://legacy.example/file", name: "file.txt", status: .complete, date: startedAt)
        let legacy = BrowserSession(bookmarks: [Bookmark(title: "Legacy", url: "https://legacy.example", folder: "Imported")], history: [HistoryEntry(title: "Legacy visit", url: "https://legacy.example", date: Date())], downloads: [legacyDownload])
        try LocalFiles.write(legacy, name: "Session.json")
        let migrated = BrowserStore(preferences: Preferences())
        precondition(migrated.bookmarks.first?.title == "Legacy" && migrated.history.count == 1)
        precondition(migrated.downloads.first?.date == startedAt && migrated.downloads.first?.isUnopened == false)
        migrated.saveNow()
        try FileManager.default.removeItem(at: LocalFiles.directory.appendingPathComponent("Session.json"))
        try FileManager.default.removeItem(at: LocalFiles.directory.appendingPathComponent("Session.json.bak"))
        let salvaged = BrowserStore(preferences: Preferences())
        precondition(salvaged.history.count == 1 && salvaged.bookmarks.first?.title == "Legacy")
        print("PASS: legacy-library migration and library survival when all session copies are missing")
    }
}
