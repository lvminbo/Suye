import SwiftUI

struct InactiveTabsHeader: View {
    let ids: [UUID]
    let store: BrowserStore
    @ObservedObject var window: BrowserWindowState
    var iconsOnly = false
    var horizontal = false
    @Environment(\.sidebarPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func previewIcons(_ limit: Int) -> some View {
        HStack(spacing: -4) {
            ForEach(ids.prefix(limit), id: \.self) { id in
                if let tab = store.tabs[id] {
                    TabIcon(tab: tab, size: 13, cacheOnly: true)
                        .padding(2).background(palette?.base.color ?? SuyeStyle.sidebar, in: Circle())
                }
            }
        }.fixedSize().accessibilityHidden(true)
    }

    var body: some View {
        let expanded = window.inactiveTabsExpanded
        Button {
            if expanded {
                window.selectedSidebarTabs.subtract(ids)
                if let anchor = window.selectionAnchor, ids.contains(anchor) { window.selectionAnchor = nil }
            }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                window.inactiveTabsExpanded.toggle()
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "clock").font(.system(size: 13)).frame(width: 16)
                if !iconsOnly {
                    Text(tr("久未查看")).lineLimit(1).fixedSize()
                    Spacer(minLength: 0)
                    if !expanded && !horizontal {
                        ViewThatFits(in: .horizontal) {
                            previewIcons(3)
                            previewIcons(2)
                            previewIcons(1)
                            Color.clear.frame(width: 0, height: 0)
                        }.layoutPriority(-1)
                    }
                    Text(ids.count.formatted()).monospacedDigit().fixedSize()
                    Image(systemName: expanded ? "chevron.down" : "chevron.right").font(.system(size: 10, weight: .medium))
                }
            }
            .padding(.horizontal, iconsOnly ? 0 : 10)
            .frame(width: iconsOnly ? 30 : nil, height: iconsOnly ? 30 : store.preferences.values.resolvedTabRowHeight)
            .font(.system(size: 12))
            .foregroundStyle(palette?.text.secondary.color ?? .secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(ChromeIconButtonStyle())
        .accessibilityLabel(tr("久未查看"))
        .accessibilityValue(ids.count.formatted() + " · " + tr(expanded ? "已展开" : "已折叠"))
        .help(tr("久未查看") + " · " + ids.count.formatted())
        .onDisappear {
            // A lazy icon list can also remove this view just by scrolling.
            if window.inactiveTabsExpanded, store.draggingID == nil,
               !store.sidebarTabRows(in: window).contains(where: { $0.id == .inactive }) {
                window.inactiveTabsExpanded = false
            }
        }
    }
}

private extension TabCollection.Tint {
    var color: Color {
        switch self {
        case .blue: return .blue
        case .green: return .green
        case .violet: return .purple
        case .orange: return .orange
        case .red: return .red
        case .gray: return .gray
        }
    }
}

struct TabCollectionHeader: View {
    let collection: TabCollection
    let store: BrowserStore
    @ObservedObject var window: BrowserWindowState

    var body: some View {
        Button {
            store.toggleTabCollection(collection.id, in: window)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: collection.collapsed ? "chevron.right" : "chevron.down").font(.system(size: 9, weight: .semibold))
                Circle().fill(collection.appearance.tint.color).frame(width: 9, height: 9).accessibilityHidden(true)
                Text(collection.appearance.title).lineLimit(1)
                if collection.collapsed {
                    Text(collection.members.count.formatted()).monospacedDigit().foregroundStyle(.secondary)
                }
                Spacer(minLength: 2)
            }.font(.system(size: 12, weight: .semibold)).padding(.horizontal, 9).frame(height: 28)
                .contentShape(Rectangle())
        }.buttonStyle(ChromeIconButtonStyle())
            .accessibilityValue(tr(collection.collapsed ? "已折叠" : "已展开"))
            .contextMenu {
                Button(tr("编辑标签组…")) { window.tabCollectionEditor = collection }
                if !store.isPrivate {
                    Button(tr("保存标签组")) { store.saveTabCollection(collection.id, in: window) }
                }
                Button(tr("取消标签分组")) { store.ungroupTabs(Set(collection.members), in: window) }
                Button(tr("关闭组内标签")) { store.clearTabs(in: window, matching: Set(collection.members)) }
            }
    }
}

struct TabCollectionEditor: View {
    @State var collection: TabCollection
    let save: (TabCollection) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(tr("编辑标签组…")).font(.headline)
            TextField(tr("标签组名称"), text: $collection.appearance.title).focused($focused)
            Picker(tr("标签组颜色"), selection: $collection.appearance.tint) {
                ForEach(TabCollection.Tint.allCases) { tint in
                    Text(tr(tint.label)).tag(tint)
                }
            }
            HStack {
                Spacer()
                Button(tr("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr("保存")) { save(collection); dismiss() }.keyboardShortcut(.defaultAction)
                    .disabled(collection.appearance.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(20).frame(width: 340).onAppear { focused = true }
    }
}
