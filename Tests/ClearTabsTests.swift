import Foundation
import AppKit

extension StoreTests {
    static func testDeduplicateTabs() {
        func fresh() -> BrowserStore {
            let store = BrowserStore(preferences: Preferences())
            store.windows = []; store.tabs = [:]; store.shortcuts = []; store.residentOrder = []
            store.closedTabs = []; store.clearedTabBatches = []
            // These cancellation scenarios use insertion order for their first close request.
            store.preferences.values.browsing.set(.newTabOnTop, false)
            store.preferences.values.browsing.set(.newTabAdjacent, true)
            return store
        }
        func add(_ store: BrowserStore, _ window: BrowserWindowState, _ url: String) -> UUID {
            store.newTab(url: url, in: window); return window.active!
        }
        func finish(_ store: BrowserStore, _ window: BrowserWindowState) {
            let deadline = Date().addingTimeInterval(5)
            while store.pendingTabClears[window.id] != nil && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
            precondition(store.pendingTabClears[window.id] == nil)
        }
        do {
            let preview = fresh()
            preview.newWindow(url: "https://keep.test/")
            let selection = preview.windows[0], keeper = selection.active!
            let duplicate = add(preview, selection, "https://keep.test/")
            preview.performCommand(.deduplicateTabs, in: selection)
            precondition(selection.library == BrowserCommand.deduplicateTabs.titleKey && selection.ids.count == 2)
            selection.library = nil
            let stale = add(preview, selection, "https://keep.test/")
            selection.active = duplicate
            preview.deduplicateTabs(in: selection, confirmed: [duplicate: DuplicateTabMatch(keeper: keeper, url: "https://keep.test/")])
            finish(preview, selection)
            precondition(selection.active == keeper && preview.tabs[duplicate] == nil && preview.tabs[stale] != nil)
        }
        let store = fresh()
        store.newWindow(url: "https://same.example/page?a=1#section")
        let window = store.windows[0], active = window.active!, activeObject = store.tabs[active]!
        for _ in 0..<35 { _ = add(store, window, activeObject.url) }
        let distinct = ["https://same.example/page?a=2#section", "https://same.example/page?a=1#other", "https://same.example/page?a=1", "https://same.example/page/?a=1#section"]
        let distinctIDs = distinct.map { add(store, window, $0) }
        for id in distinctIDs { store.tabs[id]?.title = "Identical title" }
        let old = add(store, window, "https://recent.example"), recent = add(store, window, "https://recent.example")
        window.active = old; window.active = recent; window.active = active
        let protected = add(store, window, activeObject.url); store.setPinned(protected, true)
        let favorite = add(store, window, activeObject.url); store.dropFavorite(favorite, in: window.id, before: nil)
        let splitA = add(store, window, activeObject.url), splitB = add(store, window, activeObject.url)
        store.split(splitA, beside: splitB, edge: .left)
        let split = window.groups.first { $0.ids.contains(splitA) }!
        window.splitFractions[split.storageKey] = 0.34
        window.active = active
        store.newWindow(url: activeObject.url)
        let other = store.windows.last!, otherID = other.active!, otherObject = store.tabs[otherID]!
        precondition(store.duplicateTabMatches(in: window).count == 36)
        store.deduplicateTabs(in: window); store.deduplicateTabs(in: window); finish(store, window)
        precondition(store.tabs[active] === activeObject && window.active == active)
        precondition(store.tabs[old] == nil && store.tabs[recent] != nil)
        precondition(distinctIDs.allSatisfy { store.tabs[$0] != nil })
        precondition([protected, favorite, splitA, splitB].allSatisfy { store.tabs[$0] != nil })
        precondition(window.groups.contains(split) && window.splitFractions[split.storageKey] == 0.34)
        precondition(store.tabs[otherID] === otherObject && other.ids == [otherID])
        precondition(store.clearedBatch(in: window) == nil && store.clearedBatch(in: window, deduplicated: true)?.entries.count == 36)
        precondition(store.closedTabs.count == 30 && window.clearConfirmationBatchID != nil)
        store.saveNow()
        let restarted = BrowserStore(preferences: Preferences()), rw = restarted.windows.first { $0.id == window.id }!
        precondition(restarted.clearedBatch(in: rw, deduplicated: true)?.entries.count == 36)
        store.restoreClearedTabs(in: window, deduplicated: true)
        precondition(window.ids.count == 46 && store.tabs[active] === activeObject && window.groups.contains(split))
        precondition(store.closedTabs.isEmpty && !store.canRestoreClearedTabs(in: window, deduplicated: true))
        print("PASS: deduplication uses exact full URLs, active/MRU keepers, protected scopes and complete persisted 36-tab undo")

        let partial = fresh()
        partial.newWindow(url: "https://duplicate.example")
        let pw = partial.windows[0], keeper = pw.active!, keeperObject = partial.tabs[keeper]!
        let cancel = add(partial, pw, keeperObject.url), approved = add(partial, pw, keeperObject.url)
        let cancelTab = partial.tabs[cancel]!, approvedTab = partial.tabs[approved]!
        let cancelView = PBWebView(frame: .zero), approvedView = PBWebView(frame: .zero)
        cancelTab.web = cancelView; approvedTab.web = approvedView; pw.active = keeper
        partial.deduplicateTabs(in: pw)
        precondition(partial.pendingTabClears[pw.id]?.current == cancel && pw.ids.count == 3)
        cancelTab.pageCloseCancelled(cancelView)
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        precondition(partial.pendingTabClears[pw.id]?.current == approved && cancelTab.web === cancelView)
        approvedTab.pageClosed(approvedView); finish(partial, pw)
        precondition(pw.ids.count == 2 && partial.tabs[keeper] === keeperObject && partial.clearedBatch(in: pw, deduplicated: true)?.entries.count == 1)
        partial.tabs[cancel]?.web = nil
        _ = add(partial, pw, "https://different.example")
        partial.clearOrdinaryTabs(in: pw); finish(partial, pw)
        precondition(partial.clearedBatch(in: pw)?.entries.count == 3 && partial.clearedBatch(in: pw, deduplicated: true)?.entries.count == 1)
        partial.restoreClearedTabs(in: pw, deduplicated: true); partial.restoreClearedTabs(in: pw)
        precondition(pw.ids.count == 4 && partial.closedTabs.isEmpty)
        print("PASS: duplicate beforeunload cancellation retains the live page; Clear and deduplication keep independent recovery batches")

        let changed = fresh()
        changed.newWindow(url: "https://changing.example")
        let cw = changed.windows[0], keep = cw.active!
        let first = add(changed, cw, "https://changing.example"), navigate = add(changed, cw, "https://changing.example")
        let pin = add(changed, cw, "https://changing.example"), toSplit = add(changed, cw, "https://changing.example")
        let viewed = add(changed, cw, "https://changing.example"), moved = add(changed, cw, "https://changing.example")
        let blocker = changed.tabs[first]!, view = PBWebView(frame: .zero)
        blocker.web = view; cw.active = keep; changed.deduplicateTabs(in: cw)
        changed.tabs[navigate]?.navigate("https://different.example")
        changed.setPinned(pin, true)
        let partner = add(changed, cw, "https://split.example")
        changed.split(toSplit, beside: partner, edge: .right)
        changed.newWindow(); let destination = changed.windows.last!
        cw.remove(moved); destination.groups = [.page(moved)]; destination.active = moved
        cw.active = viewed
        blocker.pageCloseCancelled(view); finish(changed, cw)
        precondition(changed.tabs.count == 8 && changed.clearedBatch(in: cw, deduplicated: true) == nil)
        precondition(cw.transientNotice == tr("未关闭重复标签"))
        blocker.web = nil
        cw.active = keep; changed.deduplicateTabs(in: cw); finish(changed, cw)
        precondition(changed.tabs[first] == nil && changed.tabs[viewed] == nil)
        changed.deduplicateTabs(in: cw)
        precondition(cw.transientNotice == tr("没有重复标签"))
        precondition(changed.clearHistory() && changed.clearedTabBatches.isEmpty && changed.closedTabs.isEmpty)
        precondition(!changed.canRestoreClearedTabs(in: cw, deduplicated: true))
        print("PASS: deduplication revalidates navigation, pinning, split, active and cross-window changes; no-duplicate feedback and privacy cleanup")

        let privacy = fresh()
        privacy.newWindow(url: "https://privacy.example")
        let vw = privacy.windows[0], keepID = vw.active!, closeID = add(privacy, vw, "https://privacy.example")
        let closing = privacy.tabs[closeID]!, closingView = PBWebView(frame: .zero)
        closing.web = closingView; vw.active = keepID; privacy.deduplicateTabs(in: vw)
        precondition(privacy.clearHistory())
        closing.pageClosed(closingView); finish(privacy, vw)
        precondition(privacy.closedTabs.isEmpty && privacy.clearedTabBatches.isEmpty && vw.transientNotice == nil)
        let legacy = ClearedTabsBatch(id: UUID(), window: vw.snapshot, entries: [])
        let decoded = try! JSONDecoder().decode(ClearedTabsBatch.self, from: JSONEncoder().encode(legacy))
        precondition(!decoded.isDeduplication)
        precondition(BrowserCommand.deduplicateTabs.matches("tidy") && BrowserCommand.restoreDeduplicated.matches("恢复 去重"))
        print("PASS: pending deduplication cannot recreate cleared private recovery, old Clear batches remain compatible and commands match both languages")
    }

