import SwiftUI

struct TabSearchPanel: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var window: BrowserWindowState
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var query = ""
    @State private var selection: UUID?
    @State private var duplicates = false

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
        if duplicates {
            DuplicateTabsPanel(store: store, window: window)
        } else { searchPanel }
    }

    private var searchPanel: some View {
        let open = openTabs
        let recent = recentTabs
        let ids = open.map(\.id) + recent.map(\.id)
        let selected = selection.flatMap { ids.contains($0) ? $0 : nil } ?? ids.first
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField(tr("搜索标签页…"), text: $query).focused($focused)
                    .onChange(of: query) { _, _ in selection = nil }
                    .onKeyPress(.downArrow) { step(1, ids: ids); return .handled }
                    .onKeyPress(.upArrow) { step(-1, ids: ids); return .handled }
                    .onSubmit {
                        if let selected, open.contains(where: { $0.id == selected }) { select(selected) }
                        else if let entry = recent.first(where: { $0.id == selected }) { restore(entry) }
                    }
                Button(tr("重复标签")) { duplicates = true }
                    .disabled(store.duplicateTabMatches(in: window).isEmpty || !store.commandAvailable(.deduplicateTabs, in: window))
                Button(tr("关闭")) { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding([.top, .leading, .trailing], 14)
            if open.isEmpty && recent.isEmpty {
                Text(tr("没有匹配的标签页")).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    List {
                        if !open.isEmpty {
                            Section(tr("打开的标签页")) {
                                ForEach(open) { tab in
                                    Button { select(tab.id) } label: {
                                        row(tab.displayTitle, location(tab) + tab.url) { TabIcon(tab: tab, size: 16) }
                                    }.buttonStyle(.plain).id(tab.id)
                                        .listRowBackground(selected == tab.id ? Color.accentColor.opacity(0.15) : Color.clear)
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
                                    }.buttonStyle(.plain).id(entry.id)
                                        .listRowBackground(selected == entry.id ? Color.accentColor.opacity(0.15) : Color.clear)
                                }
                            }
                        }
                    }.onChange(of: selected) { _, id in if let id { proxy.scrollTo(id) } }
                }
            }
        }.frame(width: 520, height: 410).onAppear { focused = true }
    }

    private func location(_ tab: BrowserTab) -> String {
        guard let owner = store.owner(of: tab.id) else { return "" }
        let group = owner.tabCollections.first(where: { $0.members.contains(tab.id) })?.appearance.title
        let path = [store.windowLabel(owner)] + (group.map { [$0] } ?? []) + store.favoriteFolderPath(store.favoriteFolderID(for: tab.id))
        return path.joined(separator: " › ") + " · "
    }
    private func step(_ delta: Int, ids: [UUID]) {
        guard !ids.isEmpty else { return }
        let index = selection.flatMap { ids.firstIndex(of: $0) } ?? 0
        selection = ids[(index + delta + ids.count) % ids.count]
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

struct DuplicateTabsPanel: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var window: BrowserWindowState
    @Environment(\.dismiss) private var dismiss
    private struct Group: Identifiable {
        let id: String
        let tabs: [UUID]
        var keeper: UUID
        var included = true
    }
    @State private var groups: [Group] = []
    private var confirmed: [UUID: DuplicateTabMatch] {
        var matches: [UUID: DuplicateTabMatch] = [:]
        for group in groups where group.included {
            for id in group.tabs where id != group.keeper {
                matches[id] = DuplicateTabMatch(keeper: group.keeper, url: group.id)
            }
        }
        return matches
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(tr("选择要保留的标签")).font(.title2)
                Spacer()
                Text(store.windowLabel(window)).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            Text(tr("默认保留当前或最近使用的标签。取消勾选可跳过整组。")).foregroundStyle(.secondary)
            List($groups) { $group in
                VStack(alignment: .leading, spacing: 5) {
                    Toggle(group.id, isOn: $group.included).toggleStyle(.checkbox).lineLimit(1).help(group.id)
                    Picker(tr("保留"), selection: $group.keeper) {
                        ForEach(group.tabs, id: \.self) { id in
                            let number = (window.ids.firstIndex(of: id) ?? 0) + 1
                            let title = store.tabs[id]?.displayTitle ?? group.id
                            Text("#\(number)  " + title + (id == window.active ? " · " + tr("当前标签") : ""))
                                .lineLimit(1).tag(id)
                        }
                    }.disabled(!group.included)
                }.padding(.vertical, 5)
            }
            HStack {
                Spacer()
                Button(tr("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr("关闭重复标签") + " (\(confirmed.count))") {
                    let targets = confirmed
                    dismiss()
                    // Let the sheet detach before a page can show its beforeunload dialog.
                    DispatchQueue.main.async { store.deduplicateTabs(in: window, confirmed: targets) }
                }.disabled(confirmed.isEmpty).buttonStyle(.borderedProminent)
            }
        }.padding(20).frame(width: 560, height: 390).onAppear {
            let matches = store.duplicateTabMatches(in: window)
            let byKeeper = Dictionary(grouping: window.ids.filter { matches[$0] != nil }) { matches[$0]?.keeper }
            groups = window.ids.compactMap { id in
                guard let duplicates = byKeeper[id], let url = store.tabs[id]?.url else { return nil }
                return Group(id: url, tabs: [id] + duplicates, keeper: id)
            }
        }
    }
}
