import SwiftUI

struct SavedBrowsingPanel: View {
    let shelf: BrowserShelf
    @ObservedObject var store: BrowserStore
    @ObservedObject var window: BrowserWindowState
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var unreadOnly = true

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
                    List(store.savedSplits) { item in
                        HStack {
                            Button(item.title) { store.openSavedSplit(item, in: window); dismiss() }.buttonStyle(.plain)
                            Spacer()
                            iconButton("minus.circle", "移除") { store.removeSavedSplit(item.id) }
                        }
                    }.frame(minHeight: 180)
                }
                closeButton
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

    private var closeButton: some View {
        HStack { Spacer(); Button(tr("关闭")) { dismiss() }.keyboardShortcut(.cancelAction) }
    }

    private func saveSplit() {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        store.saveSplit(in: window, title: name)
        dismiss()
    }
}
