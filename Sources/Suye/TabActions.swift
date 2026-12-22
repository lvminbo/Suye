import SwiftUI

enum TabActions {
    static func menu(tab: BrowserTab, store: BrowserStore, window: BrowserWindowState, rename: @escaping () -> Void) -> NSMenu {
        let selection = Set(store.ordinaryTabIDs(in: window)).intersection(window.selectedSidebarTabs)
        if selection.count > 1, selection.contains(tab.id) {
            return selectionMenu(selection, store: store, window: window)
        }
        let menu = NSMenu()
        menu.addItem(ActionMenuItem(tr("重命名…"), handler: rename))
        if tab.customTitle != nil { menu.addItem(ActionMenuItem(tr("恢复网页标题")) { store.renameTab(tab.id, to: "") }) }
        if tab.favoriteID != nil {
            menu.addItem(ActionMenuItem(tr("移出固定区")) { store.removeFromFixedArea(tab.id, in: window) })
            menu.addItem(ActionMenuItem(tr("加入常驻方块")) { store.dropResident(.tab(tab.id), in: window.id, before: nil) })
        } else {
            menu.addItem(ActionMenuItem(tr(tab.pinned ? "移出常驻方块" : "加入常驻方块")) {
                if tab.pinned { store.setPinned(tab.id, false) }
                else { store.dropResident(.tab(tab.id), in: window.id, before: nil) }
            })
            let favorite = ActionMenuItem(tr("移入固定区")) { store.dropFavorite(tab.id, in: window.id, before: nil) }
            favorite.isEnabled = store.canDropFavorite(tab.id, in: window.id, before: nil); menu.addItem(favorite)
        }
        appendPinnedAddressItems(to: menu, tab: tab, store: store)
        appendFavoriteFolderItems(to: menu, tab: tab, store: store, window: window)
        menu.addItem(ActionMenuItem(tr(tab.muted ? "取消静音" : "静音标签")) { tab.toggleMute() })
        appendTabCollectionMenu([tab.id], to: menu, store: store, window: window)
        let bookmark = ActionMenuItem(tr(store.isBookmarked(tab.id) ? "编辑书签…" : "添加书签…")) { store.toggleBookmark(tab.id) }
        bookmark.isEnabled = tab.url != "about:blank"; menu.addItem(bookmark)
        menu.addItem(.separator())
        if let target = window.active, target != tab.id {
            let right = ActionMenuItem(tr("在右侧分屏打开")) { store.split(tab.id, beside: target, edge: .right) }
            right.isEnabled = store.canDrop(tab.id, action: .split(target: target, edge: .right)); menu.addItem(right)
            let bottom = ActionMenuItem(tr("在下方分屏打开")) { store.split(tab.id, beside: target, edge: .bottom) }
            bottom.isEnabled = store.canDrop(tab.id, action: .split(target: target, edge: .bottom)); menu.addItem(bottom)
        }
        if (window.groups.first { $0.ids.contains(tab.id) }?.ids.count ?? 1) > 1 {
            menu.addItem(ActionMenuItem(tr("移出分屏")) { store.unsplit(tab.id) })
        }
        let detach = ActionMenuItem(tr("移到新窗口")) { store.detach(tab.id) }
        detach.isEnabled = window.ids.count > 1; menu.addItem(detach)
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem(tr("复制标签页")) { store.duplicate(tab.id) })
        let unload = ActionMenuItem(tr("休眠标签")) { store.unload(tab.id) }
        unload.isEnabled = window.currentLayout?.ids.contains(tab.id) != true && tab.web != nil; menu.addItem(unload)
        menu.addItem(ActionMenuItem(tr("重新加载标签")) { tab.web?.reload() })
        menu.addItem(ActionMenuItem(tr("复制网址")) { AddressCopy.copy(tab.url, windowID: window.id) })
        let cleanLink = ActionMenuItem(tr("复制净化链接")) {
            guard AddressCopyText.isWebLink(tab.url) else { return }
            AddressCopy.copy(AddressCopyText.cleanLink(tab.url), windowID: window.id)
        }
        cleanLink.isEnabled = AddressCopyText.isWebLink(tab.url); menu.addItem(cleanLink)
        menu.addItem(ActionMenuItem(tr("复制为 Markdown 链接")) { AddressCopy.copy(AddressCopyText.markdownLink(title: tab.displayTitle, url: tab.url), windowID: window.id) })
        if store.canArchiveTab(tab, in: window) {
            menu.addItem(ActionMenuItem(tr("归档标签")) { store.archiveTab(tab, in: window) })
        }
        let ordinary = window.ids.filter { !store.isResidentTab($0) }
        let others = ActionMenuItem(tr("关闭其他普通标签")) { for id in ordinary where id != tab.id { store.close(id) } }
        others.isEnabled = ordinary.contains { $0 != tab.id }; menu.addItem(others)
        // Follow the displayed order even when inactive tabs are folded or shown at the end.
        let visible = store.sidebarTabRows(in: window).flatMap(\.pageIDs)
        let trailing = visible.drop(while: { $0 != tab.id }).dropFirst().filter { !store.isResidentTab($0) }
        let after = ActionMenuItem(tr("关闭后面的普通标签")) { for id in trailing { store.close(id) } }
        after.isEnabled = !trailing.isEmpty; menu.addItem(after)
        menu.addItem(.separator())
        let closeAction = store.tabRowCloseAction(for: tab)
        menu.addItem(ActionMenuItem(tr(closeAction.rawValue)) { store.performTabRowClose(closeAction, for: tab) })
        let restore = ActionMenuItem(tr("恢复最近关闭的标签")) { store.restoreClosedTab(in: window) }
        restore.isEnabled = !store.closedTabs.isEmpty; menu.addItem(restore)
        return menu
    }

    private static func selectionMenu(_ selection: Set<UUID>, store: BrowserStore, window: BrowserWindowState) -> NSMenu {
        let menu = NSMenu()
        let split = ActionMenuItem(tr(BrowserCommand.splitSelection.titleKey)) {
            guard window.selectedSidebarTabs == selection else { return }
            store.performCommand(.splitSelection, in: window)
        }
        split.isEnabled = selection == window.selectedSidebarTabs && store.commandAvailable(.splitSelection, in: window)
        menu.addItem(split)
        menu.addItem(.separator())
        let tabs = window.ids.filter(selection.contains).compactMap { store.tabs[$0] }.filter { AddressCopyText.isWebLink($0.url) }
        let copy = ActionMenuItem(tr("复制所选标签链接")) {
            AddressCopy.copy(tabs.map { AddressCopyText.cleanLink($0.url) }.joined(separator: "\n"), windowID: window.id)
        }
        copy.isEnabled = !tabs.isEmpty
        menu.addItem(copy)
        let markdown = ActionMenuItem(tr("复制所选标签为 Markdown")) {
            let links = tabs.map { AddressCopyText.markdownLink(title: $0.displayTitle, url: AddressCopyText.cleanLink($0.url)) }
            AddressCopy.copy(links.joined(separator: "\n"), windowID: window.id)
        }
        markdown.isEnabled = !tabs.isEmpty
        menu.addItem(markdown)
        let move = NSMenuItem(title: tr("移动所选标签"), action: nil, keyEquivalent: "")
        let windows = NSMenu()
        windows.addItem(ActionMenuItem(tr("移到新窗口")) { store.moveSidebarTabs(selection, from: window) })
        for destination in store.windows where destination !== window && !destination.closing && !destination.isQuickLink {
            let name = destination.active.flatMap { store.tabs[$0]?.displayTitle } ?? tr("空白窗口")
            windows.addItem(ActionMenuItem(name) { store.moveSidebarTabs(selection, from: window, to: destination) })
        }
        move.submenu = windows
        menu.addItem(move)
        appendTabCollectionMenu(selection, to: menu, store: store, window: window)
        let selectedTabs = window.ids.filter(selection.contains).compactMap { store.tabs[$0] }
        let mute = !selectedTabs.allSatisfy(\.muted)
        menu.addItem(ActionMenuItem(tr(mute ? "静音所选标签" : "取消静音所选标签")) {
            for tab in selectedTabs where tab.muted != mute && store.owner(of: tab.id) === window { tab.toggleMute() }
        })
        menu.addItem(ActionMenuItem(tr(store.isPrivate ? "关闭所选标签" : "归档所选标签")) { store.clearTabs(in: window, matching: selection) })
        return menu
    }

    private static func appendTabCollectionMenu(_ selection: Set<UUID>, to menu: NSMenu, store: BrowserStore, window: BrowserWindowState) {
        guard !window.isQuickLink else { return }
        let tabs = store.collectionMembers(for: selection, in: window)
        guard !tabs.isEmpty else { return }
        let item = NSMenuItem(title: tr("加入标签组"), action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        submenu.addItem(ActionMenuItem(tr("新建标签组…")) {
            window.tabCollectionEditor = TabCollection(appearance: .init(title: ""), members: tabs)
        })
        let groups = store.tabCollections(in: window)
        for group in groups {
            submenu.addItem(ActionMenuItem(group.appearance.title) { store.addToTabCollection(group.id, tabs: selection, in: window) })
        }
        if groups.contains(where: { $0.members.contains(where: selection.contains) }) {
            submenu.addItem(.separator())
            submenu.addItem(ActionMenuItem(tr("移出标签组")) { store.ungroupTabs(selection, in: window) })
        }
        item.submenu = submenu
        menu.addItem(item)
    }

    static func appendPinnedAddressItems(to menu: NSMenu, tab: BrowserTab, store: BrowserStore) {
        guard let address = tab.residentAddress else { return }
        let changed = !BrowserTab.sameResidentAddress(tab.url, address)
        let reset = ActionMenuItem(tr("回到固定网址")) { store.resetPinned(tab.id) }
        reset.isEnabled = changed
        menu.addItem(reset)
        let replace = ActionMenuItem(tr("将当前页面设为固定网址")) { store.replacePinnedAddress(tab.id) }
        replace.isEnabled = changed && !tab.url.isEmpty && tab.url != "about:blank"
        menu.addItem(replace)
    }
    static func appendFavoriteFolderItems(to menu: NSMenu, tab: BrowserTab, store: BrowserStore, window: BrowserWindowState) {
        guard !store.isPrivate, store.canDropFavorite(tab.id, in: window.id, before: nil) else { return }
        let title = tr("移到固定目录")
        let current = store.favoriteFolderID(for: tab.id)
        let destination = NSMenu(title: title)
        destination.addItem(ActionMenuItem(tr("新建固定目录…")) { window.favoriteFolderEditor = FavoriteFolderEditorRequest(tabID: tab.id) })
        if current != nil {
            destination.addItem(ActionMenuItem(tr("移出固定目录")) { store.dropFavorite(tab.id, in: window.id, before: nil) })
        }
        let folders = store.favoriteFolders.filter { !$0.isLive }
        if !folders.isEmpty {
            destination.addItem(.separator())
            for folder in folders {
                let path = store.favoriteFolderPath(folder.id).joined(separator: " › ")
                let item = ActionMenuItem(path) { store.dropFavorite(tab.id, in: window.id, before: nil, folder: folder.id) }
                item.state = current == folder.id ? .on : .off
                item.isEnabled = current != folder.id
                destination.addItem(item)
            }
        }
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = destination
        menu.addItem(item)
    }
}
struct RenameTabPanel: View {
    @ObservedObject var tab: BrowserTab
    var save: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @FocusState private var focused: Bool
    init(tab: BrowserTab, save: @escaping (String) -> Void) { self.tab = tab; self.save = save; _name = State(initialValue: tab.displayTitle) }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(tr("重命名标签")).font(.title3)
            TextField(tr("标签名称"), text: $name).textFieldStyle(.roundedBorder).focused($focused).onSubmit(commit)
            HStack { Button(tr("恢复网页标题")) { name = ""; commit() }; Spacer(); Button(tr("取消")) { dismiss() }.keyboardShortcut(.cancelAction); Button(tr("保存"), action: commit).keyboardShortcut(.defaultAction) }
        }.padding(24).frame(width: 380).onAppear { focused = true }
    }
    private func commit() { save(name); dismiss() }
}
