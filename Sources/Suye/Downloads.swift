import SwiftUI

extension BrowserStore {
    func updateDownload(_ data: [String: Any], existingID: UUID? = nil) {
        guard let number = data["id"] as? NSNumber, let url = data["url"] as? String,
              let status = (data["status"] as? String).flatMap(DownloadStatus.init(rawValue:)) else { return }
        let engineID = number.uint32Value
        let engineStart = (data["startMilliseconds"] as? NSNumber).map(\.int64Value).flatMap { $0 > 0 ? $0 : nil }
        let path = data["path"] as? String ?? ""
        let suggested = data["name"] as? String ?? ""
        var pathName = path.isEmpty ? "" : URL(fileURLWithPath: path).lastPathComponent
        if status != .complete && pathName.hasSuffix(".crdownload") { pathName = String(pathName.dropLast(".crdownload".count)) }
        let index: Int
        let isNew: Bool
        if let existing = downloads.firstIndex(where: {
            guard $0.url == url else { return false }
            if $0.engineID == engineID && $0.engineStartMilliseconds == engineStart { return true }
            return $0.id == existingID && engineStart.map {
                DownloadEngineIdentity(id: engineID, started: $0)
            } == $0.restartResumeIdentity && engineStart != nil
        }) {
            guard existingID == nil || downloads[existing].id == existingID else { return }
            index = existing
            isNew = false
        } else {
            guard existingID == nil else { return }
            let fallback = URL(string: url)?.lastPathComponent ?? ""
            let name = [pathName, suggested, fallback].first { !$0.isEmpty } ?? tr("下载")
            downloads.append(BrowserDownload(engineID: engineID, engineStartMilliseconds: engineStart, url: url, name: name))
            index = downloads.count - 1
            isNew = true
        }
        let previous = downloads[index]
        guard previous.status != .complete || status == .complete,
              previous.status != .cancelled || status == .cancelled else { return }
        var item = previous
        item.engineID = engineID
        item.engineStartMilliseconds = engineStart
        item.restartResumeIdentity = nil
        if !path.isEmpty { item.path = path }
        if let name = [pathName, suggested].first(where: { !$0.isEmpty }) { item.name = name }
        if let received = data["received"] as? NSNumber { item.received = max(0, received.int64Value) }
        if let total = data["total"] as? NSNumber { item.total = max(0, total.int64Value) }
        item.status = status
        if let resumable = data["resumable"] as? Bool { item.resumable = resumable }
        item.failure = status == .failed ? (data["failure"] as? String ?? previous.failure) : nil
        downloads[index] = item
        let started = previous.path.isEmpty && !item.path.isEmpty && (status == .running || status == .complete)
        let completed = previous.status != .complete && status == .complete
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
        if completed && !item.path.isEmpty && !completedDownloads.contains(item.path) {
            completedDownloads.append(item.path)
        }
        if isNew || previous.path != item.path || previous.status != status || previous.resumable != item.resumable {
            scheduleSave()
        }
    }

    enum DownloadAction: String {
        case pause, resume, cancel, status
    }

    func controlDownload(_ item: BrowserDownload, action: DownloadAction, in window: BrowserWindowState) {
        guard let current = downloads.first(where: { $0.id == item.id }), current.status == item.status,
              !pendingDownloadActions.contains(item.id),
              let identity = current.liveIdentity ?? (action == .resume && !isPrivate ? current.restartResumeIdentity : nil) else { return }
        let engineID = identity.id, start = identity.started
        let session = privateSession?.identifier
        switch action {
        case .pause:
            if PBEngine.pauseDownload(engineID, start: start, session: session) { return }
        case .cancel:
            if PBEngine.cancelDownload(engineID, start: start, session: session) { return }
        case .resume:
            if isPrivate, PBEngine.resumeDownload(engineID, start: start, session: session) { return }
        case .status: return
        }
        guard !isPrivate else { return }
        pendingDownloadActions.insert(item.id)
        requestDownload(current, action: action) { [weak self, weak window] result in
            guard let self else { return }
            self.pendingDownloadActions.remove(item.id)
            guard !self.isQuitting else { return }
            guard let result else {
                window?.showTransientNotice(tr("下载操作未完成，请重试"))
                return
            }
            if let snapshot = result["item"] as? [String: Any] {
                self.updateDownload(snapshot, existingID: item.id)
            }
            let applied = result["applied"] as? Bool == true
            let running = self.downloads.first(where: { $0.id == item.id })?.status == .running
            if action == .resume && (applied || running) { self.pollResumedDownload(item.id) }
            if applied { return }
            if action == .resume, let index = self.downloads.firstIndex(where: { $0.id == item.id && $0.status == .failed }) {
                self.downloads[index].resumable = false
                self.downloads[index].restartResumeIdentity = nil
                self.downloads[index].failure = "无法从断点继续，可重新下载"
                self.scheduleSave()
            }
        }
    }

