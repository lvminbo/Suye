import SwiftUI

struct BookmarksPopover: View {
    @EnvironmentObject private var preferences: Preferences
    @ObservedObject var store: BrowserStore
    @ObservedObject var service: ChromiumBookmarks
    @ObservedObject var window: BrowserWindowState
    var close: () -> Void
    @State private var query = ""
    @State private var expanded = Set<String>()
    @State private var selection: String?
    @State private var importing = false
    @FocusState private var searchFocused: Bool

    private var searching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var rows: [BookmarkQuickList.Row] {
        searching ? service.quickList.searchRows(query) : service.quickList.rows(expanded: expanded)
    }
    private var page: BrowserTab? { store.focusedTab(in: window) }
    private var saved: Bool { page.map { store.isBookmarked($0.id) } == true }
    var body: some View {
        let visibleRows = rows
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text(tr("书签")).font(.system(size: 12, weight: .semibold))
                Text(String(searching ? visibleRows.count : service.quickList.bookmarks.count)).font(.system(size: 11)).foregroundStyle(.tertiary)
                Spacer()
                if service.loading || service.busy { ProgressView().controlSize(.mini) }
                iconButton("xmark", "关闭", size: 10, width: 22, height: 22, action: close)
            }.padding(.horizontal, 14).padding(.top, 8).padding(.bottom, 6)
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(.secondary).accessibilityHidden(true)
                TextField(tr("搜索书签"), text: $query).textFieldStyle(.plain).font(.system(size: 12))
                    .focused($searchFocused).onSubmit { activateSelection() }
                    .onKeyPress(.downArrow) { step(1); return .handled }
                    .onKeyPress(.upArrow) { step(-1); return .handled }
                if !query.isEmpty { iconButton("xmark.circle.fill", "清空搜索", size: 11, width: 18, height: 22) { query = "" } }
            }.padding(.horizontal, 10).frame(height: 30)
                .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.primary.opacity(0.07), lineWidth: 0.5))
                .padding(.horizontal, 10).padding(.bottom, 7)
            if let error = service.error {
                HStack(alignment: .top, spacing: 8) {
                    Text(tr("无法读取或保存书签")).font(.system(size: 11)).foregroundStyle(.secondary).help(error)
                    Spacer(minLength: 0)
                    Button(tr("重试")) { refresh() }.buttonStyle(.plain).font(.system(size: 11))
                }.padding(.horizontal, 14).padding(.vertical, 6)
            }
            if visibleRows.isEmpty {
                VStack(spacing: 8) {
                    if service.loading { ProgressView().controlSize(.small) }
                    else {
                        Image(systemName: "star").font(.system(size: 20)).foregroundStyle(.tertiary)
                        Text(tr(searching ? "没有匹配的书签" : "这里还没有书签")).font(.system(size: 12)).foregroundStyle(.secondary)
                        if !searching { Button(tr("从浏览器导入…")) { importing = true }.buttonStyle(.plain).font(.system(size: 11)) }
                    }
                }.frame(maxWidth: .infinity).frame(height: 110)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            ForEach(visibleRows) { row in
                                BookmarkQuickRow(node: row.node, depth: row.depth, count: service.quickList.count(in: row.node), expanded: expanded.contains(row.id), selected: selection == row.id,
                                                 path: service.quickList.path(of: row.node), detail: row.detail) { activate(row.node) }
                                    .contextMenu { contextActions(row.node) }.id(row.id)
                            }
                        }.padding(.horizontal, 6).padding(.vertical, 3)
                    }.frame(height: min(CGFloat(visibleRows.count) * 31 + 6, 334))
                        .onChange(of: selection) { _, id in if let id { proxy.scrollTo(id) } }
                }
            }
            Divider().padding(.top, 5)
            HStack(spacing: 4) {
                Button { store.addBookmarkForCurrentPage(in: window); close() } label: {
                    Label(tr(saved ? "编辑书签…" : "添加书签…"), systemImage: saved ? "star.fill" : "star")
                        .lineLimit(1).padding(.horizontal, 7).frame(height: 28).contentShape(Rectangle())
                }.buttonStyle(ChromeIconButtonStyle()).disabled(page == nil || page?.url == "about:blank" || !service.ready)
                Spacer(minLength: 0)
                Button { close(); store.showBookmarkManager?() } label: {
                    Image(systemName: "arrow.up.right.square").frame(width: 28, height: 28).contentShape(Rectangle())
                }.buttonStyle(ChromeIconButtonStyle()).help(tr("管理书签…")).accessibilityLabel(tr("管理书签…"))
            }.font(.system(size: 11)).foregroundStyle(.secondary).padding(6)
        }.frame(width: 340).fixedSize(horizontal: false, vertical: true)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.locale, Locale(identifier: preferences.values.language))
            .onAppear { searchFocused = true; refresh() }
            .onChange(of: query) { _, _ in selection = visibleRows.first?.id }
            .onChange(of: service.roots) { _, _ in if let selection, !visibleRows.contains(where: { $0.id == selection }) { self.selection = nil } }
            .onKeyPress(.escape) { close(); return .handled }
            .sheet(isPresented: $importing) { BrowserImportPanel(store: store) }
    }
    private func refresh() {
        if service.ready { Task { @MainActor in do { try await service.refresh(); service.error = nil } catch { service.error = error.localizedDescription } } }
        else if !service.loading { service.retry() }
    }
    private func step(_ amount: Int) {
        guard !rows.isEmpty else { return }
        let index = selection.flatMap { id in rows.firstIndex { $0.id == id } } ?? (amount > 0 ? -1 : rows.count)
        selection = rows[max(0, min(rows.count - 1, index + amount))].id
    }
    private func activateSelection() { if let row = rows.first(where: { $0.id == selection }) ?? rows.first { activate(row.node) } }
    private func activate(_ node: BookmarkNode) {
        if node.isFolder {
            if expanded.contains(node.id) { expanded.remove(node.id) } else { expanded.insert(node.id) }
            selection = node.id
        } else { store.openBookmark(node, in: window); close() }
    }
    @ViewBuilder private func contextActions(_ node: BookmarkNode) -> some View {
        if !node.isFolder {
            Button(tr("打开")) { activate(node) }
            Button(tr("在后台标签页打开")) { store.openBookmark(node, in: window, background: true) }
            Button(tr("加入收藏区")) { store.favoriteBookmark(node, in: window) }
            Divider()
        }
        Button(tr("管理书签…")) { close(); store.showBookmarkManager?() }
    }
}

