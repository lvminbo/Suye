import SwiftUI

enum L {
    static var language = "zh-Hans"
    static func text(_ key: String) -> String {
        guard let path = Bundle.main.path(forResource: language, ofType: "lproj"), let bundle = Bundle(path: path) else { return key }
        return bundle.localizedString(forKey: key, value: key, table: nil)
    }
}
func tr(_ key: String) -> String { L.text(key) }

struct ExternalAppPermission: Codable, Equatable {
    let origin: String
    let scheme: String
    let application: String
}

final class Preferences: ObservableObject {
    @Published private(set) var currentValues: PreferencesData { didSet { apply() } }
    var values: PreferencesData {
        get { currentValues }
        set {
            try? LocalFiles.write(newValue, name: "Preferences.json")
            currentValues = newValue
        }
    }
    func replaceSettings(with settings: PreferencesData) throws {
        try LocalFiles.write(settings, name: "Preferences.json")
        currentValues = settings
    }
    var onChange: (() -> Void)?
    @Published var websiteError: String?
    @Published var cookieExceptionError: String?
    private var cookiePoliciesApplied: WebsiteCookiePolicies?
    private var cookieRequestID = UUID()
    private struct WebsiteCookiePolicies: Equatable {
        let origins: [String]
        let sessionOnly: Bool
    }
    @Published var globalShortcutError: String?
    private static let externalAppPermissionsFile = LocalFiles.directory.appendingPathComponent("ExternalAppPermissions.json")
    @Published private(set) var externalAppPermissions: [ExternalAppPermission]
    func applyWebsitePreferences() {
        guard PBEngine.ready(), let data = try? JSONEncoder().encode(values.websites), var payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        payload["languages"] = values.websites.resolvedLanguages
        let failures = PBEngine.configureWebsites(payload)
        websiteError = failures.isEmpty ? nil : tr("部分网站设置未能应用") + ": " + failures.joined(separator: ", ")
        let policy = WebsiteCookiePolicies(
            origins: Array(Set(values.websites.thirdPartyCookieExceptions?.compactMap(WebsiteOrigin.parse) ?? []).sorted().prefix(200)),
            sessionOnly: values.websites.sessionOnlyCookies == true
        )
        if policy != cookiePoliciesApplied {
            cookiePoliciesApplied = policy
            let id = UUID()
            cookieRequestID = id
            PBEngine.bookmarkRequest(["op": "cookieExceptions", "origins": policy.origins, "sessionOnly": policy.sessionOnly]) { [weak self] response, error in
                guard let self, self.cookieRequestID == id else { return }
                let applied = (response?["result"] as? [String: Any])?["applied"] as? Bool == true
                self.cookieExceptionError = applied ? nil : tr("无法应用此网站的 Cookie 例外")
                if !applied { self.cookiePoliciesApplied = nil }
            }
        }
    }
    @discardableResult
    func updateExternalAppPermissions(_ permissions: [ExternalAppPermission]) -> Bool {
        guard permissions != externalAppPermissions else { return true }
        do {
            // Restoring a previous copy could reinstate a revoked permission.
            try JSONEncoder().encode(permissions).write(to: Self.externalAppPermissionsFile, options: .atomic)
            externalAppPermissions = permissions
            return true
        } catch {
            websiteError = tr("部分网站设置未能应用") + ": " + error.localizedDescription
            return false
        }
    }
    init() {
        externalAppPermissions = (try? JSONDecoder().decode([ExternalAppPermission].self,
            from: Data(contentsOf: Self.externalAppPermissionsFile))) ?? []
        let existing = ["Preferences.json", "Preferences.json.bak", "Session.json", "Session.json.bak", "Library.json", "Library.json.bak"].contains {
            FileManager.default.fileExists(atPath: LocalFiles.directory.appendingPathComponent($0).path)
        }
        var loaded = LocalFiles.read(PreferencesData.self, name: "Preferences.json") ?? PreferencesData()
        if let key = loaded.browsing.shortcuts?["书签与收藏夹"], loaded.browsing.shortcuts?["管理书签…"] == nil {
            loaded.browsing.shortcuts?["管理书签…"] = key
            loaded.browsing.shortcuts?.removeValue(forKey: "书签与收藏夹")
        }
        loaded.browsing.shortcuts = KeyboardAction.migratingFavorites(loaded.browsing.shortcuts)
        loaded.browsing.shortcuts = KeyboardAction.preservingExistingShortcuts(loaded.browsing.shortcuts)
        if OnboardingPolicy.shouldPresent(completed: loaded.onboardingCompleted, existingProfile: existing) {
            loaded.onboardingCompleted = false
            try? LocalFiles.write(loaded, name: "Preferences.json")
        }
        currentValues = loaded
        L.language = loaded.language
    }
    var selectedAppIcon: BrowserAppIcon {
        get { values.selectedAppIcon }
        set { values.appIcon = newValue.rawValue }
    }
    func apply() {
        L.language = values.language
        let name: NSAppearance.Name? = values.theme == "system" ? nil : values.theme == "dark" ? .darkAqua : .aqua
        if NSApp.appearance?.name != name { NSApp.appearance = name.flatMap(NSAppearance.init(named:)) }
        ApplicationIcon.apply(selectedAppIcon)
        onChange?()
    }
}

struct ReaderArticle {
    struct Block {
        let tag: String
        let text: String
    }
    let title: String
    let blocks: [Block]

    init?(result: [AnyHashable: Any]?, fallbackTitle: String) {
        guard let rows = result?["blocks"] as? [[String: String]], !rows.isEmpty else { return nil }
        blocks = rows.prefix(500).compactMap { row in
            guard let tag = row["tag"], let text = row["text"], !text.isEmpty else { return nil }
            return Block(tag: tag, text: String(text.prefix(8_000)))
        }
        guard !blocks.isEmpty else { return nil }
        let title = (result?["title"] as? String) ?? ""
        self.title = title.isEmpty ? fallbackTitle : title
    }
}

final class BrowserTab: NSObject, ObservableObject, Identifiable, PBWebViewDelegate {
    private func permissionWindow(for page: PBWebView, request: PBSitePermissionRequest) -> BrowserWindowState? {
        guard web === page, WebsiteOrigin.parse(url) == request.origin, let store,
              let window = store.previewWindow(for: id) ?? store.owner(of: id),
              window.canShowSitePermission(for: id) else { return nil }
        return window
    }

    func page(_ page: PBWebView, presentSitePermission request: PBSitePermissionRequest) -> Bool {
        guard let store, let window = permissionWindow(for: page, request: request), window.websitePermission == nil,
              window.presentWebsitePermission?(request, page, store.focusedTab(in: window) === self) == true else { return false }
        window.websitePermission = (id, request)
        return true
    }

    func page(_ page: PBWebView, dismissSitePermission request: PBSitePermissionRequest) {
        let window = store?.windows.first { $0.websitePermission?.request === request }
        window?.dismissWebsitePermission?(request)
        window?.websitePermission = nil
    }

    func page(_ page: PBWebView, rememberSitePermission request: PBSitePermissionRequest) -> Bool {
        guard let store, !store.isPrivate, let window = permissionWindow(for: page, request: request) else { return false }
        let kinds = request.kinds.compactMap(WebsitePermission.init(rawValue:))
        guard !kinds.isEmpty, kinds.count == request.kinds.count else { return false }
        var values = store.preferences.values
        for kind in kinds { values.websites.setPolicy("allow", kind: kind, origin: request.origin) }
        do {
            try store.preferences.replaceSettings(with: values)
            return true
        } catch {
            window.showTransientNotice(tr("无法记住此网站的权限"))
            return false
        }
    }

    func page(_ page: PBWebView, allowsExternalApplication application: String, scheme: String, origin: String) -> Bool {
        guard page === web, let store, !store.isPrivate else { return false }
        return store.preferences.externalAppPermissions.contains(.init(origin: origin, scheme: scheme, application: application))
    }

    func page(_ page: PBWebView, rememberExternalApplication application: String, scheme: String, origin: String) {
        guard page === web, WebsiteOrigin.parse(url) == origin,
              let store, !store.isPrivate, store.owner(of: id) != nil || store.previewWindow(for: id) != nil else { return }
        let rule = ExternalAppPermission(origin: origin, scheme: scheme, application: application)
        let permissions = store.preferences.externalAppPermissions
        if !permissions.contains(rule), !store.preferences.updateExternalAppPermissions(permissions + [rule]) {
            (store.previewWindow(for: id) ?? store.owner(of: id))?.showTransientNotice(tr("无法记住此网站的权限"))
        }
    }

    let id: UUID
    @Published var title: String
    @Published var url: String { didSet { if url != oldValue { clearSwitcherThumbnail() } } }
    @Published var loading = false { didSet { if loading { clearSwitcherThumbnail() } } }
    @Published var back = false
    @Published var forward = false
    @Published var failure: String?
    @Published var customTitle: String?
    @Published var pinned = false
    @Published var favoriteID: UUID?
    @Published var contentColorHex: String?
    @Published var customIcon: ResidentIcon?
    @Published var pinnedURL: String?
    @Published var muted = false
    @Published private(set) var playingMedia = false
    var mediaStatus: String? { muted ? tr("已静音") : playingMedia ? tr("正在播放媒体") : nil }
    @Published var zoomOverride: Int?
    @Published var showFind = false
    @Published var findFocusRequest = 0
    @Published var findText = ""
    @Published var findCount = 0
    @Published var findOrdinal = 0
    @Published var pageTranslation: PageTranslationStage = .idle
    @Published var pageTranslationSource: Locale.Language?
    var pageTranslationDocument = UUID()
    var pageTranslationProbePending = false
    private var findIdentifier: Int32 = -1
    private var awaitingFirstMatch = false
    private var findForward = true
    @Published var pageColorHex: String?
    @Published var icon: NSImage?
    private var entryFavicon: (address: String, image: NSImage)?
    private var iconAddress: String?
    @Published var suspended = false
    @Published var readerArticle: ReaderArticle?
    @Published var offersLoginFill = false
    var readerRequest: UUID?
    var pendingSuspend = false
    var pendingReset: String?
    var pendingResidentClose = false
    var pendingArchive = false
    var lastUsedAt = Date()
    var lastSleepProbeAt = Date.distantPast
    var isResidentCopy = false
    var web: PBWebView? { didSet { if oldValue !== web { clearSwitcherThumbnail() } } }
    private var switcherCapture: UUID?
    var switcherThumbnail: NSImage? { store?.switcherThumbnails.object(forKey: id as NSUUID) }

    fileprivate func clearSwitcherThumbnail() {
        switcherCapture = nil
        store?.switcherThumbnails.removeObject(forKey: id as NSUUID)
    }

