import Sparkle
import SwiftUI
import os

private struct UpdatePresentation {
    let title: String
    var detail: String?
    var notes: String?
    var busy = false
    var cancel: (() -> Void)?
    var actionTitle: String?
    var action: (() -> Void)?
}

@MainActor
final class ApplicationUpdates: NSObject, ObservableObject, SPUUserDriver, SPUUpdaterDelegate, NSWindowDelegate {
    @Published private(set) var available = false
    @Published private(set) var canCheck = false
    @Published private var presentation: UpdatePresentation?
    @Published private var progress: Double?
    private var updater: SPUUpdater?
    private var checkObservation: NSKeyValueObservation?
    private var window: NSWindow?
    private var receivedBytes: Double = 0
    private var expectedBytes: Double = 0
    private var retryQuit: (() -> Void)?
    private var pendingOnQuit = false
    private let logger = Logger(subsystem: "app.pace.browser", category: "Updates")
    private let automaticChecksKey = "SUEnableAutomaticChecks"
    private let automaticInstallsKey = "SUAutomaticallyUpdate"

    var automaticallyChecks: Bool {
        get { updater?.automaticallyChecksForUpdates ?? (UserDefaults.standard.object(forKey: automaticChecksKey) as? Bool ?? true) }
        set {
            objectWillChange.send()
            if let updater { updater.automaticallyChecksForUpdates = newValue }
            else { UserDefaults.standard.set(newValue, forKey: automaticChecksKey) }
        }
    }

    var automaticallyInstalls: Bool {
        get { updater?.automaticallyDownloadsUpdates ?? UserDefaults.standard.bool(forKey: automaticInstallsKey) }
        set {
            objectWillChange.send()
            if let updater { updater.automaticallyDownloadsUpdates = newValue }
            else { UserDefaults.standard.set(newValue, forKey: automaticInstallsKey) }
        }
    }

    var backupSettings: SoftwareUpdateSettings {
        SoftwareUpdateSettings(automaticallyChecks: automaticallyChecks, automaticallyInstalls: automaticallyInstalls)
    }

    func restoreSettings(_ settings: SoftwareUpdateSettings) {
        automaticallyChecks = settings.automaticallyChecks
        automaticallyInstalls = settings.automaticallyInstalls
    }

