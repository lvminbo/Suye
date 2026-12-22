import Foundation
import AppKit

@main
enum StoreTests {
    static func main() {
        // Suye creates Preferences before Chromium creates NSApplication.
        // Initial welcome state must not trigger appearance or Dock updates.
        let firstLaunch = Preferences()
        precondition(firstLaunch.values.onboardingCompleted == false)
        precondition(Preferences().values.onboardingCompleted == false, "An unfinished first launch must remain eligible after restarting preferences")
        _ = NSApplication.shared
        // These tests run the main loop while verifying on-disk recovery. Earlier
        // stores can still have delayed saves queued, so use isolated processes.
        if CommandLine.arguments.contains("--test-clear-tabs") { testClearTabs(); return }
        if CommandLine.arguments.contains("--test-deduplicate-tabs") { testDeduplicateTabs(); return }
        let prefs = Preferences(), store = BrowserStore(preferences: Preferences())
        let permission = ExternalAppPermission(origin: "https://meego.larkoffice.com", scheme: "lark", application: "com.bytedance.macos.lark")
        precondition(prefs.updateExternalAppPermissions([permission]))
        precondition(Preferences().externalAppPermissions == [permission])
        precondition(prefs.updateExternalAppPermissions([]) && Preferences().externalAppPermissions.isEmpty)
        precondition(store.preferences.values.showsBookmarkAddressBarIcon, "Older preferences show the new address-bar bookmark entry")
        store.setBookmarkAddressBarIconVisible(false)
        precondition(!Preferences().values.showsBookmarkAddressBarIcon, "Hiding the bookmark icon persists across restarts")
        store.setBookmarkAddressBarIconVisible(true)
        precondition(Preferences().values.showsBookmarkAddressBarIcon, "The website menu can restore the bookmark icon")
        print("PASS: address-bar bookmark icon default, hiding and restoring survive preferences reload")
        precondition(prefs.selectedAppIcon == .dusk)
        prefs.selectedAppIcon = .mist
        precondition(Preferences().selectedAppIcon == .mist, "The icon selection must survive restarting preferences")
        prefs.selectedAppIcon = .dusk
        precondition(Preferences().selectedAppIcon == .dusk)
        precondition(store.windows.isEmpty)
        testCommandRanking()
        testSwitcherThumbnails()
        testInactiveTabRows()
        testSplitCommands(preferences: prefs)
        testSplitSelection(preferences: prefs)
        testMergeWindows(preferences: prefs)
        store.newWindow()
        let first = store.windows[0]
        let folderA = FavoriteFolder(title: "A")
        let folderB = FavoriteFolder(title: "B")
        let child = FavoriteFolder(title: "Child", parentID: folderA.id)
        store.favoriteFolders = [folderA, child, folderB]
        precondition(!store.reorderFavoriteFolder(folderA.id, relativeTo: child.id, after: true))
        precondition(!store.reorderFavoriteFolder(folderA.id, relativeTo: folderB.id, after: false))
        precondition(store.reorderFavoriteFolder(folderA.id, relativeTo: folderB.id, after: true))
        precondition(store.favoriteFolders == [folderB, child, folderA])
        precondition(!store.canMoveFavoriteFolder(folderA.id, to: .inside(child.id)))
        precondition(store.moveFavoriteFolder(folderA.id, to: .inside(folderB.id)))
        precondition(store.favoriteFolderPath(child.id) == ["B", "A", "Child"])
        precondition(!store.canMoveFavoriteFolder(folderB.id, to: .inside(child.id)))
        let detached = FavoriteFolder(title: "Detached")
        store.favoriteFolders.append(detached)
        precondition(!store.canMoveFavoriteFolder(detached.id, to: .inside(child.id)))
        precondition(store.moveFavoriteFolder(child.id, to: .inside(nil)))
        precondition(store.favoriteFolderPath(child.id) == ["Child"])
        store.toggleFavoriteFolder(folderB.id)
        store.toggleFavoriteFolder(folderA.id)
        store.revealFavoriteFolder(folderA.id, in: first)
        precondition(store.favoriteFolders.filter { [folderA.id, folderB.id].contains($0.id) }.allSatisfy { !$0.collapsed })
        precondition(first.favoriteReveal?.folderID == folderA.id)
        store.favoriteFolders = []
        precondition(first.ids.isEmpty && first.active == nil && first.showCommand && store.tabs.isEmpty, "A fresh window opens input without creating a New tab page")
        store.toggleNewTabInput(in: first)
        precondition(!first.showCommand && first.groups.isEmpty, "The new-tab shortcut dismisses initial input without leaving a placeholder tab")
        store.preferences.values.browsing.set(.newTabOverlay, false)
        store.openAddress(in: first, newTab: true)
        precondition(first.showCommand && first.ids.isEmpty, "Legacy overlay opt-out cannot restore the removed New tab page")
        store.submitAddress("https://example.org/first", in: first)
        precondition(first.ids.count == 1 && !first.showCommand && store.tabs[first.active!]?.url == "https://example.org/first")
        let editedTab = first.active!
        store.openAddress(in: first)
        precondition(store.addressDestination(for: "https://example.org/bookmark", in: first) == .currentTab)
        store.submitAddress("https://example.org/bookmark", in: first)
        precondition(first.ids == [editedTab] && store.tabs[editedTab]?.url == "https://example.org/bookmark")
        store.openAddress(in: first)
        store.submitAddress("https://example.org/first", in: first)
        store.openAddress(in: first, newTab: true)
        precondition(store.addressDestination(for: "https://example.org/first", in: first) == .newTab)
        store.dismissAddress(in: first)
        precondition(BrowsingOptions().enabled(.newTabOnTop), "New tabs start at the top by default")
        var savedPosition = BrowsingOptions()
        savedPosition.set(.newTabAdjacent, true)
        precondition(savedPosition.enabled(.newTabAdjacent) && !savedPosition.enabled(.newTabOnTop))
        let sidebarTab = store.tabs[first.active!]!, sidebarRevision = first.presentationRevision
        let otherSidebarWindow = BrowserWindowState()
        otherSidebarWindow.sidebarHidden = true; otherSidebarWindow.floatingSidebar = true
        first.sidebarHidden = true; first.floatingSidebar = true
        first.updateSidebarPointer(inside: false)
        let pendingHide = first.sidebarRevealTask!
        store.performCommand(.toggleSidebar, in: first)
        precondition(!first.sidebarHidden && !first.floatingSidebar && pendingHide.isCancelled && first.sidebarRevealTask == nil,
                     "A temporary sidebar becomes permanently visible and cancels delayed dismissal")
        precondition(otherSidebarWindow.sidebarHidden && otherSidebarWindow.floatingSidebar,
                     "Restoring a sidebar must not change another window's transient state")
        first.updateSidebarPointer(inside: true)
        let pendingReveal = first.sidebarRevealTask!
        store.performCommand(.toggleSidebar, in: first)
        precondition(first.sidebarHidden && !first.floatingSidebar && pendingReveal.isCancelled,
                     "Collapsing the sidebar cancels pending hover reveal")
        first.sidebarCollapsedDuringResize = true
        first.updateSidebarPointer(inside: true)
        precondition(first.sidebarRevealTask == nil && !first.floatingSidebar,
                     "The drag that collapsed the sidebar must not open it at the left edge")
        first.sidebarCollapsedDuringResize = false
        first.updateSidebarPointer(inside: true)
        precondition(first.sidebarRevealTask != nil,
                     "A subsequent pointer move can reveal the sidebar")
        store.preferences.values.sidebarVisible = false; first.floatingSidebar = true
        store.performCommand(.toggleSidebar, in: first)
        precondition(store.preferences.values.sidebarVisible && !first.sidebarHidden && !first.floatingSidebar,
                     "Temporary sidebar restore also handles a saved hidden preference")
        precondition(store.tabs[first.active!] === sidebarTab && first.presentationRevision == sidebarRevision,
                     "Sidebar visibility changes retain the page object and presentation generation")
        print("PASS: temporary sidebar restore, pending hover cancellation, saved visibility and window/page isolation")
        for index in 0..<4 { store.newTab(url: "https://example.org/\(index)", in: first) }
        let ids = first.ids
        for id in ids[1...3] { store.split(id, beside: ids[0], edge: .right) }
        precondition(first.groups.first { $0.ids.contains(ids[0]) }?.ids.count == 4)
        store.split(ids[4], beside: ids[0], edge: .bottom)
        precondition(first.groups.count == 2 && first.ids.count == 5, "A fifth page must remain separate, not overwrite an existing page")
        let beforeRejected = first.groups
        precondition(!store.applyDrop(ids[4], action: .split(target: ids[0], edge: .left)))
        precondition(first.groups == beforeRejected, "Rejected drops cannot partially remove a source tab")
        let originalObject = store.tabs[ids[1]]
        store.message = nil
        store.detach(ids[1])
        precondition(store.windows.count == 2 && store.tabs.count == 5)
        store.split(ids[1], beside: ids[2], edge: .bottom)
        precondition(store.windows.count == 1 && Set(first.ids).count == 5, "Moving back must close the empty source window and keep unique tab identities")
        precondition(store.tabs[ids[1]] === originalObject, "A transfer must reuse the actual BrowserTab")
        store.undoLayout()
        precondition(store.windows.count == 2 && store.preferences.values.language == prefs.values.language)
        store.saveNow()
        let restored = BrowserStore(preferences: Preferences())
        precondition(restored.windows.count == 2 && restored.tabs.count == 5, "Window/tab layouts must survive a restart")
        let independent = store.owner(of: ids[1])!
        precondition(independent.ids == [ids[1]])
        precondition(store.applyDrop(ids[1], action: .tab(window: first.id, before: ids[4])))
        precondition(store.windows.count == 1 && store.owner(of: ids[1]) === first)
        precondition(first.groups.firstIndex(of: .page(ids[1]))! < first.groups.firstIndex(of: .page(ids[4]))!, "Sidebar merge must honor the insertion position")
        let all = store.windows.flatMap(\.ids)
        precondition(all.count == 5 && Set(all).count == 5)
        precondition(store.applyDrop(ids[1], action: .tab(window: first.id, before: ids[0])))
        precondition(first.groups.first == .page(ids[1]), "Sidebar drag must support reordering")
        let stable = first.groups
        precondition(!store.applyDrop(ids[1], action: .tab(window: first.id, before: ids[1])))
        precondition(!store.applyDrop(UUID(), action: .detach))
        precondition(first.groups == stable, "Stale targets and self drops must be no-ops")
        store.newWindow()
        let untouched = store.windows.last!, generation = untouched.presentationRevision
        precondition(store.applyDrop(ids[1], action: .split(target: ids[2], edge: .left)))
        precondition(untouched.presentationRevision == generation, "A transfer must not rebuild unrelated windows")
        store.renameTab(ids[1], to: "  中文资料  "); store.setPinned(ids[1], true)
        store.tabs[ids[1]]?.title = "Page changed its title"
        precondition(store.tabs[ids[1]]?.displayTitle == "中文资料", "Navigation titles must not erase custom names")
        store.tabs[ids[1]]?.url = "https://example.com"
        var bookmarkEditURL: String?
        store.showBookmarkEditor = { _, url in bookmarkEditURL = url }
        store.toggleBookmark(ids[1]); precondition(bookmarkEditURL == "https://example.com" && !store.isBookmarked(ids[1]), "Bookmark action opens the editor without mutating the local library")
        store.bookmarks.append(Bookmark(title: "Independent bookmark", url: "https://example.com", folder: ""))
        store.saveNow()
        let metadata = BrowserStore(preferences: Preferences())
        precondition(metadata.tabs[ids[1]]?.customTitle == "中文资料" && metadata.tabs[ids[1]]?.pinned == true && metadata.isBookmarked(ids[1]))
        store.toggleBookmark(ids[1]); precondition(store.isBookmarked(ids[1]), "Editing must never delete all bookmarks with the same URL")
        store.renameTab(ids[1], to: ""); precondition(store.tabs[ids[1]]?.displayTitle == "Page changed its title")
        // Closing a live page is recorded only after Chromium approves its close.
        store.newWindow(url: "https://example.com/original")
        let toolsWindow = store.windows.last!
        let left = toolsWindow.active!
        store.tabs[left]!.url = "https://example.com/original"
        store.setPinned(left, true); store.renameTab(left, to: "固定资料")
        store.tabs[left]!.navigate("https://example.com/next")
        precondition(store.tabs[left]!.pinnedURL == "https://example.com/original")
        store.resetPinned(left)
        precondition(store.tabs[left]!.url == "https://example.com/original" && store.tabs[left]!.customTitle == "固定资料")
        store.newTab(url: "https://example.org", in: toolsWindow)
        let right = toolsWindow.active!
        store.split(right, beside: left, edge: .right)
        store.removeClosedTab(left)
        precondition(toolsWindow.currentLayout == .page(right))
        let beforeRestore = store.tabs.count
        store.restoreClosedTab(in: toolsWindow)
        let reopened = toolsWindow.active!
        precondition(reopened != left && store.tabs.count == beforeRestore + 1)
        precondition(toolsWindow.currentLayout?.ids == [reopened, right], "Reopening a split tab must restore its original side without duplicating the survivor")
        precondition(store.tabs[reopened]?.pinnedURL == "https://example.com/original" && store.tabs[reopened]?.displayTitle == "固定资料")
        precondition(!store.commandAvailable(.restoreClosed, in: toolsWindow))
        store.newTab(url: "https://third.example", in: toolsWindow)
        let third = toolsWindow.active!
        store.selectTab(reopened); store.selectTab(right); store.selectTab(third)
        store.cycleRecentTab(in: toolsWindow)
        precondition(toolsWindow.cycleCandidate == right && toolsWindow.active == third)
        store.cycleRecentTab(in: toolsWindow)
        precondition(toolsWindow.cycleCandidate == reopened && toolsWindow.active == third, "Holding Control previews a stable order until release")
        store.cycleRecentTab(in: toolsWindow, backwards: true)
        precondition(toolsWindow.cycleCandidate == right)
        store.finishTabCycle()
        precondition(toolsWindow.active == right && toolsWindow.cycleCandidate == nil)
        store.cycleRecentTab(in: toolsWindow)
        precondition(toolsWindow.cycleCandidate == third, "A new Control-Tab gesture starts from the most recently selected tab")
        store.finishTabCycle(activate: false)
        precondition(toolsWindow.active == right && toolsWindow.cycleCandidate == nil)
        store.finishTabCycle()
        let zoomTab = store.tabs[reopened]!
        zoomTab.setZoom(300); zoomTab.changeZoom(1); precondition(zoomTab.zoomOverride == 300)
        zoomTab.setZoom(50); zoomTab.changeZoom(-1); precondition(zoomTab.zoomOverride == 50)
        zoomTab.setZoom(100); zoomTab.changeZoom(1); precondition(zoomTab.zoomOverride == 110)
        zoomTab.toggleMute(); precondition(zoomTab.muted)
        zoomTab.applyPreferences(); precondition(zoomTab.zoomOverride == 110 && zoomTab.muted)
        store.removeClosedTab(reopened); store.saveNow()
        let recovery = BrowserStore(preferences: Preferences())
        precondition(recovery.closedTabs.last?.tab.pinnedURL == "https://example.com/original")
        let recoveryCount = recovery.closedTabs.count
        recovery.restoreClosedTab(in: recovery.windows.last, entryID: UUID())
        precondition(recovery.closedTabs.count == recoveryCount, "A stale recovery selection cannot reopen an unrelated page")
        let savedRecovery = recovery.closedTabs.last!.id
        recovery.restoreClosedTab(in: recovery.windows.last, entryID: savedRecovery)
        precondition(!recovery.closedTabs.contains { $0.id == savedRecovery })
        store.newTab(in: toolsWindow)
        let blank = toolsWindow.active!, closedCount = store.closedTabs.count
        store.removeClosedTab(blank); precondition(store.closedTabs.count == closedCount, "Empty new tabs do not pollute recovery")
        for index in 0..<35 {
            store.newTab(url: "https://closed.example/\(index)", in: toolsWindow)
            store.removeClosedTab(toolsWindow.active!)
        }
        precondition(store.closedTabs.count == 30 && store.closedTabs.last?.tab.url == "https://closed.example/34")
        store.isQuitting = true
        let quitCount = store.closedTabs.count
        store.removeClosedTab(right); precondition(store.closedTabs.count == quitCount)
        store.isQuitting = false
        precondition(BrowserCommand.restoreClosed.matches("reopen tab") && BrowserCommand.resetPinned.matches("固定"))
        precondition(!BrowserCommand.printPage.matches("settings"))
        let longAddress = "https://example.org/article?id=123#section"
        var result = CommandResult(id: "page", title: longAddress, source: .history, address: longAddress, target: .url(longAddress))
        precondition(result.displayTitle == "example.org", "An address stored as a page title must display only its host")
        result.title = "Example article"
        precondition(result.displayTitle == "Example article")
        result.source = .clipboard
        precondition(result.displayTitle == "example.org", "Address actions must keep paths out of the visible title")
        let emptyStore = BrowserStore(preferences: Preferences())
        emptyStore.windows = []; emptyStore.tabs = [:]
        emptyStore.newTab(url: "https://example.com/external", in: nil)
        precondition(emptyStore.windows.count == 1 && emptyStore.tabs.values.first?.url == "https://example.com/external", "Opening a link with no remaining window must preserve its URL")
        let residentStore = BrowserStore(preferences: Preferences())
        residentStore.windows = []; residentStore.tabs = [:]; residentStore.residentOrder = []; residentStore.shortcuts = BrowserShortcut.defaults
        residentStore.newWindow(url: "https://resident.example/original")
        let residentWindow = residentStore.windows[0], residentTabID = residentWindow.active!
        let residentTab = residentStore.tabs[residentTabID]!
        residentTab.url = "https://resident.example/original"
        residentStore.newTab(url: "https://other.example", in: residentWindow)
        let otherID = residentWindow.active!
        residentStore.split(residentTabID, beside: otherID, edge: .left)
        let residentLayout = residentWindow.groups
        let defaults = residentStore.shortcuts.map { ResidentReference.shortcut($0.id) }
        precondition(residentStore.applyDrop(residentTabID, action: .resident(window: residentWindow.id, before: defaults[1])))
        precondition(residentWindow.groups == residentLayout && residentStore.tabs[residentTabID] === residentTab, "Pinning in the current window must preserve the split and live browser object")
        precondition(residentStore.residentItems == [defaults[0], .tab(residentTabID)] + Array(defaults.dropFirst()))
        residentStore.dropResident(defaults[3], in: residentWindow.id, before: defaults[0])
        precondition(residentStore.residentItems.first == defaults[3], "Default shortcuts and real tabs can be reordered together")
        residentStore.selectTab(otherID)
        residentStore.dropResident(.tab(residentTabID), in: residentWindow.id, before: defaults[0])
        precondition(residentWindow.active == otherID, "Reordering an existing resident item must not switch away from the page being read")
        residentTab.navigate("https://resident.example/detail")
        residentStore.openResidentTab(residentTabID)
        precondition(residentWindow.active == residentTabID && residentTab.url == "https://resident.example/detail")
        precondition(residentWindow.groups == residentLayout && residentStore.tabs[residentTabID] === residentTab)
        let stableResidentOrder = residentStore.residentOrder
        precondition(!residentStore.dropResident(.tab(residentTabID), in: residentWindow.id, before: .tab(residentTabID)))
        precondition(!residentStore.dropResident(.tab(residentTabID), in: residentWindow.id, before: .shortcut(UUID())))
        precondition(residentStore.residentOrder == stableResidentOrder && residentWindow.groups == residentLayout, "Rejected resident drops must be atomic")
        precondition(residentStore.editResident(defaults[0], title: "维基资料", icon: .text("🧭")))
        precondition(residentStore.editResident(.tab(residentTabID), title: "常驻资料", icon: .symbol("star.fill")))
        precondition(!residentStore.editResident(defaults[0], title: "   ", icon: nil))
        precondition(!residentStore.editResident(defaults[0], title: "bad", icon: .image(Data([0, 1, 2]))))
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 8, bitsPerPixel: 32)!
        let picture = bitmap.representation(using: .png, properties: [:])!
        precondition(residentStore.editResident(defaults[1], title: "代码", icon: .image(picture)))
        residentTab.navigate("https://resident.example/next")
        residentStore.newWindow()
        let targetWindow = residentStore.windows.last!
        precondition(residentStore.applyDrop(residentTabID, action: .resident(window: targetWindow.id, before: defaults[0])))
        precondition(residentStore.owner(of: residentTabID) === targetWindow && residentStore.tabs[residentTabID] === residentTab)
        precondition(residentTab.pinnedURL == "https://resident.example/original", "Moving a resident tab must preserve the original pinned URL even after navigation")
        residentStore.saveNow()
        let residentRestored = BrowserStore(preferences: Preferences())
        precondition(residentRestored.residentItems == residentStore.residentItems)
        precondition(residentRestored.tabs[residentTabID]?.customIcon == .symbol("star.fill") && residentRestored.tabs[residentTabID]?.displayTitle == "常驻资料")
        precondition(residentRestored.shortcuts[1].customIcon == .image(picture), "Local icon images must survive restarting")
        let previousOrder = residentStore.residentOrder
        let copiedID = residentStore.openResidentDrop(.tab(residentTabID), action: .tab(window: residentWindow.id, before: otherID))!
        precondition(residentStore.tabs[copiedID]?.url == residentTab.pinnedURL && !residentStore.isResidentTab(copiedID))
        precondition(residentStore.owner(of: residentTabID) === targetWindow && residentStore.tabs[residentTabID] === residentTab)
        precondition(residentStore.residentOrder == previousOrder && residentTab.pinned,
                     "Dragging out a resident icon opens its saved address and preserves the resident tab and order")
        let shortcutCopy = residentStore.openResidentDrop(defaults[0], action: .detach)!
        precondition(residentStore.owner(of: shortcutCopy)?.ids == [shortcutCopy] && residentStore.residentOrder == previousOrder)
        residentStore.saveNow()
        let restoredCopy = BrowserStore(preferences: Preferences())
        precondition(restoredCopy.tabs[shortcutCopy]?.url == residentStore.tabs[shortcutCopy]?.url && !restoredCopy.isResidentTab(shortcutCopy),
                     "Restoring a shortcut drag must keep its new page separate from the resident shortcut")
        precondition(residentStore.openResidentDrop(defaults[0], action: .tab(window: UUID(), before: nil)) == nil)
        precondition(residentStore.applyDrop(residentTabID, action: .tab(window: targetWindow.id, before: nil)))
        precondition(!residentTab.pinned && residentStore.tabs[residentTabID] === residentTab && !residentStore.residentItems.contains(.tab(residentTabID)), "Dragging back to the normal sidebar unpins without closing or duplicating the page")
        residentStore.removeResident(defaults[0]); precondition(!residentStore.shortcuts.contains { $0.id == defaults[0].value })
        residentStore.setPinned(residentTabID, true)
        let sharedItem = ResidentReference.tab(residentTabID)
        let sharedOrder = residentStore.residentItems
        precondition(sharedOrder.contains(sharedItem) && !residentWindow.ids.contains(residentTabID))
        residentStore.openResidentTab(residentTabID, in: residentWindow)
        precondition(residentStore.owner(of: residentTabID) === targetWindow && residentStore.tabs[residentTabID] === residentTab,
                     "Opening a shared tile reuses the live page in its owning window")
        residentStore.beginClosingWindow(targetWindow)
        precondition(residentStore.owner(of: residentTabID) == nil && residentStore.residentItems == sharedOrder)
        precondition(residentStore.tabs[residentTabID]?.suspended == true)
        precondition(residentStore.saveNow())
        do {
            let withoutSession = Preferences()
            withoutSession.values.restoreSession = false
            defer { withoutSession.values.restoreSession = true }
            let reopened = BrowserStore(preferences: withoutSession)
            precondition(reopened.windows.isEmpty && reopened.residentItems == sharedOrder)
            precondition(reopened.residentTitle(sharedItem) == "常驻资料" && reopened.residentIcon(sharedItem) == .symbol("star.fill"))
            reopened.removeResident(sharedItem)
            precondition(reopened.tabs[residentTabID] == nil && !reopened.residentItems.contains(sharedItem))
        }
        residentStore.openResidentTab(residentTabID, in: residentWindow)
        precondition(residentStore.owner(of: residentTabID) === residentWindow && residentWindow.active == residentTabID)
        residentStore.restoreClosedWindow()
        precondition(residentStore.windows.flatMap(\.ids).filter { $0 == residentTabID }.count == 1)
        print("PASS: pinned tiles survive closing the owner and restarting without session restoration")

