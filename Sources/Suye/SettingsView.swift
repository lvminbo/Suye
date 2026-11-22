import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var store: BrowserStore
    @EnvironmentObject var preferences: Preferences
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    private var palette: SettingsPalette { SettingsPalette(dark: scheme == .dark, increasedContrast: contrast == .increased) }
    @State private var selection = "通用"
    @State private var query = ""
    @State private var focusID: String?
    @State private var tabInputExpanded = false
    @State private var tabAdvanced = false
    @State private var searchSection = "搜索引擎"
    @State private var importing = false
    @State private var clearing = false
    init(store: BrowserStore, initialSection: String = "通用") {
        self.store = store
        _selection = State(initialValue: initialSection)
    }
    var body: some View {
        HStack(spacing: 0) {
            ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 2) {
                TextField(tr("搜索设置"), text: $query).textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("settings-search").padding(.bottom, 8)
                ForEach(SettingsCategory.all) { section in
                    SettingsNavigationRow(category: section, selected: selection == section.title) { query = ""; focusID = nil; selection = section.title }
                }
            }.padding(10).padding(.top, 8)
            }.frame(width: 216)
                .background(palette.sidebar)
            palette.separator.frame(width: 1).accessibilityHidden(true)
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(tr(query.isEmpty ? selection : "搜索设置")).id("settings-top").font(.system(size: 22, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                        .padding(.bottom, 16)
                    if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        settingsContent.id(preferences.values.language)
                    } else {
                        searchResults
                    }
                }.frame(maxWidth: 720, alignment: .leading)
                    .padding(24).frame(maxWidth: .infinity, alignment: .topLeading)
            }.background(palette.canvas)
                .onChange(of: selection) { old, _ in if old == "标签" { tabAdvanced = false; tabInputExpanded = false }; DispatchQueue.main.async { proxy.scrollTo(focusID ?? "settings-top", anchor: .top) } }
                .onChange(of: focusID) { _, _ in DispatchQueue.main.async { proxy.scrollTo(focusID ?? "settings-top", anchor: .top) } }
                .onChange(of: query) { _, _ in if !query.isEmpty { proxy.scrollTo("settings-top", anchor: .top) } }
            }
        }.frame(minWidth: 760, minHeight: 540)
        // Native pickers also use secondary foreground styles for their bezel.
        // Keep description colors on Text so a light control cannot inherit a dark fill.
        .foregroundStyle(palette.text)
        .buttonStyle(SettingsActionButtonStyle())
        .tint(palette.accent)
        .sheet(isPresented: $importing) { BrowserImportPanel(store: store) }
        .sheet(isPresented: $clearing) { ClearDataPanel(store: store) }
    }
    @ViewBuilder private var settingsContent: some View {
        switch selection {
        case "通用":
            SettingsSectionHeading(title: "语言与启动", symbol: "globe")
            row("界面语言", "用于菜单、设置和提示，不翻译网页内容。") { Picker("", selection: $preferences.values.language) { Text("简体中文").tag("zh-Hans"); Text("English").tag("en") }.labelsHidden().frame(width: 165) }
            row("启动时") { Picker("", selection: $preferences.values.restoreSession) { Text(tr("继续上次的网页和布局")).tag(true); Text(tr("打开地址输入框")).tag(false) }.labelsHidden().frame(width: 200) }
            SettingsSectionHeading(title: "资料与系统", symbol: "externaldrive")
            row("默认浏览器", "通过 macOS 系统设置确认。") { Button(tr("打开系统设置…")) { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension")!) } }
            row("浏览器资料", "从其他浏览器直接导入，或选择导出文件。") { Button(tr("导入…")) { importing = true } }
            note("界面语言立即生效；Chromium 内置提示的语言在重启后生效。")
        case "外观":
            SidebarAppearanceControls(appearance: Binding(get: { preferences.values.resolvedSidebarAppearance }, set: { preferences.values.sidebarAppearance = $0 }))
            windowBorderSettings
            SettingsSectionHeading(title: "应用图标", symbol: "app.fill")
            appIconPicker
            SettingsSectionHeading(title: "网站外观", symbol: "globe", detail: "向支持的网站提供明暗偏好，不强制改写网页颜色。与浏览器界面主题分别设置。")
            row("网站配色") {
                Picker(tr("网站配色"), selection: Binding(get: { preferences.values.websites.resolvedAppearance }, set: { preferences.values.websites.appearance = $0 })) {
                    Text(tr("跟随系统")).tag("system"); Text(tr("浅色")).tag("light"); Text(tr("深色")).tag("dark")
                }.labelsHidden().frame(width: 165)
            }
            row("默认网页缩放") { Picker("", selection: $preferences.values.zoom) { ForEach([80,90,100,110,125,150], id: \.self) { Text("\($0)%").tag($0) } }.labelsHidden().frame(width: 165) }
        case "标签":
            TabSettings(preferences: preferences, inputAppearanceExpanded: $tabInputExpanded, advanced: $tabAdvanced)
        case "链接预览":
            LinkPreviewSettings(preferences: preferences)
        case "搜索":
            SettingsSubnavigation(selection: $searchSection, items: [("搜索引擎", "magnifyingglass"), ("搜索来源", "line.3.horizontal.decrease.circle"), ("地址显示", "link")])
            searchSettings
        case "扩展": ExtensionsSettings(store: store)
        case "网站设置":
            WebsiteSettings(store: store, preferences: preferences)
        case "语言":
            WebsiteLanguageSettings(preferences: preferences)
        case "隐私与安全":
            row("记录访问历史", "关闭后不再添加访问记录；已有历史保留。会话恢复与 Cookie 仍独立保存。") {
                Toggle("", isOn: Binding(get: { preferences.values.websites.recordHistory }, set: { preferences.values.websites.recordHistory = $0 }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small).accessibilityLabel(tr("记录访问历史"))
            }
            row("资料存储", "浏览资料仅保存在本机。") { Button(tr("在访达中显示")) { NSWorkspace.shared.activateFileViewerSelecting([LocalFiles.directory]) } }
            row("清除浏览数据", "选择时间范围及历史、Cookie、网站存储或网络缓存。") { Button(tr("清除…")) { clearing = true } }
            note("首版无需 Suye 账号，不提供云同步。")
        case "下载":
            row("保存位置") { Button(URL(fileURLWithPath: preferences.values.downloadDirectory).lastPathComponent + "…") { chooseDownloadDirectory() }.help(preferences.values.downloadDirectory) }
            row("每次下载前询问保存位置") { Toggle("", isOn: $preferences.values.askDownload).labelsHidden().toggleStyle(.switch).controlSize(.small) }
        case "快捷键":
            ShortcutSettings(preferences: preferences)
            note("点击快捷键后按下新组合。冲突的组合不会保存；Escape 取消。Command + 1…8 选择标签，Command + 9 选择最后一个标签。")
        default:
            Text(tr("Suye")).font(.system(size: 42, weight: .light)).foregroundStyle(SettingsCategory.accent).padding(.bottom, 8)
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.2"
            let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
            Text("\(version) Alpha\(build.map { " (\($0))" } ?? "") · macOS Apple Silicon")
                .settingsSecondaryText().font(.system(size: 12)).padding(.bottom, 25)
            row("内核") { Text("Chromium " + PBEngine.version()).font(.system(size: 12)) }
            row("资料存储") { Text(tr("仅本地")).font(.system(size: 12)) }
            row("开源许可") { Button(tr("查看许可…")) { if let url = Bundle.main.url(forResource: "CEF-LICENSE", withExtension: "txt") { NSWorkspace.shared.open(url) } } }
            note("此版本用于早期试用，暂需手动更新。")
        }
    }
    private var windowBorderSettings: some View {
        let border = preferences.values.windowBorder
        let themeColor = NSColor(suyeHex: preferences.values.resolvedSidebarAppearance.colorHex) ?? .systemGray
        let customColor = border.colorHex.flatMap(NSColor.init(suyeHex:))
        return Group {
            SettingsSectionHeading(title: "窗口边框", symbol: "macwindow")
            row("显示窗口边框") {
                Toggle(tr("显示窗口边框"), isOn: $preferences.values.windowBorder.isVisible)
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            row("边框宽度") {
                HStack {
                    Slider(value: Binding(get: { preferences.values.windowBorder.resolvedWidth }, set: { preferences.values.windowBorder.width = $0 }),
                           in: WindowBorderAppearance.widthRange, step: 1) { Text(tr("边框宽度")) }
                        .labelsHidden().frame(width: 120)
                    Text("\(Int(border.resolvedWidth.rounded())) pt").font(.system(size: 12).monospacedDigit())
                        .settingsSecondaryText().frame(width: 40, alignment: .trailing)
                }.disabled(!border.isVisible)
            }
            row("边框颜色") {
                HStack {
                    Picker(tr("边框颜色"), selection: Binding(get: { customColor != nil }, set: {
                        preferences.values.windowBorder.colorHex = $0 ? themeColor.suyeHex : nil
                    })) {
                        Text(tr("跟随侧栏主题")).tag(false)
                        Text(tr("自定义")).tag(true)
                    }.labelsHidden().frame(width: 145)
                    if customColor != nil {
                        ColorPicker(tr("自定义颜色"), selection: Binding(get: {
                            Color(nsColor: preferences.values.windowBorder.colorHex.flatMap(NSColor.init(suyeHex:)) ?? themeColor)
                        }, set: {
                            preferences.values.windowBorder.colorHex = NSColor($0).suyeHex
                        }), supportsOpacity: false).labelsHidden()
                    }
                }.disabled(!border.isVisible)
            }
            row("顶部全宽拖动区", "收起侧栏或隐藏边框时也可使用。") {
                Toggle(tr("顶部全宽拖动区"), isOn: $preferences.values.enablesFullWidthWindowDrag)
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
        }
    }
    private var searchResults: some View {
        let results = SettingsSearchEntry.all.filter { $0.matches(query, localizedTitle: tr($0.title), localizedCategory: tr($0.category)) }
        return VStack(alignment: .leading, spacing: 0) {
            if results.isEmpty { Text(tr("没有找到设置")).font(.system(size: 13)).settingsSecondaryText() }
            ForEach(results) { entry in
                Button {
                    if let section = entry.searchSection { searchSection = section }
                    if entry.title == "新标签与地址输入" { tabInputExpanded = true }
                    if entry.title == "高级设置" || entry.advancedTabSettings { tabAdvanced = true }
                    query = ""; selection = entry.category; focusID = entry.title
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(tr(entry.title)).font(.system(size: 14))
                            Text(tr(entry.category)).font(.system(size: 12)).settingsSecondaryText()
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 11)).settingsSecondaryText()
                    }.padding(.vertical, 12).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(tr(entry.category) + ": " + tr(entry.title))
                SettingsDivider()
            }
        }
    }
    @ViewBuilder private var searchSettings: some View {
        switch searchSection {
        case "搜索引擎":
            SettingsSectionHeading(title: "搜索服务与关键词", symbol: "magnifyingglass")
            row("默认搜索引擎") { Picker("", selection: $preferences.values.searchEngine) { ForEach(["Google", "Bing", "百度", "DuckDuckGo"], id: \.self) { Text($0).tag($0) }; ForEach(preferences.values.browsing.engines) { Text($0.name).tag($0.id.uuidString) } }.labelsHidden().frame(width: 165) }
            SearchProvidersSettings(preferences: preferences)
            note("仅在确认搜索后向所选搜索引擎发送查询；不发送在线输入建议。")
        case "搜索来源":
            SettingsSectionHeading(title: "地址框里的建议", symbol: "line.3.horizontal.decrease.circle", detail: "只显示你需要的来源，所有建议先在本机匹配。")
            option(.suggestTabs, "地址栏搜索已打开的标签")
            option(.suggestBookmarks, "地址栏搜索书签")
            option(.suggestHistory, "地址栏搜索历史记录")
            option(.suggestClipboard, "剪贴板网址建议", "仅在打开地址框时读取剪贴板中的 HTTP／HTTPS 网址，不向网站发送。")
            option(.suggestRecentSearches, "最近搜索建议")
            row("清除最近搜索") { Button(tr("清除最近搜索")) { preferences.values.browsing.recentSearches = nil } }
        default:
            SettingsSectionHeading(title: "地址与输入", symbol: "link")
            option(.fullAddress, "展示完整链接", "地址栏显示协议、路径及参数；长链接自动换行。")
            option(.rememberDraft, "保留未提交的地址输入")
            row("新标签与地址输入", "调整输入弹层的大小、位置、背景与透明度。") { Button(tr("前往标签设置…")) { tabInputExpanded = true; selection = "标签" } }
        }
    }
    private func option(_ flag: BrowsingFlag, _ title: String, _ description: String = "") -> some View {
        row(title, description) { Toggle("", isOn: Binding(get: { preferences.values.browsing.enabled(flag) }, set: { preferences.values.browsing.set(flag, $0) })).labelsHidden().toggleStyle(.switch).controlSize(.small).accessibilityLabel(tr(title)) }
    }
    private var appIconPicker: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(tr("应用图标")).font(.system(size: 13))
                    Text(tr("立即更新程序坞图标，并记住你的选择。"))
                        .font(.system(size: 12)).settingsSecondaryText()
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                HStack(spacing: 10) {
                    ForEach(BrowserAppIcon.allCases) { icon in
                        let selected = preferences.selectedAppIcon == icon
                        Button { preferences.selectedAppIcon = icon } label: {
                            VStack(spacing: 5) {
                                if let image = ApplicationIcon.image(for: icon) {
                                    Image(nsImage: image).resizable().interpolation(.high).frame(width: 56, height: 56)
                                }
                                Text(tr(icon.titleKey)).font(.system(size: 11))
                            }
                            .padding(8).frame(minWidth: 88)
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? SettingsCategory.accent : .primary.opacity(0.12), lineWidth: selected ? 1.5 : 1))
                            .contentShape(RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(tr(icon.titleKey))
                        .accessibilityValue(tr(selected ? "已选择" : "未选择"))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("app-icon-" + icon.rawValue)
                    }
                }
            }.padding(.vertical, 12)
            SettingsDivider()
        }
    }
    private func row<Content: View>(_ title: String, _ description: String = "", @ViewBuilder content: @escaping () -> Content) -> some View {
        SettingsControlRow(title: title, detail: description, content: content)
    }
    private func note(_ text: String) -> some View { Text(tr(text)).font(.system(size: 12)).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 12) }
    private func chooseDownloadDirectory() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url { preferences.values.downloadDirectory = url.path }
    }
}
struct ImportPanel: View {
    @ObservedObject var store: BrowserStore
    @Environment(\.dismiss) private var dismiss
    @State private var kind = "bookmarks"
    @State private var records: [[String: Any]] = []
    @State private var path = ""
    @State private var busy = false
    @State private var error = ""
    @State private var result: Int?
    @State private var request = ImportRequestState()
    @State private var previewKind: String?
    @State private var arcCounts: [ArcSidebarRole: Int] = [:]
    @State private var restoreArcSidebar = true
    private var arcLinks: [ArcSidebarLink] { BrowserImportReader.arcSidebarLinks(records) }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(tr(result == nil ? "导入浏览器资料" : "导入完成")).font(.title2)
            if let result {
                Text(tr("已添加资料数量") + ": \(result)").font(.body)
                if !arcCounts.isEmpty { sidebarCounts(arcCounts) }
                if !error.isEmpty { Text(tr("部分资料未导入，请重试。") + " " + error).font(.caption).foregroundStyle(.red); Button(tr("重试")) { self.result = nil; commit() }.disabled(busy) }
            }
            else {
                Text(tr("选择你从其他浏览器导出的文件，原文件不会被修改。")) .font(.system(size: 12)).settingsSecondaryText()
                Picker(tr("资料类型"), selection: $kind) { Text(tr("书签")).tag("bookmarks"); Text(tr("访问历史记录")).tag("history") }.pickerStyle(.segmented).disabled(busy).onChange(of: kind) { _, _ in request.invalidate(); previewKind = nil; records = []; path = ""; error = "" }
                Text(tr(kind == "bookmarks" ? "支持书签 HTML、Chromium JSON、Safari Bookmarks.plist 和 Firefox／Zen places.sqlite。" : "支持 Chromium History、Firefox／Zen places.sqlite 和 Safari History.db。")) .font(.system(size: 12)).settingsSecondaryText()
                if kind == "bookmarks" {
                    Text(tr("支持 Arc Data Export.md 和 StorableSidebar.json。Arc 目录会保存到书签。"))
                        .font(.system(size: 12)).settingsSecondaryText()
                }
                HStack { Button(tr("选择文件…")) { chooseFile() }.disabled(busy); Text(path.isEmpty ? tr("尚未选择文件") : URL(fileURLWithPath: path).lastPathComponent).font(.system(size: 12)).lineLimit(1) }
                if busy { ProgressView().controlSize(.small) }
                if !records.isEmpty { Text(tr("可导入记录数") + ": \(records.count)").font(.system(size: 12)) }
                if !arcLinks.isEmpty {
                    Toggle(tr("同时恢复 Arc 侧栏标签"), isOn: $restoreArcSidebar).disabled(busy)
                    sidebarCounts(Dictionary(grouping: arcLinks, by: \.role).mapValues(\.count))
                }
                if !error.isEmpty { Text(error).font(.system(size: 12)).foregroundStyle(.red).textSelection(.enabled) }
            }
            HStack { Spacer(); Button(tr(result == nil ? "取消" : "完成")) { dismiss() }; if result == nil { Button(tr("确认导入")) { commit() }.buttonStyle(.borderedProminent).disabled(records.isEmpty || busy) } }
        }.padding(26).frame(width: 490).onDisappear { request.invalidate() }
    }
    @ViewBuilder private func sidebarCounts(_ counts: [ArcSidebarRole: Int]) -> some View {
        ForEach(ArcSidebarRole.allCases, id: \.self) { role in
            if let count = counts[role] { Text(tr(role.label) + " · \(count)").font(.system(size: 12)).settingsSecondaryText() }
        }
    }
    private func chooseFile() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = false; panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        path = url.path; error = ""; busy = true; records = []
        let type = kind, token = request.begin(kind: kind)
        previewKind = nil
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let rows = try BrowserImportReader.records(at: url, kind: type == "bookmarks" ? .bookmarks : .history)
                DispatchQueue.main.async {
                    guard request.accepts(token, kind: kind), type == kind else { return }
                    records = rows; previewKind = type; busy = false
                }
            } catch { DispatchQueue.main.async {
                guard request.accepts(token, kind: kind), type == kind else { return }
                self.error = tr(error.localizedDescription); busy = false
            } }
        }
    }
    private func commit() {
        guard !busy, previewKind == kind, request.token != nil else { return }
        let bookmarks = kind == "bookmarks" ? BrowserImportReader.bookmarks(records) : []
        let history = kind == "history" ? BrowserImportReader.history(records) : []
        let sidebar = restoreArcSidebar ? arcLinks : []
        busy = true
        store.importLibraryToChromium(bookmarks: bookmarks, history: history) { added in
            busy = false
            guard let added else { error = store.bookmarkService.error ?? tr("无法保存本地资料"); return }
            arcCounts = [:]
            if let restored = store.importArcSidebar(sidebar) { arcCounts = restored; error = store.bookmarkService.error ?? "" }
            else { error = tr("无法保存本地资料") }
            result = added.total + arcCounts.values.reduce(0, +)
        }
    }
}
struct ClearDataPanel: View {
    @ObservedObject var store: BrowserStore
    @Environment(\.dismiss) private var dismiss
    @State private var period = BrowsingDataPeriod.all
    @State private var history = true
    @State private var cookies = false
    @State private var storage = false
    @State private var cache = true
    @State private var busy = false
    @State private var done = false
    @State private var failure: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(tr("清除浏览数据")).font(.title2)
            if done { Text(tr("已清除所选数据")) }
            else {
                Picker(tr("时间范围"), selection: $period) {
                    ForEach(BrowsingDataPeriod.allCases) { Text(tr($0.title)).tag($0) }
                }
                Text(tr("此操作无法撤销，现有标签会保留。打开的网页可能重新写入网站数据。"))
                    .font(.system(size: 12)).settingsSecondaryText().fixedSize(horizontal: false, vertical: true)
                Toggle(tr("访问历史记录"), isOn: $history)
                Toggle("Cookie", isOn: $cookies)
                Toggle(tr("网站存储与离线数据"), isOn: $storage)
                Toggle(tr("缓存的图片和文件"), isOn: $cache)
                if history { Text(tr("同时移除全部误关恢复记录、清理恢复批次与最近搜索。")) .font(.caption).settingsSecondaryText().fixedSize(horizontal: false, vertical: true) }
                if storage { Text(tr("包含本地存储、IndexedDB、离线缓存、文件系统与 Service Worker；按浏览器记录的修改时间处理，可能清除此来源较早保存的数据。")) .font(.caption).settingsSecondaryText().fixedSize(horizontal: false, vertical: true) }
            }
            if let failure { Text(failure).font(.caption).foregroundStyle(.red).textSelection(.enabled) }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button(tr(done ? "完成" : "取消")) { dismiss() }.disabled(busy)
                if !done { Button(tr("确认清除")) { clear() }.buttonStyle(.borderedProminent).disabled(busy || (!history && !cookies && !storage && !cache)) }
            }
        }.padding(26).frame(width: 480).disabled(busy)
            .interactiveDismissDisabled(busy)
    }
    private func clear() {
        let since = period.since()
        var types: [String] = []
        if cookies { types.append("cookies") }
        if cache { types.append("cache") }
        if history { types.append("history") }
        if storage { types += ["localStorage", "indexedDB", "fileSystems", "serviceWorkers", "cacheStorage"] }
        busy = true; failure = nil
        Task { @MainActor in
            do {
                _ = try await store.bookmarkService.call(["op": "clearBrowsingData", "since": (since?.timeIntervalSince1970 ?? 0) * 1000, "types": types])
                if history && !store.clearHistory(since: since) { failure = tr("部分清理未完成，本地历史保存失败。") }
                else { done = true }
            } catch { failure = tr("清理未完成，请重试") + ": " + error.localizedDescription }
            busy = false
        }
    }
}