    // Detached Chromium surfaces can be slow to respond. Ask for the last
    // visible frame before SwiftUI unmounts this page, without waiting for it.
    fileprivate func captureSwitcherThumbnail() {
        guard let web, web.window != nil, !loading, !suspended, !pendingSuspend,
              failure == nil, url != "about:blank" else { return }
        let request = UUID()
        switcherCapture = request
        web.captureThumbnail { [weak self] image in
            guard let self, self.switcherCapture == request, let image else { return }
            self.store?.switcherThumbnails.setObject(image, forKey: self.id as NSUUID)
        }
    }
    var focusOnMount = false
    private var siteAppearanceApplied = false
    weak var store: BrowserStore?
    init(id: UUID = UUID(), url: String = "about:blank", title: String = "") { self.id = id; self.url = url; self.title = title }
    convenience init(resident saved: SavedTab) {
        let address = saved.pinnedURL ?? saved.url
        self.init(id: saved.id, url: address, title: saved.title)
        pinned = true; pinnedURL = address; suspended = true
        customTitle = saved.customTitle; customIcon = saved.customIcon
        lastUsedAt = saved.lastUsedAt ?? Date()
    }
    var displayTitle: String { if let customTitle, !customTitle.isEmpty { return customTitle }; return url == "about:blank" ? tr("新标签页") : title.isEmpty ? (URL(string: url)?.host ?? url) : title }
    var domain: String { url == "about:blank" ? tr("搜索或输入网址") : URL(string: url)?.host ?? url }
    var currentSiteIcon: NSImage? { iconAddress == url ? icon : nil }
    var residentAddress: String? { store?.residentShortcut(for: id)?.url ?? (pinned ? pinnedURL : nil) }
    var residentSiteIcon: NSImage? {
        guard let address = residentAddress else { return nil }
        if let icon, let iconAddress, Self.sameResidentAddress(iconAddress, address) { return icon }
        if let entryFavicon, Self.sameResidentAddress(entryFavicon.address, address) { return entryFavicon.image }
        return nil
    }
    static func sameResidentAddress(_ first: String, _ second: String) -> Bool {
        func canonical(_ address: String) -> String {
            guard var parts = URLComponents(string: address), let scheme = parts.scheme?.lowercased(),
                  ["http", "https"].contains(scheme), let host = parts.host else { return address }
            parts.scheme = scheme; parts.host = host.lowercased()
            if parts.path.isEmpty { parts.path = "/" }
            if parts.port == (scheme == "https" ? 443 : 80) { parts.port = nil }
            return parts.string ?? address
        }
        return canonical(first) == canonical(second)
    }
    func ensureWeb() -> PBWebView {
        if let web { return web }
        suspended = false
        let view = PBWebView(url: url, privateSession: store?.privateSession)
        web = view; view.pageDelegate = self; applyPreferences()
        // CEF can report the initial load inside CreateBrowserSync, before
        // the delegate is attached. Read the live state after the view update.
        DispatchQueue.main.async { [weak self, weak view] in
            guard let self, let view, self.web === view else { return }
            if self.loading != view.isLoading { self.loading = view.isLoading }
            if !view.isLoading {
                self.applySiteAppearance()
                self.detectPageTranslationLanguage()
                self.detectLoginForm()
            }
        }
        return view
    }
    func focusAfterMount(_ page: PBWebView) {
        guard focusOnMount, page.window != nil else { return }
        focusOnMount = false
        DispatchQueue.main.async { [weak self, weak page] in
            guard let self, let page, self.web === page, self.readerArticle == nil, page.window?.isKeyWindow == true,
                  let store = self.store, let window = store.previewWindow(for: self.id) ?? store.owner(of: self.id),
                  !window.showCommand, !window.closing, !self.showFind,
                  store.focusedTab(in: window) === self else { return }
            page.focusPage()
        }
    }
    func requestPageFocus() {
        focusOnMount = true
        if let web { focusAfterMount(web) }
    }
    func applyPreferences() {
        guard let prefs = store?.preferences.values else { return }
        applySiteAppearance()
        web?.setPageZoom(Double(zoomOverride ?? prefs.zoom) / 100)
        web?.setAudioMuted(muted)
        web?.downloadDirectory = prefs.downloadDirectory
        web?.askDownloadLocation = prefs.askDownload
        web?.interfaceLanguage = prefs.language
        web?.previewEnabled = prefs.peek && store?.windows.contains(where: { $0.preview?.id == id }) != true
        web?.previewModifier = prefs.browsing.previewModifier
        web?.setContentColorTracking(prefs.browsing.enabled(.tabPageColor))
        if prefs.resolvedSidebarAppearance.followPage { web?.refreshPageColor() }
    }
    func applySiteAppearance() {
        guard let store, let web else { return }
        let prefs = store.preferences.values
        let origin = WebsiteOrigin.parse(url)
        let rule = store.isPrivate ? nil : origin.flatMap { prefs.siteAppearances?[$0] }
        web.setWebsiteAppearance(rule?.palette.scheme ?? prefs.websites.resolvedAppearance)
        if !store.isPrivate, let origin, rule != nil || siteAppearanceApplied {
            web.applySiteAppearance(origin: origin, css: rule?.css ?? "")
        }
        siteAppearanceApplied = rule != nil
    }
    func navigate(_ address: String) {
        readerArticle = nil; readerRequest = nil
        resetPageTranslation(restore: true)
        url = address; title = ""; failure = nil; pageColorHex = nil; contentColorHex = nil
        stopFind()
        web?.loadURL(address)
        store?.scheduleSave()
    }
    var snapshot: SavedTab {
        SavedTab(id: id, url: url, title: title, customTitle: customTitle, pinned: pinned, pinnedURL: pinnedURL,
                 customIcon: customIcon, favoriteID: favoriteID, contentColorHex: contentColorHex, lastUsedAt: lastUsedAt,
                 openedFromResidentDrag: isResidentCopy ? true : nil, residentPageClosed: pinned && suspended ? true : nil)
    }
    func setZoom(_ percent: Int) {
        zoomOverride = min(300, max(50, percent)); web?.setPageZoom(Double(zoomOverride!) / 100)
    }
    func changeZoom(_ direction: Int) {
        let current = zoomOverride ?? store?.preferences.values.zoom ?? 100
        let levels = [50, 67, 80, 90, 100, 110, 125, 150, 175, 200, 250, 300]
        setZoom(direction > 0 ? levels.first(where: { $0 > current }) ?? 300 : levels.last(where: { $0 < current }) ?? 50)
    }
    func toggleMute() { muted.toggle(); web?.setAudioMuted(muted) }
    var canFindInPage: Bool { web != nil && url != "about:blank" && failure == nil }
    func openFind() {
        guard canFindInPage else { return }
        readerArticle = nil
        findFocusRequest &+= 1
        guard !showFind else { return }
        showFind = true
        find()
    }
    func repeatFind(forward: Bool) {
        guard canFindInPage, !findText.isEmpty else { return }
        readerArticle = nil
        let continuingSearch = showFind
        if !continuingSearch { showFind = true }
        find(forward: forward, next: continuingSearch)
    }
    func find(forward: Bool = true, next: Bool = false) {
        guard showFind, canFindInPage, readerArticle == nil else { return }
        if !next {
            findCount = 0; findOrdinal = 0; awaitingFirstMatch = true
            findForward = forward
        }
        guard !findText.isEmpty else { web?.stopFinding(); return }
        web?.findText(findText, forward: forward, next: next)
    }
    func stopFind() { showFind = false; awaitingFirstMatch = false; findCount = 0; findOrdinal = 0; web?.stopFinding() }
    func page(_ page: PBWebView, findResult identifier: Int32, count: Int32, ordinal: Int32, matchBounds: NSRect, final finalUpdate: Bool) {
        guard page === web, showFind, !findText.isEmpty, identifier >= findIdentifier else { return }
        findIdentifier = identifier
        // Chromium can send partial updates with -1 for an unchanged value.
        if count >= 0 { findCount = Int(count) }
        if ordinal >= 0 { findOrdinal = Int(ordinal) }
        if findOrdinal > 0 { awaitingFirstMatch = false }
        guard finalUpdate, findCount > 0 else { return }
        if findOrdinal == 0, awaitingFirstMatch {
            awaitingFirstMatch = false
            page.findText(findText, forward: findForward, next: true)
        } else if findOrdinal > 0, !matchBounds.isEmpty {
            page.revealFindMatch(matchBounds, query: findText)
        }
    }
    func page(_ page: PBWebView, titleChanged title: String) {
        guard web === page else { return }
        self.title = title
        store?.updateFavoritePageTitle(self)
        store?.updateVisitTitle(self)
        store?.scheduleSave()
    }
    func page(_ page: PBWebView, copyLinkToSelection selection: String, address: String) {
        guard web === page, url == address, let store,
              let link = AddressCopyText.textFragmentLink(address, selection: selection),
              let window = store.previewWindow(for: id) ?? store.owner(of: id) else { return }
        AddressCopy.copy(link, windowID: window.id)
    }
    func page(_ page: PBWebView, translateSelection selection: String, address: String) {
        guard web === page, url == address, !selection.isEmpty, selection.utf8.count <= 2048,
              let store, let window = store.previewWindow(for: id) ?? store.owner(of: id) else { return }
        window.selectionTranslation = selection
    }
    func page(_ page: PBWebView, addressChanged address: String) {
        let previousAddress = url
        url = address
        if PageTranslationLanguage.addressWithoutFragment(previousAddress) != PageTranslationLanguage.addressWithoutFragment(address) {
            resetPageTranslation(restore: true)
            detectPageTranslationLanguage()
        }
        if let window = store?.owner(of: id) {
            if !window.showCommand { window.commandText = "" }
            if previousAddress != address, window.sidebarPausedTab == id { window.sidebarPausedTab = nil }
            if previousAddress != address, window.siteElementPick?.tab === self { store?.cancelSiteElementPick(in: window) }
        }
        if previousAddress != address, let window = store?.previewWindow(for: id) { window.objectWillChange.send() }
        if WebsiteOrigin.parse(previousAddress) != WebsiteOrigin.parse(address) { applySiteAppearance() }
        store?.scheduleSave()
    }
    func page(_ page: PBWebView, loading: Bool, back: Bool, forward: Bool) {
        self.loading = loading; self.back = back; self.forward = forward
        if loading { failure = nil; readerArticle = nil; readerRequest = nil; offersLoginFill = false }
        if !loading {
            applySiteAppearance()
            detectPageTranslationLanguage()
            detectLoginForm()
        }
        if !loading, store?.preferences.values.resolvedSidebarAppearance.followPage == true { page.refreshPageColor() }
        if !loading, store?.preferences.values.browsing.enabled(.tabPageColor) == true { page.setContentColorTracking(true) }
        if !loading, failure == nil, !url.hasPrefix("about:"), !url.hasPrefix("file:"), !url.isEmpty { store?.recordVisit(self) }
    }
    func page(_ page: PBWebView, openURL url: String, preview: Bool) {
        guard let store else { return }
        if store.owner(of: id)?.webApp != nil { store.openInRegularBrowserWindow(url); return }
        if preview && store.preferences.values.peek { store.openPreview(url, from: id) }
        else { store.newTab(url: url, in: store.owner(of: id) ?? store.previewWindow(for: id)) }
    }
    func page(_ page: PBWebView, openLinkAsTab url: String, background: Bool) -> Bool {
        guard page === web, let store, !store.isQuitting, AddressCopyText.isWebLink(url),
              let window = store.owner(of: id) ?? store.previewWindow(for: id), !window.closing else { return false }
        if window.webApp != nil { store.openInRegularBrowserWindow(url); return true }
        store.newTab(url: url, in: window, activate: !background && store.preferences.values.browsing.enabled(.foregroundLinks))
        return true
    }
    func page(_ page: PBWebView, routeWebAppNavigation address: String, canOpenInTab: Bool) -> Bool {
        guard page === web, let store, let app = store.owner(of: id)?.webApp, !app.contains(address) else { return false }
        if canOpenInTab, AddressCopyText.isWebLink(address) {
            DispatchQueue.main.async { [weak store] in store?.openInRegularBrowserWindow(address) }
        }
        return true
    }
    private func detectLoginForm() {
        guard let store, !store.isPrivate, let web, let origin = WebsiteOrigin.parse(url), origin.hasPrefix("https://") else { return }
        let address = url
        web.hasLoginForm { [weak self, weak web] available in
            guard let self, let web, self.web === web, self.url == address, !self.loading else { return }
            self.offersLoginFill = available
        }
    }
    func page(_ page: PBWebView, canOpenLinkInSplit url: String) -> Bool {
        page === web && store?.canOpenLinkInSplit(url, beside: id) == true
    }
    func page(_ page: PBWebView, openLinkInSplit url: String) {
        guard page === web else { return }
        store?.openLinkInSplit(url, beside: id)
    }
    func page(_ page: PBWebView, routeResidentLink url: String, newContext: Bool, background: Bool) -> Bool {
        guard page === web else { return false }
        if !newContext, store?.routeLinkedSplit(url, from: id) == true { return true }
        return store?.openResidentLink(url, from: id, newContext: newContext, background: background) ?? false
    }
    func page(_ page: PBWebView, adoptPopup popup: PBWebView, url: String, background: Bool) -> Bool {
        guard page === web, let store, !store.isQuitting,
              let window = store.owner(of: id) ?? store.previewWindow(for: id), !window.closing else { return false }
        store.adoptPopup(popup, url: url, in: window, background: background)
        return true
    }
    func pageClosed(_ page: PBWebView) {
        guard page === web else { return }
        if let window = store?.owner(of: id), window.sidebarPausedTab == id { window.sidebarPausedTab = nil }
        playingMedia = false
        readerArticle = nil; readerRequest = nil
        resetPageTranslation(restore: false)
        if let window = store?.owner(of: id), window.siteElementPick?.tab === self { store?.cancelSiteElementPick(in: window) }
        web = nil
        if pendingSuspend {
            pendingSuspend = false; suspended = true; loading = false; back = false; forward = false
            if let reset = pendingReset { url = reset; title = "" }; pendingReset = nil
            if pendingResidentClose {
                pendingResidentClose = false
                store?.finishResidentPageClose(id)
            }
            store?.objectWillChange.send(); store?.scheduleSave()
        } else { store?.removeClosedTab(id) }
    }
    func pageCloseCancelled(_ page: PBWebView) {
        pendingArchive = false
        pendingSuspend = false; pendingReset = nil; pendingResidentClose = false
        if let window = store?.owner(of: id) ?? store?.previewWindow(for: id) {
            window.closing = false
            window.closingTabs.removeAll()
            window.closingSnapshot = nil
        }
        store?.finishTabClearRequest(id)
    }
    func suspend(reset: String? = nil, confirmationWindow: NSWindow? = nil) {
        guard !pendingSuspend else { return }
        if let web { pendingReset = reset; pendingSuspend = true; web.closePage(withConfirmationWindow: confirmationWindow) }
        else { suspended = true; if let reset { url = reset; title = "" }; store?.scheduleSave() }
    }
    func pageFocused(_ page: PBWebView) {
        if let window = store?.owner(of: id), window.presentedLayout?.ids.contains(id) == true { window.active = id }
    }
    func page(_ page: PBWebView, mediaPlayingChanged playing: Bool) {
        guard page === web, playingMedia != playing else { return }
        playingMedia = playing
        if let window = store?.owner(of: id) {
            if playing && window.sidebarPausedTab == id { window.sidebarPausedTab = nil }
            else { window.objectWillChange.send() }
        }
    }
    func page(_ page: PBWebView, loadFailed message: String) {
        guard page === web else { return }
        readerArticle = nil; readerRequest = nil
        failure = message
    }
    func page(_ page: PBWebView, colorChanged hex: String) {
        guard BrowserColor.rgb(hex) != nil else { return }; pageColorHex = hex
        if Bundle.main.bundleIdentifier?.hasSuffix(".qa") == true { try? LocalFiles.write(["tab": id.uuidString, "color": hex], name: "LastPageColor.json") }
    }
    func page(_ page: PBWebView, contentColorChanged hex: String) {
        guard page === web, store?.preferences.values.browsing.enabled(.tabPageColor) == true, BrowserColor.rgb(hex) != nil, contentColorHex != hex else { return }
        contentColorHex = hex; store?.objectWillChange.send(); store?.scheduleSave()
    }
    func page(_ page: PBWebView, iconChanged image: NSImage?) {
        guard page === web else { return }
        let address = residentAddress
        let isEntryPage = address.map { Self.sameResidentAddress($0, url) } ?? false
        if let address {
            let entryImage = isEntryPage ? image ?? residentSiteIcon : residentSiteIcon
            if let entryImage { entryFavicon = (address, entryImage) }
        }
        iconAddress = url
        icon = image
        if let image, store?.isPrivate == false, address == nil || isEntryPage {
            let address = url
            Task { @MainActor in WebsiteIconCache.shared.remember(image, for: address) }
        }
    }
    func page(_ page: PBWebView, download path: String, complete: Bool) {
        if complete, !path.isEmpty, store?.completedDownloads.contains(path) == false { store?.completedDownloads.append(path); store?.scheduleSave() }
    }
}
struct FavoriteFolderEditorRequest: Identifiable {
    var id = UUID()
    var folderID: UUID? = nil
    var parentID: UUID? = nil
    var tabID: UUID? = nil
    var isLive = false
}
struct SiteElementPick {
    var id = UUID()
    let tab: BrowserTab
    let origin: String
}
struct BrowserFormTarget: Identifiable {
    let id = UUID()
    let tab: BrowserTab
    let url: String

    func canFill(in window: BrowserWindowState) -> Bool {
        (window.passwordTarget?.id == id || window.addressFillTarget?.id == id) && !window.closing && window.preview == nil &&
            window.active == tab.id && !tab.loading && tab.url == url
    }
}
struct PendingSplit: Equatable {
    let target: UUID
    let edge: SplitEdge
    let placeholder = UUID()
}

struct ClosedBrowserWindow {
    let window: SavedWindow
    let tabs: [SavedTab]
}

final class BrowserWindowState: ObservableObject, Identifiable {
    let id: UUID
    @Published var customName: String?
    @Published var showsWindowRename = false
    var number = 0
    var lastFocusedAt = Date.distantPast
    @Published var groups: [PageLayout] { didSet {
        // Changes to background tabs must not remount the visible Chromium view.
        if let active, oldValue.first(where: { $0.ids.contains(active) }) != currentLayout {
            maximizedPane = nil
            presentationRevision &+= 1
        }
        if let linkedSplit, !groups.contains(linkedSplit) { self.linkedSplit = nil }
    } }
    var savedFrame: SavedWindowFrame?
    @Published var splitFractions: [String: Double] = [:]
    // Measured by the page host after the sidebar and window insets are applied.
    var pageAreaSize: CGSize?
    func fits(_ layout: PageLayout) -> Bool {
        guard let size = pageAreaSize else { return true }
        let minimum = layout.minimumSize
        return minimum.width <= size.width && minimum.height <= size.height
    }
    @Published var spaceID: UUID?
    @Published var tabCollections: [TabCollection] = []
    @Published var inactiveTabsExpanded = false
    @Published var tabCollectionEditor: TabCollection?
    var snapshot: SavedWindow {
        SavedWindow(id: id, groups: groups, active: active, frame: savedFrame, splitFractions: splitFractions,
                    spaceID: spaceID, tabCollections: tabCollections.isEmpty ? nil : tabCollections,
                    name: customName, number: number > 0 ? number : nil)
    }
    func restoreIdentity(from saved: SavedWindow) {
        customName = Self.normalizedName(saved.name ?? "")
        number = saved.number.flatMap { (1...Int(Int32.max)).contains($0) ? $0 : nil } ?? 0
    }
    static func normalizedName(_ name: String) -> String? {
        let label = String(name.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(60))
        return label.isEmpty ? nil : label
    }
    private(set) var presentationRevision: UInt64 = 0
    @Published var active: UUID? { didSet {
        if let sidebarPausedTab, currentLayout?.ids.contains(sidebarPausedTab) == true { self.sidebarPausedTab = nil }
        if maximizedPane != nil && maximizedPane != active { maximizedPane = nil }
        if oldValue != active { lastActiveChanged?(oldValue, active) }
        if let active, active != oldValue { recentIDs.removeAll { $0 == active }; recentIDs.insert(active, at: 0) }
    } }
    var lastActiveChanged: ((UUID?, UUID?) -> Void)?
    private(set) var recentIDs: [UUID] = []
    @Published var cycleIDs: [UUID] = []
    @Published var cycleIndex = 0
    var cycleCandidate: UUID? { cycleIDs.indices.contains(cycleIndex) ? cycleIDs[cycleIndex] : nil }
    var visibleCycleIDs: ArraySlice<UUID> {
        let start = min(max(0, cycleIDs.count - 7), max(0, cycleIndex - 3))
        return cycleIDs.dropFirst(start).prefix(7)
    }
    @Published var selectedSidebarTabs: Set<UUID> = []
    var selectionAnchor: UUID?
    @Published var favoriteFolderEditor: FavoriteFolderEditorRequest?
    @Published var siteAppearanceTab: BrowserTab?
    @Published var siteElementPick: SiteElementPick?
    @Published var websitePermission: (tabID: UUID, request: PBSitePermissionRequest)?
    weak var websitePermissionAddressAnchor: NSView?
    var presentWebsitePermission: ((PBSitePermissionRequest, PBWebView, Bool) -> Bool)?
    var dismissWebsitePermission: ((PBSitePermissionRequest) -> Void)?
    @Published var captureTab: BrowserTab?
    @Published var showsMediaControls = false
    @Published var sidebarPausedTab: UUID?
    @Published var showsTabSearch = false
    @Published var selectionTranslation: String?
    @Published var addressFillTarget: BrowserFormTarget?
    @Published var webAppsRequest: WebAppsRequest?
    @Published var shareQRCode: String?
    @Published var passwordTarget: BrowserFormTarget?
    @Published var linkedSplit: PageLayout?
    @Published var linkReversed = false
    @Published var maximizedPane: UUID? {
        didSet { if oldValue != maximizedPane { presentationRevision &+= 1 } }
    }
    var linkedSource: UUID? {
        guard maximizedPane == nil, let layout = linkedSplit, layout == currentLayout, layout.ids.count == 2 else { return nil }
        return layout.ids[linkReversed ? 1 : 0]
    }
    var linkDirection: String {
        if case .split(true, _, _) = currentLayout { return linkReversed ? "下 → 上" : "上 → 下" }
        return linkReversed ? "右 → 左" : "左 → 右"
    }
    @Published var linkListDraft: String?
    @Published var shelf: BrowserShelf?
    @Published var isQuickLink = false
    var webApp: InstalledWebApp?
    @Published var clearConfirmationBatchID: UUID?
    var clearConfirmationTask: DispatchWorkItem?
    @Published var notice: BrowserStore.Notice?
    @Published var transientNotice: String?
    var transientNoticeTask: DispatchWorkItem?
    func showTransientNotice(_ text: String) {
        transientNoticeTask?.cancel(); clearConfirmationTask?.cancel(); clearConfirmationBatchID = nil
        transientNotice = text
        let task = DispatchWorkItem { [weak self] in self?.transientNotice = nil }
        transientNoticeTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: task)
    }
    @Published var showCopyConfirmation = false
    var copyConfirmationTask: DispatchWorkItem?
    func confirmCopy() {
        copyConfirmationTask?.cancel(); showCopyConfirmation = true
        let task = DispatchWorkItem { [weak self] in self?.showCopyConfirmation = false }
        copyConfirmationTask = task; DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: task)
    }
    @Published var sidebarHidden = false
    @Published var isFullScreen = false
    var draggingSidebarButton = false
    @Published var floatingSidebar = false
    @Published var sidebarHovered = false
    var sidebarPointerKnown = false
    var sidebarCollapsedDuringResize = false
    var sidebarRevealTask: DispatchWorkItem?
    func updateSidebarPointer(inside: Bool) {
        guard !sidebarCollapsedDuringResize else { return }
        guard !sidebarPointerKnown || sidebarHovered != inside else { return }
        sidebarPointerKnown = true; sidebarHovered = inside; sidebarRevealTask?.cancel()
        let task = DispatchWorkItem { [weak self] in self?.floatingSidebar = inside }
        sidebarRevealTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + (inside ? 0.18 : 0.40), execute: task)
    }
    @Published var showCommand = false
    @Published var commandText = ""
    @Published var commandEditsCurrent = false
    @Published var commandMode = false
    @Published var pendingSplit: PendingSplit? {
        didSet { if oldValue != pendingSplit { presentationRevision &+= 1 } }
    }
    @Published var commandFocusRequest = 0
    @Published var library: String?
    @Published var showBookmarks = false
    @Published var favoriteReveal: FavoriteReveal?
    @Published private(set) var tabRevealRequest: UInt64 = 0
    func requestTabReveal() { tabRevealRequest &+= 1 }
    @Published var showDownloads = false
    @Published var downloadPulse = 0
    @Published var downloadFlights: [DownloadFlight] = []
    @Published var hasUnseenDownloads = false
    @Published var preview: BrowserTab?
    var previewSourceID: UUID?
    var undoPreviewCloseID: UUID?
    var closing = false
    var closingTabs: [UUID] = []
    var closingSnapshot: ClosedBrowserWindow?
    init(id: UUID = UUID(), groups: [PageLayout] = [], active: UUID? = nil) { self.id = id; self.groups = groups; self.active = active; recentIDs = active.map { [$0] } ?? [] }
    var ids: [UUID] { groups.flatMap(\.ids) }
    var currentLayout: PageLayout? { active.flatMap { id in groups.first { $0.ids.contains(id) } } }
    func canShowSitePermission(for tabID: UUID) -> Bool {
        guard !closing else { return false }
        if let preview { return preview.id == tabID }
        return presentedLayout?.ids.contains(tabID) == true
    }
    var presentedLayout: PageLayout? {
        if let maximizedPane, pendingSplit == nil { return .page(maximizedPane) }
        guard let layout = currentLayout, let pendingSplit,
              layout.ids.contains(pendingSplit.target), layout.ids.count < 4 else { return currentLayout }
        return layout.inserting(pendingSplit.placeholder, beside: pendingSplit.target, edge: pendingSplit.edge)
    }
    func remove(_ id: UUID) {
        guard ids.contains(id) else { return }
        let previous = ids, index = previous.firstIndex(of: id) ?? 0
        groups = groups.compactMap { $0.removing(id) }
        recentIDs.removeAll { $0 == id }; cycleIDs = []
        selectedSidebarTabs.remove(id)
        if selectionAnchor == id { selectionAnchor = nil }
        if active == id { let remaining = ids; active = remaining.isEmpty ? nil : remaining[min(index, remaining.count - 1)] }
    }
}
final class BrowserStore: ObservableObject {
    struct Notice: Identifiable {
        let id = UUID()
        let title: String
        var explanation: String? = nil
        var detail: String? = nil
        var symbol = "exclamationmark.triangle"

        static func saveFailure(_ detail: String) -> Self {
            Self(title: tr("无法保存本地资料"), explanation: tr("最近的更改可能未写入磁盘。"), detail: detail)
        }
    }