        let shortcutStore = BrowserStore(preferences: Preferences())
        shortcutStore.windows = []; shortcutStore.tabs = [:]; shortcutStore.shortcuts = BrowserShortcut.defaults; shortcutStore.residentOrder = []
        shortcutStore.newWindow()
        let shortcutWindow = shortcutStore.windows[0], shortcut = shortcutStore.shortcuts[0]
        let shortcutItem = ResidentReference.shortcut(shortcut.id)
        shortcutStore.openResidentAddressInNewTab(shortcutItem, in: shortcutWindow)
        let coldCopyID = shortcutWindow.active!
        precondition(shortcutStore.tabs[coldCopyID]?.url == shortcut.url && shortcutStore.shortcutTab(shortcut) == nil)
        shortcutStore.openShortcut(shortcut, in: shortcutWindow)
        let shortcutID = shortcutWindow.active!, shortcutPage = shortcutStore.tabs[shortcutID]!
        precondition(shortcutID != coldCopyID && !shortcutStore.isResidentTab(coldCopyID),
                     "A separate opening of the saved address stays an ordinary tab even when the tile is opened later")
        shortcutStore.close(coldCopyID)
        precondition(shortcutStore.shortcutTab(shortcutStore.shortcuts[0]) === shortcutPage && shortcutStore.isResidentTab(shortcutID))
        precondition(shortcutStore.residentItems.count == 4 && shortcutWindow.ids.count == 1,
                     "Opening a shortcut has one tile and no ordinary tab row")
        let shortcutSubpage = "https://www.wikipedia.org/wiki/Suye"
        shortcutPage.navigate(shortcutSubpage)
        shortcutStore.openShortcut(shortcut, in: shortcutWindow)
        precondition(shortcutWindow.ids == [shortcutID] && shortcutStore.tabs[shortcutID] === shortcutPage && shortcutPage.url == shortcutSubpage,
                     "Clicking an open shortcut keeps the current URL in the same browser tab")
        precondition(!shortcutStore.openResidentLink(shortcutSubpage + "#section", from: shortcutID, newContext: false),
                     "Page anchors stay in the existing page")
        let sameSiteLink = "https://wikipedia.org/wiki/example"
        precondition(shortcutStore.openResidentLink(sameSiteLink, from: shortcutID, newContext: false))
        let sameSiteID = shortcutWindow.active!
        precondition(sameSiteID != shortcutID && shortcutStore.tabs[sameSiteID]?.url == sameSiteLink &&
                     !shortcutStore.isResidentTab(sameSiteID) && shortcutPage.url == shortcutSubpage,
                     "Same-site links open an ordinary tab and leave the shortcut on its current page")
        shortcutStore.preferences.values.browsing.set(.resetPinnedOnOpen, true)
        shortcutStore.openShortcut(shortcut, in: shortcutWindow)
        shortcutStore.preferences.values.browsing.set(.resetPinnedOnOpen, false)
        precondition(shortcutWindow.active == shortcutID && shortcutPage.url == shortcutSubpage &&
                     shortcutStore.tabs[sameSiteID]?.url == sameSiteLink && !shortcutStore.isResidentTab(sameSiteID),
                     "Clicking the tile keeps the current URL even with reset-on-switch enabled")
        shortcutStore.close(sameSiteID)
        shortcutStore.openResidentAddressInNewTab(shortcutItem, in: shortcutWindow)
        let warmCopyID = shortcutWindow.active!
        precondition(warmCopyID != shortcutID && shortcutStore.tabs[warmCopyID]?.url == shortcut.url &&
                     !shortcutStore.isResidentTab(warmCopyID) && shortcutPage.url == shortcutSubpage)
        shortcutStore.close(warmCopyID)
        let externalLink = "https://elsewhere.example/page"
        shortcutStore.preferences.values.peek = true
        precondition(!BrowsingOptions().enabled(.previewPinnedLinks))
        shortcutStore.preferences.values.browsing.set(.previewPinnedLinks, true)
        precondition(shortcutStore.openResidentLink(externalLink, from: shortcutID, newContext: false))
        let peek = shortcutWindow.preview!
        precondition(peek.url == externalLink && shortcutWindow.ids == [shortcutID] && shortcutWindow.active == shortcutID)
        shortcutStore.preferences.values.browsing.set(.rememberDraft, true)
        shortcutWindow.commandEditsCurrent = true
        shortcutWindow.commandText = shortcutSubpage
        shortcutStore.openAddress(in: shortcutWindow)
        precondition(shortcutWindow.commandText == externalLink && shortcutStore.focusedTab(in: shortcutWindow) === peek)
        let editedPreview = "https://elsewhere.example/edited"
        shortcutStore.submitAddress(editedPreview, in: shortcutWindow)
        precondition(peek.url == editedPreview && shortcutPage.url == shortcutSubpage)
        shortcutStore.preferences.values.browsing.set(.rememberDraft, false)
        shortcutStore.close(peek.id)
        precondition(shortcutWindow.preview == nil && shortcutPage.url == shortcutSubpage)
        precondition(shortcutStore.undoPreviewClose(in: shortcutWindow))
        precondition(shortcutWindow.preview?.url == editedPreview && shortcutWindow.active == shortcutID)
        shortcutStore.close(shortcutWindow.preview!.id)
        shortcutStore.restoreClosedTab(in: shortcutWindow)
        precondition(shortcutWindow.preview?.url == editedPreview && shortcutWindow.ids == [shortcutID])
        let external = shortcutWindow.preview!
        shortcutStore.performCommand(.promotePreview, in: shortcutWindow)
        let externalID = external.id
        precondition(shortcutWindow.preview == nil && shortcutWindow.active == externalID && shortcutStore.tabs[externalID] === external &&
                     !shortcutStore.isResidentTab(externalID) && shortcutPage.url == shortcutSubpage,
                     "Expanding Peek moves the existing preview into the ordinary tab list")
        precondition(!shortcutStore.openResidentLink(shortcut.url, from: externalID, newContext: false), "Ordinary tabs keep their existing navigation")
        shortcutStore.close(externalID)
        let meet = "https://meet.google.com/abc-defg-hij"
        shortcutStore.openPreview(externalLink, from: shortcutID)
        precondition(shortcutStore.openResidentLink(meet, from: shortcutWindow.preview!.id, newContext: false))
        let meetingID = shortcutWindow.active!
        precondition(shortcutWindow.preview == nil && shortcutStore.tabs[meetingID]?.url == meet)
        shortcutStore.close(meetingID)
        shortcutStore.selectTab(shortcutID)
        shortcutStore.replacePinnedAddress(shortcutID)
        precondition(shortcutStore.shortcuts[0].url == shortcutSubpage && shortcutStore.shortcutTab(shortcutStore.shortcuts[0]) === shortcutPage)
        shortcutPage.navigate(shortcut.url)
        shortcutStore.resetPinned(shortcutID)
        precondition(shortcutPage.url == shortcutSubpage)
        shortcutPage.navigate(shortcut.url)
        shortcutStore.replacePinnedAddress(shortcutID)

