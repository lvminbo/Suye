import SwiftUI

struct TabSettings: View {
    @ObservedObject var preferences: Preferences
    @Binding var advanced: Bool
    var manageSleep: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsSectionHeading(title: "侧栏", symbol: "sidebar.left")
            option(.horizontalTabs, "在网页上方显示标签条")
            option(.tabHoverPreview, "悬停预览标签页")
            row("久未查看的标签", "普通标签 1 天后淡化，3 天后进一步淡化。收纳会将 7 天未查看的未分组标签折叠在列表末尾，网页仍保持打开。") {
                Picker(tr("久未查看的标签"), selection: $preferences.values.browsing.inactiveTabMode) {
                    ForEach(InactiveTabMode.allCases) { Text(tr($0.label)).tag($0) }
                }.labelsHidden().frame(width: 190)
            }
            option(.iconSidebar, "折叠时显示图标侧栏", "收起侧栏后保留网站图标，悬停时展开完整侧栏。")
            row("侧栏密度") {
                Picker(tr("侧栏密度"), selection: density) {
                    Text(tr("精致紧凑")).tag(SidebarDensity.compact)
                    Text(tr("宽松舒适")).tag(SidebarDensity.comfortable)
                    Text(tr("自定义")).tag(SidebarDensity.custom)
                }.labelsHidden().frame(width: 190)
            }
            if preferences.values.resolvedSidebarDensity == .custom && !advanced {
                DisclosureGroup(tr("自定义密度")) { densityDimensions }
                    .font(.system(size: 13)).padding(.vertical, 6)
            }
            row("始终显示关闭按钮") {
                Toggle("", isOn: Binding(get: { preferences.values.resolvedCloseButton }, set: { preferences.values.showTabCloseButton = $0 }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small).accessibilityLabel(tr("始终显示关闭按钮"))
            }

            SettingsSectionHeading(title: "打开与切换", symbol: "square.on.square")
            row("新标签位置") {
                Picker(tr("新标签位置"), selection: newTabPosition) {
                    Text(tr("列表末尾")).tag("end")
                    Text(tr("当前标签之后")).tag("adjacent")
                    Text(tr("列表顶部")).tag("top")
                }.labelsHidden().frame(width: 190)
            }
            option(.foregroundLinks, "切换到链接打开的新标签")
            option(.recentTabCycle, "按最近使用顺序切换标签", "关闭后，⌃ Tab 按列表顺序切换。")
            option(.automaticPictureInPicture, "切换标签时自动画中画", "离开正在播放视频的网页时尝试开启画中画。")
            row("自动归档", "归档长时间未使用且未加载的普通标签。") {
                Picker(tr("自动归档"), selection: $preferences.values.browsing.archiveInterval) {
                    ForEach(AutoArchiveInterval.allCases) { Text(tr($0.label)).tag($0) }
                }.labelsHidden().frame(width: 190)
            }
            row("自动休眠后台标签", "只休眠可重新加载的后台内容。分屏、音视频和表单页面保持活跃。") {
                Picker(tr("自动休眠后台标签"), selection: $preferences.values.browsing.sleepInterval) {
                    Text(tr("关闭")).tag(0)
                    ForEach([15, 30, 60], id: \.self) { minutes in
                        Text(String(format: tr("%lld 分钟"), Int64(minutes))).tag(minutes)
                    }
                }.labelsHidden().frame(width: 190)
            }
            Button(tr("管理免休眠网站…"), action: manageSleep).padding(.vertical, 6)
            option(.followSystemLowPowerMode, "跟随 macOS 低电量模式", "低电量模式开启时，空闲五分钟的后台标签可提前休眠。")

            SettingsSectionHeading(title: "外部链接", symbol: "link")
            ExternalLinkSettings(preferences: preferences)

            SettingsSectionHeading(title: "分屏", symbol: "rectangle.split.2x1")
            row("拖动创建分屏", "也可按住 ⌥ 点按普通标签加入右侧分屏，或多选 2–4 个独立标签后右键分屏。") {
                Toggle("", isOn: $preferences.values.dragSplit).labelsHidden().toggleStyle(.switch).controlSize(.small)
                    .accessibilityLabel(tr("拖动创建分屏"))
            }

            DisclosureGroup(isExpanded: $advanced) {
                // Construct the detailed controls only after opening this group.
                if advanced { advancedSettings }
            } label: {
                Label(tr("高级设置"), systemImage: "slider.horizontal.3")
                    .font(.system(size: 13, weight: .medium)).padding(.vertical, 8)
            }
            .disclosureGroupStyle(TabAdvancedDisclosureStyle())
            .accessibilityIdentifier("tab-advanced-settings").id("高级设置")
            .padding(.top, 12)
        }
    }

    private var density: Binding<SidebarDensity> {
        Binding(get: { preferences.values.resolvedSidebarDensity }, set: { preset in
            var values = preferences.values
            values.selectSidebarDensity(preset)
            preferences.values = values
        })
    }

    private var newTabPosition: Binding<String> {
        Binding(get: {
            let options = preferences.values.browsing
            return options.enabled(.newTabOnTop) ? "top" : options.enabled(.newTabAdjacent) ? "adjacent" : "end"
        }, set: { position in
            var options = preferences.values.browsing
            options.set(.newTabOnTop, position == "top")
            options.set(.newTabAdjacent, position == "adjacent")
            preferences.values.browsing = options
        })
    }

    private var densityDimensions: some View {
        VStack(alignment: .leading, spacing: 0) {
            dimension("常驻标签高度", value: preferences.values.resolvedResidentHeight, range: 32...56, step: 1) { $0.residentHeight = $1 }
            dimension("常驻标签间隔", value: preferences.values.resolvedResidentSpacing, range: 2...12, step: 0.5) { $0.residentSpacing = $1 }
            dimension("标签行高", value: preferences.values.resolvedTabRowHeight, range: 28...40, step: 1) { $0.tabRowHeight = $1 }
            dimension("标签之间的间隔", value: preferences.values.resolvedTabSpacing, range: 0...16, step: 0.5) { $0.tabSpacing = $1 }
        }
    }

    private var advancedSettings: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsSectionHeading(title: "尺寸与间距", symbol: "ruler")
            densityDimensions
            dimension("标签栏宽度", value: preferences.values.resolvedSidebarWidth, range: 210...360, step: 2, marksCustomDensity: false) { $0.sidebarWidth = $1 }

            SettingsSectionHeading(title: "颜色与侧栏", symbol: "sidebar.left")
            option(.tabPageColor, "标签颜色跟随网页", "每个标签使用各自网页的背景色，文字自动保持清晰。")
            row("侧栏显示", "专注模式可临时隐藏侧栏。") {
                Toggle("", isOn: $preferences.values.sidebarVisible).labelsHidden().toggleStyle(.switch).controlSize(.small)
                    .accessibilityLabel(tr("侧栏显示"))
            }
            option(.floatingSidebarButton, "显示浮动侧栏按钮", "侧栏收起后显示可拖动的小按钮，靠近左侧时吸附。默认关闭，仍可通过菜单或快捷键恢复侧栏。")
            option(.compactHover, "隐藏侧栏时移到左边缘临时显示")
            option(.compactFlash, "隐藏侧栏时切换标签短暂显示侧栏")

            SettingsSectionHeading(title: "打开与关闭细则", symbol: "plus.square")
            option(.popupsInTabs, "在标签中打开弹出窗口")
            option(.middleClickClose, "鼠标中键关闭标签")
            option(.doubleClickClose, "双击关闭标签")
            option(.closeOnBack, "无后退历史时关闭标签")

            SettingsSectionHeading(title: "切换细则", symbol: "arrow.left.arrow.right")
            option(.skipUnloaded, "切换时跳过未加载和休眠标签")
            option(.skipPinned, "切换时跳过常驻标签")
            option(.recentOnClose, "关闭后切换到最近使用的标签")

            SettingsSectionHeading(title: "常驻标签", symbol: "pin.fill")
            row("关闭常驻标签时") {
                Picker(tr("关闭常驻标签时"), selection: Binding(get: { preferences.values.browsing.choice("pinnedClose", default: "close") }, set: { preferences.values.browsing.choices["pinnedClose"] = $0 })) {
                    ForEach([("关闭网页，保留固定入口", "close"), ("重置、休眠并切换", "reset-unload-switch"), ("休眠并切换", "unload-switch"), ("重置并切换", "reset-switch"), ("仅切换标签", "switch"), ("仅重置网址", "reset")], id: \.1) { Text(tr($0.0)).tag($0.1) }
                }.labelsHidden().frame(width: 190)
            }
            row("启动时恢复常驻标签的固定网址", "只在恢复会话时重置，切换标签时的行为独立设置。") {
                Toggle("", isOn: Binding(get: { preferences.values.websites.resetPinnedOnStartup }, set: { preferences.values.websites.resetPinnedOnStartup = $0 }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small).accessibilityLabel(tr("启动时恢复常驻标签的固定网址"))
            }
            option(.resetPinnedOnOpen, "切换到常驻标签时重置网址", "通过快捷键等方式切换时生效。单击常驻方块会显示已打开的页面。")
            Text(tr("未打开的标签按需加载。右键可休眠后台标签；重新选中会载入保存的网址，网页表单可阻止休眠。"))
                .font(.system(size: 12)).settingsSecondaryText().fixedSize(horizontal: false, vertical: true).padding(.top, 12)
        }
    }

    private func dimension(_ title: String, value: Double, range: ClosedRange<Double>, step: Double, marksCustomDensity: Bool = true, set: @escaping (inout PreferencesData, Double) -> Void) -> some View {
        row(title) {
            SettingsValueSlider(title: title, value: Binding(get: { value }, set: { dimension in
                    var values = preferences.values
                    if marksCustomDensity { values.selectSidebarDensity(.custom) }
                    set(&values, dimension)
                    preferences.values = values
            }), range: range, step: step)
        }
    }
    private func option(_ flag: BrowsingFlag, _ title: String, _ description: String = "") -> some View {
        row(title, description) {
            Toggle("", isOn: Binding(get: { preferences.values.browsing.enabled(flag) }, set: { preferences.values.browsing.set(flag, $0) }))
                .labelsHidden().toggleStyle(.switch).controlSize(.small).accessibilityLabel(tr(title))
        }
    }
    private func row<Content: View>(_ title: String, _ description: String = "", @ViewBuilder content: @escaping () -> Content) -> some View {
        SettingsControlRow(title: title, detail: description, content: content)
    }
}