    let preferences: Preferences
    fileprivate let switcherThumbnails: NSCache<NSUUID, NSImage> = {
        let cache = NSCache<NSUUID, NSImage>()
        cache.countLimit = 7
        return cache
    }()
    @Published var tabs: [UUID: BrowserTab] = [:]
    @Published var windows: [BrowserWindowState] = [] { didSet {
        var assigned = Set<Int>()
        for window in windows {
            if window.number == 0 || !assigned.insert(window.number).inserted {
                nextWindowNumber += 1
                window.number = nextWindowNumber
                assigned.insert(window.number)
            }
            nextWindowNumber = max(nextWindowNumber, window.number)
            trackTabActivity(window)
        }
    } }
    private var nextWindowNumber = 0
    @Published private(set) var spaces: [BrowserSpace] = []
    @Published private(set) var savedTabCollections: [SavedTabCollection] = []
    @Published var bookmarks: [Bookmark] = [] { didSet { searchRevision.bookmarks &+= 1; libraryRevision &+= 1 } }
    @Published var history: [HistoryEntry] = [] { didSet { searchRevision.history &+= 1; libraryRevision &+= 1 } }
    private(set) var searchRevision = LibrarySearchRevision()
    @Published private(set) var libraryRevision: UInt64 = 0
    let librarySearch = LibrarySearchService()
    let bookmarkService = ChromiumBookmarks()
    var showBookmarkEditor: ((String, String) -> Void)?
    var showBookmarkManager: (() -> Void)?
    private let persistenceQueue = DispatchQueue(label: "app.suye.persistence", qos: .utility)
    private var savedLibraryRevision: UInt64?
    @Published var downloads: [BrowserDownload] = []
    @Published var pendingDownloadActions: Set<UUID> = []
    @Published var pendingDownloadRemovals: [UUID: UUID] = [:]
    var removedDownloadKeys: Set<DownloadUpdateKey> = []
    var downloadPolls: [UUID: DispatchWorkItem] = [:]
    @Published var closedTabs: [ClosedTab] = []
    @Published private(set) var installedWebApps: [InstalledWebApp] = []
    @Published private(set) var webAppError: String?
    @Published private(set) var closedWindows: [ClosedBrowserWindow] = []
    @Published var archivedTabs: [ArchivedTab] = []
    @Published private(set) var savedSplits: [SavedSplit] = []
    @Published private(set) var readingList: [ReadingItem] = []
    @Published private(set) var feeds: [FeedSubscription] = []
    @Published var clearedTabBatches: [ClearedTabsBatch] = []
    @Published var pendingTabClears: [UUID: PendingTabClear] = [:]
    @Published var shortcuts = BrowserShortcut.defaults
    @Published var favoriteFolders: [FavoriteFolder] = []
    @Published var liveFolderContent: [UUID: LiveFolderContent] = [:]
    @Published var gitHubAccessRevision: UInt64 = 0
    var liveFolderRetryAfter: Date?
    @Published var extensions: [ImportedExtension] = []
    @Published var completedDownloads: [String] = []
    @Published var residentOrder: [ResidentReference] = []
    @Published var draggingShortcutID: UUID?
    @Published var dragPreview: TabDragPreviewState?
    @Published var draggingID: UUID?
    @Published var message: Notice?
    var createWindow: ((BrowserWindowState) -> Void)?
    var closeWindow: ((UUID) -> Void)?
    var activateWindow: ((UUID) -> Void)?
    var minimizeWindow: ((UUID) -> Void)?
    var requestWindowClose: ((UUID) -> Void)?
    var pageCloseConfirmationWindow: ((UUID) -> NSWindow?)?
    var showSettings: (() -> Void)?
    var showTabSettings: (() -> Void)?
    var showAppearanceSettings: (() -> Void)?
    var showExtensionSettings: (() -> Void)?
    var restartApplication: (() -> Void)?
    @Published var extensionRestartNeeded = false
    let loadedExtensionIDs: Set<String>
    let isPrivate: Bool
    let isGuest: Bool
    var privateWindowTitle: String { isGuest ? "访客窗口" : "无痕窗口" }
    lazy var privateSession: PBPrivateSession? = isPrivate ? PBPrivateSession() : nil
    var pinnedExtensions: [ImportedExtension] { extensions.filter { $0.enabled != false && $0.pinnedToAddressBar == true } }
    func setBookmarkAddressBarIconVisible(_ visible: Bool) {
        preferences.values.bookmarkPinnedToAddressBar = visible
        if !visible { windows.forEach { $0.showBookmarks = false } }
    }
    func setExtensionPinned(_ id: String, pinned: Bool) {
        guard let index = extensions.firstIndex(where: { $0.id == id }) else { return }
        var setting = ExtensionSettings(extensions[index])
        setting.pinnedToAddressBar = pinned
        setExtensionSettings(setting, for: id)
    }
    func setExtensionEnabled(_ id: String, enabled: Bool) {
        guard let index = extensions.firstIndex(where: { $0.id == id }) else { return }
        var setting = ExtensionSettings(extensions[index])
        setting.enabled = enabled
        setExtensionSettings(setting, for: id)
    }
    private func setExtensionSettings(_ setting: ExtensionSettings, for id: String) {
        var settings = preferences.values.extensionSettings ?? [:]
        settings[id] = setting
        var next = preferences.values
        next.extensionSettings = settings
        do {
            try preferences.replaceSettings(with: next)
        } catch {
            message = .saveFailure(error.localizedDescription)
            return
        }
        applyExtensionSettings()
        saveNow()
    }
    func applyExtensionSettings() {
        let records = ExtensionSettings.applying(preferences.values.extensionSettings, to: extensions)
        if records.map({ $0.enabled != false }) != extensions.map({ $0.enabled != false }) {
            extensionRestartNeeded = true
        }
        if records != extensions { extensions = records }
        if !preferences.values.showsBookmarkAddressBarIcon { windows.forEach { $0.showBookmarks = false } }
    }
    @discardableResult func recordImportedExtensions(_ records: [ImportedExtension]) -> Bool {
        guard !records.isEmpty else { return true }
        guard !isPrivate, !isQuitting else { return false }
        let previous = extensions
        for var record in records {
            if let existing = extensions.first(where: { $0.id == record.id }) {
                record.pinnedToAddressBar = existing.pinnedToAddressBar
                record.enabled = existing.enabled
            }
            extensions.removeAll { $0.id == record.id }
            extensions.append(record)
        }
        guard saveNow() else { extensions = previous; return false }
        extensionRestartNeeded = true
        return true
    }
    private var saveTask: DispatchWorkItem?
    private var undoStack: [[SavedWindow]] = []
    var isQuitting = false
    init(preferences: Preferences, isPrivate: Bool = false, isGuest: Bool = false) {
        self.preferences = preferences
        self.isGuest = isGuest
        self.isPrivate = isPrivate || isGuest
        if self.isPrivate {
            loadedExtensionIDs = []
            shortcuts = []
            return
        }
        let session = LocalFiles.read(BrowserSession.self, name: "Session.json")
        let records = ExtensionSettings.applying(preferences.values.extensionSettings, to: session?.extensions ?? [])
        let paths = Set(ExtensionInstaller.activePaths(records))
        loadedExtensionIDs = Set(records.filter { record in
            guard let folder = record.folder else { return false }
            return paths.contains(LocalFiles.directory.appendingPathComponent("Extensions").appendingPathComponent(folder).path)
        }.map(\.id))
        if let saved = session, saved.version == 1 {
            var spaceIDs = Set<UUID>()
            spaces = (saved.spaces ?? []).filter { !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && spaceIDs.insert($0.id).inserted }
            savedTabCollections = (saved.tabCollections ?? []).filter { !$0.urls.isEmpty }
            let library = saved.libraryStoredSeparately == true ? LocalFiles.read(BrowserLibrary.self, name: "Library.json") : nil
            bookmarks = library?.bookmarks ?? saved.bookmarks; history = library?.history ?? saved.history
            if library != nil { savedLibraryRevision = libraryRevision }
            downloads = (saved.downloads ?? []).map { item in
                var item = item
                if item.status == .running || item.status == .paused {
                    item.status = .failed
                    item.failure = "下载因应用退出而中断"
                }
                // Persisted IDs become candidates for an exact Chromium lookup.
                // They may no longer identify a resumable transfer.
                item.restartResumeIdentity = item.status == .failed && item.received > 0 && !item.path.isEmpty && item.resumable != false
                    ? (item.liveIdentity ?? item.restartResumeIdentity) : nil
                item.engineID = nil
                item.engineStartMilliseconds = nil
                item.resumable = nil
                return item
            }
            shortcuts = saved.shortcuts ?? BrowserShortcut.defaults
            favoriteFolders = FavoriteFolder.repaired(saved.favoriteFolders ?? [])
            let folderIDs = Set(favoriteFolders.map(\.id))
            for index in shortcuts.indices {
                if let folderID = shortcuts[index].folderID, !folderIDs.contains(folderID) { shortcuts[index].folderID = nil }
            }
            extensions = records
            residentOrder = saved.residentOrder ?? []
            if shortcuts.contains(where: { $0.importedFromArc == true && $0.favoriteRow != true }) {
                removeBuiltInShortcuts()
            }
            closedTabs = Array((saved.closedTabs ?? []).suffix(30))
            archivedTabs = Array((saved.archivedTabs ?? []).suffix(500))
            savedSplits = Array((saved.savedSplits ?? []).prefix(100))
            readingList = Array((saved.readingList ?? []).prefix(500))
            feeds = Array((saved.feeds ?? []).prefix(20))
            clearedTabBatches = saved.clearedTabBatches ?? []
            if preferences.values.resolvedLaunchMode == .restore {
                // Discard old uncommitted new-tab placeholders, preserving named/pinned pages.
                let placeholders = Set(saved.tabs.filter { $0.url == "about:blank" && $0.customTitle == nil && $0.pinned != true && $0.favoriteID == nil }.map(\.id))
                for tab in saved.tabs where !placeholders.contains(tab.id) {
                    let item = BrowserTab(id: tab.id, url: tab.url, title: tab.title)
                    item.customTitle = tab.customTitle
                    item.customIcon = tab.customIcon
                    item.pinned = tab.pinned ?? false
                    item.suspended = item.pinned && tab.residentPageClosed == true
                    item.favoriteID = tab.favoriteID
                    item.contentColorHex = tab.contentColorHex
                    item.lastUsedAt = tab.lastUsedAt ?? Date()
                    item.isResidentCopy = tab.openedFromResidentDrag == true
                    item.pinnedURL = tab.pinnedURL ?? (item.pinned ? tab.url : nil)
                    if item.pinned && preferences.values.websites.resetPinnedOnStartup, let original = item.pinnedURL {
                        item.url = original
                        item.title = ""
                    }
                    restoreFavoriteTitle(for: item)
                    item.store = self
                    tabs[item.id] = item
                }
                for window in saved.windows {
                    let pruned = window.groups.compactMap { layout -> PageLayout? in
                        placeholders.reduce(Optional(layout)) { $0?.removing($1) }
                    }
                    let valid = pruned.filter { $0.ids.count <= 4 && Set($0.ids).count == $0.ids.count && $0.ids.allSatisfy { tabs[$0] != nil } }
                    if !valid.isEmpty || window.groups.isEmpty || window.groups.contains(where: { $0.ids.contains(where: placeholders.contains) }) {
                        let active = window.active.flatMap { id in valid.contains(where: { $0.ids.contains(id) }) ? id : nil }
                            ?? valid.lazy.flatMap(\.ids).first { tabs[$0]?.suspended == false }
                        let state = BrowserWindowState(id: window.id, groups: valid, active: active)
                        state.restoreIdentity(from: window)
                        state.spaceID = window.spaceID.flatMap { spaceIDs.contains($0) ? $0 : nil }
                        state.tabCollections = TabCollection.repaired(window.tabCollections ?? [], eligible: Set(valid.flatMap(\.ids)))
                        if valid.isEmpty { openAddress(in: state, newTab: true) }
                        state.savedFrame = window.frame; state.splitFractions = window.splitFractions ?? [:]
                        windows.append(state)
                    }
                }
            }
            // Older sessions stored user-pinned tiles only among their open pages.
            let residents = saved.residentTabs ?? saved.tabs.filter { $0.pinned == true && $0.favoriteID == nil }
            let linkedShortcutIDs = Set(shortcuts.compactMap(\.openedTabID))
            for item in residents where !linkedShortcutIDs.contains(item.id) && owner(of: item.id) == nil {
                let tab = BrowserTab(resident: item)
                tab.store = self; tabs[tab.id] = tab
            }
        }
        if session == nil, let library = LocalFiles.read(BrowserLibrary.self, name: "Library.json") {
            bookmarks = library.bookmarks; history = library.history; savedLibraryRevision = libraryRevision
        }
        if let first = windows.first { ensureFavoriteTabs(in: first) }
        restoreShortcutTabs()
        let recovery = LocalFiles.recoveryNotices
        if !recovery.isEmpty {
            message = Notice(title: tr("部分本地资料无法读取"),
                             explanation: tr("Suye 已保留现有文件，并尝试读取备份。"),
                             detail: recovery.joined(separator: "\n"), symbol: "externaldrive.badge.exclamationmark")
        }
    }
    func owner(of id: UUID) -> BrowserWindowState? { windows.first { $0.ids.contains(id) } }
    func backgroundMediaTab(in window: BrowserWindowState) -> BrowserTab? {
        guard !window.closing, !window.isQuickLink else { return nil }
        let visible = Set(window.currentLayout?.ids ?? [])
        let background = window.ids.filter { !visible.contains($0) }
        let playing = Set(background.filter { tabs[$0]?.playingMedia == true && tabs[$0]?.web != nil })
        if let first = playing.first { return tabs[window.recentIDs.first(where: playing.contains) ?? first] }
        guard let id = window.sidebarPausedTab, background.contains(id), let tab = tabs[id], tab.web != nil else { return nil }
        return tab
    }
    func setSiteAppearance(_ appearance: SiteAppearance, origin: String) {
        guard !isPrivate, !isQuitting, WebsiteOrigin.parse(origin) == origin, appearance.hasValidCustomStyle else { return }
        var rules = preferences.values.siteAppearances ?? [:]
        let updated = appearance.isEmpty ? nil : appearance
        guard rules[origin] != updated else { return }
        rules[origin] = updated
        preferences.values.siteAppearances = rules.isEmpty ? nil : rules
        for tab in tabs.values where WebsiteOrigin.parse(tab.url) == origin { tab.applySiteAppearance() }
    }
    func beginSiteElementPick(in window: BrowserWindowState) {
        guard let request = window.siteElementPick else { return }
        guard !isPrivate, !window.closing, owner(of: request.tab.id) === window, window.active == request.tab.id,
              WebsiteOrigin.parse(request.tab.url) == request.origin, let web = request.tab.web, !web.isLoading else {
            cancelSiteElementPick(in: window)
            return
        }
        let id = request.id
        let origin = request.origin
        web.focusPage()
        web.pickSiteElement(origin: origin) { [weak self, weak window, weak web] selector in
            guard let self, let window, let request = window.siteElementPick, request.id == id else { return }
            window.siteElementPick = nil
            guard let web, request.tab.web === web, self.owner(of: request.tab.id) === window,
                  window.active == request.tab.id, WebsiteOrigin.parse(request.tab.url) == origin,
                  let selector, SiteAppearance.isSafeSelector(selector) else { return }
            var appearance = self.preferences.values.siteAppearances?[origin] ?? SiteAppearance()
            guard appearance.hiddenSelectors.count < SiteAppearance.maximumHiddenElements,
                  !appearance.hiddenSelectors.contains(selector) else { return }
            appearance.hiddenSelectors.append(selector)
            self.setSiteAppearance(appearance, origin: origin)
        }
    }
    func cancelSiteElementPick(in window: BrowserWindowState) {
        let request = window.siteElementPick
        window.siteElementPick = nil
        request?.tab.web?.cancelSiteElementPick()
    }
    private func trackTabActivity(_ window: BrowserWindowState) {
        guard window.lastActiveChanged == nil else { return }
        window.lastActiveChanged = { [weak self, weak window] old, new in
            guard let self else { return }
            let now = Date()
            if let old, let tab = self.tabs[old] {
                tab.lastUsedAt = now
                if let window, !self.isPrivate, !self.isQuitting, !window.closing,
                   window.currentLayout?.ids.contains(old) != true {
                    tab.captureSwitcherThumbnail()
                }
            }
            if let new, let tab = self.tabs[new] {
                tab.lastUsedAt = now
                tab.clearSwitcherThumbnail()
            }
        }
    }
    func focusedTab(in window: BrowserWindowState) -> BrowserTab? { window.preview ?? window.active.flatMap { tabs[$0] } }

    func windowLabel(_ window: BrowserWindowState) -> String {
        let number = String(format: tr("窗口 %lld"), Int64(window.number))
        let context = isPrivate ? tr(privateWindowTitle)
            : window.webApp?.title ?? (window.isQuickLink ? tr("临时浏览窗口") : space(for: window.spaceID)?.title)
        return [window.customName, isPrivate || window.customName == nil ? context : nil, number]
            .compactMap { $0 }.joined(separator: " · ")
    }

    func renameWindow(_ window: BrowserWindowState, to name: String) {
        guard !isQuitting, !window.closing, !window.isQuickLink, windows.contains(where: { $0 === window }),
              window.customName != BrowserWindowState.normalizedName(name) else { return }
        window.customName = BrowserWindowState.normalizedName(name)
        scheduleSave()
    }

    var switchableWindows: [BrowserWindowState] {
        windows.filter { !$0.closing && !$0.isQuickLink }.sorted { $0.number < $1.number }
    }

    private func windowsToMerge(into target: BrowserWindowState) -> [BrowserWindowState] {
        let candidates = switchableWindows.filter { $0.webApp == nil }
        guard !isQuitting, candidates.contains(where: { $0 === target }),
              candidates.allSatisfy({ window in
                  pendingTabClears[window.id] == nil && pageCloseConfirmationWindow?(window.id)?.attachedSheet == nil &&
                  (window.ids + (window.preview.map { [$0.id] } ?? [])).allSatisfy { id in
                      guard let tab = tabs[id] else { return false }
                      return !tab.pendingResidentClose && !tab.pendingSuspend && !tab.pendingArchive && tab.pendingReset == nil
                  }
              }) else { return [] }
        return candidates.filter { $0 !== target }
    }

    func canMergeAllWindows(into target: BrowserWindowState) -> Bool {
        !windowsToMerge(into: target).isEmpty
    }

