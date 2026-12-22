import Combine
import SwiftUI
import Translation

enum SuyeStyle {
    static let sidebar = Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(calibratedRed: 0.15, green: 0.17, blue: 0.16, alpha: 1) : NSColor(calibratedRed: 0.91, green: 0.92, blue: 0.90, alpha: 1) })
    static let selected = Color.primary.opacity(0.09)
    static let accent = Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(calibratedRed: 0.67, green: 0.78, blue: 0.67, alpha: 1) : NSColor(calibratedRed: 0.33, green: 0.45, blue: 0.36, alpha: 1) })
}
struct BrowserView: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var window: BrowserWindowState
    @EnvironmentObject var preferences: Preferences
    @Environment(\.colorScheme) private var scheme
    @State private var liveSidebarWidth: Double?
    @State private var sidebarHeight: Double = 550
    @State private var residentSectionHeight: Double = 0
    @State private var favoriteHeight: Double = 0
    @State private var favoriteResizeStart: Double?
    @GestureState private var favoriteResizeOffset: Double?
    private var sectionBudget: SidebarSectionBudget { SidebarSectionBudget.resolve(height: sidebarHeight) }
    private var maximumFavoriteHeight: Double { max(sectionBudget.favorites, sidebarHeight - residentSectionHeight - 300) }
    private var favoriteHeightLimit: Double {
        if let start = favoriteResizeStart, let offset = favoriteResizeOffset { return clampedFavoriteHeight(start + offset) }
        guard let height = preferences.values.sidebarFavoriteHeight, height.isFinite else { return sectionBudget.favorites }
        return clampedFavoriteHeight(height)
    }
    private func clampedFavoriteHeight(_ height: Double) -> Double {
        min(maximumFavoriteHeight, max(preferences.values.resolvedTabRowHeight, height))
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var renameTarget: BrowserTab?
    @State private var addressHovered = false
    @State private var extensionsOpen = false
    @State private var importing = false
    @State private var showSpaceSwitcher = false
    @State private var showWindowSwitcher = false
    @State private var spaceEditor: BrowserSpace?
    @State private var pageTint: (id: UUID, hex: String?)?
    var sidebarWidth: Double { liveSidebarWidth ?? preferences.values.resolvedSidebarWidth }
    var sidebarVisible: Bool { !window.isQuickLink && preferences.values.sidebarVisible && !window.sidebarHidden }
    private var horizontalTabs: Bool { !window.isQuickLink && preferences.values.browsing.enabled(.horizontalTabs) }
    private var showsHorizontalTabs: Bool { horizontalTabs && !window.sidebarHidden }
    var showsIconSidebar: Bool { !window.isQuickLink && !sidebarVisible && !horizontalTabs && preferences.values.browsing.enabled(.iconSidebar) }
    static let iconSidebarWidth: CGFloat = 42
    private static let sidebarPadding: CGFloat = 8
    private var hasTopWindowDrag: Bool {
        preferences.values.enablesFullWidthWindowDrag && !window.isQuickLink && !window.isFullScreen
    }
    private var sidebarAppearance: SidebarAppearance {
        store.space(for: window.spaceID)?.appearance ?? preferences.values.resolvedSidebarAppearance
    }
    private var activeTab: BrowserTab? { window.active.flatMap { store.tabs[$0] } }
    private var pageTintUpdates: AnyPublisher<(id: UUID, hex: String?), Never> {
        guard sidebarAppearance.followPage, let activeTab else { return Empty().eraseToAnyPublisher() }
        let id = activeTab.id
        return activeTab.$pageColorHex.removeDuplicates().map { (id: id, hex: $0) }.eraseToAnyPublisher()
    }
    var body: some View {
        presentPageSheets(presentBrowsingSheets(browsingSurface))
    }

    private var browsingSurface: some View {
        let appearance = sidebarAppearance
        let border = preferences.values.windowBorder
        let inset = CGFloat(border.inset)
        let topChrome: CGFloat = window.isQuickLink ? 43 : 0
        let pageColor = pageTint?.id == window.active ? pageTint?.hex : activeTab?.pageColorHex
        let windowTint = window.isQuickLink ? nil : ThemeRGB.windowAccent(number: window.number)
        let palette = SidebarPalette(appearance: appearance, pageColor: pageColor, systemDark: scheme == .dark,
                                     opaque: reduceTransparency, windowTint: windowTint)
        let layout = ZStack(alignment: .topLeading) {
            HStack(spacing: 0) {
                if sidebarVisible {
                    sidebar(palette).frame(width: sidebarWidth)
                        .environment(\.sidebarPalette, palette)
                        .environment(\.colorScheme, palette.text.scheme)
                        .foregroundStyle(palette.text.primary.color)
                        .transition(.move(edge: .leading))
                } else if showsIconSidebar {
                    iconSidebar(palette)
                }
                VStack(spacing: 0) {
                    if showsHorizontalTabs { horizontalTabStrip(palette) }
                    browsingPane(palette)
                }
                // Let the window theme continue under the empty pane, with a
                // slight lift to keep the boundary with the sidebar visible.
                .background(window.currentLayout == nil ? Color.white.opacity(0.08) : Color(nsColor: .textBackgroundColor))
                .modifier(WindowPageBorder(appearance: border, sidebarVisible: sidebarVisible || showsIconSidebar))
                .overlay(alignment: .top) {
                    if hasTopWindowDrag, inset > 0 {
                        WindowDragRegion().frame(height: inset).accessibilityHidden(true)
                    }
                }
                .padding(.top, max(0, topChrome - inset))
                .overlayPreferenceValue(PageLoadingAnchors.self) { anchors in
                    GeometryReader { geometry in
                        let top = anchors.values.map { geometry[$0.bounds].minY }.min() ?? 0
                        ForEach(window.currentLayout?.ids ?? [], id: \.self) { id in
                            if let pane = anchors[id] {
                                let bounds = geometry[pane.bounds]
                                let halfHeight = PageLoadingIndicator.trackHeight / 2
                                PageLoadingIndicator(isLoading: pane.isLoading)
                                    // Keep lower-row loading bars in the bottom 3 pt of the divider.
                                    .scaleEffect(x: 1, y: bounds.minY > top ? 0.5 : 1, anchor: .bottom)
                                    .position(x: bounds.midX, y: max(halfHeight, bounds.minY - halfHeight))
                            }
                        }
                    }.allowsHitTesting(false)
                }
            }
            if sidebarVisible || liveSidebarWidth != nil {
                SidebarResizeHandle(
                    width: sidebarWidth,
                    resize: { width, collapsed in
                        liveSidebarWidth = width
                        window.sidebarCollapsedDuringResize = collapsed
                        if window.sidebarHidden != collapsed { window.sidebarHidden = collapsed }
                    },
                    commit: { width, collapsed in
                        if !collapsed { preferences.values.sidebarWidth = width }
                        window.sidebarCollapsedDuringResize = false
                        liveSidebarWidth = nil
                    },
                    cancel: {
                        window.sidebarHidden = false
                        window.sidebarCollapsedDuringResize = false
                        liveSidebarWidth = nil
                    }
                ).frame(width: 12)
                    .padding(.leading, sidebarWidth - 6)
            }
            if window.isQuickLink {
                quickLinkToolbar(palette)
                    .environment(\.sidebarPalette, palette)
                    .environment(\.colorScheme, palette.text.scheme)
                    .foregroundStyle(palette.text.primary.color)
            }
            if !window.isQuickLink && !sidebarVisible && !showsIconSidebar && preferences.values.browsing.enabled(.floatingSidebarButton) {
                FloatingSidebarButton(window: window)
            }
            if !window.isQuickLink && !sidebarVisible && window.floatingSidebar {
                sidebar(palette).frame(width: sidebarWidth)
                    .environment(\.sidebarPalette, palette)
                    .environment(\.colorScheme, palette.text.scheme)
                    .foregroundStyle(palette.text.primary.color)
                    .background { SidebarBackdrop(appearance: appearance, palette: palette) }
                    .clipShape(RoundedRectangle(cornerRadius: 12)).shadow(color: .black.opacity(0.20), radius: 16, x: 8)
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
            if let tab = window.preview {
                LinkPreviewPanel(tab: tab, store: store, window: window,
                                 webpageInsets: EdgeInsets(top: max(topChrome, inset),
                                                          leading: sidebarVisible ? sidebarWidth : (showsIconSidebar ? Self.iconSidebarWidth : inset),
                                                          bottom: inset, trailing: inset),
                                 showsOrigin: !sidebarVisible && !window.floatingSidebar && !window.isQuickLink,
                                 themeColor: palette.accent)
                    .id(tab.id)
            }
            if window.showCommand {
                CommandPanel(store: store, window: window, themeColor: palette.accent,
                             sidebarInset: sidebarVisible || window.floatingSidebar ? sidebarWidth : (showsIconSidebar ? Self.iconSidebarWidth : 0),
                             topInset: topChrome)
                    .transition(.identity)
            }
            if !window.cycleIDs.isEmpty {
                RecentTabSwitcher(tabs: window.visibleCycleIDs.compactMap { store.tabs[$0] },
                                  selection: window.cycleCandidate)
                    .allowsHitTesting(false)
            }
        }
        let observedLayout = layout
        .background { GeometryReader { size in Color.clear.onAppear { sidebarHeight = size.size.height }.onChange(of: size.size.height) { _, height in sidebarHeight = height } } }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: window.floatingSidebar)
        .onChange(of: window.active) { _, _ in
            window.selectionTranslation = nil
            if window.siteElementPick != nil { store.cancelSiteElementPick(in: window) }
            if !window.isQuickLink && !sidebarVisible && preferences.values.browsing.enabled(.compactFlash) {
                window.floatingSidebar = true; window.sidebarRevealTask?.cancel()
                let task = DispatchWorkItem { if !window.sidebarHovered { window.floatingSidebar = false } }; window.sidebarRevealTask = task
                DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: task)
            }
        }
        .onChange(of: sidebarVisible) { _, _ in window.sidebarRevealTask?.cancel(); window.floatingSidebar = false; window.sidebarPointerKnown = false }
        .onChange(of: window.showDownloads) { _, showing in
            if showing { window.hasUnseenDownloads = false }
        }
        .onChange(of: window.websitePermission.map { window.canShowSitePermission(for: $0.tabID) }) { _, visible in
            if visible == false { window.websitePermission?.request.resolve(.dismiss) }
        }
        .onDisappear {
            window.websitePermission?.request.resolve(.dismiss)
            window.sidebarRevealTask?.cancel()
            store.cancelSiteElementPick(in: window)
        }
        return observedLayout
        .overlay(alignment: .bottomTrailing) {
            if !sidebarVisible && !window.floatingSidebar,
               window.hasUnseenDownloads || window.showDownloads || store.downloadActivity.count > 0 {
                DownloadButton(store: store, window: window, floating: true).padding(12)
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.86, anchor: .bottomTrailing)))
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18),
                   value: window.hasUnseenDownloads || window.showDownloads || store.downloadActivity.count > 0)
        .overlay(alignment: .bottomTrailing) {
            if !sidebarVisible && !window.floatingSidebar && !window.isQuickLink &&
                (store.switchableWindows.count > 1 || window.customName != nil) {
                let showsDownloadButton = window.hasUnseenDownloads || window.showDownloads || store.downloadActivity.count > 0
                windowSwitcher(floating: true).padding(.bottom, 16).padding(.trailing, showsDownloadButton ? 54 : 12)
            }
        }
        .overlayPreferenceValue(DownloadButtonAnchor.self) { anchor in
            if !reduceMotion, let anchor, !window.downloadFlights.isEmpty {
                DownloadFlightOverlay(flights: window.downloadFlights, target: anchor, palette: palette)
            }
        }
        .overlay(alignment: .topTrailing) {
            if window.siteElementPick != nil {
                HStack(spacing: 8) {
                    Image(systemName: "cursorarrow")
                    Text(tr("点选要隐藏的元素"))
                    Button(tr("取消")) { store.cancelSiteElementPick(in: window) }
                        .buttonStyle(.borderless)
                }.font(.system(size: 12)).padding(10).background(.regularMaterial, in: Capsule())
                    .padding(.top, 16).padding(.trailing, 18)
            } else if window.showCopyConfirmation {
                CopyConfirmationToast().padding(.top, 16).padding(.trailing, 18)
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            } else if store.isPrivate {
                Label(tr(store.privateWindowTitle), systemImage: store.isGuest ? "person.crop.circle" : "eye.slash")
                    .labelStyle(.titleAndIcon).font(.caption.weight(.medium))
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(.regularMaterial, in: Capsule()).padding(.top, 12).padding(.trailing, 14)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if let id = window.clearConfirmationBatchID, let batch = store.clearedTabBatches.first(where: { $0.id == id }), store.canRestoreClearedTabs(in: window, deduplicated: batch.isDeduplication) {
                ClearTabsConfirmationToast(count: batch.entries.count, deduplicated: batch.isDeduplication) { store.restoreClearedTabs(in: window, deduplicated: batch.isDeduplication) }
                    .padding(18)
            } else if let notice = window.transientNotice {
                Text(notice).font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule()).padding(18)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: window.showCopyConfirmation)
        .overlay(alignment: .topTrailing) {
            if let notice = window.notice {
                BrowserNoticeCard(notice: notice, tint: palette.accent.color) { window.notice = nil }
                    .id(notice.id)
                    .padding(.top, max(topChrome, inset) + 44)
                    .padding(.trailing, inset + 16)
                    .transition(reduceMotion ? .opacity : .offset(y: -5).combined(with: .opacity))
                    .zIndex(1)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.20), value: window.notice?.id)
        .onReceive(NotificationCenter.default.publisher(for: .suyeDidCopy)) { note in
            if note.object as? String == window.id.uuidString { window.confirmCopy() }
        }
        .onReceive(pageTintUpdates) { value in
            if pageTint?.id != value.id || pageTint?.hex != value.hex { pageTint = value }
        }
        .background { SidebarBackdrop(appearance: appearance, palette: palette) }
        .background { WindowControlsVisibility(visible: window.isQuickLink || sidebarVisible || window.floatingSidebar || showsHorizontalTabs) }
        .ignoresSafeArea()
        .environment(\.locale, Locale(identifier: preferences.values.language))
    }

    private func presentBrowsingSheets<Content: View>(_ content: Content) -> some View {
        content
        .sheet(isPresented: Binding(get: { window.library != nil }, set: { if !$0 { window.library = nil } })) {
            if window.library == BrowserCommand.archive.titleKey { ArchivedTabsPanel(store: store, window: window) }
            else if window.library == BrowserCommand.deduplicateTabs.titleKey { DuplicateTabsPanel(store: store, window: window) }
            else { BrowserLibraryPanel(store: store, window: window) }
        }
        .sheet(item: $renameTarget) { tab in RenameTabPanel(tab: tab) { store.renameTab(tab.id, to: $0) } }
        .sheet(item: $window.tabCollectionEditor) { group in
            TabCollectionEditor(collection: group) { store.editTabCollection($0, in: window) }
        }
        .sheet(item: $window.favoriteFolderEditor) { request in FavoriteFolderEditor(request: request, store: store, window: window) }
        .sheet(isPresented: $importing) { BrowserImportPanel(store: store) }
        .sheet(isPresented: $window.showsMediaControls) {
            BrowserMediaPanel(store: store)
        }
        .sheet(isPresented: $window.showsTabSearch) { TabSearchPanel(store: store, window: window) }
        .sheet(isPresented: $window.showsWindowRename) {
            WindowNamePanel(name: window.customName ?? "") { store.renameWindow(window, to: $0) }
        }
    }

    private func presentPageSheets<Content: View>(_ content: Content) -> some View {
        content
        .background {
            if #available(macOS 15.0, *) {
                Color.clear.translationPresentation(
                    isPresented: Binding(get: { window.selectionTranslation != nil }, set: { if !$0 { window.selectionTranslation = nil } }),
                    text: window.selectionTranslation ?? ""
                ).allowsHitTesting(false)
            }
        }
        .sheet(item: $window.addressFillTarget) { target in BrowserAddressPanel(target: target, window: window) }
        .sheet(item: $window.webAppsRequest) { request in InstalledWebAppsPanel(store: store, candidate: request.candidate) }
        .sheet(isPresented: Binding(get: { window.shareQRCode != nil }, set: { if !$0 { window.shareQRCode = nil } })) {
            if let address = window.shareQRCode { PageQRCode(address: address) }
        }
        .sheet(item: $spaceEditor) { space in
            SpaceEditor(space: space, isNew: store.space(for: space.id) == nil) { title, appearance in
                store.saveSpace(id: store.space(for: space.id)?.id, title: title, appearance: appearance)
            }
        }
        .sheet(item: $window.siteAppearanceTab, onDismiss: { store.beginSiteElementPick(in: window) }) { tab in
            if let origin = WebsiteOrigin.parse(tab.url) {
                SiteAppearancePanel(store: store, window: window, tab: tab, origin: origin).environmentObject(preferences)
            }
        }
        .sheet(item: $window.captureTab) { tab in PageCapturePanel(tab: tab, windowID: window.id) }
        .sheet(item: $window.shelf) { shelf in SavedBrowsingPanel(shelf: shelf, store: store, window: window) }
        .sheet(isPresented: Binding(get: { window.linkListDraft != nil }, set: { if !$0 { window.linkListDraft = nil } }), onDismiss: {
            store.focusedTab(in: window)?.requestPageFocus()
        }) {
            OpenLinkListPanel(text: window.linkListDraft ?? "") { store.openLinkList($0, in: window) }
        }
        .sheet(item: $window.passwordTarget) { target in
            BrowserCredentialPanel(store: .local(profile: LocalFiles.directory, bundleID: Bundle.main.bundleIdentifier),
                                   target: target, window: window)
        }
    }
    private func iconSidebar(_ palette: SidebarPalette) -> some View {
        VStack(spacing: 5) {
            iconButton("sidebar.left", "显示侧栏", size: 16) { store.performCommand(.toggleSidebar, in: window) }
            iconButton("plus", "新标签页", size: 15) { store.toggleNewTabInput(in: window) }
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    TimelineView(.everyMinute) { _ in
                        LazyVStack(spacing: 3) {
                            ForEach(store.sidebarTabRows(in: window, iconsOnly: true)) { row in
                                switch row {
                                case .inactive(let ids):
                                    InactiveTabsHeader(ids: ids, store: store, window: window, iconsOnly: true)
                                case .page(let layout, let inactivity):
                                    ForEach(layout.ids, id: \.self) { id in
                                        if let tab = store.tabs[id] {
                                            CompactSidebarTab(tab: tab, window: window, store: store, inactivity: inactivity).id(id)
                                        }
                                    }
                                case .collection: EmptyView()
                                }
                            }
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .onChange(of: window.active, initial: true) { _, id in
                    if let id, store.draggingID == nil {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { proxy.scrollTo(id) }
                    }
                }
            }
        }.padding(.vertical, 7).frame(width: Self.iconSidebarWidth)
            .foregroundStyle(palette.text.primary.color)
            .environment(\.sidebarPalette, palette)
    }
    private func quickLinkToolbar(_ palette: SidebarPalette) -> some View {
        let tab = store.focusedTab(in: window)
        return HStack(spacing: 10) {
            if !window.isFullScreen { WindowControlsAnchor().frame(width: 66, height: 32) }
            if let tab { NavigationButtons(tab: tab) }
            Button { store.openAddress(in: window, newTab: tab == nil) } label: {
                Text(tab?.domain ?? tr("访问地址栏")).font(.system(size: 12, weight: .medium)).foregroundStyle(palette.text.secondary.color)
                    .lineLimit(1).padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 28)
                    .contentShape(Rectangle())
            }.buttonStyle(ChromeIconButtonStyle()).help(tab?.url ?? tr("访问地址栏"))
                .accessibilityLabel(tr("地址栏")).accessibilityValue(tab?.url ?? "")
            if window.webApp != nil {
                iconButton("arrow.up.right.square", "在浏览窗口中打开", size: 15, width: 30, height: 30) {
                    if let tab { store.openInRegularBrowserWindow(tab.url) }
                }
            } else if !store.isPrivate {
                Menu {
                    Button(tr("默认空间")) { store.moveQuickLink(from: window, toSpace: nil) }
                    ForEach(store.spaces) { space in
                        Button(space.title) { store.moveQuickLink(from: window, toSpace: space.id) }
                    }
                } label: {
                    Image(systemName: "arrow.right.to.line").frame(width: 30, height: 30)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help(tr("移到空间")).accessibilityLabel(tr("移到空间"))
                    .disabled(tab == nil || window.preview != nil)
            }
            if window.webApp == nil {
                iconButton("arrow.up.right.square", "在完整窗口中打开", size: 15, width: 30, height: 30) { store.promoteQuickLink(window) }
            }
        }.padding(.horizontal, 8).frame(height: 42)
    }
    private func spaceMenu(_ palette: SidebarPalette) -> some View {
        let current = store.space(for: window.spaceID)
        let title = current?.title ?? tr("默认空间")
        return Button { showSpaceSwitcher.toggle() } label: {
            Image(systemName: "diamond.fill")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(palette.spaceIcon.color)
                .frame(width: 28, height: 24)
        }
        .buttonStyle(ChromeIconButtonStyle())
        .help(tr("切换空间") + " · " + title)
        .accessibilityLabel(tr("切换空间")).accessibilityValue(title)
        .accessibilityIdentifier("sidebar-space-menu")
        .popover(isPresented: $showSpaceSwitcher, arrowEdge: .bottom) {
            SpaceSwitcherPanel(spaces: store.spaces, current: current, defaultAppearance: preferences.values.resolvedSidebarAppearance,
                               openSpaceIDs: Set(store.switchableWindows.map(\.spaceID)),
                               select: { id in
                showSpaceSwitcher = false
                if id != current?.id { store.openSpace(id) }
            }, create: {
                showSpaceSwitcher = false
                var appearance = sidebarAppearance
                appearance.followPage = false
                spaceEditor = BrowserSpace(title: "", appearance: appearance)
            }, edit: { space in
                showSpaceSwitcher = false
                spaceEditor = space
            })
            .onExitCommand { showSpaceSwitcher = false }
        }
    }
    private func windowSwitcher(floating: Bool = false) -> some View {
        let count = store.switchableWindows.count
        let number = window.number.formatted(.number.grouping(.never))
        let total = count == 1 ? tr("共 1 个窗口") : String(format: tr("共 %lld 个窗口"), Int64(count))
        let detail = store.windowLabel(window) + " · " + total
        return Button { showWindowSwitcher.toggle() } label: {
            HStack(spacing: 4) {
                WindowColorIcon(number: window.number)
                Text(number + "/" + count.formatted(.number.grouping(.never)))
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                if let name = window.customName {
                    Text(name).font(.system(size: 11, weight: .medium))
                        .lineLimit(1).frame(maxWidth: 48, alignment: .leading)
                }
            }
            .padding(.horizontal, 6).frame(height: floating ? 28 : 24)
            .fixedSize(horizontal: true, vertical: false)
        }
        .buttonStyle(ChromeIconButtonStyle())
        .background { if floating { RoundedRectangle(cornerRadius: 7).fill(.regularMaterial) } }
        .help(tr("切换窗口") + " · " + detail)
        .accessibilityLabel(tr("切换窗口")).accessibilityValue(detail)
        .accessibilityIdentifier("browser-window-switcher")
        .popover(isPresented: $showWindowSwitcher, arrowEdge: .bottom) {
            WindowSwitcherPanel(store: store, current: window, activate: { destination in
                showWindowSwitcher = false
                if destination != window.id { store.activateWindow?(destination) }
            }, rename: {
                showWindowSwitcher = false
                window.showsWindowRename = true
            }, merge: {
                showWindowSwitcher = false
                store.mergeAllWindows(into: window)
            })
            .onExitCommand { showWindowSwitcher = false }
        }
    }
    private var sidebarGroups: [PageLayout] {
        guard let preview = store.dragPreview, case .tab(let windowID, let before) = preview.action,
              windowID == window.id, case .tab(let id) = preview.item else { return window.groups }
        var groups = window.groups.compactMap { $0.removing(id) }
        let index = before.flatMap { next in groups.firstIndex { $0.ids.contains(next) } } ?? groups.count
        groups.insert(.page(id), at: index)
        return groups
    }
    private func tabRevealTarget(in rows: [SidebarTabRow]) -> UUID? {
        guard let id = window.active, !store.isResidentTab(id) else { return nil }
        for row in rows {
            switch row {
            case .page(let layout, _) where layout.ids.contains(id): return id
            case .collection(let group) where group.collapsed && group.members.contains(id): return group.id
            default: continue
            }
        }
        return nil
    }

    private func horizontalTabStrip(_ palette: SidebarPalette) -> some View {
        HStack(spacing: 4) {
            if !sidebarVisible && !window.isFullScreen { WindowControlsAnchor().frame(width: 66, height: 32) }
            TimelineView(.everyMinute) { _ in
                let rows = store.sidebarTabRows(in: window, layouts: sidebarGroups)
                let target = tabRevealTarget(in: rows)
                TabListScroll(axis: .horizontal, indicators: .never, target: target, active: window.active,
                              request: window.tabRevealRequest, dragging: store.draggingID != nil) { _, _ in
                    HStack(spacing: 4) {
                        ForEach(rows) { sidebarTabRow($0, revealTarget: target, horizontal: true) }
                    }.padding(.horizontal, 2)
                }
            }.frame(maxWidth: .infinity)
                .background { TabDropAnchor(kind: .horizontalStrip, windowID: window.id) }
            iconButton("plus", "新标签页", size: 14) { store.openAddress(in: window, newTab: true) }
            iconButton("magnifyingglass", "搜索标签页…", size: 14) { window.showsTabSearch = true }
        }.padding(.horizontal, 6).frame(height: 43)
            .background { SidebarBackdrop(appearance: sidebarAppearance, palette: palette) }
            .environment(\.sidebarPalette, palette)
            .environment(\.colorScheme, palette.text.scheme)
            .foregroundStyle(palette.text.primary.color)
    }

    @ViewBuilder private func sidebarTabRow(_ row: SidebarTabRow, revealTarget: UUID?, horizontal: Bool = false) -> some View {
        switch row {
        case .inactive(let ids):
            InactiveTabsHeader(ids: ids, store: store, window: window, horizontal: horizontal)
                .frame(width: horizontal ? 154 : nil)
        case .collection(let group):
            TabCollectionHeader(collection: group, store: store, window: window)
                .frame(width: horizontal ? 130 : nil)
                .tabRevealAnchor(revealTarget == group.id).id(group.id)
        case .page(let group, let inactivity):
            let visible = group.ids.filter { id in
                if !store.isResidentTab(id) { return true }
                if let preview = store.dragPreview, case .tab(let windowID, _) = preview.action {
                    return windowID == window.id && preview.item == .tab(id)
                }
                return false
            }
            if !visible.isEmpty {
                let stack = !horizontal && (visible.count > 2 || (visible.count == 2 && sidebarWidth < 252))
                let arrangement = stack ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 2))
                arrangement {
                    ForEach(visible, id: \.self) { id in
                        if let tab = store.tabs[id] {
                            TabRow(tab: tab, store: store, window: window, compact: visible.count > 1, inactivity: inactivity, rename: { renameTarget = tab })
                                .frame(width: horizontal ? (visible.count > 1 ? 102 : 154) : nil)
                                .tabRevealAnchor(revealTarget == id).id(id)
                        }
                    }
                }
                .padding(visible.count > 1 ? 2 : 0)
                .background(visible.count > 1 ? SuyeStyle.selected.opacity(0.65) : .clear, in: RoundedRectangle(cornerRadius: 9))
                .overlay {
                    if visible.count > 1 {
                        RoundedRectangle(cornerRadius: 9).strokeBorder(.primary.opacity(0.12)).allowsHitTesting(false)
                    }
                }
                .background {
                    if inactivity?.collected != true, let first = group.ids.first {
                        TabDropAnchor(kind: horizontal ? .horizontalGroup(first) : .group(first), windowID: window.id)
                    }
                }
            }
        }
    }
    @ViewBuilder private func browsingPane(_ palette: SidebarPalette) -> some View {
        if let layout = window.presentedLayout {
            LayoutView(layout: layout, revision: window.presentationRevision, store: store, window: window)
                .id(window.presentationRevision)
                .background {
                    if layout.ids.count > 1 { palette.base.mixed(with: palette.accent, amount: 0.24).color }
                }
                .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                    if size.width > 0 && size.height > 0 { window.pageAreaSize = size }
                }
        } else {
            BrowserEmptyState(store: store, window: window, text: palette.emptyText)
                .background { TabDropAnchor(kind: .emptyPage, windowID: window.id) }
                .environment(\.sidebarPalette, palette)
                .environment(\.colorScheme, palette.emptyText.scheme)
        }
    }
    private func sidebar(_ palette: SidebarPalette) -> some View {
        let ordinaryCount = store.ordinaryTabIDs(in: window).count
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                if !window.isFullScreen { WindowControlsAnchor().frame(width: 62, height: 32) }
                iconButton("sidebar.left", sidebarVisible ? "收起侧栏" : "显示侧栏", size: 16, width: 28, height: 32) { store.performCommand(.toggleSidebar, in: window) }
                if window.showCommand || window.preview != nil {
                    emptySidebarArea.frame(height: 32)
                } else if !window.isFullScreen {
                    WindowDragRegion(supportsTitleBarDoubleClick: true)
                        .frame(maxWidth: .infinity, maxHeight: 32)
                        .accessibilityHidden(true)
                } else {
                    Spacer(minLength: 0)
                }
                if let tab = store.focusedTab(in: window) { NavigationButtons(tab: tab) }
                else { NavigationButtons.placeholder }
            }.frame(height: 32).padding(.top, 6)
            VStack(spacing: 0) {
                sidebarHeader(palette)
                FavoriteTabRows(store: store, window: window, maximumHeight: favoriteHeightLimit, rename: { renameTarget = $0 })
                    .onGeometryChange(for: Double.self, of: { $0.size.height }) { favoriteHeight = $0 }
            }
            if !store.isPrivate && (!store.savedSplits.isEmpty || !store.feeds.isEmpty) {
                Menu {
                    ForEach(store.savedSplits.prefix(15)) { item in
                        Button(item.title) { store.openSavedSplit(item, in: window) }
                    }
                    Button(tr("管理已保存的分屏…")) { store.performCommand(.savedSplits, in: window) }
                    if !store.feeds.isEmpty { Button(tr("RSS 动态目录")) { store.performCommand(.feeds, in: window) } }
                } label: {
                    Label(tr(store.savedSplits.isEmpty ? "RSS 动态目录" : "已保存的分屏"), systemImage: "rectangle.split.2x1")
                        .font(.system(size: 12))
                }.menuStyle(.borderlessButton).fixedSize()
            }
            favoriteDivider
            let enteringNewTab = window.showCommand && !window.commandEditsCurrent
            HStack(spacing: 2) {
                Button { store.openAddress(in: window, newTab: true) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "plus").font(.system(size: 14))
                        Text(tr("新标签页")).lineLimit(1)
                        Spacer(minLength: 0)
                    }.font(.system(size: 13))
                        .foregroundStyle(enteringNewTab ? palette.selectionText.primary.color : palette.text.secondary.color)
                        .padding(.horizontal, 10).frame(height: 32)
                        .background(enteringNewTab ? palette.selection.color : .clear, in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                }.buttonStyle(ChromeIconButtonStyle())
                    .accessibilityHint((preferences.values.browsing.shortcuts?["新标签页"] ?? BrowserShortcutKey(key: "t", modifiers: 1)).label)
                if ordinaryCount > 1 {
                    iconButton("square.on.square", "去重标签页", width: 24) { store.performCommand(.deduplicateTabs, in: window) }
                        .disabled(!store.commandAvailable(.deduplicateTabs, in: window))
                        .help(tr("关闭当前窗口网址完全相同的普通标签，保留当前页或最近使用的一份；跳过常驻、收藏和分屏"))
                        .modifier(SidebarHoverAction(visible: window.sidebarHovered))
                }
                if ordinaryCount > 0 {
                    Menu {
                        clearTabsChoices
                    } label: {
                        Image(systemName: "trash").font(.system(size: 13)).frame(width: 24, height: 30)
                    }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .accessibilityLabel(tr("清理普通标签"))
                        .disabled(!store.commandAvailable(.clearTabs, in: window) || store.draggingID != nil || store.draggingShortcutID != nil)
                        .help(tr("关闭当前窗口的普通标签，可整批恢复"))
                        .modifier(SidebarHoverAction(visible: window.sidebarHovered))
                }
            }.foregroundStyle(palette.text.secondary.color)
            TimelineView(.everyMinute) { _ in
                let layouts = sidebarGroups
                let rows = horizontalTabs ? [] : store.sidebarTabRows(in: window, layouts: layouts)
                let target = tabRevealTarget(in: rows)
                TabListScroll(target: target, active: horizontalTabs ? nil : window.active,
                              request: window.tabRevealRequest, dragging: store.draggingID != nil) { size, _ in
                    VStack(spacing: preferences.values.resolvedTabSpacing) {
                        ForEach(rows) { sidebarTabRow($0, revealTarget: target) }
                    }
                    .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.87), value: layouts)
                    .frame(maxWidth: .infinity, minHeight: size.height, alignment: .top)
                    .background { emptySidebarArea }
                }
            }.background { if !horizontalTabs { TabDropAnchor(kind: .sidebar, windowID: window.id) } }
            if let media = store.backgroundMediaTab(in: window) {
                SidebarMediaControls(tab: media, window: window, store: store).id(media.id).padding(.top, 4)
            }
            HStack(spacing: 4) {
                DownloadButton(store: store, window: window).frame(width: 24)
                Spacer(minLength: 0)
                HStack(spacing: 3) {
                    if !store.isPrivate { spaceMenu(palette) }
                    windowSwitcher()
                }
                Spacer(minLength: 0)
                Menu {
                    Button(tr("新建窗口")) { store.newWindow(spaceID: window.spaceID) }
                    if !store.isPrivate {
                        Button(tr("导入浏览器资料…")) { importing = true }
                        Button(tr("新建固定目录…")) { window.favoriteFolderEditor = FavoriteFolderEditorRequest() }
                        Button(tr("新建动态文件夹…")) { window.favoriteFolderEditor = FavoriteFolderEditorRequest(isLive: true) }
                    }
                    Button(tr("添加书签…")) { store.addBookmarkForCurrentPage(in: window) }
                    Button(tr("管理书签…")) { store.showBookmarkManager?() }
                    if !store.isPrivate && !store.savedTabCollections.isEmpty {
                        Menu(tr("已保存的标签组")) {
                            ForEach(store.savedTabCollections) { group in
                                Menu(group.appearance.title) {
                                    Button(tr("打开标签组")) { store.openTabCollection(group, in: window) }
                                    Button(tr("移除已保存的标签组"), role: .destructive) { store.forgetTabCollection(group.id) }
                                }
                            }
                        }
                    }
                    Divider()
                    clearTabsMenu
                    Button(tr("去重标签页")) { store.performCommand(.deduplicateTabs, in: window) }.disabled(!store.commandAvailable(.deduplicateTabs, in: window))
                    Button(tr("恢复上次去重关闭的标签")) { store.restoreClearedTabs(in: window, deduplicated: true) }.disabled(!store.canRestoreClearedTabs(in: window, deduplicated: true))
                    Button(tr("恢复上次清理的标签")) { store.restoreClearedTabs(in: window) }.disabled(!store.canRestoreClearedTabs(in: window))
                    Button(tr("撤销布局更改")) { store.undoLayout() }
                    if store.commandAvailable(.flipSplit, in: window) {
                        Menu(tr("分屏")) { SplitMenuItems(store: store, window: window) }
                    }
                    Button(tr("收起侧栏")) { window.sidebarHidden = true }
                    Divider()
                    Button(tr("自定义侧栏背景…")) { store.showAppearanceSettings?() }
                    Button(tr("设置…")) { store.showSettings?() }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 24, height: 24).contentShape(Rectangle())
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel(tr("浏览器菜单"))
            }.padding(.horizontal, 4).padding(.top, 4)
        }.padding(.horizontal, Self.sidebarPadding).padding(.bottom, 14)
            .contentShape(Rectangle())
            .onHover { window.sidebarHovered = $0 }
            .contextMenu {
                if !store.isPrivate {
                    Button(tr("导入浏览器资料…")) { importing = true }
                    Button(tr("新建固定目录…")) { window.favoriteFolderEditor = FavoriteFolderEditorRequest() }
                    Button(tr("新建动态文件夹…")) { window.favoriteFolderEditor = FavoriteFolderEditorRequest(isLive: true) }
                }
                clearTabsMenu
                Button(tr("去重标签页")) { store.performCommand(.deduplicateTabs, in: window) }.disabled(!store.commandAvailable(.deduplicateTabs, in: window))
                Button(tr("恢复上次去重关闭的标签")) { store.restoreClearedTabs(in: window, deduplicated: true) }.disabled(!store.canRestoreClearedTabs(in: window, deduplicated: true))
                Button(tr("恢复上次清理的标签")) { store.restoreClearedTabs(in: window) }.disabled(!store.canRestoreClearedTabs(in: window))
                Button(tr("设置标签栏…")) { store.showTabSettings?() }
            }
    }
    private var favoriteDivider: some View {
        Rectangle().fill(.primary.opacity(favoriteResizeOffset == nil ? 0.08 : 0.24)).frame(height: 1).frame(height: 10)
            .padding(.horizontal, 2)
            .background { TabDropAnchor(kind: .favoriteDivider, windowID: window.id) }
            .contentShape(Rectangle())
            .onHover { inside in
                if inside, favoriteHeight > 0 { NSCursor.resizeUpDown.set() }
                else { NSCursor.arrow.set() }
            }
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .updating($favoriteResizeOffset) { gesture, offset, _ in offset = gesture.translation.height }
                .onChanged { _ in
                    if favoriteResizeStart == nil, favoriteHeight > 0 { favoriteResizeStart = favoriteHeight }
                }
                .onEnded { gesture in
                    if let start = favoriteResizeStart {
                        preferences.values.sidebarFavoriteHeight = clampedFavoriteHeight(start + gesture.translation.height)
                    }
                    favoriteResizeStart = nil
                })
            .onChange(of: favoriteResizeOffset == nil) { _, ended in
                if ended { favoriteResizeStart = nil }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityHidden(favoriteHeight == 0)
            .accessibilityLabel(tr("调整固定区高度"))
            .accessibilityAdjustableAction { direction in
                guard favoriteHeight > 0 else { return }
                preferences.values.sidebarFavoriteHeight = clampedFavoriteHeight(favoriteHeight + (direction == .increment ? 12 : -12))
            }
    }
    private var clearTabsMenu: some View {
        Menu(tr("清理普通标签")) { clearTabsChoices }
            .disabled(!store.commandAvailable(.clearTabs, in: window))
    }
    private var clearTabsChoices: some View {
        ForEach(TabClearAge.allCases, id: \.self) { age in
            let ids = store.ordinaryTabIDs(in: window, olderThan: age)
            let visible = !Set(window.currentLayout?.ids ?? []).isDisjoint(with: ids)
            Button(tr(age.title) + " (\(ids.count))" + (visible ? " · " + tr("含当前可见页") : "")) {
                store.clearOrdinaryTabs(in: window, olderThan: age)
            }.disabled(ids.isEmpty)
        }
    }
    @ViewBuilder private var emptySidebarArea: some View {
        let area = Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
        if window.showCommand {
            area.onTapGesture { store.dismissAddress(in: window) }
        } else if let preview = window.preview {
            area.onTapGesture { store.close(preview.id) }
        } else if window.floatingSidebar {
            area.onTapGesture(count: 3) {
                store.performCommand(.toggleSidebar, in: window)
                window.showTransientNotice(tr("侧栏已保持打开"))
            }
        } else {
            area.onTapGesture(count: 2) { store.openAddress(in: window, newTab: true) }
        }
    }

    private func sidebarHeader(_ palette: SidebarPalette) -> some View {
        let width = sidebarWidth - 2 * ResidentGridGeometry.sidebarInset
        return VStack(spacing: 4) {
            addressBar(palette, width: width)
            Group {
                if !store.residentItems.isEmpty {
                    ResidentGrid(store: store, window: window, width: width,
                                 maximumHeight: sectionBudget.residents, importData: { importing = true })
                } else {
                    let canPin = store.dragPreview?.action == .resident(window: window.id, before: nil)
                    Label(tr(canPin ? "松开以常驻" : "拖动标签到这里"), systemImage: "pin")
                        .font(.system(size: 11, weight: .medium)).lineLimit(1)
                        .foregroundStyle(palette.text.secondary.color)
                        .frame(maxWidth: .infinity).frame(height: 32)
                        .overlay(RoundedRectangle(cornerRadius: 7)
                            .strokeBorder(palette.text.secondary.color.opacity(canPin ? 0.65 : 0.32), style: StrokeStyle(dash: [4, 3])))
                        .background { TabDropAnchor(kind: .residentArea, windowID: window.id) }
                        .allowsHitTesting(false)
                }
            }
            .onGeometryChange(for: Double.self, of: { $0.size.height }) { residentSectionHeight = $0 }
        }.padding(.horizontal, ResidentGridGeometry.sidebarInset - Self.sidebarPadding)
    }

    private func addressBar(_ palette: SidebarPalette, width: CGFloat) -> some View {
        let tab = store.focusedTab(in: window)
        let address = tab?.url
        let hasAddress = address.map { $0 != "about:blank" && !$0.isEmpty } ?? false
        let showsFullAddress = preferences.values.browsing.enabled(.fullAddress)
        let addressText = SidebarAddress.displayText(for: address, showsFullAddress: showsFullAddress) ?? tr("搜索或输入网址")
        let showActions = window.sidebarHovered || extensionsOpen || window.showBookmarks
        let actionSize: CGFloat = 26
        return HStack(spacing: 0) {
            Button {
                store.openAddress(in: window)
            } label: {
                HStack(spacing: 6) {
                    if !hasAddress {
                        Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .medium))
                            .foregroundStyle(palette.text.secondary.color).accessibilityHidden(true)
                    }
                    Text(addressText)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(hasAddress ? palette.text.primary.color : palette.text.secondary.color)
                        .lineLimit(showsFullAddress ? nil : 1).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }.padding(.leading, 9).padding(.vertical, 5).frame(minHeight: 30).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(tr("地址栏")).accessibilityValue(address ?? "").help(address ?? "")
            if #available(macOS 15, *), let tab { AddressTranslationButton(tab: tab, size: actionSize) }
            if hasAddress && !store.pinnedExtensions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) {
                        ForEach(store.pinnedExtensions) { item in
                            Button { openExtensions(store, url: extensionURL) } label: {
                                ExtensionIcon(item: item, size: 15).frame(width: actionSize, height: actionSize).contentShape(Rectangle())
                            }.buttonStyle(ChromeIconButtonStyle()).help(item.name + " · " + tr("在独立窗口中使用扩展"))
                                .accessibilityLabel(item.name)
                                .disabled(!store.loadedExtensionIDs.contains(item.id) || store.extensionRestartNeeded)
                                .contextMenu { Button(tr("从网址栏取消固定")) { store.setExtensionPinned(item.id, pinned: false) } }
                        }
                    }
                }.frame(minWidth: actionSize, maxWidth: min(CGFloat(store.pinnedExtensions.count) * actionSize, width * 0.35))
                    .frame(height: actionSize)
            }
            if showActions, hasAddress, let address {
                iconButton("link", "复制网址", size: 12, width: actionSize, height: actionSize, weight: .semibold) {
                    AddressCopy.copy(address, windowID: window.id)
                }
                    .contextMenu {
                        Button(tr("复制净化链接")) {
                            AddressCopy.copy(AddressCopyText.cleanLink(address), windowID: window.id)
                        }.disabled(!AddressCopyText.isWebLink(address))
                        if store.splitLinks(in: window) != nil {
                            Button(tr("复制分屏链接")) { store.performCommand(.copySplitLinks, in: window) }
                        }
                    }
            }
            if showActions && hasAddress && !store.isPrivate && preferences.values.showsBookmarkAddressBarIcon {
                iconButton(tab.map { store.isBookmarked($0.id) } == true ? "star.fill" : "star", "书签", size: 13, width: actionSize, height: actionSize) { window.showBookmarks.toggle() }
                    .contextMenu { Button(tr("隐藏书签图标")) { store.setBookmarkAddressBarIconVisible(false) } }
            }
            if showActions && tab?.offersLoginFill == true && store.commandAvailable(.fillPassword, in: window) {
                iconButton("key", "填写网站密码…", size: 12, width: actionSize, height: actionSize) { store.performCommand(.fillPassword, in: window) }
            }
            if showActions && hasAddress && !store.isPrivate { iconButton("slider.horizontal.3", "网站菜单", size: 13, width: actionSize, height: actionSize) { extensionsOpen.toggle() }
                .popover(isPresented: $extensionsOpen, arrowEdge: .trailing) {
                    ExtensionPicker(store: store, url: extensionURL, showBookmarks: {
                        extensionsOpen = false
                        DispatchQueue.main.async { window.showBookmarks = true }
                    }, showSiteAppearance: siteAppearanceAction, dismiss: { extensionsOpen = false })
                    .preferredColorScheme(palette.text.scheme)
                }
            }
        }.padding(.trailing, 3)
            .background(.primary.opacity(addressHovered ? 0.085 : 0.055), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .popover(isPresented: $window.showBookmarks, arrowEdge: .trailing) {
                BookmarksPopover(store: store, service: store.bookmarkService, window: window, close: { window.showBookmarks = false })
                    .environmentObject(preferences)
                    .preferredColorScheme(palette.text.scheme)
            }
            .onHover { addressHovered = $0 }
            .background {
                if sidebarVisible {
                    WebsitePermissionAddressAnchor(window: window).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
    }
    private var extensionURL: String { store.focusedTab(in: window).map(\.url).flatMap { $0 == "about:blank" ? nil : $0 } ?? "chrome://extensions/" }
    private var siteAppearanceAction: (() -> Void)? {
        guard let id = window.active, let tab = store.tabs[id], WebsiteOrigin.parse(tab.url) != nil else { return nil }
        return {
            extensionsOpen = false
            DispatchQueue.main.async { window.siteAppearanceTab = tab }
        }
    }

}

private struct SpaceEditor: View {
    let isNew: Bool
    let save: (String, SidebarAppearance) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var appearance: SidebarAppearance
    @FocusState private var titleFocused: Bool

    init(space: BrowserSpace, isNew: Bool, save: @escaping (String, SidebarAppearance) -> Void) {
        self.isNew = isNew
        self.save = save
        _title = State(initialValue: space.title)
        _appearance = State(initialValue: space.appearance)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr(isNew ? "新建空间…" : "编辑此空间…")).font(.headline)
            TextField(tr("空间名称"), text: $title).focused($titleFocused)
            ThemeEditor(appearance: $appearance, theme: .constant("system"), showsAppearanceMode: false)
                .frame(width: 290)
            HStack {
                Spacer()
                Button(tr("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr("保存")) { save(title, appearance); dismiss() }
                    .keyboardShortcut(.defaultAction).disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(18).frame(width: 326).onAppear { titleFocused = true }
    }
}

private struct CompactSidebarTab: View {
    @ObservedObject var tab: BrowserTab
    @ObservedObject var window: BrowserWindowState
    let store: BrowserStore
    let inactivity: TabInactivity?
    @State private var hovered = false

    var body: some View {
        Button { store.selectTab(tab.id) } label: {
            TabIcon(tab: tab, size: 17, cacheOnly: true)
                .modifier(InactiveTabIcon(inactivity: inactivity, highlighted: hovered))
                .frame(width: 30, height: 30)
                .background(window.active == tab.id ? Color.primary.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 7))
                .overlay(alignment: .bottomTrailing) { TabMediaIcon(tab: tab, badge: true) }
                .contentShape(Rectangle())
        }.buttonStyle(ChromeIconButtonStyle())
            .onHover { hovered = $0 }
            .help([tab.displayTitle, inactivity?.lastViewed].compactMap { $0 }.joined(separator: " · "))
            .accessibilityLabel(tab.displayTitle)
            .accessibilityValue(tab.mediaStatus ?? inactivity?.lastViewed ?? "")
            .accessibilityAddTraits(window.active == tab.id ? .isSelected : [])
    }
}
private func newTabBackground(store: BrowserStore, window: BrowserWindowState) -> some View {
    Color.clear.contentShape(Rectangle()).onTapGesture(count: 2) {
        store.openAddress(in: window, newTab: true)
    }
}
func iconButton(_ symbol: String, _ label: String, size: CGFloat = 12, width: CGFloat = 22, height: CGFloat = 24, weight: Font.Weight = .regular, action: @escaping () -> Void) -> some View {
    Button(action: action) { Image(systemName: symbol).font(.system(size: size, weight: weight)).frame(width: width, height: height).contentShape(Rectangle()) }.buttonStyle(ChromeIconButtonStyle()).help(tr(label)).accessibilityLabel(tr(label))
}

private struct SidebarHoverAction: ViewModifier {
    let visible: Bool
    func body(content: Content) -> some View {
        content.opacity(visible ? 1 : 0).allowsHitTesting(visible).accessibilityHidden(!visible)
    }
}

private struct BrowserEmptyState: View {
    @EnvironmentObject private var preferences: Preferences
    let store: BrowserStore
    let window: BrowserWindowState
    let text: ThemeTextPalette

    var body: some View {
        VStack(spacing: 4) {
            actionRow("新标签页", symbol: "plus") { store.openAddress(in: window, newTab: true) }
            if store.commandAvailable(.history, in: window) {
                actionRow(BrowserCommand.history.titleKey, symbol: "clock") { store.performCommand(.history, in: window) }
            }
            actionRow(BrowserCommand.settings.titleKey, symbol: "gearshape", fixedShortcut: BrowserShortcutKey(key: ",", modifiers: 1)) {
                store.performCommand(.settings, in: window)
            }
        }
        .frame(maxWidth: 204)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { newTabBackground(store: store, window: window) }
    }

    private func actionRow(_ title: String, symbol: String, fixedShortcut: BrowserShortcutKey? = nil, action: @escaping () -> Void) -> some View {
        let shortcut = fixedShortcut ?? KeyboardAction.all.first(where: { $0.id == title }).map {
            preferences.values.browsing.shortcuts?[$0.id] ?? $0.defaultKey
        }
        return Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: symbol).frame(width: 16)
                    .foregroundStyle(text.secondary.color)
                Text(tr(title)).foregroundStyle(text.primary.color)
                Spacer(minLength: 4)
                if let shortcut {
                    Text(shortcut.label).fontWeight(.medium).fixedSize()
                        .foregroundStyle(text.secondary.color)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(text.secondary.color.opacity(0.22), lineWidth: 0.5) }
                }
            }
            .font(.system(size: 12))
            .padding(.horizontal, 10)
            .frame(minHeight: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(ChromeIconButtonStyle())
        .accessibilityLabel(tr(title))
        .accessibilityHint(shortcut?.label ?? "")
    }
}

