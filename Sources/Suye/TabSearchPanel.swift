import SwiftUI

struct TabSearchPanel: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var window: BrowserWindowState
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var query = ""

    private var matches: LibrarySearchQuery { LibrarySearchQuery(query) }
    private var openTabs: [BrowserTab] {
        let ids = store.windows.filter { !$0.closing && !$0.isQuickLink }.flatMap(\.ids)
        return ids.compactMap { store.tabs[$0] }
            .filter { matches.matches($0.displayTitle + " " + $0.url) }
            .sorted { $0.lastUsedAt > $1.lastUsedAt }
    }
    private var recentTabs: [ClosedTab] {
        store.closedTabs.reversed().filter { matches.matches(($0.tab.customTitle ?? $0.tab.title) + " " + $0.tab.url) }
    }

    var body: some View {
        let open = openTabs
        let recent = recentTabs
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField(tr("搜索标签页…"), text: $query).focused($focused)
                    .onSubmit {
                        if let first = open.first { select(first.id) }
                        else if let first = recent.first { restore(first) }
                    }
                Button(tr("关闭")) { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding([.top, .leading, .trailing], 14)
            if open.isEmpty && recent.isEmpty {
                Text(tr("没有匹配的标签页")).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    if !open.isEmpty {
                        Section(tr("打开的标签页")) {
                            ForEach(open) { tab in
                                Button { select(tab.id) } label: {
                                    row(tab.displayTitle, tab.url) { TabIcon(tab: tab, size: 16) }
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                    if !recent.isEmpty {
                        Section(tr("最近关闭的标签页")) {
                            ForEach(recent) { entry in
                                Button { restore(entry) } label: {
                                    row(entry.tab.customTitle ?? entry.tab.title, entry.tab.url) {
                                        Image(systemName: "clock.arrow.circlepath").frame(width: 16)
                                    }
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }.frame(width: 520, height: 410).onAppear { focused = true }
    }

    private func row(_ title: String, _ address: String, @ViewBuilder icon: () -> some View) -> some View {
        HStack(spacing: 10) {
            icon()
            VStack(alignment: .leading, spacing: 2) {
                Text(title.isEmpty ? address : title).lineLimit(1)
                Text(address).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
        }.padding(.vertical, 3).contentShape(Rectangle())
    }

    private func select(_ id: UUID) {
        dismiss()
        store.selectTab(id, resetResidentOnOpen: false)
    }

    private func restore(_ entry: ClosedTab) {
        dismiss()
        store.restoreClosedTab(in: window, entryID: entry.id)
    }
}