private struct BookmarkQuickRow: View {
    let node: BookmarkNode
    let depth: Int
    let count: Int
    let expanded: Bool
    let selected: Bool
    let path: String
    let detail: String?
    var action: () -> Void
    @State private var hovered = false
    @ViewBuilder private var accessory: some View {
        if node.isFolder {
            Text(String(count)).font(.system(size: 10)).monospacedDigit().foregroundStyle(.tertiary)
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .medium)).rotationEffect(.degrees(expanded ? 90 : 0))
                .foregroundStyle(.tertiary).accessibilityHidden(true)
        } else if let detail {
            Text(detail).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: 132, alignment: .trailing).layoutPriority(1)
        }
    }
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if node.isFolder {
                    Image(systemName: "folder").font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 15).accessibilityHidden(true)
                } else { WebsiteIcon(url: node.url) }
                Text(node.displayTitle).font(.system(size: 12)).lineLimit(1).truncationMode(.tail).foregroundStyle(.primary)
                Spacer(minLength: 6)
                accessory
            }.padding(.leading, 8 + CGFloat(depth) * 12).padding(.trailing, 10).frame(height: 30).contentShape(Rectangle())
                .background(selected || hovered ? Color.primary.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 6))
        }.buttonStyle(.plain).onHover { hovered = $0 }
            .help(([node.displayTitle, node.url ?? "", path].filter { !$0.isEmpty }).joined(separator: "\n"))
            .accessibilityLabel(node.displayTitle)
            .accessibilityValue(node.isFolder ? String(count) + " · " + tr(expanded ? "已展开" : "已收起") :
                [path, node.url ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
    }
}
