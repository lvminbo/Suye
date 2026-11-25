import SwiftUI

extension BrowserStore {
    func updateDownload(_ data: [String: Any]) {
        guard let number = data["id"] as? NSNumber, let url = data["url"] as? String else { return }
        let engineID = number.uint32Value
        let path = data["path"] as? String ?? ""
        let suggested = data["name"] as? String ?? ""
        let name = !path.isEmpty ? URL(fileURLWithPath: path).lastPathComponent
            : !suggested.isEmpty ? suggested : URL(string: url)?.lastPathComponent ?? tr("下载")
        let index: Int
        if let existing = downloads.firstIndex(where: { $0.engineID == engineID }) { index = existing }
        else {
            downloads.append(BrowserDownload(engineID: engineID, url: url, name: name.isEmpty ? tr("下载") : name))
            index = downloads.count - 1
        }
        let previous = downloads[index]
        if !path.isEmpty { downloads[index].path = path }
        if !name.isEmpty { downloads[index].name = name }
        downloads[index].received = (data["received"] as? NSNumber)?.int64Value ?? 0
        downloads[index].total = (data["total"] as? NSNumber)?.int64Value ?? 0
        downloads[index].status = DownloadStatus(rawValue: data["status"] as? String ?? "") ?? .running
        downloads[index].failure = data["failure"] as? String
        let item = downloads[index]
        let started = previous.path.isEmpty && !item.path.isEmpty && (item.status == .running || item.status == .complete)
        let completed = previous.status != .complete && item.status == .complete
        if started || completed {
            let id = (data["window"] as? String).flatMap(UUID.init(uuidString:))
            let keyID = NSApp?.keyWindow?.identifier.flatMap { UUID(uuidString: $0.rawValue) }
            let available = windows.filter { !$0.closing }
            let target = available.first { $0.id == id } ?? available.first { $0.id == keyID } ?? available.first
            if let target {
                if started { target.downloadPulse &+= 1 }
                target.hasUnseenDownloads = !target.showDownloads
            }
        }
        if downloads[index].status == .complete, !downloads[index].path.isEmpty, !completedDownloads.contains(downloads[index].path) {
            completedDownloads.append(downloads[index].path)
        }
        scheduleSave()
    }
    func cancelDownload(_ id: UUID) {
        guard let item = downloads.first(where: { $0.id == id }), item.status == .running, let engineID = item.engineID else { return }
        PBEngine.cancelDownload(engineID)
    }
    func retryDownload(_ id: UUID, in window: BrowserWindowState) {
        guard let item = downloads.first(where: { $0.id == id }), [.failed, .cancelled].contains(item.status),
              let url = URL(string: item.url), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return }
        let tab = focusedTab(in: window) ?? { newTab(url: "about:blank", in: window); return focusedTab(in: window)! }()
        tab.ensureWeb().downloadURL(item.url)
    }
}

struct DownloadsPanel: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var window: BrowserWindowState
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("下载")).font(.headline)
            if store.downloads.isEmpty { Text(tr("暂无下载记录")).foregroundStyle(.secondary) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(store.downloads.reversed()) { item in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(item.name).lineLimit(1)
                                Spacer()
                                if item.status == .running {
                                    Button(tr("取消")) { store.cancelDownload(item.id) }
                                } else if item.status == .complete {
                                    Button(tr("在访达中显示")) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)]) }.disabled(item.path.isEmpty)
                                } else {
                                    Button(tr("重试")) { store.retryDownload(item.id, in: window) }
                                }
                            }
                            if item.status == .running {
                                if item.total > 0 { ProgressView(value: Double(item.received), total: Double(max(item.total, item.received))) }
                                else { ProgressView().controlSize(.small) }
                            }
                            Text(detail(item)).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }
                }
            }.frame(maxHeight: 340)
        }.padding(20).frame(width: 360)
    }
    private func detail(_ item: BrowserDownload) -> String {
        switch item.status {
        case .complete: return tr("下载完成")
        case .cancelled: return tr("已取消")
        case .failed: return tr(item.failure ?? "下载失败")
        case .running:
            let received = ByteCountFormatter.string(fromByteCount: item.received, countStyle: .file)
            return item.total > 0 ? received + " / " + ByteCountFormatter.string(fromByteCount: item.total, countStyle: .file) : received
        }
    }
}
