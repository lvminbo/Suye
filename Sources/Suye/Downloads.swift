import SwiftUI

struct DownloadFlight: Identifiable {
    static let duration = 0.95
    let id = UUID()
    let origin: CGPoint
    let startedAt = Date()

    func position(at t: Double, target: CGPoint, in size: CGSize) -> CGPoint {
        let dx = target.x - origin.x, dy = target.y - origin.y
        let distance = hypot(dx, dy)
        guard distance > 0 else { return target }
        let bend = min(200, max(28, distance * 0.38))
        let normal = CGVector(dx: dy / distance, dy: -dx / distance)
        let center = CGPoint(x: (origin.x + target.x) / 2, y: (origin.y + target.y) / 2)
        let towardCenter = normal.dx * (size.width / 2 - center.x) + normal.dy * (size.height / 2 - center.y)
        let offset = towardCenter < 0 ? -bend : bend
        let first = CGPoint(x: origin.x + dx * 0.08 + normal.dx * offset,
                            y: origin.y + dy * 0.08 + normal.dy * offset)
        let second = CGPoint(x: target.x - dx * 0.44 + normal.dx * offset,
                             y: target.y - dy * 0.44 + normal.dy * offset)
        let u = 1 - t
        return CGPoint(x: u * u * u * origin.x + 3 * u * u * t * first.x + 3 * u * t * t * second.x + t * t * t * target.x,
                       y: u * u * u * origin.y + 3 * u * u * t * first.y + 3 * u * t * t * second.y + t * t * t * target.y)
    }
}

struct DownloadActivity: Equatable {
    let count: Int
    let fraction: Double?

    init(_ downloads: [BrowserDownload]) {
        let running = downloads.filter { $0.status == .running && (!$0.path.isEmpty || $0.received > 0) }
        count = running.count
        if !running.isEmpty, running.allSatisfy({ $0.total > 0 }) {
            let bytes = running.reduce(0.0) { $0 + Double($1.total) }
            let received = running.reduce(0.0) { $0 + Double(min(max(0, $1.received), $1.total)) }
            fraction = received / bytes
        } else {
            fraction = nil
        }
    }

    var summary: String {
        let label = String(format: tr("正在下载 %lld 个文件"), Int64(count))
        return fraction.map { label + " · " + $0.formatted(.percent.precision(.fractionLength(0))) } ?? label
    }
}

struct DownloadUpdateKey: Hashable {
    let id: UInt32
    let start: Int64?
    let url: String
}

extension BrowserStore {
    var downloadActivity: DownloadActivity { DownloadActivity(downloads) }

    func updateDownload(_ data: [String: Any], existingID: UUID? = nil) {
        guard let number = data["id"] as? NSNumber, let url = data["url"] as? String,
              let status = (data["status"] as? String).flatMap(DownloadStatus.init(rawValue:)) else { return }
        let engineID = number.uint32Value
        let engineStart = (data["startMilliseconds"] as? NSNumber).map(\.int64Value).flatMap { $0 > 0 ? $0 : nil }
        guard !removedDownloadKeys.contains(DownloadUpdateKey(id: engineID, start: engineStart, url: url)) else { return }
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
            let date = engineStart.map { Date(timeIntervalSince1970: Double($0) / 1000) } ?? Date()
            downloads.append(BrowserDownload(engineID: engineID, engineStartMilliseconds: engineStart, url: url, name: name, date: date))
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
        let completed = previous.status != .complete && status == .complete
        if completed { item.opened = false }
        if !item.isTransferring, pendingDownloadRemovals[item.id] != nil {
            discardDownload(item, at: index)
            return
        }
        downloads[index] = item
        let started = previous.path.isEmpty && !item.path.isEmpty && (status == .running || status == .complete)
        if started || completed {
            let id = (data["window"] as? String).flatMap(UUID.init(uuidString:))
            let keyID = NSApp?.keyWindow?.identifier.flatMap { UUID(uuidString: $0.rawValue) }
            let available = windows.filter { !$0.closing }
            let target = available.first { $0.id == id } ?? available.first { $0.id == keyID } ?? available.first
            if let target {
                target.hasUnseenDownloads = !target.showDownloads
                if started {
                    let point = (data["clickPoint"] as? NSValue)?.pointValue
                    animateDownload(in: target, from: target.id == id ? point : nil)
                }
            }
        }
        if completed && !item.path.isEmpty && !completedDownloads.contains(item.path) {
            completedDownloads.append(item.path)
        }
        if isNew || previous.path != item.path || previous.status != status || previous.resumable != item.resumable {
            scheduleSave()
        }
    }