    func mergeAllWindows(into target: BrowserWindowState) {
        let sources = windowsToMerge(into: target)
        guard !sources.isEmpty else { return }
        let groups = sources.flatMap { source in
            source.groups + (source.preview.map { [PageLayout.page($0.id)] } ?? [])
        }
        let moving = groups.flatMap(\.ids)
        let combined = target.ids + moving + (target.preview.map { [$0.id] } ?? [])
        guard Set(combined).count == combined.count else { return }

        captureLayout()
        finishTabCycle(activate: false)
        for id in moving { tabs[id]?.web?.removeFromSuperview() }
        for source in sources {
            let keys = Set(source.groups.flatMap(\.dividerKeys))
            target.splitFractions.merge(source.splitFractions.filter { keys.contains($0.key) }) { current, _ in current }
            target.tabCollections += tabCollections(in: source)
        }
        target.groups += groups
        if target.active == nil { target.active = sources.compactMap(\.active).first ?? target.ids.first }
        if !target.ids.isEmpty { dismissAddress(in: target, refocusPage: false) }

        let removed = Set(sources.map(\.id))
        windows.removeAll { removed.contains($0.id) }
        for source in sources {
            let preview = source.preview
            source.preview = nil
            source.previewSourceID = nil
            source.groups = []
            source.active = nil
            preview?.applyPreferences()
            closeWindow?(source.id)
        }
        activateWindow?(target.id)
        focusedTab(in: target)?.requestPageFocus()
        scheduleSave()
    }