        let pinnedAddress = "https://pinned.example/start"
        shortcutStore.newTab(url: pinnedAddress, in: shortcutWindow)
        let pinnedID = shortcutWindow.active!, pinnedPage = shortcutStore.tabs[pinnedID]!
        shortcutStore.setPinned(pinnedID, true)
        shortcutStore.preferences.values.browsing.set(.popupsInTabs, false)
        precondition(shortcutStore.openResidentLink("https://pinned.example/new", from: pinnedID, newContext: true, background: true))
        let popupID = shortcutWindow.ids.first { $0 != pinnedID && $0 != shortcutID }!
        precondition(shortcutStore.tabs[popupID]?.url == "https://pinned.example/new" && !shortcutStore.isResidentTab(popupID)
                     && shortcutStore.windows.count == 1 && shortcutWindow.active == pinnedID && pinnedPage.url == pinnedAddress,
                     "Explicit new windows from pinned entries become ordinary tabs, including same-site and background links")
        shortcutStore.close(popupID)
        shortcutStore.preferences.values.browsing.set(.popupsInTabs, true)
        shortcutStore.preferences.values.peek = true
        let sameHostLink = "https://pinned.example/next"
        precondition(shortcutStore.openResidentLink(sameHostLink, from: pinnedID, newContext: false))
        let navigatedID = shortcutWindow.active!
        precondition(navigatedID != pinnedID && shortcutStore.tabs[navigatedID]?.url == sameHostLink &&
                     !shortcutStore.isResidentTab(navigatedID) && pinnedPage.url == pinnedAddress && pinnedPage.pinnedURL == pinnedAddress)
        shortcutStore.close(navigatedID)
        shortcutStore.preferences.values.browsing.set(.previewPinnedLinks, true)
        precondition(shortcutStore.openResidentLink(externalLink, from: pinnedID, newContext: false))
        precondition(shortcutWindow.preview?.url == externalLink && shortcutWindow.active == pinnedID)
        shortcutStore.close(shortcutWindow.preview!.id)
        shortcutStore.preferences.values.browsing.set(.previewPinnedLinks, false)
        precondition(shortcutStore.openResidentLink(externalLink, from: pinnedID, newContext: false))
        precondition(shortcutWindow.preview == nil && shortcutWindow.active != pinnedID &&
                     shortcutWindow.active.flatMap { shortcutStore.tabs[$0]?.url } == externalLink,
                     "Turning Peek off sends direct external links to ordinary tabs")
        shortcutStore.close(shortcutWindow.active!)
        shortcutStore.openAddress(in: shortcutWindow)
        shortcutStore.submitAddress(externalLink, in: shortcutWindow)
        let editedAddressID = shortcutWindow.active!
        precondition(shortcutStore.tabs[editedAddressID]?.url == externalLink && !shortcutStore.isResidentTab(editedAddressID) && pinnedPage.url == pinnedAddress,
                     "Submitting a different address from a pinned tile leaves its page intact")
        shortcutStore.close(editedAddressID)
        pinnedPage.navigate("https://pinned.example/subpage")
        shortcutStore.openResidentTab(pinnedID)
        precondition(pinnedPage.url == "https://pinned.example/subpage" && shortcutStore.tabs[pinnedID] === pinnedPage,
                     "Clicking a pinned tile preserves its current URL and tab identity")
        shortcutStore.openResidentAddressInNewTab(.tab(pinnedID), in: shortcutWindow)
        let pinnedCopyID = shortcutWindow.active!
        precondition(pinnedCopyID != pinnedID && shortcutStore.tabs[pinnedCopyID]?.url == pinnedAddress &&
                     !shortcutStore.isResidentTab(pinnedCopyID) && pinnedPage.url == "https://pinned.example/subpage")
        shortcutStore.close(pinnedCopyID)
        shortcutStore.close(pinnedID)
        shortcutStore.openResidentTab(pinnedID)
        precondition(pinnedPage.url == pinnedAddress && !pinnedPage.suspended,
                     "After closing the page, the tile opens its saved URL again")
        shortcutStore.close(pinnedID)
        print("PASS: resident links isolate cross-site, new-window and address-bar destinations")
        shortcutStore.newWindow()
        let shortcutOtherWindow = shortcutStore.windows.last!
        shortcutStore.openShortcut(shortcut, in: shortcutOtherWindow)
        precondition(shortcutOtherWindow.ids.isEmpty && shortcutWindow.active == shortcutID && shortcutStore.owner(of: shortcutID) === shortcutWindow,
                     "Shared shortcuts activate their page's original window")
        shortcutStore.newTab(url: shortcut.url + "/", in: shortcutWindow)
        let independentShortcutID = shortcutWindow.active!
        precondition(!shortcutStore.isResidentTab(independentShortcutID), "An explicitly duplicated ordinary page remains independently visible")
        shortcutStore.saveNow()
        let shortcutRestored = BrowserStore(preferences: Preferences())
        precondition(shortcutRestored.shortcutTab(shortcutRestored.shortcuts[0])?.id == shortcutID && shortcutRestored.isResidentTab(shortcutID),
                     "Shortcut association survives redirects/navigation and session restoration")
        shortcutStore.close(shortcutID)
        precondition(shortcutStore.shortcutTab(shortcutStore.shortcuts[0]) == nil, "Closing a shortcut page clears its open state without deleting the tile")
        shortcutStore.openShortcut(shortcut, in: shortcutWindow)
        precondition(shortcutWindow.active == independentShortcutID && Set(shortcutStore.tabs.keys) == [independentShortcutID, pinnedID] &&
                     shortcutStore.isResidentTab(independentShortcutID) && pinnedPage.suspended,
                     "Opening a shortcut adopts an existing matching ordinary page instead of duplicating it")
        shortcutStore.shortcuts[0].openedTabID = nil
        shortcutStore.saveNow()
        let legacyShortcuts = BrowserStore(preferences: Preferences())
        precondition(legacyShortcuts.shortcutTab(legacyShortcuts.shortcuts[0])?.id == independentShortcutID,
                     "Legacy sessions migrate matching pages, accepting the root URL's trailing slash")
        shortcutStore.openShortcut(shortcut, in: shortcutWindow)
        shortcutStore.setPinned(independentShortcutID, true)
        precondition(!shortcutStore.residentItems.contains(.tab(independentShortcutID)), "A linked pinned page must not add a second tile")
        shortcutStore.setPinned(independentShortcutID, false)
        shortcutStore.removeResident(.shortcut(shortcut.id))
        precondition(!shortcutStore.isResidentTab(independentShortcutID) && shortcutStore.tabs[independentShortcutID] != nil,
                     "Removing the shortcut reveals the original page in the ordinary list without closing it")
        print("PASS: shortcut open identity, single sidebar entry, cross-window reuse, navigation/session persistence, legacy migration and close/removal")

        let entryStore = BrowserStore(preferences: Preferences())
        entryStore.windows = []; entryStore.tabs = [:]; entryStore.shortcuts = [shortcut]; entryStore.residentOrder = []
        entryStore.newWindow()
        let entryWindow = entryStore.windows[0]
        entryStore.openShortcut(shortcut, in: entryWindow, returnToEntry: true)
        let previousID = entryWindow.active!, previousPage = entryStore.tabs[previousID]!
        entryStore.openShortcut(shortcut, in: entryWindow, returnToEntry: true)
        precondition(entryWindow.ids == [previousID], "Command-clicking an unopened tile or a page at its entry opens only one page")
        previousPage.navigate("https://other.example/redirect-target")
        previousPage.back = true
        entryStore.newWindow()
        let otherEntryWindow = entryStore.windows.last!
        entryStore.openShortcut(shortcut, in: otherEntryWindow, returnToEntry: true)
        let reopenedID = entryWindow.active!
        precondition(otherEntryWindow.ids.isEmpty && reopenedID != previousID && entryStore.tabs[reopenedID]?.url == shortcut.url)
        precondition(entryStore.shortcutTab(entryStore.shortcuts[0])?.id == reopenedID && entryStore.tabs[previousID] === previousPage &&
                     entryStore.ordinaryTabIDs(in: entryWindow) == [previousID] && previousPage.back &&
                     previousPage.url == "https://other.example/redirect-target",
                     "Command-clicking a shared shortcut reopens the entry in its owning window and keeps the previous page and its history")
        entryStore.openShortcut(shortcut, in: entryWindow)
        precondition(entryWindow.active == reopenedID && entryWindow.ids.count == 2)

        entryStore.newTab(url: "https://pinned.example/entry", in: entryWindow)
        let previousPinnedID = entryWindow.active!, previousPinned = entryStore.tabs[previousPinnedID]!
        entryStore.setPinned(previousPinnedID, true)
        previousPinned.customTitle = "Pinned entry"
        previousPinned.customIcon = .text("P")
        previousPinned.navigate("https://pinned.example/redirect-target")
        entryStore.split(previousPinnedID, beside: previousID, edge: .left)
        let previousSplit = entryWindow.groups.first { $0.ids.contains(previousPinnedID) }!
        let tileOrder = entryStore.residentItems
        entryStore.openResidentTab(previousPinnedID, in: entryWindow, returnToEntry: true)
        let newPinnedID = entryWindow.active!, newPinned = entryStore.tabs[newPinnedID]!
        precondition(newPinnedID != previousPinnedID && newPinned.pinnedURL == "https://pinned.example/entry" && newPinned.url == newPinned.pinnedURL &&
                     newPinned.customTitle == "Pinned entry" && newPinned.customIcon == .text("P"))
        precondition(entryStore.residentItems == tileOrder.map { $0 == .tab(previousPinnedID) ? .tab(newPinnedID) : $0 })
        precondition(entryWindow.groups.contains(previousSplit) && entryStore.tabs[previousPinnedID] === previousPinned &&
                     !entryStore.isResidentTab(previousPinnedID) && previousPinned.url == "https://pinned.example/redirect-target",
                     "Resetting a pinned tile keeps its order and leaves the old page in its original split")
        entryStore.close(reopenedID)
        previousPage.navigate(shortcut.url)
        entryStore.saveNow()
        let restoredEntries = BrowserStore(preferences: Preferences())
        precondition(restoredEntries.shortcutTab(restoredEntries.shortcuts[0]) == nil && !restoredEntries.isResidentTab(previousID) &&
                     restoredEntries.residentItems.contains(.tab(newPinnedID)),
                     "A previous page kept by Command-click stays independent after restoring the session")
        print("PASS: Command-click reopens resident entries while preserving the previous page, split, metadata and tile order")

