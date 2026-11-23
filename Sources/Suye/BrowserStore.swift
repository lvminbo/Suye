import SwiftUI

enum L {
    static var language = "zh-Hans"
    static func text(_ key: String) -> String {
        guard let path = Bundle.main.path(forResource: language, ofType: "lproj"), let bundle = Bundle(path: path) else { return key }
        return bundle.localizedString(forKey: key, value: key, table: nil)
    }
}
func tr(_ key: String) -> String { L.text(key) }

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
    private var websiteObserver: NSObjectProtocol?
    deinit { if let websiteObserver { NotificationCenter.default.removeObserver(websiteObserver) } }
    func applyWebsitePreferences() {
        guard PBEngine.ready(), let data = try? JSONEncoder().encode(values.websites), var payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        payload["languages"] = values.websites.resolvedLanguages
        let failures = PBEngine.configureWebsites(payload)
        websiteError = failures.isEmpty ? nil : tr("部分网站设置未能应用") + ": " + failures.joined(separator: ", ")
    }
    init() {
        let existing = ["Preferences.json", "Preferences.json.bak", "Session.json", "Session.json.bak", "Library.json", "Library.json.bak"].contains {
            FileManager.default.fileExists(atPath: LocalFiles.directory.appendingPathComponent($0).path)
        }
        var loaded = LocalFiles.read(PreferencesData.self, name: "Preferences.json") ?? PreferencesData()
        if let key = loaded.browsing.shortcuts?["书签与收藏夹"], loaded.browsing.shortcuts?["管理书签…"] == nil {
            loaded.browsing.shortcuts?["管理书签…"] = key
            loaded.browsing.shortcuts?.removeValue(forKey: "书签与收藏夹")
        }
        loaded.browsing.shortcuts = KeyboardAction.migratingFavorites(loaded.browsing.shortcuts)
        if OnboardingPolicy.shouldPresent(completed: loaded.onboardingCompleted, existingProfile: existing) {
            loaded.onboardingCompleted = false
            try? LocalFiles.write(loaded, name: "Preferences.json")
        }
        currentValues = loaded
        L.language = loaded.language
        websiteObserver = NotificationCenter.default.addObserver(forName: NSNotification.Name("SuyeSitePermissionChanged"), object: nil, queue: .main) { [weak self] notification in
            guard let self, let origin = notification.userInfo?["origin"] as? String, let kind = notification.userInfo?["kind"] as? String, let permission = WebsitePermission(rawValue: kind), let policy = notification.userInfo?["policy"] as? String else { return }
            self.values.websites.setPolicy(policy, kind: permission, origin: origin)
        }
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

final class BrowserTab: NSObject, ObservableObject, Identifiable, PBWebViewDelegate {
    let id: UUID
    @Published var title: String
    @Published var url: String
    @Published var loading = false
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
    @Published var zoomOverride: Int?
    @Published var showFind = false
    @Published var findFocusRequest = 0
    @Published var findText = ""
    @Published var findCount = 0
    @Published var findOrdinal = 0
    private var findIdentifier: Int32 = -1
    private var awaitingFirstMatch = false
    @Published var pageColorHex: String?
    @Published var icon: NSImage?
    private var entryFavicon: (address: String, image: NSImage)?
    private var iconAddress: String?
    @Published var suspended = false
    var pendingSuspend = false
    var pendingReset: String?
    var pendingFavoriteRemoval = false
    var pendingArchive = false
    var lastUsedAt = Date()
    var openedFromResidentDrag = false
    var web: PBWebView?
    private var siteAppearanceApplied = false
    weak var store: BrowserStore?
    init(id: UUID = UUID(), url: String = "about:blank", title: String = "") { self.id = id; self.url = url; self.title = title }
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
            if !view.isLoading { self.applySiteAppearance() }
        }
        return view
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
        web?.previewModifier = prefs.browsing.choice("previewModifier", default: "alt")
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
        url = address; title = ""; failure = nil; pageColorHex = nil; contentColorHex = nil
        stopFind()
        web?.loadURL(address)
        store?.scheduleSave()
    }
    var snapshot: SavedTab {
        SavedTab(id: id, url: url, title: title, customTitle: customTitle, pinned: pinned, pinnedURL: pinnedURL,
                 customIcon: customIcon, favoriteID: favoriteID, contentColorHex: contentColorHex, lastUsedAt: lastUsedAt,
                 openedFromResidentDrag: openedFromResidentDrag ? true : nil)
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
    func find(forward: Bool = true, next: Bool = false) {
        guard showFind else { return }
        if !next { findCount = 0; findOrdinal = 0; awaitingFirstMatch = true }
        guard !findText.isEmpty else { web?.stopFinding(); return }
        web?.findText(findText, forward: forward, next: next)
    }
    func stopFind() { showFind = false; awaitingFirstMatch = false; findCount = 0; findOrdinal = 0; web?.stopFinding() }
    func page(_ page: PBWebView, findResult identifier: Int32, count: Int32, ordinal: Int32, final finalUpdate: Bool) {
        guard page === web, showFind, !findText.isEmpty, identifier >= findIdentifier else { return }
        findIdentifier = identifier
        // Chromium can send partial updates with -1 for an unchanged value.
        if count >= 0 { findCount = Int(count) }
        if ordinal >= 0 { findOrdinal = Int(ordinal) }
        if findOrdinal > 0 { awaitingFirstMatch = false }
        if finalUpdate, findCount > 0, findOrdinal == 0, awaitingFirstMatch {
            awaitingFirstMatch = false
            page.findText(findText, forward: true, next: true)
        }
    }
    func page(_ page: PBWebView, titleChanged title: String) {
        self.title = title; store?.updateVisitTitle(self); store?.scheduleSave()
    }
    func page(_ page: PBWebView, addressChanged address: String) {
        let previousAddress = url
        url = address
        if let window = store?.owner(of: id) {
            if !window.showCommand { window.commandText = "" }
            if previousAddress != address, window.siteElementPick?.tab === self { store?.cancelSiteElementPick(in: window) }
        }
        if WebsiteOrigin.parse(previousAddress) != WebsiteOrigin.parse(address) { applySiteAppearance() }
        store?.scheduleSave()
    }
    func page(_ page: PBWebView, loading: Bool, back: Bool, forward: Bool) {
        self.loading = loading; self.back = back; self.forward = forward
        if loading { failure = nil }
        if !loading { applySiteAppearance() }
        if !loading, store?.preferences.values.resolvedSidebarAppearance.followPage == true { page.refreshPageColor() }
        if !loading, store?.preferences.values.browsing.enabled(.tabPageColor) == true { page.setContentColorTracking(true) }
        if !loading, failure == nil, !url.hasPrefix("about:"), !url.hasPrefix("file:"), !url.isEmpty { store?.recordVisit(self) }
    }
    func page(_ page: PBWebView, openURL url: String, preview: Bool) {
        guard let store else { return }
        if preview && store.preferences.values.peek { store.openPreview(url, from: id) }
        else { store.newTab(url: url, in: store.owner(of: id)) }
    }
    func page(_ page: PBWebView, routeResidentLink url: String, newContext: Bool, background: Bool) -> Bool {
        guard page === web else { return false }
        return store?.openResidentLink(url, from: id, newContext: newContext, background: background) ?? false
    }
    func page(_ page: PBWebView, openURL url: String, background: Bool) {
        guard let store, let window = store.owner(of: id) ?? store.windows.first(where: { $0.preview?.id == id }) else { return }
        if !store.preferences.values.browsing.enabled(.popupsInTabs) && !background { store.newWindow(url: url); return }
        let active = window.active
        store.newTab(url: url, in: window)
        if background || !store.preferences.values.browsing.enabled(.foregroundLinks) { window.active = active }
    }
    func pageClosed(_ page: PBWebView) {
        guard page === web else { return }
        if let window = store?.owner(of: id), window.siteElementPick?.tab === self { store?.cancelSiteElementPick(in: window) }
        web = nil
        if pendingSuspend {
            pendingSuspend = false; suspended = true; loading = false; back = false; forward = false
            if let reset = pendingReset { url = reset; title = "" }; pendingReset = nil
            store?.objectWillChange.send(); store?.scheduleSave()
        } else { store?.removeClosedTab(id) }
    }
    func pageCloseCancelled(_ page: PBWebView) {
        pendingArchive = false
        pendingSuspend = false; pendingReset = nil; pendingFavoriteRemoval = false
        store?.owner(of: id)?.closing = false
        store?.finishTabClearRequest(id)
        if favoriteID != nil { store?.selectTab(id) }
    }
    func suspend(reset: String? = nil) {
        guard !pendingSuspend else { return }
        if let web { pendingReset = reset; pendingSuspend = true; web.closePage() }
        else { suspended = true; if let reset { url = reset; title = "" }; store?.scheduleSave() }
    }
    func pageFocused(_ page: PBWebView) {
        if let window = store?.owner(of: id), window.currentLayout?.ids.contains(id) == true { window.active = id }
    }
    func page(_ page: PBWebView, loadFailed message: String) { failure = message }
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
struct BrowserPasswordTarget: Identifiable {
    let id = UUID()
    let tab: BrowserTab
    let url: String

    func canFill(in window: BrowserWindowState) -> Bool {
        window.passwordTarget?.id == id && !window.closing && window.preview == nil &&
            window.active == tab.id && !tab.loading && tab.url == url
    }
}
final class BrowserWindowState: ObservableObject, Identifiable {
    let id: UUID
    @Published var groups: [PageLayout] { didSet { presentationRevision &+= 1 } }
    var savedFrame: SavedWindowFrame?
    @Published var splitFractions: [String: Double] = [:]
    var snapshot: SavedWindow { SavedWindow(id: id, groups: groups, active: active, frame: savedFrame, splitFractions: splitFractions) }
    private(set) var presentationRevision: UInt64 = 0
    @Published var active: UUID? { didSet {
        if oldValue != active { lastActiveChanged?(oldValue, active) }
        if let active, active != oldValue { recentIDs.removeAll { $0 == active }; recentIDs.insert(active, at: 0) }
    } }
    var lastActiveChanged: ((UUID?, UUID?) -> Void)?
    private(set) var recentIDs: [UUID] = []
    var cycleIDs: [UUID] = []
    var cycleIndex = 0
    @Published var favoriteFolderEditor: FavoriteFolderEditorRequest?
    @Published var siteAppearanceTab: BrowserTab?
    @Published var siteElementPick: SiteElementPick?
    @Published var captureTab: BrowserTab?
    @Published var passwordTarget: BrowserPasswordTarget?
    @Published var isQuickLink = false
    @Published var clearConfirmationBatchID: UUID?
    var clearConfirmationTask: DispatchWorkItem?
    @Published var deduplicationNotice: String?
    var deduplicationNoticeTask: DispatchWorkItem?
    func showDeduplicationNotice(_ text: String) {
        deduplicationNoticeTask?.cancel(); clearConfirmationTask?.cancel(); clearConfirmationBatchID = nil
        deduplicationNotice = text
        let task = DispatchWorkItem { [weak self] in self?.deduplicationNotice = nil }
        deduplicationNoticeTask = task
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
    func updateSidebarPointer(inside: Bool, isDragging: Bool = false) {
        if sidebarCollapsedDuringResize {
            guard !isDragging else { return }
            sidebarCollapsedDuringResize = false
        }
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
    var pendingSplit: (target: UUID, edge: SplitEdge)?
    @Published var library: String?
    @Published var showBookmarks = false
    @Published var showDownloads = false
    @Published var preview: BrowserTab?
    var closing = false
    init(id: UUID = UUID(), groups: [PageLayout] = [], active: UUID? = nil) { self.id = id; self.groups = groups; self.active = active; recentIDs = active.map { [$0] } ?? [] }
    var ids: [UUID] { groups.flatMap(\.ids) }
    var currentLayout: PageLayout? { groups.first { $0.ids.contains(active ?? UUID()) } ?? groups.first }
    func remove(_ id: UUID) {
        guard ids.contains(id) else { return }
        let previous = ids, index = previous.firstIndex(of: id) ?? 0
        groups = groups.compactMap { $0.removing(id) }
        recentIDs.removeAll { $0 == id }; cycleIDs = []
        if active == id { let remaining = ids; active = remaining.isEmpty ? nil : remaining[min(index, remaining.count - 1)] }
    }
}
final class BrowserStore: ObservableObject {
    let preferences: Preferences
    @Published var tabs: [UUID: BrowserTab] = [:]
    @Published var windows: [BrowserWindowState] = [] { didSet { windows.forEach(trackTabActivity) } }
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
    @Published var closedTabs: [ClosedTab] = []
    @Published var archivedTabs: [ArchivedTab] = []
    @Published var clearedTabBatches: [ClearedTabsBatch] = []
    @Published var pendingTabClears: [UUID: PendingTabClear] = [:]
    @Published var shortcuts = BrowserShortcut.defaults
    @Published var favoriteFolders: [FavoriteFolder] = []
    @Published var liveFolderContent: [UUID: LiveFolderContent] = [:]
    var liveFolderRetryAfter: Date?
    @Published var extensions: [ImportedExtension] = []
    @Published var completedDownloads: [String] = []
    @Published var residentOrder: [ResidentReference] = []
    @Published var draggingShortcutID: UUID?
    @Published var dragPreview: TabDragPreviewState?
    @Published var draggingID: UUID?
    @Published var message: String?
    var createWindow: ((BrowserWindowState) -> Void)?
    var closeWindow: ((UUID) -> Void)?
    var activateWindow: ((UUID) -> Void)?
    var pageCloseConfirmationWindow: ((UUID) -> NSWindow?)?
    var showSettings: (() -> Void)?
    var showTabSettings: (() -> Void)?
    var showAppearanceSettings: (() -> Void)?
    var showExtensionSettings: (() -> Void)?
    var restartApplication: (() -> Void)?
    @Published var extensionRestartNeeded = false
    let loadedExtensionIDs: Set<String>
    let isPrivate: Bool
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
            message = tr("无法保存本地资料") + ": " + error.localizedDescription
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
    init(preferences: Preferences, isPrivate: Bool = false) {
        self.preferences = preferences
        self.isPrivate = isPrivate
        if isPrivate {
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
            let library = saved.libraryStoredSeparately == true ? LocalFiles.read(BrowserLibrary.self, name: "Library.json") : nil
            bookmarks = library?.bookmarks ?? saved.bookmarks; history = library?.history ?? saved.history
            if library != nil { savedLibraryRevision = libraryRevision }
            downloads = (saved.downloads ?? []).map { item in
                var item = item
                if item.status == .running { item.status = .failed; item.failure = "下载因应用退出而中断" }
                item.engineID = nil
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
            closedTabs = Array((saved.closedTabs ?? []).suffix(30))
            archivedTabs = Array((saved.archivedTabs ?? []).suffix(500))
            clearedTabBatches = saved.clearedTabBatches ?? []
            if preferences.values.restoreSession {
                // Discard old uncommitted new-tab placeholders, preserving named/pinned pages.
                let placeholders = Set(saved.tabs.filter { $0.url == "about:blank" && $0.customTitle == nil && $0.pinned != true && $0.favoriteID == nil }.map(\.id))
                for tab in saved.tabs where !placeholders.contains(tab.id) {
                    let item = BrowserTab(id: tab.id, url: tab.url, title: tab.title)
                    item.customTitle = tab.customTitle
                    item.customIcon = tab.customIcon
                    item.pinned = tab.pinned ?? false
                    item.favoriteID = tab.favoriteID
                    item.contentColorHex = tab.contentColorHex
                    item.lastUsedAt = tab.lastUsedAt ?? Date()
                    item.openedFromResidentDrag = tab.openedFromResidentDrag == true
                    item.pinnedURL = tab.pinnedURL ?? (item.pinned ? tab.url : nil)
                    if item.pinned && preferences.values.websites.resetPinnedOnStartup, let original = item.pinnedURL {
                        item.url = original
                        item.title = ""
                    }
                    item.store = self
                    tabs[item.id] = item
                }
                for window in saved.windows {
                    let pruned = window.groups.compactMap { layout -> PageLayout? in
                        placeholders.reduce(Optional(layout)) { $0?.removing($1) }
                    }
                    let valid = pruned.filter { $0.ids.count <= 4 && Set($0.ids).count == $0.ids.count && $0.ids.allSatisfy { tabs[$0] != nil } }
                    if !valid.isEmpty || window.groups.isEmpty || window.groups.contains(where: { $0.ids.contains(where: placeholders.contains) }) {
                        let active = window.active.flatMap { id in valid.contains(where: { $0.ids.contains(id) }) ? id : nil } ?? valid.first?.ids.first
                        let state = BrowserWindowState(id: window.id, groups: valid, active: active)
                        if valid.isEmpty { openAddress(in: state, newTab: true) }
                        state.savedFrame = window.frame; state.splitFractions = window.splitFractions ?? [:]
                        windows.append(state)
                    }
                }
            }
        }
        if session == nil, let library = LocalFiles.read(BrowserLibrary.self, name: "Library.json") {
            bookmarks = library.bookmarks; history = library.history; savedLibraryRevision = libraryRevision
        }
        if let first = windows.first { ensureFavoriteTabs(in: first) }
        restoreShortcutTabs()
        if !LocalFiles.recoveryNotices.isEmpty { message = tr("部分本地资料读取失败，已保留原文件并尝试恢复备份") + "：" + LocalFiles.recoveryNotices.joined(separator: ", ") }
    }
    func owner(of id: UUID) -> BrowserWindowState? { windows.first { $0.ids.contains(id) } }
    func setSiteAppearance(_ appearance: SiteAppearance, origin: String) {
        guard !isPrivate, !isQuitting, WebsiteOrigin.parse(origin) == origin else { return }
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
        window.lastActiveChanged = { [weak self] old, new in
            guard let self else { return }
            let now = Date()
            if let old { self.tabs[old]?.lastUsedAt = now }
            if let new { self.tabs[new]?.lastUsedAt = now }
        }
    }
    func focusedTab(in window: BrowserWindowState) -> BrowserTab? { window.preview ?? window.active.flatMap { tabs[$0] } }
    func splitLinks(in window: BrowserWindowState) -> [String]? {
        guard window.preview == nil, let ids = window.currentLayout?.ids, ids.count > 1 else { return nil }
        let urls = ids.compactMap { tabs[$0]?.url }.filter(AddressCopyText.isWebLink)
        guard urls.count == ids.count else { return nil }
        return urls.map(AddressCopyText.cleanLink)
    }
    func commandAvailable(_ command: BrowserCommand, in window: BrowserWindowState) -> Bool {
        if isPrivate && [.history, .bookmarks, .restoreClosed, .restoreCleared, .restoreDeduplicated, .archive].contains(command) { return false }
        if window.isQuickLink && [.toggleSidebar, .splitRight, .splitBottom, .detach, .pin, .toggleFavorite].contains(command) { return false }
        let tab = focusedTab(in: window)
        switch command {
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
        case .resetPinned:
            guard let tab, let address = tab.residentAddress else { return false }
            return !BrowserTab.sameResidentAddress(tab.url, address)
        case .unsplit: return (window.currentLayout?.ids.count ?? 0) > 1 && window.preview == nil
        case .detach: return window.ids.count > 1 && window.preview == nil
        case .splitRight, .splitBottom: return window.preview == nil && (window.currentLayout?.ids.count ?? 4) < 4 && window.active != nil
        case .pin: return window.preview == nil && tab != nil && tab?.url != "about:blank"
        case .toggleFavorite:
            guard !window.closing, window.preview == nil, let tab else { return false }
            return tab.favoriteID != nil || canDropFavorite(tab.id, in: window.id, before: nil)
        case .find, .printPage, .mute, .developerTools, .zoomIn, .zoomOut, .resetZoom: return tab != nil && tab?.url != "about:blank"
        default: return true
        }
    }
    func performCommand(_ command: BrowserCommand, in window: BrowserWindowState) {
        guard commandAvailable(command, in: window) else { return }
        if command == .copyURL { if let url = focusedTab(in: window)?.url, url != "about:blank" { AddressCopy.copy(url, windowID: window.id) }; return }
        dismissAddress(in: window)
        let tab = focusedTab(in: window)
        switch command {
        case .copyURL: break
        case .copyCleanURL: if let tab { AddressCopy.copy(AddressCopyText.cleanLink(tab.url), windowID: window.id) }
        case .copySplitLinks:
            if let links = splitLinks(in: window) { AddressCopy.copy(links.joined(separator: "\n"), windowID: window.id) }
        case .capturePage: window.captureTab = tab
        case .fillPassword:
            if let tab { window.passwordTarget = BrowserPasswordTarget(tab: tab, url: tab.url) }
        case .archive: window.library = command.titleKey
        case .settings: showSettings?()
        case .newWindow: newWindow()
        case .restoreClosed: restoreClosedTab(in: window)
        case .clearTabs: clearOrdinaryTabs(in: window)
        case .deduplicateTabs: deduplicateTabs(in: window)
        case .restoreDeduplicated: restoreClearedTabs(in: window, deduplicated: true)
        case .restoreCleared: restoreClearedTabs(in: window)
        case .toggleSidebar:
            window.sidebarRevealTask?.cancel(); window.sidebarRevealTask = nil
            window.floatingSidebar = false; window.sidebarPointerKnown = false; window.sidebarHovered = false
            if !preferences.values.sidebarVisible { preferences.values.sidebarVisible = true; window.sidebarHidden = false }
            else { window.sidebarHidden.toggle() }
        case .splitRight, .splitBottom:
            guard let target = window.active else { return }
            openAddress(in: window, newTab: true)
            window.pendingSplit = (target, command == .splitRight ? .right : .bottom)
        case .unsplit: if let id = window.active { unsplit(id) }
        case .detach: if let id = window.active { detach(id) }
        case .pin: if let tab { setPinned(tab.id, !tab.pinned) }
        case .toggleFavorite:
            guard let tab else { return }
            if tab.favoriteID != nil { setPinned(tab.id, false) }
            else { dropFavorite(tab.id, in: window.id, before: nil) }
        case .resetPinned: if let id = tab?.id { resetPinned(id) }
        case .mute: tab?.toggleMute()
        case .find: tab?.findFocusRequest &+= 1; tab?.showFind = true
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
    func selectTab(_ id: UUID, cycling: Bool = false) {
        guard let window = owner(of: id), !window.closing else { return }
        if !cycling { finishTabCycle() }
        if preferences.values.browsing.enabled(.resetPinnedOnOpen), window.active != id,
           tabs[id]?.residentAddress != nil {
            resetPinned(id)
        }
        let wasEditing = window.showCommand
        dismissAddress(in: window, refocusPage: false)
        window.active = id
        activateWindow?(window.id)
        if wasEditing { tabs[id]?.web?.focusPage() }
        if preferences.values.resolvedSidebarAppearance.followPage { tabs[id]?.web?.refreshPageColor() }
        if preferences.values.browsing.enabled(.tabPageColor) { tabs[id]?.web?.setContentColorTracking(true) }
        scheduleSave()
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
        if pinned, !residentOrder.contains(.tab(id)) {
            let existing = shortcuts.map { ResidentReference.shortcut($0.id) } + windows.flatMap(\.ids).filter { $0 != id && tabs[$0]?.pinned == true && tabs[$0]?.favoriteID == nil }.map { .tab($0) }
            for item in existing where !residentOrder.contains(item) { residentOrder.append(item) }
            residentOrder.append(.tab(id))
        }
        if !pinned { residentOrder.removeAll { $0 == .tab(id) } }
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
            window.cycleIDs = order.filter { valid.contains($0) && seen.insert($0).inserted }
            window.cycleIndex = window.active.flatMap { window.cycleIDs.firstIndex(of: $0) } ?? 0
        }
        guard !window.cycleIDs.isEmpty else { return }
        window.cycleIndex = (window.cycleIndex + (backwards ? -1 : 1) + window.cycleIDs.count) % window.cycleIDs.count
        selectTab(window.cycleIDs[window.cycleIndex], cycling: true)
    }
    func finishTabCycle() { for window in windows { window.cycleIDs = [] } }
    func restoreClosedTab(in destination: BrowserWindowState?, entryID: UUID? = nil) {
        let index: Int
        if let entryID {
            guard let found = closedTabs.firstIndex(where: { $0.id == entryID }) else { return }
            index = found
        } else {
            guard let last = closedTabs.indices.last else { return }
            index = last
        }
        let entry = closedTabs.remove(at: index), saved = entry.tab
        forgetClearedEntry(entry.id)
        let window: BrowserWindowState
        if let original = windows.first(where: { $0.id == entry.windowID && !$0.closing }) { window = original }
        else if let destination, windows.contains(where: { $0 === destination && !$0.closing }) { window = destination }
        else { window = BrowserWindowState(); windows.append(window); createWindow?(window) }
        let tab = BrowserTab(url: saved.url, title: saved.title)
        tab.openedFromResidentDrag = saved.openedFromResidentDrag == true
        tab.store = self; tab.customTitle = saved.customTitle; tab.customIcon = saved.customIcon; tab.pinned = saved.pinned ?? false; tab.favoriteID = saved.favoriteID; tab.contentColorHex = saved.contentColorHex; tab.pinnedURL = saved.pinnedURL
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
    func newWindow(url: String = "about:blank", quickLink: Bool = false) {
        let window = BrowserWindowState()
        window.isQuickLink = quickLink
        windows.append(window)
        if url != "about:blank" { newTab(url: url, in: window) }
        ensureFavoriteTabs(in: window)
        if url == "about:blank" { openAddress(in: window, newTab: true) }
        createWindow?(window)
    }
    func newTab(url: String = "about:blank", in window: BrowserWindowState?, activate: Bool = true) {
        guard let window = window ?? windows.first(where: { !$0.isQuickLink && !$0.closing }) else { newWindow(url: url); return }
        if window.isQuickLink && !window.ids.isEmpty { promoteQuickLink(window) }
        let tab = BrowserTab(url: url); tab.store = self; tabs[tab.id] = tab
        let options = preferences.values.browsing
        let index = options.enabled(.newTabOnTop) ? 0 : options.enabled(.newTabAdjacent) ? (window.groups.firstIndex { $0.ids.contains(window.active ?? UUID()) }.map { $0 + 1 } ?? window.groups.count) : window.groups.count
        window.groups.insert(.page(tab.id), at: index)
        if activate {
            dismissAddress(in: window, refocusPage: false)
            window.active = tab.id
            if url == "about:blank" { window.commandText = ""; window.commandEditsCurrent = true; window.showCommand = true }
        }
        scheduleSave()
    }
    func openExternalURL(_ url: URL, in regularWindow: BrowserWindowState?) {
        guard !isPrivate, !isQuitting else { return }
        switch ExternalLinkRule.destination(for: url, options: preferences.values.browsing) {
        case .currentWindow: newTab(url: url.absoluteString, in: regularWindow)
        case .quickWindow: newWindow(url: url.absoluteString, quickLink: true)
        case .newWindow: newWindow(url: url.absoluteString)
        }
    }
    func promoteQuickLink(_ window: BrowserWindowState) {
        guard window.isQuickLink, !window.closing else { return }
        window.isQuickLink = false
        ensureFavoriteTabs(in: window)
        scheduleSave()
    }
    func importArcSidebar(_ links: [ArcSidebarLink]) -> [ArcSidebarRole: Int]? {
        guard !isQuitting, !isPrivate else { return nil }
        guard !links.isEmpty else { return [:] }
        let existingWindow = windows.first { !$0.closing }
        let window = existingWindow ?? BrowserWindowState()
        let previousShortcuts = shortcuts, previousOrder = residentOrder
        let previousGroups = window.groups, previousActive = window.active
        var favoriteURLs = Set(shortcuts.filter { $0.favoriteRow != true }.map(\.url))
        var pinnedURLs = Set(window.ids.compactMap { tabs[$0] }.filter(\.pinned).map { $0.pinnedURL ?? $0.url })
        var openURLs = Set(tabs.values.filter { owner(of: $0.id) != nil }.map(\.url))
        var addedTabs: [UUID] = []
        var added: [ArcSidebarRole: Int] = [:]

        for link in links {
            let title = String(link.title.prefix(160))
            if link.role == .favorite {
                guard favoriteURLs.insert(link.url).inserted else { continue }
                let shortcut = BrowserShortcut(title: title, url: link.url, mark: "globe")
                shortcuts.append(shortcut)
            } else {
                let pinned = link.role == .pinned
                guard pinned ? pinnedURLs.insert(link.url).inserted : openURLs.insert(link.url).inserted else { continue }
                openURLs.insert(link.url)
                let tab = BrowserTab(url: link.url, title: title)
                tab.store = self
                tab.pinned = pinned
                tab.pinnedURL = pinned ? link.url : nil
                if pinned { tab.customTitle = title }
                tabs[tab.id] = tab
                window.groups.append(.page(tab.id))
                addedTabs.append(tab.id)
            }
            added[link.role, default: 0] += 1
        }
        guard !added.isEmpty else { return [:] }
        if window.active == nil { window.active = addedTabs.first }
        if existingWindow == nil, !addedTabs.isEmpty { windows.append(window) }
        guard saveNow() else {
            shortcuts = previousShortcuts; residentOrder = previousOrder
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
        tab.pendingSuspend = false; tab.pendingReset = nil
        if let web = tab.web {
            let host = owner(of: id).flatMap { pageCloseConfirmationWindow?($0.id) }
            web.closePage(withConfirmationWindow: host)
        } else { removeClosedTab(id) }
    }
    func removeClosedTab(_ id: UUID) {
        updateFavoriteMetadata(id)
        // Commit removal only after Chromium approves closing the page. A
        // cancelled beforeunload prompt must keep the favorite and its order.
        if let tab = tabs[id], tab.pendingFavoriteRemoval {
            removeFavoriteDefinition(for: id)
            tab.pendingFavoriteRemoval = false; tab.pinned = false; tab.pinnedURL = nil
        }
        let keepRecovery = pendingTabClears.values.first(where: { $0.current == id })?.keepRecovery ?? true
        if !isQuitting, !isPrivate, let tab = tabs[id], tab.pendingArchive {
            recordArchive(tab, date: Date())
        } else if !isQuitting, !isPrivate, keepRecovery, let tab = tabs[id], tab.favoriteID == nil, tab.url != "about:blank", let window = owner(of: id),
           let index = window.groups.firstIndex(where: { $0.ids.contains(id) }) {
            let entry = recordClearedTab(tab) ?? ClosedTab(tab: tab.snapshot, windowID: window.id, layout: window.groups[index], index: index)
            closedTabs.append(entry)
            closedTabs = Array(closedTabs.suffix(30))
        }
        for window in windows {
            let next = preferences.values.browsing.enabled(.recentOnClose) && window.active == id ? window.recentIDs.first { $0 != id && window.ids.contains($0) } : nil
            window.remove(id); if let next { window.active = next }
            if window.preview?.id == id { window.preview = nil }
        }
        tabs.removeValue(forKey: id)
        finishTabClearRequest(id)
        residentOrder.removeAll { $0 == .tab(id) }
        let empty = windows.filter { $0.groups.isEmpty && $0.closing }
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
        guard tabs[id] != nil, let source = owner(of: id), !source.closing else { return false }
        switch action {
        case .favorite(let windowID, let before, let folder): return canDropFavorite(id, in: windowID, before: before, folder: folder)
        case .resident(let windowID, let before):
            guard let destination = windows.first(where: { $0.id == windowID && !$0.closing }), tabs[id]?.url != "about:blank", before != .tab(id) else { return false }
            return before == nil || residentItems(in: destination).contains(before!)
        case .split(let target, _):
            guard target != id, let destination = owner(of: target), !destination.closing,
                  let group = destination.groups.first(where: { $0.ids.contains(target) }) else { return false }
            return group.ids.contains(id) || group.ids.count < 4
        case .tab(let windowID, let before):
            guard before != id, let destination = windows.first(where: { $0.id == windowID }), !destination.closing else { return false }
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
        guard !isQuitting, residentDropAddress(item) != nil else { return false }
        switch action {
        case .tab(let windowID, let before):
            guard let window = windows.first(where: { $0.id == windowID && !$0.closing }) else { return false }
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
        guard canOpenResidentDrop(item, action: action), let address = residentDropAddress(item) else { return nil }
        let tab = BrowserTab(url: address)
        tab.store = self
        tab.openedFromResidentDrag = true
        return applyPageDrop(tab.id, action: action, source: nil, opening: tab) ? tab.id : nil
    }
    private func residentDropAddress(_ item: ResidentReference) -> String? {
        switch item {
        case .shortcut(let id):
            return shortcuts.first { $0.id == id && $0.favoriteRow != true }?.url
        case .tab(let id):
            guard let tab = tabs[id], tab.pinned, owner(of: id)?.closing == false else { return nil }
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
            proposed[wi].groups[gi] = proposed[wi].groups[gi].inserting(id, beside: target, edge: edge)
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
                windows.append(created); createWindow?(created)
            }
        }
        let keep = Set(proposed.map(\.id))
        let emptied = windows.filter { !keep.contains($0.id) }
        for window in emptied { window.groups = []; window.active = nil }
        windows.removeAll { !keep.contains($0.id) }
        for window in emptied { closeWindow?(window.id) }
        // A layout change must not leave an address/Peek overlay blocking the drop.
        if let destination = owner(of: id) { dismissAddress(in: destination, refocusPage: false) }
        if let source { dismissAddress(in: source, refocusPage: false) }
        if unpins { setPinned(id, false) }
        scheduleSave(); return true
    }
    func split(_ id: UUID, beside target: UUID, edge: SplitEdge) {
        if !canDrop(id, action: .split(target: target, edge: edge)), id != target { message = tr("同一窗口的分屏最多四页"); return }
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
    func grid(_ window: BrowserWindowState) {
        guard let group = window.currentLayout, group.ids.count == 4, let index = window.groups.firstIndex(of: group) else { return }
        captureLayout(); let ids = group.ids
        window.groups[index] = .split(vertical: true, first: .split(vertical: false, first: .page(ids[0]), second: .page(ids[1])), second: .split(vertical: false, first: .page(ids[2]), second: .page(ids[3])))
        scheduleSave()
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
            if let existing = windows.first(where: { $0.id == saved.id }) {
                if existing.groups != saved.groups { existing.groups = saved.groups }
                if existing.active != saved.active { existing.active = saved.active }
                existing.splitFractions = saved.splitFractions ?? [:]
            }
            else {
                let window = BrowserWindowState(id: saved.id, groups: saved.groups, active: saved.active)
                window.savedFrame = saved.frame; window.splitFractions = saved.splitFractions ?? [:]
                windows.append(window); createWindow?(window)
            }
        }
        let preserved = Set(restored.map(\.id))
        for window in old where !preserved.contains(window.id) { window.groups = []; closeWindow?(window.id) }
        windows.removeAll { !preserved.contains($0.id) }; scheduleSave()
    }
    func openPreview(_ url: String, from id: UUID) {
        guard let window = owner(of: id) else { return }
        if let previous = window.preview { close(previous.id) }
        let tab = BrowserTab(url: url); tab.store = self; tabs[tab.id] = tab; window.preview = tab
    }
    func promotePreview(_ window: BrowserWindowState) {
        guard let tab = window.preview else { return }
        window.preview = nil; window.groups.append(.page(tab.id)); window.active = tab.id; tab.applyPreferences(); scheduleSave()
    }
    func splitPreview(_ window: BrowserWindowState) {
        guard let preview = window.preview, let target = window.active,
              let group = window.currentLayout, group.ids.count < 4 else { return }
        // Promote only after validating the destination; a failed split keeps Peek intact.
        guard window.groups.contains(group) else { return }
        promotePreview(window)
        split(preview.id, beside: target, edge: .right)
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
        history = since.map { cutoff in history.filter { $0.date < cutoff } } ?? []; closedTabs = []; clearedTabBatches = []
        archivedTabs.removeAll { entry in since.map { entry.date >= $0 } ?? true }
        for tab in tabs.values { tab.pendingArchive = false }
        for operation in pendingTabClears.values { operation.keepRecovery = false; operation.remaining = [] }
        windows.forEach {
            $0.clearConfirmationTask?.cancel(); $0.clearConfirmationBatchID = nil
            $0.deduplicationNoticeTask?.cancel(); $0.deduplicationNotice = nil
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
        } catch { message = tr("无法保存本地资料") + ": " + error.localizedDescription; return false }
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
        let savedWindows = windows.filter { !$0.closing && !$0.isQuickLink }.map(\.snapshot)
        let ids = Set(savedWindows.flatMap { $0.groups.flatMap(\.ids) })
        let session = BrowserSession(tabs: tabs.values.filter { ids.contains($0.id) }.map(\.snapshot), windows: savedWindows,
            shortcuts: shortcuts, extensions: extensions, closedTabs: closedTabs, clearedTabBatches: clearedTabBatches, residentOrder: residentOrder,
            downloads: downloads, libraryStoredSeparately: true, favoriteFolders: favoriteFolders.isEmpty ? nil : favoriteFolders,
            archivedTabs: archivedTabs.isEmpty ? nil : archivedTabs)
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
            self.message = tr("无法保存本地资料") + ": " + error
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
    func commandSwitchTabs(in window: BrowserWindowState) -> [BrowserTab] {
        guard preferences.values.browsing.enabled(.suggestTabs) else { return [] }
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
        if !remember || window.commandEditsCurrent != !newTab || window.commandText.isEmpty {
            window.commandMode = false
            window.commandText = newTab ? "" : window.active.flatMap { tabs[$0]?.url == "about:blank" ? "" : tabs[$0]?.url } ?? ""
        }
        window.commandEditsCurrent = !newTab; window.showCommand = true
    }

    func dismissAddress(in window: BrowserWindowState, refocusPage: Bool = true) {
        guard window.showCommand else { return }
        window.pendingSplit = nil
        window.showCommand = false
        if !preferences.values.browsing.enabled(.rememberDraft) {
            window.commandMode = false
            window.commandText = ""
        }
        if refocusPage { focusedTab(in: window)?.web?.focusPage() }
    }

    func submitAddress(_ url: String, in window: BrowserWindowState, newTab: Bool = false) {
        let pending = window.pendingSplit; window.pendingSplit = nil
        window.commandMode = false
        window.commandText = ""
        if !newTab, window.commandEditsCurrent, let tab = window.active.flatMap({ tabs[$0] }) {
            if tab.residentAddress != nil, !BrowserTab.sameResidentAddress(url, tab.url) {
                self.newTab(url: url, in: window)
            } else {
                tab.navigate(url); window.showCommand = false; tab.web?.focusPage()
            }
        } else {
            self.newTab(url: url, in: window)
            if let pending, let id = window.active, owner(of: pending.target) === window {
                split(id, beside: pending.target, edge: pending.edge)
            }
        }
    }
    func closeFromInteraction(_ id: UUID, middle: Bool = false) {
        let options = preferences.values.browsing
        if middle && !options.enabled(.middleClickClose) { selectTab(id); return }
        guard let tab = tabs[id], !tab.pendingSuspend, let window = owner(of: id) else { return }
        if tab.favoriteID != nil { tab.pendingFavoriteRemoval = true; close(id); return }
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