struct NavigationButtons: View {
    @ObservedObject var tab: BrowserTab
    var body: some View {
        HStack(spacing: 1) {
            NavigationHistoryButton(tab: tab, forward: false).disabled(!tab.back && tab.store?.preferences.values.browsing.enabled(.closeOnBack) != true)
            NavigationHistoryButton(tab: tab, forward: true).disabled(!tab.forward)
            Self.navigationButton(tab.loading ? "xmark" : "arrow.clockwise", tab.loading ? "停止加载" : "刷新") { if tab.loading { tab.web?.stop() } else { tab.web?.reload() } }
        }
    }
    static var placeholder: some View {
        HStack(spacing: 1) {
            navigationButton("arrow.left", "后退") {}
            navigationButton("arrow.right", "前进") {}
            navigationButton("arrow.clockwise", "刷新") {}
        }.disabled(true)
    }
    private static func navigationButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        iconButton(symbol, label, size: 16, width: 28, height: 32, action: action)
    }
}
private struct NavigationHistoryButton: View {
    @ObservedObject var tab: BrowserTab
    let forward: Bool
    @State private var history: History?
    @State private var requestingHistory = false

    private struct Entry: Identifiable {
        let id: Int32
        let title: String
    }
    private struct History: Identifiable {
        let id = UUID()
        let address: String
        let entries: [Entry]
    }
    var body: some View {
        iconButton(forward ? "arrow.right" : "arrow.left", forward ? "前进" : "后退", size: 16, width: 28, height: 32) {
            guard history == nil, !requestingHistory else { return }
            if forward { tab.web?.goForward() }
            else { tab.store?.goBack(tab.id) }
        }
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.36, maximumDistance: 8).onEnded { _ in openHistory() })
        .contextMenu { Button(tr("标签页导航历史"), action: openHistory).disabled(!(forward ? tab.forward : tab.back)) }
        .popover(item: $history, arrowEdge: .bottom) { snapshot in
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    if snapshot.entries.isEmpty { Text(tr("没有导航历史")).foregroundStyle(.secondary).padding(8) }
                    ForEach(snapshot.entries) { entry in
                        Button {
                            history = nil
                            if tab.url == snapshot.address { tab.web?.go(toHistoryOffset: entry.id) }
                        } label: {
                            Text(entry.title).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 8).frame(height: 27).contentShape(Rectangle())
                        }.buttonStyle(ChromeIconButtonStyle())
                    }
                }.padding(6)
            }.frame(width: 270, height: min(260, CGFloat(max(1, snapshot.entries.count) * 30 + 12)))
        }
    }
    private func openHistory() {
        guard history == nil, !requestingHistory, (forward ? tab.forward : tab.back), let web = tab.web else { return }
        let address = tab.url
        requestingHistory = true
        web.navigationHistory { [weak web] titles, index in
            requestingHistory = false
            guard let web, tab.web === web, tab.url == address else { return }
            var entries: [Entry] = []
            if titles.indices.contains(index) {
                let indices = forward ? Array(titles.indices.dropFirst(index + 1)) : Array(titles.indices.prefix(index).reversed())
                entries = indices.prefix(24).map { Entry(id: Int32($0 - index), title: titles[$0]) }
            }
            history = History(address: address, entries: entries)
        }
    }
}
private struct InactiveTabIcon: ViewModifier {
    let inactivity: TabInactivity?
    let highlighted: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let fade = !highlighted && inactivity?.collected == false
        let deep = inactivity?.deeplyFaded == true
        content.saturation(fade ? (deep ? 0 : 0.45) : 1)
            .opacity(fade && contrast != .increased ? (deep ? 0.62 : 0.8) : 1)
    }
}