    private func requestDownload(_ item: BrowserDownload, action: DownloadAction, reply: @escaping ([String: Any]?) -> Void) {
        guard let identity = item.liveIdentity ?? (action == .resume ? item.restartResumeIdentity : nil) else { reply(nil); return }
        PBEngine.bookmarkRequest(["op": "download", "downloadID": identity.id, "url": item.url, "startMilliseconds": identity.started,
                                  "action": action.rawValue]) { response, _ in
            reply(response?["result"] as? [String: Any])
        }
    }

    private func pollResumedDownload(_ id: UUID) {
        downloadPolls[id]?.cancel()
        let task = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.downloadPolls[id] = nil
            guard !self.isQuitting, let item = self.downloads.first(where: { $0.id == id }),
                  item.status == .running || item.status == .failed else { return }
            self.requestDownload(item, action: .status) { [weak self] result in
                guard let self, !self.isQuitting, let snapshot = result?["item"] as? [String: Any] else { return }
                self.updateDownload(snapshot, existingID: id)
                if self.downloads.first(where: { $0.id == id })?.status == .running { self.pollResumedDownload(id) }
            }
        }
        downloadPolls[id] = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: task)
    }

    func retryDownload(_ id: UUID, in window: BrowserWindowState) {
        guard let item = downloads.first(where: { $0.id == id }), [.failed, .cancelled].contains(item.status),
              let url = URL(string: item.url), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return }
        let tab = focusedTab(in: window) ?? { newTab(url: "about:blank", in: window); return focusedTab(in: window)! }()
        tab.ensureWeb().downloadURL(item.url)
    }
    func openCompletedDownload(_ item: BrowserDownload, in window: BrowserWindowState) {
        guard item.status == .complete, item.path.hasPrefix("/") else { return }
        let url = URL(fileURLWithPath: item.path)
        guard FileManager.default.fileExists(atPath: url.path) else {
            window.showTransientNotice(tr("下载文件已移动或删除"))
            return
        }
        let type = url.pathExtension.lowercased()
        switch preferences.values.downloadOpenRules?[type] ?? .system {
        case .finder: NSWorkspace.shared.activateFileViewerSelecting([url])
        case .browser where DownloadOpenDestination.browserFormats.contains(type): newTab(url: url.absoluteString, in: window)
        case .system, .browser: NSWorkspace.shared.open(url)
        }
        window.showDownloads = false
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
                                if item.status == .complete {
                                    Button(tr("打开文件")) { store.openCompletedDownload(item, in: window) }.disabled(item.path.isEmpty)
                                    Button {
                                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
                                    } label: {
                                        Image(systemName: "folder").frame(width: 24, height: 22)
                                    }
                                    .help(tr("在访达中显示"))
                                    .accessibilityLabel(tr("在访达中显示"))
                                    .disabled(item.path.isEmpty)
                                } else if item.status == .running {
                                    control(tr("暂停"), item: item, action: .pause).disabled(item.path.isEmpty)
                                    control(tr("取消"), item: item, action: .cancel)
                                } else if item.status == .paused {
                                    control(tr("继续下载"), item: item, action: .resume)
                                    control(tr("取消"), item: item, action: .cancel)
                                } else if (item.resumable == true || item.restartResumeIdentity != nil) && item.status == .failed {
                                    control(tr("继续下载"), item: item, action: .resume)
                                } else {
                                    Button(tr("重试")) { store.retryDownload(item.id, in: window) }
                                }
                            }
                            if item.status == .running || item.status == .paused {
                                if item.total > 0 { ProgressView(value: Double(item.received), total: Double(max(item.total, item.received))) }
                                else if item.status == .running { ProgressView().controlSize(.small) }
                            }
                            Text(detail(item)).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }
                }
            }.frame(maxHeight: 340)
        }.padding(20).frame(width: 360)
    }
    private func control(_ title: String, item: BrowserDownload, action: BrowserStore.DownloadAction) -> some View {
        Button(title) { store.controlDownload(item, action: action, in: window) }
            .disabled(store.pendingDownloadActions.contains(item.id))
    }

    private func detail(_ item: BrowserDownload) -> String {
        let received = ByteCountFormatter.string(fromByteCount: item.received, countStyle: .file)
        let progress = item.total > 0 ? received + " / " + ByteCountFormatter.string(fromByteCount: item.total, countStyle: .file) : received
        switch item.status {
        case .complete:
            let size = ByteCountFormatter.string(fromByteCount: item.received > 0 ? item.received : item.total, countStyle: .file)
            return tr("下载完成") + " · " + size
        case .cancelled: return tr("已取消")
        case .failed:
            let description = tr(item.failure ?? "下载失败")
            return item.received > 0 ? description + " · " + progress : description
        case .paused: return tr("已暂停") + " · " + progress
        case .running: return progress
        }
    }
}