private struct ExternalLinkSettings: View {
    @ObservedObject var preferences: Preferences
    @State private var draftDomain = ""
    @State private var profiles: [BrowserProfile] = []
    private var rules: [ExternalLinkRule] { preferences.values.browsing.externalLinkRules ?? [] }
    private var newDomain: String? {
        guard let name = ExternalLinkRule.normalizedDomain(draftDomain),
              !rules.contains(where: { $0.domain == name }) else { return nil }
        return name
    }
    var body: some View {
        SettingsControlRow(title: "从其他应用打开链接", detail: "只对其他应用交给 Suye 的网页链接生效。") {
            targetPicker($preferences.values.browsing.externalLinkDestination)
        }
        DisclosureGroup(tr("按站点指定打开方式")) {
            VStack(alignment: .leading, spacing: 8) {
                Text(tr("来自其他应用和链接预览的链接均可匹配域名及其子域。更具体的规则优先。"))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if LocalFiles.namedProfileID == nil {
                    Text(tr("独立资料仅用于外部链接，窗口方式由目标资料决定。预览仍在当前资料中打开。"))
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(rules) { rule in
                    HStack(spacing: 10) {
                        Text(rule.domain).lineLimit(1).help(rule.domain)
                        Spacer()
                        if LocalFiles.namedProfileID == nil {
                            profilePicker(rule)
                        }
                        targetPicker(Binding(
                            get: { rules.first(where: { $0.domain == rule.domain })?.destination ?? rule.destination },
                            set: { destination in updateRules { current in
                                if let index = current.firstIndex(where: { $0.domain == rule.domain }) {
                                    current[index].destination = destination
                                }
                            } }
                        ))
                        SettingsIconButton("minus.circle", title: tr("移除规则") + " " + rule.domain) {
                            updateRules { $0.removeAll { $0.domain == rule.domain } }
                        }
                    }
                }
                HStack(spacing: 10) {
                    TextField(tr("域名"), text: $draftDomain, prompt: Text("example.com"))
                        .textFieldStyle(.roundedBorder).onSubmit(addRule)
                    SettingsIconButton("plus", title: "添加规则", action: addRule).disabled(newDomain == nil)
                }
            }.padding(.vertical, 8)
        }.font(.system(size: 13)).padding(.vertical, 10)
    }
    private func profilePicker(_ rule: ExternalLinkRule) -> some View {
        Picker(tr("外部链接使用的资料"), selection: Binding<UUID?>(
            get: { rule.profileID },
            set: { id in updateRules { current in
                if let index = current.firstIndex(where: { $0.domain == rule.domain }) {
                    current[index].profileID = id
                }
            } }
        )) {
            Text(tr("当前资料")).tag(nil as UUID?)
            if let id = rule.profileID, !profiles.contains(where: { $0.id == id }) {
                Text(tr("资料不可用")).tag(Optional(id))
            }
            ForEach(profiles) { profile in Text(profile.name).tag(Optional(profile.id)) }
        }.labelsHidden().frame(width: 132)
            .onAppear { profiles = (try? BrowserProfileRegistry.read()) ?? [] }
    }
    private func targetPicker(_ value: Binding<ExternalLinkDestination>) -> some View {
        Picker(tr("打开方式"), selection: value) {
            ForEach(ExternalLinkDestination.allCases) { Text(tr($0.label)).tag($0) }
        }.labelsHidden().frame(width: 190)
    }
    private func addRule() {
        guard let newDomain else { return }
        updateRules { $0.append(ExternalLinkRule(domain: newDomain, destination: .quickWindow)) }
        draftDomain = ""
    }
    private func updateRules(_ edit: (inout [ExternalLinkRule]) -> Void) {
        var updated = rules
        edit(&updated)
        preferences.values.browsing.externalLinkRules = updated.isEmpty ? nil : updated
    }
}

private struct TabAdvancedDisclosureStyle: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { configuration.isExpanded.toggle() } label: {
                HStack(spacing: 10) {
                    configuration.label
                    Spacer(minLength: 8)
                    Image(systemName: configuration.isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11, weight: .semibold)).settingsSecondaryText().accessibilityHidden(true)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tr("高级设置"))
            .accessibilityValue(tr(configuration.isExpanded ? "已展开" : "已收起"))
            .accessibilityIdentifier("tab-advanced-toggle")
            if configuration.isExpanded { configuration.content }
        }
    }
}