        let zen = BrowserStore(preferences: Preferences())
        zen.windows = []; zen.tabs = [:]; zen.newWindow(url: "https://example.org/pin")
        let zenWindow = zen.windows[0], a = zenWindow.active!
        zen.tabs[a]!.url = "https://example.org/pin"
        zen.newTab(url: "https://example.org/second", in: zenWindow); let b = zenWindow.active!
        zen.newTab(url: "https://example.org/third", in: zenWindow); let c = zenWindow.active!
        zen.selectTab(a); zen.selectTab(c); zen.close(c)
        precondition(zenWindow.active == a, "Accepted closes select the previous recent page")
        let countBeforeInput = zen.tabs.count
        let currentPage = zen.tabs[a]
        let rememberDraft = zen.preferences.values.browsing.enabled(.rememberDraft)
        precondition(!BrowsingOptions().enabled(.rememberDraft))
        zen.preferences.values.browsing.set(.rememberDraft, true)
        zen.toggleNewTabInput(in: zenWindow)
        precondition(zen.tabs.count == countBeforeInput && zenWindow.showCommand && !zenWindow.commandEditsCurrent)
        zenWindow.commandText = "draft search"
        zen.toggleNewTabInput(in: zenWindow)
        precondition(!zenWindow.showCommand && zenWindow.active == a && zen.tabs[a] === currentPage && zen.tabs.count == countBeforeInput)
        zen.toggleNewTabInput(in: zenWindow)
        precondition(zenWindow.showCommand && zenWindow.commandText == "draft search", "Reopening input restores the remembered draft")
        zen.preferences.values.browsing.set(.rememberDraft, false)
        zen.toggleNewTabInput(in: zenWindow)
        precondition(!zenWindow.showCommand && zenWindow.commandText.isEmpty, "Dismissal clears the draft when remembering is disabled")
        precondition(zen.commandSwitchTabs(in: zenWindow).map(\.id) == [b], "Empty input suggests switching away from the current tab")
        zen.toggleNewTabInput(in: zenWindow)
        zenWindow.commandText = "another draft"
        zenWindow.pendingSplit = PendingSplit(target: a, edge: .right)
        zen.selectTab(b)
        precondition(zenWindow.active == b && !zenWindow.showCommand && zenWindow.commandText.isEmpty && zenWindow.pendingSplit == nil)
        zen.selectTab(a)
        zen.preferences.values.browsing.set(.rememberDraft, rememberDraft)
        print("PASS: new-tab input toggles without replacing the active page and respects draft preferences")
        zen.preferences.values.browsing.set(.newTabOnTop, true)
        zen.newTab(url: "https://example.org/top", in: zenWindow)
        precondition(zenWindow.ids.first == zenWindow.active)
        zen.preferences.values.browsing.set(.recentTabCycle, false)
        zen.selectTab(a); zen.cycleRecentTab(in: zenWindow)
        precondition(zenWindow.cycleCandidate == zenWindow.ids[(zenWindow.ids.firstIndex(of: a)! + 1) % zenWindow.ids.count],
                     "List cycling must start from the active index")
        zen.finishTabCycle(); zen.setPinned(a, true); zen.tabs[a]!.navigate("https://example.org/changed")
        zen.preferences.values.browsing.choices["pinnedClose"] = "reset-unload-switch"
        zen.selectTab(a); zen.closeFromInteraction(a)
        precondition(zen.tabs[a] != nil && zen.tabs[a]!.url == "https://example.org/pin" && zen.tabs[a]!.suspended && zenWindow.active != a)
        zen.preferences.values.browsing.set(.middleClickClose, false)
        zen.closeFromInteraction(b, middle: true); precondition(zen.tabs[b] != nil)
        zen.preferences.values.browsing.set(.closeOnBack, true)
        zen.goBack(b); precondition(zen.tabs[b] == nil)
        zen.saveNow()
        precondition(Preferences().values.browsing.choice("pinnedClose", default: "close") == "reset-unload-switch")
        for mode in ["close", "reset-unload-switch", "unload-switch", "reset-switch", "switch", "reset", "future-mode"] {
            let modes = BrowserStore(preferences: Preferences()); modes.windows = []; modes.tabs = [:]
            modes.preferences.values.browserOptions = BrowsingOptions()
            modes.newWindow(url: "https://pinned.example/original")
            let w = modes.windows[0], pin = w.active!; let identity = modes.tabs[pin]!
            modes.setPinned(pin, true); modes.newTab(url: "https://ordinary.example", in: w); let ordinary = w.active!
            modes.selectTab(pin); identity.navigate("https://pinned.example/changed")
            modes.preferences.values.browsing.choices["pinnedClose"] = mode
            modes.closeFromInteraction(pin)
            if mode == "close" || mode == "future-mode" {
                precondition(modes.tabs[pin] === identity && identity.suspended && w.active == ordinary)
                precondition(modes.residentItems.contains(.tab(pin)))
            }
            else {
                precondition(modes.tabs[pin] === identity && identity.pinned)
                precondition(identity.url == (mode.contains("reset") ? "https://pinned.example/original" : "https://pinned.example/changed"))
                precondition(identity.suspended == mode.contains("unload"))
                precondition(w.active == (mode.contains("switch") ? ordinary : pin))
            }
        }
        let favorites = BrowserStore(preferences: Preferences())
        favorites.windows = []; favorites.tabs = [:]; favorites.shortcuts = BrowserShortcut.defaults; favorites.residentOrder = []; favorites.bookmarks = []
        favorites.preferences.values.browserOptions = BrowsingOptions()
        favorites.preferences.values.restoreSession = true
        favorites.newWindow(url: "https://favorite.example/original")
        let fw = favorites.windows[0], fa = fw.active!, identity = favorites.tabs[fa]!
        favorites.newTab(url: "https://favorite.example/second", in: fw); let fb = fw.active!
        favorites.split(fa, beside: fb, edge: .left)
        let splitBeforeFavorite = fw.groups
        precondition(favorites.applyDrop(fa, action: .favorite(window: fw.id, before: nil)))
        precondition(fw.groups == splitBeforeFavorite && favorites.tabs[fa] === identity && identity.pinned)
        precondition(favorites.favoriteTabIDs == [fa] && !favorites.residentItems.contains(.tab(fa)))
        precondition(favorites.bookmarks.isEmpty, "Dragging above the divider must not create a bookmark")
        let bookmarkCount = favorites.bookmarks.count
        precondition(favorites.dropFavorite(fa, in: fw.id, before: nil) && favorites.bookmarks.count == bookmarkCount)
        favorites.selectTab(fb)
        let secondPage = favorites.tabs[fb]!
        precondition(favorites.commandAvailable(.toggleFavorite, in: fw))
        favorites.performCommand(.toggleFavorite, in: fw)
        precondition(favorites.favoriteTabIDs == [fa, fb] && favorites.bookmarks.count == bookmarkCount)
        precondition(favorites.tabs[fb] === secondPage && fw.active == fb && fw.groups == splitBeforeFavorite)
        let secondFavoriteID = secondPage.favoriteID
        precondition(favorites.commandAvailable(.toggleFavorite, in: fw))
        favorites.performCommand(.toggleFavorite, in: fw)
        precondition(favorites.favoriteTabIDs == [fa] && !secondPage.pinned && secondPage.favoriteID == nil)
        precondition(!favorites.favoriteDefinitions.contains { $0.id == secondFavoriteID })
        precondition(favorites.tabs[fb] === secondPage && fw.active == fb && fw.groups == splitBeforeFavorite)
        precondition(favorites.bookmarks.count == bookmarkCount)
        favorites.dropFavorite(fb, in: fw.id, before: fa)
        precondition(favorites.favoriteTabIDs == [fb, fa])
        let favoriteOrder = favorites.residentOrder, favoriteGroups = fw.groups
        precondition(!favorites.dropFavorite(fb, in: fw.id, before: fb))
        precondition(!favorites.dropFavorite(fa, in: fw.id, before: UUID()))
        precondition(favorites.residentOrder == favoriteOrder && fw.groups == favoriteGroups)
        favorites.renameTab(fa, to: "常用资料")
        favorites.editResident(.tab(fa), title: "常用资料", icon: .text("📘"))
        let replacementAddress = "https://favorite.example/reading"
        identity.navigate(replacementAddress)
        favorites.replacePinnedAddress(fa)
        identity.contentColorHex = "1d3557"
        // Legacy sessions copied the cached favorite title into customTitle.
        let secondDefinition = favorites.shortcuts.firstIndex { $0.id == secondPage.favoriteID }!
        favorites.shortcuts[secondDefinition].title = "Previous document title"
        favorites.shortcuts[secondDefinition].favoriteTitleIsCustom = nil
        secondPage.customTitle = "Previous document title"
        secondPage.title = "Current document title"
        favorites.saveNow()
        let favoriteRestore = BrowserStore(preferences: Preferences())
        precondition(favoriteRestore.favoriteTabIDs == [fb, fa])
        precondition(favoriteRestore.tabs[fb]?.displayTitle == "Current document title")
        precondition(favoriteRestore.tabs[fb]?.customTitle == nil)
        precondition(favoriteRestore.tabs[fa]?.customTitle == "常用资料")
        precondition(favoriteRestore.tabs[fa]?.contentColorHex == "1d3557" && favoriteRestore.tabs[fa]?.favoriteID == identity.favoriteID)
        precondition(favoriteRestore.favoriteDefinitions.last?.title == "常用资料" && favoriteRestore.favoriteDefinitions.last?.customIcon == .text("📘"))
        precondition(favoriteRestore.tabs[fa]?.pinnedURL == replacementAddress && favoriteRestore.favoriteDefinitions.last?.url == replacementAddress)
        // Closing a background favorite in a split must not steal focus.
        favorites.newTab(url: "https://ordinary.example/reading", in: fw); let reading = fw.active!
        favorites.close(fa)
        precondition(fw.active == reading && identity.suspended && favorites.tabs[fa] === identity)
        precondition(favorites.favoriteTabIDs.contains(fa) && fw.groups.first { $0.ids.contains(fa) }?.ids.count == 1)
        favorites.selectTab(fb); favorites.close(fb)
        precondition(fw.active != fb && favorites.tabs[fb]?.suspended == true)
        favorites.newWindow(url: "https://other-window.example")
        let fw2 = favorites.windows.last!
        precondition(favorites.dropFavorite(fa, in: fw2.id, before: fb))
        precondition(favorites.owner(of: fa) === fw2 && favorites.tabs[fa] === identity && identity.pinnedURL == replacementAddress)
        favorites.unsplit(fa)
        precondition(identity.favoriteID != nil, "Leaving a split using the menu preserves a favorite")
        precondition(favorites.dropResident(.tab(fa), in: fw2.id, before: nil))
        precondition(identity.favoriteID == nil && identity.pinned && favorites.residentItems.contains(.tab(fa)))
        favorites.dropFavorite(fa, in: fw2.id, before: nil)
        precondition(favorites.applyDrop(fa, action: .tab(window: fw2.id, before: nil)))
        precondition(identity.favoriteID == nil && !identity.pinned && favorites.bookmarks.count == bookmarkCount)
        precondition(favorites.tabs[fa] === identity, "Unfavoriting preserves both the tab instance and the bookmark")
        favorites.preferences.values.restoreSession = false; favorites.saveNow()
        let noSession = BrowserStore(preferences: Preferences())
        precondition(noSession.windows.isEmpty && noSession.favoriteDefinitions.count == 1)
        noSession.newWindow()
        let lazyFavorite = noSession.tabs[noSession.favoriteTabIDs[0]]!
        precondition(lazyFavorite.url == "https://favorite.example/second" && lazyFavorite.web == nil && lazyFavorite.pinned)
        precondition(noSession.tabRowCloseAction(for: lazyFavorite) == .removeFavorite)
        precondition(lazyFavorite.customTitle == nil && lazyFavorite.displayTitle == "Previous document title")
        noSession.newTab(url: "https://favorite.example/only-open", in: noSession.windows[0])
        let onlyOpen = noSession.tabs[noSession.windows[0].active!]!
        noSession.dropFavorite(onlyOpen.id, in: noSession.windows[0].id, before: nil)
        noSession.performTabRowClose(.closePage, for: onlyOpen)
        precondition(noSession.windows[0].active == nil, "Closing a pin must not open another saved URL")
        noSession.performTabRowClose(.removeFavorite, for: onlyOpen)
        precondition(noSession.favoriteTabIDs == [lazyFavorite.id] && noSession.tabs[onlyOpen.id] == nil)
        let definition = lazyFavorite.favoriteID
        noSession.windows[0].closing = true
        noSession.removeClosedTab(lazyFavorite.id)
        precondition(noSession.favoriteDefinitions.first?.id == definition)
        noSession.windows = []; noSession.newWindow()
        precondition(noSession.favoriteTabIDs.count == 1 && noSession.tabs[noSession.favoriteTabIDs[0]]?.web == nil)
        favorites.preferences.values.restoreSession = true
        let closingFavorites = BrowserStore(preferences: Preferences())
        closingFavorites.windows = []; closingFavorites.tabs = [:]; closingFavorites.shortcuts = []; closingFavorites.residentOrder = []
        closingFavorites.bookmarks = []; closingFavorites.closedTabs = []
        closingFavorites.newWindow(url: "https://close-favorite.example/live")
        let closingWindow = closingFavorites.windows[0], liveID = closingWindow.active!, liveTab = closingFavorites.tabs[liveID]!
        closingFavorites.bookmarks = [Bookmark(title: "Independent", url: liveTab.url, folder: "Keep")]
        let savedFolder = FavoriteFolder(title: "Reading")
        closingFavorites.favoriteFolders = [savedFolder]
        closingFavorites.dropFavorite(liveID, in: closingWindow.id, before: nil, folder: savedFolder.id)
        closingFavorites.newTab(url: "https://close-favorite.example/sibling", in: closingWindow)
        let siblingID = closingWindow.active!, siblingTab = closingFavorites.tabs[siblingID]!
        closingFavorites.split(liveID, beside: siblingID, edge: .left)
        // A plain bridge view needs no Chromium engine: drive the asynchronous
        // approval/cancellation delegate callbacks explicitly.
        let closingView = PBWebView(frame: .zero)
        liveTab.web = closingView
        let retainedDefinition = liveTab.favoriteID, retainedOrder = closingFavorites.residentOrder, retainedLayout = closingWindow.groups
        liveTab.page(closingView, titleChanged: "Renamed document")
        precondition(liveTab.displayTitle == "Renamed document" && closingFavorites.favoriteDefinitions.first?.title == "Renamed document")
        precondition(closingFavorites.editResident(.tab(liveID), title: "Renamed document", icon: .text("📘")))
        precondition(liveTab.customTitle == nil, "Changing only the icon must preserve automatic titles")
        liveTab.url += "/unrelated"
        liveTab.page(closingView, titleChanged: "Another page")
        precondition(closingFavorites.favoriteDefinitions.first?.title == "Renamed document")
        liveTab.url = liveTab.pinnedURL!
        closingFavorites.renameTab(liveID, to: "Reading")
        liveTab.page(closingView, titleChanged: "Renamed again")
        precondition(liveTab.displayTitle == "Reading" && closingFavorites.favoriteDefinitions.first?.title == "Reading")
        closingFavorites.renameTab(liveID, to: "")
        precondition(liveTab.displayTitle == "Renamed again" && closingFavorites.favoriteDefinitions.first?.title == "Renamed again")
        precondition(closingFavorites.tabRowCloseAction(for: siblingTab) == .closeTab)
        precondition(closingFavorites.tabRowCloseAction(for: liveTab) == .closePage)
        closingFavorites.performTabRowClose(.closePage, for: liveTab)
        precondition(liveTab.pendingResidentClose && liveTab.favoriteID == retainedDefinition && closingFavorites.residentOrder == retainedOrder)
        closingFavorites.performTabRowClose(.removeFavorite, for: liveTab)
        precondition(closingWindow.groups == retainedLayout && closingFavorites.closedTabs.isEmpty, "A close request cannot remove a favorite before approval")
        liveTab.pageCloseCancelled(closingView)
        precondition(closingFavorites.tabRowCloseAction(for: liveTab) == .closePage)
        precondition(!liveTab.pendingResidentClose && liveTab.favoriteID == retainedDefinition && closingFavorites.residentOrder == retainedOrder)
        precondition(closingWindow.groups == retainedLayout && liveTab.web === closingView, "Cancelled close keeps the favorite, page and split")
        liveTab.url += "/subpage"
        closingFavorites.performTabRowClose(.closePage, for: liveTab)
        liveTab.pageClosed(closingView)
        precondition(closingFavorites.tabRowCloseAction(for: liveTab) == .removeFavorite)
        closingFavorites.performTabRowClose(.closePage, for: liveTab)
        precondition(closingFavorites.tabs[liveID] === liveTab && liveTab.suspended && liveTab.web == nil)
        precondition(liveTab.favoriteID == retainedDefinition && closingFavorites.residentOrder == retainedOrder)
        precondition(closingWindow.currentLayout == .page(siblingID) && closingFavorites.tabs[siblingID] === siblingTab)
        precondition(closingFavorites.bookmarks.contains { $0.url == "https://close-favorite.example/live" })
        precondition(closingFavorites.closedTabs.isEmpty)
        closingFavorites.dropFavorite(siblingID, in: closingWindow.id, before: nil)
        closingFavorites.closeFromInteraction(siblingID)
        precondition(closingWindow.active == nil && closingWindow.currentLayout == nil)
        precondition(closingFavorites.favoriteTabIDs.count == 2 && siblingTab.suspended)
        closingFavorites.saveNow()
        let restartedFavorites = BrowserStore(preferences: Preferences())
        let restartedWindow = restartedFavorites.windows.first { $0.id == closingWindow.id }!
        precondition(restartedWindow.active == nil && restartedWindow.currentLayout == nil)
        precondition(restartedFavorites.tabs[liveID]?.suspended == true && restartedFavorites.favoriteTabIDs.count == 2)
        let closedPin = restartedFavorites.tabs[liveID]!
        precondition(restartedFavorites.tabRowCloseAction(for: closedPin) == .removeFavorite)
        restartedFavorites.performTabRowClose(.removeFavorite, for: closedPin)
        precondition(restartedFavorites.tabs[liveID] == nil && !restartedWindow.ids.contains(liveID))
        precondition(restartedFavorites.favoriteTabIDs == [siblingID] && restartedFavorites.ordinaryTabIDs(in: restartedWindow).isEmpty)
        precondition(restartedFavorites.closedTabs.count == 1 && restartedFavorites.closedTabs.last?.tab.url == liveTab.pinnedURL)
        precondition(restartedFavorites.archivedTabs.last?.recoveryID == restartedFavorites.closedTabs.last?.id)
        precondition(restartedWindow.active == nil && restartedFavorites.bookmarks.contains { $0.url == liveTab.pinnedURL })
        precondition(restartedFavorites.saveNow())
        let recoveryStore = BrowserStore(preferences: Preferences())
        precondition(recoveryStore.favoriteTabIDs == [siblingID])
        recoveryStore.restoreClosedTab(in: recoveryStore.windows.first)
        let restoredPin = recoveryStore.tabs[recoveryStore.favoriteTabIDs[0]]!
        precondition(restoredPin.favoriteID == retainedDefinition && restoredPin.url == liveTab.pinnedURL)
        precondition(recoveryStore.favoriteFolderID(for: restoredPin.id) == savedFolder.id && restoredPin.customIcon == .text("📘"))
        precondition(recoveryStore.residentOrder == closingFavorites.residentOrder && recoveryStore.closedTabs.isEmpty)
        precondition(recoveryStore.tabRowCloseAction(for: restoredPin) == .closePage)
        recoveryStore.performTabRowClose(.removeFavorite, for: restoredPin)
        precondition(recoveryStore.tabs[restoredPin.id] === restoredPin, "A stale X cannot remove a reopened page")
        print("PASS: pinned rows close with minus, remove with X, and restore the pin and folder after restart")
        closingFavorites.openResidentTab(liveID)
        precondition(closingWindow.active == liveID && closingWindow.currentLayout == .page(liveID))
        closingFavorites.removeFromFixedArea(liveID, in: closingWindow)
        precondition(closingFavorites.favoriteTabIDs == [siblingID] && !liveTab.pinned)
        print("PASS: closing favorites preserves their order and definitions, even across cancellation and restart")
        let inputStore = BrowserStore(preferences: Preferences())
        inputStore.windows = []; inputStore.tabs = [:]; inputStore.shortcuts = []
        inputStore.newWindow(url: "https://input.example/current")
        let inputWindow = inputStore.windows[0], current = inputWindow.active!, currentTab = inputStore.tabs[current]!
        inputStore.performCommand(.splitRight, in: inputWindow)
        precondition(inputWindow.ids == [current] && inputWindow.showCommand &&
                     inputWindow.presentedLayout?.ids == [current, inputWindow.pendingSplit!.placeholder],
                     "Split input presents a temporary pane without storing a blank tab")
        inputStore.toggleNewTabInput(in: inputWindow)
        precondition(!inputWindow.showCommand && inputWindow.pendingSplit == nil && inputWindow.ids == [current], "Toggling input off cancels the pending split")
        inputStore.performCommand(.splitRight, in: inputWindow)
        inputStore.openAddress(in: inputWindow, newTab: true)
        inputStore.submitAddress("https://input.example/ordinary", in: inputWindow)
        precondition(inputWindow.groups.count == 2, "A later new-tab action must not commit a cancelled split")
        let ordinary = inputWindow.active!, ordinaryTab = inputStore.tabs[ordinary]!
        let focusRequest = inputWindow.commandFocusRequest
        inputStore.selectTab(current)
        inputStore.performCommand(.splitRight, in: inputWindow)
        precondition(inputWindow.commandFocusRequest != focusRequest && inputStore.canChooseTabForSplit(ordinary, in: inputWindow))
        inputStore.chooseTabForSplit(ordinary, in: inputWindow)
        precondition(inputWindow.currentLayout?.ids == [current, ordinary] && !inputWindow.showCommand &&
                     inputWindow.pendingSplit == nil && inputStore.tabs[ordinary] === ordinaryTab)
        inputStore.unsplit(ordinary)
        inputStore.selectTab(current); inputStore.performCommand(.splitBottom, in: inputWindow)
        inputStore.submitAddress("https://input.example/split", in: inputWindow)
        precondition(inputWindow.currentLayout?.ids == [current, inputWindow.active!] && inputStore.tabs[current] === currentTab)
        inputStore.newTab(in: inputWindow)
        let placeholder = inputWindow.active!
        inputStore.saveNow()
        let cleaned = BrowserStore(preferences: Preferences())
        precondition(cleaned.tabs[placeholder] == nil && cleaned.tabs[current]?.url == "https://input.example/current")
        precondition(cleaned.windows[0].active != placeholder && cleaned.windows[0].groups.count == 2, "Restoring an old placeholder preserves real pages and split layouts")
        inputStore.windows = []; inputStore.tabs = [:]; inputStore.newWindow(); inputStore.saveNow()
        let emptyRestored = BrowserStore(preferences: Preferences())
        precondition(emptyRestored.windows.count == 1 && emptyRestored.tabs.isEmpty && emptyRestored.windows[0].showCommand)
        print("PASS: new windows, legacy settings, deferred split submission and session restore do not leave New tab placeholders")
        let groupStore = BrowserStore(preferences: Preferences())
        groupStore.windows = []; groupStore.tabs = [:]; groupStore.shortcuts = []
        groupStore.closedTabs = []; groupStore.archivedTabs = []
        groupStore.newWindow(url: "https://batch.example/first")
        let from = groupStore.windows[0], firstGrouped = from.active!
        groupStore.newTab(url: "https://batch.example/second", in: from)
        let secondGrouped = from.active!, original = groupStore.tabs[secondGrouped]!
        groupStore.newTab(url: "https://batch.example/third", in: from)
        let thirdGrouped = from.active!
        groupStore.selectTab(firstGrouped)
        groupStore.selectSidebarTab(secondGrouped, in: from, modifiers: .shift)
        precondition(from.selectedSidebarTabs == [firstGrouped, secondGrouped] && from.active == firstGrouped)
        groupStore.selectSidebarTab(thirdGrouped, in: from, modifiers: .command)
        groupStore.selectSidebarTab(thirdGrouped, in: from, modifiers: .command)
        precondition(from.selectedSidebarTabs == [firstGrouped, secondGrouped])
        groupStore.moveSidebarTabs(from.selectedSidebarTabs, from: from)
        let to = groupStore.owner(of: secondGrouped)!
        precondition(to !== from && Set(to.ids) == [firstGrouped, secondGrouped] && from.ids == [thirdGrouped])
        precondition(groupStore.tabs[secondGrouped] === original)
        groupStore.close(secondGrouped)
        let item = groupStore.archivedTabs.last!
        precondition(item.recoveryID == groupStore.closedTabs.last?.id)
        groupStore.restoreArchivedTab(item.id, in: to)
        precondition(groupStore.archivedTabs.isEmpty && groupStore.closedTabs.isEmpty && to.ids.count == 2)
        print("PASS: additive and range selection, batch moves preserve identity, Archive and reopen share recovery")
        let extensionStore = BrowserStore(preferences: Preferences())
        let legacyExtension = try! JSONDecoder().decode(ImportedExtension.self, from: Data("{\"id\":\"legacy\",\"name\":\"Legacy\",\"version\":\"1\"}".utf8))
        extensionStore.extensions = [legacyExtension, ImportedExtension(id: "disabled", name: "Disabled", version: "1", enabled: false, pinnedToAddressBar: true)]
        precondition(extensionStore.pinnedExtensions.isEmpty, "Legacy extensions default to unpinned and disabled pins remain hidden")
        let extensionLayouts = extensionStore.windows.map(\.snapshot), extensionPages = extensionStore.tabs
        extensionStore.setExtensionPinned("legacy", pinned: true)
        precondition(extensionStore.pinnedExtensions.map(\.id) == ["legacy"] && !extensionStore.extensionRestartNeeded,
                     "Pinning is immediate without requiring an engine restart")
        precondition(BrowserStore(preferences: Preferences()).extensions.first { $0.id == "legacy" }?.pinnedToAddressBar == true,
                     "Pins persist across a full store restart")
        precondition(extensionStore.windows.map(\.snapshot) == extensionLayouts && extensionStore.tabs.allSatisfy { extensionPages[$0.key] === $0.value },
                     "Extension pins do not alter layouts or browser objects")
        extensionStore.recordImportedExtensions([ImportedExtension(id: "legacy", name: "Updated", version: "2")])
        precondition(extensionStore.pinnedExtensions.first?.name == "Updated", "Reimport preserves the existing pin")
        extensionStore.extensionRestartNeeded = false
        extensionStore.setExtensionPinned("legacy", pinned: false)
        extensionStore.setExtensionPinned("missing", pinned: true)
        let restoredExtensions = BrowserStore(preferences: Preferences())
        precondition(restoredExtensions.pinnedExtensions.isEmpty && restoredExtensions.extensions.first { $0.id == "legacy" }?.pinnedToAddressBar == false)
        extensionStore.extensions[0].enabled = true
        precondition(extensionStore.pinnedExtensions.map(\.id) == ["disabled"], "Reenabling an extension restores its saved pin")
        let importingStore = BrowserStore(preferences: Preferences())
        importingStore.bookmarks = [Bookmark(title: "Existing", url: "https://import.example/existing", folder: "Keep")]
        importingStore.history = [HistoryEntry(title: "Existing", url: "https://import.example/existing", date: Date(timeIntervalSince1970: 100))]
        importingStore.newWindow(url: "https://import.example/live")
        let importLayouts = importingStore.windows.map(\.snapshot), importPages = importingStore.tabs
        let importBookmark = Bookmark(title: "Imported", url: "https://import.example/new", folder: "Source/Folder")
        let importVisit = HistoryEntry(title: "Imported", url: "https://import.example/new", date: Date(timeIntervalSince1970: 200))
        let importedCounts = importingStore.importLibrary(bookmarks: [importBookmark], history: [importVisit])!
        precondition(importedCounts.bookmarks == 1 && importedCounts.history == 1)
        let importedRestore = BrowserStore(preferences: Preferences())
        precondition(importedRestore.bookmarks.count == 2 && importedRestore.history.count == 2)
        precondition(importingStore.importLibrary(bookmarks: [importBookmark], history: [importVisit])?.total == 0)
        precondition(importingStore.windows.map(\.snapshot) == importLayouts && importingStore.tabs.allSatisfy { importPages[$0.key] === $0.value })
        let libraryURL = LocalFiles.directory.appendingPathComponent("Library.json")
        let preservedLibrary = LocalFiles.directory.appendingPathComponent("Library.before-import.json")
        try! FileManager.default.moveItem(at: libraryURL, to: preservedLibrary)
        try! FileManager.default.createDirectory(at: libraryURL, withIntermediateDirectories: false)
        let failedBookmark = Bookmark(title: "Retry", url: "https://import.example/retry", folder: "Source")
        precondition(importingStore.importLibrary(bookmarks: [failedBookmark], history: []) == nil)
        precondition(importingStore.bookmarks.count == 2 && importingStore.history.count == 2, "A failed save must roll back the in-memory merge")
        try! FileManager.default.removeItem(at: libraryURL)
        try! FileManager.default.moveItem(at: preservedLibrary, to: libraryURL)
        precondition(importingStore.importLibrary(bookmarks: [failedBookmark], history: [])?.bookmarks == 1)
        precondition(BrowserStore(preferences: Preferences()).bookmarks.count == 3)
        importingStore.isQuitting = true
        precondition(importingStore.importLibrary(bookmarks: [Bookmark(title: "Late", url: "https://import.example/late", folder: "")], history: []) == nil)
        // Quick-picker projection: discard no Chromium nodes, even when its
        // display removes empty branches and skips imported wrapper folders.
        let quickTree = try! JSONDecoder().decode([BookmarkNode].self, from: Data(#"""
        [{"id":"1","parentId":"0","title":"Bar","folderType":"bookmarks-bar","children":[]},
         {"id":"2","parentId":"0","title":"Other","folderType":"other","children":[
          {"id":"empty","parentId":"2","title":"Empty","children":[{"id":"empty-child","parentId":"empty","title":"Empty child","children":[]}]},
          {"id":"wrap","parentId":"2","title":"Imported","children":[{"id":"wrap2","parentId":"wrap","title":"Bookmarks Bar","children":[
           {"id":"a","parentId":"wrap2","title":"Guide","url":"https://guide.example"},
           {"id":"chain","parentId":"wrap2","title":"Outer","children":[{"id":"topic","parentId":"chain","title":"研究","children":[
            {"id":"b","parentId":"topic","title":"Résumé","url":"https://shared.example"},
            {"id":"c","parentId":"topic","title":"Same URL","url":"https://shared.example"}]}]},
           {"id":"d","parentId":"wrap2","title":"Last","url":"https://last.example"}]}]}]}]
        """#.utf8))
        let quickOriginal = quickTree
        let quick = BookmarkQuickList(roots: quickTree, migrationFolderTitle: "Imported")
        precondition(quick.roots.map(\.id) == ["wrap2"])
        precondition(quick.bookmarks.map(\.id) == ["a", "b", "c", "d"])
        precondition(quick.rows(expanded: []).map(\.id) == ["wrap2"])
        let unfolded = quick.rows(expanded: ["wrap2", "chain", "topic"])
        precondition(unfolded.map(\.id) == ["wrap2", "a", "chain", "topic", "b", "c", "d"])
        precondition(unfolded.map(\.depth) == [0, 1, 1, 2, 3, 3, 1])
        precondition(quick.count(in: quick.roots[0]) == 4)
        precondition(quick.searchRows("研究").map(\.id) == ["b", "c"] && quick.searchRows("resume").map(\.id) == ["b"])
        precondition(quick.searchRows("shared.example").count == 2 && quick.searchRows("missing").isEmpty)
        precondition(quick.path(of: quick.bookmarks[1]) == tr("其他书签") + " / Imported / Bookmarks Bar / Outer / 研究")
        precondition(quickTree == quickOriginal)
        precondition(BookmarkQuickList(roots: Array(quickTree.prefix(1))).roots.isEmpty)
        precondition(BookmarkQuickList(roots: quickTree).roots.map(\.id) == ["wrap"])
        precondition(BookmarkQuickList(roots: quickTree, migrationFolderTitle: "Bookmarks Bar").roots.map(\.id) == ["wrap"])
        let splitRoots = BookmarkQuickList(roots: [
            BookmarkNode(id: "bar", parentId: "0", title: "Bar", children: [BookmarkNode(id: "x", parentId: "bar", title: "A", url: "https://same.example")]),
            BookmarkNode(id: "other", parentId: "0", title: "Other", children: [BookmarkNode(id: "y", parentId: "other", title: "A", url: "https://same.example")])])
        precondition(splitRoots.roots.map(\.id) == ["x", "y"] && splitRoots.bookmarks.count == 2)
        precondition(splitRoots.searchRows("A").map(\.detail) == ["Bar", "Other"])
        let sameFolder = BookmarkQuickList(roots: [BookmarkNode(id: "topic", title: "Research", children: [
            BookmarkNode(id: "one", title: "Setup Guide", url: "https://first.example/start"),
            BookmarkNode(id: "two", title: "setup guide", url: "https://second.example/start"),
            BookmarkNode(id: "three", title: "Install Guide", url: "https://second.example/install"),
            BookmarkNode(id: "four", title: "Install Guide", url: "https://second.example/legacy"),
            BookmarkNode(id: "five", title: "Reference Guide", url: "https://second.example/reference")])])
        precondition(sameFolder.roots.map(\.id) == ["topic"])
        precondition(sameFolder.rows(expanded: ["topic"]).allSatisfy { $0.detail == nil })
        precondition(sameFolder.searchRows("guide").map(\.detail) == ["first.example", "second.example", "https://second.example/install", "https://second.example/legacy", nil])
        precondition(sameFolder.searchRows("first.example").map(\.detail) == [nil])
        print("PASS: quick bookmarks preserve user folders, unwrap known migration folders and distinguish same-title search results")
        let websiteStore = BrowserStore(preferences: Preferences())
        let cutoff = Date(timeIntervalSince1970: 1800000000)
        let older = HistoryEntry(title: "Keep", url: "https://older.example", date: cutoff.addingTimeInterval(-1))
        websiteStore.history = [HistoryEntry(title: "Delete boundary", url: "https://boundary.example", date: cutoff), older]
        precondition(websiteStore.clearHistory(since: cutoff))
        precondition(websiteStore.history.map(\.id) == [older.id])
        precondition(BrowserStore(preferences: Preferences()).history.map(\.id) == [older.id])
        websiteStore.preferences.values.websites.recordHistory = false
        let visit = BrowserTab(url: "https://new-visit.example", title: "Do not record"); visit.store = websiteStore
        websiteStore.recordVisit(visit); websiteStore.updateVisitTitle(visit)
        precondition(websiteStore.history.map(\.id) == [older.id])
        websiteStore.preferences.values.websites.recordHistory = true
        websiteStore.recordVisit(visit); precondition(websiteStore.history.first?.url == visit.url)
        print("PASS: bounded history clear preserves older visits and recovery copies; disabling recording prevents new visits and title writes")
        print("PASS: quick bookmarks inline expansion/counts, multi-root duplicates and Unicode/path/URL search")
        print("PASS: direct import merge/persistence, repeat deduplication, source folders, live-page identity, failed-save rollback/retry and quit rejection")
        print("PASS: extension pin legacy migration, immediate pin/unpin, persistence, reimport, enabled filtering and page/layout preservation")
        print("PASS: above-divider favorites preserve split/browser identity, bookmarks, order and rejected-drop atomicity")
        print("PASS: favorite close retains entry, unloads its page, preserves background focus and exits split safely")
        print("PASS: favorite cross-window moves, tile conversion and dragging below preserve instances and bookmark data")
        print("PASS: favorite metadata/color persistence and lazy favorites after closing windows or disabling session restore")
        print("PASS: all six pinned close modes, identity retention and unknown-choice fallback")
        print("PASS: recent close selection, draft overlay without blank tabs, top insertion and ordered cycling")
        print("PASS: pin reset/unload/switch retains tab identity, middle-click opt-out and back-without-history close")
        print("PASS: mixed resident ordering, pin/unpin drag, same-window split preservation and cross-window browser reuse")
        print("PASS: resident rename, symbol/text/image icons, rejected-drop atomicity and full restart persistence")
        print("PASS: external URL opens correctly when all browser windows are closed")
        print("PASS: accepted-close recovery, split position, original pin URL, metadata and restart persistence")
        print("PASS: stable MRU traversal in both directions and repeated gestures")
        print("PASS: zoom limits, independent tab preferences, recovery limit and quit/empty exclusions")
        print("PASS: bilingual command matching and availability")
        print("PASS: four-page cap, cross-window move, empty-window cleanup, undo, session persistence")
        print("PASS: app-icon preference changes are saved and restored")
        print("PASS: rejected-drop atomicity, stable tab object, sidebar merge/order, stale and self-drop cancellation")
        print("PASS: unrelated browser windows keep their presentation generation")
        print("PASS: rename/pin/bookmark persistence, dynamic-title protection and title reset")
        let titleTab = BrowserTab(url: "https://history-title.example/work")
        titleTab.customTitle = "Pinned name from another page"
        store.history = []
        store.recordVisit(titleTab)
        precondition(store.history[0].title == "history-title.example", "History must not copy a pinned/custom tab name onto every navigated page")
        titleTab.title = "Actual page title"
        store.updateVisitTitle(titleTab)
        precondition(store.history.count == 1 && store.history[0].title == "Actual page title")
        titleTab.title = "Updated after load"
        store.recordVisit(titleTab)
        precondition(store.history.count == 1 && store.history[0].title == "Updated after load", "Duplicate load callbacks refresh the title without adding another visit")
        titleTab.title = ""
        store.updateVisitTitle(titleTab)
        precondition(store.history[0].title == "Updated after load")
        store.history.append(HistoryEntry(title: "Earlier title", url: titleTab.url, date: Date(timeIntervalSince1970: 1)))
        titleTab.title = "Final title"; store.updateVisitTitle(titleTab)
        precondition(store.history[0].title == "Final title" && store.history[1].title == "Earlier title")
        print("PASS: history uses actual page titles, refreshes delayed/dynamic titles, preserves older visits and ignores transient empty titles")
        let suggested = BrowserStore(preferences: Preferences())
        suggested.windows = []; suggested.tabs = [:]; suggested.residentOrder = []
        let google = BrowserShortcut.suggestions.first { $0.title == "Google" }!
        let custom = BrowserShortcut(title: "My site", url: "https://example.org/custom", mark: "M")
        var existing = google
        existing.title = "My Google"; existing.url += "/"; existing.customIcon = .text("搜")
        let favorite = BrowserShortcut(title: "Saved Google", url: google.url, mark: "G", favoriteRow: true)
        suggested.shortcuts = [custom, existing, favorite]
        precondition(suggested.hasSuggestedShortcut(google))
        suggested.setSuggestedShortcut(google, selected: true)
        precondition(suggested.shortcuts == [custom, existing, favorite], "Reselecting keeps custom names, icons and IDs without duplicates")
        suggested.newWindow(url: existing.url)
        let suggestedWindow = suggested.windows[0], openID = suggestedWindow.active!
        suggested.restoreShortcutTabs()
        precondition(suggested.shortcutTab(suggested.shortcuts[1])?.id == openID)
        suggested.setSuggestedShortcut(google, selected: false)
        precondition(!suggested.hasSuggestedShortcut(google) && suggested.tabs[openID] != nil && !suggested.isResidentTab(openID))
        precondition(suggested.shortcuts == [custom, favorite], "Deselecting leaves unrelated entries and long-term favorites intact")
        suggested.setSuggestedShortcut(google, selected: true)
        suggested.setSuggestedShortcut(google, selected: true)
        precondition(suggested.shortcuts.count == 3 && suggested.tabs.count == 2, "Selecting creates no additional page; the favorite placeholder is retained")
        precondition(suggested.shortcutTab(suggested.shortcuts.last!)?.id == openID, "Selecting adopts an already open matching page")
        suggested.saveNow()
        let suggestedRestored = BrowserStore(preferences: Preferences())
        precondition(suggestedRestored.hasSuggestedShortcut(google) && suggestedRestored.shortcuts.contains(custom))
        precondition(suggestedRestored.residentOrder == suggested.residentOrder && suggestedRestored.shortcutTab(suggestedRestored.shortcuts.last!)?.id == openID)
        for site in BrowserShortcut.suggestions { suggested.setSuggestedShortcut(site, selected: false) }
        suggested.saveNow()
        let deselectedRestored = BrowserStore(preferences: Preferences())
        precondition(!BrowserShortcut.suggestions.contains { deselectedRestored.hasSuggestedShortcut($0) }, "Deselecting all suggestions stays empty after restart")
        precondition(deselectedRestored.shortcuts == [custom, favorite])
        print("PASS: onboarding site multi-selection, canonical URL deduplication, custom metadata, existing page reuse, deselection and restart persistence")
        testBrowsingShelf()
        testSpaces()
        testWindowTabCount()
        testTabCollectionsAndStartup()
        testWebApps()
    }

    private static func testWebApps() {
        let page = "https://example.test/app/docs"
        let manifest = ["url": "https://example.test/app/app.webmanifest", "name": "Notes", "id": "index#ignored",
                        "start_url": "index", "scope": "/app/"]
        let app = InstalledWebApp(page: page, title: "Page", manifest: manifest)!
        precondition(app.address == "https://example.test/app/index" && app.id == app.address && app.title == "Notes")
        precondition(app.contains(page) && !app.contains("https://example.test/application") &&
                     !app.contains("https://example.test:8443/app/index") && !app.contains("https://other.test/app/"))
        precondition(InstalledWebApp(page: page, title: "Page", manifest: ["url": "https://other.test/app.webmanifest"]) == nil)
        let store = BrowserStore(preferences: Preferences())
        store.windows = []; store.tabs = [:]
        precondition(store.installWebApp(app))
        let appWindow = store.windows[0]
        precondition(appWindow.isQuickLink && appWindow.webApp == app && appWindow.ids.count == 1)
        store.openWebApp(app)
        store.promoteQuickLink(appWindow)
        precondition(store.windows.count == 1 && appWindow.isQuickLink)
        store.submitAddress("https://other.test/", in: appWindow)
        precondition(store.windows.count == 2 && !store.windows[1].isQuickLink && store.tabs[appWindow.active!]?.url == app.address)
        let other = store.windows[1].active!
        precondition(!store.canDrop(other, action: .tab(window: appWindow.id, before: nil)))
        precondition(store.saveNow())
        let restored = BrowserStore(preferences: Preferences())
        restored.loadInstalledWebApps()
        precondition(restored.installedWebApps == [app] && !restored.windows.contains(where: { $0.id == appWindow.id }))
        restored.removeWebApp(app.id)
        precondition(restored.installedWebApps.isEmpty)
        print("PASS: manifest identity, scope boundaries, separate web app windows and persistent local installation")
    }

    private static func testTabCollectionsAndStartup() {
        let prefs = Preferences()
        let store = BrowserStore(preferences: prefs)
        store.windows = []
        store.tabs = [:]
        store.shortcuts = [] // The onboarding fixture includes a favorite that would also open on launch.
        prefs.values.setLaunchMode(.websites)
        let first = "https://example.test/first", second = "https://example.test/second"
        prefs.values.launchPages = [first, second]
        store.openLaunchPages()
        let window = store.windows[0]
        precondition(window.ids.compactMap { store.tabs[$0]?.url } == [first, second])
        let ids = window.ids
        let group = TabCollection(appearance: .init(title: "Reference", tint: .green), members: ids)
        store.editTabCollection(group, in: window)
        store.toggleTabCollection(group.id, in: window)
        store.saveTabCollection(group.id, in: window)
        precondition(store.savedTabCollections.first?.urls == [first, second] && window.tabCollections.first?.collapsed == true)
        prefs.values.setLaunchMode(.restore)
        precondition(store.saveNow())
        let restored = BrowserStore(preferences: Preferences())
        let liveWindow = restored.windows[0]
        precondition(restored.tabCollections(in: liveWindow).first?.id == group.id)
        restored.openTabCollection(restored.savedTabCollections[0], in: liveWindow)
        precondition(liveWindow.ids == ids && liveWindow.tabCollections.first?.collapsed == false)
        restored.ungroupTabs(Set(ids), in: liveWindow)
        restored.openTabCollection(restored.savedTabCollections[0], in: liveWindow)
        precondition(liveWindow.ids.count == 4 && restored.tabCollections(in: liveWindow).first?.members.count == 2)
        let guest = BrowserStore(preferences: prefs, isGuest: true)
        let privateMode = BrowserStore(preferences: prefs, isPrivate: true)
        precondition(guest.isPrivate && guest.isGuest && guest.savedTabCollections.isEmpty)
        precondition(guest.privateSession?.identifier != privateMode.privateSession?.identifier)
        print("PASS: ordered startup pages, live and saved tab groups, and independent guest browsing")
    }

    private static func testSpaces() {
        let store = BrowserStore(preferences: Preferences())
        store.windows = []
        store.tabs = [:]
        var theme = SidebarAppearance()
        theme.setThemePoints([ThemeColorPoint(hex: "66AA99"), ThemeColorPoint(hex: "335577")])
        store.saveSpace(id: nil, title: " Research ", appearance: theme)
        let space = store.spaces.last!, target = store.windows.last!
        precondition(space.title == "Research" && space.appearance.usesGradient && target.spaceID == space.id)
        let temporary = store.newWindow(url: "https://example.test/transfer", quickLink: true)
        let moved = store.tabs[temporary.active!]!
        store.moveQuickLink(from: temporary, toSpace: UUID())
        precondition(store.owner(of: moved.id) === temporary)
        store.moveQuickLink(from: temporary, toSpace: space.id)
        precondition(store.owner(of: moved.id) === target && target.active == moved.id && store.tabs[moved.id] === moved)
        precondition(!store.windows.contains { $0 === temporary })
        let secondWindow = store.newWindow(url: "https://example.test/other", spaceID: space.id)
        let targetNumber = target.number
        precondition(target.number > 0 && secondWindow.number > target.number)
        store.renameWindow(target, to: "  Design\nReview ")
        precondition(target.customName == "Design Review" && store.windowLabel(target).contains("Design Review"))
        var activated: UUID?
        store.activateWindow = { activated = $0 }
        target.lastFocusedAt = Date()
        store.openSpace(space.id)
        precondition(activated == target.id && store.windowLabel(secondWindow) != store.windowLabel(target))
        let windowCount = store.windows.count
        store.openSpace(UUID())
        precondition(store.windows.count == windowCount)
        store.saveSpace(id: space.id, title: "Library", appearance: theme)
        precondition(store.saveNow())
        let reopened = BrowserStore(preferences: Preferences())
        precondition(reopened.space(for: space.id)?.title == "Library" && reopened.space(for: space.id)?.appearance == theme)
        precondition(reopened.owner(of: moved.id)?.spaceID == space.id)
        precondition(reopened.owner(of: moved.id)?.customName == "Design Review" && reopened.owner(of: moved.id)?.number == targetNumber)
        precondition(reopened.windows.first { $0.id == secondWindow.id }?.number == secondWindow.number)
        let privateStore = BrowserStore(preferences: Preferences(), isPrivate: true)
        privateStore.saveSpace(id: nil, title: "Private", appearance: theme)
        precondition(privateStore.spaces.isEmpty && privateStore.windows.isEmpty)
        print("PASS: space themes and window membership survive restart, temporary pages retain identity, and private windows stay separate")
    }

    private static func testWindowTabCount() {
        let store = BrowserStore(preferences: Preferences(), isPrivate: true)
        let first = BrowserTab(url: "https://example.test/first")
        let second = BrowserTab(url: "https://example.test/second")
        let fixed = BrowserTab(url: "https://example.test/fixed")
        fixed.pinned = true
        fixed.favoriteID = UUID()
        let window = BrowserWindowState(groups: [], active: nil)
        precondition(store.openTabCount(in: window) == 0)
        store.tabs = [first.id: first, second.id: second, fixed.id: fixed]
        window.groups = [.split(vertical: false, first: .page(first.id), second: .page(second.id)), .page(fixed.id)]
        second.suspended = true
        window.preview = BrowserTab(url: "https://example.test/preview")
        precondition(store.openTabCount(in: window) == 2)
        window.active = fixed.id
        window.active = first.id
        precondition(store.openTabCount(in: window) == 3)
        fixed.suspended = true
        precondition(store.openTabCount(in: window) == 2)
        window.groups = [.page(first.id)]
        precondition(store.openTabCount(in: window) == 1)
        print("PASS: per-window tab counts include split and sleeping ordinary tabs and track fixed pages as they open and close")
    }

    private static func testSwitcherThumbnails() {
        final class Page: PBWebView {
            var completions: [(NSImage?) -> Void] = []
            override func captureThumbnail(_ completion: @escaping (NSImage?) -> Void) {
                completions.append(completion)
            }
        }
        let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                            styleMask: .borderless, backing: .buffered, defer: false)
        for isPrivate in [false, true] {
            let store = BrowserStore(preferences: Preferences(), isPrivate: isPrivate)
            let first = BrowserTab(url: "https://example.org/1"), second = BrowserTab(url: "https://example.org/2")
            let page = Page(frame: .zero)
            host.contentView = page
            first.web = page
            first.store = store
            store.tabs = [first.id: first, second.id: second]
            let window = BrowserWindowState(groups: [.page(first.id), .page(second.id)], active: first.id)
            store.windows = [window]
            store.cycleRecentTab(in: window)
            store.finishTabCycle(activate: false)
            precondition(second.web == nil && page.completions.isEmpty, "Browsing candidates must leave unloaded pages alone")
            window.active = second.id
            if isPrivate {
                precondition(page.completions.isEmpty, "Never cache a private page on deactivation")
                continue
            }
            let image = NSImage(size: NSSize(width: 40, height: 30))
            page.completions.removeFirst()(image)
            precondition(first.switcherThumbnail === image)
            window.active = first.id
            precondition(first.switcherThumbnail == nil)
            window.active = second.id
            first.url = "https://example.org/other"
            page.completions.removeFirst()(image)
            precondition(first.switcherThumbnail == nil, "A late callback must not expose the previous document")
            window.active = first.id
            window.active = second.id
            page.completions.removeFirst()(image)
            first.web = nil
            precondition(first.switcherThumbnail == nil)
        }
        print("PASS: tab switcher reuses the last visible frame, drops stale captures and skips private and unloaded pages")
    }

    private static func testCommandRanking() {
        let active = UUID(), other = UUID()
        let settings = CommandResult(id: "settings", title: "Settings", source: .command, target: .command(.settings))
        let current = CommandResult(id: "current", title: "Example Domain", source: .tab,
                                    address: "https://example.org/", target: .tab(active))
        let background = CommandResult(id: "background", title: "Example Domain", source: .tab,
                                       address: "https://example.com/", target: .tab(other))
        let history = CommandResult(id: "history", title: "Example Domains", source: .history,
                                    address: "https://www.iana.org/help/example-domains", target: .url("https://www.iana.org/help/example-domains"))
        let candidates = [current, history, background, settings]
        func preferred(_ query: String, from rows: [CommandResult] = candidates) -> String? {
            CommandResult.preferred(among: rows, for: query, activeTab: active, activeURL: current.address)?.id
        }
        precondition(preferred("example") == background.id && preferred("domain") == background.id)
        precondition(preferred("example domain") == nil && preferred("exam") == nil)
        precondition(preferred("example.com") == nil && preferred("https://example.com/") == nil)
        precondition(preferred("settings") == settings.id && preferred("设置") == settings.id)
        precondition(preferred("iana") == history.id && preferred("example", from: [current]) == nil)
        precondition(settings.symbol == "gearshape" && background.displaySite == "example.com")
        precondition(history.symbol == "clock" && !history.source.showsWebsiteIcon && history.displaySite == "iana.org")
        let sameTitle = CommandResult(id: "same-title", title: "ExampleDomain", source: .history,
                                      address: "https://example.org/docs?page=2&utm_source=copy", target: .url("https://example.org/docs?page=2"))
        precondition(CommandResult.distinctAddressDetails(in: [current, background, sameTitle]) ==
                     ["current": "/", "same-title": "/docs?page=2"])
        var grouped = sameTitle
        grouped.hasRelatedHistory = true
        precondition(CommandResult.distinctAddressDetails(in: [background, grouped]) == ["same-title": "example.org/docs?page=2"],
                     "A single history representative still identifies the selected destination without tracking parameters")
        grouped.title = "example.org"
        precondition(CommandResult.distinctAddressDetails(in: [grouped]) == ["same-title": "/docs?page=2"])
        for source in [CommandResult.Source.tab, .favorite, .residentSite, .bookmark, .address] {
            precondition(source.showsWebsiteIcon)
        }
        for source in [CommandResult.Source.webSearch, .recentSearch, .history, .clipboard, .folder, .command] {
            precondition(!source.showsWebsiteIcon)
        }
        precondition(CommandResult.Source.webSearch.symbol == "magnifyingglass")
        let typed = CommandResult(id: "navigate", title: current.title, source: .address,
                                  address: "https://example.org/other", target: .navigate("example.org/other"))
        precondition(typed.displaySite == nil && CommandResult.distinctAddressDetails(in: [current, typed]).isEmpty)
        print("PASS: command-bar website icons preserve action symbols and keep typed URLs out of page grouping")
        var options = BrowsingOptions()
        precondition(BrowserCommand.find.keyboardShortcut(in: options)?.label == "⌘F")
        let custom = BrowserShortcutKey(key: "k", modifiers: 3)
        options.shortcuts = [BrowserCommand.find.titleKey: custom, KeyboardAction.toggleFavorite.id: .unassigned]
        precondition(BrowserCommand.find.keyboardShortcut(in: options) == custom)
        precondition(BrowserCommand.toggleFavorite.keyboardShortcut(in: options) == nil)
        precondition(BrowserCommand.settings.keyboardShortcut(in: options)?.label == "⌘,")
        precondition(BrowserCommand.copyURL.keyboardShortcut(in: options) == nil)
        let github = CommandResult(id: "github", title: "GitHub", source: .residentSite,
                                   address: "https://github.com/", target: .url("https://github.com/"))
        let completedSite = github.inlineCompletion(for: "git")
        precondition(completedSite?.text == "github.com" && completedSite?.resultID == github.id)
        precondition(completedSite?.suffixRange == NSRange(location: 3, length: 7))
        precondition(github.inlineCompletion(for: "Git")?.text == "Github.com")
        precondition(github.inlineCompletion(for: "github.com") == nil && github.inlineCompletion(for: "hub") == nil)
        let search = CommandResult(id: "suggestion", title: "天气预报", source: .webSearch, target: .search("天气预报"))
        precondition(search.inlineCompletion(for: "天气")?.suffixRange == NSRange(location: 2, length: 2))
        precondition(AddressCompletion(resultID: "unicode", input: "🙌", candidate: "🙌天气")?.suffixRange == NSRange(location: 2, length: 2))
        precondition(search.inlineCompletion(for: " 天气") == nil && settings.inlineCompletion(for: "set") == nil)
        let quotedURL = "https://name:password@github.com/"
        let authenticated = CommandResult(id: "auth", title: "GitHub", source: .history, address: quotedURL, target: .url(quotedURL))
        precondition(authenticated.inlineCompletion(for: "git") == nil)
        print("PASS: command-bar ranking prioritizes clear tab, site and command matches while preserving explicit navigation and searches")
    }

    private static func testInactiveTabRows() {
        let prefs = Preferences(), original = prefs.values
        defer { prefs.values = original }
        let store = BrowserStore(preferences: prefs, isPrivate: true)
        let window = store.newWindow(url: "https://example.test/active")
        let active = window.active!
        let now = Date(), day: TimeInterval = 86_400
        func add(_ age: TimeInterval) -> UUID {
            let tab = BrowserTab(url: "https://example.test/\(window.ids.count)")
            tab.store = store
            tab.lastUsedAt = now.addingTimeInterval(-age)
            store.tabs[tab.id] = tab
            window.groups.append(.page(tab.id))
            return tab.id
        }
        let old = add(7 * day), recent = add(day - 1), light = add(day), deep = add(3 * day)
        let older = add(15 * day), pinned = add(9 * day), favorite = add(8 * day)
        let groupMember = add(8 * day), left = add(8 * day), right = add(9 * day)
        store.tabs[active]?.lastUsedAt = now.addingTimeInterval(-10 * day)
        store.tabs[pinned]?.pinned = true
        store.tabs[favorite]?.favoriteID = UUID()
        window.groups.removeLast(2)
        window.groups.append(.split(vertical: false, first: .page(left), second: .page(right)))
        window.tabCollections = [TabCollection(appearance: .init(title: "Manual"), members: [groupMember])]
        let tab = store.tabs[old]!, page = PBWebView(frame: .zero)
        tab.web = page
        let originalGroups = window.groups
        func rows() -> [SidebarTabRow] { store.sidebarTabRows(in: window, now: now) }
        func collected() -> [UUID] {
            for case .inactive(let ids) in rows() { return ids }
            return []
        }
        func status(_ id: UUID) -> TabInactivity? {
            for case .page(let layout, let inactivity) in rows() where layout.ids.contains(id) { return inactivity }
            return nil
        }
        precondition(collected() == [old, older] && !rows().flatMap(\.pageIDs).contains(old))
        precondition(status(recent) == nil && status(light)?.deeplyFaded == false && status(deep)?.deeplyFaded == true)
        precondition(status(groupMember)?.collected == false && [active, pinned, favorite, left, right].allSatisfy { status($0) == nil })
        precondition(store.commandSwitchTabs(in: window).contains { $0 === tab })
        store.selectSidebarTab(recent, in: window, modifiers: .shift)
        precondition(window.selectedSidebarTabs == [active, recent], "Shift selection must skip hidden rows")
        window.selectedSidebarTabs = []
        tab.page(page, mediaPlayingChanged: true)
        precondition(collected() == [older] && status(old) == nil)
        tab.page(page, mediaPlayingChanged: false)
        page.capturingMedia = true
        precondition(collected() == [older])
        page.capturingMedia = false
        prefs.values.browsing.inactiveTabMode = .fade
        precondition(collected().isEmpty && status(old)?.deeplyFaded == true)
        prefs.values.browsing.inactiveTabMode = .off
        precondition(collected().isEmpty && status(old) == nil && rows().flatMap(\.pageIDs) == window.ids)
        prefs.values.browsing.inactiveTabMode = .fold
        window.inactiveTabsExpanded = true
        precondition(rows().flatMap(\.pageIDs).suffix(2) == [old, older] && status(old)?.collected == true)
        store.selectTab(old)
        precondition(window.active == old && status(old) == nil && collected() == [older])
        precondition(store.tabs[old] === tab && tab.web === page && tab.snapshot.lastUsedAt! >= now)
        store.selectTab(older)
        precondition(collected().isEmpty && window.groups == originalGroups && rows().flatMap(\.pageIDs) == window.ids)
        precondition(store.archivedTabs.isEmpty && store.closedTabs.isEmpty)
        print("PASS: inactive tab fading, folding, exceptions, search, range selection and in-place return")
    }

    private static func testMergeWindows(preferences: Preferences) {
        let store = BrowserStore(preferences: preferences)
        let target = store.newWindow(url: "https://example.test/target")
        let first = target.active!
        let source = store.newWindow(url: "https://example.test/source")
        let left = source.active!
        store.newTab(url: "https://example.test/right", in: source)
        let right = source.active!
        store.split(right, beside: left, edge: .right)
        let layout = source.currentLayout!
        source.splitFractions[layout.storageKey] = 0.35
        let collection = TabCollection(appearance: .init(title: "Research"), members: [left, right])
        source.tabCollections = [collection]
        let existing = store.tabs[left]!
        let temporary = store.newWindow(url: "https://example.test/quick", quickLink: true)
        var closed: [UUID] = []
        store.closeWindow = { closed.append($0) }

        existing.pendingSuspend = true
        precondition(!store.canMergeAllWindows(into: target))
        existing.pendingSuspend = false
        precondition(store.canMergeAllWindows(into: target))
        store.mergeAllWindows(into: target)
        precondition(!store.canMergeAllWindows(into: target) && !store.canMergeAllWindows(into: temporary))
        precondition(closed == [source.id] && store.windows.contains { $0 === temporary })
        precondition(target.active == first && target.groups == [.page(first), layout])
        precondition(store.tabs[left] === existing && store.owner(of: right) === target)
        precondition(target.splitFractions[layout.storageKey] == 0.35 && target.tabCollections == [collection])
        store.undoLayout()
        let restored = store.owner(of: right)
        precondition(restored?.id == source.id && restored?.groups == [layout] && restored?.tabCollections == [collection])
        precondition(target.groups == [.page(first)] && target.tabCollections.isEmpty && store.tabs[left] === existing)
        print("PASS: merging windows preserves tabs, split sizes and tab groups, and supports layout undo")
    }

    private static func testSplitCommands(preferences: Preferences) {
        let splitStore = BrowserStore(preferences: preferences)
        splitStore.newWindow(url: "https://example.org/source")
        let splitWindow = splitStore.windows[0]
        let source = splitWindow.active!
        let sourceTab = splitStore.tabs[source]!
        let sourceView = PBWebView(frame: .zero)
        sourceTab.web = sourceView
        let revision = splitWindow.presentationRevision
        precondition(sourceTab.page(sourceView, openLinkAsTab: "https://example.org/detail", background: true))
        let detail = splitWindow.ids.first { $0 != source }!
        precondition(splitWindow.active == source && splitWindow.currentLayout == .page(source))
        precondition(splitWindow.presentationRevision == revision && sourceTab.web === sourceView,
                     "Opening a background link must keep the visible page mounted")
        sourceTab.web = nil
        splitStore.split(detail, beside: source, edge: .right)
        precondition(splitWindow.presentationRevision != revision, "Changing the visible split must retire its old hosts")
        let layout = splitWindow.currentLayout!
        splitWindow.splitFractions[layout.storageKey] = 0.4
        splitStore.performCommand(.swapSplitPanes, in: splitWindow)
        let swapped = splitWindow.currentLayout!
        precondition(swapped.ids == [detail, source] && splitWindow.splitFractions[swapped.storageKey] == 0.6)
        splitStore.performCommand(.focusNextPane, in: splitWindow)
        precondition(splitWindow.active == source)
        splitStore.performCommand(.toggleSplitLinks, in: splitWindow)
        precondition(splitWindow.linkedSplit == swapped && !splitStore.routeLinkedSplit("https://example.org/detail#section", from: detail))
        precondition(splitStore.routeLinkedSplit("https://example.org/article", from: detail))
        RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        precondition(splitStore.tabs[source]?.url == "https://example.org/article")
        splitStore.performCommand(.reverseSplitLinks, in: splitWindow)
        precondition(splitWindow.linkedSource == source && !splitStore.routeLinkedSplit("https://example.org/test", from: detail))
        splitStore.performCommand(.togglePaneZoom, in: splitWindow)
        precondition(splitWindow.presentedLayout == .page(source) && splitWindow.currentLayout == swapped)
        precondition(!splitWindow.canShowSitePermission(for: detail) && splitWindow.linkedSource == nil)
        splitStore.performCommand(.togglePaneZoom, in: splitWindow)
        precondition(splitWindow.presentedLayout == swapped && splitWindow.linkedSource == source)
        precondition(splitWindow.splitFractions[swapped.storageKey] == 0.6)
        splitStore.performCommand(.reverseSplitLinks, in: splitWindow)
        splitStore.performCommand(.flipSplit, in: splitWindow)
        precondition(splitWindow.currentLayout == swapped.transposed && splitWindow.linkedSplit == swapped.transposed)
        precondition(splitWindow.splitFractions[swapped.transposed.storageKey] == 0.6 && splitWindow.active == source)
        splitStore.undoLayout()
        precondition(splitWindow.currentLayout == swapped && splitWindow.linkedSplit == swapped)
        splitStore.performCommand(.flipSplit, in: splitWindow)
        splitStore.performCommand(.flipSplit, in: splitWindow)
        precondition(splitWindow.currentLayout == swapped && splitWindow.linkedSplit == swapped)
        splitStore.performCommand(.equalizeSplit, in: splitWindow)
        precondition(splitWindow.splitFractions[swapped.storageKey] == nil)
        splitWindow.splitFractions[swapped.storageKey] = 0.38
        splitStore.beginClosingWindow(splitWindow)
        RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        precondition(splitStore.windows.isEmpty && splitStore.closedWindows.count == 1)
        splitStore.restoreClosedWindow()
        let restored = splitStore.windows[0]
        precondition(restored.groups == [swapped] && restored.active == source && restored.splitFractions[swapped.storageKey] == 0.38)
        precondition(restored.linkedSplit == nil && splitStore.closedTabs.isEmpty)
        print("PASS: linked split routing, keyboard focus, swap, equalize, and closed-window recovery")
    }

    private static func testSplitSelection(preferences: Preferences) {
        let store = BrowserStore(preferences: preferences)
        let window = store.newWindow(url: "https://example.org/one")
        for i in 2...5 { store.newTab(url: "https://example.org/\(i)", in: window) }
        let original = window.groups, ids = window.ids
        let first = ids[0], second = ids[1], third = ids[2]
        let tab = store.tabs[first]!
        let web = PBWebView(frame: .zero)
        tab.web = web
        store.selectTab(first)
        store.selectSidebarTab(second, in: window, modifiers: .option)
        let dual = window.currentLayout!
        precondition(dual.ids == [first, second] && window.active == second)
        let revision = window.presentationRevision
        store.resizeSplit(dual.storageKey, to: 0.37, in: window)
        store.resizeSplit(dual.storageKey, to: .nan, in: window)
        store.resizeSplit("expired", to: 0.8, in: window)
        precondition(window.splitFractions == [dual.storageKey: 0.37] && window.presentationRevision == revision)
        store.undoLayout()
        precondition(window.splitFractions.isEmpty && window.currentLayout == dual)
        store.selectSidebarTab(second, in: window, modifiers: .option)
        precondition(window.currentLayout == .page(second) && window.groups.contains(.page(first)))
        store.undoLayout()
        store.undoLayout()
        precondition(window.groups == original)
        store.selectTab(first)
        store.selectSidebarTab(third, in: window, modifiers: .shift)
        window.pageAreaSize = CGSize(width: 300, height: 400)
        store.performCommand(.splitRight, in: window)
        precondition(window.pendingSplit == nil && !window.showCommand)
        store.performCommand(.splitSelection, in: window)
        precondition(window.groups == original && window.transientNotice != nil)
        window.pageAreaSize = CGSize(width: 900, height: 600)
        store.performCommand(.splitSelection, in: window)
        let layout = PageLayout.tiled([first, second, third])!
        precondition(window.currentLayout == layout && window.ids == ids && window.selectedSidebarTabs.isEmpty)
        precondition(!store.commandAvailable(.gridSplit, in: window))
        store.performCommand(.focusPreviousPane, in: window)
        precondition(window.active == third)
        window.splitFractions = [layout.dividerKeys[0]: 0.43, layout.dividerKeys[1]: 0.6]
        store.performCommand(.flipSplit, in: window)
        precondition(window.currentLayout == layout.transposed && window.active == third)
        precondition(layout.transposed.dividerKeys.compactMap { window.splitFractions[$0] } == [0.43, 0.6])
        store.performCommand(.separateSplit, in: window)
        precondition(window.groups == original && window.active == third && window.splitFractions.isEmpty)
        store.undoLayout()
        precondition(window.currentLayout == layout.transposed && window.splitFractions.count == 2)
        window.selectedSidebarTabs = [first, ids[3]]
        precondition(!store.commandAvailable(.splitSelection, in: window), "Never break an existing split by partial selection")
        store.performCommand(.separateSplit, in: window)
        window.selectedSidebarTabs = Set(ids)
        precondition(!store.commandAvailable(.splitSelection, in: window))
        window.selectedSidebarTabs = Set(ids.prefix(4))
        store.performCommand(.splitSelection, in: window)
        precondition(window.currentLayout == PageLayout.tiled(Array(ids.prefix(4))) && window.ids == ids)
        precondition(store.tabs[first] === tab && tab.web === web && store.closedTabs.isEmpty)
        tab.page(web, mediaPlayingChanged: true)
        precondition(store.backgroundMediaTab(in: window) == nil, "Visible split panes do not need a second player")
        store.selectTab(ids[4])
        precondition(store.backgroundMediaTab(in: window) === tab)
        window.sidebarPausedTab = first
        tab.page(web, mediaPlayingChanged: false)
        precondition(store.backgroundMediaTab(in: window) === tab, "Allow resuming a track paused from the sidebar")
        store.selectTab(first)
        precondition(window.sidebarPausedTab == nil && store.backgroundMediaTab(in: window) == nil)
        tab.web = nil
        print("PASS: split selection, Option-click, minimum sizes, resize undo, transposition and separation preserve live pages")
    }

    private static func testBrowsingShelf() {
        let preferences = Preferences()
        let store = BrowserStore(preferences: preferences)
        store.newWindow(url: "https://example.com/saved-left?utm_source=qa")
        let first = store.windows.last!, left = first.active!
        store.newTab(url: "https://example.com/saved-right", in: first)
        let right = first.active!
        store.split(right, beside: left, edge: .right)
        first.splitFractions[first.currentLayout!.storageKey] = 0.41
        store.saveSplit(in: first, title: "  Compare  ")
        precondition(store.savedSplits.first?.title == "Compare")
        store.saveToReadingList(store.tabs[left]!)
        precondition(store.readingList.first?.url == "https://example.com/saved-left")
        store.markReadingItem(store.readingList[0].id, read: true)
        precondition(store.saveNow())
        let restored = BrowserStore(preferences: Preferences())
        precondition(restored.readingList.first?.read == true && restored.savedSplits.first?.title == "Compare")
        restored.newWindow(url: "https://example.com/saved-right")
        let second = restored.windows.last!, existing = restored.tabs[second.active!]!
        restored.openSavedSplit(restored.savedSplits[0], in: second)
        let group = second.currentLayout!
        precondition(group.ids.count == 2 && group.ids.last == existing.id && restored.tabs[existing.id] === existing)
        precondition(second.splitFractions[group.storageKey] == 0.41 && second.active == existing.id)
        second.splitFractions[group.storageKey] = 0.63
        restored.openSavedSplit(restored.savedSplits[0], in: second)
        precondition(second.ids.count == 2 && second.splitFractions[group.storageKey] == 0.41)
        let savedID = restored.savedSplits[0].id
        restored.renameSavedSplit(savedID, to: "Renamed")
        precondition(restored.savedSplits[0].title == "Renamed")
        restored.saveSplit(in: second, title: "Updated", replacing: savedID)
        precondition(restored.savedSplits.count == 1 && restored.savedSplits[0].id == savedID)
        let review = ["https://example.com/a", "https://example.com/b", "https://example.com/c"]
        second.pageAreaSize = CGSize(width: 100, height: 100)
        precondition(restored.openHistorySplit(review, in: second) == .tooSmall && second.ids.count == 2)
        second.pageAreaSize = CGSize(width: 1500, height: 950)
        let count = restored.tabs.count
        precondition(restored.openHistorySplit([review[0], existing.url], in: second) == .needsCopies)
        precondition(restored.tabs.count == count && second.currentLayout == group)
        restored.newTab(url: review[1], in: second)
        let reused = second.active!
        restored.newTab(url: review[0], in: second)
        let latest = second.active!
        restored.performCommand(.splitPrevious, in: second)
        precondition(second.currentLayout?.ids == [latest, reused] && second.active == latest)
        restored.undoLayout()
        precondition(restored.openHistorySplit(review, in: second) == .opened)
        precondition(second.currentLayout!.ids.map { restored.tabs[$0]!.url } == review && second.currentLayout!.ids[1] == reused)
        restored.undoLayout()
        precondition(second.groups.contains(group) && second.groups.contains(.page(reused)) && second.ids.count == 5)
        let privateStore = BrowserStore(preferences: preferences, isPrivate: true)
        privateStore.newWindow(url: "https://example.com/private")
        let privateWindow = privateStore.windows[0]
        precondition(privateStore.openHistorySplit(review, in: privateWindow) == .unavailable)
        privateStore.saveToReadingList(privateStore.tabs[privateWindow.active!]!)
        precondition(privateStore.readingList.isEmpty && !privateStore.commandAvailable(.savedSplits, in: privateWindow))
        print("PASS: saved split restoration reuses existing tabs, retains ratios, and excludes private browsing with persistent reading state")
    }
}