struct TabRow: View {
    @ObservedObject var tab: BrowserTab
    @ObservedObject var store: BrowserStore
    @ObservedObject var window: BrowserWindowState
    var compact: Bool
    var inactivity: TabInactivity? = nil
    var rename: () -> Void
    @EnvironmentObject private var preferences: Preferences
    @Environment(\.sidebarPalette) private var palette
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hovered = false
    private var selected: Bool {
        window.selectedSidebarTabs.isEmpty ? window.active == tab.id : window.selectedSidebarTabs.contains(tab.id)
    }
    private var pageColor: String? { preferences.values.browsing.enabled(.tabPageColor) ? tab.contentColorHex : nil }
    private var fadedTitle: Color? {
        guard let inactivity, !inactivity.collected, !hovered, !selected, contrast != .increased else { return nil }
        let text = ThemeRGB(hex: pageColor).map { ThemeTextPalette(background: $0) } ?? palette?.text
        return text.map { $0.primary.mixed(with: $0.secondary, amount: inactivity.deeplyFaded ? 1 : 0.55).color }
    }
    var body: some View {
        HStack(spacing: 2) {
            HStack(spacing: 8) {
                if tab.suspended { Image(systemName: "moon.zzz").font(.system(size: 12)).foregroundStyle(.secondary) }
                else if tab.loading { ProgressView().controlSize(.mini).frame(width: 16) }
                else {
                    TabIcon(tab: tab, size: 16)
                        .modifier(InactiveTabIcon(inactivity: inactivity, highlighted: hovered || selected))
                }
                Text(tab.displayTitle).font(.system(size: 13, weight: window.active == tab.id ? .medium : .regular)).lineLimit(1).truncationMode(.tail)
                    .foregroundColor(fadedTitle)
                Spacer(minLength: 0)
                if let inactivity, hovered || inactivity.collected || contrast == .increased {
                    Text(inactivity.age).font(.system(size: 11)).monospacedDigit().lineLimit(1)
                        .layoutPriority(1).accessibilityHidden(true)
                }
            }.padding(.leading, 10)
                .frame(height: preferences.values.resolvedTabRowHeight).opacity(store.draggingID == tab.id ? 0 : 1).overlay {
                NativeTabDrag(id: tab.id, title: tab.displayTitle, store: store, allowsHoverPreview: true,
                              hoverPreviewActive: hovered, preview: AnyView(TabDragRowPreview(tab: tab, selected: selected)),
                              previewExtraWidth: 28, middleClick: { store.closeFromInteraction(tab.id, middle: true) },
                              doubleClick: { if store.preferences.values.browsing.doubleClickCloses { store.closeFromInteraction(tab.id) } else { store.selectTab(tab.id) } },
                              menuProvider: { TabActions.menu(tab: tab, store: store, window: window, rename: rename) },
                              selectWithModifiers: { store.selectSidebarTab(tab.id, in: window, modifiers: $0) },
                              selectedForAccessibility: selected, accessibilityValue: tab.mediaStatus ?? inactivity?.lastViewed,
                              onSelect: { store.selectTab(tab.id) })
            }
            if store.draggingID != tab.id, tab.mediaStatus != nil {
                let action = tr(tab.muted ? "取消静音" : "静音标签")
                Button { tab.toggleMute() } label: {
                    TabMediaIcon(tab: tab).frame(width: 22, height: 24).contentShape(Rectangle())
                }.buttonStyle(ChromeIconButtonStyle()).help(action).accessibilityLabel(action + " · " + tab.displayTitle)
            }
            if store.draggingID != tab.id && (hovered || preferences.values.resolvedCloseButton) {
                let action = store.tabRowCloseAction(for: tab)
                let label = tr(action.rawValue)
                Button { store.performTabRowClose(action, for: tab) } label: {
                    Image(systemName: action.symbol).font(.system(size: 10, weight: .medium))
                        .frame(width: 20, height: 28).contentShape(Rectangle())
                }.buttonStyle(.plain).help(label).accessibilityLabel(label + ": " + tab.displayTitle)
            }
        }.padding(.trailing, 5).modifier(TabRowSurface(hex: pageColor, selected: selected, hovered: hovered, dragging: store.draggingID == tab.id))
            .background { TabDropAnchor(kind: .tabRow(tab.id), windowID: window.id) }
            .overlay { if store.draggingID == tab.id { DragPlaceholder() } }
            .onHover { hovered = $0 }
    }
}
private struct RecentTabSwitcher: View {
    let tabs: [BrowserTab]
    let selection: UUID?