    func openTabCount(in window: BrowserWindowState) -> Int {
        let selected = Set(window.recentIDs)
        return window.ids.filter { id in
            guard let tab = tabs[id], !tab.pinned || !tab.suspended else { return false }
            // Fixed entries can have a layout slot before anyone opens their page.
            return tab.favoriteID == nil || tab.web != nil || selected.contains(id)
        }.count
    }
    func previewWindow(for id: UUID) -> BrowserWindowState? { windows.first { $0.preview?.id == id } }
    func splitLinks(in window: BrowserWindowState) -> [String]? {
        guard window.preview == nil, let ids = window.currentLayout?.ids, ids.count > 1 else { return nil }
        let urls = ids.compactMap { tabs[$0]?.url }.filter(AddressCopyText.isWebLink)
        guard urls.count == ids.count else { return nil }
        return urls.map(AddressCopyText.cleanLink)
    }
    private func previousSplitTab(in window: BrowserWindowState) -> UUID? {
        guard !window.isQuickLink, !window.closing, window.preview == nil, window.pendingSplit == nil,
              pendingTabClears[window.id] == nil, let active = window.active, window.currentLayout == .page(active) else { return nil }
        let grouped = Set(window.tabCollections.flatMap(\.members))
        func eligible(_ id: UUID) -> Bool {
            guard !grouped.contains(id), !isResidentTab(id), let tab = tabs[id] else { return false }
            return !tab.pendingArchive && !tab.pendingSuspend && window.groups.contains(.page(id))
        }
        guard eligible(active), let previous = window.recentIDs.first(where: { $0 != active && eligible($0) }),
              window.fits(.split(vertical: false, first: .page(active), second: .page(previous))),
              canDrop(previous, action: .split(target: active, edge: .right)) else { return nil }
        return previous
    }
    func commandAvailable(_ command: BrowserCommand, in window: BrowserWindowState) -> Bool {
        if isPrivate && [.history, .bookmarks, .restoreClosed, .restoreCleared, .restoreDeduplicated, .archive].contains(command) { return false }
        if isPrivate && command == .manageExtensions { return false }
        if window.isQuickLink && [.toggleSidebar, .splitRight, .splitBottom, .detach, .pin, .toggleFavorite].contains(command) { return false }
        let tab = focusedTab(in: window)
        switch command {
        case .savedSplits, .readingList, .feeds:
            return !isPrivate && !window.closing && window.preview == nil && !window.isQuickLink
        case .saveSplit:
            return commandAvailable(.savedSplits, in: window) && window.pendingSplit == nil &&
                window.currentLayout.map { $0.ids.count > 1 && $0.ids.allSatisfy { tabs[$0].map { AddressCopyText.isWebLink($0.url) } == true } } == true
        case .saveToReadingList:
            return !isPrivate && !window.closing && tab.map { AddressCopyText.isWebLink($0.url) } == true
        case .pictureInPicture, .playPauseMedia:
            return !window.closing && tab?.web != nil && tab?.loading == false
        case .splitSelection:
            return selectedSplit(in: window) != nil
        case .splitPrevious: return previousSplitTab(in: window) != nil
        case .reverseSplitLinks: return window.linkedSource != nil && commandAvailable(.toggleSplitLinks, in: window)
        case .togglePaneZoom, .focusNextPane, .focusPreviousPane, .equalizeSplit, .flipSplit, .separateSplit, .unsplit, .gridSplit:
            return !window.closing && window.preview == nil && window.pendingSplit == nil &&
                (window.currentLayout?.ids.count ?? 0) >= (command == .gridSplit ? 4 : 2)
        case .swapSplitPanes, .toggleSplitLinks:
            return window.maximizedPane == nil && !window.closing && window.preview == nil && window.pendingSplit == nil && window.currentLayout?.ids.count == 2
        case .openLinkList:
            return !window.closing && !window.isQuickLink && window.preview == nil && pageCloseConfirmationWindow?(window.id)?.attachedSheet == nil
        case .readerMode:
            return !window.closing && window.preview == nil && tab.map { $0.readerArticle != nil || ($0.web != nil && !$0.loading && $0.failure == nil && $0.readerRequest == nil && AddressCopyText.isWebLink($0.url)) } == true
        case .promotePreview: return window.preview != nil && !window.closing
        case .copyURL: return tab?.url != nil && tab?.url != "about:blank"
        case .copyCleanURL: return tab.map { AddressCopyText.isWebLink($0.url) } ?? false
        case .copySplitLinks: return splitLinks(in: window) != nil
        case .capturePage: return tab?.web != nil && tab?.loading == false && tab?.url != "about:blank" && window.captureTab == nil
        case .fillPassword:
            return !isPrivate && !window.closing && window.preview == nil && window.passwordTarget == nil &&
                tab?.web != nil && tab?.loading == false && tab.flatMap { WebsiteOrigin.parse($0.url) }?.hasPrefix("https://") == true
        case .restoreClosed: return !closedTabs.isEmpty
        case .clearTabs: return !window.closing && pendingTabClears[window.id] == nil && !ordinaryTabIDs(in: window).isEmpty
        case .deduplicateTabs: return !window.closing && pendingTabClears[window.id] == nil && draggingID == nil && draggingShortcutID == nil
        case .restoreDeduplicated: return canRestoreClearedTabs(in: window, deduplicated: true)
        case .restoreCleared: return canRestoreClearedTabs(in: window)
        case .revealTab:
            return !window.closing && !window.isQuickLink && window.preview == nil && draggingID == nil &&
                (tab?.favoriteID != nil || window.active.map { !isResidentTab($0) } == true)
        case .resetPinned:
            guard let tab, let address = tab.residentAddress else { return false }
            return !BrowserTab.sameResidentAddress(tab.url, address)
        case .detach: return window.ids.count > 1 && window.preview == nil
        case .splitRight, .splitBottom: return window.preview == nil && (window.currentLayout?.ids.count ?? 4) < 4 && window.active != nil
        case .pin: return window.preview == nil && tab != nil && tab?.url != "about:blank"
        case .toggleFavorite:
            guard !window.closing, window.preview == nil, let tab else { return false }
            return tab.favoriteID != nil || canDropFavorite(tab.id, in: window.id, before: nil)
        case .find: return !window.closing && tab?.canFindInPage == true
        case .printPage, .mute, .developerTools, .zoomIn, .zoomOut, .resetZoom: return tab != nil && tab?.url != "about:blank"
        default: return true
        }
    }
    func performCommand(_ command: BrowserCommand, in window: BrowserWindowState) {
        guard commandAvailable(command, in: window) else { return }
        if command == .copyURL || command == .copyCleanURL {
            if let url = focusedTab(in: window)?.url {
                AddressCopy.copy(command == .copyCleanURL ? AddressCopyText.cleanLink(url) : url, windowID: window.id)
            }
            return
        }
        let openingSplit = command == .splitRight || command == .splitBottom
        dismissAddress(in: window, refocusPage: !openingSplit && command != .find)
        let tab = focusedTab(in: window)
        switch command {
        case .copyURL, .copyCleanURL: break
        case .savedSplits: window.shelf = .savedSplits
        case .readingList: window.shelf = .readingList
        case .feeds: window.shelf = .feeds
        case .saveSplit: window.shelf = .saveSplit
        case .saveToReadingList:
            if let tab {
                saveToReadingList(tab)
                window.showTransientNotice(tr("已加入稍后阅读"))
            }
        case .pictureInPicture:
            tab?.web?.toggleVideoPictureInPicture { [weak window] changed in
                if !changed { window?.showTransientNotice(tr("此网页的视频无法进入画中画")) }
            }
        case .playPauseMedia:
            tab?.web?.togglePageMediaPlayback { [weak window] changed in
                if !changed { window?.showTransientNotice(tr("此网页没有可控制的媒体")) }
            }
        case .focusNextPane, .focusPreviousPane:
            guard let ids = window.currentLayout?.ids, let active = window.active, let index = ids.firstIndex(of: active) else { return }
            let step = command == .focusNextPane ? 1 : -1
            selectTab(ids[(index + step + ids.count) % ids.count], resetResidentOnOpen: false)
        case .flipSplit, .gridSplit, .separateSplit, .swapSplitPanes:
            rearrangeSplit(command, in: window)
        case .splitSelection:
            splitSelectedTabs(in: window)
        case .equalizeSplit:
            if let layout = window.currentLayout {
                var fractions = window.splitFractions
                for key in layout.dividerKeys { fractions.removeValue(forKey: key) }
                fractions.merge(layout.evenFractions(in: window.pageAreaSize)) { _, value in value }
                guard fractions != window.splitFractions else { return }
                captureLayout()
                window.splitFractions = fractions
                scheduleSave()
            }
        case .splitPrevious:
            if let active = window.active, let previous = previousSplitTab(in: window) {
                split(previous, beside: active, edge: .right)
                selectTab(active, resetResidentOnOpen: false)
            }
        case .togglePaneZoom:
            window.maximizedPane = window.maximizedPane == nil ? window.active : nil
            tab?.requestPageFocus()
        case .reverseSplitLinks:
            window.linkReversed.toggle()
            window.showTransientNotice(tr("分屏链接联动") + " · " + tr(window.linkDirection))
        case .toggleSplitLinks:
            window.linkReversed = false
            window.linkedSplit = window.linkedSplit == window.currentLayout ? nil : window.currentLayout
            window.showTransientNotice(window.linkedSplit == nil ? tr("已关闭分屏链接联动") : tr("分屏链接联动") + " · " + tr(window.linkDirection))
        case .openLinkList:
            window.linkListDraft = NSPasteboard.general.string(forType: .string).map { String($0.prefix(65_536)) } ?? ""
        case .readerMode:
            if let tab { toggleReader(for: tab, in: window) }
        case .copySplitLinks:
            if let links = splitLinks(in: window) { AddressCopy.copy(links.joined(separator: "\n"), windowID: window.id) }
        case .capturePage: window.captureTab = tab
        case .fillPassword:
            if let tab { window.passwordTarget = BrowserFormTarget(tab: tab, url: tab.url) }
        case .archive: window.library = command.titleKey
        case .promotePreview: promotePreview(window)
        case .settings: showSettings?()
        case .newWindow: newWindow()
        case .minimizeWindow: minimizeWindow?(window.id)
        case .closeWindow: requestWindowClose?(window.id)
        case .manageExtensions: showExtensionSettings?()
        case .restoreClosed: restoreClosedTab(in: window)
        case .clearTabs: clearOrdinaryTabs(in: window)
        case .deduplicateTabs:
            if duplicateTabMatches(in: window).isEmpty { window.showTransientNotice(tr("没有重复标签")) }
            else { window.library = BrowserCommand.deduplicateTabs.titleKey }
        case .restoreDeduplicated: restoreClearedTabs(in: window, deduplicated: true)
        case .restoreCleared: restoreClearedTabs(in: window)
        case .revealTab:
            guard let tab else { return }
            let horizontal = preferences.values.browsing.enabled(.horizontalTabs)
            if tab.favoriteID != nil || !horizontal {
                if window.sidebarHidden || !preferences.values.sidebarVisible { performCommand(.toggleSidebar, in: window) }
            } else if window.sidebarHidden {
                window.sidebarHidden = false
            }
            if let folder = favoriteFolderID(for: tab.id) {
                revealFavoriteFolder(folder, in: window, tabID: tab.id)
            } else if let group = tabCollections(in: window).first(where: { $0.collapsed && $0.members.contains(tab.id) }) {
                toggleTabCollection(group.id, in: window)
            }
            window.requestTabReveal()
        case .toggleSidebar:
            window.sidebarRevealTask?.cancel(); window.sidebarRevealTask = nil
            window.floatingSidebar = false; window.sidebarPointerKnown = false; window.sidebarHovered = false
            if !preferences.values.sidebarVisible { preferences.values.sidebarVisible = true; window.sidebarHidden = false }
            else { window.sidebarHidden.toggle() }
        case .splitRight, .splitBottom:
            guard let target = window.active, let layout = window.currentLayout else { return }
            let pending = PendingSplit(target: target, edge: command == .splitRight ? .right : .bottom)
            guard checkSplitSize(layout.inserting(pending.placeholder, beside: target, edge: pending.edge), in: window) else { return }
            openAddress(in: window, newTab: true)
            window.commandMode = false
            window.commandText = ""
            window.pendingSplit = pending
        case .unsplit: if let id = window.active { unsplit(id) }
        case .detach: if let id = window.active { detach(id) }
        case .pin:
            guard let tab else { return }
            if tab.pinned && tab.favoriteID == nil { setPinned(tab.id, false) }
            else { dropResident(.tab(tab.id), in: window.id, before: nil) }
        case .toggleFavorite:
            guard let tab else { return }
            if tab.favoriteID != nil { removeFromFixedArea(tab.id, in: window) }
            else { dropFavorite(tab.id, in: window.id, before: nil) }
        case .resetPinned: if let id = tab?.id { resetPinned(id) }
        case .mute: tab?.toggleMute()
        case .find: tab?.openFind()
        case .printPage: tab?.web?.printPage()
        case .developerTools: tab?.web?.showDeveloperTools()
        case .zoomIn: tab?.changeZoom(1)
        case .zoomOut: tab?.changeZoom(-1)
        case .resetZoom: tab?.setZoom(100)
        case .history: window.library = "访问历史记录"
        case .bookmarks: showBookmarkManager?()
        case .downloads: window.showDownloads = true
        }
    }
    private func toggleReader(for tab: BrowserTab, in window: BrowserWindowState) {
        if tab.readerArticle != nil {
            tab.readerArticle = nil
            tab.requestPageFocus()
            return
        }
        guard let web = tab.web else { return }
        let request = UUID(), url = tab.url
        tab.readerRequest = request
        web.readArticle { [weak self, weak tab, weak window, weak web] result in
            guard let self, let tab, tab.readerRequest == request else { return }
            tab.readerRequest = nil
            guard let window, !window.closing, self.owner(of: tab.id) === window, let web, tab.web === web, tab.url == url else { return }
            if let article = ReaderArticle(result: result, fallbackTitle: tab.displayTitle) {
                tab.stopFind()
                if window.active == tab.id, web.window?.isKeyWindow == true { web.window?.makeFirstResponder(nil) }
                tab.readerArticle = article
            } else { window.showTransientNotice(tr("未找到可用于阅读模式的正文")) }
        }
    }
    func selectTab(_ id: UUID, resetResidentOnOpen: Bool = true) {
        guard let window = owner(of: id), !window.closing else { return }
        if !isPrivate, preferences.values.browsing.enabled(.automaticPictureInPicture), window.preview == nil,
           let previous = window.active, previous != id, window.currentLayout?.ids.contains(id) != true,
           let page = tabs[previous]?.web, !page.capturingMedia, !page.isLoading {
            page.enterPictureInPictureForPlayingVideo()
        }
        finishTabCycle(activate: false)
        window.selectedSidebarTabs = []
        window.selectionAnchor = id
        if resetResidentOnOpen, preferences.values.browsing.enabled(.resetPinnedOnOpen), window.active != id,
           tabs[id]?.residentAddress != nil {
            resetPinned(id)
        }
        if let preview = window.preview { close(preview.id) }
        dismissAddress(in: window, refocusPage: false)
        window.active = id
        activateWindow?(window.id)
        tabs[id]?.requestPageFocus()
        if preferences.values.resolvedSidebarAppearance.followPage { tabs[id]?.web?.refreshPageColor() }
        if preferences.values.browsing.enabled(.tabPageColor) { tabs[id]?.web?.setContentColorTracking(true) }
        scheduleSave()
    }
    func selectSidebarTab(_ id: UUID, in window: BrowserWindowState, modifiers: NSEvent.ModifierFlags) {
        var ids = ordinaryTabIDs(in: window)
        if modifiers.contains(.shift) {
            // A range follows the visible order, excluding collapsed sections.
            let ordinary = Set(ids)
            ids = sidebarTabRows(in: window).flatMap(\.pageIDs).filter(ordinary.contains)
        }
        if modifiers.intersection([.command, .shift, .option, .control]) == .option,
           ids.contains(id), let target = window.active, window.preview == nil, window.pendingSplit == nil,
           !window.isQuickLink, !window.closing {
            if window.currentLayout?.ids.contains(id) == true, window.currentLayout?.ids.count != 1 {
                unsplit(id)
            } else if id != target, window.groups.contains(.page(id)) {
                split(id, beside: target, edge: .right)
            } else {
                selectTab(id)
            }
            return
        }
        guard let index = ids.firstIndex(of: id), modifiers.contains(.shift) || modifiers.contains(.command) else {
            selectTab(id)
            return
        }
        let anchor = window.selectionAnchor ?? window.active
        if modifiers.contains(.shift) {
            let start = anchor.flatMap { ids.firstIndex(of: $0) } ?? index
            window.selectedSidebarTabs = Set(ids[min(start, index)...max(start, index)])
        } else {
            if window.selectedSidebarTabs.isEmpty, let anchor, ids.contains(anchor) { window.selectedSidebarTabs.insert(anchor) }
            if !window.selectedSidebarTabs.insert(id).inserted { window.selectedSidebarTabs.remove(id) }
        }
        window.selectionAnchor = modifiers.contains(.shift) ? (anchor ?? id) : id
    }
    func moveSidebarTabs(_ ids: Set<UUID>, from source: BrowserWindowState, to target: BrowserWindowState? = nil) {
        let ids = Set(ordinaryTabIDs(in: source)).intersection(ids)
        guard !ids.isEmpty, !isQuitting, !source.closing, source.preview == nil,
              windows.contains(where: { $0 === source }),
              target.map({ destination in
                  destination !== source && !destination.closing && !destination.isQuickLink &&
                      destination.preview == nil && windows.contains(where: { $0 === destination })
              }) ?? true else { return }
        let moving = source.groups.compactMap { group in
            group.ids.filter { !ids.contains($0) }.reduce(Optional(group)) { $0?.removing($1) }
        }
        let remaining = source.groups.compactMap { group in
            group.ids.filter { ids.contains($0) }.reduce(Optional(group)) { $0?.removing($1) }
        }
        guard let first = moving.first?.ids.first else { return }
        let active = source.active.flatMap { ids.contains($0) ? $0 : nil } ?? first
        let destination = target ?? BrowserWindowState()
        if target == nil { destination.spaceID = source.spaceID }
        captureLayout()
        dismissAddress(in: source, refocusPage: false)
        dismissAddress(in: destination, refocusPage: false)
        for id in ids { tabs[id]?.web?.removeFromSuperview() }
        let fractions = source.splitFractions.filter { key, _ in moving.contains { $0.storageKey.contains(key) } }
        destination.splitFractions.merge(fractions) { _, moved in moved }
        destination.groups.insert(contentsOf: moving, at: newTabIndex(in: destination))
        source.groups = remaining
        if let selected = source.active, ids.contains(selected) {
            source.active = source.recentIDs.first { source.ids.contains($0) } ?? source.ids.first
        }
        source.selectedSidebarTabs = []
        if target == nil { windows.append(destination); createWindow?(destination) }
        if source.groups.isEmpty { windows.removeAll { $0 === source }; closeWindow?(source.id) }
        selectTab(active)
    }
    func renameTab(_ id: UUID, to title: String) {
        guard let tab = tabs[id] else { return }
        let value = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160))
        tab.customTitle = value.isEmpty ? nil : value; updateFavoriteMetadata(id); scheduleSave()
    }
    func setPinned(_ id: UUID, _ pinned: Bool) {
        guard let tab = tabs[id] else { return }
        if pinned && !tab.pinned { tab.pinnedURL = tab.url }
        if !pinned { removeFavoriteDefinition(for: id); tab.pinnedURL = nil }
        tab.pinned = pinned; tab.applyPreferences()
        if pinned, isStandaloneResident(tab), !residentOrder.contains(.tab(id)) {
            for item in residentItems where item != .tab(id) && !residentOrder.contains(item) { residentOrder.append(item) }
            residentOrder.append(.tab(id))
        }
        if !pinned { residentOrder.removeAll { $0 == .tab(id) } }
        if !pinned, owner(of: id) == nil { tabs.removeValue(forKey: id) }
        objectWillChange.send(); scheduleSave()
    }
    func resetPinned(_ id: UUID) {
        guard let tab = tabs[id], let address = tab.residentAddress,
              !BrowserTab.sameResidentAddress(tab.url, address) else { return }
        tab.navigate(address)
    }
    func cycleRecentTab(in window: BrowserWindowState, backwards: Bool = false) {
        let options = preferences.values.browsing
        let valid = Set(window.ids.filter { id in
            id == window.active || ((!options.enabled(.skipPinned) || tabs[id]?.pinned != true) && (!options.enabled(.skipUnloaded) || tabs[id]?.web != nil))
        })
        if window.cycleIDs.isEmpty {
            var seen = Set<UUID>()
            let order = options.enabled(.recentTabCycle) ? (window.active.map { [$0] } ?? []) + window.recentIDs + window.ids : window.ids
            let candidates = order.filter { valid.contains($0) && seen.insert($0).inserted }
            guard candidates.count > 1 else { return }
            window.cycleIDs = options.enabled(.recentTabCycle) ? Array(candidates.prefix(5)) : candidates
            window.cycleIndex = window.active.flatMap { window.cycleIDs.firstIndex(of: $0) } ?? 0
        }
        guard !window.cycleIDs.isEmpty else { return }
        window.cycleIndex = (window.cycleIndex + (backwards ? -1 : 1) + window.cycleIDs.count) % window.cycleIDs.count
    }
    func finishTabCycle(activate: Bool = true) {
        let selections = windows.compactMap { window -> UUID? in
            let selection = window.cycleCandidate
            if !window.cycleIDs.isEmpty { window.cycleIDs = [] }
            return selection == window.active ? nil : selection
        }
        if activate, let selection = selections.first { selectTab(selection) }
    }
    func restoreClosedTab(in destination: BrowserWindowState?, entryID: UUID? = nil) {
        let entry: ClosedTab
        if let entryID {
            if let found = closedTabs.firstIndex(where: { $0.id == entryID }) {
                entry = closedTabs.remove(at: found)
            } else if let saved = clearedTabBatches.lazy.flatMap(\.entries).first(where: { $0.id == entryID }) {
                entry = saved
            } else { return }
        } else {
            guard let latest = closedTabs.popLast() else { return }
            entry = latest
        }
        closedWindows.removeAll { $0.window.id == entry.windowID && $0.tabs.contains(where: { $0.id == entry.tab.id }) }
        let saved = entry.tab
        archivedTabs.removeAll { $0.recoveryID == entry.id }
        forgetClearedEntry(entry.id)
        let window: BrowserWindowState
        if let original = windows.first(where: { $0.id == entry.windowID && !$0.closing }) { window = original }
        else if let destination, windows.contains(where: { $0 === destination && !$0.closing }) { window = destination }
        else { window = BrowserWindowState(); windows.append(window); createWindow?(window) }
        if let source = entry.previewOf, preferences.values.peek, window.preview == nil, window.ids.contains(source) {
            if window.undoPreviewCloseID == entry.id { window.undoPreviewCloseID = nil }
            selectTab(source)
            presentPreview(saved.url, from: source, in: window)
            scheduleSave()
            return
        }
        let tab = BrowserTab(url: saved.url, title: saved.title)
        tab.isResidentCopy = saved.openedFromResidentDrag == true
        tab.store = self; tab.customTitle = saved.customTitle; tab.customIcon = saved.customIcon; tab.pinned = saved.pinned ?? false; tab.favoriteID = saved.favoriteID; tab.contentColorHex = saved.contentColorHex; tab.pinnedURL = saved.pinnedURL
        if let removed = entry.removedFavorite { restoreRemovedFavorite(removed, for: tab) }
        restoreFavoriteTitle(for: tab)
        tabs[tab.id] = tab
        let remaining = entry.layout.removing(saved.id)
        if window.id == entry.windowID, let remaining, let group = window.groups.firstIndex(of: remaining) {
            window.groups[group] = entry.layout.replacing(saved.id, with: tab.id)
        } else { window.groups.insert(.page(tab.id), at: max(0, min(entry.index, window.groups.count))) }
        ensureFavoriteTabs(in: window); window.showCommand = false; selectTab(tab.id); scheduleSave()
    }
    func isBookmarked(_ id: UUID) -> Bool { guard let tab = tabs[id] else { return false }; return bookmarks.contains { $0.url == tab.url } }
    func toggleBookmark(_ id: UUID) {
        guard let tab = tabs[id], tab.url != "about:blank" else { return }
        showBookmarkEditor?(tab.displayTitle, tab.url)
    }
    @discardableResult
    func newWindow(url: String = "about:blank", quickLink: Bool = false, spaceID: UUID? = nil, webApp: InstalledWebApp? = nil) -> BrowserWindowState {
        let window = BrowserWindowState()
        window.isQuickLink = quickLink || webApp != nil
        window.webApp = webApp
        if !window.isQuickLink, !isPrivate, let spaceID, spaces.contains(where: { $0.id == spaceID }) { window.spaceID = spaceID }
        windows.append(window)
        if url != "about:blank" { newTab(url: url, in: window) }
        ensureFavoriteTabs(in: window)
        if url == "about:blank" { openAddress(in: window, newTab: true) }
        createWindow?(window)
        scheduleSave()
        return window
    }
    func loadInstalledWebApps() {
        guard !isPrivate else { return }
        installedWebApps = (LocalFiles.read([InstalledWebApp].self, name: "WebApps.json") ?? []).filter { $0.contains($0.address) }
    }
    @discardableResult
    func installWebApp(_ app: InstalledWebApp) -> Bool {
        guard !isPrivate, !isQuitting else { return false }
        let updated = installedWebApps.filter { $0.id != app.id } + [app]
        guard updated.count <= 100, saveWebApps(updated) else { return false }
        openWebApp(app)
        return true
    }
    func removeWebApp(_ id: String) {
        guard !isPrivate, !isQuitting else { return }
        _ = saveWebApps(installedWebApps.filter { $0.id != id })
    }
    private func saveWebApps(_ apps: [InstalledWebApp]) -> Bool {
        do {
            try LocalFiles.write(apps, name: "WebApps.json")
            installedWebApps = apps
            webAppError = nil
            return true
        } catch {
            webAppError = "无法保存网站应用"
            return false
        }
    }
    func openWebApp(_ app: InstalledWebApp) {
        guard !isPrivate, !isQuitting, app.contains(app.address) else { return }
        if let window = windows.first(where: { !$0.closing && $0.webApp?.id == app.id }) { activateWindow?(window.id) }
        else { newWindow(url: app.address, webApp: app) }
    }
    func openInRegularBrowserWindow(_ url: String) {
        guard !isQuitting, AddressCopyText.isWebLink(url) else { return }
        if let window = windows.last(where: { !$0.closing && !$0.isQuickLink }) {
            newTab(url: url, in: window)
            activateWindow?(window.id)
        } else { newWindow(url: url) }
    }
    func space(for id: UUID?) -> BrowserSpace? {
        spaces.first { $0.id == id }
    }
    func saveSpace(id: UUID?, title: String, appearance: SidebarAppearance) {
        let title = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        guard !title.isEmpty, !isPrivate, !isQuitting else { return }
        if let id {
            guard let index = spaces.firstIndex(where: { $0.id == id }) else { return }
            spaces[index].title = title
            spaces[index].appearance = appearance
            scheduleSave()
        } else {
            let space = BrowserSpace(title: title, appearance: appearance)
            spaces.append(space)
            newWindow(spaceID: space.id)
        }
    }
    func openSpace(_ id: UUID?) {
        guard !isPrivate, !isQuitting, id == nil || space(for: id) != nil else { return }
        if let window = window(inSpace: id, allowsPreview: true) {
            activateWindow?(window.id)
        } else {
            newWindow(spaceID: id)
        }
    }
    func moveQuickLink(from source: BrowserWindowState, toSpace id: UUID?) {
        guard !isPrivate, !isQuitting, source.isQuickLink, source.webApp == nil, !source.closing, source.preview == nil,
              windows.contains(where: { $0 === source }), let active = source.active,
              ordinaryTabIDs(in: source).contains(active),
              id == nil || space(for: id) != nil else { return }
        let destination = window(inSpace: id) ?? newWindow(spaceID: id)
        moveSidebarTabs([active], from: source, to: destination)
    }
    private func window(inSpace id: UUID?, allowsPreview: Bool = false) -> BrowserWindowState? {
        switchableWindows.filter { $0.spaceID == id && (allowsPreview || $0.preview == nil) }
            .max { ($0.lastFocusedAt, $0.number) < ($1.lastFocusedAt, $1.number) }
    }
    func beginClosingWindow(_ window: BrowserWindowState) {
        guard !window.closing, pendingTabClears[window.id] == nil,
              !window.ids.contains(where: { tabs[$0]?.pendingSuspend == true }) else { return }
        window.closing = true
        window.linkedSplit = nil
        window.closingTabs = (window.preview.map { [$0.id] } ?? []) + window.ids
        if !isPrivate, !isQuitting, !window.isQuickLink {
            let pages = window.ids.compactMap { tabs[$0]?.snapshot }
            if pages.contains(where: { $0.url != "about:blank" }) {
                window.closingSnapshot = ClosedBrowserWindow(window: window.snapshot, tabs: pages)
            }
        }
        if let id = window.closingTabs.first { close(id) }
    }
    func restoreClosedWindow() {
        guard !isPrivate, !isQuitting, let entry = closedWindows.popLast() else { return }
        let saved = entry.window
        let occupied = entry.tabs.filter { item in
            owner(of: item.id) != nil || item.favoriteID.map { favoriteID in
                tabs.values.contains { $0.favoriteID == favoriteID && owner(of: $0.id) != nil }
            } == true
        }.map(\.id)
        let groups = saved.groups.compactMap { group in occupied.reduce(Optional(group)) { $0?.removing($1) } }
        let active = saved.active.flatMap { occupied.contains($0) ? nil : $0 } ?? groups.first?.ids.first
        let window = BrowserWindowState(id: saved.id, groups: groups, active: active)
        window.restoreIdentity(from: saved)
        window.spaceID = space(for: saved.spaceID)?.id
        window.tabCollections = TabCollection.repaired(saved.tabCollections ?? [], eligible: Set(window.ids))
        window.savedFrame = saved.frame
        window.splitFractions = saved.splitFractions ?? [:]
        for item in entry.tabs where !occupied.contains(item.id) {
            if let resident = tabs[item.id], resident.pinned { continue }
            let tab = BrowserTab(id: item.id, url: item.url, title: item.title)
            tab.store = self
            tab.customTitle = item.customTitle
            tab.customIcon = item.customIcon
            tab.pinned = item.favoriteID.map { id in favoriteDefinitions.contains { $0.id == id } } == true
            tab.suspended = tab.pinned && item.residentPageClosed == true
            tab.pinnedURL = item.pinnedURL
            tab.favoriteID = tab.pinned ? item.favoriteID : nil
            restoreFavoriteTitle(for: tab)
            tab.contentColorHex = item.contentColorHex
            tab.lastUsedAt = item.lastUsedAt ?? Date()
            tab.isResidentCopy = item.openedFromResidentDrag == true
            tabs[tab.id] = tab
        }
        let restoredIDs = Set(entry.tabs.map(\.id))
        closedTabs.removeAll { $0.windowID == saved.id && restoredIDs.contains($0.tab.id) }
        windows.append(window)
        ensureFavoriteTabs(in: window)
        if window.active == nil { openAddress(in: window, newTab: true) }
        createWindow?(window)
        scheduleSave()
    }
    func newTab(url: String = "about:blank", in window: BrowserWindowState?, activate: Bool = true) {
        if window?.webApp != nil, window?.ids.isEmpty == false {
            if url == "about:blank" { newWindow() } else { openInRegularBrowserWindow(url) }
            return
        }
        guard let window = window ?? windows.first(where: { !$0.isQuickLink && !$0.closing }) else { newWindow(url: url); return }
        insertTab(BrowserTab(url: url), in: window, activate: activate)
    }
    func openResidentAddressInNewTab(_ item: ResidentReference, in window: BrowserWindowState) {
        guard !isQuitting, !window.closing, window.webApp == nil, windows.contains(where: { $0 === window }),
              let tab = residentCopy(item) else { return }
        insertTab(tab, in: window, activate: true)
    }
    func reopenResidentEntry(_ address: String, preserving tab: BrowserTab, in window: BrowserWindowState) {
        let entry = BrowserTab(url: address)
        entry.pinned = tab.pinned
        entry.pinnedURL = tab.pinned ? address : nil
        entry.customTitle = tab.customTitle
        entry.customIcon = tab.customIcon

        // Reassign the tile and keep the existing Chromium page in its layout.
        if let index = shortcuts.firstIndex(where: { $0.favoriteRow != true && $0.openedTabID == tab.id }) {
            shortcuts[index].openedTabID = entry.id
        } else {
            let ordered = Set(residentOrder)
            let missing = residentItems.filter { !ordered.contains($0) }
            residentOrder = (residentOrder + missing).map { $0 == .tab(tab.id) ? .tab(entry.id) : $0 }
        }
        tab.pinned = false
        tab.pinnedURL = nil
        tab.isResidentCopy = true
        insertTab(entry, in: window, activate: false)
        selectTab(entry.id, resetResidentOnOpen: false)
    }
    func openLaunchPages() {
        let preferences = self.preferences.values
        let addresses = preferences.resolvedLaunchMode == .websites
            ? (preferences.launchPages ?? []).prefix(20).compactMap(PreferencesData.webAddress)
            : []
        guard let first = addresses.first else { newWindow(); return }
        let window = newWindow(url: first)
        let later = addresses.dropFirst().map { BrowserTab(url: $0) }
        for tab in later { tab.store = self; tabs[tab.id] = tab }
        window.groups.append(contentsOf: later.map { .page($0.id) })
        scheduleSave()
    }
    func openHomePage(in window: BrowserWindowState?) {
        guard let url = preferences.values.homePage.flatMap(PreferencesData.webAddress) else { return }
        if let window { submitAddress(url, in: window) }
        else { newWindow(url: url) }
    }

    func collectionMembers(for ids: Set<UUID>, in window: BrowserWindowState) -> [UUID] {
        let ordinary = Set(ordinaryTabIDs(in: window))
        return window.groups.filter { layout in
            layout.ids.allSatisfy(ordinary.contains) && layout.ids.contains(where: ids.contains)
        }.flatMap(\.ids)
    }

    func tabCollections(in window: BrowserWindowState) -> [TabCollection] {
        let repaired = TabCollection.repaired(window.tabCollections, eligible: Set(ordinaryTabIDs(in: window)))
        let memberships = Dictionary(uniqueKeysWithValues: repaired.flatMap { collection in collection.members.map { ($0, collection.id) } })
        let incompatible = Set(window.groups.filter { layout in
            Set(layout.ids.map { memberships[$0] }).count > 1
        }.flatMap(\.ids))
        return TabCollection.repaired(repaired, eligible: Set(memberships.keys).subtracting(incompatible))
    }

    func editTabCollection(_ draft: TabCollection, in window: BrowserWindowState) {
        let title = String(draft.appearance.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        guard !title.isEmpty, !window.closing, !window.isQuickLink, !isQuitting, windows.contains(where: { $0 === window }) else { return }
        let current = tabCollections(in: window).first { $0.id == draft.id }
        var updated = current ?? draft
        updated.appearance = .init(title: title, tint: draft.appearance.tint)
        updated.members = collectionMembers(for: Set(updated.members), in: window)
        guard !updated.members.isEmpty else { return }
        assignTabCollection(updated, in: window)
    }

    func addToTabCollection(_ id: UUID, tabs: Set<UUID>, in window: BrowserWindowState) {
        guard var group = tabCollections(in: window).first(where: { $0.id == id }) else { return }
        group.members.append(contentsOf: tabs)
        group.collapsed = false
        assignTabCollection(group, in: window)
    }

    private func assignTabCollection(_ group: TabCollection, in window: BrowserWindowState) {
        guard !window.closing, !window.isQuickLink, !isQuitting, windows.contains(where: { $0 === window }) else { return }
        let members = Set(collectionMembers(for: Set(group.members), in: window))
        guard let first = window.groups.firstIndex(where: { $0.ids.contains(where: members.contains) }) else { return }
        var updated = group
        updated.members = window.ids.filter(members.contains)
        var collections = tabCollections(in: window).filter { $0.id != group.id }
        for index in collections.indices { collections[index].members.removeAll(where: members.contains) }
        collections.removeAll { $0.members.isEmpty }
        collections.append(updated)
        let layouts = window.groups.filter { $0.ids.allSatisfy(members.contains) }
        var reordered = window.groups.filter { !$0.ids.contains(where: members.contains) }
        reordered.insert(contentsOf: layouts, at: min(first, reordered.count))
        if window.groups != reordered { window.groups = reordered }
        window.tabCollections = collections
        scheduleSave()
    }

    func toggleTabCollection(_ id: UUID, in window: BrowserWindowState) {
        guard let index = window.tabCollections.firstIndex(where: { $0.id == id }), !window.closing else { return }
        window.tabCollections[index].collapsed.toggle()
        scheduleSave()
    }

    func ungroupTabs(_ ids: Set<UUID>, in window: BrowserWindowState) {
        guard !window.closing, !isQuitting else { return }
        let removed = Set(collectionMembers(for: ids, in: window))
        window.tabCollections = tabCollections(in: window).compactMap { group in
            var updated = group
            updated.members.removeAll(where: removed.contains)
            return updated.members.isEmpty ? nil : updated
        }
        scheduleSave()
    }

    func saveTabCollection(_ id: UUID, in window: BrowserWindowState) {
        guard !isPrivate, !window.closing, !isQuitting,
              let group = tabCollections(in: window).first(where: { $0.id == id }) else { return }
        let addresses = window.ids.filter(Set(group.members).contains).compactMap { tabs[$0]?.url }
            .filter(AddressCopyText.isWebLink)
        guard !addresses.isEmpty else { return }
        let record = SavedTabCollection(id: id, appearance: group.appearance, urls: Array(addresses.prefix(100)))
        if let index = savedTabCollections.firstIndex(where: { $0.id == id }) { savedTabCollections[index] = record }
        else { savedTabCollections.insert(record, at: 0) }
        scheduleSave()
        window.showTransientNotice(tr("已保存标签组"))
    }

    func openTabCollection(_ record: SavedTabCollection, in window: BrowserWindowState) {
        guard !isPrivate, !isQuitting, !window.closing, !window.isQuickLink,
              windows.contains(where: { $0 === window }), savedTabCollections.contains(where: { $0.id == record.id }) else { return }
        for existing in windows where !existing.closing {
            if let group = tabCollections(in: existing).first(where: { $0.id == record.id }),
               let first = group.members.first {
                if group.collapsed { toggleTabCollection(group.id, in: existing) }
                selectTab(first)
                return
            }
        }
        let created = record.urls.prefix(100).filter(AddressCopyText.isWebLink).map { BrowserTab(url: $0) }
        guard let first = created.first else { return }
        for tab in created { tab.store = self; tabs[tab.id] = tab }
        window.groups.insert(contentsOf: created.map { .page($0.id) }, at: newTabIndex(in: window))
        window.tabCollections.append(TabCollection(id: record.id, appearance: record.appearance, members: created.map(\.id)))
        selectTab(first.id)
        scheduleSave()
    }
    func forgetTabCollection(_ id: UUID) {
        guard !isPrivate, !isQuitting else { return }
        savedTabCollections.removeAll { $0.id == id }
        scheduleSave()
    }
    func openLinkList(_ text: String, in window: BrowserWindowState) {
        guard windows.contains(where: { $0 === window }), !window.closing, !isQuitting, !window.isQuickLink, window.preview == nil else { return }
        let urls = AddressCopyText.linkList(text).urls
        guard !urls.isEmpty else { return }
        let created = urls.map { BrowserTab(url: $0) }
        for tab in created { tab.store = self; tabs[tab.id] = tab }
        window.groups.insert(contentsOf: created.map { .page($0.id) }, at: newTabIndex(in: window))
        window.linkListDraft = nil
        window.active = created[0].id
        scheduleSave()
    }
    private var effectiveSleepInterval: Int {
        let options = preferences.values.browsing
        let normal = options.sleepInterval
        guard options.enabled(.followSystemLowPowerMode), ProcessInfo.processInfo.isLowPowerModeEnabled else { return normal }
        return normal > 0 ? min(normal, 5) : 5
    }
    func suspendInactiveTabs(now: Date = Date(), underPressure: Bool = false) {
        let interval = effectiveSleepInterval
        guard interval > 0, !isPrivate, !isQuitting, !hasActiveDownloads else { return }
        let cutoff = now.addingTimeInterval(-Double(underPressure ? 5 : interval) * 60)
        let probeLimit = now.addingTimeInterval(-60)
        let candidates = windows.filter { !$0.closing && !$0.isQuickLink }.flatMap(\.ids)
            .compactMap { tabs[$0] }.filter { $0.lastSleepProbeAt < probeLimit && canAutomaticallySuspend($0, cutoff: cutoff) }
            .sorted { $0.lastUsedAt < $1.lastUsedAt }
        for tab in candidates.prefix(3) {
            guard let web = tab.web else { continue }
            tab.lastSleepProbeAt = now
            let url = tab.url
            web.canSuspendDocument { [weak self, weak tab, weak web] safe in
                guard safe, let self, let tab, let web, tab.web === web, tab.url == url,
                      !self.isQuitting, !self.hasActiveDownloads else { return }
                let currentInterval = self.effectiveSleepInterval
                guard currentInterval > 0 else { return }
                let currentCutoff = now.addingTimeInterval(-Double(underPressure ? min(5, currentInterval) : currentInterval) * 60)
                guard self.canAutomaticallySuspend(tab, cutoff: currentCutoff) else { return }
                tab.suspend()
            }
        }
    }
    private var hasActiveDownloads: Bool {
        downloads.contains { $0.status == .running || $0.status == .paused }
    }
    private func canAutomaticallySuspend(_ tab: BrowserTab, cutoff: Date) -> Bool {
        guard let window = owner(of: tab.id), !window.closing, !window.isQuickLink,
              window.groups.contains(.page(tab.id)), window.currentLayout?.ids.contains(tab.id) != true,
              window.previewSourceID != tab.id, !isResidentTab(tab.id), draggingID != tab.id,
              !tab.pendingSuspend, !tab.pendingArchive, !tab.loading, tab.failure == nil,
              tab.readerArticle == nil, let web = tab.web, !web.capturingMedia, tab.lastUsedAt <= cutoff,
              let origin = WebsiteOrigin.parse(tab.url),
              preferences.values.websites.sleepExceptions?.contains(origin) != true else { return false }
        return !tab.back && !tab.forward
    }
    func adoptPopup(_ popup: PBWebView, url: String, in opener: BrowserWindowState, background: Bool) {
        let newWindow = opener.webApp != nil || (!background && !preferences.values.browsing.enabled(.popupsInTabs))
        let destination = newWindow ? BrowserWindowState() : opener
        let tab = BrowserTab(url: url)
        tab.web = popup
        tab.loading = popup.isLoading
        popup.pageDelegate = tab
        if newWindow { windows.append(destination) }
        insertTab(tab, in: destination, activate: newWindow || (!background && preferences.values.browsing.enabled(.foregroundLinks)))
        tab.applyPreferences()
        if newWindow {
            ensureFavoriteTabs(in: destination)
            createWindow?(destination)
        }
    }
    private func insertTab(_ tab: BrowserTab, in window: BrowserWindowState, activate: Bool) {
        if window.isQuickLink && !window.ids.isEmpty { promoteQuickLink(window) }
        tab.store = self
        tabs[tab.id] = tab
        window.groups.insert(.page(tab.id), at: newTabIndex(in: window))
        if activate {
            if let preview = window.preview { close(preview.id) }
            dismissAddress(in: window, refocusPage: false)
            window.active = tab.id
            tab.requestPageFocus()
            if tab.url == "about:blank", tab.web == nil {
                window.commandText = ""; window.commandEditsCurrent = true; window.showCommand = true
            }
        }
        scheduleSave()
    }
    private func newTabIndex(in window: BrowserWindowState) -> Int {
        let options = preferences.values.browsing
        if options.enabled(.newTabOnTop) { return 0 }
        if options.enabled(.newTabAdjacent), let active = window.active,
           let index = window.groups.firstIndex(where: { $0.ids.contains(active) }) { return index + 1 }
        return window.groups.count
    }
    func openExternalURL(_ url: URL, in regularWindow: BrowserWindowState?) {
        guard !isPrivate, !isQuitting else { return }
        let destination = ExternalLinkRule.destination(for: url, options: preferences.values.browsing)
        let address = url.absoluteString
        let eligible = windows.filter { !$0.closing && $0.webApp == nil && $0.isQuickLink == (destination == .quickWindow) }
        let ordered = eligible.filter { $0 === regularWindow } + eligible.filter { $0 !== regularWindow }
        if destination != .newWindow {
            func matchingAddress(_ url: URL) -> URL? {
                guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
                parts.scheme = parts.scheme?.lowercased()
                parts.host = parts.host?.lowercased()
                if let scheme = parts.scheme, scheme == "http" || scheme == "https" {
                    if parts.percentEncodedPath.isEmpty { parts.percentEncodedPath = "/" }
                    if parts.port == (scheme == "https" ? 443 : 80) { parts.port = nil }
                }
                return parts.url
            }
            let target = matchingAddress(url)
            for window in ordered {
                let candidates = window.recentIDs + window.ids
                if let target, let id = candidates.first(where: { id in
                    window.ids.contains(id) && tabs[id].flatMap { URL(string: $0.url) }.flatMap(matchingAddress) == target
                }) {
                    window.library = nil
                    selectTab(id, resetResidentOnOpen: false)
                    window.showTransientNotice(tr("已切换到打开的网页"))
                    return
                }
            }
        }
        switch destination {
        case .currentWindow:
            if let window = ordered.first {
                window.library = nil
                newTab(url: address, in: window)
                activateWindow?(window.id)
            } else { newWindow(url: address) }
        case .quickWindow: newWindow(url: address, quickLink: true)
        case .newWindow: newWindow(url: address)
        }
    }
    func promoteQuickLink(_ window: BrowserWindowState) {
        guard window.isQuickLink, window.webApp == nil, !window.closing else { return }
        window.isQuickLink = false
        ensureFavoriteTabs(in: window)
        scheduleSave()
    }
    func importArcSidebar(_ links: [ArcSidebarLink]) -> [ArcSidebarRole: Int]? {
        guard !isQuitting, !isPrivate else { return nil }
        guard !links.isEmpty else { return [:] }
        let existingWindow = windows.first { !$0.closing && !$0.isQuickLink }
        let window = existingWindow ?? BrowserWindowState()
        let previousShortcuts = shortcuts, previousOrder = residentOrder, previousFolders = favoriteFolders
        let previousGroups = window.groups, previousActive = window.active
        if links.contains(where: { $0.role == .favorite }) { removeBuiltInShortcuts() }
        var favoriteIndices = Dictionary(shortcuts.indices.filter { shortcuts[$0].favoriteRow != true }.map { (shortcuts[$0].url, $0) },
                                         uniquingKeysWith: { first, _ in first })
        struct FolderKey: Hashable { let parent: UUID?; let name: String }
        struct PinnedKey: Hashable { let folder: UUID?; let url: String }
        var folders = Dictionary(favoriteFolders.map { (FolderKey(parent: $0.parentID, name: $0.title.lowercased()), $0) },
                                 uniquingKeysWith: { first, _ in first })
        var pinned = Set(favoriteDefinitions.map { PinnedKey(folder: $0.folderID, url: $0.url) })
        var openURLs = Set(tabs.values.filter { !$0.pinned && owner(of: $0.id) != nil }.map(\.url))
        var addedTabs: [UUID] = []
        var added: [ArcSidebarRole: Int] = [:]

        let ordered = Set(residentOrder)
        let existingItems = residentItems + favoriteDefinitions.map { ResidentReference.shortcut($0.id) }
        residentOrder.append(contentsOf: existingItems.filter { !ordered.contains($0) })
        for link in links {
            let title = String(link.title.prefix(160))
            var definition: BrowserShortcut?
            if link.role == .favorite {
                if let index = favoriteIndices[link.url] {
                    shortcuts[index].importedFromArc = true
                    continue
                }
                let shortcut = BrowserShortcut(title: title, url: link.url, mark: "globe", importedFromArc: true)
                favoriteIndices[link.url] = shortcuts.count
                shortcuts.append(shortcut)
                residentOrder.append(.shortcut(shortcut.id))
            } else {
                if link.role == .pinned {
                    var parent: UUID?
                    for name in link.destinationPath {
                        var title = name
                        var key = FolderKey(parent: parent, name: title.lowercased())
                        var suffix = 1
                        while folders[key]?.isLive == true {
                            title = suffix == 1 ? name + " (Arc)" : name + " (Arc \(suffix))"
                            key = FolderKey(parent: parent, name: title.lowercased())
                            suffix += 1
                        }
                        if let existing = folders[key] { parent = existing.id }
                        else {
                            let folder = FavoriteFolder(title: title, parentID: parent)
                            folders[key] = folder
                            favoriteFolders.append(folder)
                            parent = folder.id
                        }
                    }
                    guard pinned.insert(PinnedKey(folder: parent, url: link.url)).inserted else { continue }
                    let entry = BrowserShortcut(title: title, url: link.url, mark: "globe", favoriteRow: true,
                                                favoriteTitleIsCustom: true, folderID: parent)
                    shortcuts.append(entry)
                    residentOrder.append(.shortcut(entry.id))
                    definition = entry
                } else {
                    guard openURLs.insert(link.url).inserted else { continue }
                }
                let tab = BrowserTab(url: link.url, title: title)
                tab.store = self
                if let definition {
                    tab.pinned = true
                    tab.pinnedURL = link.url
                    tab.customTitle = title
                    tab.favoriteID = definition.id
                }
                tabs[tab.id] = tab
                window.groups.append(.page(tab.id))
                addedTabs.append(tab.id)
            }
            added[link.role, default: 0] += 1
        }
        guard !added.isEmpty || shortcuts != previousShortcuts else { residentOrder = previousOrder; return [:] }
        if window.active == nil { window.active = addedTabs.first }
        if existingWindow == nil, !addedTabs.isEmpty { windows.append(window) }
        guard saveNow() else {
            shortcuts = previousShortcuts; residentOrder = previousOrder; favoriteFolders = previousFolders
            window.groups = previousGroups; window.active = previousActive
            if existingWindow == nil { windows.removeAll { $0 === window } }
            for id in addedTabs { tabs.removeValue(forKey: id) }
            return nil
        }
        if existingWindow == nil, !addedTabs.isEmpty { createWindow?(window) }
        return added
    }
    func close(_ id: UUID) {
        guard let tab = tabs[id] else { return }
        if tab.pinned, !isQuitting, let window = owner(of: id), !window.closing {
            closeResidentPage(id, in: window)
            return
        }
        tab.pendingSuspend = false; tab.pendingReset = nil; tab.pendingResidentClose = false
        if let web = tab.web {
            let host = (owner(of: id) ?? previewWindow(for: id)).flatMap { pageCloseConfirmationWindow?($0.id) }
            web.closePage(withConfirmationWindow: host)
        } else { removeClosedTab(id) }
    }
    func removeClosedTab(_ id: UUID, removedFavorite: ClosedTab.RemovedFavorite? = nil) {
        let wasResident = isResidentTab(id)
        let previewOwner = previewWindow(for: id)
        let closingWindow = owner(of: id) ?? previewOwner
        let keepResident = !isQuitting && closingWindow?.closing == true && tabs[id].map(isStandaloneResident) == true
        let operation = pendingTabClears.values.first { $0.current == id }
        let keepRecovery = operation?.keepRecovery ?? true
        if !isQuitting, !isPrivate, let window = previewOwner, !window.closing,
                  let source = window.previewSourceID, let tab = tabs[id], AddressCopyText.isWebLink(tab.url) {
            let entry = ClosedTab(tab: tab.snapshot, windowID: window.id, layout: .page(id), index: window.groups.count, previewOf: source)
            closedTabs.append(entry)
            window.undoPreviewCloseID = entry.id
            closedTabs = Array(closedTabs.suffix(30))
        } else if !isQuitting, !isPrivate, !keepResident, keepRecovery, let tab = tabs[id], tab.favoriteID == nil, tab.url != "about:blank", let window = owner(of: id),
           let index = window.groups.firstIndex(where: { $0.ids.contains(id) }) {
            var entry = recordClearedTab(tab) ?? ClosedTab(tab: tab.snapshot, windowID: window.id, layout: window.groups[index], index: index)
            if let removedFavorite {
                entry.removedFavorite = removedFavorite
                entry.tab.url = removedFavorite.definition.url
                entry.tab.title = removedFavorite.definition.title
            }
            closedTabs.append(entry)
            closedTabs = Array(closedTabs.suffix(30))
            if !window.closing, !wasResident, operation?.isDeduplication != true {
                recordArchive(entry.tab, date: Date(), recoveryID: entry.id)
            }
        }
        for window in windows {
            let next = preferences.values.browsing.enabled(.recentOnClose) && window.active == id ? window.recentIDs.first { $0 != id && window.ids.contains($0) } : nil
            let wasActive = window.active == id
            window.remove(id); if let next { window.active = next }
            if wasActive, !window.closing, !window.showCommand {
                focusedTab(in: window)?.requestPageFocus()
            }
            if window.preview?.id == id {
                window.preview = nil
                window.previewSourceID = nil
                if !window.showCommand && !window.closing { focusedTab(in: window)?.requestPageFocus() }
            }
        }
        if keepResident, let closed = tabs[id] {
            let resident = BrowserTab(resident: closed.snapshot)
            resident.store = self
            tabs[id] = resident
        } else {
            tabs.removeValue(forKey: id)
            residentOrder.removeAll { $0 == .tab(id) }
        }
        finishTabClearRequest(id)
        if let window = closingWindow, window.closing, window.closingTabs.first == id {
            window.closingTabs.removeFirst()
            if let next = window.closingTabs.first {
                DispatchQueue.main.async { [weak self, weak window] in
                    guard let self, let window, window.closing, window.closingTabs.first == next else { return }
                    self.close(next)
                }
            } else if let snapshot = window.closingSnapshot, !isQuitting {
                closedWindows.append(snapshot)
                closedWindows = Array(closedWindows.suffix(10))
                window.closingSnapshot = nil
            }
        }
        let empty = windows.filter { $0.groups.isEmpty && $0.closing && $0.closingTabs.isEmpty }
        for window in empty { windows.removeAll { $0.id == window.id }; closeWindow?(window.id) }
        if !isQuitting, let remaining = windows.first(where: { !$0.closing && !$0.isQuickLink }) { ensureFavoriteTabs(in: remaining) }
        scheduleSave()
    }
    func recordVisit(_ tab: BrowserTab) {
        guard !isPrivate, preferences.values.websites.recordHistory else { return }
        if let previous = history.first, previous.url == tab.url, Date().timeIntervalSince(previous.date) < 5 {
            updateVisitTitle(tab); return
        }
        history.insert(HistoryEntry(title: tab.title.isEmpty ? tab.domain : tab.title, url: tab.url, date: Date()), at: 0)
        scheduleSave()
    }
    func updateVisitTitle(_ tab: BrowserTab) {
        guard !isPrivate, preferences.values.websites.recordHistory else { return }
        guard !tab.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let index = history.firstIndex(where: { $0.url == tab.url }),
              history[index].title != tab.title else { return }
        history[index].title = tab.title
        scheduleSave()
    }
    func captureLayout() { undoStack.append(windows.map(\.snapshot)); undoStack = Array(undoStack.suffix(12)) }
    func canDrop(_ id: UUID, action: TabDropAction) -> Bool {
        guard tabs[id] != nil, let source = owner(of: id), !source.closing, source.webApp == nil else { return false }
        switch action {
        case .favorite(let windowID, let before, let folder): return canDropFavorite(id, in: windowID, before: before, folder: folder)
        case .resident(let windowID, let before): return canDropResident(.tab(id), in: windowID, before: before)
        case .split(let target, _):
            guard target != id, let destination = owner(of: target), !destination.closing, destination.webApp == nil,
                  let group = destination.groups.first(where: { $0.ids.contains(target) }) else { return false }
            return group.ids.contains(id) || group.ids.count < 4
        case .tab(let windowID, let before):
            guard before != id, let destination = windows.first(where: { $0.id == windowID }), !destination.closing,
                  destination.webApp == nil else { return false }
            return before == nil || destination.ids.contains(before!)
        case .detach: return source.ids.count > 1
        }
    }
    @discardableResult
    func applyDrop(_ id: UUID, action: TabDropAction, preserveFavorite: Bool = false) -> Bool {
        if case .favorite(let windowID, let before, let folder) = action {
            return dropFavorite(id, in: windowID, before: before, folder: folder)
        }
        if case .resident(let windowID, let before) = action {
            return dropResident(.tab(id), in: windowID, before: before)
        }
        guard canDrop(id, action: action), let source = owner(of: id) else { return false }
        let unpins: Bool
        if case .tab = action { unpins = tabs[id]?.pinned == true && !preserveFavorite } else { unpins = false }
        return applyPageDrop(id, action: action, source: source, unpins: unpins)
    }
    func canOpenResidentDrop(_ item: ResidentReference, action: TabDropAction) -> Bool {
        guard !isQuitting, residentEntryAddress(item) != nil else { return false }
        switch action {
        case .tab(let windowID, let before):
            guard let window = windows.first(where: { $0.id == windowID && !$0.closing }), window.webApp == nil else { return false }
            return before.map { window.ids.contains($0) } ?? true
        case .split(let target, _):
            guard let window = owner(of: target), !window.closing,
                  let group = window.groups.first(where: { $0.ids.contains(target) }) else { return false }
            return group.ids.count < 4
        case .detach: return true
        case .resident, .favorite: return false
        }
    }
    func openResidentDrop(_ item: ResidentReference, action: TabDropAction) -> UUID? {
        guard canOpenResidentDrop(item, action: action), let tab = residentCopy(item) else { return nil }
        tab.store = self
        return applyPageDrop(tab.id, action: action, source: nil, opening: tab) ? tab.id : nil
    }
    private func residentCopy(_ item: ResidentReference) -> BrowserTab? {
        guard let address = residentEntryAddress(item) else { return nil }
        let tab = BrowserTab(url: address)
        tab.isResidentCopy = true
        return tab
    }
    private func residentEntryAddress(_ item: ResidentReference) -> String? {
        switch item {
        case .shortcut(let id):
            return shortcuts.first { $0.id == id && $0.favoriteRow != true }?.url
        case .tab(let id):
            guard let tab = tabs[id], tab.pinned, owner(of: id)?.closing != true else { return nil }
            return tab.residentAddress
        }
    }
    private func applyPageDrop(_ id: UUID, action: TabDropAction, source: BrowserWindowState?, unpins: Bool = false, opening: BrowserTab? = nil) -> Bool {
        let before = windows.map(\.snapshot)
        var proposed = before
        if let source, let index = proposed.firstIndex(where: { $0.id == source.id }) {
            let oldIDs = proposed[index].groups.flatMap(\.ids), oldIndex = oldIDs.firstIndex(of: id) ?? 0
            proposed[index].groups = proposed[index].groups.compactMap { $0.removing(id) }
            if proposed[index].active == id {
                let ids = proposed[index].groups.flatMap(\.ids)
                proposed[index].active = ids.isEmpty ? nil : ids[min(oldIndex, ids.count - 1)]
            }
        }
        switch action {
        case .split(let target, let edge):
            guard let wi = proposed.firstIndex(where: { $0.groups.contains { $0.ids.contains(target) } }),
                  let gi = proposed[wi].groups.firstIndex(where: { $0.ids.contains(target) }) else { return false }
            let layout = proposed[wi].groups[gi].inserting(id, beside: target, edge: edge)
            guard let destination = owner(of: target), checkSplitSize(layout, in: destination) else { return false }
            proposed[wi].groups[gi] = layout
            proposed[wi].active = id
        case .tab(let windowID, let next):
            guard let wi = proposed.firstIndex(where: { $0.id == windowID }) else { return false }
            let insertion = next.flatMap { next in proposed[wi].groups.firstIndex { $0.ids.contains(next) } } ?? proposed[wi].groups.count
            proposed[wi].groups.insert(.page(id), at: insertion); proposed[wi].active = id
        case .resident, .favorite: return false
        case .detach:
            proposed.append(SavedWindow(id: UUID(), groups: [.page(id)], active: id))
        }
        // Validate the complete transaction before touching any live layout.
        let expected = before.flatMap { $0.groups.flatMap(\.ids) } + (opening.map { [$0.id] } ?? [])
        let actual = proposed.flatMap { $0.groups.flatMap(\.ids) }
        guard Set(expected) == Set(actual), actual.count == Set(actual).count,
              proposed.allSatisfy({ $0.groups.allSatisfy { $0.ids.count <= 4 } }) else { return false }
        proposed.removeAll { $0.id == source?.id && $0.groups.isEmpty }
        guard before != proposed || unpins else { return false }
        captureLayout()
        // Unparent the persistent outer view before an empty source window is
        // torn down. The CEF child and BrowserTab stay alive throughout.
        if let opening {
            tabs[id] = opening
        } else if proposed.first(where: { $0.groups.contains { $0.ids.contains(id) } })?.id != source?.id {
            tabs[id]?.web?.removeFromSuperview()
        }
        for snapshot in proposed {
            if let existing = windows.first(where: { $0.id == snapshot.id }) {
                if existing.groups != snapshot.groups { existing.groups = snapshot.groups }
                if existing.active != snapshot.active { existing.active = snapshot.active }
            }
            else {
                let created = BrowserWindowState(id: snapshot.id, groups: snapshot.groups, active: snapshot.active)
                created.spaceID = source?.spaceID
                windows.append(created); createWindow?(created)
            }
        }
        let keep = Set(proposed.map(\.id))
        let emptied = windows.filter { !keep.contains($0.id) }
        for window in emptied { window.groups = []; window.active = nil }
        windows.removeAll { !keep.contains($0.id) }
        for window in emptied { closeWindow?(window.id) }
        // A layout change must not leave an address/Peek overlay blocking the drop.
        if let destination = owner(of: id) {
            destination.selectedSidebarTabs = []
            destination.selectionAnchor = id
            dismissAddress(in: destination, refocusPage: false)
        }
        if let source { dismissAddress(in: source, refocusPage: false) }
        if unpins { setPinned(id, false) }
        if let destination = owner(of: id) {
            activateWindow?(destination.id)
            tabs[id]?.requestPageFocus()
        }
        scheduleSave(); return true
    }
    func split(_ id: UUID, beside target: UUID, edge: SplitEdge) {
        if !canDrop(id, action: .split(target: target, edge: edge)), id != target {
            message = Notice(title: tr("同一窗口的分屏最多四页"), symbol: "rectangle.split.2x2")
            return
        }
        applyDrop(id, action: .split(target: target, edge: edge))
    }
    func unsplit(_ id: UUID, to destination: BrowserWindowState? = nil) {
        guard let target = destination ?? owner(of: id) else { return }
        applyDrop(id, action: .tab(window: target.id, before: nil), preserveFavorite: tabs[id]?.favoriteID != nil)
    }
    func detach(_ id: UUID) {
        applyDrop(id, action: .detach)
    }
    func cleanupEmptyWindows(except id: UUID) {
        let empty = windows.filter { $0.id != id && $0.groups.isEmpty }
        for item in empty { windows.removeAll { $0.id == item.id }; closeWindow?(item.id) }
    }
    private func checkSplitSize(_ layout: PageLayout, in window: BrowserWindowState) -> Bool {
        guard window.fits(layout) else {
            window.showTransientNotice(tr("空间不足，请放大窗口或调整分屏"))
            return false
        }
        return true
    }

    func resizeSplit(_ key: String, to fraction: Double, in window: BrowserWindowState) {
        guard !window.closing, window.pendingSplit == nil, window.currentLayout?.dividerKeys.contains(key) == true,
              fraction.isFinite, (0...1).contains(fraction), (window.splitFractions[key] ?? 0.5) != fraction else { return }
        captureLayout()
        window.splitFractions[key] = fraction == 0.5 ? nil : fraction
        scheduleSave()
    }

    private func selectedSplit(in window: BrowserWindowState) -> PageLayout? {
        let selection = window.selectedSidebarTabs
        guard (2...4).contains(selection.count), !isQuitting, !window.isQuickLink, !window.closing,
              window.preview == nil, window.pendingSplit == nil, windows.contains(where: { $0 === window }) else { return nil }
        // Preserve sidebar order and never dismantle an unrelated split or tab group.
        let ids = ordinaryTabIDs(in: window).filter(selection.contains)
        guard ids.count == selection.count, ids.allSatisfy({ window.groups.contains(.page($0)) }) else { return nil }
        for collection in tabCollections(in: window) {
            let count = selection.intersection(collection.members).count
            if count > 0 && count != ids.count { return nil }
        }
        return PageLayout.tiled(ids)
    }

    private func splitSelectedTabs(in window: BrowserWindowState) {
        guard let layout = selectedSplit(in: window), checkSplitSize(layout, in: window),
              let first = layout.ids.first, let index = window.groups.firstIndex(of: .page(first)) else { return }
        let selection = window.selectedSidebarTabs
        let focus = window.active.flatMap { selection.contains($0) ? $0 : nil } ?? first
        var groups = window.groups.filter { selection.isDisjoint(with: $0.ids) }
        groups.insert(layout, at: index)
        captureLayout()
        window.groups = groups
        window.splitFractions = window.splitFractions.filter { !layout.dividerKeys.contains($0.key) }
        selectTab(focus, resetResidentOnOpen: false)
    }

    private func rearrangeSplit(_ command: BrowserCommand, in window: BrowserWindowState) {
        guard let layout = window.currentLayout, case .split(let vertical, let first, let second) = layout,
              let index = window.groups.firstIndex(of: layout) else { return }
        let replacement: [PageLayout]
        var fractions = window.splitFractions
        for key in layout.dividerKeys { fractions.removeValue(forKey: key) }
        switch command {
        case .separateSplit:
            replacement = layout.ids.map(PageLayout.page)
        case .flipSplit:
            let flipped = layout.transposed
            for (old, new) in zip(layout.dividerKeys, flipped.dividerKeys) {
                fractions[new] = window.splitFractions[old]
            }
            replacement = [flipped]
        case .gridSplit:
            guard layout.ids.count == 4, let grid = PageLayout.tiled(layout.ids) else { return }
            for key in grid.dividerKeys { fractions.removeValue(forKey: key) }
            replacement = [grid]
        case .swapSplitPanes:
            let swapped = PageLayout.split(vertical: vertical, first: second, second: first)
            fractions[swapped.storageKey] = window.splitFractions[layout.storageKey].map { 1 - $0 }
            replacement = [swapped]
        default: return
        }
        guard replacement != [layout] || fractions != window.splitFractions else { return }
        if let next = replacement.first, replacement.count == 1, !checkSplitSize(next, in: window) { return }
        let linked = window.linkedSplit == layout
        captureLayout()
        window.groups.replaceSubrange(index...index, with: replacement)
        window.splitFractions = fractions
        if linked, replacement.count == 1 { window.linkedSplit = replacement.first }
        window.active.flatMap { tabs[$0] }?.requestPageFocus()
        scheduleSave()
    }

    func routeLinkedSplit(_ address: String, from source: UUID) -> Bool {
        guard !isQuitting, AddressCopyText.isWebLink(address), let window = owner(of: source),
              !window.closing, window.preview == nil, window.pendingSplit == nil,
              let layout = window.linkedSplit, layout == window.currentLayout, layout.ids.count == 2,
              window.linkedSource == source, let current = tabs[source], let target = tabs[layout.ids[window.linkReversed ? 0 : 1]],
              !target.pendingSuspend, !target.pendingArchive,
              PageTranslationLanguage.addressWithoutFragment(address) != PageTranslationLanguage.addressWithoutFragment(current.url) else { return false }
        // Defer the other browser's navigation until CEF has unwound the source callback.
        DispatchQueue.main.async { [weak self, weak window, weak target] in
            guard let self, let window, let target, !self.isQuitting, !window.closing,
                  window.linkedSplit == layout, window.linkedSource == source, window.preview == nil,
                  window.pendingSplit == nil, !target.pendingSuspend, !target.pendingArchive else { return }
            if let web = target.web { web.loadURL(address) }
            else { target.navigate(address) }
        }
        return true
    }
    func undoLayout() {
        guard let snapshot = undoStack.popLast(), snapshot.flatMap({ $0.groups.flatMap(\.ids) }).allSatisfy({ tabs[$0] != nil }) else { return }
        // Undo changes to layout only. Tabs opened after the snapshot must
        // retain ownership, identity, and persistence (including new windows).
        let current = windows.map(\.snapshot)
        let restoredIDs = Set(snapshot.flatMap { $0.groups.flatMap(\.ids) })
        var restored = snapshot
        for window in current {
            let extra = window.groups.compactMap { group -> PageLayout? in
                restoredIDs.reduce(Optional(group)) { node, id in node?.removing(id) }
            }
            guard !extra.isEmpty else {
                if window.groups.isEmpty && !restored.contains(where: { $0.id == window.id }) { restored.append(window) }
                continue
            }
            if let index = restored.firstIndex(where: { $0.id == window.id }) {
                restored[index].groups += extra
                if let active = window.active, !restoredIDs.contains(active) { restored[index].active = active }
            } else {
                var extraWindow = window; extraWindow.groups = extra
                if !extra.flatMap(\.ids).contains(extraWindow.active ?? UUID()) { extraWindow.active = extra.first?.ids.first }
                restored.append(extraWindow)
            }
        }
        let beforeIDs = current.flatMap { $0.groups.flatMap(\.ids) }
        let afterIDs = restored.flatMap { $0.groups.flatMap(\.ids) }
        guard Set(beforeIDs) == Set(afterIDs), afterIDs.count == Set(afterIDs).count else { return }
        let old = windows
        for saved in restored {
            for id in saved.groups.flatMap(\.ids) where owner(of: id)?.id != saved.id {
                tabs[id]?.web?.removeFromSuperview()
            }
        }
        for saved in restored {
            if let existing = windows.first(where: { $0.id == saved.id }) {
                if existing.groups != saved.groups {
                    let linkedIDs = existing.linkedSplit.map { Set($0.ids) }
                    existing.groups = saved.groups
                    if let linkedIDs {
                        existing.linkedSplit = saved.groups.first { Set($0.ids) == linkedIDs }
                    }
                    existing.tabCollections = tabCollections(in: existing)
                }
                if existing.active != saved.active { existing.active = saved.active }
                existing.splitFractions = saved.splitFractions ?? [:]
            }
            else {
                let window = BrowserWindowState(id: saved.id, groups: saved.groups, active: saved.active)
                window.restoreIdentity(from: saved)
                window.savedFrame = saved.frame; window.splitFractions = saved.splitFractions ?? [:]
                window.spaceID = saved.spaceID
                window.tabCollections = saved.tabCollections ?? []
                windows.append(window); createWindow?(window)
            }
        }
        let preserved = Set(restored.map(\.id))
        for window in old where !preserved.contains(window.id) { window.groups = []; closeWindow?(window.id) }
        windows.removeAll { !preserved.contains($0.id) }; scheduleSave()
    }
    func openPreview(_ url: String, from id: UUID) {
        guard let window = owner(of: id) ?? previewWindow(for: id), !window.closing,
              let address = URL(string: url), AddressCopyText.isWebLink(url) else { return }
        if routePreviewLink(address, in: window) { return }
        if let preview = window.preview {
            preview.navigate(url)
            return
        }
        presentPreview(url, from: id, in: window)
    }
    private func presentPreview(_ url: String, from source: UUID, in window: BrowserWindowState) {
        dismissAddress(in: window, refocusPage: false)
        let tab = BrowserTab(url: url)
        tab.store = self
        tab.focusOnMount = true
        tabs[tab.id] = tab
        window.previewSourceID = source
        window.preview = tab
        window.undoPreviewCloseID = nil
    }
    @discardableResult
    func routePreviewLink(_ url: URL, in window: BrowserWindowState) -> Bool {
        let rule = ExternalLinkRule.matchingDestination(for: url, options: preferences.values.browsing)
        guard let destination = rule ?? (ExternalLinkRule.isMeetingLink(url) ? .currentWindow : nil) else { return false }
        switch destination {
        case .currentWindow: newTab(url: url.absoluteString, in: window)
        case .quickWindow, .newWindow:
            if let preview = window.preview { close(preview.id) }
            newWindow(url: url.absoluteString, quickLink: destination == .quickWindow)
        }
        return true
    }
    func promotePreview(_ window: BrowserWindowState) {
        guard let tab = window.preview, !window.closing else { return }
        tab.focusOnMount = true
        window.preview = nil
        window.previewSourceID = nil
        let index = newTabIndex(in: window)
        window.groups.insert(.page(tab.id), at: index)
        selectTab(tab.id)
        tab.applyPreferences()
    }
    func splitPreview(_ window: BrowserWindowState) {
        guard let preview = window.preview, let target = window.active,
              let group = window.currentLayout, group.ids.count < 4, !window.closing else { return }
        guard checkSplitSize(group.inserting(preview.id, beside: target, edge: .right), in: window) else { return }
        promotePreview(window)
        split(preview.id, beside: target, edge: .right)
    }
    func undoPreviewClose(in window: BrowserWindowState) -> Bool {
        guard !isPrivate, !window.showCommand, window.preview == nil,
              let id = window.undoPreviewCloseID, let entry = closedTabs.last, entry.id == id,
              let source = entry.previewOf, window.ids.contains(source) else { return false }
        restoreClosedTab(in: window, entryID: id)
        return true
    }
    func scheduleSave() {
        guard !isQuitting, !isPrivate else { return }
        saveTask?.cancel()
        let task = DispatchWorkItem { [weak self] in _ = self?.persist(asynchronous: true) }
        saveTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: task)
    }
    @discardableResult func saveNow() -> Bool { saveTask?.cancel(); return persist(asynchronous: false) }
    @discardableResult func clearHistory(since: Date? = nil) -> Bool {
        guard !isPrivate else { return false }
        history = since.map { cutoff in history.filter { $0.date < cutoff } } ?? []; closedTabs = []; closedWindows = []; clearedTabBatches = []
        archivedTabs.removeAll { entry in since.map { entry.date >= $0 } ?? true }
        for tab in tabs.values { tab.pendingArchive = false }
        for operation in pendingTabClears.values { operation.keepRecovery = false; operation.remaining = [] }
        windows.forEach {
            $0.closingSnapshot = nil
            $0.clearConfirmationTask?.cancel(); $0.clearConfirmationBatchID = nil
            $0.transientNoticeTask?.cancel(); $0.transientNotice = nil
        }
        preferences.values.browsing.recentSearches = nil
        guard saveNow() else { return false }
        do {
            try persistenceQueue.sync {
                // A deliberate clear must cover recovery copies as well.
                try LocalFiles.replaceRecoveryCopies(name: "Library.json")
                try LocalFiles.replaceRecoveryCopies(name: "Session.json")
                try LocalFiles.replaceRecoveryCopies(name: "Preferences.json")
            }
            return true
        } catch { message = .saveFailure(error.localizedDescription); return false }
    }
    func importLibrary(bookmarks incomingBookmarks: [Bookmark], history incomingHistory: [HistoryEntry]) -> BrowserImportCounts? {
        // Runtime writes must use the asynchronous Chromium import path.
        guard !bookmarkService.started else { return nil }
        guard !isQuitting else { return nil }
        let previousBookmarks = bookmarks, previousHistory = history
        let merged = BrowserImportMerge.merge(bookmarks: bookmarks, history: history, incomingBookmarks: incomingBookmarks, incomingHistory: incomingHistory)
        guard merged.added.total > 0 else { return merged.added }
        bookmarks = merged.bookmarks; history = merged.history
        guard saveNow() else {
            bookmarks = previousBookmarks; history = previousHistory
            return nil
        }
        return merged.added
    }
    @discardableResult func beginQuitting() -> Bool {
        guard saveNow() else { return false }
        isQuitting = true; return true
    }
    func cancelQuitting() {
        isQuitting = false
        windows.forEach { $0.closing = false }
        scheduleSave()
    }
    private func persist(asynchronous: Bool) -> Bool {
        guard !isQuitting else { return false }
        if isPrivate { return true }
        let savedWindows = windows.filter { !$0.closing && !$0.isQuickLink }.map { window in
            var snapshot = window.snapshot
            let collections = tabCollections(in: window)
            snapshot.tabCollections = collections.isEmpty ? nil : collections
            return snapshot
        }
        let ids = Set(savedWindows.flatMap { $0.groups.flatMap(\.ids) })
        let session = BrowserSession(tabs: tabs.values.filter { ids.contains($0.id) }.map(\.snapshot), windows: savedWindows,
            shortcuts: shortcuts, extensions: extensions, closedTabs: closedTabs, clearedTabBatches: clearedTabBatches, residentOrder: residentOrder,
            residentTabs: standaloneResidents.map(\.snapshot),
            downloads: downloads, libraryStoredSeparately: true, favoriteFolders: favoriteFolders.isEmpty ? nil : favoriteFolders,
            archivedTabs: archivedTabs.isEmpty ? nil : archivedTabs,
            savedSplits: savedSplits.isEmpty ? nil : savedSplits,
            readingList: readingList.isEmpty ? nil : readingList,
            feeds: feeds.isEmpty ? nil : feeds, spaces: spaces.isEmpty ? nil : spaces,
            tabCollections: savedTabCollections.isEmpty ? nil : savedTabCollections)
        let revision = libraryRevision
        let library = savedLibraryRevision == revision ? nil : BrowserLibrary(bookmarks: bookmarkService.migrationCompleted ? [] : bookmarks, history: history)
        savedLibraryRevision = revision
        let write = { () -> String? in
            do {
                if let library { try LocalFiles.write(library, name: "Library.json") }
                try LocalFiles.write(session, name: "Session.json")
                return nil
            } catch { return error.localizedDescription }
        }
        let failed: (String) -> Void = { [weak self] error in
            guard let self else { return }
            if self.savedLibraryRevision == revision { self.savedLibraryRevision = nil }
            self.message = .saveFailure(error)
        }
        if asynchronous {
            persistenceQueue.async {
                if let error = write() { DispatchQueue.main.async { failed(error) } }
            }
        } else {
            // Explicit import/clear/quit must finish writing before reporting
            // success. Routine browsing never encodes the library on main.
            if let error = persistenceQueue.sync(execute: write) { failed(error); return false }
        }
        return true
    }

}

