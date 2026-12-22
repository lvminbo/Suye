import Combine
import SwiftUI
import UniformTypeIdentifiers

@main
enum SuyeMain {
    @MainActor
    static func main() {
        let diagnostics = DiagnosticLog.shared
        if let argument = CommandLine.arguments.first(where: { $0.hasPrefix("--export-diagnostics=") }) {
            let path = String(argument.dropFirst("--export-diagnostics=".count))
            do {
                guard !path.isEmpty else { throw CocoaError(.fileWriteInvalidFileName) }
                try diagnostics.export(to: URL(fileURLWithPath: path))
            } catch {
                fputs("Suye: Could not export diagnostics: \(error.localizedDescription)\n", stderr)
                exit(EXIT_FAILURE)
            }
            return
        }
        diagnostics.beginStartup()
        PBEngine.setDiagnosticHandler { level, event, code in
            diagnostics.record(DiagnosticLevel(rawValue: level) ?? .error, event, ["native_code": String(code)])
        }
        let profile: (directory: URL, keychainAccount: String?)
        do {
            try FileManager.default.createDirectory(at: LocalFiles.directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            profile = try LocalFiles.chromiumProfile(in: LocalFiles.directory)
        } catch {
            diagnostics.record(.error, "startup.profile_access_failed", error: error)
            diagnostics.finishStartup()
            fputs("Suye: Could not inspect Chromium profile: \(error.localizedDescription)\n", stderr)
            exit(EXIT_FAILURE)
        }
        diagnostics.markStartup("preferences")
        let preferences = Preferences()
        let extensions = ExtensionSettings.applying(preferences.values.extensionSettings,
            to: LocalFiles.read(BrowserSession.self, name: "Session.json")?.extensions ?? [])
        diagnostics.markStartup("chromium_initialize")
        guard PBEngine.start(withCachePath: profile.directory.path,
                             locale: preferences.values.language == "en" ? "en-US" : "zh-CN",
                             extensions: ExtensionInstaller.activePaths(extensions),
                             keychainAccount: profile.keychainAccount) else {
            diagnostics.finishStartup()
            return
        }
        diagnostics.markStartup("app_delegate")
        let delegate = SuyeAppDelegate(preferences: preferences)
        NSApp.delegate = delegate
        NSApp.setActivationPolicy(.regular)
        delegate.prepare()
        diagnostics.markStartup("chromium_ready")
        PBEngine.run()
        diagnostics.finishStartup()
        PBEngine.shutdown()
        if delegate.restartRequested {
            let process = Process(); process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            process.arguments = ["-n", Bundle.main.bundlePath, "--args"] + LocalFiles.restartProfileArguments
            do { try process.run() }
            catch { diagnostics.record(.error, "startup.restart_failed", error: error) }
        }
        withExtendedLifetime(delegate) {}
    }
}
final class ActionMenuItem: NSMenuItem, NSMenuItemValidation {
    var enabledWhen: (() -> Bool)?
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool { enabledWhen?() ?? isEnabled }
    var handler: (() -> Void)?
    init(_ title: String, key: String = "", modifiers: NSEvent.ModifierFlags = .command, handler: @escaping () -> Void) {
        self.handler = handler; super.init(title: title, action: #selector(invoke), keyEquivalent: key); target = self; keyEquivalentModifierMask = modifiers
    }
    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }
    @objc private func invoke() { handler?() }
}
@MainActor
final class SuyeAppDelegate: NSObject, NSApplicationDelegate {
    let preferences: Preferences
    let store: BrowserStore
    private let updates = ApplicationUpdates()
    private lazy var bookmarkCloudSync = BookmarkCloudSync(bookmarks: store.bookmarkService)
    private lazy var tabCloudSync = TabCloudSync(store: store)
    private var privateStore: BrowserStore?
    private var guestStore: BrowserStore?
    var controllers: [UUID: BrowserWindowController] = [:]
    private var settingsWindow: NSWindow?
    private var taskManagerWindow: NSWindow?
    private var pdfToolsWindows: [UUID: PDFToolsController] = [:]
    private var taskManagerCloseObservation: AnyCancellable?
    private var aboutWindow: NSWindow?
    private var bookmarkManagerWindow: NSWindow?
    private var bookmarkEditorWindow: NSWindow?
    private var onboardingController: OnboardingWindowController?
    private var launched = false
    private var keyboardMonitor: Any?
    private var noticeObservation: AnyCancellable?
    private var privateNoticeObservation: AnyCancellable?
    private var guestNoticeObservation: AnyCancellable?
    private lazy var globalBrowsingShortcuts = GlobalBrowsingShortcuts { [weak self] in self?.openFromGlobalShortcut() }
    private var archiveTimer: Timer?
    private var powerStateObservation: AnyCancellable?
    private var memoryPressure: DispatchSourceMemoryPressure?
    private var queueURLs: [URL] = []
    private var appliedPreferences: PreferencesData?
    var restartRequested = false
    init(preferences: Preferences) { self.preferences = preferences; store = BrowserStore(preferences: preferences); super.init() }
    func prepare() {
        noticeObservation = observeNotices(in: store)
        NotificationCenter.default.addObserver(self, selector: #selector(scheduleNoticePresentation), name: NSWindow.didBecomeKeyNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(scheduleNoticePresentation), name: NSWindow.didEndSheetNotification, object: nil)
        let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        pressure.setEventHandler { [weak self] in self?.store.suspendInactiveTabs(underPressure: true) }
        pressure.resume()
        memoryPressure = pressure
        powerStateObservation = NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.store.suspendInactiveTabs() }
        keyboardMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .mouseMoved, .leftMouseDown, .leftMouseDragged]) { [weak self] event in
            guard let self else { return event }
            if let window = self.browserWindow {
                if event.type == .leftMouseDown {
                    window.undoPreviewCloseID = nil
                    self.activeStore.finishTabCycle(activate: false)
                }
                if event.type == .keyDown, !event.isARepeat {
                    let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
                    if modifiers == .command, event.charactersIgnoringModifiers == "z",
                       NSApp.keyWindow?.attachedSheet == nil, !(NSApp.keyWindow?.firstResponder is NSTextView),
                       self.activeStore.undoPreviewClose(in: window) { return nil }
                    window.undoPreviewCloseID = nil
                }
            }
            if [.mouseMoved, .leftMouseDown, .leftMouseDragged].contains(event.type) {
                let screenPoint = event.window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
                for controller in self.controllers.values {
                    let state = controller.state
                    guard let native = controller.window, native.isVisible, !state.isQuickLink, !state.draggingSidebarButton,
                          let content = native.contentView else { continue }
                    let point = content.convert(native.convertPoint(fromScreen: screenPoint), from: nil)
                    let sidebarVisible = self.preferences.values.sidebarVisible && !state.sidebarHidden
                    let collapsedWidth = self.preferences.values.browsing.enabled(.iconSidebar) ? BrowserView.iconSidebarWidth : 8
                    let region = NSRect(x: content.bounds.minX, y: content.bounds.minY,
                                        width: sidebarVisible || state.floatingSidebar ? self.preferences.values.resolvedSidebarWidth : collapsedWidth,
                                        height: content.bounds.height)
                    let inside = region.contains(point)
                    if sidebarVisible {
                        if state.sidebarHovered != inside { state.sidebarHovered = inside }
                        continue
                    }
                    guard self.preferences.values.browsing.enabled(.compactHover) else { continue }
                    if Bundle.main.bundleIdentifier?.hasSuffix(".qa") == true, !state.sidebarPointerKnown || state.sidebarHovered != inside {
                        try? LocalFiles.write(["point": NSStringFromPoint(point), "region": NSStringFromRect(region), "inside": inside.description], name: "SidebarPointer.json")
                    }
                    state.updateSidebarPointer(inside: inside)
                }
                return event
            }
            if event.type == .flagsChanged {
                if !event.modifierFlags.contains(.control) {
                    self.store.finishTabCycle(); self.privateStore?.finishTabCycle(); self.guestStore?.finishTabCycle()
                }
            } else if event.keyCode == 53, event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
                      let request = self.browserWindow?.websitePermission?.request {
                request.resolve(.dismiss)
                return nil
            } else if event.keyCode == 53, let window = self.browserWindow, window.cycleCandidate != nil {
                self.activeStore.finishTabCycle(activate: false)
                return nil
            } else if event.keyCode == 53, event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
                      let window = self.browserWindow, !window.showCommand, let preview = window.preview {
                if !event.isARepeat { self.activeStore.close(preview.id) }
                return nil
            } else if event.keyCode == 48, event.modifierFlags.contains(.control),
                      event.modifierFlags.intersection([.command, .option]).isEmpty,
                      let window = self.browserWindow, window.library == nil {
                self.activeStore.cycleRecentTab(in: window, backwards: event.modifierFlags.contains(.shift))
                return nil
            }
            if event.type == .keyDown, event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
               let digit = Int(event.charactersIgnoringModifiers ?? ""), (1...9).contains(digit), let window = self.browserWindow {
                let ids = window.ids
                if !ids.isEmpty { self.activeStore.selectTab(ids[digit == 9 ? ids.count - 1 : min(digit - 1, ids.count - 1)]) }
                return nil
            }
            return event
        }
        store.activateWindow = { [weak self] id in
            guard let window = self?.controllers[id]?.window else { return }
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        }
        store.minimizeWindow = { [weak self] id in self?.controllers[id]?.window?.miniaturize(nil) }
        store.requestWindowClose = { [weak self] id in self?.controllers[id]?.window?.performClose(nil) }
        store.pageCloseConfirmationWindow = { [weak self] id in self?.controllers[id]?.window }
        store.createWindow = { [weak self] state in
            if let self, self.onboardingController == nil { self.showBrowser(state, store: self.store) }
        }
        store.closeWindow = { [weak self] id in self?.controllers.removeValue(forKey: id)?.window?.close() }
        store.showSettings = { [weak self] in self?.openSettings() }
        store.showTabSettings = { [weak self] in self?.openSettings(section: "标签") }
        store.showBookmarkManager = { [weak self] in self?.openBookmarkManager() }
        store.showBookmarkEditor = { [weak self] title, url in self?.openBookmarkEditor(title: title, url: url) }
        store.showAppearanceSettings = { [weak self] in self?.openSettings(section: "外观") }
        store.showExtensionSettings = { [weak self] in self?.openSettings(section: "扩展") }
        store.restartApplication = { [weak self] in
            guard let self, !self.updates.presentPendingUpdateForRestart() else { return }
            self.restartRequested = true
            NSApp.terminate(nil)
        }
        preferences.onChange = { [weak self] in
            guard let self else { return }
            let next = self.preferences.values, previous = self.appliedPreferences
            self.appliedPreferences = next
            if previous?.browsing.enabled(.globalBrowsingShortcuts) != next.browsing.enabled(.globalBrowsingShortcuts) {
                let enabled = next.browsing.enabled(.globalBrowsingShortcuts)
                self.preferences.globalShortcutError = self.globalBrowsingShortcuts.configure(enabled: enabled)
            }
            if PBEngine.ready(), previous?.websites != next.websites { self.preferences.applyWebsitePreferences() }
            if previous?.language != next.language || previous?.browsing.shortcuts != next.browsing.shortcuts {
                self.rebuildMenus(); self.settingsWindow?.title = tr("Suye 设置")
                self.aboutWindow?.title = tr("关于 Suye")
                self.updates.languageDidChange()
                self.onboardingController?.window?.title = tr("Suye")
                self.bookmarkManagerWindow?.title = tr("书签"); self.bookmarkEditorWindow?.title = tr("书签")
            }
            if previous?.language != next.language || previous?.zoom != next.zoom || previous?.downloadDirectory != next.downloadDirectory || previous?.askDownload != next.askDownload || previous?.resolvedSidebarAppearance.followPage != next.resolvedSidebarAppearance.followPage || previous?.browsing != next.browsing || previous?.websites != next.websites || previous?.siteAppearances != next.siteAppearances {
                self.store.tabs.values.forEach { $0.applyPreferences() }
                self.privateStore?.tabs.values.forEach { $0.applyPreferences() }
                self.guestStore?.tabs.values.forEach { $0.applyPreferences() }
            }
        }
        preferences.apply()
        NotificationCenter.default.addObserver(self, selector: #selector(engineReady), name: NSNotification.Name("SuyeEngineReady"), object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(engineRelaunched(_:)), name: NSNotification.Name("SuyeEngineRelaunch"), object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(quitCancelled), name: NSNotification.Name("SuyeQuitCancelled"), object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(downloadUpdated(_:)), name: NSNotification.Name("SuyeDownloadUpdated"), object: nil)
        if PBEngine.ready() { DispatchQueue.main.async { self.engineReady() } }
    }
    private func openFromGlobalShortcut() {
        guard launched, !store.isQuitting, onboardingController == nil else { return }
        NSApp.activate(ignoringOtherApps: true)
        store.newWindow(quickLink: true)
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps: true)
        if LocalFiles.namedProfileID == nil { updates.start() }
        rebuildMenus()
        if PBEngine.ready() { engineReady() }
    }
    @objc private func engineReady() {
        guard !launched else { return }; launched = true
        DiagnosticLog.shared.markStartup("first_window")
        if Bundle.main.bundleIdentifier?.hasSuffix(".qa") == true,
           let argument = CommandLine.arguments.first(where: { $0.hasPrefix("--bookmark-runtime-qa=") }) {
            DiagnosticLog.shared.finishStartup()
            BookmarkRuntimeQA.run(store: store, phase: String(argument.dropFirst(22))); return
        }
        if Bundle.main.bundleIdentifier?.hasSuffix(".qa") == true, CommandLine.arguments.contains("--bookmark-probe") {
            DiagnosticLog.shared.finishStartup()
            PBEngine.bookmarkRequest(["op": "tree"]) { response, error in
                let result: [String: Any] = ["response": response ?? [:], "error": error ?? ""]
                if let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]) {
                    try? data.write(to: LocalFiles.directory.appendingPathComponent("BookmarkProbe.json"))
                }
                NSApp.terminate(nil)
            }
            return
        }
        preferences.applyWebsitePreferences()
        store.loadInstalledWebApps()
        store.startBookmarkService()
        bookmarkCloudSync.start()
        queueURLs.append(contentsOf: externalWebURLs(CommandLine.arguments.dropFirst().compactMap { argument in
            URL(string: argument.hasPrefix("--url=") ? String(argument.dropFirst(6)) : argument)
        }))
        if preferences.values.onboardingCompleted == false { openOnboarding(); return }
        beginBrowsing()
    }
    private func beginBrowsing() {
        if store.windows.isEmpty && queueURLs.isEmpty { store.openLaunchPages() }
        else { for window in store.windows where controllers[window.id] == nil { showBrowser(window, store: store) } }
        openQueuedURLs()
        tabCloudSync.start()
        store.archiveInactiveTabs()
        if archiveTimer == nil {
            let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.store.archiveInactiveTabs()
                    self?.store.suspendInactiveTabs()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            archiveTimer = timer
        }
    }
    func openOnboarding() {
        if let onboardingController { onboardingController.showWindow(nil); onboardingController.window?.makeKeyAndOrderFront(nil); return }
        let controller = OnboardingWindowController(store: store, preferences: preferences) { [weak self] in
            guard let self, !self.store.isQuitting else { return }
            self.preferences.values.onboardingCompleted = true
            self.onboardingController = nil
            if self.controllers.isEmpty { self.beginBrowsing() }
            else {
                for window in self.store.windows where self.controllers[window.id] == nil { self.showBrowser(window, store: self.store) }
                if self.queueURLs.isEmpty {
                    self.controllers.values.first?.window?.makeKeyAndOrderFront(nil)
                } else { self.openQueuedURLs() }
            }
        }
        onboardingController = controller; controller.showWindow(nil); controller.window?.makeKeyAndOrderFront(nil)
        recordWindow(controller.window, kind: "onboarding")
    }
    private var activeController: BrowserWindowController? {
        NSApp.keyWindow?.identifier.flatMap { UUID(uuidString: $0.rawValue) }.flatMap { controllers[$0] }
    }
    var browserWindow: BrowserWindowState? { activeController?.state }
    var activeWindow: BrowserWindowState? { browserWindow ?? store.windows.first }
    private var activeStore: BrowserStore { activeController?.store ?? store }
    private func observeNotices(in source: BrowserStore) -> AnyCancellable {
        source.$message.compactMap { $0 }.sink { [weak self] _ in self?.scheduleNoticePresentation() }
    }
    @objc private func scheduleNoticePresentation() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let parent = NSApp.keyWindow, parent.isVisible, NSApp.modalWindow == nil,
                  parent.sheetParent == nil, parent.attachedSheet == nil else { return }
            let controller = self.activeController
            let source: BrowserStore
            if let controller {
                guard !controller.state.closing else { return }
                source = controller.store
            } else if parent === self.settingsWindow || parent === self.bookmarkManagerWindow || parent === self.onboardingController?.window {
                source = self.store
            } else { return }
            guard !source.isQuitting, let notice = source.message else { return }
            source.message = nil
            if let controller {
                controller.state.notice = notice
            } else {
                SuyeDialog.showNotice(title: notice.title, message: notice.explanation, symbol: notice.symbol,
                                      detail: notice.detail, on: parent)
            }
        }
    }
    private var normalWindow: BrowserWindowState? {
        if let activeController, activeController.store === store, !activeController.state.isQuickLink, !activeController.state.closing {
            return activeController.state
        }
        for native in NSApp.orderedWindows {
            guard let rawID = native.identifier?.rawValue, let id = UUID(uuidString: rawID),
                  let controller = controllers[id], controller.store === store,
                  !controller.state.isQuickLink, !controller.state.closing else { continue }
            return controller.state
        }
        return store.windows.first { !$0.closing && !$0.isQuickLink }
    }
    func showBrowser(_ state: BrowserWindowState, store: BrowserStore) {
        let controller = BrowserWindowController(state: state, store: store, preferences: preferences)
        if state.savedFrame == nil, !state.isQuickLink,
           let previous = NSApp.orderedWindows.first(where: { window in
               guard let id = window.identifier.flatMap({ UUID(uuidString: $0.rawValue) }),
                     let controller = controllers[id] else { return false }
               return controller.store === store && !controller.state.isQuickLink && !controller.state.closing &&
                   !window.isMiniaturized && !window.styleMask.contains(.fullScreen)
           }), let screen = previous.screen, let native = controller.window {
            let bounds = screen.visibleFrame
            let maxX = max(bounds.minX, bounds.maxX - native.frame.width)
            let minY = min(bounds.maxY, bounds.minY + native.frame.height)
            let x = previous.frame.minX + 26 <= maxX ? previous.frame.minX + 26 : previous.frame.minX - 26
            let y = previous.frame.maxY - 26 >= minY ? previous.frame.maxY - 26 : previous.frame.maxY + 26
            native.setFrameTopLeftPoint(NSPoint(x: min(maxX, max(bounds.minX, x)), y: min(bounds.maxY, max(minY, y))))
        }
        controller.didClose = { [weak self] in self?.controllers.removeValue(forKey: state.id) }
        controllers[state.id] = controller; controller.showWindow(nil); controller.window?.makeKeyAndOrderFront(nil)
        recordWindow(controller.window, kind: "browser")
    }
    private func recordWindow(_ window: NSWindow?, kind: String) {
        if window?.isVisible == true {
            DiagnosticLog.shared.record(.info, "window.opened", ["kind": kind])
            if kind == "browser" || kind == "onboarding" { DiagnosticLog.shared.finishStartup() }
        } else {
            DiagnosticLog.shared.record(.error, "window.open_failed", ["kind": kind])
        }
    }
    private func openPrivateWindow(guest: Bool = false) {
        guard PBEngine.ready(), !store.isQuitting else { return }
        if let existing = guest ? guestStore : privateStore { existing.newWindow(); return }
        let session = BrowserStore(preferences: preferences, isPrivate: true, isGuest: guest)
        if guest {
            guestStore = session
            guestNoticeObservation = observeNotices(in: session)
        } else {
            privateStore = session
            privateNoticeObservation = observeNotices(in: session)
        }
        session.createWindow = { [weak self, weak session] window in
            if let self, let session { self.showBrowser(window, store: session) }
        }
        session.closeWindow = { [weak self, weak session] id in
            guard let self else { return }
            self.controllers.removeValue(forKey: id)?.window?.close()
            guard let session, session.windows.isEmpty else { return }
            if self.privateStore === session { self.privateNoticeObservation = nil; self.privateStore = nil }
            if self.guestStore === session { self.guestNoticeObservation = nil; self.guestStore = nil }
        }
        session.activateWindow = store.activateWindow
        session.minimizeWindow = store.minimizeWindow
        session.requestWindowClose = store.requestWindowClose
        session.pageCloseConfirmationWindow = store.pageCloseConfirmationWindow
        if !guest {
            session.showSettings = store.showSettings
            session.showTabSettings = store.showTabSettings
            session.showAppearanceSettings = store.showAppearanceSettings
        }
        session.newWindow()
    }
    private func openAbout() {
        if aboutWindow == nil {
            let content = NSHostingView(rootView: AboutView(updates: updates).environmentObject(preferences))
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: content.fittingSize),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.title = tr("关于 Suye")
            window.contentView = content
            window.center()
            aboutWindow = window
        }
        aboutWindow?.makeKeyAndOrderFront(nil)
    }
    private func openTaskManager() {
        if let taskManagerWindow { taskManagerWindow.makeKeyAndOrderFront(nil); return }
        PBEngine.setBrowserTaskSampling(true)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 400),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = tr("浏览器任务管理器")
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 510, height: 270)
        window.contentView = NSHostingView(rootView: BrowserTaskPanel(store: activeStore))
        taskManagerWindow = window
        taskManagerCloseObservation = NotificationCenter.default.publisher(for: NSWindow.willCloseNotification, object: window)
            .sink { [weak self] _ in
                PBEngine.setBrowserTaskSampling(false)
                self?.taskManagerWindow = nil
                self?.taskManagerCloseObservation = nil
            }
        window.center()
        window.makeKeyAndOrderFront(nil)
    }
    private func openPDFTools() {
        let current = activeWindow.flatMap { activeStore.focusedTab(in: $0)?.url }.flatMap { URL(string: $0) }
        if let current, current.isFileURL, current.pathExtension.lowercased() == "pdf" {
            showPDFTools(current)
            return
        }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = false
        panel.begin { [weak self] response in
            if response == .OK, let url = panel.url { self?.showPDFTools(url) }
        }
    }
    private func showPDFTools(_ url: URL) {
        guard let workspace = PDFWorkspace(url: url) else {
            activeStore.message = .init(title: tr("无法打开此 PDF"), symbol: "doc")
            return
        }
        let id = UUID()
        let controller = PDFToolsController(workspace: workspace)
        controller.didClose = { [weak self] in self?.pdfToolsWindows.removeValue(forKey: id) }
        pdfToolsWindows[id] = controller
        controller.showWindow(nil)
    }
    func openSettings(section: String? = nil) {
        guard !activeStore.isGuest else { return }
        if settingsWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 840, height: 590), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.title = tr("Suye 设置"); window.minSize = NSSize(width: 760, height: 540)
            window.contentView = NSHostingView(rootView: SettingsView(store: store, updates: updates, bookmarkCloudSync: bookmarkCloudSync, tabCloudSync: tabCloudSync, initialSection: section ?? "通用").environmentObject(preferences)); window.center(); settingsWindow = window
        } else if let section {
            settingsWindow?.contentView = NSHostingView(rootView: SettingsView(store: store, updates: updates, bookmarkCloudSync: bookmarkCloudSync, tabCloudSync: tabCloudSync, initialSection: section).environmentObject(preferences))
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
        recordWindow(settingsWindow, kind: "settings")
    }
    func openBookmarkManager() {
        if bookmarkManagerWindow == nil {
            let native = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            native.isReleasedWhenClosed = false; native.minSize = NSSize(width: 720, height: 440); native.center()
            bookmarkManagerWindow = native
        }
        bookmarkManagerWindow?.title = tr("书签")
        bookmarkManagerWindow?.contentView = NSHostingView(rootView: BookmarksView(store: store, service: store.bookmarkService, window: normalWindow).environmentObject(preferences))
        bookmarkManagerWindow?.makeKeyAndOrderFront(nil)
    }
    func openBookmarkEditor(title: String, url: String) {
        bookmarkEditorWindow?.close()
        let native = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 270), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        native.isReleasedWhenClosed = false; native.title = tr("书签"); native.center()
        native.contentView = NSHostingView(rootView: BookmarkPageEditor(service: store.bookmarkService, title: title, url: url, close: { [weak self] in self?.bookmarkEditorWindow?.close() }).environmentObject(preferences))
        bookmarkEditorWindow = native; native.makeKeyAndOrderFront(nil)
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        openExternalURLs(urls)
    }
    @discardableResult
    private func openExternalURLs(_ urls: [URL]) -> Bool {
        let safe = externalWebURLs(urls)
        guard !safe.isEmpty else { return false }
        queueURLs += safe
        if launched && onboardingController == nil { openQueuedURLs() }
        return true
    }
    private func externalWebURLs(_ urls: [URL]) -> [URL] {
        urls.filter { url in
            switch url.scheme?.lowercased() {
            case "http", "https": return url.host?.isEmpty == false
            case "file": return url.isFileURL
            default: return false
            }
        }
    }
    private func openQueuedURLs() {
        guard !queueURLs.isEmpty else { return }
        let urls = queueURLs
        queueURLs.removeAll()
        NSApp.activate(ignoringOtherApps: true)
        var seen = Set<URL>()
        var deliveries: [UUID: [URL]] = [:]
        for url in urls where seen.insert(url).inserted {
            // Only the default profile delegates. Named profiles always consume their own URLs.
            if LocalFiles.namedProfileID == nil,
               let id = ExternalLinkRule.matchingRule(for: url, options: preferences.values.browsing)?.profileID {
                deliveries[id, default: []].append(url)
            } else { store.openExternalURL(url, in: normalWindow) }
        }
        for (id, links) in deliveries {
            Task { @MainActor in
                do {
                    guard let profile = try BrowserProfileRegistry.read().first(where: { $0.id == id }) else {
                        throw CocoaError(.fileNoSuchFile)
                    }
                    try await BrowserProfileRegistry.open(profile, urls: links)
                } catch {
                    self.store.message = BrowserStore.Notice(title: tr("无法在指定资料中打开链接，请检查站点规则"), symbol: "person.crop.circle.badge.exclamationmark")
                }
            }
        }
    }
    @objc private func engineRelaunched(_ notification: Notification) {
        guard !store.isQuitting else { return }
        let urls = (notification.object as? [String] ?? []).compactMap { URL(string: $0) }
        NSApp.activate(ignoringOtherApps: true)
        guard !openExternalURLs(urls), launched else { return }
        if onboardingController != nil {
            openOnboarding()
        } else if let state = normalWindow {
            if let window = controllers[state.id]?.window {
                if window.isMiniaturized { window.deminiaturize(nil) }
                window.makeKeyAndOrderFront(nil)
            } else {
                showBrowser(state, store: store)
            }
        } else {
            store.newWindow()
        }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let onboardingController { onboardingController.window?.makeKeyAndOrderFront(nil); return true }
        if !flag { if let first = store.windows.first { controllers[first.id]?.showWindow(nil) } else { store.newWindow() } }; return true
    }
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
    @objc func suyeWillQuit() -> Bool {
        if let document = pdfToolsWindows.values.first(where: { $0.workspace.edited })?.window {
            document.makeKeyAndOrderFront(nil)
            document.performClose(nil)
            updates.quitWasCancelled()
            return false
        }
        guard store.beginQuitting() else { updates.quitWasCancelled(); return false }
        _ = privateStore?.beginQuitting()
        _ = guestStore?.beginQuitting()
        PBEngine.setClearsWebsiteDataOnQuit(preferences.values.websites.clearWebsiteDataOnQuit == true)
        return true
    }
    @objc private func quitCancelled() {
        restartRequested = false
        store.cancelQuitting()
        privateStore?.cancelQuitting()
        guestStore?.cancelQuitting()
        updates.quitWasCancelled()
    }
    @objc private func downloadUpdated(_ note: Notification) {
        guard let data = note.userInfo as? [String: Any] else { return }
        if let id = data["privateSession"] as? String, !id.isEmpty {
            [privateStore, guestStore].compactMap { $0 }.first { $0.privateSession?.identifier == id }?.updateDownload(data)
        } else { store.updateDownload(data) }
    }
    private func menu(_ title: String, into main: NSMenu, items: [NSMenuItem]) {
        let root = NSMenuItem(); root.title = title; let submenu = NSMenu(title: title)
        items.forEach { submenu.addItem($0) }; root.submenu = submenu; main.addItem(root)
    }
    private func commandItem(_ command: BrowserCommand, key: String = "", modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let item = ActionMenuItem(tr(command.titleKey), key: key, modifiers: modifiers) { [weak self] in
            guard let self else { return }
            if command == .toggleFavorite,
               let event = NSApp.currentEvent, event.type == .keyDown, event.isARepeat { return }
            let chromeCommands: [BrowserCommand: String] = [.find: "IDC_FIND", .printPage: "IDC_PRINT", .zoomIn: "IDC_ZOOM_PLUS", .zoomOut: "IDC_ZOOM_MINUS", .resetZoom: "IDC_ZOOM_NORMAL", .developerTools: "IDC_DEV_TOOLS", .restoreClosed: "IDC_RESTORE_TAB"]
            if let name = chromeCommands[command], PBEngine.handleExtensionCommand(name) { return }
            if command == .restoreClosed { self.activeStore.restoreClosedTab(in: self.browserWindow); return }
            if command == .bookmarks { if !self.activeStore.isPrivate { self.openBookmarkManager() }; return }
            guard let window = self.browserWindow else { return }
            self.activeStore.performCommand(command, in: window)
        }
        item.enabledWhen = { [weak self] in
            guard let self else { return false }
            if command == .restoreClosed { return !self.activeStore.closedTabs.isEmpty || (NSApp.keyWindow != nil && self.browserWindow == nil && NSApp.keyWindow !== self.settingsWindow) }
            guard let window = self.browserWindow else {
                return command != .toggleFavorite && NSApp.keyWindow != nil && NSApp.keyWindow !== self.settingsWindow
            }
            return window.library == nil && self.activeStore.commandAvailable(command, in: window)
        }
        return item
    }
    func rebuildMenus() {
        let main = NSMenu()
        let about = ActionMenuItem(tr("关于 Suye")) { [weak self] in self?.openAbout() }
        var appItems: [NSMenuItem] = [about]
        if updates.available {
            let check = ActionMenuItem(tr("检查更新…")) { [weak self] in self?.updates.check() }
            check.enabledWhen = { [weak self] in self?.updates.canCheck ?? false }
            appItems.append(check)
        } else if Bundle.main.bundleIdentifier == "app.pace.browser",
                  Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") == nil,
                  let releaseURL = URL(string: "https://github.com/lvminbo/Suye/releases/latest") {
            appItems.append(ActionMenuItem(tr("下载正式版…")) { NSWorkspace.shared.open(releaseURL) })
        }
        menu(tr("Suye"), into: main, items: appItems + [
            .separator(),
            ActionMenuItem(tr("欢迎使用 Suye…")) { [weak self] in self?.openOnboarding() },
            ActionMenuItem(tr("设置…"), key: ",") { [weak self] in self?.openSettings() }, .separator(),
            NSMenuItem(title: tr("隐藏 Suye"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"),
            ActionMenuItem(tr("退出 Suye"), key: "q") { NSApp.terminate(nil) }
        ])
        menu(tr("文件"), into: main, items: [
            ActionMenuItem(tr("新标签页"), key: "t") { [weak self] in
                if PBEngine.handleExtensionCommand("IDC_NEW_TAB") { return }
                guard let self else { return }
                if let event = NSApp.currentEvent, event.type == .keyDown, event.isARepeat { return }
                if let window = self.activeWindow { self.activeStore.toggleNewTabInput(in: window) }
                else { self.store.newWindow() }
            },
            ActionMenuItem(tr("新建窗口"), key: "n") { [weak self] in
                if PBEngine.handleExtensionCommand("IDC_NEW_WINDOW") { return }
                guard let self else { return }
                if self.activeStore.isGuest { self.activeStore.newWindow() }
                else { self.store.newWindow(spaceID: self.normalWindow?.spaceID) }
            },
            ActionMenuItem(tr("新建临时浏览窗口"), key: "n", modifiers: [.command, .option]) { [weak self] in
                self?.activeStore.newWindow(quickLink: true)
            },
            ActionMenuItem(tr("新建无痕窗口"), key: "n", modifiers: [.command, .shift]) { [weak self] in self?.openPrivateWindow() },
            ActionMenuItem(tr("新建访客窗口")) { [weak self] in self?.openPrivateWindow(guest: true) },
            ActionMenuItem(tr("打开 PDF 工具…")) { [weak self] in self?.openPDFTools() },
            ActionMenuItem(tr("关闭标签页"), key: "w") { [weak self] in
                guard let self else { return }
                guard NSApp.keyWindow?.sheetParent == nil, NSApp.keyWindow?.attachedSheet == nil else { return }
                if PBEngine.handleExtensionCommand("IDC_CLOSE_TAB") { return }
                if let aboutWindow = self.aboutWindow, aboutWindow.isKeyWindow { aboutWindow.performClose(nil) }
                else if NSApp.keyWindow === self.onboardingController?.window { self.onboardingController?.window?.performClose(nil) }
                else if NSApp.keyWindow === self.settingsWindow { self.settingsWindow?.performClose(nil) }
                else if NSApp.keyWindow === self.taskManagerWindow { self.taskManagerWindow?.performClose(nil) }
                else if let pdf = self.pdfToolsWindows.values.first(where: { $0.window === NSApp.keyWindow }) { pdf.window?.performClose(nil) }
                else if NSApp.keyWindow === self.bookmarkManagerWindow { self.bookmarkManagerWindow?.performClose(nil) }
                else if NSApp.keyWindow === self.bookmarkEditorWindow { self.bookmarkEditorWindow?.performClose(nil) }
                else if self.browserWindow?.webApp != nil { NSApp.keyWindow?.performClose(nil) }
                else if let preview = self.browserWindow?.preview { self.activeStore.close(preview.id) }
                else if let window = self.activeWindow {
                    let selected = window.selectedSidebarTabs.intersection(self.activeStore.ordinaryTabIDs(in: window))
                    if selected.count > 1 { self.activeStore.clearTabs(in: window, matching: selected) }
                    else if let id = window.active { self.activeStore.closeFromInteraction(id) }
                }
            },
            ActionMenuItem(tr("关闭窗口"), key: "w", modifiers: [.command, .shift]) {
                guard NSApp.keyWindow?.sheetParent == nil, NSApp.keyWindow?.attachedSheet == nil else { return }
                if PBEngine.handleExtensionCommand("IDC_CLOSE_WINDOW") { return }
                NSApp.keyWindow?.performClose(nil)
            }, .separator(),
            commandItem(.restoreClosed, key: "t", modifiers: [.command, .shift]),
            {
                let item = ActionMenuItem(tr("恢复最近关闭的窗口")) { [weak self] in self?.store.restoreClosedWindow() }
                item.enabledWhen = { [weak self] in self?.activeStore.isPrivate == false && self?.store.closedWindows.isEmpty == false }
                return item
            }(),
            commandItem(.openLinkList),
            commandItem(.promotePreview, key: "o"),
            commandItem(.printPage, key: "p"), .separator(),
            commandItem(.toggleFavorite, key: KeyboardAction.toggleFavorite.key),
            ActionMenuItem(tr(KeyboardAction.addBookmark.title)) { [weak self] in
                if PBEngine.handleExtensionCommand("IDC_BOOKMARK_THIS_TAB") { return }
                guard let self, let window = self.activeWindow else { return }
                self.activeStore.addBookmarkForCurrentPage(in: window)
            }
        ])
        menu(tr("编辑"), into: main, items: [NSMenuItem(title: tr("撤销"), action: Selector(("undo:")), keyEquivalent: "z"), NSMenuItem(title: tr("剪切"), action: #selector(NSText.cut(_:)), keyEquivalent: "x"), NSMenuItem(title: tr("复制"), action: #selector(NSText.copy(_:)), keyEquivalent: "c"), NSMenuItem(title: tr("粘贴"), action: #selector(NSText.paste(_:)), keyEquivalent: "v"), NSMenuItem(title: tr("全选"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"), .separator(), commandItem(.copyCleanURL, key: "c", modifiers: [.command, .shift])])
        let plainPaste = ActionMenuItem(tr(KeyboardAction.pastePlainText.title), key: "v", modifiers: [.command, .shift]) {
            let native = NSApp.sendAction(#selector(NSTextView.pasteAsPlainText(_:)), to: nil, from: nil)
            let target = native ? "native" : PBEngine.pastePlainTextInFocusedBrowser() ? "web" : "none"
            DiagnosticLog.shared.record(.debug, "edit.paste_plain_text", ["target": target])
        }
        main.items.last?.submenu?.insertItem(plainPaste, at: 4)
        main.items.last?.submenu?.addItem(commandItem(.copyURL))
        main.items.last?.submenu?.addItem(commandItem(.copySplitLinks))
        menu(tr("查找"), into: main, items: [
            commandItem(.find, key: "f"),
            ActionMenuItem(tr("下一个匹配"), key: "g") { [weak self] in
                if PBEngine.handleExtensionCommand("IDC_FIND_NEXT") { return }
                guard let self, let window = self.browserWindow, !window.closing, window.library == nil else { return }
                self.activeStore.focusedTab(in: window)?.repeatFind(forward: true)
            },
            ActionMenuItem(tr("上一个匹配"), key: "g", modifiers: [.command, .shift]) { [weak self] in
                if PBEngine.handleExtensionCommand("IDC_FIND_PREVIOUS") { return }
                guard let self, let window = self.browserWindow, !window.closing, window.library == nil else { return }
                self.activeStore.focusedTab(in: window)?.repeatFind(forward: false)
            }
        ])
        menu(tr("显示"), into: main, items: [
            ActionMenuItem(tr("访问地址栏"), key: "l") { [weak self] in
                if PBEngine.handleExtensionCommand("IDC_FOCUS_LOCATION") { return }
                guard let self, let window = self.activeWindow else { return }; self.activeStore.openAddress(in: window)
            },
            ActionMenuItem(tr("显示或隐藏侧栏"), key: "s") { [weak self] in guard let self, let window = self.activeWindow else { return }; self.activeStore.performCommand(.toggleSidebar, in: window) },
            ActionMenuItem(tr("搜索标签页…"), key: "a", modifiers: [.command, .shift]) { [weak self] in
                if let window = self?.activeWindow, !window.isQuickLink { window.showsTabSearch = true }
            },
            ActionMenuItem(tr("打开主页")) { [weak self] in
                guard let self else { return }
                self.activeStore.openHomePage(in: self.activeWindow)
            },
            ActionMenuItem(tr("刷新"), key: "r") { [weak self] in
                if PBEngine.handleExtensionCommand("IDC_RELOAD") { return }
                if let self, let window = self.activeWindow { self.activeStore.focusedTab(in: window)?.web?.reload() }
            }, .separator(),
            commandItem(.zoomIn, key: "+"), commandItem(.zoomOut, key: "-"), commandItem(.resetZoom, key: "0"),
            commandItem(.mute), commandItem(.pin), commandItem(.resetPinned), .separator(),
            commandItem(.deduplicateTabs), commandItem(.restoreDeduplicated),
            commandItem(.clearTabs), commandItem(.restoreCleared), .separator(),
            commandItem(.history, key: "h", modifiers: [.command, .shift]),
            commandItem(.archive),
            commandItem(.fillPassword),
            {
                let item = ActionMenuItem(tr("填写联系地址…")) { [weak self] in
                    guard let self, let window = self.browserWindow, let tab = self.activeStore.focusedTab(in: window),
                          !self.activeStore.isPrivate, window.preview == nil,
                          WebsiteOrigin.parse(tab.url)?.hasPrefix("https://") == true else { return }
                    window.addressFillTarget = BrowserFormTarget(tab: tab, url: tab.url)
                }
                item.enabledWhen = { [weak self] in
                    guard let self, !self.activeStore.isPrivate, let window = self.browserWindow, window.preview == nil,
                          let url = self.activeStore.focusedTab(in: window)?.url else { return false }
                    return WebsiteOrigin.parse(url)?.hasPrefix("https://") == true
                }
                return item
            }(),
            commandItem(.readerMode), commandItem(.pictureInPicture), commandItem(.playPauseMedia),
            ActionMenuItem(tr("媒体控制…")) { [weak self] in self?.activeWindow?.showsMediaControls = true },
            {
                let currentAddress: () -> String? = { [weak self] in
                    guard let self, !self.activeStore.isPrivate, let window = self.browserWindow,
                          let tab = self.activeStore.focusedTab(in: window), WebsiteOrigin.parse(tab.url)?.hasPrefix("https://") == true else { return nil }
                    return tab.url
                }
                let item = ActionMenuItem(tr("在 Chromium 兼容窗口中打开…")) { [weak self] in
                    guard let self, let address = currentAddress() else { return }
                    if !PBEngine.openCompatibilityWindow(withURL: address) {
                        self.activeStore.message = .init(title: tr("无法打开 Chromium 兼容窗口"), symbol: "macwindow")
                    }
                }
                item.enabledWhen = { currentAddress() != nil }
                return item
            }(),
            commandItem(.saveToReadingList), commandItem(.readingList), commandItem(.feeds),
            commandItem(.bookmarks, key: "b", modifiers: [.command, .option]),
            commandItem(.downloads, key: "j", modifiers: [.command, .shift]),
            commandItem(.capturePage),
            ActionMenuItem(tr("分享网页二维码…")) { [weak self] in
                guard let self, let window = self.activeWindow,
                      let address = self.activeStore.focusedTab(in: window)?.url, AddressCopyText.isWebLink(address) else { return }
                window.shareQRCode = address
            },
            commandItem(.developerTools, key: "i", modifiers: [.command, .option]), .separator(),
            ActionMenuItem(tr("浏览器任务管理器")) { [weak self] in self?.openTaskManager() },
            ActionMenuItem(tr("网站应用…")) { [weak self] in
                guard let self, !self.activeStore.isPrivate else { return }
                self.activeWindow?.webAppsRequest = WebAppsRequest()
            },
            ActionMenuItem(tr("安装当前网站为应用…")) { [weak self] in
                guard let self, !self.activeStore.isPrivate, let window = self.browserWindow, !window.isQuickLink,
                      let tab = self.activeStore.focusedTab(in: window), let page = tab.web, !tab.loading,
                      WebsiteOrigin.parse(tab.url)?.hasPrefix("https://") == true else { return }
                let address = tab.url
                page.readWebAppManifest { [weak self, weak window, weak tab, weak page] manifest in
                    guard let self, let window, let tab, let page, tab.web === page, tab.url == address,
                          self.activeStore.focusedTab(in: window) === tab, !window.closing,
                          let app = InstalledWebApp(page: address, title: tab.displayTitle, manifest: manifest ?? ["url": address]) else { return }
                    window.webAppsRequest = WebAppsRequest(candidate: app)
                }
            },
            {
                let item = NSMenuItem(title: tr("分屏"), action: nil, keyEquivalent: "")
                let menu = NSMenu(title: item.title)
                menu.items = [
                    commandItem(.splitRight), commandItem(.splitBottom), commandItem(.splitSelection), .separator(),
                    commandItem(.focusPreviousPane, key: KeyboardAction.focusPreviousPane.key, modifiers: [.command, .option]),
                    commandItem(.focusNextPane, key: KeyboardAction.focusNextPane.key, modifiers: [.command, .option]),
                    commandItem(.swapSplitPanes), commandItem(.flipSplit), commandItem(.equalizeSplit), commandItem(.gridSplit),
                    commandItem(.togglePaneZoom), commandItem(.splitPrevious),
                    commandItem(.toggleSplitLinks), commandItem(.reverseSplitLinks), .separator(),
                    commandItem(.saveSplit), commandItem(.savedSplits), commandItem(.copySplitLinks), .separator(),
                    commandItem(.unsplit), commandItem(.separateSplit)
                ]
                item.submenu = menu
                return item
            }(),
            ActionMenuItem(tr("撤销布局更改"), key: "z", modifiers: [.command, .option]) { [weak self] in self?.activeStore.undoLayout() }
        ])
        let renameWindow = ActionMenuItem(tr("重命名窗口…")) { [weak self] in
            self?.activeController?.state.showsWindowRename = true
        }
        renameWindow.enabledWhen = { [weak self] in
            guard let state = self?.activeController?.state else { return false }
            return !state.isQuickLink && !state.closing
        }
        let mergeWindows = ActionMenuItem(tr("合并所有窗口")) { [weak self] in
            guard let controller = self?.activeController else { return }
            controller.store.mergeAllWindows(into: controller.state)
        }
        mergeWindows.enabledWhen = { [weak self] in
            guard let controller = self?.activeController else { return false }
            return controller.store.canMergeAllWindows(into: controller.state)
        }
        menu(tr("窗口"), into: main, items: [renameWindow, mergeWindows])
        NSApp.windowsMenu = main.items.last?.submenu
        func applyKeys(_ menu: NSMenu) {
            for item in menu.items {
                if let action = KeyboardAction.all.first(where: { tr($0.title) == item.title }),
                   let custom = preferences.values.browsing.shortcuts?[action.id] {
                    item.keyEquivalent = custom.key
                    var flags: NSEvent.ModifierFlags = []
                    if custom.modifiers & 1 != 0 { flags.insert(.command) }; if custom.modifiers & 2 != 0 { flags.insert(.option) }
                    if custom.modifiers & 4 != 0 { flags.insert(.shift) }; if custom.modifiers & 8 != 0 { flags.insert(.control) }
                    item.keyEquivalentModifierMask = flags
                }
                if let submenu = item.submenu { applyKeys(submenu) }
            }
        }
        applyKeys(main)
        NSApp.mainMenu = main
    }
}
final class BrowserWindowController: NSWindowController, NSWindowDelegate {
    let state: BrowserWindowState
    let store: BrowserStore
    var didClose: (() -> Void)?
    private var quickLinkObservation: AnyCancellable?
    private var windowDragObservation: AnyCancellable?
    private var windowTitleObservation: AnyCancellable?
    private let websitePermissions = WebsitePermissionPresentation()
    init(state: BrowserWindowState, store: BrowserStore, preferences: Preferences) {
        self.state = state; self.store = store
        let size = state.isQuickLink ? NSSize(width: 760, height: 560) : NSSize(width: 1160, height: 780)
        let window = BrowserNativeWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.acceptsMouseMovedEvents = true
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.titleVisibility = .hidden; window.titlebarAppearsTransparent = true; window.isReleasedWhenClosed = false
        if store.isPrivate { window.isRestorable = false }
        window.identifier = NSUserInterfaceItemIdentifier(state.id.uuidString)
        window.minSize = state.isQuickLink ? NSSize(width: 460, height: 350) : NSSize(width: 820, height: 550)
        window.isOpaque = false; window.backgroundColor = .clear
        let content = NSHostingView(rootView: BrowserView(store: store, window: state).environmentObject(preferences))
        content.safeAreaRegions = []
        content.sizingOptions = []
        window.contentView = content
        if let rect = state.savedFrame?.rect {
            let screen = NSScreen.screens.first(where: { $0.visibleFrame.intersection(rect).width >= 100 && $0.visibleFrame.intersection(rect).height >= 100 }) ?? NSScreen.main
            if let bounds = screen?.visibleFrame {
                let size = NSSize(width: min(rect.width, bounds.width), height: min(rect.height, bounds.height))
                window.setFrame(NSRect(x: min(max(rect.minX, bounds.minX), bounds.maxX - size.width),
                    y: min(max(rect.minY, bounds.minY), bounds.maxY - size.height), width: size.width, height: size.height), display: false)
            } else { window.center() }
        } else { window.center() }
        super.init(window: window); window.delegate = self
        updateWindowTitle()
        let activePage = state.$active.map { id -> AnyPublisher<Void, Never> in
            guard !store.isPrivate, let tab = id.flatMap({ store.tabs[$0] }) else {
                return Just(()).eraseToAnyPublisher()
            }
            return tab.$title.combineLatest(tab.$customTitle, tab.$url).map { _ in () }.eraseToAnyPublisher()
        }.switchToLatest().eraseToAnyPublisher()
        windowTitleObservation = Publishers.MergeMany(
            activePage,
            state.$customName.map { _ in () }.eraseToAnyPublisher(),
            state.$spaceID.map { _ in () }.eraseToAnyPublisher(),
            state.$isQuickLink.map { _ in () }.eraseToAnyPublisher(),
            store.$spaces.map { _ in () }.eraseToAnyPublisher(),
            preferences.$currentValues.map(\.language).removeDuplicates().map { _ in () }.eraseToAnyPublisher()
        ).receive(on: DispatchQueue.main).sink { [weak self] in self?.updateWindowTitle() }
        state.presentWebsitePermission = { [weak self] request, page, focused in
            guard let self, self.window === page.window else { return false }
            let useAddress = focused && preferences.values.sidebarVisible && !self.state.sidebarHidden && !self.state.isQuickLink
            let address = useAddress ? self.state.websitePermissionAddressAnchor : nil
            return self.websitePermissions.present(request, for: page, addressAnchor: address)
        }
        state.dismissWebsitePermission = { [weak self] request in self?.websitePermissions.dismiss(request) }
        windowDragObservation = preferences.$currentValues.map(\.enablesFullWidthWindowDrag)
            .combineLatest(state.$isQuickLink, state.$isFullScreen) { enabled, quickLink, fullScreen in
                enabled && !quickLink && !fullScreen
            }
            .removeDuplicates()
            .sink { [weak window] enabled in
                window?.allowsTopPageDrag = enabled
                window?.titlebarSeparatorStyle = enabled ? .none : .automatic
            }
        if state.isQuickLink {
            quickLinkObservation = state.$isQuickLink.dropFirst().sink { [weak window] quickLink in
                guard !quickLink, let window else { return }
                let minimum = NSSize(width: 820, height: 550)
                window.minSize = minimum
                if !window.styleMask.contains(.fullScreen) {
                    window.setContentSize(NSSize(width: max(minimum.width, window.frame.width),
                                                 height: max(minimum.height, window.frame.height)))
                }
            }
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    func windowWillEnterFullScreen(_ notification: Notification) { state.isFullScreen = true }
    func windowDidEnterFullScreen(_ notification: Notification) { state.isFullScreen = true }
    func windowDidExitFullScreen(_ notification: Notification) { state.isFullScreen = false; rememberFrame() }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) { state.isFullScreen = false }
    func windowDidFailToExitFullScreen(_ window: NSWindow) { state.isFullScreen = true }
    func windowDidMove(_ notification: Notification) { rememberFrame() }
    func windowDidResize(_ notification: Notification) { rememberFrame() }
    func windowDidBecomeKey(_ notification: Notification) { state.lastFocusedAt = Date() }
    func windowDidResignKey(_ notification: Notification) { state.cycleIDs = [] }
    func windowWillClose(_ notification: Notification) {
        state.websitePermission?.request.resolve(.dismiss)
        didClose?()
        if store.windows.contains(where: { $0 === state }) {
            store.windows.removeAll { $0 === state }
            store.closeWindow?(state.id)
            store.scheduleSave()
        }
    }
    private func rememberFrame() {
        guard let window, !state.isFullScreen, !window.styleMask.contains(.fullScreen), !state.closing, !store.isQuitting else { return }
        state.savedFrame = SavedWindowFrame(window.frame); store.scheduleSave()
    }
    private func updateWindowTitle() {
        let title = store.windowLabel(state)
        let tab = store.isPrivate ? nil : state.active.flatMap { store.tabs[$0] }
        let page = tab.flatMap { $0.url != "about:blank" ? $0.displayTitle : nil }
            .map { String($0.prefix(100)) }
        let profile = store.isPrivate ? nil : BrowserProfileRegistry.currentName
        let display = [title, profile, page].compactMap { $0 }.joined(separator: " — ")
        if window?.title != display { window?.title = display }
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard !state.groups.isEmpty else { return true }
        store.beginClosingWindow(state)
        return false
    }
}