    var body: some View {
        GeometryReader { proxy in
            let layout = TabSwitcherGeometry(count: tabs.count, window: proxy.size)
            ZStack {
                // Keep the same card (and capture) when the visible slice slides across rows.
                ForEach(Array(tabs.enumerated()), id: \.element.id) { index, tab in
                    TabSwitcherCard(tab: tab, selected: selection == tab.id, size: layout.thumbnail)
                        .position(layout.center(at: index))
                }
            }
            .frame(width: layout.grid.width, height: layout.grid.height)
            .padding(TabSwitcherGeometry.padding)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
            .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(.primary.opacity(0.12)) }
            .shadow(color: .black.opacity(0.20), radius: 18, y: 5)
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
        .onAppear { TabHoverPreview.shared.dismiss() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tr("最近标签"))
    }
}
private struct TabSwitcherCard: View {
    @ObservedObject var tab: BrowserTab
    let selected: Bool
    let size: CGSize

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        VStack(spacing: 0) {
            TabThumbnail(tab: tab, size: size, useLastVisibleFrame: true)
            HStack(spacing: 6) {
                TabIcon(tab: tab, size: 15, cacheOnly: true).accessibilityHidden(true)
                Text(tab.displayTitle).font(.system(size: 12, weight: selected ? .semibold : .medium))
                    .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                if selected {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 9)
            .frame(width: size.width, height: TabSwitcherGeometry.captionHeight)
        }
        .background(selected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05))
        .clipShape(shape)
        .overlay { shape.strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: selected ? 2.5 : 0.5) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
struct TabMediaIcon: View {
    let tab: BrowserTab
    var badge = false

