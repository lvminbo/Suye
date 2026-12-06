import Foundation
import CoreGraphics

@main
enum ModelTests {
    static func main() throws {
        try checkSiteTools()
        let support = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: support) }
        try checkSettingsBackup(in: support)
        let oldProfile = support.appendingPathComponent("Pace", isDirectory: true)
        let newProfile = support.appendingPathComponent("Suye", isDirectory: true)
        precondition(LocalFiles.defaultDirectory(in: support) == newProfile, "New installs use Suye")
        try FileManager.default.createDirectory(at: oldProfile, withIntermediateDirectories: false)
        precondition(LocalFiles.defaultDirectory(in: support) == oldProfile, "Existing profiles remain available after renaming")
        try FileManager.default.createDirectory(at: newProfile, withIntermediateDirectories: false)
        precondition(LocalFiles.defaultDirectory(in: support) == newProfile, "An existing Suye profile takes priority")
        try checkChromiumProfiles(oldProfile: oldProfile, newProfile: newProfile)
        let a = UUID(), b = UUID(), c = UUID(), d = UUID()
        let dual = PageLayout.page(a).inserting(b, beside: a, edge: .right)
        let four = dual.inserting(c, beside: a, edge: .bottom).inserting(d, beside: b, edge: .bottom)
        precondition(Set(four.ids) == Set([a,b,c,d]), "Split must preserve the original tab identities")
        let moved = four.removing(c)!.inserting(c, beside: d, edge: .left)
        precondition(Set(moved.ids).count == 4 && moved.ids.count == 4, "Moving a tab must not duplicate it")
        let reduced = moved.removing(a)!.removing(b)!.removing(c)!
        precondition(reduced == .page(d), "Empty branches must collapse into the remaining tab")
        precondition(reduced.removing(d) == nil)
        let encoded = try JSONEncoder().encode(four)
        let decoded = try JSONDecoder().decode(PageLayout.self, from: encoded)
        precondition(decoded == four)
        let search = AddressResolver.resolve("中文 browser & privacy", engine: "百度")!
        let parts = URLComponents(string: search)!
        precondition(parts.host == "www.baidu.com" && parts.queryItems?.first?.value == "中文 browser & privacy", "Search must encode Unicode and punctuation without changing the query")
        precondition(AddressResolver.resolve("localhost:8766/test", engine: "Google") == "http://localhost:8766/test")
        precondition(AddressResolver.resolve("example.com", engine: "Bing") == "https://example.com")
        precondition(AddressResolver.resolve("  ", engine: "Google") == nil)
        let fullAddress = "https://www.google.com/search?q=swift#results"
        precondition(SidebarAddress.displayText(for: fullAddress, showsFullAddress: false) == "google.com")
        precondition(SidebarAddress.displayText(for: fullAddress, showsFullAddress: true) == fullAddress)
        precondition(SidebarAddress.displayText(for: "http://WWW.docs.example.com/", showsFullAddress: false) == "docs.example.com")
        precondition(SidebarAddress.displayText(for: "https://docs.www.example.com/", showsFullAddress: false) == "docs.www.example.com")
        precondition(SidebarAddress.displayText(for: "https://www2.example.com/", showsFullAddress: false) == "www2.example.com")
        precondition(SidebarAddress.displayText(for: "http://www.localhost:8080/", showsFullAddress: false) == "www.localhost")
        precondition(SidebarAddress.displayText(for: "ftp://www.example.com/", showsFullAddress: false) == "www.example.com")
        precondition(SidebarAddress.displayText(for: "file:///tmp/www.example.com.html", showsFullAddress: false) == "file:///tmp/www.example.com.html")
        precondition(SidebarAddress.displayText(for: "about:blank", showsFullAddress: true) == nil)
        precondition(SidebarAddress.displayText(for: nil, showsFullAddress: false) == nil)
        let unsafe = AddressResolver.resolve("javascript:alert(1)", engine: "Bing")!
        precondition(URL(string: unsafe)?.scheme == "https", "Executable pasted text must become a search, not script execution")
        let rect = CGRect(x: -800, y: 100, width: 600, height: 500)
        precondition(TabDropGeometry.edge(at: CGPoint(x: -790, y: 350), in: rect) == .left)
        precondition(TabDropGeometry.edge(at: CGPoint(x: -210, y: 350), in: rect) == .right)
        precondition(TabDropGeometry.edge(at: CGPoint(x: -500, y: 590), in: rect) == .top)
        precondition(TabDropGeometry.edge(at: CGPoint(x: -500, y: 110), in: rect) == .bottom)
        precondition(TabDropGeometry.edge(at: CGPoint(x: -500, y: 350), in: rect) == nil, "Center drop must not replace a page")
        precondition(TabDropGeometry.edge(at: CGPoint(x: -699, y: 350), in: rect, retaining: .left) == .left, "Preview must tolerate small pointer jitter")
        precondition(TabDropGeometry.edge(at: CGPoint(x: -680, y: 350), in: rect, retaining: .left) == nil)
        precondition(!TabDropGeometry.fits(.left, in: CGRect(x: 0,y: 0,width: 360,height: 500)), "Account for the divider in minimum sizes")
        let stacked = PageLayout.split(vertical: true, first: .page(UUID()), second: .page(UUID()))
        let stackedBounds = CGRect(origin: .zero, size: stacked.minimumSize)
        precondition(TabDropGeometry.fits(.bottom, in: stackedBounds))
        precondition(!TabDropGeometry.fits(.bottom, in: stackedBounds.insetBy(dx: 0, dy: 0.5)), "Reserve the full separator above the lower page")
        precondition(TabDropGeometry.preview(.top, in: rect).minY == rect.midY)
        var previousPreferences = PreferencesData()
        previousPreferences.language = "en"; previousPreferences.theme = "dark"; previousPreferences.zoom = 125
        var previousJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(previousPreferences)) as! [String: Any]
        previousJSON.removeValue(forKey: "appIcon")
        let upgraded = try JSONDecoder().decode(PreferencesData.self, from: JSONSerialization.data(withJSONObject: previousJSON))
        precondition(upgraded.onboardingCompleted == nil && !OnboardingPolicy.shouldPresent(completed: upgraded.onboardingCompleted, existingProfile: true), "Upgrading an existing profile must not interrupt browsing")
        precondition(OnboardingPolicy.shouldPresent(completed: nil, existingProfile: false), "A clean installation should show the welcome flow")
        previousPreferences.onboardingCompleted = false
        let unfinished = try JSONDecoder().decode(PreferencesData.self, from: JSONEncoder().encode(previousPreferences))
        precondition(OnboardingPolicy.shouldPresent(completed: unfinished.onboardingCompleted, existingProfile: true), "Changing preferences before finishing must not lose the welcome flow")
        previousPreferences.onboardingCompleted = true
        let finished = try JSONDecoder().decode(PreferencesData.self, from: JSONEncoder().encode(previousPreferences))
        precondition(!OnboardingPolicy.shouldPresent(completed: finished.onboardingCompleted, existingProfile: true), "Completed or skipped onboarding must stay dismissed after restart")
        precondition(GestureLesson.split.accepts(CGPoint(x: 312, y: 190)))
        precondition(!GestureLesson.split.accepts(CGPoint(x: 210, y: 190)), "The practice must not teach dropping in the page center")
        let pane = CGRect(x: 0, y: 0, width: 640, height: 480)
        precondition(TabDropGeometry.pageSplitEdge(at: CGPoint(x: 320, y: 240), in: pane, allowCenter: true) == .right)
        precondition(TabDropGeometry.pageSplitEdge(at: CGPoint(x: 320, y: 240), in: pane, allowCenter: false) == nil)
        let row = CGRect(x: 0, y: 0, width: 200, height: 30)
        precondition(TabDropGeometry.sidebarSplitEdge(at: CGPoint(x: 180, y: 15), in: row) == .right)
        precondition(TabDropGeometry.sidebarSplitEdge(at: CGPoint(x: 20, y: 15), in: row) == .left)
        precondition(TabDropGeometry.sidebarSplitEdge(at: CGPoint(x: 100, y: 15), in: row) == nil)
        precondition(GestureLesson.detach.accepts(CGPoint(x: 430, y: 190)))
        precondition(!GestureLesson.detach.accepts(CGPoint(x: 310, y: 190)), "Tearing out requires leaving the illustrated window")
        precondition(GestureLesson.merge.accepts(CGPoint(x: 65, y: 190)) && GestureLesson.merge.accepts(CGPoint(x: 312, y: 190)), "Both sidebar and page-edge merge paths should be available")
        for lesson in GestureLesson.allCases {
            precondition(!lesson.accepts(CGPoint(x: -1, y: 190)) && !lesson.accepts(CGPoint(x: 530, y: 190)))
            precondition(!lesson.accepts(CGPoint(x: CGFloat.nan, y: 190)) && !lesson.accepts(CGPoint(x: 300, y: CGFloat.infinity)))
        }
        precondition(upgraded.selectedAppIcon == .dusk, "Old profiles must default to the first, dark icon")
        precondition(upgraded.language == "en" && upgraded.theme == "dark" && upgraded.zoom == 125, "Adding an icon preference must not reset existing preferences")
        previousPreferences.appIcon = BrowserAppIcon.mist.rawValue
        let savedIcon = try JSONDecoder().decode(PreferencesData.self, from: JSONEncoder().encode(previousPreferences))
        precondition(savedIcon.selectedAppIcon == .mist)
        previousJSON["appIcon"] = "future-icon"
        let unknownIcon = try JSONDecoder().decode(PreferencesData.self, from: JSONSerialization.data(withJSONObject: previousJSON))
        precondition(unknownIcon.selectedAppIcon == .dusk && unknownIcon.zoom == 125)
        precondition(upgraded.resolvedTabSpacing == 2 && !upgraded.resolvedCloseButton)
        precondition(upgraded.windowBorder.inset == 6 && upgraded.windowBorder.colorHex == nil, "Old profiles retain the theme-colored border")
        precondition(upgraded.enablesFullWidthWindowDrag, "Old profiles enable the top window drag area")
        precondition(BrowserColor.rgb("#7455bc") != nil && BrowserColor.rgb("javascript:") == nil)
        var custom = upgraded
        custom.windowBorder = WindowBorderAppearance(isVisible: false, width: 18, colorHex: "7455BC")
        custom.enablesFullWidthWindowDrag = false
        custom.sidebarAppearance = SidebarAppearance(colorHex: "123456", opacity: 0.4, grain: 0.2, followPage: true)
        custom.tabSpacing = 12; custom.showTabCloseButton = true
        let roundTrip = try JSONDecoder().decode(PreferencesData.self, from: JSONEncoder().encode(custom))
        precondition(roundTrip.resolvedSidebarAppearance == custom.resolvedSidebarAppearance && roundTrip.resolvedTabSpacing == 12 && roundTrip.resolvedCloseButton)
        precondition(roundTrip.windowBorder == custom.windowBorder && roundTrip.windowBorder.inset == 0, "A hidden border retains its width and color")
        precondition(!roundTrip.enablesFullWidthWindowDrag, "The drag area preference persists independently of the border")
        custom.windowBorder.isVisible = true
        precondition(custom.windowBorder.inset == 18)
        custom.windowBorder.width = 100
        precondition(custom.windowBorder.inset == WindowBorderAppearance.widthRange.upperBound)
        let legacyAppearance = try JSONDecoder().decode(SidebarAppearance.self, from: Data(#"{"colorHex":"123456","opacity":0.4,"grain":0.2,"followPage":false}"#.utf8))
        precondition(!legacyAppearance.usesGradient && legacyAppearance.colorHex == "123456" && legacyAppearance.safeOpacity == 0.4)
        var gradient = legacyAppearance
        gradient.gradientEnabled = true; gradient.gradientColorHex = "ED7181"; gradient.gradientAngle = 270
        custom.sidebarAppearance = gradient
        let savedGradient = try JSONDecoder().decode(PreferencesData.self, from: JSONEncoder().encode(custom)).resolvedSidebarAppearance
        precondition(savedGradient == gradient && savedGradient.usesGradient)
        gradient.followPage = true
        precondition(!gradient.usesGradient && gradient.gradientColorHex == "ED7181", "Page following temporarily overrides the saved gradient")
        gradient.followPage = false
        precondition(gradient.usesGradient && gradient.safeGradientAngle == 270)
        gradient.gradientEnabled = false
        precondition(!gradient.usesGradient && gradient.colorHex == "123456" && gradient.gradientColorHex == "ED7181", "Switching to solid must preserve both color choices")
        gradient.gradientColorHex = "invalid"; gradient.gradientAngle = .infinity
        precondition(BrowserColor.rgb(gradient.resolvedGradientColorHex) != nil && gradient.safeGradientAngle == 45)
        gradient.gradientAngle = -1; precondition(gradient.safeGradientAngle == 0)
        gradient.gradientAngle = 999; precondition(gradient.safeGradientAngle == 360)
        print("PASS: legacy solid themes, gradient preference persistence, page-follow override and invalid gradient fallback")
        let legacyTab = try JSONDecoder().decode(SavedTab.self, from: Data("{\"id\":\"\(a)\",\"url\":\"https://example.com\",\"title\":\"Original\"}".utf8))
        precondition(legacyTab.customTitle == nil && legacyTab.pinned == nil)
        precondition(ResidentGridGeometry.columns(for: 160) == 3 && ResidentGridGeometry.columns(for: 186) == 4 && ResidentGridGeometry.columns(for: 228) == 4)
        precondition(ResidentGridGeometry.columns(for: 186, comfortable: true) == 3)
        for sidebarWidth in 210...360 {
            let available = CGFloat(sidebarWidth - 24), columns = ResidentGridGeometry.columns(for: available)
            let cell = ResidentGridGeometry.cellSize(for: available)
            precondition(cell >= 40 && abs(cell * CGFloat(columns) + CGFloat(columns - 1) * ResidentGridGeometry.spacing - available) < 0.001, "Resident tiles must fit every supported sidebar width without overflow")
        }
        let refs: [ResidentReference] = [.shortcut(a), .tab(b), .shortcut(c), .tab(d)]
        let cells: [(ResidentReference, CGRect)] = [
            (refs[0], CGRect(x: -200, y: 150, width: 50, height: 50)), (refs[1], CGRect(x: -142, y: 150, width: 50, height: 50)),
            (refs[2], CGRect(x: -84, y: 150, width: 50, height: 50)), (refs[3], CGRect(x: -200, y: 92, width: 50, height: 50))]
        precondition(ResidentGridGeometry.insertion(at: CGPoint(x: -195, y: 170), cells: cells)?.before == refs[0])
        precondition(ResidentGridGeometry.insertion(at: CGPoint(x: -130, y: 170), cells: cells)?.before == refs[1])
        precondition(ResidentGridGeometry.insertion(at: CGPoint(x: -40, y: 170), cells: cells)?.before == refs[3], "Dropping after a complete row inserts before the following row")
        precondition(ResidentGridGeometry.insertion(at: CGPoint(x: -130, y: 110), cells: cells)?.before == nil, "Empty cells at the end append the resident item")
        precondition(ResidentGridGeometry.insertion(at: .zero, cells: []) == nil)
        precondition(Set([ResidentReference.shortcut(a), .tab(a)]).count == 2, "Shortcut and tab identity namespaces stay distinct")
        let legacyShortcut = try JSONDecoder().decode(BrowserShortcut.self, from: Data("{\"id\":\"\(a)\",\"title\":\"Legacy\",\"url\":\"https://example.com\",\"mark\":\"W\"}".utf8))
        precondition(legacyShortcut.customIcon == nil && legacyTab.customIcon == nil)
        precondition(legacyShortcut.favoriteRow == nil && legacyTab.favoriteID == nil && legacyTab.contentColorHex == nil)
        precondition(!PreferencesData().browsing.enabled(.tabPageColor), "Page-colored rows are opt-in for existing profiles")
        var browserPrefs = PreferencesData()
        precondition(upgraded.browsing.enabled(.tabHoverPreview), "Older profiles enable hover previews without resetting other preferences")
        browserPrefs.browsing.set(.tabHoverPreview, false)
        let hoverDisabled = try JSONDecoder().decode(PreferencesData.self, from: JSONEncoder().encode(browserPrefs))
        precondition(!hoverDisabled.browsing.enabled(.tabHoverPreview))
        precondition(hoverDisabled.language == browserPrefs.language && hoverDisabled.sidebarWidth == browserPrefs.sidebarWidth)
        browserPrefs.browsing.set(.tabHoverPreview, true)
        let hoverEnabled = try JSONDecoder().decode(PreferencesData.self, from: JSONEncoder().encode(browserPrefs))
        precondition(hoverEnabled.browsing.enabled(.tabHoverPreview))
        print("PASS: hover preview default, old-profile compatibility and on/off persistence")
        precondition(browserPrefs.browsing.enabled(.newTabOverlay) && !browserPrefs.browsing.enabled(.fullAddress))
        browserPrefs.browsing.set(.fullAddress, true)
        let customEngine = SearchProvider(name: "Code", keyword: "gh", template: "https://github.com/search?q=%s&type=code")
        browserPrefs.browsing.engines = [customEngine]
        let keywordURL = AddressResolver.resolve("gh 中文 & x#?", preferences: browserPrefs)!
        let keywordParts = URLComponents(string: keywordURL)!
        precondition(keywordParts.queryItems?.first?.value == "中文 & x#?" && keywordParts.fragment == nil)
        browserPrefs.searchEngine = customEngine.id.uuidString
        precondition(AddressResolver.resolve("swift browser", preferences: browserPrefs)?.hasPrefix("https://github.com/search?") == true)
        precondition(AddressResolver.resolve("https://example.org/path?a=1", preferences: browserPrefs) == "https://example.org/path?a=1")
        precondition(AddressResolver.resolve("https://www.bing.com/search?q=x", preferences: browserPrefs) == "https://www.bing.com/search?q=x")
        precondition(!SearchProvider(name: "Unsafe", keyword: "js", template: "javascript:%s").valid)
        precondition(!SearchProvider(name: "Invalid", keyword: "has space", template: "https://example.org/%s").valid)
        precondition(KeyboardAction.conflict(.init(key: "c", modifiers: 1), for: "新标签页", overrides: [:]) != nil)
        precondition(KeyboardAction.conflict(.init(key: "l", modifiers: 1), for: "新标签页", overrides: [:]) == "访问地址栏")
        precondition(KeyboardAction.conflict(.init(key: "y", modifiers: 3), for: "新标签页", overrides: [:]) == nil)
        let commandD = BrowserShortcutKey(key: "d", modifiers: 1)
        let bookmarkKey = BrowserShortcutKey(key: "d", modifiers: 5)
        precondition(KeyboardAction.toggleFavorite.defaultKey == commandD && KeyboardAction.addBookmark.defaultKey == .unassigned)
        precondition(KeyboardAction.migratingFavorites(["添加书签…": commandD]) == nil)
        precondition(KeyboardAction.migratingFavorites(["收藏当前网页": bookmarkKey]) == ["添加书签…": bookmarkKey])
        let conflictingShortcuts = ["新标签页": commandD, "添加书签…": bookmarkKey]
        let migrated = KeyboardAction.migratingFavorites(conflictingShortcuts)
        precondition(migrated == conflictingShortcuts.merging(["移到收藏区": .unassigned]) { current, _ in current })
        precondition(KeyboardAction.migratingFavorites(migrated) == migrated)
        let customFavoriteKey = [KeyboardAction.toggleFavorite.id: bookmarkKey]
        precondition(KeyboardAction.toggleFavorite.id == "移到收藏区" && KeyboardAction.migratingFavorites(customFavoriteKey) == customFavoriteKey)
        let plainPaste = KeyboardAction.pastePlainText
        precondition(plainPaste.defaultKey.label == "⇧⌘V")
        precondition(KeyboardAction.preservingExistingShortcuts(["新标签页": plainPaste.defaultKey, "Retired Command": commandD]) ==
            ["新标签页": plainPaste.defaultKey, plainPaste.id: .unassigned])
        browserPrefs.browsing.shortcuts = ["新标签页": .init(key: "y", modifiers: 3)]
        let optionsRoundTrip = try JSONDecoder().decode(PreferencesData.self, from: JSONEncoder().encode(browserPrefs))
        precondition(optionsRoundTrip.browsing == browserPrefs.browsing && upgraded.browsing.engines.isEmpty)
        precondition(upgraded.resolvedResidentHeight == 40 && upgraded.resolvedResidentSpacing == 8 && upgraded.resolvedTabRowHeight == 32)
        precondition(upgraded.sidebarDensity == nil && upgraded.resolvedSidebarDensity == .custom)
        for preset in [SidebarDensity.compact, .comfortable] {
            var densityPrefs = upgraded
            densityPrefs.selectSidebarDensity(preset)
            precondition(densityPrefs.resolvedSidebarDensity == preset)
            let dimensions = [densityPrefs.resolvedResidentHeight, densityPrefs.resolvedResidentSpacing, densityPrefs.resolvedTabRowHeight, densityPrefs.resolvedTabSpacing]
            densityPrefs.sidebarDensity = nil
            precondition(densityPrefs.resolvedSidebarDensity == preset, "Legacy preset dimensions must still be recognized")
            densityPrefs.selectSidebarDensity(.custom)
            precondition([densityPrefs.resolvedResidentHeight, densityPrefs.resolvedResidentSpacing, densityPrefs.resolvedTabRowHeight, densityPrefs.resolvedTabSpacing] == dimensions, "Selecting custom must preserve current dimensions")
            densityPrefs.sidebarWidth = 300
            let restoredDensity = try JSONDecoder().decode(PreferencesData.self, from: JSONEncoder().encode(densityPrefs))
            precondition(restoredDensity.resolvedSidebarDensity == .custom, "Explicit custom must survive restart even with exact preset dimensions")
            densityPrefs.selectSidebarDensity(preset)
            precondition(densityPrefs.resolvedSidebarDensity == preset && densityPrefs.sidebarWidth == 300, "Selecting a preset must leave unrelated settings alone")
            densityPrefs.tabSpacing = 0.5
            precondition(densityPrefs.resolvedSidebarDensity == .custom, "Changed dimensions must not keep a stale preset label")
            densityPrefs.sidebarDensity = "future-density"
            let unknownDensity = try JSONDecoder().decode(PreferencesData.self, from: JSONEncoder().encode(densityPrefs))
            precondition(unknownDensity.resolvedSidebarDensity == .custom && unknownDensity.resolvedTabSpacing == 0.5 && unknownDensity.language == upgraded.language)
        }
        print("PASS: density legacy detection, explicit custom selection without size changes, restart persistence, preset switching and unknown-mode fallback")
        var refined = upgraded
        refined.tabSpacing = 0.5; refined.residentHeight = 34; refined.residentSpacing = 2; refined.tabRowHeight = 28
        refined.commandPanelStyle = .init(width: 720, height: 360, position: "trailing", background: "dark", opacity: 0.65, dimming: 0.25)
        let refinedRestored = try JSONDecoder().decode(PreferencesData.self, from: JSONEncoder().encode(refined))
        precondition(refinedRestored.resolvedTabSpacing == 0.5 && refinedRestored.resolvedTabRowHeight == 28 && refinedRestored.resolvedResidentHeight == 34)
        precondition(refinedRestored.commandPanelStyle == refined.commandPanelStyle && refinedRestored.resolvedPreviewPanelStyle == .preview)
        for position in FloatingPanelPosition.allCases {
            for viewport in [CGSize(width: 820, height: 550), CGSize(width: 1160, height: 780), CGSize(width: 290, height: 180)] {
                var panel = FloatingPanelStyle.preview; panel.position = position.rawValue
                let rect = panel.frame(in: viewport)
                precondition(rect.minX >= 0 && rect.minY >= 0 && rect.maxX <= viewport.width && rect.maxY <= viewport.height)
            }
        }
        let previewViewport = CGRect(x: 6, y: 6, width: 1148, height: 768)
        let previewFrame = FloatingPanelStyle.preview.previewFrame(in: previewViewport)
        precondition(previewFrame.size == CGSize(width: 952, height: 652))
        precondition(previewFrame.midX == previewViewport.midX && previewFrame.midY == previewViewport.midY)
        let narrowArea = CGRect(x: 6, y: 6, width: 808, height: 538)
        let narrowPreview = FloatingPanelStyle.preview.previewFrame(in: narrowArea)
        precondition(narrowPreview.size == CGSize(width: 670, height: 457))
        precondition(narrowPreview.maxX + FloatingPanelStyle.previewActionGap + FloatingPanelStyle.previewActionSize <= narrowArea.maxX)
        let legacyPreview = try JSONDecoder().decode(FloatingPanelStyle.self, from: Data(#"{"width":900,"height":640,"dimming":0.3}"#.utf8))
        precondition(legacyPreview.usesAutomaticPreviewSize && legacyPreview.safeDimming == 0.3)
        var fixedPreview = legacyPreview
        fixedPreview.automaticPreviewSize = false
        fixedPreview.position = "trailing"
        let wideArea = CGRect(x: 252, y: 6, width: 1300, height: 850)
        let fixedFrame = fixedPreview.previewFrame(in: wideArea)
        precondition(fixedFrame.size == CGSize(width: 900, height: 640))
        precondition(fixedFrame.maxX + FloatingPanelStyle.previewActionGap + FloatingPanelStyle.previewActionSize < wideArea.maxX)
        let migratedPreview = try JSONDecoder().decode(FloatingPanelStyle.self, from: JSONEncoder().encode(fixedPreview))
        precondition(!migratedPreview.usesAutomaticPreviewSize)
        var previewOptions = BrowsingOptions()
        precondition(previewOptions.previewModifier == "shift")
        previewOptions.choices["previewModifier"] = "alt"
        precondition(previewOptions.previewModifier == "alt")
        precondition(ExternalLinkRule.isMeetingLink(URL(string: "https://vc.feishu.cn/j/1234")!))
        precondition(!ExternalLinkRule.isMeetingLink(URL(string: "https://vc.feishu.cn/help")!))
        print("PASS: preview sizing, actions, shortcut preference and meeting link matching")
        let trailing = refined.resolvedCommandPanelStyle.frame(in: CGSize(width: 1160, height: 780))
        precondition(trailing.width == 720 && trailing.height == 360 && trailing.maxX == 1144)
        for position in FloatingPanelPosition.allCases {
            for viewport in [CGSize(width: 1160, height: 780), CGSize(width: 820, height: 550), CGSize(width: 290, height: 180)] {
                var style = refined.resolvedCommandPanelStyle
                style.position = position.rawValue
                let bounds = style.frame(in: viewport)
                for contentHeight in [CGFloat(363), 139, 689, 72, 363] {
                    let frame = style.commandFrame(in: viewport, contentHeight: contentHeight)
                    precondition(frame.origin == bounds.origin && frame.width == bounds.width, "Changing suggestions must keep the input row in place")
                    precondition(frame.height == min(contentHeight, bounds.height), "Only the list may grow, within the configured bounds")
                }
            }
        }
        print("PASS: command panel top edge and width stay fixed as results shrink, clear and grow in all five placements")
        let invalidPanel = FloatingPanelStyle(width: .nan, height: -5, position: "unknown", background: "unknown", colorHex: "bad", opacity: .infinity, dimming: 2)
        precondition(invalidPanel.safeWidth == 560 && invalidPanel.safeHeight == 220 && invalidPanel.safeOpacity == 0.98 && invalidPanel.safeDimming == 0.5)
        precondition(invalidPanel.safeBackground == .system && invalidPanel.safePosition == .center && invalidPanel.safeColor == "E9E3F7")
        precondition(KeyboardAction.conflict(.init(key: "c", modifiers: 5), for: "新标签页", overrides: [:]) == "复制净化链接")
        precondition(KeyboardAction.all.first { $0.title == "复制净化链接" }?.id == "复制网址", "Existing shortcut overrides migrate to the cleaning action")
        precondition(!upgraded.browsing.enabled(.floatingSidebarButton) && upgraded.sidebarButtonPosition == nil, "Legacy profiles must keep the optional floating button off")
        var floatingPrefs = upgraded
        floatingPrefs.browsing.set(.floatingSidebarButton, true)
        floatingPrefs.sidebarButtonPosition = SidebarButtonPosition(x: 0.6, y: 0.8)
        let floatingRestored = try JSONDecoder().decode(PreferencesData.self, from: JSONEncoder().encode(floatingPrefs))
        precondition(floatingRestored.browsing.enabled(.floatingSidebarButton) && floatingRestored.sidebarButtonPosition == floatingPrefs.sidebarButtonPosition)
        for fullScreen in [true, false] {
            for viewport in [CGSize(width: 820, height: 550), CGSize(width: 1160, height: 780), CGSize(width: 40, height: 40)] {
                for position in [SidebarButtonPosition(), .init(x: 1, y: 1), .init(x: -1, y: 3), .init(x: .nan, y: .infinity)] {
                    let frame = SidebarButtonGeometry.frame(in: viewport, fullScreen: fullScreen, position: position)
                    precondition(frame.minX >= 0 && frame.minY >= 0 && frame.maxX <= viewport.width && frame.maxY <= viewport.height)
                }
            }
        }
        let viewport = CGSize(width: 1160, height: 780)
        precondition(SidebarButtonGeometry.frame(in: viewport, fullScreen: true, position: nil).origin == CGPoint(x: 8, y: 8))
        precondition(SidebarButtonGeometry.frame(in: viewport, fullScreen: false, position: nil).origin == CGPoint(x: 8, y: 44))
        let snapped = SidebarButtonGeometry.position(for: CGPoint(x: 22, y: 240), in: viewport, fullScreen: false)
        precondition(snapped.x == 0 && abs(SidebarButtonGeometry.frame(in: viewport, fullScreen: false, position: snapped).minY - 240) < 0.001)
        let free = SidebarButtonGeometry.position(for: CGPoint(x: 400, y: 300), in: viewport, fullScreen: false)
        let freeFrame = SidebarButtonGeometry.frame(in: viewport, fullScreen: false, position: free)
        precondition(abs(freeFrame.minX - 400) < 0.001 && abs(freeFrame.minY - 300) < 0.001)
        precondition(WebsiteOrigin.parse("HTTPS://Example.COM:443/a?q=x#f") == "https://example.com")
        precondition(WebsiteOrigin.parse("http://localhost:8080/page") == "http://localhost:8080")
        precondition(WebsiteOrigin.parse("https://example.com:8443") != WebsiteOrigin.parse("https://example.com"))
        for invalid in ["file:///tmp/a", "https://user:pass@example.com", "example.com", "javascript:alert(1)", "https://example.com:99999"] { precondition(WebsiteOrigin.parse(invalid) == nil) }
        var websites = WebsitePreferences()
        precondition(websites.policy(.camera) == "ask" && websites.policy(.popups) == "block")
        websites.setPolicy("block", kind: .camera)
        websites.setPolicy("allow", kind: .camera, origin: "https://example.com/path")
        precondition(websites.policy(.camera, origin: "https://example.com") == "allow")
        precondition(websites.policy(.camera, origin: "https://example.com:8443") == "block")
        precondition(websites.policy(.camera, origin: "http://example.com") == "block")
        websites.setPolicy("default", kind: .camera, origin: "https://example.com")
        precondition(websites.rules.isEmpty && websites.policy(.camera, origin: "https://example.com") == "block")
        websites.setPolicy("allow", kind: .microphone)
        precondition(websites.policy(.microphone) == "ask", "Sensitive permissions cannot be globally allowed")
        precondition(websites.policy(.localNetwork) == "ask" && websites.policy(.loopbackNetwork) == "ask")
        websites.setPolicy("allow", kind: .localNetwork, origin: "https://example.com:8443")
        precondition(websites.policy(.localNetwork, origin: "https://example.com:8443") == "allow")
        precondition(websites.policy(.localNetwork, origin: "https://example.com") == "ask")
        precondition(websites.policy(.loopbackNetwork, origin: "https://example.com:8443") == "ask")
        websites.setPolicy("default", kind: .localNetwork, origin: "https://example.com:8443")
        precondition(websites.rules.isEmpty)
        websites.languages = ["en-US", "EN-us", "zh-CN", "bad header\r\nInjected", "", "ja"]
        precondition(websites.resolvedLanguages == ["en-US", "zh-CN", "ja"])
        websites.languages = ["EN-us", "ZH-hans-cn", "zh-Hant-TW", "zh-CN", "ja"]
        precondition(websites.resolvedLanguages == ["EN-us", "zh-CN", "zh-Hant-TW", "ja"])
        websites.appearance = "future-mode"; precondition(websites.resolvedAppearance == "system")
        websites.recordHistory = false; websites.resetPinnedOnStartup = true
        var multilingual = WebsitePreferences()
        multilingual.languages = ["zh-Hant-TW", "eng-US", "fra-FR", "de-DE", "ja-JP", "ko-KR", "it-IT", "es-ES", "pt-BR", "nl-NL"]
        let websiteLanguages = multilingual.resolvedLanguages
        precondition(websiteLanguages == Array(multilingual.languages.prefix(6)))
        precondition(WebsitePreferences.acceptLanguageByteCount(websiteLanguages) == 128)
        precondition(WebsitePreferences.acceptLanguageByteCount(["en-US", "en-GB", "en"]) == 26)
        let websiteRestored = try JSONDecoder().decode(WebsitePreferences.self, from: JSONEncoder().encode(websites))
        precondition(websiteRestored == websites)
        let minimalWebsites = try JSONDecoder().decode(WebsitePreferences.self, from: Data("{}".utf8))
        precondition(minimalWebsites.recordHistory && !minimalWebsites.resetPinnedOnStartup && minimalWebsites.rules.isEmpty)
        let testNow = Date(timeIntervalSince1970: 2000000000)
        precondition(BrowsingDataPeriod.hour.since(now: testNow) == testNow.addingTimeInterval(-3600))
        precondition(BrowsingDataPeriod.all.since(now: testNow) == nil)
        precondition(SettingsSearchEntry.all.contains { $0.matches("摄像头", localizedTitle: $0.title, localizedCategory: $0.category) && $0.category == "网站设置" })
        precondition(SettingsSearchEntry.all.contains { $0.matches("WEBSITE Language", localizedTitle: "Website languages", localizedCategory: "Languages") && $0.category == "语言" })
        precondition(!SettingsSearchEntry.all.contains { $0.matches("   ", localizedTitle: $0.title, localizedCategory: $0.category) })
        let panelCategories = Set(["输入弹层", "链接预览"])
        let panelAppearance = SettingsSearchEntry.all.filter {
            $0.matches("opacity", localizedTitle: $0.title, localizedCategory: $0.category) && panelCategories.contains($0.category)
        }
        precondition(Set(panelAppearance.map(\.category)) == panelCategories)
        precondition(panelAppearance.allSatisfy { $0.targetID == "浮层外观" })
        precondition(SettingsSearchEntry.all.first { $0.title == "界面语言" }?.category == "语言")
        print("PASS: exact-origin permission isolation/default reset, safe language validation, old/partial preference migration and persistence")
        print("PASS: data clearing time ranges and bilingual global settings search")
        print("PASS: optional sidebar button legacy default, persistence, free movement, left snap, fullscreen inset and resize bounds")
        print("PASS: resident density defaults and saved overrides, fractional zero-gap settings, panel persistence, five positions, viewport bounds and invalid-value fallback")
        print("PASS: browser options legacy compatibility, local sources, custom engine escaping/defaults and shortcut conflicts")
        print("PASS: responsive 3/4-column bounds, grid row insertion, negative coordinates and distinct resident identities")
        print("PASS: legacy shortcut/tab icon compatibility")
        print("PASS: split identity, move, collapse, restore, URL/search normalization")
        print("PASS: four edges, center cancellation, hysteresis, minimum sizes, negative screen coordinates")
        print("PASS: icon default, old-profile compatibility, selected-icon round trip, unknown-icon fallback")
        print("PASS: background/spacing/close-button persistence and old-tab metadata compatibility")
    }
    private static func checkChromiumProfiles(oldProfile: URL, newProfile: URL) throws {
        let files = FileManager.default
        let legacyDirectory = oldProfile.appendingPathComponent("Chromium", isDirectory: true)
        try files.createDirectory(at: legacyDirectory, withIntermediateDirectories: false)
        let legacy = try LocalFiles.chromiumProfile(in: oldProfile, bundleIdentifier: "app.pace.browser")
        precondition(legacy.directory == legacyDirectory && legacy.keychainAccount == nil,
                     "Existing Chromium data must keep its original keychain entry")

        let fresh = try LocalFiles.chromiumProfile(in: newProfile, bundleIdentifier: "app.pace.browser")
        let dedicatedDirectory = newProfile.appendingPathComponent("Chromium-Suye", isDirectory: true)
        precondition(fresh.directory == dedicatedDirectory && fresh.keychainAccount == "Suye",
                     "Fresh installations must use Suye's own keychain entry")
        let qa = try LocalFiles.chromiumProfile(in: newProfile, bundleIdentifier: "app.suye.browser.bookmarks.qa")
        precondition(qa.directory == dedicatedDirectory && qa.keychainAccount == "app.suye.browser.bookmarks.qa",
                     "A QA app must not create the production keychain entry")

        let sharedDirectory = newProfile.appendingPathComponent("Chromium", isDirectory: true)
        try files.createDirectory(at: sharedDirectory, withIntermediateDirectories: false)
        let renamedLegacy = try LocalFiles.chromiumProfile(in: newProfile, bundleIdentifier: "app.pace.browser")
        precondition(renamedLegacy.directory == sharedDirectory && renamedLegacy.keychainAccount == nil,
                     "Pre-upgrade Chromium data under the Suye name must also keep its original key")
        try files.createDirectory(at: dedicatedDirectory, withIntermediateDirectories: false)
        let reopened = try LocalFiles.chromiumProfile(in: newProfile, bundleIdentifier: "app.pace.browser")
        precondition(reopened.directory == fresh.directory && reopened.keychainAccount == fresh.keychainAccount,
                     "A later legacy directory must not change the key for dedicated data")
        print("PASS: fresh, legacy and QA Chromium profile keychain selection")
    }
}

private func checkSettingsBackup(in directory: URL) throws {
    let origin = "https://settings.example"
    var source = PreferencesData()
    precondition(!source.askDownload)
    var legacyPreferences = try JSONSerialization.jsonObject(with: JSONEncoder().encode(source)) as! [String: Any]
    legacyPreferences["askDownload"] = true
    let migrated = try JSONDecoder().decode(PreferencesData.self, from: JSONSerialization.data(withJSONObject: legacyPreferences))
    precondition(!migrated.askDownload)
    source.onboardingCompleted = true
    source.language = "en"
    source.theme = "dark"
    source.zoom = 125
    source.downloadDirectory = directory.path
    source.askDownload = true
    source.browsing.recentSearches = ["source search history"]
    let engine = SearchProvider(name: "Example", keyword: "ex", template: origin + "/search?q=%s")
    source.browsing.engines = [engine]
    source.searchEngine = engine.id.uuidString
    source.browsing.shortcuts = ["新标签页": BrowserShortcutKey(key: "t", modifiers: 3)]
    source.websites.setPolicy("allow", kind: .notifications, origin: origin)
    source.websites.blockThirdPartyCookies = true
    source.websites.languages = ["en-US", "zh-CN"]
    source.siteAppearances = [origin: SiteAppearance(palette: .paper, hiddenSelectors: ["#banner"])]
    let sourceExtension = ImportedExtension(id: "one", name: "Source", version: "1", folder: "local-folder", enabled: false, pinnedToAddressBar: true)
    let absentExtension = ImportedExtension(id: "absent", name: "Absent", version: "2")
    let updates = SoftwareUpdateSettings(automaticallyChecks: false, automaticallyInstalls: true)
    let backup = SettingsBackup(preferences: source, installedExtensions: [sourceExtension, absentExtension], softwareUpdates: updates)
    let url = directory.appendingPathComponent("Settings.json")
    try backup.write(to: url)
    let file = try String(contentsOf: url, encoding: .utf8)
    precondition(!file.contains("source search history") && !file.contains("onboardingCompleted") && !file.contains("local-folder"))
    let decoded = try SettingsBackup.read(from: url)
    let installed = ImportedExtension(id: "one", name: "Installed", version: "3", folder: "other-folder")
    let unrelated = ImportedExtension(id: "local", name: "Local Only", version: "1")
    var current = PreferencesData()
    current.onboardingCompleted = false
    current.browsing.recentSearches = ["local search history"]
    let restored = decoded.restoredPreferences(over: current, installedExtensions: [installed, unrelated])
    precondition(restored.theme == "dark" && restored.language == "en" && restored.zoom == 125)
    precondition(restored.downloadDirectory == directory.path && restored.askDownload)
    precondition(restored.browsing.engines == [engine] && restored.searchEngine == engine.id.uuidString)
    precondition(restored.browsing.shortcuts == source.browsing.shortcuts)
    let legacyFile = file.replacingOccurrences(of: "\"shortcuts\" : {", with: """
    "shortcuts" : {
      "Retired Command" : { "key" : "t", "modifiers" : 3 },
    """)
    precondition(legacyFile != file)
    let legacy = try SettingsBackup.decode(Data(legacyFile.utf8))
    precondition(legacy.preferences.browsing.shortcuts == source.browsing.shortcuts)
    precondition(restored.browsing.recentSearches == ["local search history"] && restored.onboardingCompleted == false)
    precondition(restored.websites.policy(.notifications, origin: origin) == "allow" && restored.websites.blockThirdPartyCookies == true)
    precondition(restored.websites.languages == ["en-US", "zh-CN"] && restored.siteAppearances == source.siteAppearances)
    precondition(decoded.softwareUpdates == updates)
    let records = ExtensionSettings.applying(restored.extensionSettings, to: [installed, unrelated])
    precondition(restored.extensionSettings?[absentExtension.id] == nil && records[1] == unrelated)
    precondition(records[0].enabled == false && records[0].pinnedToAddressBar == true && records[0].folder == installed.folder)

    let version = file.replacingOccurrences(of: "\"version\" : 1", with: "\"version\" : 9")
    do {
        _ = try SettingsBackup.decode(Data(version.utf8))
        preconditionFailure("Future backups must report an unsupported version")
    } catch SettingsBackup.Failure.unsupportedVersion {}
    let invalid = file.replacingOccurrences(of: origin + "\"", with: origin + "/path\"")
    for contents in ["{}", invalid, String(file.dropLast(5))] {
        do {
            _ = try SettingsBackup.decode(Data(contents.utf8))
            preconditionFailure("Invalid backups must be rejected before applying settings")
        } catch SettingsBackup.Failure.invalid {}
    }
    source.downloadDirectory = directory.appendingPathComponent("missing-folder").path
    source.websites.blockThirdPartyCookies = nil
    current.websites.blockThirdPartyCookies = true
    let missingFolder = SettingsBackup(preferences: source, installedExtensions: [], softwareUpdates: updates)
    let defaultSettings = missingFolder.restoredPreferences(over: current, installedExtensions: [])
    precondition(defaultSettings.downloadDirectory == current.downloadDirectory && defaultSettings.websites.blockThirdPartyCookies == nil)
    print("PASS: settings backup round trip, validation, extension matching and local data preservation")
}

private func checkSiteTools() throws {
    let repo = GitHubRepository(" https://github.com/Example/Some.Repo/ ")!
    precondition(repo.path == "example/some.repo")
    precondition(repo.request.url?.absoluteString == "https://api.github.com/repos/example/some.repo/pulls?state=open&sort=updated&direction=desc&per_page=20")
    precondition(repo.request.value(forHTTPHeaderField: "Authorization") == nil)
    precondition(GitHubRepository("https://github.com.evil.test/example/repo") == nil)
    precondition(GitHubRepository("https://github.com/example/repo?token=sample") == nil)
    precondition(GitHubRepository("example/../private") == nil && GitHubRepository("example/%2E%2E") == nil)
    precondition(repo.pullURL(42) == "https://github.com/example/some.repo/pull/42")
    let now = Date(timeIntervalSince1970: 200)
    let success = HTTPURLResponse(url: repo.request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
    let rateLimit = HTTPURLResponse(url: repo.request.url!, statusCode: 403, httpVersion: nil, headerFields: ["X-RateLimit-Remaining": "0", "X-RateLimit-Reset": "900"])!
    var content = LiveFolderContent()
    content.accept(Data(#"[{"number":42,"title":"Some change"},{"number":42,"title":"Duplicate"}]"#.utf8), response: success, now: now)
    precondition(content.pulls.map(\.number) == [42] && content.status.isEmpty)
    content.accept(Data(), response: rateLimit, now: now)
    precondition(content.pulls.map(\.number) == [42] && content.retryAfter == Date(timeIntervalSince1970: 900))
    content.accept(Data("[]".utf8), response: success, now: now)
    precondition(content.pulls.isEmpty)
    let teamSearch = GitHubPullSearch(mode: .teamReview, repository: "Example/Some.Repo", team: "example/reviewers")!
    let request = teamSearch.request(login: "some-user", token: "fixture")!
    let terms = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first?.value
    precondition(terms == "is:pr is:open team-review-requested:example/reviewers repo:example/some.repo")
    precondition(teamSearch.request(login: "user repo:injected", token: "fixture") == nil)
    precondition(GitHubPullSearch(mode: .teamReview, repository: "", team: "example/team repo:extra") == nil)
    let searches = Data(#"{"items":[{"number":2,"title":"first","html_url":"https://github.com/example/repo/pull/2"},{"number":2,"title":"other repo","html_url":"https://github.com/example/other/pull/2"},{"number":3,"title":"external","html_url":"https://invalid.test/example/repo/pull/3"}]}"#.utf8)
    content.accept(searches, response: success, now: now, search: true)
    precondition(content.pulls.count == 2 && content.pulls.last?.address == "https://github.com/example/other/pull/2")
    let plainFolder = try JSONDecoder().decode(FavoriteFolder.self, from: Data(#"{"id":"D604B9FC-0D24-4C63-819F-4D45E18ED442","title":"Old folder","collapsed":true}"#.utf8))
    precondition(plainFolder.githubRepository == nil && plainFolder.collapsed)
    let origin = WebsiteOrigin.parse("https://example.test:443/page")!
    var preferences = PreferencesData()
    let hidden = ["#widget", "body:nth-of-type(1) > div:nth-of-type(3)", "#header > span:nth-of-type(2)"]
    preferences.siteAppearances = [origin: SiteAppearance(palette: .mist, hiddenSelectors: hidden)]
    let saved = try JSONEncoder().encode(preferences)
    let reloaded = try JSONDecoder().decode(PreferencesData.self, from: saved)
    precondition(reloaded.siteAppearances?[origin] == preferences.siteAppearances?[origin])
    precondition(reloaded.siteAppearances?["http://example.test"] == nil)
    let unsafe = "#thing { background: url(https://example.net/) }"
    precondition(hidden.allSatisfy(SiteAppearance.isSafeSelector) && !SiteAppearance.isSafeSelector(unsafe))
    precondition(!SiteAppearance.isSafeSelector("#thing, body") && !SiteAppearance.isSafeSelector("#thing\n"))
    precondition(!SiteAppearance(hiddenSelectors: [unsafe]).css.contains("example.net"))
    precondition(SiteAppearance().isEmpty && SiteAppearance().css.isEmpty)
    let legacy = try JSONDecoder().decode(SiteAppearance.self, from: Data(#"{"palette":"mist","hiddenSelectors":[]}"#.utf8))
    precondition(legacy.font == nil && legacy.css.contains("#eaf3ee"))
    var styled = SiteAppearance(palette: .mist, backgroundHex: "102030", linkHex: "1234ab", font: .serif, fontPercent: 115)
    precondition(styled.hasValidCustomStyle && styled.css.contains("#102030") && styled.css.contains("#1234ab"))
    precondition(styled.css.contains("Georgia") && styled.css.contains("115%"))
    styled.backgroundHex = "url(https://invalid.test)"
    precondition(!styled.hasValidCustomStyle && !styled.css.contains("invalid.test"))
    let custom = SiteAppearance(stylesheet: "@media (min-width: 800px) { main { max-width: 65rem; } }")
    precondition(custom.hasValidCustomStyle && !custom.isEmpty && custom.css.contains("65rem"))
    for invalid in ["@IMPORT 'https://example.test/';", "a { background: u/**/rl(/path); }", "a { background: image-set('/tracking'); }", "a { background: u\\72 l('/path'); }"] {
        let unsafeStyle = SiteAppearance(stylesheet: invalid)
        precondition(!unsafeStyle.hasValidCustomStyle && unsafeStyle.css.isEmpty)
    }
    print("PASS: GitHub repository scope, rate-limit preservation, site origin, selector validation and persistence")
}
