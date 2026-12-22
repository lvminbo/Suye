import SwiftUI
import UniformTypeIdentifiers

enum DefaultBrowser {
    private static let addresses = ["https", "http"].map { URL(string: "\($0)://example.com")! }
    private static let app = Bundle.main.bundleURL.resolvingSymlinksInPath()
    static var isSuye: Bool {
        addresses.allSatisfy { NSWorkspace.shared.urlForApplication(toOpen: $0)?.resolvingSymlinksInPath() == app }
    }
    static func setSuye() async throws {
        for address in addresses where NSWorkspace.shared.urlForApplication(toOpen: address)?.resolvingSymlinksInPath() != app {
            if let scheme = address.scheme { try await NSWorkspace.shared.setDefaultApplication(at: app, toOpenURLsWithScheme: scheme) }
        }
    }
}

struct SettingsView: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var updates: ApplicationUpdates
    @ObservedObject var bookmarkCloudSync: BookmarkCloudSync
    @ObservedObject var tabCloudSync: TabCloudSync
    @EnvironmentObject var preferences: Preferences
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    private var palette: SettingsPalette { SettingsPalette(dark: scheme == .dark, increasedContrast: contrast == .increased) }
    @State private var selection = "通用"
    @State private var query = ""
    @State private var focusID: String?
    @State private var tabAdvanced = false
    @State private var searchSection = "搜索引擎"
    @State private var importing = false
    @State private var clearing = false
    @State private var managingPasswords = false
    @State private var managingAddresses = false
    @State private var checkingSafety = false
    @State private var managingProfiles = false
    @State private var changingDefaultBrowser = false
    @State private var isDefaultBrowser = false
    @State private var defaultBrowserChangeFailed = false
    @State private var settingsBackup: SettingsBackup?
    @State private var settingsBackupFilename = ""
    @State private var settingsBackupStatus: String?
    @State private var settingsBackupFailed = false
    @State private var confirmBookmarkAccount = false
    init(store: BrowserStore, updates: ApplicationUpdates, bookmarkCloudSync: BookmarkCloudSync, tabCloudSync: TabCloudSync, initialSection: String = "通用") {
        self.store = store
        self.updates = updates
        self.bookmarkCloudSync = bookmarkCloudSync
        self.tabCloudSync = tabCloudSync
        _selection = State(initialValue: initialSection)
    }
    private var isSearching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var scrollTarget: String { isSearching ? "settings-top" : focusID ?? "settings-top" }

    var body: some View {
        HStack(spacing: 0) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 2) {
                    settingsSearchField.padding(.bottom, 7)
                    ForEach(SettingsCategory.all) { section in
                        SettingsNavigationRow(category: section, selected: !isSearching && selection == section.title) {
                            focusID = nil
                            query = ""
                            selection = section.title
                        }
                    }
                }.padding(10)
            }
            .frame(width: 192)
            .background(palette.sidebar)
            palette.separator.frame(width: 1).accessibilityHidden(true)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(tr(isSearching ? "搜索设置" : selection))
                            .font(.system(size: 23, weight: .semibold))
                            .accessibilityAddTraits(.isHeader)
                            .padding(.bottom, 12)
                            .id("settings-top")
                        if isSearching { searchResults }
                        else { settingsContent.id(preferences.values.language) }
                    }
                    .frame(maxWidth: 680, alignment: .leading)
                    .padding(22)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .background(palette.canvas)
                .onChange(of: selection) { old, _ in
                    if old == "标签" { tabAdvanced = false }
                    DispatchQueue.main.async { proxy.scrollTo(scrollTarget, anchor: .top) }
                }
                .onChange(of: scrollTarget) { _, target in
                    DispatchQueue.main.async { proxy.scrollTo(target, anchor: .top) }
                }
                .onChange(of: isSearching) { _, searching in
                    if searching { focusID = nil }
                }
            }
        }
        .frame(minWidth: 760, minHeight: 510)
        .foregroundStyle(palette.text)
        .buttonStyle(SettingsActionButtonStyle())
        .tint(palette.accent)
        .onAppear(perform: refreshDefaultBrowser)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refreshDefaultBrowser() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in refreshDefaultBrowser() }
        .sheet(isPresented: $importing) { BrowserImportPanel(store: store) }
        .sheet(isPresented: $managingProfiles) { BrowserProfilesPanel() }
        .sheet(isPresented: $confirmBookmarkAccount) {
            SuyeDialog(title: tr("使用当前 Apple 账号？"),
                       message: tr("这台 Mac 上的 Suye 书签会和当前 Apple 账号中的 Suye 书签合并。"),
                       symbol: "arrow.triangle.2.circlepath", actionTitle: tr("开始同步"),
                       cancel: { confirmBookmarkAccount = false }) {
                confirmBookmarkAccount = false
                bookmarkCloudSync.useCurrentAccount()
            }
        }
        .sheet(isPresented: $clearing) { ClearDataPanel(store: store) }
        .sheet(isPresented: $managingPasswords) {
            BrowserCredentialPanel(store: .local(profile: LocalFiles.directory, bundleID: Bundle.main.bundleIdentifier))
        }
        .sheet(isPresented: Binding(get: { settingsBackup != nil }, set: { if !$0 { settingsBackup = nil } })) {
            if let backup = settingsBackup {
                SuyeDialog(title: tr("导入设置？"),
                           message: tr("这将替换当前 Suye 设置，包括自定义搜索引擎和网站权限。"),
                           symbol: "gearshape", tone: .destructive,
                           detail: settingsBackupFilename, actionTitle: tr("替换设置"),
                           cancel: { settingsBackup = nil }) {
                    settingsBackup = nil
                    restoreSettings(backup)
                }
            }
        }
    }

    private var settingsSearchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").settingsSecondaryText().accessibilityHidden(true)
            TextField(tr("搜索设置"), text: $query)
                .textFieldStyle(.plain)
                .accessibilityIdentifier("settings-search")
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .settingsSecondaryText()
                    .help(tr("清除搜索"))
                    .accessibilityLabel(tr("清除搜索"))
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 8).frame(height: 27)
        .background(palette.control, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(palette.separator))
    }

    @ViewBuilder private var settingsContent: some View {
        switch selection {
        case "通用":
            StartupPageSettings(preferences: preferences)
            SettingsControlRow(title: "默认浏览器",
                               detail: defaultBrowserChangeFailed ? "未能将 Suye 设为默认浏览器" : "",
                               symbol: "globe") {
                if isDefaultBrowser {
                    Label(tr("Suye 已设为默认浏览器"), systemImage: "checkmark.circle")
                        .font(.system(size: 12)).settingsSecondaryText()
                } else {
                    Button(tr("将 Suye 设置为默认浏览器"), action: setDefaultBrowser)
                        .disabled(changingDefaultBrowser)
                }
            }
            SettingsControlRow(title: "从其他浏览器导入", symbol: "tray.and.arrow.down") {
                Button(tr("导入…")) { importing = true }
            }
            SettingsControlRow(title: "独立浏览资料", symbol: "person.crop.rectangle.stack") {
                Button(tr("管理资料…")) { managingProfiles = true }
            }
            if bookmarkCloudSync.available {
                SettingsControlRow(title: "iCloud 书签同步",
                                   detail: bookmarkCloudSync.status == .off
                                       ? "在使用同一 Apple 账号的 Mac 之间同步 Suye 书签和文件夹。"
                                       : bookmarkCloudSync.status.rawValue,
                                   symbol: "icloud") {
                    HStack(spacing: 8) {
                        if bookmarkCloudSync.status == .otherAccount {
                            Button(tr("使用当前账号…")) { confirmBookmarkAccount = true }
                        } else if bookmarkCloudSync.enabled {
                            Button(tr("立即同步")) { bookmarkCloudSync.syncNow() }
                                .disabled(bookmarkCloudSync.status == .syncing)
                        }
                        Toggle(tr("iCloud 书签同步"), isOn: Binding(get: { bookmarkCloudSync.enabled },
                            set: { bookmarkCloudSync.setEnabled($0) }))
                            .labelsHidden().toggleStyle(.switch).controlSize(.small)
                            .disabled(!bookmarkCloudSync.available)
                    }
                }
            }
            if tabCloudSync.available { TabCloudSettings(sync: tabCloudSync).id("iCloud 标签页同步") }
            SettingsControlRow(title: "设置备份", detail: "将 Suye 设置保存为 JSON 文件，或从备份恢复。", symbol: "doc.badge.arrow.up") {
                HStack(spacing: 8) {
                    Button(tr("导出设置…"), action: exportSettings)
                    Button(tr("导入设置…"), action: chooseSettingsBackup)
                }
            }
            if let settingsBackupStatus {
                Text(settingsBackupStatus).font(.system(size: 12))
                    .foregroundStyle(settingsBackupFailed ? Color.red : palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled).padding(.vertical, 6)
            }
            if updates.available {
                SettingsSectionHeading(title: "软件更新", symbol: "arrow.clockwise")
                row("自动检查更新", "启动 Suye 时检查，运行期间每天再检查一次。") {
                    Toggle(tr("自动检查更新"), isOn: $updates.automaticallyChecks)
                        .labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
                row("自动下载并在退出时安装") {
                    Toggle(tr("自动下载并在退出时安装"), isOn: $updates.automaticallyInstalls)
                        .labelsHidden().toggleStyle(.switch).controlSize(.small)
                        .disabled(!updates.automaticallyChecks)
                }
            }
        case "外观":
            SettingsControlRow(title: "外观模式", symbol: "circle.lefthalf.filled") {
                appearanceModes($preferences.values.theme)
            }
            SettingsControlRow(title: "应用图标", symbol: "app") {
                appIconPicker
            }
            SidebarAppearanceControls(appearance: Binding(get: { preferences.values.resolvedSidebarAppearance }, set: { preferences.values.sidebarAppearance = $0 }))
            windowBorderSettings
            SettingsSectionHeading(title: "网站外观", symbol: "globe")
            row("网站配色", "向支持的网站提供明暗偏好。") {
                appearanceModes(Binding(get: { preferences.values.websites.resolvedAppearance }, set: { preferences.values.websites.appearance = $0 }))
            }
            row("默认网页缩放") {
                Picker(tr("默认网页缩放"), selection: $preferences.values.zoom) {
                    ForEach([80, 90, 100, 110, 125, 150], id: \.self) { Text("\($0)%").tag($0) }
                }.labelsHidden().frame(width: 120)
            }
        case "标签":
            TabSettings(preferences: preferences, advanced: $tabAdvanced, manageSleep: openWebsiteManager)
        case "命令栏":
            FloatingPanelSettings(preferences: preferences, kind: .addressInput)
            Button(tr("管理搜索来源…")) {
                searchSection = "搜索来源"
                focusID = "search-sections"
                selection = "搜索"
            }.padding(.top, 12)
        case "链接预览":
            FloatingPanelSettings(preferences: preferences, kind: .linkPreview)
        case "搜索":
            SettingsSubnavigation(selection: $searchSection,
                items: [("搜索引擎", "搜索引擎", "magnifyingglass"),
                        ("搜索来源", "搜索来源", "line.3.horizontal.decrease.circle"),
                        ("地址显示", "地址显示", "link")])
                .padding(.bottom, 8).id("search-sections")
            searchSettings
        case "扩展": ExtensionsSettings(store: store)
        case "网站设置":
            WebsiteSettings(store: store, preferences: preferences)
        case "语言":
            SettingsControlRow(title: "界面语言", detail: "Chromium 内置提示的语言在重启后生效。", symbol: "character.bubble") {
                Picker(tr("界面语言"), selection: $preferences.values.language) {
                    Text("简体中文").tag("zh-Hans")
                    Text("English").tag("en")
                }.labelsHidden().frame(width: 130)
            }
            WebsiteLanguageSettings(preferences: preferences)
        case "隐私与安全":
            SettingsControlRow(title: "安全检查", symbol: "checkmark.shield") {
                Button(tr("查看安全状态…")) { checkingSafety = true }
                    .sheet(isPresented: $checkingSafety) {
                        BrowserSafetyPanel(store: store, preferences: preferences, updates: updates) { section in
                            selection = section
                            focusID = nil
                            checkingSafety = false
                        }
                    }
            }
            SettingsControlRow(title: "网站密码", detail: "在本机钥匙串中保存 HTTPS 网站密码。", symbol: "key") {
                Button(tr("管理密码…")) { managingPasswords = true }
            }
            SettingsControlRow(title: "联系地址", symbol: "envelope") {
                Button(tr("管理联系地址…")) { managingAddresses = true }
                    .sheet(isPresented: $managingAddresses) { BrowserAddressPanel() }
            }
            Button(tr("按网站管理权限和数据…"), action: openWebsiteManager).padding(.vertical, 8)
            row("记录访问历史", "关闭后不再添加访问记录；已有历史保留。会话恢复与 Cookie 仍独立保存。") {
                Toggle("", isOn: Binding(get: { preferences.values.websites.recordHistory }, set: { preferences.values.websites.recordHistory = $0 }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small).accessibilityLabel(tr("记录访问历史"))
            }
            row("资料存储", "浏览资料仅保存在本机。") { Button(tr("在访达中显示")) { NSWorkspace.shared.activateFileViewerSelecting([LocalFiles.directory]) } }
            row("清除浏览数据", "选择时间范围及历史、Cookie、网站存储或网络缓存。") { Button(tr("清除…")) { clearing = true } }
        case "下载":
            SettingsControlRow(title: "保存位置") {
                Button { chooseDownloadDirectory() } label: {
                    Label(URL(fileURLWithPath: preferences.values.downloadDirectory).lastPathComponent + "…", systemImage: "folder")
                }.help(preferences.values.downloadDirectory)
            }
            row("每次下载前询问保存位置") {
                Toggle(tr("每次下载前询问保存位置"), isOn: $preferences.values.askDownload)
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            DownloadOpenRules(preferences: preferences)
        case "快捷键":
            ShortcutSettings(preferences: preferences)
        default:
            EmptyView()
        }
    }

    private func setDefaultBrowser() {
        changingDefaultBrowser = true
        defaultBrowserChangeFailed = false
        Task { @MainActor in
            try? await DefaultBrowser.setSuye()
            changingDefaultBrowser = false
            refreshDefaultBrowser()
            defaultBrowserChangeFailed = !isDefaultBrowser
        }
    }

    private func refreshDefaultBrowser() {
        guard !changingDefaultBrowser else { return }
        isDefaultBrowser = DefaultBrowser.isSuye
        if isDefaultBrowser { defaultBrowserChangeFailed = false }
    }

    private func exportSettings() {
        let panel = NSSavePanel()
        panel.title = tr("导出设置…")
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Suye Settings.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let backup = SettingsBackup(preferences: preferences.values, installedExtensions: store.extensions,
                                    softwareUpdates: updates.backupSettings)
        do {
            try backup.write(to: url)
            settingsBackupStatus = tr("设置已导出。")
            settingsBackupFailed = false
        } catch {
            settingsBackupStatus = tr("无法导出设置。")
            settingsBackupFailed = true
        }
    }

    private func chooseSettingsBackup() {
        let panel = NSOpenPanel()
        panel.title = tr("导入设置…")
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        settingsBackupStatus = nil
        do {
            settingsBackupFilename = url.lastPathComponent
            settingsBackup = try SettingsBackup.read(from: url)
        } catch {
            switch error {
            case SettingsBackup.Failure.unsupportedVersion: settingsBackupStatus = tr("此设置备份的版本与当前 Suye 不兼容。")
            case SettingsBackup.Failure.invalid: settingsBackupStatus = tr("请选择有效的 Suye 设置备份文件。")
            case SettingsBackup.Failure.tooLarge: settingsBackupStatus = tr("设置备份文件超过 8 MB。")
            default: settingsBackupStatus = tr("无法读取设置备份文件。")
            }
            settingsBackupFailed = true
        }
    }

    private func restoreSettings(_ backup: SettingsBackup) {
        let languageChanged = preferences.values.language != backup.preferences.language
        let installedIDs = Set(store.extensions.map(\.id))
        let missingExtensions = !Set(backup.extensions.keys).isSubset(of: installedIDs)
        let restored = backup.restoredPreferences(over: preferences.values, installedExtensions: store.extensions)
        do {
            try preferences.replaceSettings(with: restored)
        } catch {
            settingsBackupStatus = tr("无法保存导入的设置。")
            settingsBackupFailed = true
            return
        }
        store.applyExtensionSettings()
        updates.restoreSettings(backup.softwareUpdates)
        var status = [tr("设置已导入。")]
        if missingExtensions { status.append(tr("已跳过未安装扩展的设置。")) }
        if restored.downloadDirectory != backup.preferences.downloadDirectory {
            status.append(tr("原下载文件夹不可用，已使用本机的默认下载文件夹。"))
        }
        if languageChanged { status.append(tr("Chromium 内置提示的语言在重启后生效。")) }
        if store.extensionRestartNeeded { status.append(tr("扩展配置已保存，重启后生效。")) }
        if let error = preferences.websiteError { status.append(error) }
        settingsBackupStatus = status.joined(separator: "\n")
        settingsBackupFailed = preferences.websiteError != nil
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
                HStack(spacing: 8) {
                    SettingsValueSlider(title: "边框宽度", value: Binding(
                        get: { preferences.values.windowBorder.resolvedWidth },
                        set: { preferences.values.windowBorder.width = $0 }
                    ), range: WindowBorderAppearance.widthRange, step: 1)
                    .disabled(!border.isVisible)
                    SettingsIconButton("arrow.counterclockwise", title: "恢复默认边框宽度") {
                        preferences.values.windowBorder.width = WindowBorderAppearance.defaultWidth
                    }.disabled(border.width == WindowBorderAppearance.defaultWidth)
                }
            }
            row("边框颜色") {
                HStack {
                    Picker(tr("边框颜色"), selection: Binding(get: { customColor != nil }, set: {
                        preferences.values.windowBorder.colorHex = $0 ? themeColor.suyeHex : nil
                    })) {
                        Text(tr("跟随侧栏主题")).tag(false)
                        Text(tr("自定义")).tag(true)
                    }.labelsHidden().frame(width: 172)
                    if customColor != nil {
                        ColorPicker(tr("自定义颜色"), selection: Binding(get: {
                            Color(nsColor: preferences.values.windowBorder.colorHex.flatMap(NSColor.init(suyeHex:)) ?? themeColor)
                        }, set: {
                            preferences.values.windowBorder.colorHex = NSColor($0).suyeHex
                        }), supportsOpacity: false).labelsHidden()
                    }
                }.disabled(!border.isVisible)
            }
            row("顶部全宽拖动区") {
                Toggle(tr("顶部全宽拖动区"), isOn: $preferences.values.enablesFullWidthWindowDrag)
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
        }
    }
    private func openWebsiteManager() {
        focusID = "按网站管理"
        selection = "网站设置"
    }
    private var searchResults: some View {
        let entries = SettingsSearchEntry.all + (updates.available ? SettingsSearchEntry.updates : [])
        let results = entries.filter { entry in
            if entry.title == "iCloud 书签同步" && !bookmarkCloudSync.available { return false }
            if entry.title == "iCloud 标签页同步" && !tabCloudSync.available { return false }
            return entry.matches(query, localizedTitle: tr(entry.title), localizedCategory: tr(entry.category))
        }
        return VStack(alignment: .leading, spacing: 0) {
            if results.isEmpty { Text(tr("没有找到设置")).font(.system(size: 13)).settingsSecondaryText() }
            ForEach(results) { entry in
                Button {
                    if let section = entry.searchSection { searchSection = section }
                    if entry.title == "高级设置" || entry.advancedTabSettings { tabAdvanced = true }
                    focusID = entry.targetID
                    selection = entry.category
                    query = ""
                } label: {
                    HStack(spacing: 10) {
                        if let symbol = SettingsCategory.all.first(where: { $0.title == entry.category })?.symbol {
                            Image(systemName: symbol).settingsSecondaryText().frame(width: 20).accessibilityHidden(true)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tr(entry.title)).font(.system(size: 13))
                            Text(tr(entry.category)).font(.system(size: 12)).settingsSecondaryText()
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 11)).settingsSecondaryText()
                    }.padding(.vertical, 7).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(tr(entry.category) + ": " + tr(entry.title))
                SettingsDivider()
            }
        }
    }
    @ViewBuilder private var searchSettings: some View {
        switch searchSection {
        case "搜索引擎":
            row("默认搜索引擎") { Picker("", selection: $preferences.values.searchEngine) { ForEach(["Google", "Bing", "百度", "DuckDuckGo"], id: \.self) { Text($0).tag($0) }; ForEach(preferences.values.browsing.engines) { Text($0.name).tag($0.id.uuidString) } }.labelsHidden().frame(width: 165) }
            SearchProvidersSettings(preferences: preferences)
            option(.searchEngineSuggestions, "搜索引擎候选", "本地结果不足五项时，将输入的搜索词发送给内置搜索引擎获取候选。无痕窗口关闭此功能。")
        case "搜索来源":
            option(.suggestTabs, "地址栏搜索已打开的标签")
            option(.suggestBookmarks, "地址栏搜索书签")
            option(.suggestHistory, "地址栏搜索历史记录")
            option(.suggestClipboard, "剪贴板网址建议", "仅在打开地址框时读取剪贴板中的 HTTP／HTTPS 网址，不向网站发送。")
            option(.suggestRecentSearches, "最近搜索建议")
            row("清除最近搜索") {
                SettingsIconButton("trash", title: "清除最近搜索") { preferences.values.browsing.recentSearches = nil }
                    .disabled(preferences.values.browsing.recentSearches?.isEmpty != false)
            }
        default:
            option(.fullAddress, "展示完整链接", "地址栏显示协议、路径及参数；长链接自动换行。")
            option(.rememberDraft, "保留未提交的地址输入")
        }
    }
    private func option(_ flag: BrowsingFlag, _ title: String, _ description: String = "") -> some View {
        row(title, description) { Toggle("", isOn: Binding(get: { preferences.values.browsing.enabled(flag) }, set: { preferences.values.browsing.set(flag, $0) })).labelsHidden().toggleStyle(.switch).controlSize(.small).accessibilityLabel(tr(title)) }
    }
    private var appIconPicker: some View {
        SettingsIconChoices {
            ForEach(BrowserAppIcon.allCases) { icon in
                SettingsIconButton(title: icon.titleKey, selected: preferences.selectedAppIcon == icon,
                                   action: { preferences.selectedAppIcon = icon }) {
                    if let image = ApplicationIcon.image(for: icon) {
                        Image(nsImage: image).resizable().interpolation(.high).frame(width: 26, height: 26)
                    }
                }
                .accessibilityIdentifier("app-icon-" + icon.rawValue)
            }
        }
    }

    private func appearanceModes(_ selection: Binding<String>) -> some View {
        SettingsIconChoices {
            SettingsIconButton("circle.lefthalf.filled", title: "跟随系统", selected: selection.wrappedValue == "system") { selection.wrappedValue = "system" }
            SettingsIconButton("sun.max", title: "浅色", selected: selection.wrappedValue == "light") { selection.wrappedValue = "light" }
            SettingsIconButton("moon", title: "深色", selected: selection.wrappedValue == "dark") { selection.wrappedValue = "dark" }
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

private struct StartupPageSettings: View {
    @ObservedObject var preferences: Preferences
    @State private var newAddress = ""
    @State private var home = ""
    private var addresses: [String] { preferences.values.launchPages ?? [] }

    var body: some View {
        SettingsControlRow(title: "启动时", symbol: "arrow.clockwise") {
            Picker(tr("启动时"), selection: Binding(get: { preferences.values.resolvedLaunchMode },
                                                     set: { preferences.values.setLaunchMode($0) })) {
                ForEach(PreferencesData.LaunchMode.allCases, id: \.self) { Text(tr($0.title)).tag($0) }
            }.labelsHidden().frame(width: 218)
        }
        if preferences.values.resolvedLaunchMode == .websites {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(addresses, id: \.self) { address in
                    HStack {
                        Text(address).lineLimit(1).textSelection(.enabled)
                        Spacer()
                        SettingsIconButton("minus.circle", title: "移除") {
                            preferences.values.launchPages = addresses.filter { $0 != address }
                        }
                    }
                }
                HStack {
                    TextField(tr("启动网址"), text: $newAddress, prompt: Text("https://example.com")).onSubmit(addAddress)
                    Button(tr("添加"), action: addAddress)
                        .disabled(PreferencesData.webAddress(newAddress) == nil || addresses.count >= 20)
                }
            }.padding(.bottom, 9)
        }
        SettingsControlRow(title: "主页", symbol: "house") {
            TextField(tr("主页网址"), text: $home, prompt: Text("https://example.com"))
                .frame(maxWidth: 220).onSubmit(saveHome)
            Button(tr("保存"), action: saveHome).disabled(!validHome || normalizedHome == preferences.values.homePage)
        }
        .onAppear { home = preferences.values.homePage ?? "" }
        .onChange(of: preferences.values.homePage) { _, value in home = value ?? "" }
    }

    private var normalizedHome: String? { PreferencesData.webAddress(home) }
    private var validHome: Bool { home.trimmingCharacters(in: .whitespaces).isEmpty || normalizedHome != nil }

    private func addAddress() {
        guard let address = PreferencesData.webAddress(newAddress), !addresses.contains(address), addresses.count < 20 else { return }
        preferences.values.launchPages = addresses + [address]
        newAddress = ""
    }

    private func saveHome() {
        guard validHome else { return }
        preferences.values.homePage = normalizedHome
    }
}
private struct DownloadOpenRules: View {
    @ObservedObject var preferences: Preferences
    @State private var draft = ""
    private var rules: [String: DownloadOpenDestination] { preferences.values.downloadOpenRules ?? [:] }

    var body: some View {
        SettingsSectionHeading(title: "按文件类型打开下载", symbol: "doc")
        ForEach(rules.keys.sorted(), id: \.self) { ext in
            SettingsControlRow(title: "." + ext) {
                Picker("." + ext, selection: Binding(get: { rules[ext] ?? .system }, set: { update(ext, to: $0) })) {
                    ForEach(DownloadOpenDestination.allCases.filter { $0 != .browser || DownloadOpenDestination.browserFormats.contains(ext) }) {
                        Text(tr($0.title)).tag($0)
                    }
                }.labelsHidden().frame(width: 165)
                SettingsIconButton("minus.circle", title: "移除") { update(ext, to: nil) }
            }
        }
        HStack {
            TextField(tr("扩展名，例如 pdf"), text: $draft).textFieldStyle(.roundedBorder).onSubmit(add)
            Button(tr("添加"), action: add).disabled(DownloadOpenDestination.extensionKey(draft) == nil)
        }.padding(.vertical, 8)
    }

    private func add() {
        guard let ext = DownloadOpenDestination.extensionKey(draft), rules[ext] == nil, rules.count < 100 else { return }
        update(ext, to: .system)
        draft = ""
    }

    private func update(_ ext: String, to destination: DownloadOpenDestination?) {
        var next = rules
        next[ext] = destination
        preferences.values.downloadOpenRules = next.isEmpty ? nil : next
    }
}

struct ImportPanel: View {
    @ObservedObject var store: BrowserStore
    var arcOnly = false
    @Environment(\.dismiss) private var dismiss
    @State private var kind = "bookmarks"
    @State private var records: [[String: Any]] = []
    @State private var path = ""
    @State private var busy = false
    @State private var error = ""
    @State private var result: BrowserImportCounts?
    @State private var request = ImportRequestState()
    @State private var previewKind: String?
    @State private var arcCounts: [ArcSidebarRole: Int] = [:]
    @State private var restoreArcSidebar = true
    @State private var includeArcOpenTabs = false
    private var arcLinks: [ArcSidebarLink] { BrowserImportReader.arcSidebarLinks(records) }
    private var selectedArcLinks: [ArcSidebarLink] { restoreArcSidebar ? arcLinks.filter { $0.role != .open || includeArcOpenTabs } : [] }
    private var bookmarks: [Bookmark] { kind == "bookmarks" ? BrowserImportReader.bookmarks(records) : [] }
    private var history: [HistoryEntry] { kind == "history" ? BrowserImportReader.history(records) : [] }
    private var canCommit: Bool { !busy && (!bookmarks.isEmpty || !history.isEmpty || !selectedArcLinks.isEmpty) }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(tr(result != nil ? "导入完成" : arcOnly ? "从 Arc 导出文件导入…" : "导入浏览器资料")).font(.title2)
            if let result {
                let historyImport = kind == "history"
                let available = historyImport ? history.count : bookmarks.count
                if available > 0 {
                    LabeledContent(tr(historyImport ? "访问历史记录" : "书签"), value: importCount(historyImport ? result.history : result.bookmarks, available: available))
                }
                let selectedCounts = Dictionary(grouping: selectedArcLinks, by: \.role).mapValues(\.count)
                ForEach(ArcSidebarRole.allCases, id: \.self) { role in
                    if let available = selectedCounts[role] {
                        LabeledContent(tr(role.label), value: importCount(arcCounts[role, default: 0], available: available))
                    }
                }
                if !error.isEmpty { Text(tr("部分资料未导入，请重试。") + " " + error).font(.caption).foregroundStyle(.red); Button(tr("重试")) { self.result = nil; commit() }.disabled(busy) }
            }
            else {
                Text(tr("选择你从其他浏览器导出的文件，原文件不会被修改。")) .font(.system(size: 12)).settingsSecondaryText()
                if !arcOnly {
                    Picker(tr("资料类型"), selection: $kind) { Text(tr("书签")).tag("bookmarks"); Text(tr("访问历史记录")).tag("history") }.pickerStyle(.segmented).disabled(busy).onChange(of: kind) { _, _ in request.invalidate(); previewKind = nil; records = []; path = ""; error = "" }
                    Text(tr(kind == "bookmarks" ? "支持书签 HTML、Chromium JSON、Safari Bookmarks.plist 和 Firefox／Zen places.sqlite。" : "支持 Chromium History、Firefox／Zen places.sqlite 和 Safari History.db。")) .font(.system(size: 12)).settingsSecondaryText()
                }
                if kind == "bookmarks" {
                    Text(tr("支持 Arc Data Export.md 和 StorableSidebar.json。仅导入链接，不包含访问历史和登录状态。"))
                        .font(.system(size: 12)).settingsSecondaryText()
                }
                HStack { Button(tr("选择文件…")) { chooseFile() }.disabled(busy); Text(path.isEmpty ? tr("尚未选择文件") : URL(fileURLWithPath: path).lastPathComponent).font(.system(size: 12)).lineLimit(1) }
                if busy { ProgressView().controlSize(.small) }
                if !records.isEmpty { Text(tr("可导入记录数") + ": \(records.count)").font(.system(size: 12)) }
                if !arcLinks.isEmpty {
                    ArcSidebarImportOptions(links: arcLinks, restoresSidebar: $restoreArcSidebar,
                                           includesOpenTabs: $includeArcOpenTabs).disabled(busy)
                }
                if !error.isEmpty { Text(error).font(.system(size: 12)).foregroundStyle(.red).textSelection(.enabled) }
            }
            HStack { Spacer(); Button(tr(result == nil ? "取消" : "完成")) { dismiss() }; if result == nil { Button(tr("确认导入")) { commit() }.buttonStyle(.borderedProminent).disabled(!canCommit) } }
        }.padding(26).frame(width: 490).onDisappear { request.invalidate() }
    }
    private func importCount(_ added: Int, available: Int) -> String {
        guard error.isEmpty, available > added else { return String(added) }
        return String(format: tr("已添加 %lld · 已跳过 %lld"), Int64(added), Int64(available - added))
    }
    private func chooseFile() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = false; panel.allowsMultipleSelection = false
        if arcOnly { panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText, .json] }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        path = url.path; error = ""; busy = true; records = []
        if arcOnly, url.pathExtension.lowercased() != "md", url.lastPathComponent != "StorableSidebar.json" {
            busy = false; error = tr("请选择 Arc 导出的 Markdown 文件或 StorableSidebar.json。"); return
        }
        includeArcOpenTabs = false
        let type = kind, token = request.begin(kind: kind)
        previewKind = nil
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let rows = try BrowserImportReader.records(at: url, kind: type == "bookmarks" ? .bookmarks : .history)
                DispatchQueue.main.async {
                    guard request.accepts(token, kind: kind), type == kind else { return }
                    records = rows; previewKind = type; busy = false
                }
            } catch {
                DiagnosticLog.shared.record(.warning, "import.file_read_failed", ["kind": type], error: error)
                DispatchQueue.main.async {
                    guard request.accepts(token, kind: kind), type == kind else { return }
                    self.error = tr(error.localizedDescription); busy = false
                }
            }
        }
    }
    private func commit() {
        guard canCommit, previewKind == kind, request.token != nil else { return }
        let sidebar = selectedArcLinks
        busy = true
        store.importBrowserData(bookmarks: bookmarks, history: history, sidebar: sidebar) { added, restored, failure in
            busy = false
            arcCounts = restored
            error = failure
            result = added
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
            SuyeDialogHeading(title: tr(done ? "已清除所选数据" : "清除浏览数据"),
                              message: done ? nil : tr("此操作无法撤销，现有标签会保留。打开的网页可能重新写入网站数据。"),
                              symbol: done ? "checkmark" : "trash", tone: done ? .standard : .destructive)
            if !done {
                Picker(tr("时间范围"), selection: $period) {
                    ForEach(BrowsingDataPeriod.allCases) { Text(tr($0.title)).tag($0) }
                }
                VStack(alignment: .leading, spacing: 9) {
                    Toggle(tr("访问历史记录"), isOn: $history)
                    if history { clearDetail("同时移除全部误关恢复记录、清理恢复批次与最近搜索。") }
                    Toggle("Cookie", isOn: $cookies)
                    Toggle(tr("网站存储与离线数据"), isOn: $storage)
                    if storage { clearDetail("包含本地存储、IndexedDB、离线缓存、文件系统与 Service Worker；按浏览器记录的修改时间处理，可能清除此来源较早保存的数据。") }
                    Toggle(tr("缓存的图片和文件"), isOn: $cache)
                }
            }
            if let failure { Text(failure).font(.caption).foregroundStyle(.red).textSelection(.enabled) }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                if done { SuyeDialogActions(title: tr("完成"), action: { dismiss() }) }
                else {
                    SuyeDialogActions(title: tr("确认清除"), destructive: true,
                                      disabled: !history && !cookies && !storage && !cache,
                                      cancel: { dismiss() }, action: clear)
                }
            }
            .padding(.top, 2)
        }.padding(20).frame(width: 480).disabled(busy)
            .interactiveDismissDisabled(busy)
            .foregroundStyle(Color.primary)
            .background(Color(nsColor: .windowBackgroundColor))
    }
    private func clearDetail(_ key: String) -> some View {
        Text(tr(key)).font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true).padding(.leading, 20)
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