extension BrowserStore {
    func saveSplit(in window: BrowserWindowState, title: String, replacing id: UUID? = nil) {
        let title = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160))
        guard !title.isEmpty, commandAvailable(.saveSplit, in: window), let layout = window.currentLayout,
              let active = window.active, layout.ids.contains(active) else { return }
        let addresses = Dictionary(uniqueKeysWithValues: layout.ids.compactMap { id in tabs[id].map { (id, $0.url) } })
        let keys = Set(layout.dividerKeys)
        let item = SavedSplit(id: id ?? UUID(), title: title, layout: layout, addresses: addresses, active: active,
                              fractions: window.splitFractions.filter { keys.contains($0.key) })
        if let id {
            guard let index = savedSplits.firstIndex(where: { $0.id == id }) else { return }
            savedSplits.remove(at: index)
        }
        savedSplits.insert(item, at: 0)
        if savedSplits.count > 100 { savedSplits.removeLast() }
        scheduleSave()
    }
    func renameSavedSplit(_ id: UUID, to name: String) {
        let title = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160))
        guard !isPrivate, !isQuitting, !title.isEmpty, let index = savedSplits.firstIndex(where: { $0.id == id }) else { return }
        savedSplits[index].title = title
        scheduleSave()
    }
    func restoreSavedSplit(_ item: SavedSplit, at index: Int) {
        guard !isPrivate, !isQuitting, savedSplits.count < 100, !savedSplits.contains(where: { $0.id == item.id }) else { return }
        savedSplits.insert(item, at: min(max(index, 0), savedSplits.count))
        scheduleSave()
    }
    func removeSavedSplit(_ id: UUID) {
        guard !isPrivate, !isQuitting else { return }
        savedSplits.removeAll { $0.id == id }
        scheduleSave()
    }
    enum SplitOpenResult { case opened, tooSmall, needsCopies, unavailable }
    private func canReuseForSplit(_ id: UUID, protected: Set<UUID>) -> Bool {
        !protected.contains(id) && !isResidentTab(id) && tabs[id]?.pendingSuspend == false && tabs[id]?.pendingArchive == false
    }
    func protectedSplitPage(for addresses: [String], in window: BrowserWindowState) -> UUID? {
        let protected = Set(window.tabCollections.flatMap(\.members))
        for address in addresses {
            let matches = window.ids.filter { tabs[$0]?.url == address }
            if !matches.contains(where: { window.groups.contains(.page($0)) && canReuseForSplit($0, protected: protected) }),
               let first = matches.first { return first }
        }
        return nil
    }
    func openHistorySplit(_ addresses: [String], in window: BrowserWindowState, allowCopies: Bool = false) -> SplitOpenResult {
        guard Set(addresses).count == addresses.count, (2...4).contains(addresses.count) else { return .unavailable }
        let ids = addresses.map { _ in UUID() }
        guard let layout = PageLayout.tiled(ids) else { return .unavailable }
        let item = SavedSplit(title: "", layout: layout, addresses: Dictionary(uniqueKeysWithValues: zip(ids, addresses)),
                              active: ids[0], fractions: [:])
        return openSavedSplit(item, in: window, allowCopies: allowCopies, restoreFractions: false)
    }
    @discardableResult
    func openSavedSplit(_ item: SavedSplit, in window: BrowserWindowState, allowCopies: Bool = true, restoreFractions: Bool = true) -> SplitOpenResult {
        let original = item.layout.ids
        guard !isQuitting, commandAvailable(.savedSplits, in: window), (2...4).contains(original.count),
              Set(original).count == original.count, original.contains(item.active),
              original.allSatisfy({ item.addresses[$0].map(AddressCopyText.isWebLink) == true }),
              windows.contains(where: { $0 === window }), window.pendingSplit == nil, draggingID == nil,
              pendingTabClears[window.id] == nil else { return .unavailable }
        guard window.fits(item.layout) else {
            window.showTransientNotice(tr("请放大窗口后再分屏"))
            return .tooSmall
        }
        let urls = original.compactMap { item.addresses[$0] }
        if let existing = window.groups.first(where: { group in
            urls == group.ids.compactMap { tabs[$0]?.url } && group.ids.count == urls.count &&
                item.layout.remapping(Dictionary(uniqueKeysWithValues: zip(original, group.ids))) == group
        }) {
            let fractions = restoreFractions ? applyingSavedFractions(item, to: existing, current: window.splitFractions) : window.splitFractions
            if fractions != window.splitFractions {
                captureLayout()
                window.splitFractions = fractions
                scheduleSave()
            }
            window.maximizedPane = nil
            if let index = original.firstIndex(of: item.active) { selectTab(existing.ids[index], resetResidentOnOpen: false) }
            return .opened
        }
        let protected = Set(window.tabCollections.flatMap(\.members))
        let openURLs = Set(window.ids.compactMap { tabs[$0]?.url })
        var newPages: [BrowserTab] = []
        var groups = window.groups
        var mapping: [UUID: UUID] = [:]
        for (id, address) in zip(original, urls) {
            let tab: BrowserTab
            if let index = groups.firstIndex(where: { group in
                group.ids.count == 1 && group.ids.contains { candidate in
                    tabs[candidate]?.url == address && canReuseForSplit(candidate, protected: protected)
                }
            }), let existingID = groups[index].ids.first, let page = tabs[existingID] {
                tab = page
                groups.remove(at: index)
            } else {
                guard allowCopies || !openURLs.contains(address) else { return .needsCopies }
                tab = BrowserTab(url: address)
                newPages.append(tab)
            }
            mapping[id] = tab.id
        }
        // A layout undo keeps newly opened pages available as individual tabs.
        for tab in newPages { tab.store = self; tabs[tab.id] = tab }
        if !newPages.isEmpty { window.groups += newPages.map { .page($0.id) } }
        captureLayout()
        let layout = item.layout.remapping(mapping)
        window.splitFractions = applyingSavedFractions(item, to: layout, current: window.splitFractions)
        window.groups = [layout] + groups
        selectTab(mapping[item.active] ?? item.active, resetResidentOnOpen: false)
        return .opened
    }
    private func applyingSavedFractions(_ item: SavedSplit, to layout: PageLayout, current: [String: Double]) -> [String: Double] {
        var result = current
        for (old, new) in zip(item.layout.dividerKeys, layout.dividerKeys) {
            let fraction = item.fractions[old]
            result[new] = fraction.flatMap { $0.isFinite && (0...1).contains($0) ? $0 : nil }
        }
        return result
    }
    func saveToReadingList(_ tab: BrowserTab) {
        guard !isPrivate, !isQuitting, AddressCopyText.isWebLink(tab.url) else { return }
        let address = AddressCopyText.cleanLink(tab.url)
        if let index = readingList.firstIndex(where: { $0.url == address }) {
            readingList[index].title = tab.displayTitle
            readingList[index].read = false
        } else {
            readingList.insert(ReadingItem(url: address, title: tab.displayTitle), at: 0)
            if readingList.count > 500 { readingList.removeLast() }
        }
        scheduleSave()
    }
    func markReadingItem(_ id: UUID, read: Bool) {
        guard !isPrivate, !isQuitting, let index = readingList.firstIndex(where: { $0.id == id }) else { return }
        readingList[index].read = read
        scheduleSave()
    }
    func removeReadingItem(_ id: UUID) {
        guard !isPrivate, !isQuitting else { return }
        readingList.removeAll { $0.id == id }
        scheduleSave()
    }
    func saveFeed(_ url: String, entries: [FeedEntry], refreshing: Bool) {
        guard !isPrivate, !isQuitting, AddressCopyText.isWebLink(url) else { return }
        if let index = feeds.firstIndex(where: { $0.url == url }) {
            feeds[index].entries = entries
        } else if !refreshing && feeds.count < 20 {
            feeds.append(FeedSubscription(url: url, entries: entries))
        }
        scheduleSave()
    }
    func removeFeed(_ url: String) {
        guard !isPrivate, !isQuitting else { return }
        feeds.removeAll { $0.url == url }
        scheduleSave()
    }
    enum AddressDestination: Equatable { case currentTab, newTab, split(SplitEdge) }

    func addressDestination(for url: String, in window: BrowserWindowState, newTab: Bool = false) -> AddressDestination {
        if let pending = window.pendingSplit { return .split(pending.edge) }
        guard !newTab, window.commandEditsCurrent, let tab = focusedTab(in: window) else { return .newTab }
        if tab.residentAddress != nil, !BrowserTab.sameResidentAddress(url, tab.url) { return .newTab }
        return .currentTab
    }

    func commandSwitchTabs(in window: BrowserWindowState) -> [BrowserTab] {
        guard window.pendingSplit != nil || preferences.values.browsing.enabled(.suggestTabs) else { return [] }
        return windows.filter { !$0.closing }.flatMap(\.ids)
            .compactMap { tabs[$0] }
            .filter { $0.id != window.active && $0.url != "about:blank" }
            .sorted { $0.lastUsedAt > $1.lastUsedAt }
    }

    func toggleNewTabInput(in window: BrowserWindowState) {
        if window.showCommand { dismissAddress(in: window) }
        else { openAddress(in: window, newTab: true) }
    }

    func openAddress(in window: BrowserWindowState, newTab: Bool = false) {
        window.pendingSplit = nil
        let remember = preferences.values.browsing.enabled(.rememberDraft)
        let enteringPreviewAddress = !newTab && !window.showCommand && window.preview != nil
        if enteringPreviewAddress || !remember || window.commandEditsCurrent != !newTab || window.commandText.isEmpty {
            window.commandMode = false
            window.commandText = newTab ? "" : focusedTab(in: window).map { $0.url == "about:blank" ? "" : $0.url } ?? ""
        }
        window.commandEditsCurrent = !newTab; window.showCommand = true
        window.commandFocusRequest &+= 1
    }

    func dismissAddress(in window: BrowserWindowState, refocusPage: Bool = true) {
        guard window.showCommand else { return }
        window.pendingSplit = nil
        window.showCommand = false
        if !preferences.values.browsing.enabled(.rememberDraft) {
            window.commandMode = false
            window.commandText = ""
        }
        if refocusPage { focusedTab(in: window)?.requestPageFocus() }
    }

    func canChooseTabForSplit(_ id: UUID, in window: BrowserWindowState) -> Bool {
        guard let pending = window.pendingSplit, owner(of: pending.target) === window,
              window.currentLayout?.ids.contains(id) != true, !isResidentTab(id) else { return false }
        return canDrop(id, action: .split(target: pending.target, edge: pending.edge))
    }
    func canOpenLinkInSplit(_ url: String, beside target: UUID) -> Bool {
        guard !isQuitting, AddressCopyText.isWebLink(url), let window = owner(of: target),
              !window.closing, !window.isQuickLink, window.preview == nil,
              let layout = window.currentLayout, layout.ids.contains(target) else { return false }
        return layout.ids.count < 4
    }
    func openLinkInSplit(_ url: String, beside target: UUID) {
        guard canOpenLinkInSplit(url, beside: target) else { return }
        let tab = BrowserTab(url: url)
        tab.store = self
        _ = applyPageDrop(tab.id, action: .split(target: target, edge: .right), source: nil, opening: tab)
    }

    func chooseTabForSplit(_ id: UUID, in window: BrowserWindowState) {
        guard canChooseTabForSplit(id, in: window), let pending = window.pendingSplit else { return }
        applyDrop(id, action: .split(target: pending.target, edge: pending.edge))
    }

    func submitAddress(_ url: String, in window: BrowserWindowState, newTab: Bool = false) {
        if let app = window.webApp, !app.contains(url) || newTab {
            dismissAddress(in: window)
            openInRegularBrowserWindow(url)
            return
        }
        if let pending = window.pendingSplit {
            guard owner(of: pending.target) === window, !window.closing,
                  let group = window.currentLayout, group.ids.contains(pending.target), group.ids.count < 4 else {
                dismissAddress(in: window)
                return
            }
            let tab = BrowserTab(url: url)
            tab.store = self
            _ = applyPageDrop(tab.id, action: .split(target: pending.target, edge: pending.edge), source: nil, opening: tab)
            return
        }
        window.commandMode = false
        window.commandText = ""
        if addressDestination(for: url, in: window, newTab: newTab) == .currentTab, let tab = focusedTab(in: window) {
            tab.navigate(url); window.showCommand = false; tab.web?.focusPage()
        } else {
            self.newTab(url: url, in: window)
        }
    }
    func closeFromInteraction(_ id: UUID, middle: Bool = false) {
        let options = preferences.values.browsing
        if middle && !options.enabled(.middleClickClose) { selectTab(id); return }
        guard let tab = tabs[id], !tab.pendingSuspend, let window = owner(of: id) else { return }
        if tab.favoriteID != nil { close(id); return }
        guard tab.pinned else { close(id); return }
        let selectedMode = options.choice("pinnedClose", default: "close")
        let mode = ["close", "reset-unload-switch", "unload-switch", "reset-switch", "switch", "reset"].contains(selectedMode) ? selectedMode : "close"
        guard mode != "close" else { close(id); return }
        if mode.contains("switch") {
            if let next = (window.recentIDs + window.ids).first(where: { $0 != id && tabs[$0]?.pinned != true }) { selectTab(next) }
            else { openAddress(in: window, newTab: true) }
        }
        if mode.contains("unload") { tab.suspend(reset: mode.contains("reset") ? tab.pinnedURL : nil) }
        else if mode.contains("reset") { resetPinned(id) }
    }
    func goBack(_ id: UUID) {
        guard let tab = tabs[id] else { return }
        if tab.back { tab.web?.goBack() }
        else if preferences.values.browsing.enabled(.closeOnBack) { closeFromInteraction(id) }
    }
    func duplicate(_ id: UUID) {
        guard let tab = tabs[id], let window = owner(of: id) else { return }
        newTab(url: tab.url, in: window)
    }
    func unload(_ id: UUID) {
        guard let tab = tabs[id], let window = owner(of: id), window.currentLayout?.ids.contains(id) != true else { return }
        tab.suspend()
    }
}