    static func testClearTabs() {
        func fresh() -> BrowserStore {
            let store = BrowserStore(preferences: Preferences())
            store.windows = []; store.tabs = [:]; store.shortcuts = []; store.residentOrder = []
            store.closedTabs = []; store.clearedTabBatches = []; store.history = []; store.bookmarks = []
            return store
        }
        func finish(_ store: BrowserStore, _ window: BrowserWindowState) {
            let deadline = Date().addingTimeInterval(5)
            while store.pendingTabClears[window.id] != nil && Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.005))
            }
            precondition(store.pendingTabClears[window.id] == nil, "Clear must finish without hanging")
        }
        let store = fresh()
        store.newWindow(url: "https://keep.example/pin")
        let window = store.windows[0], pinned = window.active!
        store.setPinned(pinned, true)
        store.newTab(url: "https://keep.example/favorite", in: window)
        let favorite = window.active!
        store.dropFavorite(favorite, in: window.id, before: nil)
        let favoriteDefinitions = store.favoriteDefinitions, favoriteObject = store.tabs[favorite]!
        let shortcut = BrowserShortcut(title: "Keep", url: "https://keep.example/shortcut", mark: "K")
        store.shortcuts.append(shortcut); store.restoreShortcutTabs()
        store.openShortcut(shortcut, in: window)
        let shortcutID = window.active!, shortcutObject = store.tabs[shortcutID]!
        var original: [UUID] = []
        for index in 0..<36 {
            store.newTab(url: "https://clear.example/\(index)", in: window); original.append(window.active!)
        }
        store.tabs[original[0]]!.customTitle = "Named page"
        store.split(original[0], beside: original[1], edge: .left)
        let split = window.groups.first { $0.ids.contains(original[0]) }!
        window.splitFractions[split.storageKey] = 0.37
        window.active = original[0]
        store.history = [HistoryEntry(title: "History", url: "https://history.example", date: Date())]
        store.bookmarks = [Bookmark(title: "Bookmark", url: "https://bookmark.example", folder: "")]
        store.newWindow(url: "https://other.example")
        let other = store.windows.last!, otherObject = store.tabs[other.active!]!, otherGroups = other.groups
        precondition(store.ordinaryTabIDs(in: window).count == 36)
        store.clearOrdinaryTabs(in: window); store.clearOrdinaryTabs(in: window)
        finish(store, window)
        precondition(Set(window.ids) == Set([pinned, favorite, shortcutID]))
        precondition(store.tabs[favorite] === favoriteObject && store.tabs[shortcutID] === shortcutObject)
        precondition(store.favoriteDefinitions == favoriteDefinitions && other.groups == otherGroups && store.tabs[other.active!] === otherObject)
        precondition(store.history.count == 1 && store.bookmarks.count == 1)
        precondition(store.closedTabs.count == 30 && store.clearedBatch(in: window)?.entries.count == 36)
        precondition(window.clearConfirmationBatchID != nil && store.canRestoreClearedTabs(in: window))
        store.saveNow()
        let restarted = BrowserStore(preferences: Preferences())
        precondition(restarted.clearedBatch(in: restarted.windows.first { $0.id == window.id }!)?.entries.count == 36)
        store.newTab(url: "https://new.example", in: window)
        let newID = window.active!
        store.restoreClearedTabs(in: window)
        let restored = window.ids.filter { store.tabs[$0]?.url.hasPrefix("https://clear.example/") == true }
        precondition(restored.count == 36 && Set(restored).count == 36 && window.ids.contains(newID))
        let restoredSplit = window.groups.first { $0.ids.contains(where: { store.tabs[$0]?.customTitle == "Named page" }) }!
        precondition(restoredSplit.ids.count == 2 && window.splitFractions[restoredSplit.storageKey] == 0.37)
        precondition(store.tabs[window.active!]?.customTitle == "Named page" && store.closedTabs.isEmpty && store.clearedBatch(in: window) == nil)
        precondition(store.tabs[favorite] === favoriteObject && other.groups == otherGroups)
        print("PASS: Clear excludes residents/favorites/other windows, preserves data and new tabs, restores 36 pages plus split ratios and persists complete batches")

        let partial = fresh()
        partial.newWindow(url: "https://cancel.example")
        let pw = partial.windows[0], cancelID = pw.active!, cancelTab = partial.tabs[cancelID]!
        let view = PBWebView(frame: .zero); cancelTab.web = view
        partial.newTab(url: "https://approve.example", in: pw)
        let approved = pw.active!, approvedTab = partial.tabs[approved]!, approvedView = PBWebView(frame: .zero)
        approvedTab.web = approvedView
        partial.split(approved, beside: cancelID, edge: .right)
        partial.clearOrdinaryTabs(in: pw)
        precondition(pw.ids.count == 2 && partial.closedTabs.isEmpty && partial.clearedTabBatches.isEmpty)
        cancelTab.pageCloseCancelled(view)
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        precondition(partial.pendingTabClears[pw.id]?.current == approved)
        precondition(partial.tabs[cancelID] === cancelTab && cancelTab.web === view)
        approvedTab.pageClosed(approvedView); finish(partial, pw)
        precondition(pw.ids == [cancelID] && partial.clearedBatch(in: pw)?.entries.count == 1)
        partial.restoreClearedTabs(in: pw)
        precondition(pw.currentLayout?.ids.count == 2 && partial.tabs[cancelID] === cancelTab)
        print("PASS: serialized Chromium approval, beforeunload cancellation, approved-only recovery and mixed split survivors")

        // An individually reopened entry must not appear a second time in batch recovery.
        partial.tabs[cancelID]?.web = nil
        partial.clearOrdinaryTabs(in: pw); finish(partial, pw)
        precondition(pw.ids.isEmpty && partial.windows.contains { $0 === pw })
        partial.restoreClosedTab(in: pw)
        partial.restoreClearedTabs(in: pw)
        precondition(pw.ids.count == 2 && Set(pw.ids.compactMap { partial.tabs[$0]?.url }).count == 2)
        print("PASS: empty window remains usable and individual reopen plus batch undo never duplicates a page")

        // A surviving split rearranged after Clear must not be replaced by undo.
        let changed = fresh()
        changed.newWindow(url: "https://resident.example")
        let cw = changed.windows[0], survivor = cw.active!
        changed.setPinned(survivor, true)
        changed.newTab(url: "https://cleared.example", in: cw)
        let removed = cw.active!
        changed.split(removed, beside: survivor, edge: .right)
        changed.clearOrdinaryTabs(in: cw); finish(changed, cw)
        changed.newTab(url: "https://intervening.example", in: cw)
        let intervening = cw.active!
        changed.split(intervening, beside: survivor, edge: .bottom)
        let rearranged = cw.currentLayout!
        changed.restoreClearedTabs(in: cw)
        precondition(cw.groups.contains(rearranged) && cw.ids.count == 3 && Set(cw.ids).count == 3)
        changed.clearOrdinaryTabs(in: cw); finish(changed, cw)
        changed.windows = []
        changed.newWindow()
        let destination = changed.windows[0]
        precondition(changed.canRestoreClearedTabs(in: destination))
        changed.restoreClearedTabs(in: destination)
        precondition(destination.ids.count == 2)
        changed.clearOrdinaryTabs(in: destination); finish(changed, destination)
        precondition(changed.clearHistory())
        precondition(changed.closedTabs.isEmpty && changed.clearedTabBatches.isEmpty && !changed.canRestoreClearedTabs(in: destination))
        precondition(BrowserStore(preferences: Preferences()).clearedTabBatches.isEmpty)
        print("PASS: changed layouts remain intact, closed-window batches recover and Clear History removes persisted batch recovery")

        let privacy = fresh()
        privacy.newWindow(url: "https://pending.example")
        let privacyWindow = privacy.windows[0], pendingID = privacyWindow.active!, pendingTab = privacy.tabs[pendingID]!
        let pendingView = PBWebView(frame: .zero); pendingTab.web = pendingView
        privacy.clearOrdinaryTabs(in: privacyWindow)
        precondition(privacy.clearHistory())
        pendingTab.pageClosed(pendingView); finish(privacy, privacyWindow)
        precondition(privacy.closedTabs.isEmpty && privacy.clearedTabBatches.isEmpty && privacyWindow.clearConfirmationBatchID == nil)
        precondition(BrowserCommand.clearTabs.matches("清理") && BrowserCommand.restoreCleared.matches("restore clear"))
        print("PASS: Clear History during pending Chromium approval cannot recreate cleared recovery records")

        do {
            let byAge = fresh()
            byAge.newWindow(url: "https://age.example/old")
            let ageWindow = byAge.windows[0], old = ageWindow.active!
            byAge.newTab(url: "https://age.example/recent", in: ageWindow)
            let recent = ageWindow.active!
            byAge.newTab(url: "https://age.example/visible", in: ageWindow)
            let visible = ageWindow.active!
            byAge.newTab(url: "https://age.example/pin", in: ageWindow)
            let pinned = ageWindow.active!
            byAge.setPinned(pinned, true)
            byAge.selectTab(visible)
            let now = Date()
            precondition(TabClearAge.allCases == [.hour, .threeHours, .sixHours, .day, .week, .month, .all])
            for (age, hours) in [(TabClearAge.threeHours, 3), (.sixHours, 6), (.day, 24)] {
                let boundary = now.addingTimeInterval(-Double(hours) * 3_600)
                byAge.tabs[old]?.lastUsedAt = boundary
                byAge.tabs[recent]?.lastUsedAt = boundary.addingTimeInterval(1)
                byAge.tabs[visible]?.lastUsedAt = boundary
                byAge.tabs[pinned]?.lastUsedAt = boundary
                precondition(byAge.ordinaryTabIDs(in: ageWindow, olderThan: age, now: now) == [old])
            }
            byAge.tabs[recent]?.lastUsedAt = now
            for id in [old, visible, pinned] { byAge.tabs[id]?.lastUsedAt = now.addingTimeInterval(-3_600) }
            precondition(byAge.ordinaryTabIDs(in: ageWindow, olderThan: .hour, now: now) == [old])
            precondition(byAge.ordinaryTabIDs(in: ageWindow, olderThan: .day, now: now).isEmpty)
            byAge.clearOrdinaryTabs(in: ageWindow, olderThan: .hour); finish(byAge, ageWindow)
            precondition(Set(ageWindow.ids) == Set([recent, visible, pinned]))
            precondition(byAge.clearedBatch(in: ageWindow)?.entries.map(\.tab.id) == [old])
        }
    }
}
