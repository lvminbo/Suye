import SwiftUI

struct BrowserMediaPanel: View {
    private struct Media: Identifiable {
        let tab: BrowserTab
        let web: PBWebView
        let address: String
        let playing: Bool
        var id: UUID { tab.id }
        var isCurrent: Bool { tab.web === web && tab.url == address }
    }

    let store: BrowserStore
    @Environment(\.dismiss) private var dismiss
    @State private var items: [Media] = []
    @State private var loading = true
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(tr("媒体控制…")).font(.headline)
            if loading {
                ProgressView().controlSize(.small)
            } else if items.isEmpty {
                Text(tr("没有可控制的标签媒体")).foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(spacing: 12) {
                        ForEach(items) { item in
                            HStack {
                                Button {
                                    dismiss()
                                    DispatchQueue.main.async { store.selectTab(item.id, resetResidentOnOpen: false) }
                                } label: {
                                    VStack(alignment: .leading) {
                                        Text(item.tab.displayTitle).lineLimit(1)
                                        Text(item.tab.domain).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                }.buttonStyle(.plain)
                                Spacer()
                                let action = item.playing ? "暂停媒体" : "播放媒体"
                                Button {
                                    guard item.isCurrent else { return }
                                    item.web.togglePageMediaPlayback { changed in
                                        message = changed ? nil : tr("此网页没有可控制的媒体")
                                    }
                                } label: {
                                    Image(systemName: item.playing ? "pause.fill" : "play.fill")
                                }.help(tr(action)).accessibilityLabel(tr(action))
                                Button {
                                    guard item.isCurrent else { return }
                                    item.web.toggleVideoPictureInPicture { changed in
                                        message = changed ? nil : tr("此网页的视频无法进入画中画")
                                    }
                                } label: {
                                    Image(systemName: "pip")
                                }.help(tr("切换视频画中画")).accessibilityLabel(tr("切换视频画中画"))
                            }
                        }
                    }
                }.frame(maxHeight: 280)
            }
            if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
            HStack {
                Spacer()
                Button(tr("关闭")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(20).frame(width: 420)
            .task {
                while !Task.isCancelled {
                    await refresh()
                    try? await Task.sleep(for: .seconds(2))
                }
            }
    }

    @MainActor private func refresh() async {
        let tabs = store.windows.filter { !$0.closing }.flatMap(\.ids).compactMap { store.tabs[$0] }
        var next: [Media] = []
        for tab in tabs {
            if Task.isCancelled { return }
            guard let web = tab.web, !web.isLoading, AddressCopyText.isWebLink(tab.url) else { continue }
            let url = tab.url
            let (available, playing) = await withCheckedContinuation { continuation in
                web.readPageMedia { continuation.resume(returning: ($0, $1)) }
            }
            if available, tab.web === web, tab.url == url, store.owner(of: tab.id) != nil {
                next.append(Media(tab: tab, web: web, address: url, playing: playing))
            }
        }
        if !Task.isCancelled {
            items = next.sorted { $0.playing && !$1.playing }
            loading = false
        }
    }
}
