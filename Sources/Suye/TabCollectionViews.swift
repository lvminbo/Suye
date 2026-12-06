import SwiftUI

enum SidebarTabRow: Identifiable {
    enum ID: Hashable {
        case collection(UUID)
        case page(UUID?)
    }
    case collection(TabCollection)
    case page(PageLayout)

    var id: ID {
        switch self {
        case .collection(let group): return .collection(group.id)
        case .page(let layout): return .page(layout.ids.first)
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
                .background(collection.appearance.tint.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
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
