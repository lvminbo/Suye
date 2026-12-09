import SwiftUI

struct FavoriteTabRows: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var window: BrowserWindowState
    var maximumHeight: Double = 180
    var rename: (BrowserTab) -> Void
    @EnvironmentObject private var preferences: Preferences
    @Environment(\.sidebarPalette) private var sidebarPalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredFolder: UUID?
    @State private var pressedFolder: UUID?
    private enum Row: Hashable {
        case folder(UUID)
        case tab(UUID)
        case pull(UUID, String)
        case liveStatus(UUID)
    }
    private struct Entry: Identifiable {
        var id: Row
        var depth: Int
    }
    private struct LiveRefresh: Equatable {
        let folder: FavoriteFolder
        let credentialRevision: UInt64
    }
    private var entries: [Entry] {
        var tabsByFolder = Dictionary(grouping: store.favoriteTabIDs) { store.favoriteFolderID(for: $0) }
        if let preview = store.dragPreview, case .favorite(let windowID, let before, let folder) = preview.action,
           windowID == window.id, case .tab(let id) = preview.item {
            tabsByFolder[store.favoriteFolderID(for: id)]?.removeAll { $0 == id }
            var destination = tabsByFolder[folder] ?? []
            destination.insert(id, at: before.flatMap { destination.firstIndex(of: $0) } ?? destination.count)
            tabsByFolder[folder] = destination
        }
        let foldersByParent = Dictionary(grouping: store.favoriteFolders, by: \.parentID)
        func children(of parent: UUID?, depth: Int) -> [Entry] {
            let tabs = (tabsByFolder[parent] ?? []).map { Entry(id: .tab($0), depth: depth) }
            guard depth < FavoriteFolder.maximumDepth else { return tabs }
            let folders = (foldersByParent[parent] ?? []).flatMap { folder in
                let header = Entry(id: .folder(folder.id), depth: depth)
                guard !folder.collapsed else { return [header] }
                if folder.isLive {
                    let content = store.liveFolderContent[folder.id] ?? LiveFolderContent()
                    let pulls = content.pulls.map { Entry(id: .pull(folder.id, $0.id), depth: depth + 1) }
                    let status = content.status.isEmpty && !pulls.isEmpty ? [] : [Entry(id: .liveStatus(folder.id), depth: depth + 1)]
                    return [header] + status + pulls
                }
                return [header] + children(of: folder.id, depth: depth + 1)
            }
            return folders + tabs
        }
        return children(of: nil, depth: 0)
    }
    var body: some View {
        let entries = entries
        if !entries.isEmpty {
        let spacing = preferences.values.resolvedTabSpacing
        let height = CGFloat(entries.count) * (preferences.values.resolvedTabRowHeight + spacing) - spacing
        let active = window.active.map(Row.tab)
        let target = active.flatMap { id in entries.contains { $0.id == id } ? id : nil }
        VStack(spacing: 6) {
            TabListScroll(indicators: height + 6 > maximumHeight ? .automatic : .never,
                          target: target, active: window.active, request: window.tabRevealRequest,
                          dragging: store.draggingID != nil || store.draggingShortcutID != nil) { _, proxy in
                VStack(spacing: spacing) {
                    ForEach(entries) { entry in
                        row(entry.id).padding(.leading, CGFloat(entry.depth) * 12)
                            .tabRevealAnchor(entry.id == target).id(entry.id)
                    }
                }
                .onChange(of: window.favoriteReveal, initial: true) { _, reveal in
                    guard let reveal else { return }
                    let row = reveal.tabID.map(Row.tab) ?? .folder(reveal.folderID)
                    DispatchQueue.main.async {
                        guard window.favoriteReveal == reveal else { return }
                        proxy.scrollTo(row, anchor: .center)
                    }
                }
            }.frame(height: min(max(0, maximumHeight - 6), height))
        }.padding(.vertical, 3)
            .frame(maxWidth: .infinity)
            .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.87), value: entries.map(\.id))
            .background { TabDropAnchor(kind: .favoriteArea, windowID: window.id) }
        }
    }
    @ViewBuilder private func row(_ row: Row) -> some View {
        switch row {
        case .tab(let id):
            if let tab = store.tabs[id] {
                TabRow(tab: tab, store: store, window: window, compact: false, rename: { rename(tab) })
                    .background { TabDropAnchor(kind: .favoriteRow(id, store.favoriteFolderID(for: id)), windowID: window.id) }
            }
        case .folder(let id):
            if let folder = store.favoriteFolders.first(where: { $0.id == id }) {
                let label = HStack(spacing: 7) {
                    Image(systemName: folder.collapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size: 8, weight: .semibold)).frame(width: 9)
                    Image(systemName: folder.isLive ? "arrow.triangle.2.circlepath" : "folder").font(.system(size: 12))
                    Text(folder.title).lineLimit(1)
                    Spacer(minLength: 0)
                }.font(.system(size: 12, weight: .medium)).foregroundStyle(sidebarPalette?.text.secondary.color ?? .primary)
                    .padding(.horizontal, 8).frame(height: preferences.values.resolvedTabRowHeight)
                label.accessibilityHidden(true)
                    .background { ChromeControlHighlight(hovered: hoveredFolder == id, pressed: pressedFolder == id) }
                    .overlay {
                        NativeTabDrag(id: id, title: folder.title, store: store, isFolder: true,
                                      preview: AnyView(label), menuProvider: { folderMenu(folder) },
                                      hoverChanged: { inside in
                                          if inside || hoveredFolder == id { hoveredFolder = inside ? id : nil }
                                      },
                                      pressChanged: { pressed in pressedFolder = pressed ? id : nil },
                                      accessibilityValue: tr(folder.collapsed ? "已折叠" : "已展开"),
                                      onSelect: { store.toggleFavoriteFolder(id) })
                    }
                    .background { TabDropAnchor(kind: .favoriteFolder(id), windowID: window.id) }
                    .task(id: LiveRefresh(folder: folder, credentialRevision: folder.githubSearch == nil ? 0 : store.gitHubAccessRevision)) {
                        guard !folder.collapsed, folder.isLive else { return }
                        while !Task.isCancelled {
                            await store.refreshLiveFolder(id)
                            try? await Task.sleep(nanoseconds: 300_000_000_000)
                        }
                    }
            }
        case .pull(let folderID, let pullID):
            if let pull = store.liveFolderContent[folderID]?.pulls.first(where: { $0.id == pullID }),
               let folder = store.favoriteFolders.first(where: { $0.id == folderID }),
               let url = folder.githubRepository.flatMap(GitHubRepository.init)?.pullURL(pull.number) ?? pull.address {
                Button {
                    if let existing = window.ids.first(where: { store.tabs[$0]?.url == url }) { store.selectTab(existing) }
                    else { store.newTab(url: url, in: window) }
                } label: {
                    Label(pull.title, systemImage: "arrow.triangle.branch").lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .modifier(LiveFolderRowStyle(height: preferences.values.resolvedTabRowHeight))
                }.buttonStyle(ChromeIconButtonStyle())
                    .background { TabDropAnchor(kind: .liveFolderContent(folderID), windowID: window.id) }
                    .help("#\(pull.number) " + pull.title + "\n" + url)
            }
        case .liveStatus(let id):
            let content = store.liveFolderContent[id] ?? LiveFolderContent()
            let label = content.loading ? "正在加载拉取请求" : content.status
            Text(tr(label)).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .modifier(LiveFolderRowStyle(height: preferences.values.resolvedTabRowHeight))
                .background { TabDropAnchor(kind: .liveFolderContent(id), windowID: window.id) }
                .help(tr(label))
        }
    }

    private func folderMenu(_ folder: FavoriteFolder) -> NSMenu {
        let menu = NSMenu()
        let id = folder.id
        if folder.isLive {
            let refresh = ActionMenuItem(tr("刷新拉取请求")) { Task { await store.refreshLiveFolder(id, manually: true) } }
            refresh.isEnabled = store.liveFolderContent[id]?.loading != true
            menu.addItem(refresh)
            menu.addItem(ActionMenuItem(tr("编辑动态文件夹…")) {
                window.favoriteFolderEditor = FavoriteFolderEditorRequest(folderID: id, parentID: folder.parentID, isLive: true)
            })
            menu.addItem(ActionMenuItem(tr("移除动态文件夹")) { store.dissolveFavoriteFolder(id) })
        } else {
            let folders = store.favoriteFolderSubtree(id)
            let links = store.favoriteDefinitions.filter { entry in
                entry.folderID.map { folders[$0] != nil } == true && AddressCopyText.isWebLink(entry.url)
            }
            let copy = ActionMenuItem(tr("复制目录链接为 Markdown")) {
                let markdown = links.map { AddressCopyText.markdownLink(title: $0.title, url: AddressCopyText.cleanLink($0.url)) }
                AddressCopy.copy(markdown.joined(separator: "\n"), windowID: window.id)
            }
            copy.isEnabled = !links.isEmpty
            menu.addItem(copy)
            if store.favoriteFolderPath(id).count < FavoriteFolder.maximumDepth {
                menu.addItem(ActionMenuItem(tr("新建下级固定目录…")) { window.favoriteFolderEditor = FavoriteFolderEditorRequest(parentID: id) })
                menu.addItem(ActionMenuItem(tr("新建动态文件夹…")) {
                    window.favoriteFolderEditor = FavoriteFolderEditorRequest(parentID: id, isLive: true)
                })
            }
            menu.addItem(ActionMenuItem(tr("重命名…")) {
                window.favoriteFolderEditor = FavoriteFolderEditorRequest(folderID: id, parentID: folder.parentID)
            })
            menu.addItem(ActionMenuItem(tr("解散固定目录")) { store.dissolveFavoriteFolder(id) })
        }
        let siblings = store.favoriteFolders.filter { $0.parentID == folder.parentID }
        if let index = siblings.firstIndex(where: { $0.id == id }) {
            menu.addItem(.separator())
            let up = ActionMenuItem(tr("上移")) {
                if index > 0 { store.reorderFavoriteFolder(id, relativeTo: siblings[index - 1].id, after: false) }
            }
            up.isEnabled = index > 0
            menu.addItem(up)
            let down = ActionMenuItem(tr("下移")) {
                if index + 1 < siblings.count { store.reorderFavoriteFolder(id, relativeTo: siblings[index + 1].id, after: true) }
            }
            down.isEnabled = index + 1 < siblings.count
            menu.addItem(down)
        }
        if folder.parentID != nil {
            let toRoot = ActionMenuItem(tr("移到固定区顶层")) { store.moveFavoriteFolder(id, to: .inside(nil)) }
            toRoot.isEnabled = store.canMoveFavoriteFolder(id, to: .inside(nil))
            menu.addItem(toRoot)
        }
        return menu
    }
}