    var body: some View {
        if let status = tab.mediaStatus {
            Image(systemName: tab.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.system(size: badge ? 8 : 11, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(badge ? 3 : 0)
                .background { if badge { Circle().fill(.regularMaterial) } }
                .help(status)
                .accessibilityHidden(true)
        }
    }
}

struct TabIcon: View {
    @ObservedObject var tab: BrowserTab
    var size: CGFloat
    var usesResidentAddress = false
    var cacheOnly = false
    var body: some View {
        Group {
            let url = usesResidentAddress ? tab.residentAddress ?? tab.url : tab.url
            if let custom = tab.customIcon { ResidentIconView(icon: custom, size: size / 1.35) }
            else if let icon = usesResidentAddress ? tab.residentSiteIcon : tab.currentSiteIcon { Image(nsImage: icon).renderingMode(.original).resizable().scaledToFit() }
            else if url == "about:blank" { Image(systemName: "plus").resizable().scaledToFit().foregroundStyle(.secondary) }
            else if tab.store?.isPrivate == true { TabPlaceholderIcon(address: url, size: size) }
            else { WebsiteIcon(url: url, size: size, cacheOnly: cacheOnly, fallback: .tab(url)) }
        }.frame(width: size, height: size)
    }
}
struct LayoutView: View {
    let layout: PageLayout
    // Capture the generation at the root. Old split branches may still observe
    // the window while SwiftUI removes them, but must never acquire its new one.
    let revision: UInt64
    @ObservedObject var store: BrowserStore
    @ObservedObject var window: BrowserWindowState
    var body: some View {
        HStack(spacing: 0) {
            if window.maximizedPane != nil {
                Button { store.performCommand(.togglePaneZoom, in: window) } label: {
                    Image(systemName: "arrow.down.right.and.arrow.up.left").font(.system(size: 11))
                        .frame(width: 18).frame(maxHeight: .infinity).contentShape(Rectangle())
                }.buttonStyle(.plain).help(tr("还原分屏")).accessibilityLabel(tr("还原分屏"))
            }
            content(layout)
        }
    }
    func content(_ node: PageLayout) -> AnyView {
        switch node {
        case .page(let id):
            return AnyView(Group {
                if let tab = store.tabs[id] {
                    BrowserPane(tab: tab, revision: revision, store: store, window: window)
                } else if window.pendingSplit?.placeholder == id {
                    Color(nsColor: .textBackgroundColor)
                        .overlay { Text(tr("选择要分屏的网页")).foregroundStyle(.secondary) }
                }
            }.frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity).ignoresSafeArea())
        case .split(let vertical, let first, let second):
            let original = window.pendingSplit.map { node.removing($0.placeholder) ?? node } ?? node
            let fraction: Binding<Double> = original.ids.count < 2 ? .constant(0.5) :
                Binding(get: { window.splitFractions[original.storageKey] ?? 0.5 },
                        set: { store.resizeSplit(original.storageKey, to: $0, in: window) })
            return AnyView(PersistentSplitView(vertical: vertical,
                fraction: fraction,
                firstMinimum: first.minimumSize, secondMinimum: second.minimumSize,
                first: content(first), second: content(second),
                firstID: first.ids.count == 1 ? first.ids.first : nil,
                secondID: second.ids.count == 1 ? second.ids.first : nil,
                store: store, window: window).ignoresSafeArea())
        }
    }
}
private struct PageLoadingAnchors: PreferenceKey {
    struct Pane {
        var bounds: Anchor<CGRect>
        var isLoading: Bool
    }
    static var defaultValue: [UUID: Pane] { [:] }
    static func reduce(value: inout [UUID: Pane], nextValue: () -> [UUID: Pane]) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}

struct BrowserPane: View {
    @ObservedObject var tab: BrowserTab
    let revision: UInt64
    @ObservedObject var store: BrowserStore
    @ObservedObject var window: BrowserWindowState
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let split = (window.presentedLayout?.ids.count ?? 0) > 1
        let active = window.active == tab.id
        let shape = RoundedRectangle(cornerRadius: split ? 9 : 0, style: .continuous)
        ZStack(alignment: .topTrailing) {
            if tab.url == "about:blank" { Color(nsColor: .textBackgroundColor).frame(maxWidth: .infinity, maxHeight: .infinity) }
            else {
                WebPage(tab: tab, windowID: window.id, revision: revision)
                    .modifier(PageTranslationHost(tab: tab))
                    .allowsHitTesting(tab.readerArticle == nil)
                    .accessibilityHidden(tab.readerArticle != nil)
                if let failure = tab.failure {
                    VStack(spacing: 14) { Image(systemName: "globe.badge.chevron.backward").font(.largeTitle).foregroundStyle(.secondary); Text(tr("无法打开此网页")).font(.title3); Text(failure).font(.caption).foregroundStyle(.secondary); Button(tr("重试")) { tab.web?.reload() } }
                        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(nsColor: .textBackgroundColor))
                }
                if let article = tab.readerArticle {
                    ReaderView(article: article) { tab.readerArticle = nil; tab.requestPageFocus() }
                }
            }
        }
        .clipShape(shape)
        .overlay {
            if split {
                shape.strokeBorder(active ? Color.accentColor.opacity(0.8) : .primary.opacity(0.15),
                                   lineWidth: active ? (contrast == .increased ? 3 : 1.5) : (contrast == .increased ? 1 : 0.5))
                    .allowsHitTesting(false)
            }
        }.anchorPreference(key: PageLoadingAnchors.self, value: .bounds) { bounds in
            [tab.id: .init(bounds: bounds, isLoading: tab.loading && tab.failure == nil)]
        }
        .overlay(alignment: .topTrailing) {
            if tab.showFind {
                PageFindBar(tab: tab, startsFocused: window.active == tab.id && !window.showCommand && window.preview == nil)
                    .id(tab.findFocusRequest).padding(10)
            }
        }
        .background { TabDropAnchor(kind: .pane(tab.id), windowID: window.id) }
    }
}