    func start() {
        guard updater == nil,
              Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil,
              Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") != nil else { return }
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: self)
        do {
            try updater.start()
        } catch {
            logger.error("Could not start the updater: \(error.localizedDescription, privacy: .public)")
            return
        }
        self.updater = updater
        available = true
        canCheck = updater.canCheckForUpdates
        checkObservation = updater.observe(\.canCheckForUpdates) { [weak self] _, _ in
            DispatchQueue.main.async { self?.canCheck = self?.updater?.canCheckForUpdates ?? false }
        }
        if updater.automaticallyChecksForUpdates { updater.checkForUpdatesInBackground() }
    }

    func check() { updater?.checkForUpdates() }

    func presentPendingUpdateForRestart() -> Bool {
        guard pendingOnQuit || retryQuit != nil else { return false }
        check()
        return true
    }

    func languageDidChange() {
        window?.title = tr("Suye 更新")
        objectWillChange.send()
    }

    func quitWasCancelled() {
        guard let retryQuit else { return }
        show(UpdatePresentation(title: "更新已就绪", detail: "退出已取消。保存网页上的工作后，可以再次安装。",
                                actionTitle: "安装并重启", action: retryQuit))
    }

    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        // Defaults are in Info.plist and are editable in Suye's settings.
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: automaticallyChecks, sendSystemProfile: false))
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        show(UpdatePresentation(title: "正在检查更新…", busy: true, cancel: cancellation))
    }

    func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        let version = String(format: tr("Suye %@（构建 %@）"), item.displayVersionString, item.versionString)
        let length = item.contentLength
        let size = length > 0 ? ByteCountFormatter.string(fromByteCount: Int64(clamping: length), countStyle: .file) : nil
        let notes = item.itemDescriptionFormat == "plain-text" ? item.itemDescription : nil
        let detail = [version, size].compactMap { $0 }.joined(separator: " · ")
        let ready = state.stage == .installing
        if item.isInformationOnlyUpdate {
            let url = item.infoURL.flatMap { $0.scheme == "https" ? $0 : nil }
            show(UpdatePresentation(title: "有新版 Suye", detail: detail, notes: notes, cancel: { reply(.dismiss) },
                                    actionTitle: url.map { _ in "查看更新说明" }, action: url.map { url in
                { NSWorkspace.shared.open(url); reply(.dismiss) }
            }))
        } else {
            show(UpdatePresentation(title: ready ? "更新已就绪" : "有新版 Suye", detail: detail, notes: notes,
                                    cancel: { reply(.dismiss) }, actionTitle: ready ? "安装并重启" : "下载更新",
                                    action: { reply(.install) }))
        }
    }

    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
        let latest = (error as NSError).userInfo[SPULatestAppcastItemFoundKey] as? SUAppcastItem
        if let minimum = latest?.minimumSystemVersion, latest?.minimumOperatingSystemVersionIsOK == false {
            let detail = String(format: tr("新版需要 macOS %@ 或更高版本。"), minimum)
            showMessage("当前系统无法安装新版", detail: detail, acknowledgement: acknowledgement)
        } else {
            showMessage("Suye 已是最新版本", detail: SuyeVersion.display, acknowledgement: acknowledgement)
        }
    }

    // Suye displays signed plain-text release notes embedded in its appcast.
    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {}

    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        let failure = error as NSError
        let causes = sequence(first: failure, next: { $0.userInfo[NSUnderlyingErrorKey] as? NSError })
        let networkError = causes.contains { $0.domain == NSURLErrorDomain }
        logger.error("Update failed: \(String(describing: failure), privacy: .private)")
        showMessage("更新未完成", detail: tr(networkError ? "无法连接更新服务器。请检查网络后重试。" : "请稍后重新检查更新。"),
                    acknowledgement: acknowledgement)
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        receivedBytes = 0
        expectedBytes = 0
        show(UpdatePresentation(title: "正在下载更新…", busy: true, cancel: cancellation))
    }

    func showDownloadDidReceiveExpectedContentLength(_ length: UInt64) {
        expectedBytes = Double(length)
    }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
        receivedBytes += Double(length)
        if expectedBytes > 0 { progress = min(receivedBytes / expectedBytes, 1) }
    }

    func showDownloadDidStartExtractingUpdate() {
        show(UpdatePresentation(title: "正在验证并准备更新…", busy: true))
    }

    func showExtractionReceivedProgress(_ value: Double) { progress = value }

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        // Dismissing a staged Sparkle install would still install it on quit.
        let deferInstall: SPUUserUpdateChoice = automaticallyChecks && automaticallyInstalls ? .dismiss : .skip
        show(UpdatePresentation(title: "更新已就绪", cancel: { reply(deferInstall) },
                                actionTitle: "安装并重启", action: { reply(.install) }))
    }

    func showInstallingUpdate(withApplicationTerminated terminated: Bool, retryTerminatingApplication: @escaping () -> Void) {
        retryQuit = terminated ? nil : retryTerminatingApplication
        show(UpdatePresentation(title: "正在安装更新…", busy: true))
    }

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        pendingOnQuit = false
        showMessage("更新已安装", acknowledgement: acknowledgement)
    }

    func dismissUpdateInstallation() {
        retryQuit = nil
        window?.orderOut(nil)
        presentation = nil
    }

    func showUpdateInFocus() { window?.makeKeyAndOrderFront(nil) }

    func updater(_ updater: SPUUpdater, shouldDownloadReleaseNotesForUpdate item: SUAppcastItem) -> Bool { false }

    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock: @escaping () -> Void) -> Bool {
        pendingOnQuit = true
        return false
    }

    func updater(_ updater: SPUUpdater, userDidMake choice: SPUUserUpdateChoice, forUpdate item: SUAppcastItem, state: SPUUserUpdateState) {
        if choice == .skip && state.stage == .installing { pendingOnQuit = false }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        cancelPresentation()
        return false
    }

    private func showMessage(_ title: String, detail: String? = nil, acknowledgement: @escaping () -> Void) {
        show(UpdatePresentation(title: title, detail: detail, cancel: acknowledgement,
                                actionTitle: "好", action: acknowledgement))
    }

    private func show(_ presentation: UpdatePresentation) {
        progress = nil
        self.presentation = presentation
        if window == nil {
            let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 280), styleMask: [.titled, .closable],
                                 backing: .buffered, defer: false)
            panel.title = tr("Suye 更新")
            panel.isReleasedWhenClosed = false
            panel.delegate = self
            panel.contentView = NSHostingView(rootView: UpdateWindow(updates: self))
            panel.center()
            window = panel
        }
        window?.standardWindowButton(.closeButton)?.isEnabled = presentation.cancel != nil
        window?.makeKeyAndOrderFront(nil)
    }

    private func cancelPresentation() {
        guard let cancel = presentation?.cancel else { return }
        window?.orderOut(nil)
        presentation = nil
        cancel()
    }

    private func performAction() {
        guard let action = presentation?.action else { return }
        presentation?.action = nil
        presentation?.cancel = nil
        action()
    }

    private struct UpdateWindow: View {
        @ObservedObject var updates: ApplicationUpdates

        var body: some View {
            if let state = updates.presentation {
                VStack(alignment: .leading, spacing: 12) {
                    Text(tr(state.title)).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    if let detail = state.detail { Text(detail).foregroundStyle(.secondary) }
                    if let notes = state.notes, !notes.isEmpty {
                        ScrollView {
                            Text(notes).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                        }
                        .frame(maxHeight: 160)
                        .accessibilityLabel(tr("更新说明"))
                    }
                    if state.busy {
                        if let progress = updates.progress { ProgressView(value: progress) }
                        else { ProgressView() }
                    }
                    Spacer(minLength: 0)
                    HStack {
                        Spacer()
                        if state.cancel != nil && state.actionTitle != "好" {
                            Button(tr(state.actionTitle == nil ? "取消" : "稍后"), action: updates.cancelPresentation)
                                .keyboardShortcut(.cancelAction)
                        }
                        if let title = state.actionTitle, state.action != nil {
                            Button(tr(title), action: updates.performAction).keyboardShortcut(.defaultAction)
                        }
                    }
                }
                .padding(24)
                .frame(minWidth: 440, minHeight: 220)
            }
        }
    }
}
