import Foundation
import AppKit

// Runs only in the separate QA bundle and only with an explicit CLI flag.
// All URLs and records are synthetic, in the supplied isolated --profile.
enum BookmarkRuntimeQA {
    static func run(store: BrowserStore, phase: String) {
        store.createWindow = nil
        let windows = BookmarkWindowRecorder()
        Task { @MainActor in
            var report: [String: Any] = ["phase": phase, "passed": false]
            do {
                store.startBookmarkService()
                let service = store.bookmarkService
                for _ in 0..<2400 {
                    windows.record()
                    if service.ready || service.error != nil { break }
                    try await Task.sleep(nanoseconds: 50_000_000)
                }
                try check(service.ready, "Engine bookmark service ready: " + (service.error ?? "timeout"))
                let base = service.defaultFolder!
                if phase == "sync" || phase == "sync-restart" {
                    try await verifyProjection(service, base: base, restart: phase == "sync-restart")
                } else if phase == "seed" {
                    let folder = try await service.call(["op": "create", "details": ["parentId": base, "title": "QA Folder / 中文"]]) as! [String: Any]
                    let folderID = folder["id"] as! String
                    let second = try await service.call(["op": "create", "details": ["parentId": base, "title": "QA Other"]]) as! [String: Any]
                    let secondID = second["id"] as! String
                    let created = try await service.call(["op": "create", "details": ["parentId": folderID, "title": "QA Bookmark", "url": "https://example.org/suye-bookmark-qa"]]) as! [String: Any]
                    let id = created["id"] as! String
                    // Mutation through a separate API request must update the
                    // native model via Chromium's onCreated event.
                    for _ in 0..<100 { if service.node(id) != nil { break }; try await Task.sleep(nanoseconds: 50_000_000) }
                    try check(service.node(id) != nil, "External mutation observed by native model")
                    _ = try await service.call(["op": "update", "nodeId": id, "details": ["title": "QA Edited 中文"]])
                    _ = try await service.call(["op": "move", "nodeId": id, "details": ["parentId": secondID, "index": 0]])
                    try await service.refresh()
                    try check(service.node(id)?.title == "QA Edited 中文" && service.node(id)?.parentId == secondID, "Rename and cross-folder move")
                    let importPayload: [String: Any] = ["op": "import", "rows": [
                        ["title": "Same URL A", "url": "https://example.org/shared", "path": ["QA Import", "A/B"]],
                        ["title": "Same URL B", "url": "https://example.org/shared", "path": ["QA Import", "B"]],
                        ["title": "", "url": "https://blank-title.example", "path": ["QA Import"]],
                        ["title": "", "url": "", "path": ["QA Import", "Empty Folder"]]
                    ]]
                    let first = try await service.call(importPayload) as! [String: Any]
                    let again = try await service.call(importPayload) as! [String: Any]
                    try check(first["added"] as? Int == 3 && again["added"] as? Int == 0, "Retry imports, including blank titles and normalized root URLs, without duplicates")
                    try await service.refresh()
                    try check(store.bookmarks.filter { $0.url == "https://example.org/shared" }.count == 2, "Same URL in distinct folders retained")
                    try check(service.folders.contains { $0.title == "A/B" } && service.folders.contains { $0.title == "Empty Folder" }, "Slash names and empty folders retained")
                    let export = LocalFiles.directory.appendingPathComponent("Exported Bookmarks.html")
                    try ChromiumBookmarks.exportHTML(service.roots).write(to: export, options: .atomic)
                    let exported = BrowserImportReader.bookmarks(try BrowserImportReader.records(at: export, kind: .bookmarks))
                    try check(exported.filter { !$0.url.isEmpty }.count == store.bookmarks.count &&
                              exported.contains { $0.title == "QA Edited 中文" && $0.folderPath?.last == "QA Other" } &&
                              exported.contains { $0.url.isEmpty && $0.folderPath?.last == "Empty Folder" },
                              "HTML export restores the bookmarks, Unicode titles and folder paths")
                    let chrome = LocalFiles.directory.appendingPathComponent("ChromeImportFixture")
                    try FileManager.default.createDirectory(at: chrome, withIntermediateDirectories: true)
                    let local = #"{"roots":{"bookmark_bar":{"type":"folder","name":"书签栏","children":[{"type":"url","name":"Local QA","url":"https://import.example/local"}]}}}"#
                    let account = #"{"roots":{"bookmark_bar":{"type":"folder","name":"书签栏","children":[{"type":"url","name":"Local QA","url":"https://import.example/local"},{"type":"folder","name":"账号目录","children":[{"type":"url","name":"Account QA","url":"https://import.example/account"}]}]}}}"#
                    try Data(local.utf8).write(to: chrome.appendingPathComponent("Bookmarks"))
                    try Data(account.utf8).write(to: chrome.appendingPathComponent("AccountBookmarks"))
                    let preview = BrowserImportReader.preview(BrowserImportProfile(source: .chrome, directory: chrome, name: "QA Chrome"), kinds: [.bookmarks])
                    try check(preview.items[0].count == 2 && preview.items[0].error == nil, "Both Chrome bookmark stores reach the import preview")
                    let imported: BrowserImportCounts? = await withCheckedContinuation { continuation in
                        store.importLibraryToChromium(bookmarks: preview.bookmarks, history: []) { continuation.resume(returning: $0) }
                    }
                    try check(imported?.bookmarks == 2, "Chrome preview reaches real Chromium bookmark storage")
                    try check(service.bookmarkNodes.contains { $0.url == "https://import.example/account" } && service.bookmarkNodes.contains { $0.url == "https://import.example/local" }, "Default popup data includes nested imported local/account bookmarks")
                    let repeated: BrowserImportCounts? = await withCheckedContinuation { continuation in
                        store.importLibraryToChromium(bookmarks: preview.bookmarks, history: []) { continuation.resume(returning: $0) }
                    }
                    try check(repeated?.bookmarks == 0, "Retrying Chrome import does not duplicate stored bookmarks")
                    let arcExport = LocalFiles.directory.appendingPathComponent("Arc Data Export.md")
                    let arcURL = "https://arc.example/qa-favorite"
                    try Data("# Arc Data Export\n## Favorites\n- [QA Tile](\(arcURL))\n".utf8).write(to: arcExport)
                    let rows = try BrowserImportReader.records(at: arcExport, kind: .bookmarks)
                    let arc: (BrowserImportCounts?, [ArcSidebarRole: Int], String) = await withCheckedContinuation { continuation in
                        store.importBrowserData(bookmarks: BrowserImportReader.bookmarks(rows), history: [],
                                                sidebar: BrowserImportReader.arcSidebarLinks(rows)) { counts, sidebar, error in
                            continuation.resume(returning: (counts, sidebar, error))
                        }
                    }
                    try check(arc.0?.bookmarks == 0 && arc.1 == [.favorite: 1] && arc.2.isEmpty &&
                              store.shortcuts.contains { $0.url == arcURL && $0.importedFromArc == true } &&
                              !service.bookmarkNodes.contains { $0.url == arcURL }, "Arc Favorites import only as resident tiles")
                    let before = store.bookmarks.count
                    store.newWindow(url: "https://example.org/suye-bookmark-qa")
                    let window = store.windows.last!, tab = store.tabs[window.active!]!
                    try check(store.dropFavorite(tab.id, in: window.id, before: nil), "Favorite drop")
                    try check(store.bookmarks.count == before, "Favorite does not create a Chromium bookmark")
                    _ = try await service.call(["op": "remove", "nodeId": id]); try await service.refresh()
                    try check(tab.favoriteID != nil && store.tabs[tab.id] === tab && service.node(id) == nil, "Deleting a bookmark retains the favorite and page")
                    store.preferences.values.restoreSession = false
                    try check(store.saveNow(), "Save favorite independent of session restoration")
                    try LocalFiles.write(["folder": folderID, "second": secondID, "favorite": tab.pinnedURL ?? tab.url, "bookmarkCount": String(store.bookmarks.count)], name: "BookmarkQAFixture.json")
                } else {
                    let fixture = LocalFiles.read([String: String].self, name: "BookmarkQAFixture.json")!
                    try check(service.node(fixture["folder"]!)?.title == "QA Folder / 中文", "Chromium folder identity survives restart")
                    try check(store.bookmarks.count == Int(fixture["bookmarkCount"]!), "Restart does not repeat migration or imports")
                    try check(store.favoriteDefinitions.contains { $0.url == fixture["favorite"]! }, "Favorite survives restart with restoreSession disabled")
                    try check(store.shortcuts.contains { $0.url == "https://arc.example/qa-favorite" && $0.importedFromArc == true },
                              "An imported Arc tile survives restart with session restore disabled")
                    let pending = LocalFiles.read(BrowserLibrary.self, name: "Library.json")
                    try check(pending?.bookmarks.isEmpty == true, "Chromium is the sole live bookmark store")
                    // The completed migration must not reimport a legacy backup.
                    try check(service.migrationCompleted, "Migration checkpoint persists")
                    try check(service.bookmarkNodes.contains { $0.url == "https://import.example/account" }, "Imported Chrome account bookmarks remain visible after restarting")
                }
                let presentation = PBEngine.bookmarkServiceDiagnostics()
                windows.record()
                try check(windows.exposed.isEmpty, "Headless bookmark startup must not expose any native window: " + windows.exposed.joined(separator: ", "))
                try check(presentation["hostCount"] as? Int == 1, "Only one internal bookmark host is created")
                try check(presentation["visible"] as? Bool == false && presentation["everVisible"] as? Bool == false && presentation["everActive"] as? Bool == false, "Bookmark service host stays hidden and never activates")
                try check(presentation["chromeStyle"] as? Bool == false, "Hidden host is outside the Chrome window session")
                report["serviceWindow"] = presentation
                report["unexpectedVisibleWindows"] = windows.exposed
                report["passed"] = true; report["bookmarkCount"] = store.bookmarks.count
                report["favoriteCount"] = store.favoriteDefinitions.count
            } catch { report["error"] = error.localizedDescription }
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: LocalFiles.directory.appendingPathComponent("BookmarkQA-" + phase + ".json"))
            }
            NSApp.terminate(nil)
        }
    }
    @MainActor private static func verifyProjection(_ service: ChromiumBookmarks, base: String, restart: Bool) async throws {
        let initial = try await service.call(["op": "syncTree"]) as! [String: Any]
        let identity = initial["identity"] as! String
        if restart {
            let expected = LocalFiles.read([String: String].self, name: "BookmarkSyncQAFixture.json")
            try check(expected?["identity"] == identity, "Sync library identity survives restart")
            try check(service.bookmarkNodes.contains { $0.title == "Edited on another Mac" && $0.id == expected?["bookmark"] },
                      "The synchronized edit survives restart with the original node ID")
            return
        }
        let folder = try await service.call(["op": "create", "details": ["parentId": base, "title": "Sync QA"]]) as! [String: Any]
        let folderID = folder["id"] as! String
        let created = try await service.call(["op": "create", "details": ["parentId": folderID, "title": "Original",
            "url": "https://example.org/sync-qa"]]) as! [String: Any]
        let bookmarkID = created["id"] as! String
        let snapshot = try await service.call(["op": "syncTree"]) as! [String: Any]
        let items = snapshot["items"] as! [[String: Any]]
        let operation = UUID().uuidString
        let changed: [[String: Any]] = [
            ["id": "folder", "parent": "@other", "title": "Sync QA", "order": 0],
            ["id": "bookmark", "parent": "@bookmarks-bar", "title": "Edited on another Mac",
             "url": "https://example.org/sync-qa", "order": 0],
            ["id": "empty-folder", "parent": "folder", "title": "Remote empty folder", "order": 0]
        ]
        let request: [String: Any] = ["op": "syncApply", "operation": operation, "identity": identity,
            "expected": items, "items": changed, "bindings": [folderID: "folder", bookmarkID: "bookmark"]]
        _ = try await service.call(request)
        _ = try await service.call(request)
        try await service.refresh()
        try check(service.node(bookmarkID)?.title == "Edited on another Mac" &&
                  service.node(bookmarkID)?.parentId == service.roots.first { $0.folderType == "bookmarks-bar" }?.id,
                  "Cloud projection moves and updates an existing native bookmark without changing its ID")
        try check(service.folders.filter { $0.title == "Remote empty folder" }.count == 1,
                  "Applying the same cloud projection twice keeps one empty folder")
        try LocalFiles.write(["identity": identity, "bookmark": bookmarkID], name: "BookmarkSyncQAFixture.json")
    }

    private static func check(_ condition: Bool, _ message: String) throws {
        if !condition { throw NSError(domain: "Suye.BookmarkQA", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
    }
}

// The service-only regression intentionally creates no product windows. Observe
// AppKit ordering/activation as well as CEF state, so even an extra Chrome
// startup window (outside our service host) makes the test fail.
private final class BookmarkWindowRecorder {
    private var observers: [NSObjectProtocol] = []
    private(set) var exposed: [String] = []
    init() {
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didBecomeMainNotification,
                     NSWindow.didChangeOcclusionStateNotification, NSWindow.didUpdateNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.record() })
        }
        record()
    }
    func record() {
        for window in NSApp.windows where window.isVisible && window.alphaValue > 0 {
            let description = String(describing: type(of: window)) + ": " + window.title
            if !exposed.contains(description) { exposed.append(description) }
        }
    }
    deinit { observers.forEach(NotificationCenter.default.removeObserver) }
}
