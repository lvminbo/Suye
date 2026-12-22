import Security
import SwiftUI

private final class GitHubRedirectPolicy: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        let url = request.url
        completionHandler(task.originalRequest?.value(forHTTPHeaderField: "Authorization") == nil &&
            url?.scheme == "https" && url?.host == "api.github.com" && url?.port == nil ? request : nil)
    }
}
private let liveFolderSession: URLSession = {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.httpShouldSetCookies = false
    configuration.httpCookieStorage = nil
    configuration.urlCredentialStorage = nil
    configuration.timeoutIntervalForResource = 20
    return URLSession(configuration: configuration, delegate: GitHubRedirectPolicy(), delegateQueue: nil)
}()

enum GitHubLiveAccess {
    private static var query: [String: Any] {
        let identity = Bundle.main.bundleIdentifier == "app.pace.browser" && LocalFiles.namedProfileID == nil
            ? "app.pace.browser" : LocalFiles.directory.path
        return [kSecClass as String: kSecClassGenericPassword,
                kSecAttrAccount as String: "GitHub",
                kSecAttrService as String: "Suye GitHub Live Folders " + identity]
    }

    static var configured: Bool {
        SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    static var token: String? {
        var result: CFTypeRef?
        var selection = query
        selection[kSecReturnData as String] = true
        guard SecItemCopyMatching(selection as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func accepts(_ token: String) -> Bool {
        (20...512).contains(token.utf8.count) && token.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 95
        }
    }

    static func save(_ token: String) -> Bool {
        guard accepts(token) else { return false }
        let value = [kSecValueData as String: Data(token.utf8)]
        let status = SecItemUpdate(query as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            return SecItemAdd(query.merging(value) { _, new in new } as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }

    static func disconnect() -> Bool {
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

extension BrowserStore {
    func hasSuggestedShortcut(_ site: BrowserShortcut) -> Bool {
        shortcuts.contains { $0.matchesSuggestion(site) }
    }
    func setSuggestedShortcut(_ site: BrowserShortcut, selected: Bool) {
        if selected {
            guard !hasSuggestedShortcut(site) else { return }
            // Preserve the visible order before adding a newly selected tile.
            for shortcut in shortcuts where shortcut.favoriteRow != true && !residentOrder.contains(.shortcut(shortcut.id)) {
                residentOrder.append(.shortcut(shortcut.id))
            }
            var shortcut = site
            shortcut.id = UUID(); shortcut.openedTabID = nil
            shortcut.isBuiltIn = false
            shortcuts.append(shortcut); residentOrder.append(.shortcut(shortcut.id))
            restoreShortcutTabs()
        } else {
            let ids = Set(shortcuts.filter { $0.matchesSuggestion(site) }.map(\.id))
            guard !ids.isEmpty else { return }
            // Removing an entry leaves its open page and all user data intact.
            shortcuts.removeAll { ids.contains($0.id) }
            residentOrder.removeAll { if case .shortcut(let id) = $0 { return ids.contains(id) }; return false }
        }
        scheduleSave()
    }
    func removeBuiltInShortcuts() {
        let ids = Set(shortcuts.filter(\.isUnmodifiedBuiltIn).map(\.id))
        guard !ids.isEmpty else { return }
        shortcuts.removeAll { ids.contains($0.id) }
        residentOrder.removeAll { item in
            if case .shortcut(let id) = item { return ids.contains(id) }
            return false
        }
    }
    func isStandaloneResident(_ tab: BrowserTab) -> Bool {
        tab.pinned && tab.favoriteID == nil && !shortcuts.contains { $0.favoriteRow != true && $0.openedTabID == tab.id }
    }
    var standaloneResidents: [BrowserTab] {
        tabs.values.filter(isStandaloneResident).sorted { $0.id.uuidString < $1.id.uuidString }
    }
    var residentItems: [ResidentReference] {
        let available = shortcuts.filter { $0.favoriteRow != true }.map { ResidentReference.shortcut($0.id) }
            + standaloneResidents.map { .tab($0.id) }
        let valid = Set(available)
        var seen = Set<ResidentReference>()
        return (residentOrder + available).filter { valid.contains($0) && seen.insert($0).inserted }
    }
    func residentTitle(_ item: ResidentReference) -> String {
        switch item {
        case .shortcut(let id): return shortcuts.first { $0.id == id }?.title ?? ""
        case .tab(let id): return tabs[id]?.displayTitle ?? ""
        }
    }
    func residentIcon(_ item: ResidentReference) -> ResidentIcon? {
        switch item {
        case .shortcut(let id): return shortcuts.first { $0.id == id }?.customIcon
        case .tab(let id): return tabs[id]?.customIcon
        }
    }
    @discardableResult
    func editResident(_ item: ResidentReference, title: String, icon: ResidentIcon?) -> Bool {
        let name = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160))
        guard !name.isEmpty else { return false }
        if let icon {
            switch icon {
            case .symbol(let value): guard !value.isEmpty, value.count <= 100 else { return false }
            case .text(let value): guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, value.count <= 4 else { return false }
            case .image(let data): guard !data.isEmpty, data.count <= 512 * 1024, NSImage(data: data) != nil else { return false }
            }
        }
        switch item {
        case .shortcut(let id):
            guard let index = shortcuts.firstIndex(where: { $0.id == id }) else { return false }
            shortcuts[index].title = name; shortcuts[index].customIcon = icon
            shortcuts[index].isBuiltIn = false
        case .tab(let id):
            guard let tab = tabs[id] else { return false }
            if name != tab.displayTitle { tab.customTitle = name }
            tab.customIcon = icon; updateFavoriteMetadata(id)
        }
        objectWillChange.send(); scheduleSave(); return true
    }
    func removeResident(_ item: ResidentReference) {
        switch item {
        case .shortcut(let id): shortcuts.removeAll { $0.id == id }; residentOrder.removeAll { $0 == item }; scheduleSave()
        case .tab(let id): setPinned(id, false)
        }
    }
    func canDropResident(_ item: ResidentReference, in windowID: UUID, before: ResidentReference?) -> Bool {
        guard windows.contains(where: { $0.id == windowID && !$0.closing }), before != item,
              before.map({ residentItems.contains($0) }) ?? true else { return false }
        switch item {
        case .shortcut(let id): return shortcuts.contains { $0.id == id }
        case .tab(let id):
            guard let tab = tabs[id], tab.url != "about:blank" else { return false }
            return owner(of: id).map { !$0.closing } ?? isStandaloneResident(tab)
        }
    }
    @discardableResult
    func dropResident(_ item: ResidentReference, in windowID: UUID, before: ResidentReference?, movePage: Bool = true) -> Bool {
        guard canDropResident(item, in: windowID, before: before), let window = windows.first(where: { $0.id == windowID }) else { return false }
        let addsResident = !residentItems.contains(item)
        var changed = false
        if case .tab(let id) = item {
            guard let tab = tabs[id] else { return false }
            let originalURL = tab.pinnedURL
            let source = owner(of: id)
            let selectsTab = !tab.pinned || (movePage && source != nil && source !== window)
            if movePage, let source, source !== window {
                guard applyDrop(id, action: .tab(window: windowID, before: nil), preserveFavorite: true) else { return false }
                changed = true
            }
            if tab.favoriteID != nil { removeFavoriteDefinition(for: id); changed = true }
            if !tab.pinned { setPinned(id, true); changed = true }
            if let originalURL { tab.pinnedURL = originalURL }
            if selectsTab { window.active = id; window.showCommand = false }
        }
        // Materialize the old visible order before editing, so legacy profiles
        // and default shortcuts can be interleaved with new pinned tabs.
        var order = residentOrder
        let visible = residentItems
        for reference in visible where !order.contains(reference) { order.append(reference) }
        let previous = order
        order.removeAll { $0 == item }
        if let before, let index = order.firstIndex(of: before) { order.insert(item, at: index) }
        else if let last = visible.last(where: { $0 != item }), let index = order.firstIndex(of: last) { order.insert(item, at: index + 1) }
        else { order.append(item) }
        changed = changed || order != previous
        residentOrder = order
        if changed && addsResident { window.showTransientNotice(tr("已加入常驻方块")) }
        scheduleSave(); return changed
    }
    func moveResident(_ item: ResidentReference, by offset: Int, in window: BrowserWindowState) {
        let items = residentItems
        guard let current = items.firstIndex(of: item) else { return }
        let target = current + offset
        guard items.indices.contains(target) else { return }
        let before = offset < 0 ? items[target] : (target + 1 < items.count ? items[target + 1] : nil)
        dropResident(item, in: window.id, before: before, movePage: false)
    }
    func shortcutTab(_ shortcut: BrowserShortcut) -> BrowserTab? {
        guard let id = shortcut.openedTabID, let tab = tabs[id], tab.favoriteID == nil,
              let window = owner(of: id), !window.closing else { return nil }
        return tab
    }
    func residentShortcut(for id: UUID) -> BrowserShortcut? {
        shortcuts.first { $0.favoriteRow != true && $0.openedTabID == id && shortcutTab($0) != nil }
    }
    func isResidentTab(_ id: UUID) -> Bool {
        tabs[id]?.pinned == true || residentShortcut(for: id) != nil
    }
    private func matchingShortcutTab(_ shortcut: BrowserShortcut, in window: BrowserWindowState? = nil) -> BrowserTab? {
        // Use window/list order, never Dictionary order, when old sessions have duplicates.
        let ids = (window?.ids ?? []) + windows.filter { !$0.closing }.flatMap(\.ids)
        return ids.compactMap { tabs[$0] }.first {
            !$0.isResidentCopy && $0.favoriteID == nil && residentShortcut(for: $0.id) == nil &&
                BrowserTab.sameResidentAddress($0.pinnedURL ?? $0.url, shortcut.url)
        }
    }
    func restoreShortcutTabs() {
        // Migrate legacy sessions whose shortcut pages also appeared in the normal list.
        for index in shortcuts.indices where shortcuts[index].favoriteRow != true {
            if shortcutTab(shortcuts[index]) == nil {
                shortcuts[index].openedTabID = matchingShortcutTab(shortcuts[index])?.id
            }
        }
    }
    func openShortcut(_ shortcut: BrowserShortcut, in window: BrowserWindowState, returnToEntry: Bool = false) {
        guard !isQuitting, !window.closing,
              let index = shortcuts.firstIndex(where: { $0.id == shortcut.id && $0.favoriteRow != true }) else { return }
        dismissAddress(in: window, refocusPage: false)
        let current = shortcuts[index]
        let tab: BrowserTab
        if let existing = shortcutTab(current) ?? matchingShortcutTab(current, in: window) { tab = existing }
        else {
            newTab(url: current.url, in: window)
            guard let id = window.active, let created = tabs[id] else { return }
            tab = created
        }
        shortcuts[index].openedTabID = tab.id
        openResidentTab(tab.id, returnToEntry: returnToEntry)
    }
    func openResidentTab(_ id: UUID, in destination: BrowserWindowState? = nil, returnToEntry: Bool = false) {
        guard !isQuitting, let tab = tabs[id], let address = tab.residentAddress else { return }
        if let owner = owner(of: id) {
            guard !owner.closing else { return }
            if returnToEntry, tab.favoriteID == nil, !tab.suspended, !tab.pendingSuspend,
               !BrowserTab.sameResidentAddress(tab.url, address) {
                reopenResidentEntry(address, preserving: tab, in: owner)
                return
            }
        } else {
            guard isStandaloneResident(tab), let destination, !destination.closing,
                  windows.contains(where: { $0 === destination }) else { return }
            destination.groups.append(.page(id))
        }
        if tab.suspended { resetPinned(id) }
        tab.suspended = false
        selectTab(id, resetResidentOnOpen: false)
    }
    func replacePinnedAddress(_ id: UUID) {
        guard let tab = tabs[id], let previous = tab.residentAddress,
              !tab.url.isEmpty, tab.url != "about:blank",
              !BrowserTab.sameResidentAddress(tab.url, previous) else { return }
        let shortcutID = residentShortcut(for: id)?.id ?? tab.favoriteID
        if let index = shortcuts.firstIndex(where: { $0.id == shortcutID }) {
            shortcuts[index].url = tab.url
            shortcuts[index].isBuiltIn = false
        }
        if tab.pinned { tab.pinnedURL = tab.url }
        updateFavoritePageTitle(tab)
        scheduleSave()
    }
    @discardableResult
    func openResidentLink(_ url: String, from id: UUID, newContext: Bool, background: Bool = false) -> Bool {
        guard !isQuitting else { return false }
        if let window = previewWindow(for: id), !newContext, !window.closing, let target = URL(string: url) {
            return routePreviewLink(target, in: window)
        }
        guard let tab = tabs[id], tab.residentAddress != nil,
              let window = owner(of: id), !window.closing else { return false }
        let target = url.isEmpty && newContext ? "about:blank" : url
        guard AddressCopyText.isWebLink(target) || (newContext && target == "about:blank") else { return false }
        if !newContext {
            if target != tab.url, (target.contains("#") || tab.url.contains("#")),
               BrowserTab.sameResidentAddress(PageTranslationLanguage.addressWithoutFragment(target),
                                              PageTranslationLanguage.addressWithoutFragment(tab.url)) { return false }
            if preferences.values.peek, preferences.values.browsing.enabled(.previewPinnedLinks),
               SiteSuggestions.site(for: target) != SiteSuggestions.site(for: tab.url) {
                openPreview(target, from: id)
                return true
            }
        }
        newTab(url: target, in: window, activate: !background && preferences.values.browsing.enabled(.foregroundLinks))
        return true
    }
}

enum TabRowCloseAction: String {
    case closeTab = "关闭标签页"
    case closePage = "关闭网页，保留固定入口"
    case removeFavorite = "移除固定标签"

    var symbol: String { self == .closePage ? "minus" : "xmark" }
}

extension BrowserStore {
    var favoriteDefinitions: [BrowserShortcut] {
        let entries = shortcuts.filter { $0.favoriteRow == true }
        let byID = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<UUID>()
        return (residentOrder.compactMap { item -> UUID? in if case .shortcut(let id) = item { return id }; return nil } + entries.map(\.id))
            .compactMap { id in guard seen.insert(id).inserted else { return nil }; return byID[id] }
    }
    var favoriteTabIDs: [UUID] {
        favoriteDefinitions.compactMap { entry in tabs.values.first { $0.favoriteID == entry.id && owner(of: $0.id) != nil }?.id }
    }
    func favoriteFolderID(for tabID: UUID) -> UUID? {
        guard let favoriteID = tabs[tabID]?.favoriteID else { return nil }
        return shortcuts.first { $0.id == favoriteID }?.folderID
    }
    func favoriteFolderPath(_ folderID: UUID?) -> [String] { favoriteFolderAncestors(folderID).map(\.title) }

    func favoriteFolderPaths() -> [UUID: [String]] {
        let folders = Dictionary(favoriteFolders.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return folders.mapValues { folder in favoriteFolderAncestors(folder.id, index: folders).map(\.title) }
    }

    private func favoriteFolderAncestors(_ folderID: UUID?, index: [UUID: FavoriteFolder]? = nil) -> [FavoriteFolder] {
        var path: [FavoriteFolder] = []
        var current = folderID
        var seen = Set<UUID>()
        while let id = current, seen.insert(id).inserted, path.count < FavoriteFolder.maximumDepth,
              let folder = index?[id] ?? favoriteFolders.first(where: { $0.id == id }) {
            path.insert(folder, at: 0)
            current = folder.parentID
        }
        return path
    }

    func revealFavoriteFolder(_ id: UUID, in window: BrowserWindowState, tabID: UUID? = nil) {
        guard !isPrivate, !window.closing, !window.isQuickLink else { return }
        let path = favoriteFolderAncestors(id)
        guard !path.isEmpty else { return }
        if expandFavoriteFolders(path) { scheduleSave() }
        if tabID == nil {
            if window.sidebarHidden || !preferences.values.sidebarVisible { performCommand(.toggleSidebar, in: window) }
        }
        window.favoriteReveal = FavoriteReveal(folderID: id, tabID: tabID)
    }

    @discardableResult
    private func expandFavoriteFolders(_ path: [FavoriteFolder]) -> Bool {
        let collapsed = Set(path.filter(\.collapsed).map(\.id))
        guard !collapsed.isEmpty else { return false }
        var folders = favoriteFolders
        for index in folders.indices where collapsed.contains(folders[index].id) { folders[index].collapsed = false }
        favoriteFolders = folders
        return true
    }
    func canEditFavoriteFolder(_ request: FavoriteFolderEditorRequest, title: String, in window: BrowserWindowState,
                               repository: GitHubRepository? = nil, search: GitHubPullSearch? = nil) -> Bool {
        guard !isPrivate, !isQuitting, !window.closing, !title.isEmpty, title.count <= 80 else { return false }
        if request.isLive && repository == nil && search == nil { return false }
        if let folderID = request.folderID {
            guard favoriteFolders.contains(where: {
                $0.id == folderID && $0.parentID == request.parentID && $0.isLive == request.isLive
            }) else { return false }
        } else if let parentID = request.parentID {
            let depth = favoriteFolderPath(parentID).count
            guard depth > 0, depth < FavoriteFolder.maximumDepth,
                  favoriteFolders.contains(where: { $0.id == parentID && !$0.isLive }) else { return false }
        }
        if let tabID = request.tabID, !canDropFavorite(tabID, in: window.id, before: nil) { return false }
        return !favoriteFolders.contains {
            $0.id != request.folderID && $0.parentID == request.parentID && $0.title.caseInsensitiveCompare(title) == .orderedSame
        }
    }
    @discardableResult
    func editFavoriteFolder(_ request: FavoriteFolderEditorRequest, title: String, in window: BrowserWindowState,
                            repository: GitHubRepository? = nil, search: GitHubPullSearch? = nil) -> Bool {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canEditFavoriteFolder(request, title: name, in: window, repository: repository, search: search) else { return false }
        let source = request.isLive && search == nil ? repository?.path : nil
        let search = request.isLive ? search : nil
        if let index = favoriteFolders.firstIndex(where: { $0.id == request.folderID }) {
            favoriteFolders[index].title = name
            if favoriteFolders[index].githubRepository != source || favoriteFolders[index].githubSearch != search {
                favoriteFolders[index].githubRepository = source
                favoriteFolders[index].githubSearch = search
                liveFolderContent[favoriteFolders[index].id] = nil
            }
        } else {
            let folder = FavoriteFolder(title: name, parentID: request.parentID, githubRepository: source, githubSearch: search)
            favoriteFolders.append(folder)
            if let tabID = request.tabID, !dropFavorite(tabID, in: window.id, before: nil, folder: folder.id) {
                favoriteFolders.removeAll { $0.id == folder.id }
                return false
            }
        }
        scheduleSave()
        return true
    }
    func toggleFavoriteFolder(_ id: UUID) {
        guard let index = favoriteFolders.firstIndex(where: { $0.id == id }) else { return }
        favoriteFolders[index].collapsed.toggle()
        scheduleSave()
    }

    @discardableResult
    func reorderFavoriteFolder(_ id: UUID, relativeTo target: UUID, after: Bool) -> Bool {
        guard let folder = favoriteFolders.first(where: { $0.id == id }),
              favoriteFolders.contains(where: { $0.id == target && $0.parentID == folder.parentID }) else { return false }
        return moveFavoriteFolder(id, to: .relative(target, after: after))
    }

    func favoriteFolderSubtree(_ id: UUID) -> [UUID: Int] {
        var depths = [id: 1]
        for depth in 1..<FavoriteFolder.maximumDepth {
            for folder in favoriteFolders where folder.parentID.flatMap({ depths[$0] }) == depth {
                depths[folder.id] = depth + 1
            }
        }
        return depths
    }

    private func favoriteFolderMove(_ id: UUID, to placement: FavoriteFolderPlacement)
        -> (folder: FavoriteFolder, parent: UUID?, relative: UUID?, after: Bool)? {
        guard !isQuitting, !isPrivate, let folder = favoriteFolders.first(where: { $0.id == id }) else { return nil }
        let parent: UUID?, relative: UUID?, after: Bool
        switch placement {
        case .relative(let target, let insertAfter):
            guard let destination = favoriteFolders.first(where: { $0.id == target }), target != id else { return nil }
            parent = destination.parentID; relative = target; after = insertAfter
        case .inside(let target):
            parent = target; relative = nil; after = true
        }
        if let parent {
            let path = favoriteFolderAncestors(parent)
            guard path.last?.id == parent, path.last?.isLive == false,
                  !path.contains(where: { $0.id == id }),
                  path.count + (favoriteFolderSubtree(id).values.max() ?? 1) <= FavoriteFolder.maximumDepth else { return nil }
        }
        guard !favoriteFolders.contains(where: {
            $0.id != id && $0.parentID == parent && $0.title.caseInsensitiveCompare(folder.title) == .orderedSame
        }) else { return nil }
        return (folder, parent, relative, after)
    }

    func canMoveFavoriteFolder(_ id: UUID, to placement: FavoriteFolderPlacement) -> Bool {
        favoriteFolderMove(id, to: placement) != nil
    }

    @discardableResult
    func moveFavoriteFolder(_ id: UUID, to placement: FavoriteFolderPlacement) -> Bool {
        guard let move = favoriteFolderMove(id, to: placement) else { return false }
        var folders = favoriteFolders
        if move.parent == move.folder.parentID {
            let slots = folders.indices.filter { folders[$0].parentID == move.parent }
            var siblings = slots.map { folders[$0] }.filter { $0.id != id }
            let index = move.relative.flatMap { relative in siblings.firstIndex { $0.id == relative } }
            siblings.insert(move.folder, at: index.map { $0 + (move.after ? 1 : 0) } ?? siblings.count)
            for (index, sibling) in zip(slots, siblings) { folders[index] = sibling }
        } else {
            folders.removeAll { $0.id == id }
            var folder = move.folder
            folder.parentID = move.parent
            let index = move.relative.flatMap { relative in folders.firstIndex { $0.id == relative } }
            folders.insert(folder, at: index.map { $0 + (move.after ? 1 : 0) } ?? folders.count)
        }
        guard folders != favoriteFolders else { return false }
        favoriteFolders = folders
        expandFavoriteFolders(favoriteFolderAncestors(move.parent))
        scheduleSave()
        return true
    }
    func dissolveFavoriteFolder(_ id: UUID) {
        guard let folder = favoriteFolders.first(where: { $0.id == id }) else { return }
        for index in shortcuts.indices where shortcuts[index].folderID == id { shortcuts[index].folderID = folder.parentID }
        for index in favoriteFolders.indices where favoriteFolders[index].parentID == id {
            favoriteFolders[index].parentID = folder.parentID
        }
        favoriteFolders.removeAll { $0.id == id }
        liveFolderContent[id] = nil
        scheduleSave()
    }
    @MainActor func refreshLiveFolder(_ id: UUID, manually: Bool = false) async {
        guard !isPrivate, !isQuitting, let folder = favoriteFolders.first(where: { $0.id == id && $0.isLive }) else { return }
        var content = liveFolderContent[id] ?? LiveFolderContent()
        let now = Date()
        guard !content.loading, now.timeIntervalSince(content.lastAttempt ?? .distantPast) >= (manually ? 10 : 300) else { return }
        if let retry = liveFolderRetryAfter, retry > now {
            content.status = "GitHub 限流，稍后再试"
            liveFolderContent[id] = content
            return
        }
        content.loading = true
        content.lastAttempt = now
        liveFolderContent[id] = content
        do {
            if let search = folder.githubSearch {
                try await loadGitHubSearch(search, content: &content)
            } else if let repo = folder.githubRepository.flatMap(GitHubRepository.init) {
                let (data, response) = try await liveFolderSession.data(for: repo.request)
                content.accept(data, response: response)
            }
        } catch {
            if Task.isCancelled {
                content.lastAttempt = nil
            } else {
                content.status = "暂时无法获取拉取请求"
            }
        }
        guard !isQuitting, liveFolderContent[id]?.lastAttempt == now,
              favoriteFolders.contains(where: { $0.id == id && $0.githubRepository == folder.githubRepository && $0.githubSearch == folder.githubSearch }) else { return }
        if let retry = content.retryAfter, retry > Date() { liveFolderRetryAfter = retry }
        content.loading = false
        liveFolderContent[id] = content
    }

    private func loadGitHubSearch(_ search: GitHubPullSearch, content: inout LiveFolderContent) async throws {
        struct Account: Decodable { let login: String }
        guard let token = GitHubLiveAccess.token else {
            content.pulls = []
            content.status = "请在动态文件夹中授权 GitHub"
            return
        }
        let (account, response) = try await liveFolderSession.data(for: GitHubPullSearch.apiRequest(path: "/user", token: token))
        guard (response as? HTTPURLResponse)?.statusCode == 200, account.count < 100_000,
              let user = try? JSONDecoder().decode(Account.self, from: account),
              let request = search.request(login: user.login, token: token) else {
            content.accept(account, response: response, search: true)
            return
        }
        let (data, result) = try await liveFolderSession.data(for: request)
        content.accept(data, response: result, search: true)
    }

    func resetGitHubSearchResults() {
        for folder in favoriteFolders where folder.githubSearch != nil { liveFolderContent[folder.id] = nil }
        liveFolderRetryAfter = nil
        gitHubAccessRevision &+= 1
    }
    // Definitions survive closing windows and starting with an empty session.
    // Their tab objects are cheap and do not create a browser until selected.
    func ensureFavoriteTabs(in window: BrowserWindowState) {
        guard !window.closing, !window.isQuickLink, !isQuitting else { return }
        for entry in favoriteDefinitions {
            guard !tabs.values.contains(where: { $0.favoriteID == entry.id && owner(of: $0.id) != nil }) else { continue }
            let tab = BrowserTab(url: entry.url, title: entry.title)
            tab.store = self; tab.pinned = true; tab.pinnedURL = entry.url; tab.favoriteID = entry.id
            tab.customTitle = entry.favoriteCustomTitle; tab.customIcon = entry.customIcon
            tabs[tab.id] = tab; window.groups.append(.page(tab.id))
        }
    }
    func canDropFavorite(_ id: UUID, in windowID: UUID, before: UUID?, folder: UUID? = nil) -> Bool {
        guard let tab = tabs[id], tab.url != "about:blank", let source = owner(of: id), !source.closing,
              windows.contains(where: { $0.id == windowID && !$0.closing }), before != id else { return false }
        if let folder, isPrivate || !favoriteFolders.contains(where: { $0.id == folder && !$0.isLive }) { return false }
        if let before { return favoriteTabIDs.contains(before) && favoriteFolderID(for: before) == folder }
        return true
    }
    @discardableResult func dropFavorite(_ id: UUID, in windowID: UUID, before: UUID?, folder: UUID? = nil) -> Bool {
        guard canDropFavorite(id, in: windowID, before: before, folder: folder), let tab = tabs[id], let source = owner(of: id),
              let destination = windows.first(where: { $0.id == windowID }) else { return false }
        let shouldSelect = tab.favoriteID == nil || source !== destination
        let changesArea = tab.favoriteID == nil || favoriteFolderID(for: id) != folder
        if source !== destination { guard applyDrop(id, action: .tab(window: windowID, before: nil), preserveFavorite: true) else { return false } }
        let fid: UUID
        if let current = tab.favoriteID, shortcuts.contains(where: { $0.id == current && $0.favoriteRow == true }) { fid = current }
        else {
            let baseURL = tab.pinnedURL ?? tab.url
            let definition = BrowserShortcut(title: tab.displayTitle, url: baseURL, mark: "globe", customIcon: tab.customIcon,
                                             favoriteRow: true, favoriteTitleIsCustom: tab.customTitle != nil, folderID: folder)
            shortcuts.append(definition); fid = definition.id
        }
        if !tab.pinned { setPinned(id, true) }
        tab.favoriteID = fid; residentOrder.removeAll { $0 == .tab(id) }
        var order = residentOrder
        for entry in favoriteDefinitions where !order.contains(.shortcut(entry.id)) { order.append(.shortcut(entry.id)) }
        order.removeAll { $0 == .shortcut(fid) }
        if let before, let targetID = tabs[before]?.favoriteID, let index = order.firstIndex(of: .shortcut(targetID)) { order.insert(.shortcut(fid), at: index) }
        else { order.append(.shortcut(fid)) }
        residentOrder = order
        if let index = shortcuts.firstIndex(where: { $0.id == fid }) { shortcuts[index].folderID = folder }
        let path = favoriteFolderAncestors(folder)
        expandFavoriteFolders(path)
        if changesArea {
            let location = ([tr("固定区")] + path.map(\.title)).joined(separator: " › ")
            destination.showTransientNotice(String(format: tr("已固定到 %@"), location))
        }
        if shouldSelect { destination.active = id; destination.showCommand = false }
        tab.applyPreferences(); objectWillChange.send(); scheduleSave(); return true
    }
    func removeFromFixedArea(_ id: UUID, in window: BrowserWindowState) {
        guard tabs[id]?.favoriteID != nil else { return }
        setPinned(id, false)
        window.showTransientNotice(tr("已移出固定区"))
    }
    func tabRowCloseAction(for tab: BrowserTab) -> TabRowCloseAction {
        guard tab.favoriteID != nil else { return .closeTab }
        // A visible pane may still be waiting for its Chromium view to mount.
        guard tab.web == nil, !tab.pendingSuspend, let owner = owner(of: tab.id),
              owner.currentLayout?.ids.contains(tab.id) != true,
              tab.suspended || !owner.recentIDs.contains(tab.id) else { return .closePage }
        return .removeFavorite
    }
    func performTabRowClose(_ action: TabRowCloseAction, for tab: BrowserTab) {
        // A menu or a pressed button can outlive the page state it represents.
        guard tabs[tab.id] === tab, !isQuitting, !tab.pendingSuspend,
              let window = owner(of: tab.id), !window.closing, tabRowCloseAction(for: tab) == action else { return }
        guard action == .removeFavorite else { closeFromInteraction(tab.id); return }
        guard let id = tab.favoriteID, let entry = shortcuts.first(where: { $0.id == id && $0.favoriteRow == true }) else { return }
        let removed = ClosedTab.RemovedFavorite(definition: entry, orderIndex: residentOrder.firstIndex(of: .shortcut(id)))
        setPinned(tab.id, false)
        removeClosedTab(tab.id, removedFavorite: removed)
    }
    func restoreRemovedFavorite(_ removed: ClosedTab.RemovedFavorite, for tab: BrowserTab) {
        var entry = removed.definition
        guard !shortcuts.contains(where: { $0.id == entry.id }) else { return }
        if let folder = entry.folderID, !favoriteFolders.contains(where: { $0.id == folder && !$0.isLive }) {
            entry.folderID = nil
        }
        shortcuts.append(entry)
        let index = min(max(0, removed.orderIndex ?? residentOrder.count), residentOrder.count)
        residentOrder.insert(.shortcut(entry.id), at: index)
        tab.pinned = true
        tab.pinnedURL = entry.url
        tab.favoriteID = entry.id
    }
    func removeFavoriteDefinition(for id: UUID) {
        guard let tab = tabs[id], let fid = tab.favoriteID else { return }
        tab.favoriteID = nil
        shortcuts.removeAll { $0.id == fid && $0.favoriteRow == true }
        residentOrder.removeAll { $0 == .shortcut(fid) }
    }
    func updateFavoriteMetadata(_ id: UUID) {
        guard let tab = tabs[id], let fid = tab.favoriteID, let index = shortcuts.firstIndex(where: { $0.id == fid }) else { return }
        var entry = shortcuts[index]
        if let customTitle = tab.customTitle {
            entry.title = customTitle
        } else if BrowserTab.sameResidentAddress(tab.url, entry.url) {
            entry.title = tab.displayTitle
        } else if entry.favoriteTitleIsCustom == true {
            entry.title = URL(string: entry.url)?.host ?? entry.url
        }
        entry.favoriteTitleIsCustom = tab.customTitle != nil
        entry.customIcon = tab.customIcon
        shortcuts[index] = entry
    }
    func restoreFavoriteTitle(for tab: BrowserTab) {
        guard let fid = tab.favoriteID, let entry = shortcuts.first(where: { $0.id == fid && $0.favoriteRow == true }) else { return }
        // Legacy favorites cached the page title in the same field as hand-edited names.
        tab.customTitle = entry.favoriteCustomTitle
        if tab.title.isEmpty, BrowserTab.sameResidentAddress(tab.url, entry.url) { tab.title = entry.title }
    }
    func updateFavoritePageTitle(_ tab: BrowserTab) {
        guard tab.customTitle == nil, !tab.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let fid = tab.favoriteID, let index = shortcuts.firstIndex(where: { $0.id == fid && $0.favoriteRow == true }),
              BrowserTab.sameResidentAddress(PageTranslationLanguage.addressWithoutFragment(tab.url),
                                            PageTranslationLanguage.addressWithoutFragment(shortcuts[index].url)),
              shortcuts[index].title != tab.title else { return }
        shortcuts[index].title = tab.title
    }
    func closeResidentPage(_ id: UUID, in window: BrowserWindowState) {
        guard let tab = tabs[id], !tab.pendingSuspend else { return }
        if tab.web != nil {
            tab.pendingResidentClose = true
            tab.suspend(confirmationWindow: pageCloseConfirmationWindow?(window.id))
        } else {
            tab.suspend()
            finishResidentPageClose(id)
        }
    }
    func finishResidentPageClose(_ id: UUID) {
        guard let window = owner(of: id), !window.closing,
              let index = window.groups.firstIndex(where: { $0.ids.contains(id) }) else { return }
        let layout = window.groups[index]
        let siblings = layout.ids.filter { $0 != id }
        if let remaining = layout.removing(id) {
            window.groups.replaceSubrange(index...index, with: [remaining, .page(id)])
            if window.linkedSplit == layout { window.linkedSplit = nil }
        }
        if window.active == id {
            let available = Set(window.ids)
            let selected = Set(siblings + window.recentIDs)
            window.active = (siblings + window.recentIDs + window.ids).first { candidate in
                guard candidate != id, available.contains(candidate), let tab = tabs[candidate], !tab.suspended else { return false }
                // A saved pin that has never been opened isn't a fallback page.
                return tab.favoriteID == nil || tab.web != nil || selected.contains(candidate)
            }
            if !window.showCommand { focusedTab(in: window)?.requestPageFocus() }
        }
        objectWillChange.send()
        scheduleSave()
    }
}
