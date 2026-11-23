import SwiftUI

struct FavoriteTabRows: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var window: BrowserWindowState
    var maximumHeight: Double = 180
    var rename: (BrowserTab) -> Void
    @EnvironmentObject private var preferences: Preferences
    @Environment(\.sidebarPalette) private var sidebarPalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private enum Row: Hashable {
        case folder(UUID)
        case tab(UUID)
        case pull(UUID, Int)
        case liveStatus(UUID)
    }
    private struct Entry: Identifiable {
        var id: Row
        var depth: Int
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
                if folder.githubRepository != nil {
                    let content = store.liveFolderContent[folder.id] ?? LiveFolderContent()
                    let pulls = content.pulls.map { Entry(id: .pull(folder.id, $0.number), depth: depth + 1) }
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
        VStack(spacing: 6) {
            ScrollView(.vertical, showsIndicators: height > maximumHeight) {
                VStack(spacing: spacing) {
                    ForEach(entries) { entry in
                        row(entry.id).padding(.leading, CGFloat(entry.depth) * 12)
                    }
                }
            }.frame(height: min(maximumHeight, height))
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
                Button { store.toggleFavoriteFolder(id) } label: {
                    HStack(spacing: 7) {
                        Image(systemName: folder.collapsed ? "chevron.right" : "chevron.down")
                            .font(.system(size: 8, weight: .semibold)).frame(width: 9)
                        Image(systemName: folder.githubRepository == nil ? "folder" : "arrow.triangle.2.circlepath").font(.system(size: 12))
                        Text(folder.title).lineLimit(1)
                        Spacer(minLength: 0)
                    }.font(.system(size: 12, weight: .medium)).foregroundStyle(sidebarPalette?.text.secondary.color ?? .primary)
                        .padding(.horizontal, 8).frame(height: preferences.values.resolvedTabRowHeight).contentShape(Rectangle())
                }.buttonStyle(ChromeIconButtonStyle())
                    .help(folder.githubRepository ?? folder.title)
                    .accessibilityValue(tr(folder.collapsed ? "已折叠" : "已展开"))
                    .background { TabDropAnchor(kind: .favoriteFolder(id), windowID: window.id) }
                    .contextMenu {
                        if folder.githubRepository != nil {
                            Button(tr("刷新拉取请求")) { Task { await store.refreshLiveFolder(id, manually: true) } }
                                .disabled(store.liveFolderContent[id]?.loading == true)
                            Button(tr("编辑动态文件夹…")) {
                                window.favoriteFolderEditor = FavoriteFolderEditorRequest(folderID: id, parentID: folder.parentID, isLive: true)
                            }
                            Button(tr("移除动态文件夹"), role: .destructive) { store.dissolveFavoriteFolder(id) }
                        } else {
                            if store.favoriteFolderPath(id).count < FavoriteFolder.maximumDepth {
                                Button(tr("新建下级固定目录…")) { window.favoriteFolderEditor = FavoriteFolderEditorRequest(parentID: id) }
                                Button(tr("新建动态文件夹…")) {
                                    window.favoriteFolderEditor = FavoriteFolderEditorRequest(parentID: id, isLive: true)
                                }
                            }
                            Button(tr("重命名…")) { window.favoriteFolderEditor = FavoriteFolderEditorRequest(folderID: id, parentID: folder.parentID) }
                            Button(tr("解散固定目录")) { store.dissolveFavoriteFolder(id) }
                        }
                    }
                    .task(id: folder.collapsed ? nil : folder.githubRepository) {
                        guard !folder.collapsed, folder.githubRepository != nil else { return }
                        while !Task.isCancelled {
                            await store.refreshLiveFolder(id)
                            try? await Task.sleep(nanoseconds: 300_000_000_000)
                        }
                    }
            }
        case .pull(let folderID, let number):
            if let pull = store.liveFolderContent[folderID]?.pulls.first(where: { $0.number == number }),
               let source = store.favoriteFolders.first(where: { $0.id == folderID })?.githubRepository,
               let repository = GitHubRepository(source) {
                let url = repository.pullURL(number)
                Button {
                    if let existing = window.ids.first(where: { store.tabs[$0]?.url == url }) { store.selectTab(existing) }
                    else { store.newTab(url: url, in: window) }
                } label: {
                    Label(pull.title, systemImage: "arrow.triangle.branch").lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .modifier(LiveFolderRowStyle(height: preferences.values.resolvedTabRowHeight))
                }.buttonStyle(ChromeIconButtonStyle())
                    .background { TabDropAnchor(kind: .liveFolderContent, windowID: window.id) }
                    .help("#\(number) " + pull.title)
            }
        case .liveStatus(let id):
            let content = store.liveFolderContent[id] ?? LiveFolderContent()
            let label = content.loading ? "正在加载拉取请求" : content.status
            Text(tr(label)).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .modifier(LiveFolderRowStyle(height: preferences.values.resolvedTabRowHeight))
                .background { TabDropAnchor(kind: .liveFolderContent, windowID: window.id) }
                .help(tr(label))
        }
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
    private var repository: GitHubRepository? { GitHubRepository(repositoryText) }
    private var name: String {
        let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty && request.isLive ? String((repository?.path ?? "").prefix(80)) : text
    }
    private var heading: String {
        if request.isLive { return request.folderID == nil ? "新建动态文件夹" : "编辑动态文件夹" }
        return request.folderID == nil ? "新建固定目录" : "重命名固定目录"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(tr(heading)).font(.title3)
            if request.isLive {
                TextField(tr("GitHub 公开仓库"), text: $repositoryText, prompt: Text("owner/repository"))
                    .textFieldStyle(.roundedBorder).focused($focused, equals: .repository).onSubmit(save)
                Text(tr("展开后会显示这个仓库最近更新的打开的拉取请求。"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            TextField(tr(request.isLive ? "目录名称（可选）" : "目录名称"), text: $title)
                .textFieldStyle(.roundedBorder).focused($focused, equals: .title).onSubmit(save)
            HStack {
                Spacer()
                Button(tr("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr("保存"), action: save).keyboardShortcut(.defaultAction)
                    .disabled(!store.canEditFavoriteFolder(request, title: name, in: window, repository: repository))
            }
        }.padding(24).frame(width: 360).onAppear {
            let folder = store.favoriteFolders.first { $0.id == request.folderID }
            title = folder?.title ?? ""
            repositoryText = folder?.githubRepository ?? ""
            focused = request.isLive ? .repository : .title
        }
    }
    private func save() {
        if store.editFavoriteFolder(request, title: name, in: window, repository: repository) { dismiss() }
    }
}