private struct LiveFolderRowStyle: ViewModifier {
    let height: CGFloat
    @Environment(\.sidebarPalette) private var palette
    func body(content: Content) -> some View {
        content.font(.system(size: 12)).foregroundStyle(palette?.text.secondary.color ?? .secondary)
            .padding(.horizontal, 8).frame(height: height).contentShape(Rectangle())
    }
}

struct FavoriteFolderEditor: View {
    let request: FavoriteFolderEditorRequest
    @ObservedObject var store: BrowserStore
    @ObservedObject var window: BrowserWindowState
    @Environment(\.dismiss) private var dismiss
    private enum FocusTarget: Hashable { case repository, title }
    @FocusState private var focused: FocusTarget?
    @State private var title = ""
    @State private var repositoryText = ""
    @State private var mode: GitHubPullSearch.Mode?
    @State private var team = ""
    @State private var token = ""
    @State private var connected = false
    @State private var accessError = false
    private var repository: GitHubRepository? { mode == nil ? GitHubRepository(repositoryText) : nil }
    private var search: GitHubPullSearch? { mode.flatMap { GitHubPullSearch(mode: $0, repository: repositoryText, team: team) } }
    private var name: String {
        let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty && request.isLive ? String((repository?.path ?? mode.map { tr($0.title) } ?? "").prefix(80)) : text
    }
    private var heading: String {
        if request.isLive { return request.folderID == nil ? "新建动态文件夹" : "编辑动态文件夹" }
        return request.folderID == nil ? "新建固定目录" : "重命名固定目录"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(tr(heading)).font(.title3)
            if request.isLive {
                Picker(tr("拉取请求来源"), selection: $mode) {
                    Text(tr("GitHub 公开仓库")).tag(nil as GitHubPullSearch.Mode?)
                    ForEach(GitHubPullSearch.Mode.allCases, id: \.self) { Text(tr($0.title)).tag(Optional($0)) }
                }
                TextField(tr(mode == nil ? "GitHub 公开仓库" : "按仓库筛选（可选）"), text: $repositoryText, prompt: Text("owner/repository"))
                    .textFieldStyle(.roundedBorder).focused($focused, equals: .repository).onSubmit(save)
                if mode == .teamReview {
                    TextField(tr("GitHub 团队"), text: $team, prompt: Text("organization/team")).textFieldStyle(.roundedBorder)
                }
                if mode != nil {
                    SecureField(tr("GitHub 访问令牌"), text: $token).textFieldStyle(.roundedBorder)
                    Text(tr("使用具有所需仓库读取权限的令牌。Suye 将令牌存入本机钥匙串。"))
                        .font(.caption).foregroundStyle(.secondary)
                    if connected {
                        Button(tr("断开 GitHub 授权")) {
                            if GitHubLiveAccess.disconnect() {
                                connected = false
                                store.resetGitHubSearchResults()
                            } else { accessError = true }
                        }
                    }
                    if accessError { Text(tr("无法更新 GitHub 授权")).foregroundStyle(.red) }
                } else {
                    Text(tr("展开后会显示这个仓库最近更新的打开的拉取请求。"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            TextField(tr(request.isLive ? "目录名称（可选）" : "目录名称"), text: $title)
                .textFieldStyle(.roundedBorder).focused($focused, equals: .title).onSubmit(save)
            HStack {
                Spacer()
                Button(tr("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr("保存"), action: save).keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
        }.padding(24).frame(width: 360).onAppear {
            let folder = store.favoriteFolders.first { $0.id == request.folderID }
            title = folder?.title ?? ""
            repositoryText = folder?.githubSearch?.repository ?? folder?.githubRepository ?? ""
            mode = folder?.githubSearch?.mode
            team = folder?.githubSearch?.team ?? ""
            if request.isLive { connected = GitHubLiveAccess.configured }
            focused = request.isLive ? .repository : .title
        }
    }
    private var canSave: Bool {
        (!request.isLive || mode == nil || (token.isEmpty ? connected : GitHubLiveAccess.accepts(token))) &&
            store.canEditFavoriteFolder(request, title: name, in: window, repository: repository, search: search)
    }
    private func save() {
        guard canSave else { return }
        if mode != nil, !token.isEmpty {
            guard GitHubLiveAccess.save(token) else { accessError = true; return }
            store.resetGitHubSearchResults()
        }
        if store.editFavoriteFolder(request, title: name, in: window, repository: repository, search: search) { dismiss() }
    }
}
