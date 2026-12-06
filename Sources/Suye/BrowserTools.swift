import SwiftUI

struct ArchivedTabsPanel: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var window: BrowserWindowState
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let rows = store.archivedTabs.reversed().filter {
            search.isEmpty || label($0).localizedStandardContains(search) || $0.tab.url.localizedStandardContains(search)
        }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(tr("已归档的标签")).font(.headline)
                Spacer()
                Button(tr("完成")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            TextField(tr("搜索标题或网址"), text: $query).textFieldStyle(.roundedBorder)
            if rows.isEmpty {
                Text(tr("暂无资料")).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(rows) { entry in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(label(entry)).lineLimit(1)
                            Text(entry.tab.url).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }.help(entry.tab.url)
                        Spacer()
                        Text(entry.date, style: .date).font(.caption).foregroundStyle(.secondary)
                        Button(tr("恢复")) { store.restoreArchivedTab(entry.id, in: window); dismiss() }.buttonStyle(.borderless)
                    }.contextMenu {
                        Button(tr("从归档中移除"), role: .destructive) { store.forgetArchivedTab(entry.id) }
                    }
                }
            }
        }.padding(18).frame(width: 540, height: 370)
    }
    private func label(_ entry: ArchivedTab) -> String {
        entry.tab.customTitle ?? (entry.tab.title.isEmpty ? entry.tab.url : entry.tab.title)
    }
}

struct PageFindBar: View {
    @ObservedObject var tab: BrowserTab
    var startsFocused: Bool
    @Environment(\.colorScheme) private var scheme
    @State private var selection = NSRange(location: 0, length: 0)
    var body: some View {
        let background = scheme == .dark ? ThemeRGB(0.16, 0.17, 0.19) : ThemeRGB(0.96, 0.97, 0.98)
        let text = ThemeTextPalette(background: background)
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13)).foregroundStyle(text.secondary.color)
            AddressField(text: $tab.findText, selection: $selection,
                         submit: { tab.find(next: true) }, cancel: close,
                         submitBackwards: { tab.find(forward: false, next: true) }, placeholder: "在网页中查找",
                         fontSize: 13, themeText: text, startsFocused: startsFocused)
                .frame(minWidth: 55, idealWidth: 150, maxWidth: .infinity).frame(height: 26)
            Text(tab.findText.isEmpty ? "" : "\(tab.findOrdinal)/\(tab.findCount)")
                .font(.system(size: 12)).monospacedDigit().foregroundStyle(text.secondary.color)
                .frame(minWidth: 32).accessibilityLabel(tr("匹配结果") + ": \(tab.findOrdinal)/\(tab.findCount)")
            iconButton("chevron.up", "上一个匹配") { tab.find(forward: false, next: true) }
            iconButton("chevron.down", "下一个匹配") { tab.find(next: true) }
            iconButton("xmark", "关闭查找", action: close)
        }.foregroundStyle(text.primary.color).padding(10).frame(maxWidth: 350)
            .background(background.color, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(text.primary.color.opacity(0.12)))
            .shadow(color: .black.opacity(0.1), radius: 8, y: 3)
            .onChange(of: tab.findText) { _, _ in tab.find() }
    }
    private func close() { tab.stopFind(); tab.requestPageFocus() }
}

struct BrowserLibraryPanel: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var window: BrowserWindowState
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss
    var isHistory: Bool { window.library == "访问历史记录" }
    @State private var rows: [LibrarySearchRow] = []
    @State private var hasMore = false
    @State private var searching = true
    @State private var limit = 200
    @State private var searchTask: DispatchWorkItem?
    @State private var searchToken = UUID()
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack { Text(tr(window.library ?? "")).font(.title2); Spacer(); Button(tr("完成")) { dismiss() }.keyboardShortcut(.cancelAction) }
            TextField(tr("搜索标题或网址"), text: $query).textFieldStyle(.roundedBorder)
            if searching && rows.isEmpty { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
            else if rows.isEmpty { Text(tr("暂无资料")).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity) }
            else {
                List(rows, id: \.id) { row in
                    Button { store.newTab(url: row.url, in: window); dismiss() } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(row.title.isEmpty ? row.url : row.title).lineLimit(1)
                            Text(row.url).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            if let date = row.date { Text(date.formatted(date: .abbreviated, time: .shortened)).font(.caption2).foregroundStyle(.secondary) }
                            else if !row.folder.isEmpty { Text(row.folder).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
                        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            if hasMore { Button(tr("加载更多")) { limit += 200; search() }.disabled(searching) }
        }.padding(24).frame(width: 610, height: 470)
            .onAppear(perform: search)
            .onChange(of: query) { _, _ in limit = 200; rows = []; search() }
            .onChange(of: isHistory ? store.searchRevision.history : store.searchRevision.bookmarks) { _, _ in search() }
            .onDisappear { searchToken = UUID(); searchTask?.cancel() }
    }
    private func search() {
        searchTask?.cancel(); searching = true
        let token = UUID(); searchToken = token
        searchTask = store.librarySearch.search(query, revision: store.searchRevision, bookmarks: store.bookmarks, history: store.history,
            includeBookmarks: !isHistory, includeHistory: isHistory, limit: limit) { page in
                guard token == searchToken else { return }
                rows = page.rows; hasMore = page.hasMore; searching = false
            }
    }
}
