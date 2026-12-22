import SwiftUI

struct SavedBrowsingPanel: View {
    let shelf: BrowserShelf
    @ObservedObject var store: BrowserStore
    @ObservedObject var window: BrowserWindowState
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var unreadOnly = true
    @State private var editing: UUID?
    @State private var replacing: SavedSplit?
    @State private var removed: (item: SavedSplit, index: Int)?
    @State private var openProblem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch shelf {
            case .saveSplit:
                Text(tr("保存当前分屏…")).font(.title2)
                TextField(tr("分屏名称"), text: $name)
                    .onSubmit(saveSplit)
                HStack {
                    Spacer()
                    Button(tr("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                    Button(tr("保存"), action: saveSplit).keyboardShortcut(.defaultAction)
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            case .savedSplits:
                Text(tr("已保存的分屏")).font(.title2)
                if store.savedSplits.isEmpty { Text(tr("还没有已保存的分屏")).foregroundStyle(.secondary) }
                else {
                    List(store.savedSplits) { item in savedRow(item) }.frame(height: 260)
                }
                if let openProblem { Text(tr(openProblem)).foregroundStyle(.secondary) }
                HStack {
                    if let removed {
                        Button(tr("撤销移除")) {
                            store.restoreSavedSplit(removed.item, at: removed.index)
                            self.removed = nil
                        }
                    }
                    closeButton
                }.confirmationDialog(tr("用当前分屏更新此组合？"), isPresented: Binding(
                    get: { replacing != nil }, set: { if !$0 { replacing = nil } }
                ), titleVisibility: .visible, presenting: replacing) { item in
                    Button(tr("更新") + " “" + item.title + "”") { store.saveSplit(in: window, title: item.title, replacing: item.id) }
                    Button(tr("取消"), role: .cancel) {}
                }
            case .readingList:
                HStack {
                    Text(tr("稍后阅读")).font(.title2)
                    Spacer()
                    Toggle(tr("仅显示未读"), isOn: $unreadOnly).toggleStyle(.checkbox)
                }
                let items = store.readingList.filter { !unreadOnly || !$0.read }
                if items.isEmpty { Text(tr("阅读列表为空")).foregroundStyle(.secondary) }
                else {
                    List(items) { item in
                        HStack {
                            WebsiteIcon(url: item.url, size: 16, cacheOnly: true)
                            Button(item.title) {
                                guard AddressCopyText.isWebLink(item.url) else { return }
                                store.markReadingItem(item.id, read: true)
                                store.newTab(url: item.url, in: window)
                                dismiss()
                            }.buttonStyle(.plain)
                            Spacer()
                            iconButton(item.read ? "envelope" : "envelope.open", item.read ? "标记为未读" : "标记为已读") {
                                store.markReadingItem(item.id, read: !item.read)
                            }
                            iconButton("minus.circle", "移除") { store.removeReadingItem(item.id) }
                        }.help(item.url)
                    }.frame(minHeight: 220)
                }
                closeButton
            case .feeds:
                FeedSubscriptionsPanel(store: store) { url in
                    store.newTab(url: url, in: window)
                    dismiss()
                }
                closeButton
            }
        }.padding(22).frame(width: 520)
    }

    private func savedRow(_ item: SavedSplit) -> some View {
        HStack(spacing: 12) {
            SplitThumbnail(item: item)
            if editing == item.id {
                TextField(tr("分屏名称"), text: $name).onSubmit { finishRename(item) }
                iconButton("checkmark", "保存") { finishRename(item) }
                iconButton("xmark", "取消") { editing = nil }
            } else {
                Button {
                    switch store.openSavedSplit(item, in: window) {
                    case .opened: dismiss()
                    case .tooSmall: openProblem = "请放大窗口后再分屏"
                    default: openProblem = "当前无法分屏，请稍后再试"
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title).font(.headline).lineLimit(1)
                        HStack(spacing: 5) {
                            ForEach(item.layout.ids, id: \.self) { id in
                                if let url = item.addresses[id] { WebsiteIcon(url: url, size: 13, cacheOnly: true) }
                            }
                            Text(item.layout.ids.compactMap { item.addresses[$0].flatMap { URL(string: $0)?.host } }
                                .joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).help(item.layout.ids.compactMap { item.addresses[$0] }.joined(separator: "\n"))
                Menu {
                    Button(tr("重命名")) { name = item.title; editing = item.id }
                    Button(tr("用当前分屏更新…")) { replacing = item }
                        .disabled(!store.commandAvailable(.saveSplit, in: window))
                    Divider()
                    Button(tr("移除"), role: .destructive) {
                        removed = (item, store.savedSplits.firstIndex { $0.id == item.id } ?? 0)
                        store.removeSavedSplit(item.id)
                    }
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help(tr("分屏操作"))
            }
        }.padding(.vertical, 5)
    }
    private func finishRename(_ item: SavedSplit) {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        store.renameSavedSplit(item.id, to: name)
        editing = nil
    }
    private var closeButton: some View {
        HStack { Spacer(); Button(tr("关闭")) { dismiss() }.keyboardShortcut(.cancelAction) }
    }

    private func saveSplit() {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        store.saveSplit(in: window, title: name)
        dismiss()
    }
}

private struct SplitThumbnail: View {
    let item: SavedSplit
    var body: some View {
        Canvas { context, size in
            func draw(_ layout: PageLayout, _ rect: CGRect) {
                switch layout {
                case .page(let id):
                    let path = Path(roundedRect: rect.insetBy(dx: 1, dy: 1), cornerRadius: 2)
                    context.fill(path, with: .color(id == item.active ? Color.accentColor : Color.secondary.opacity(0.4)))
                case .split(let vertical, let first, let second):
                    let fraction = min(0.85, max(0.15, item.fractions[layout.storageKey] ?? 0.5))
                    let parts = rect.divided(atDistance: fraction * (vertical ? rect.height : rect.width),
                                             from: vertical ? .minYEdge : .minXEdge)
                    draw(first, parts.slice)
                    draw(second, parts.remainder)
                }
            }
            draw(item.layout, CGRect(origin: .zero, size: size))
        }.frame(width: 46, height: 30).accessibilityHidden(true)
    }
}