private struct OpenLinkListPanel: View {
    @Environment(\.dismiss) private var dismiss
    @State var text: String
    var open: (String) -> Void

    var body: some View {
        let preview = AddressCopyText.linkList(text)
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("打开多条网址…")).font(.title2)
            Text(tr("每行输入一条完整的 HTTP 或 HTTPS 网址，最多打开 50 条。")).font(.subheadline).foregroundStyle(.secondary)
            TextEditor(text: $text).font(.system(.body, design: .monospaced)).frame(minHeight: 120)
                .accessibilityLabel(tr("网址列表"))
            LabeledContent(tr("将打开的网址"), value: String(preview.urls.count))
            if preview.skipped > 0 { LabeledContent(tr("重复、无效或超出上限的行"), value: String(preview.skipped)) }
            HStack {
                Spacer()
                Button(tr("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr("在新标签中打开")) { open(text); dismiss() }.buttonStyle(.borderedProminent).disabled(preview.urls.isEmpty)
            }
        }.padding(24).frame(width: 510)
    }
}
@available(macOS 15, *)
private struct AddressTranslationButton: View {
    @ObservedObject var tab: BrowserTab
    let size: CGFloat

    var body: some View {
        if tab.offersPageTranslation {
            let title = tr(tab.pageTranslation.buttonTitle ?? "正在显示原文")
            Button {
                tab.togglePageTranslation()
            } label: {
                Group {
                    if tab.pageTranslation.isBusy {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "character.bubble").font(.system(size: 12, weight: .medium))
                    }
                }.frame(width: size, height: size)
            }
            .buttonStyle(ChromeIconButtonStyle())
            .disabled(tab.pageTranslation.buttonTitle == nil)
            .help(title).accessibilityLabel(title).accessibilityIdentifier("page-translation")
            .contextMenu {
                if case .idle = tab.pageTranslation {
                    Button(tr("翻译为简体中文")) { tab.startPageTranslation(to: Locale.Language(identifier: "zh-Hans")) }
                    Button(tr("翻译为英语")) { tab.startPageTranslation(to: Locale.Language(identifier: "en")) }
                } else if let title = tab.pageTranslation.buttonTitle {
                    Button(tr(title)) { tab.togglePageTranslation() }
                }
            }
        }
    }
}
struct WebPage: NSViewRepresentable {
    @ObservedObject var tab: BrowserTab
    let windowID: UUID
    let revision: UInt64?

    func makeNSView(context: Context) -> WebPageHost { WebPageHost() }
    func updateNSView(_ view: WebPageHost, context: Context) {
        view.currentPage = { [weak tab, windowID, revision] in
            guard let tab, let owner = tab.store?.windows.first(where: { $0.id == windowID }) else { return nil }
            // A retiring preview must never acquire the page after promotion.
            if let revision {
                guard owner.presentationRevision == revision, owner.presentedLayout?.ids.contains(tab.id) == true else { return nil }
            } else {
                guard owner.preview === tab else { return nil }
            }
            return tab.ensureWeb()
        }
        view.didAttach = { [weak tab] page in tab?.focusAfterMount(page) }
        view.attachCurrentPage()
    }
    static func dismantleNSView(_ view: WebPageHost, coordinator: ()) {
        view.currentPage = nil
        view.didAttach = nil
        if let page = view.page, page.superview === view { page.removeFromSuperview() }
    }
}
final class WebPageHost: NSView {
    weak var page: PBWebView?
    var currentPage: (() -> PBWebView?)?
    var didAttach: ((PBWebView) -> Void)?