    private func animateDownload(in window: BrowserWindowState, from point: CGPoint?) {
        guard let point, point.x.isFinite, point.y.isFinite,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            window.downloadPulse &+= 1
            return
        }
        let flight = DownloadFlight(origin: point)
        window.downloadFlights = Array(window.downloadFlights.suffix(4)) + [flight]
        DispatchQueue.main.asyncAfter(deadline: .now() + DownloadFlight.duration) { [weak window] in
            guard let window, window.downloadFlights.contains(where: { $0.id == flight.id }) else { return }
            window.downloadFlights.removeAll { $0.id == flight.id }
            window.downloadPulse &+= 1
        }
    }

    enum DownloadAction: String {
        case pause, resume, cancel, status
    }

    func removeDownload(_ id: UUID, in window: BrowserWindowState) {
        guard !isQuitting, !window.closing, !pendingDownloadActions.contains(id), pendingDownloadRemovals[id] == nil,
              let index = downloads.firstIndex(where: { $0.id == id }) else { return }
        let item = downloads[index]
        if item.isTransferring {
            controlDownload(item, action: .cancel, in: window, removeAfterCancel: true)
        } else {
            discardDownload(item, at: index)
        }
    }

    private func discardDownload(_ item: BrowserDownload, at index: Int) {
        // Chromium can still deliver an update after the row has been removed.
        if let engineID = item.engineID {
            removedDownloadKeys.insert(DownloadUpdateKey(id: engineID, start: item.engineStartMilliseconds, url: item.url))
        } else if let identity = item.restartResumeIdentity {
            removedDownloadKeys.insert(DownloadUpdateKey(id: identity.id, start: identity.started, url: item.url))
        }
        pendingDownloadRemovals.removeValue(forKey: item.id)
        downloadPolls.removeValue(forKey: item.id)?.cancel()
        downloads.remove(at: index)
        scheduleSave()
    }

    func controlDownload(_ item: BrowserDownload, action: DownloadAction, in window: BrowserWindowState,
                         removeAfterCancel: Bool = false) {
        guard let current = downloads.first(where: { $0.id == item.id }), current.status == item.status,
              !pendingDownloadActions.contains(item.id), pendingDownloadRemovals[item.id] == nil else { return }
        guard let identity = current.liveIdentity ?? (action == .resume && !isPrivate ? current.restartResumeIdentity : nil) else {
            window.showTransientNotice(tr("下载操作未完成，请重试"))
            return
        }
        let engineID = identity.id, start = identity.started
        let session = privateSession?.identifier
        if removeAfterCancel {
            let request = UUID()
            pendingDownloadRemovals[item.id] = request
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self, weak window] in
                guard let self, self.pendingDownloadRemovals[item.id] == request else { return }
                self.pendingDownloadRemovals.removeValue(forKey: item.id)
                guard !self.isQuitting else { return }
                window?.showTransientNotice(tr("下载操作未完成，请重试"))
            }
        }
        switch action {
        case .pause:
            if PBEngine.pauseDownload(engineID, start: start, session: session) { return }
        case .cancel:
            if PBEngine.cancelDownload(engineID, start: start, session: session) { return }
        case .resume:
            if isPrivate || current.status == .paused {
                if PBEngine.resumeDownload(engineID, start: start, session: session) { return }
            }
        case .status: return
        }
        guard !isPrivate else {
            pendingDownloadRemovals.removeValue(forKey: item.id)
            window.showTransientNotice(tr("下载操作未完成，请重试"))
            return
        }
        pendingDownloadActions.insert(item.id)
        requestDownload(current, action: action) { [weak self, weak window] result in
            guard let self else { return }
            self.pendingDownloadActions.remove(item.id)
            guard !self.isQuitting, self.downloads.contains(where: { $0.id == item.id }) else { return }
            guard let result else {
                self.pendingDownloadRemovals.removeValue(forKey: item.id)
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
            if self.downloads.first(where: { $0.id == item.id })?.status == item.status {
                self.pendingDownloadRemovals.removeValue(forKey: item.id)
                window?.showTransientNotice(tr("下载操作未完成，请重试"))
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
    func downloadOpenDestination(for item: BrowserDownload) -> DownloadOpenDestination {
        let type = URL(fileURLWithPath: item.path).pathExtension.lowercased()
        let destination = preferences.values.downloadOpenRules?[type] ?? .system
        if destination == .browser && !DownloadOpenDestination.browserFormats.contains(type) { return .system }
        return destination
    }

    func openCompletedDownload(_ id: UUID, in window: BrowserWindowState, revealInFinder: Bool = false) {
        guard !isQuitting, !window.closing, let index = downloads.firstIndex(where: { $0.id == id }),
              downloads[index].status == .complete, downloads[index].path.hasPrefix("/") else { return }
        let item = downloads[index]
        let url = URL(fileURLWithPath: item.path)
        guard FileManager.default.fileExists(atPath: url.path) else {
            window.showTransientNotice(tr("下载文件已移动或删除"))
            return
        }
        switch revealInFinder ? .finder : downloadOpenDestination(for: item) {
        case .finder:
            NSWorkspace.shared.activateFileViewerSelecting([url])
            return
        case .browser:
            newTab(url: url.absoluteString, in: window)
        case .system:
            guard NSWorkspace.shared.open(url) else {
                window.showTransientNotice(tr("无法打开下载文件"))
                return
            }
        }
        if item.opened != true {
            downloads[index].opened = true
            scheduleSave()
        }
        window.showDownloads = false
    }
}

struct DownloadsPanel: View {
    @EnvironmentObject private var preferences: Preferences
    @ObservedObject var store: BrowserStore
    @ObservedObject var window: BrowserWindowState
    @State private var filter = ""
    private var matchingDownloads: [BrowserDownload] {
        let query = LibrarySearchQuery(filter)
        return store.downloads.reversed().filter { item in
            filter.isEmpty || query.matches(item.name + " " + (URL(string: item.url)?.host ?? ""))
        }
    }
    private var locale: Locale { Locale(identifier: preferences.values.language) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("下载")).font(.headline)
            if store.downloads.isEmpty {
                Text(tr("暂无下载记录")).foregroundStyle(.secondary)
            } else {
                TextField(tr("搜索文件名或来源网站"), text: $filter)
                    .textFieldStyle(.roundedBorder)
                let items = matchingDownloads
                if items.isEmpty {
                    Text(tr("没有匹配的下载")).foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            ForEach(items) { row($0) }
                        }
                    }
                    .frame(maxHeight: 340)
                }
            }
        }
        .padding(16).frame(width: 360)
        .environment(\.locale, locale)
    }

    private func row(_ item: BrowserDownload) -> some View {
        let openStatus = item.opened.map { tr($0 ? "下载文件已打开" : "下载文件尚未打开") }
        let opened = item.opened == true
        return HStack(alignment: .top, spacing: 8) {
            ZStack {
                if item.isUnopened {
                    Circle().fill(Color(nsColor: .systemBlue))
                } else if opened {
                    Circle().strokeBorder(.secondary, lineWidth: 1)
                }
            }
            .frame(width: 6, height: 6)
            .frame(height: 24)
            .help(openStatus ?? "")
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text(item.name)
                        .fontWeight(item.isUnopened ? .semibold : .regular)
                        .foregroundStyle(opened ? .secondary : .primary)
                        .lineLimit(1).truncationMode(.middle)
                        .help(item.name)
                        .accessibilityValue(openStatus ?? "")
                    Spacer(minLength: 4)
                    actions(item)
                    downloadButton("minus.circle", title: tr(item.isTransferring ? "取消并移除下载" : "移除下载记录")) {
                        store.removeDownload(item.id, in: window)
                    }
                    .foregroundStyle(.secondary)
                    .disabled(store.pendingDownloadActions.contains(item.id) || store.pendingDownloadRemovals[item.id] != nil)
                }.frame(minHeight: 24)
                if item.status == .running || item.status == .paused {
                    if item.total > 0 {
                        ProgressView(value: Double(item.received), total: Double(max(item.total, item.received)))
                    } else if item.status == .running {
                        ProgressView().controlSize(.small)
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(detail(item)).textSelection(.enabled)
                    Text("·").accessibilityHidden(true)
                    Text(item.date, format: .dateTime.year().month(.twoDigits).day(.twoDigits).hour().minute())
                        .fixedSize()
                        .accessibilityLabel(tr("下载开始时间"))
                        .accessibilityValue(Text(item.date, format: .dateTime.year().month().day().hour().minute()))
                }.font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func actions(_ item: BrowserDownload) -> some View {
        switch item.status {
        case .complete:
            let destination = store.downloadOpenDestination(for: item)
            if destination != .finder {
                downloadButton("arrow.up.right.square", title: tr(destination == .browser ? "在 Suye 中打开" : "打开文件")) {
                    store.openCompletedDownload(item.id, in: window)
                }.disabled(item.path.isEmpty)
            }
            downloadButton("folder", title: tr("在访达中显示")) {
                store.openCompletedDownload(item.id, in: window, revealInFinder: true)
            }.disabled(item.path.isEmpty)
        case .running:
            control(tr("暂停"), item: item, action: .pause)
            control(tr("取消"), item: item, action: .cancel)
        case .paused:
            control(tr("继续下载"), item: item, action: .resume)
            control(tr("取消"), item: item, action: .cancel)
        case .failed where item.resumable == true || item.restartResumeIdentity != nil:
            control(tr("继续下载"), item: item, action: .resume)
        case .failed, .cancelled:
            Button(tr("重试")) { store.retryDownload(item.id, in: window) }
        }
    }

    private func downloadButton(_ symbol: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13))
                .frame(width: 26, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(title)
        .accessibilityLabel(title)
    }
    private func control(_ title: String, item: BrowserDownload, action: BrowserStore.DownloadAction) -> some View {
        Button(title) { store.controlDownload(item, action: action, in: window) }
            .disabled(store.pendingDownloadActions.contains(item.id) || store.pendingDownloadRemovals[item.id] != nil)
    }

    private func detail(_ item: BrowserDownload) -> String {
        let format = ByteCountFormatStyle(style: .file).locale(locale)
        let received = item.received.formatted(format)
        let progress = item.total > 0 ? received + " / " + item.total.formatted(format) : received
        switch item.status {
        case .complete:
            let size = (item.received > 0 ? item.received : item.total).formatted(format)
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