    func attachCurrentPage() {
        guard window != nil, !bounds.isEmpty, let page = currentPage?() else { return }
        if page.superview !== self {
            for child in subviews where child !== page { child.removeFromSuperview() }
            page.removeFromSuperview()
            addSubview(page)
            page.autoresizingMask = [.width, .height]
        }
        self.page = page
        if page.frame != bounds { page.frame = bounds }
        didAttach?(page)
    }
    override func layout() {
        super.layout()
        if let page, page.superview === self {
            if page.frame != bounds { page.frame = bounds }
        } else { attachCurrentPage() }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        needsLayout = true
    }
}
struct CommandPanel: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var window: BrowserWindowState
    var themeColor: ThemeRGB? = nil
    var sidebarInset: CGFloat = 0
    var topInset: CGFloat = 0
    @EnvironmentObject private var preferences: Preferences
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var textSelection = NSRange(location: 0, length: 0)
    @State private var copied = false
    @State private var selectedIndex = 0
    @State private var selectionWasMoved = false
    @State private var clipboardURL: String?
    @State private var suggestions = CommandSuggestionState()
    @State private var libraryTask: DispatchWorkItem?
    @State private var webTask: Task<Void, Never>?
    @State private var webSuggestions: (request: SearchSuggestionRequest, values: [String])?
    @State private var initialSuggestionsReady = false
    @State private var siteSearch: SearchProvider?
    @State private var suppressedCompletionInput: String?
    private let initialResultLimit = 5
    private var query: String { window.commandText.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var commandsOnly: Bool { window.commandMode || query.hasPrefix(">") }
    private var commandQuery: String { query.hasPrefix(">") ? String(query.dropFirst()) : query }
    private var localScope: LocalSearchScope? {
        guard !commandsOnly, siteSearch == nil, window.pendingSplit == nil else { return nil }
        guard let prefix = query.split(whereSeparator: \.isWhitespace).first, !isSiteKeyword(String(prefix)) else { return nil }
        return LocalSearchScope(query)
    }
    private func isSiteKeyword(_ prefix: String) -> Bool {
        preferences.values.browsing.engines.contains { $0.valid && $0.keyword.caseInsensitiveCompare(prefix) == .orderedSame }
    }
    private var siteShortcut: SearchProvider? {
        guard siteSearch == nil, !commandsOnly, !query.isEmpty, window.pendingSplit == nil else { return nil }
        return preferences.values.browsing.engines.first { $0.valid && $0.keyword.caseInsensitiveCompare(query) == .orderedSame }
    }

    private var results: [CommandResult] {
        let rows = suggestedResults
        guard rows.first?.id == "navigate", rows.first?.source == .webSearch,
              let index = rows.firstIndex(where: { completion(for: $0) != nil }) else { return rows }
        var ranked = rows
        let completed = ranked.remove(at: index)
        ranked.insert(completed, at: 0)
        return ranked
    }

    private func completion(for result: CommandResult) -> AddressCompletion? {
        guard localScope == nil, !commandsOnly, siteSearch == nil, siteShortcut == nil, window.pendingSplit == nil,
              suppressedCompletionInput != window.commandText,
              textSelection == NSRange(location: window.commandText.utf16.count, length: 0) else { return nil }
        return result.inlineCompletion(for: window.commandText)
    }

    private var suggestedResults: [CommandResult] {
        let local = localResults
        guard let request = lookup.web, webSuggestions?.request == request,
              local.count < initialResultLimit, let values = webSuggestions?.values else { return local }
        var seen = Set(local.compactMap { row -> String? in
            switch row.target {
            case .navigate(let term), .search(let term): return term.lowercased()
            default: return nil
            }
        })
        let candidates = values.filter { seen.insert($0.lowercased()).inserted }
        return local + candidates.prefix(initialResultLimit - local.count).map { value in
            CommandResult(id: "suggestion:" + value, title: value, source: .webSearch, target: .search(value))
        }
    }

    private var localResults: [CommandResult] {
        if let siteSearch {
            guard !query.isEmpty else { return [] }
            return [.init(id: "site-search", title: query, source: .webSearch, target: .siteSearch(siteSearch, query))]
        }
        if commandsOnly {
            let commands = commandResults(for: commandQuery)
            if commandQuery.isEmpty { return Array(commands.prefix(initialResultLimit)) }
            if let preferred = CommandResult.preferred(among: commands, for: commandQuery, activeTab: nil, activeURL: nil) {
                return [preferred] + commands.filter { $0.id != preferred.id }
            }
            return commands
        }

        if let scope = localScope {
            if scope.source == .tabs {
                let matcher = LibrarySearchQuery(scope.term, matchAllWords: true)
                return store.windows.filter { !$0.closing && !$0.isQuickLink }.flatMap { owner -> [CommandResult] in
                    let location = store.windowLabel(owner)
                    return owner.ids.compactMap { id -> CommandResult? in
                        guard let tab = store.tabs[id], matcher.matches(tab.displayTitle + "\n" + tab.url + "\n" + location) else { return nil }
                        let path = [location] + store.favoriteFolderPath(store.favoriteFolderID(for: id))
                        return CommandResult(id: id.uuidString, title: tab.displayTitle, source: .tab, address: tab.url,
                                             location: path.joined(separator: " › "), target: .tab(id))
                    }
                }
            }
            guard !store.isPrivate else { return [] }
            return suggestions.rows(for: lookup.query).map { item in
                CommandResult(id: item.id, title: item.title, source: item.date == nil ? .bookmark : .history,
                              address: item.url, location: item.folder.isEmpty ? nil : item.folder, target: .url(item.url))
            }
        }
        let matcher = LibrarySearchQuery(query)
        let options = preferences.values.browsing
        let selectingSplit = window.pendingSplit != nil
        let active = !selectingSplit && options.enabled(.suggestTabs) ? window.active.flatMap { store.tabs[$0] } : nil
        let recentTabs = store.commandSwitchTabs(in: window).filter { !selectingSplit || store.canChooseTabForSplit($0.id, in: window) }
        let openTabs = query.isEmpty ? recentTabs : recentTabs + (active.map { [$0] } ?? [])
        let addressKey = LibrarySearchRow.commandAddressKey
        let tabByURL = Dictionary(openTabs.map { (addressKey($0.url), $0) }, uniquingKeysWith: { first, _ in first })
        var seenURLs = Set(query.isEmpty ? active.map { [addressKey($0.url)] } ?? [] : [])
        var rows: [CommandResult] = []
        func appendTab(_ tab: BrowserTab) {
            guard seenURLs.insert(addressKey(tab.url)).inserted else { return }
            let folder = store.favoriteFolderPath(store.favoriteFolderID(for: tab.id))
            let owner = store.owner(of: tab.id)
            let location = (owner.flatMap { $0 !== window ? store.windowLabel($0) : nil }.map { [$0] } ?? []) + folder
            rows.append(CommandResult(id: tab.id.uuidString, title: tab.displayTitle,
                                      source: tab.favoriteID == nil ? .tab : .favorite, address: tab.url,
                                      location: location.isEmpty ? nil : location.joined(separator: " › "), target: .tab(tab.id)))
        }

        for tab in openTabs where matcher.matches(tab.displayTitle + "\n" + tab.url) { appendTab(tab) }
        if !store.isPrivate && !selectingSplit && !query.isEmpty {
            for shortcut in store.shortcuts where shortcut.favoriteRow != true {
                let row = CommandResult(id: "resident:" + shortcut.id.uuidString, title: shortcut.title, source: .residentSite,
                                        address: shortcut.url, target: .url(shortcut.url))
                if row.inlineCompletion(for: window.commandText) != nil, seenURLs.insert(addressKey(shortcut.url)).inserted { rows.append(row) }
            }
        }
        for item in suggestions.rows(for: lookup.query) {
            let key = addressKey(item.url)
            if let tab = tabByURL[key] {
                appendTab(tab)
            } else if seenURLs.insert(key).inserted {
                rows.append(CommandResult(id: "url:" + item.url, title: item.title, source: item.date == nil ? .bookmark : .history,
                                          address: item.url, target: .url(item.url), hasRelatedHistory: item.hasRelatedHistory))
            }
        }
        if query.isEmpty {
            if selectingSplit { return Array(rows.prefix(initialResultLimit)) }
            let shortcuts: [BrowserCommand] = [.history, .bookmarks, .settings, .downloads, .newWindow,
                                                .toggleSidebar, .archive, .developerTools, .toggleFavorite]
            let available = shortcuts.filter { store.commandAvailable($0, in: window) }
            return Array((rows + available.map(commandResult)).prefix(initialResultLimit))
        }
        if let clipboardURL, options.enabled(.suggestClipboard), !seenURLs.contains(addressKey(clipboardURL)), matcher.matches(clipboardURL) {
            rows.append(CommandResult(id: "clipboard", title: clipboardURL, source: .clipboard,
                                      address: clipboardURL, target: .url(clipboardURL)))
        }
        if !store.isPrivate && options.enabled(.suggestRecentSearches) {
            for search in options.recentSearches ?? [] where matcher.matches(search) {
                rows.append(CommandResult(id: "search:" + search, title: search, source: .recentSearch, target: .search(search)))
            }
        }
        let isAddress = AddressResolver.isAddress(query)
        let address = isAddress ? AddressResolver.resolve(query, preferences: preferences.values) : nil
        let exactTab = address.flatMap { address in
            rows.first { row in
                if case .tab = row.target { return row.address == address }
                return false
            }
        }
        let reusesExactTab = selectingSplit && exactTab != nil
        if let address {
            let key = addressKey(address)
            rows.removeAll { $0.address.map(addressKey) == key }
            if reusesExactTab, let exactTab { rows.insert(exactTab, at: 0) }
        }
        let folders = selectingSplit || window.commandEditsCurrent ? [] : folderResults(for: query)
        let exactFolder = isAddress ? nil : folders.first { $0.title.caseInsensitiveCompare(query) == .orderedSame }
        let folderRows = (exactFolder.map { [$0] } ?? []) + folders.filter { $0.id != exactFolder?.id }
        let commands = commandResults(for: query)
        let direct = CommandResult(id: "navigate", title: query, source: isAddress ? .address : .webSearch,
                                   address: address, target: .navigate(query))
        let preferred = selectingSplit || siteShortcut != nil ? nil : CommandResult.preferred(
            among: rows + folderRows + commands, for: query, activeTab: window.active, activeURL: active?.url)
        let otherRows = rows.lazy.filter { $0.id != preferred?.id }.prefix(folders.isEmpty ? 7 : 5)
        let matches = Array(otherRows) + (folderRows + commands).filter { $0.id != preferred?.id }
        if reusesExactTab { return Array(matches.prefix(12)) }
        if selectingSplit { return Array(matches.prefix(11)) + [direct] }
        if let preferred { return [preferred, direct] + matches.prefix(10) }
        return [direct] + matches.prefix(11)
    }

    private func commandResults(for term: String) -> [CommandResult] {
        guard window.pendingSplit == nil else { return [] }
        return BrowserCommand.allCases.filter { $0.matches(term) && store.commandAvailable($0, in: window) }.map(commandResult)
    }

    private func folderResults(for query: String) -> [CommandResult] {
        guard !store.isPrivate, !window.isQuickLink else { return [] }
        let matcher = LibrarySearchQuery(query)
        let paths = store.favoriteFolderPaths()
        let results: [CommandResult] = store.favoriteFolders.compactMap { folder in
            let path = paths[folder.id] ?? []
            guard matcher.matches(path.joined(separator: " ")) else { return nil }
            return CommandResult(id: "folder:" + folder.id.uuidString, title: folder.title, source: .folder,
                                 location: path.count > 1 ? path.dropLast().joined(separator: " › ") : nil, target: .folder(folder.id))
        }
        let exact = results.filter { $0.title.caseInsensitiveCompare(query) == .orderedSame }
        return Array((exact + results.filter { $0.title.caseInsensitiveCompare(query) != .orderedSame }).prefix(3))
    }

    private func commandResult(_ command: BrowserCommand) -> CommandResult {
        let tab = store.focusedTab(in: window)
        let title: String
        switch command {
        case .togglePaneZoom: title = window.maximizedPane == nil ? "放大当前分屏" : "还原分屏"
        case .toggleFavorite: title = tab?.favoriteID == nil ? "移入固定区" : "移出固定区"
        case .pin: title = tab?.pinned == true && tab?.favoriteID == nil ? "移出常驻方块" : "加入常驻方块"
        default: title = command.titleKey
        }
        return CommandResult(id: "command:" + command.id, title: tr(title), source: .command, target: .command(command))
    }

    private var style: FloatingPanelStyle { preferences.values.resolvedCommandPanelStyle }
    var body: some View {
        let palette = FloatingPanelPalette(style: style, systemScheme: scheme, neutral: true, themeColor: themeColor, opaque: reduceTransparency)
        GeometryReader { geometry in
            let rows = results
            let selected = rows.indices.contains(selectedIndex) ? rows[selectedIndex] : rows.first
            let inlineCompletion = selected.flatMap { completion(for: $0) }
            let headerHeight: CGFloat = 62
            let rowHeight: CGFloat = 42
            let showsEmptyMessage = rows.isEmpty && (localScope != nil || (siteSearch == nil && commandsOnly && !commandQuery.isEmpty))
            let details = CommandResult.distinctAddressDetails(in: rows)
            let listHeight = showsEmptyMessage ? rowHeight + 1 : (rows.isEmpty ? 0 : CGFloat(rows.count) * rowHeight + 15)
            let panelRect = style.commandFrame(in: geometry.size, contentHeight: headerHeight + listHeight)
            ZStack(alignment: .topLeading) {
                Color.black.opacity(style.safeDimming).allowsHitTesting(false).accessibilityHidden(true)
                Color.clear.contentShape(Rectangle()).onTapGesture(perform: dismiss)
                    .padding(.leading, sidebarInset).padding(.top, topInset).accessibilityHidden(true)
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        resultIcon(query.isEmpty && !commandsOnly ? nil : selected, text: palette.surface.text,
                                   inHeader: true, completing: inlineCompletion != nil)
                        if let mode = siteSearch?.name ?? (commandsOnly ? tr("命令") : nil) {
                            Text(mode).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                                .frame(maxWidth: 100, alignment: .leading)
                                .padding(.horizontal, 7).padding(.vertical, 3)
                                .background(palette.foreground.opacity(0.10), in: RoundedRectangle(cornerRadius: 5))
                        }
                        AddressField(text: $window.commandText, selection: $textSelection, submit: submit, cancel: dismiss,
                                     moveSelection: moveSelection, handleTab: enterSearchMode, handleBackspace: leaveSearchMode,
                                     completion: inlineCompletion, dismissCompletion: suppressCompletion, submitCompletion: submitCompletion,
                                     placeholder: addressPlaceholder,
                                     fontSize: 21, fontWeight: .medium, themeText: palette.surface.text)
                            .id(window.commandFocusRequest)
                            .frame(height: 32)
                            .accessibilityHint(addressInputHint)
                        if siteSearch == nil && !commandsOnly && window.pendingSplit == nil && (query.isEmpty || query.hasPrefix("@")) {
                            scopeMenu
                        }
                        if let shortcut = siteShortcut {
                            modeHint(String(format: tr("搜索 %@"), shortcut.name), key: "Tab", palette: palette)
                        } else if query.isEmpty && (siteSearch != nil || window.commandMode) {
                            modeHint(tr("返回搜索"), key: "⌫", palette: palette)
                        }
                        if !window.commandText.isEmpty {
                            iconButton(copied ? "checkmark" : "link", "选中复制", size: 14, width: 28, height: 30, weight: .bold) {
                                copied = AddressCopy.copy(inlineCompletion?.text ?? window.commandText,
                                                          selection: inlineCompletion?.suffixRange ?? textSelection, windowID: window.id)
                            }
                        }
                        iconButton("xmark", "关闭搜索框", size: 12, width: 28, height: 30, weight: .semibold, action: dismiss)
                    }.padding(.horizontal, 16).frame(height: headerHeight)
                    if !rows.isEmpty || showsEmptyMessage {
                        Rectangle().fill(palette.foreground.opacity(0.09)).frame(height: 1).padding(.horizontal, 12)
                    }
                    if showsEmptyMessage {
                        Text(tr(localScope == nil ? "没有匹配的命令" : "没有匹配的本地结果")).font(.system(size: 13))
                            .foregroundStyle(palette.surface.text.secondary.color)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 20).frame(height: rowHeight)
                    } else if !rows.isEmpty {
                        ScrollViewReader { proxy in
                            ScrollView {
                                VStack(spacing: 0) {
                                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                                        resultRow(row, addressDetail: details[row.id], selected: selectedIndex == index, compact: panelRect.width < 480,
                                                  height: rowHeight, palette: palette)
                                            .id(index)
                                    }
                                }.padding(.horizontal, 8).padding(.vertical, 7)
                            }.frame(maxHeight: .infinity)
                                .onChange(of: selectedIndex) { _, index in proxy.scrollTo(index) }
                                .onChange(of: query) { _, _ in proxy.scrollTo(0, anchor: .top) }
                        }
                    }
                }.frame(width: panelRect.width, height: panelRect.height, alignment: .top)
                    .foregroundStyle(palette.foreground).background { palette.background }
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(palette.foreground.opacity(0.16)))
                    .shadow(color: .black.opacity(palette.dark ? 0.32 : 0.18), radius: 28, y: 12)
                    .environment(\.colorScheme, palette.surface.text.scheme)
                    .accessibilityIdentifier("command-panel")
                    .animation(initialSuggestionsReady && !reduceMotion ? .easeOut(duration: 0.15) : nil, value: panelRect.height)
                    .offset(x: panelRect.minX, y: panelRect.minY)
            }
        }
        // Mount the native editor immediately, but first show the panel at its full initial height.
        .opacity(initialSuggestionsReady ? 1 : 0)
        .animation(nil, value: initialSuggestionsReady)
        .allowsHitTesting(initialSuggestionsReady)
        .accessibilityHidden(!initialSuggestionsReady)
        .onAppear {
            if store.preferences.values.browsing.enabled(.suggestClipboard), let value = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
               let url = URL(string: value), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil { clipboardURL = url.absoluteString }
            searchLibrary()
        }.onChange(of: window.showCopyConfirmation) { _, visible in if !visible { copied = false } }.onExitCommand(perform: dismiss)
        .onChange(of: window.commandText) { _, text in
            if suppressedCompletionInput != text { suppressedCompletionInput = nil }
        }
        .onChange(of: lookup) { previous, next in
            if previous.query.text != next.query.text || previous.scope != next.scope || previous.commandsOnly != next.commandsOnly || previous.siteSearch != next.siteSearch {
                initialSuggestionsReady = true
                copied = false; selectedIndex = 0; selectionWasMoved = false
            }
            searchLibrary()
        }
        .onChange(of: window.commandFocusRequest) { _, _ in siteSearch = nil; suppressedCompletionInput = nil }
        .onDisappear { suggestions.invalidate(); libraryTask?.cancel(); webTask?.cancel() }
    }
    private var addressPlaceholder: String {
        if window.pendingSplit != nil { return "选择要分屏的网页" }
        if let siteSearch { return String(format: tr("搜索 %@"), siteSearch.name) }
        return commandsOnly ? "搜索浏览器命令" : "搜索或输入网址"
    }
    private var addressInputHint: String {
        if let siteShortcut { return String(format: tr("按 Tab 搜索 %@"), siteShortcut.name) }
        guard query.isEmpty && window.pendingSplit == nil else { return "" }
        if siteSearch != nil || window.commandMode { return tr("返回搜索") + " · ⌫" }
        return commandsOnly ? "" : tr("空输入时按 Tab 搜索命令")
    }
    private func resultIcon(_ row: CommandResult?, text: ThemeTextPalette, inHeader: Bool = false,
                            completing: Bool = false) -> some View {
        // A neutral backing keeps both dark and light favicon artwork legible on dark rows.
        let background = text.usesLightText ? Color(white: 0.55) : nil
        return Group {
            if let row, case .tab(let id) = row.target, let tab = store.tabs[id] {
                CommandTabIcon(tab: tab, fallbackColor: text.secondary.color, artworkBackground: background,
                               isPrivate: store.isPrivate)
            } else if let row, row.source.showsWebsiteIcon || completing, let address = row.address {
                WebsiteIcon(url: store.isPrivate ? nil : address, size: 18, cacheOnly: true,
                            fallbackColor: text.secondary.color, artworkBackground: background, fallback: .tab(address))
            } else {
                Image(systemName: row?.symbol ?? (commandsOnly ? "command" : "magnifyingglass"))
                    .font(.system(size: inHeader ? 18 : 15, weight: .medium))
                    .foregroundStyle(text.secondary.color)
            }
        }.frame(width: 24).accessibilityHidden(true)
    }
    private var scopeMenu: some View {
        Menu {
            scopeOption("@tabs", "@标签", "打开的标签页")
            if !store.isPrivate {
                scopeOption("@history", "@历史", "访问历史记录")
                scopeOption("@bookmarks", "@书签", "书签")
            }
        } label: { Image(systemName: "at").frame(width: 20) }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help(tr("限定本地搜索范围"))
    }
    @ViewBuilder private func scopeOption(_ primary: String, _ alternate: String, _ title: String) -> some View {
        if let prefix = [primary, alternate].first(where: { !isSiteKeyword($0) }) {
            Button(prefix + " · " + tr(title)) {
                window.commandText = prefix + " " + (localScope?.term ?? "")
                textSelection = NSRange(location: window.commandText.utf16.count, length: 0)
            }
        }
    }
    private struct Lookup: Equatable {
        var scope: LocalSearchScope?
        var query: CommandSuggestionState.Query
        var revision: LibrarySearchRevision
        var commandsOnly: Bool
        var siteSearch: SearchProvider?
        var web: SearchSuggestionRequest?
    }
    private var lookup: Lookup {
        let options = preferences.values.browsing
        let searchPages = siteSearch == nil && !commandsOnly && !store.isPrivate
        let scope = localScope
        let includeBookmarks = searchPages && (scope.map { $0.source == .bookmarks } ?? options.enabled(.suggestBookmarks))
        let includeHistory = searchPages && (scope.map { $0.source == .history } ?? options.enabled(.suggestHistory))
        return Lookup(scope: scope, query: .init(text: scope?.term ?? query, includeBookmarks: includeBookmarks, includeHistory: includeHistory),
                      revision: .init(bookmarks: includeBookmarks ? store.searchRevision.bookmarks : 0,
                                      history: includeHistory ? store.searchRevision.history : 0),
                      commandsOnly: commandsOnly, siteSearch: siteSearch,
                      web: searchPages && !query.hasPrefix("@") && options.enabled(.searchEngineSuggestions)
                        ? SearchSuggestionRequest(engine: preferences.values.searchEngine, query: query, customEngines: options.engines) : nil)
    }
    private func actionTitle(_ row: CommandResult) -> String {
        if let split = window.pendingSplit {
            switch split.edge {
            case .right: return "打开到右侧分屏"
            case .left: return "打开到左侧分屏"
            case .top: return "打开到上方分屏"
            case .bottom: return "打开到下方分屏"
            }
        }
        let url: String?
        switch row.target {
        case .tab: return "切换到已有标签"
        case .folder: return "定位固定目录"
        case .command: return "执行命令"
        case .siteSearch: return "网页搜索"
        case .url(let address): url = address
        case .navigate(let query), .search(let query):
            guard AddressResolver.isAddress(query) else { return "网页搜索" }
            url = AddressResolver.resolve(query, preferences: preferences.values)
        }
        guard let url else { return "打开网址" }
        return store.addressDestination(for: url, in: window) == .currentTab ? "在当前页打开" : "在新标签页打开"
    }
    private func modeHint(_ action: String, key: String, palette: FloatingPanelPalette) -> some View {
        HStack(spacing: 5) {
            Text(action).lineLimit(1).truncationMode(.tail)
            Text(key).fontDesign(.monospaced)
                .padding(.horizontal, 4).padding(.vertical, 2)
                .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
        }.font(.system(size: 11, weight: .medium)).foregroundStyle(palette.surface.text.secondary.color)
            .frame(maxWidth: 150, alignment: .trailing).fixedSize(horizontal: true, vertical: false)
            .help(action + " · " + key).accessibilityLabel(action + " · " + key)
    }
    private func resultRow(_ row: CommandResult, addressDetail: String?, selected: Bool, compact: Bool, height: CGFloat, palette: FloatingPanelPalette) -> some View {
        let text = selected ? palette.selectionText : palette.surface.text
        let source = tr(row.source.rawValue)
        let action = tr(actionTitle(row))
        let title = row.displayTitle
        let detail = [source, row.location, row.address].compactMap { $0 }.joined(separator: " · ")
        let subtitle = [row.source == .bookmark && addressDetail == nil ? source : nil, row.location, addressDetail ?? row.displaySite]
            .compactMap { $0 }.joined(separator: " · ")
        let switchesTab = window.pendingSplit == nil && (row.source == .tab || row.source == .favorite)
        let shortcut: String?
        if case .command(let command) = row.target {
            shortcut = command.keyboardShortcut(in: preferences.values.browsing)?.label
        } else { shortcut = nil }
        return Button { execute(row) } label: {
            HStack(spacing: 10) {
                resultIcon(row, text: text)
                HStack(spacing: 6) {
                    Text(title).font(.system(size: 14, weight: selected ? .semibold : .medium)).lineLimit(1)
                        .layoutPriority(1)
                    if !subtitle.isEmpty {
                        Text("· " + subtitle).font(.system(size: 12)).foregroundStyle(text.secondary.color)
                            .lineLimit(1).truncationMode(addressDetail == nil ? .tail : .middle)
                            .frame(maxWidth: compact ? 115 : (selected ? 162 : 235)).fixedSize(horizontal: true, vertical: false)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                if let shortcut {
                    Text(shortcut).font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(text.secondary.color)
                        .padding(.horizontal, 5).padding(.vertical, 3)
                        .background(text.primary.color.opacity(selected ? 0.14 : 0.07), in: RoundedRectangle(cornerRadius: 4))
                        .fixedSize().accessibilityHidden(true)
                } else if selected {
                    HStack(spacing: 6) {
                        if row.source != .command {
                            Text(switchesTab && compact ? tr("切换标签") : action)
                                .font(.system(size: 11, weight: .medium)).lineLimit(1)
                        }
                        Image(systemName: switchesTab ? "arrow.right" : "return")
                            .font(.system(size: 11, weight: .semibold)).padding(4)
                            .background(text.primary.color.opacity(selected ? 0.14 : 0.07), in: RoundedRectangle(cornerRadius: 4))
                            .fixedSize()
                    }.foregroundStyle(text.secondary.color).accessibilityHidden(true)
                }
            }.padding(.horizontal, 10).frame(height: height).contentShape(Rectangle())
                .foregroundStyle(text.primary.color)
                .background(selected ? palette.selection.color : .clear, in: RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(ChromeIconButtonStyle()).help(detail)
            .accessibilityLabel(title + ", " + source)
            .accessibilityHint([action, shortcut, row.location, row.address].compactMap { $0 }.joined(separator: " · "))
            .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
    private func enterSearchMode() -> Bool {
        if let shortcut = siteShortcut {
            siteSearch = shortcut
            window.commandText = ""
            return true
        }
        guard window.pendingSplit == nil, !commandsOnly, siteSearch == nil, query.isEmpty else { return false }
        window.commandText = ""
        window.commandMode = true
        return true
    }
    private func leaveSearchMode() -> Bool {
        guard window.commandText.isEmpty else { return false }
        if siteSearch != nil { siteSearch = nil; return true }
        guard window.commandMode else { return false }
        window.commandMode = false
        return true
    }
    private func searchLibrary() {
        libraryTask?.cancel()
        webTask?.cancel()
        let request = lookup
        let input = request.query
        let query = input.text
        let token = suggestions.begin(input)
        let includeHistory = input.includeHistory && !store.history.isEmpty
        guard includeHistory || input.includeBookmarks else {
            suggestions.complete(LibrarySearchPage(rows: [], hasMore: false), request: token)
            initialSuggestionsReady = true
            searchWeb(request.web)
            return
        }
        libraryTask = store.librarySearch.search(query, revision: store.searchRevision, bookmarks: store.bookmarks, history: store.history,
            includeBookmarks: input.includeBookmarks, includeHistory: includeHistory, limit: 40,
            uniqueURLs: true, recommendSites: request.scope == nil && query.isEmpty && includeHistory,
            debounce: initialSuggestionsReady, commandBar: request.scope == nil) { page in
                guard window.showCommand, suggestions.isCurrent(token), lookup == request else { return }
                let selectedID = results.indices.contains(selectedIndex) ? results[selectedIndex].id : nil
                var transaction = Transaction()
                transaction.disablesAnimations = !initialSuggestionsReady
                withTransaction(transaction) {
                    suggestions.complete(page, request: token)
                    selectedIndex = selectionWasMoved ? (selectedID.flatMap { id in results.firstIndex { $0.id == id } } ?? 0) : 0
                    initialSuggestionsReady = true
                }
                searchWeb(request.web)
            }
    }
    private func searchWeb(_ request: SearchSuggestionRequest?) {
        guard let request, localResults.count < initialResultLimit, webSuggestions?.request != request else { return }
        webTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            let values = await request.fetch()
            guard !Task.isCancelled, window.showCommand, lookup.web == request else { return }
            let rows = results
            let selectedID = rows.indices.contains(selectedIndex) ? rows[selectedIndex].id : nil
            webSuggestions = (request, values)
            selectedIndex = selectionWasMoved ? (selectedID.flatMap { id in results.firstIndex { $0.id == id } } ?? 0) : 0
        }
    }
    private func moveSelection(_ offset: Int) {
        let count = results.count
        guard count > 0 else { return }
        selectionWasMoved = true
        selectedIndex = (min(selectedIndex, count - 1) + offset + count) % count
    }
    private func dismiss() {
        if let siteSearch, preferences.values.browsing.enabled(.rememberDraft) {
            window.commandText = query.isEmpty ? siteSearch.keyword : siteSearch.keyword + " " + query
        }
        store.dismissAddress(in: window)
    }
    private func submit() {
        // Only the native field can confirm that an automatic completion was visible at Return.
        let rows = selectionWasMoved ? results : suggestedResults
        guard !rows.isEmpty else { return }
        execute(rows[selectionWasMoved ? min(selectedIndex, rows.count - 1) : 0])
    }
    private func suppressCompletion(_ input: String) {
        suppressedCompletionInput = input
        selectedIndex = 0
        selectionWasMoved = false
    }
    private func submitCompletion(_ shown: AddressCompletion) {
        let rows = results
        if let row = rows.first(where: { $0.id == shown.resultID && completion(for: $0) == shown }) {
            execute(row)
        } else if let literal = rows.first(where: { $0.id == "navigate" }) {
            execute(literal)
        } else if AddressResolver.isAddress(query),
                  let address = AddressResolver.resolve(query, preferences: preferences.values),
                  let tab = rows.first(where: { if case .tab = $0.target { return $0.address == address }; return false }) {
            execute(tab)
        }
    }
    private func execute(_ row: CommandResult) {
        switch row.target {
        case .navigate(let query), .search(let query):
            guard let url = AddressResolver.resolve(query, preferences: store.preferences.values) else { return }
            if !store.isPrivate && !AddressResolver.isAddress(query) {
                var recent = store.preferences.values.browsing.recentSearches ?? []; recent.removeAll { $0 == query }; recent.insert(String(query.prefix(500)), at: 0)
                store.preferences.values.browsing.recentSearches = Array(recent.prefix(20))
            }
            store.submitAddress(url, in: window)
        case .tab(let id):
            if window.pendingSplit != nil { store.chooseTabForSplit(id, in: window); return }
            if store.owner(of: id) !== window { store.dismissAddress(in: window, refocusPage: false) }
            store.selectTab(id, resetResidentOnOpen: localScope == nil)
            if let owner = store.owner(of: id), let folder = store.favoriteFolderID(for: id) {
                store.revealFavoriteFolder(folder, in: owner, tabID: id)
            }
        case .url(let url): store.submitAddress(url, in: window)
        case .siteSearch(let provider, let query):
            if let url = provider.resolve(query) { store.submitAddress(url, in: window) }
        case .folder(let id):
            store.dismissAddress(in: window)
            store.revealFavoriteFolder(id, in: window)
        case .command(let command): store.performCommand(command, in: window)
        }
    }

}
private struct CommandTabIcon: View {
    @ObservedObject var tab: BrowserTab
    let fallbackColor: Color
    let artworkBackground: Color?
    let isPrivate: Bool

    var body: some View {
        WebsiteIcon(url: isPrivate ? nil : tab.url, size: 18, cacheOnly: true,
                    liveImage: tab.currentSiteIcon, fallbackColor: fallbackColor, artworkBackground: artworkBackground,
                    fallback: .tab(tab.url))
    }
}
struct LibraryList: View {
    let title: String
    let rows: [(String, String)]
    var open: (String) -> Void
    var body: some View {
        VStack(alignment: .leading) {
            Text(title).font(.headline).padding([.top, .horizontal], 16)
            if rows.isEmpty { Text(tr("暂无资料")).foregroundStyle(.secondary).padding(16); Spacer() }
            else {
                List(Array(rows.enumerated()), id: \.offset) { _, row in
                    Button { open(row.1) } label: {
                        VStack(alignment: .leading) {
                            Text(row.0).lineLimit(1)
                            Text(row.1).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }
    }
}
