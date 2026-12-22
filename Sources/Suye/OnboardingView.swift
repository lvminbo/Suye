import SwiftUI

final class OnboardingWindowController: NSWindowController, NSWindowDelegate {
    private var completion: (() -> Void)?
    init(store: BrowserStore, preferences: Preferences, completion: @escaping () -> Void) {
        self.completion = completion
        let compactQA = GestureGuideQA.minimumReducedMotion
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: compactQA ? 880 : 1040, height: compactQA ? 620 : 700),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = tr("Suye"); window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true; window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 880, height: 620)
        super.init(window: window)
        let welcome = OnboardingView(store: store, finish: { [weak self] in self?.window?.performClose(nil) }).environmentObject(preferences)
        let content = NSHostingView(rootView: welcome)
        content.safeAreaRegions = []; content.sizingOptions = []
        window.contentView = content; window.delegate = self; window.center()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
    func windowWillClose(_ notification: Notification) {
        let action = completion; completion = nil; action?()
    }
}

private enum WelcomeStep: Int, CaseIterable {
    case welcome, language, transfer, appearance, search, sites, gestures, ready
    var label: String { ["欢迎", "语言", "导入", "外观", "搜索", "常用网站", "手势", "启程"][rawValue] }
    var title: String {
        ["欢迎来到\nSuye。", "选择你的\n语言。", "带上你的\n收藏。", "选个喜欢的\n外观。", "从哪里\n开始搜索？", "把常用网站\n放在手边。", "拖一下，\n就会了。", "一切就绪。"][rawValue]
    }
    var detail: String? {
        switch self {
        case .welcome: return "拖一下，网页并排看。"
        case .language: return "选择 Suye 的界面语言，之后随时可以在设置中更改。"
        case .transfer: return "带上书签与历史，也可以稍后在设置中导入。"
        case .appearance: return "选个喜欢的颜色，侧栏会即时预览。"
        case .search: return "选择默认搜索引擎，之后随时可以更改。"
        case .sites: return "选中的网站会放在左侧栏的地址栏下方、普通标签上方。可以多选，也可以全部取消。"
        case .gestures: return "用示例练习三个手势，随时跳过，不影响你的网页。"
        case .ready: return "从其他应用打开链接时，也可以使用 Suye。"
        }
    }
}

private struct WelcomeImportSelection: Identifiable {
    let source: BrowserImportSource?
    var id: String { source?.rawValue ?? "all" }
}

struct OnboardingView: View {
    @ObservedObject var store: BrowserStore
    var finish: () -> Void
    @EnvironmentObject private var preferences: Preferences
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var motionReduced: Bool { reduceMotion || GestureGuideQA.minimumReducedMotion }
    @State private var step = WelcomeStep.welcome
    @State private var importSelection: WelcomeImportSelection?
    @State private var fileImporting = false
    @State private var lesson = GestureLesson.split
    @State private var completedLessons: Set<GestureLesson> = []
    @State private var isDefaultBrowser = false
    @State private var importedSiteChoices: [BrowserShortcut] = []
    private var dark: Bool { scheme == .dark }
    private var ink: Color { Color(nsColor: NSColor(suyeHex: dark ? "F1F2ED" : "2B302D")!) }
    private var secondary: Color { Color(nsColor: NSColor(suyeHex: dark ? "BCBFB7" : "70766D")!) }
    private var accent: Color { Color(nsColor: NSColor(suyeHex: dark ? "B8C6B8" : "526959")!) }
    private var tint: Color { Color(nsColor: NSColor(suyeHex: preferences.values.resolvedSidebarAppearance.colorHex) ?? .systemGray) }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                background
                VStack(spacing: 0) {
                    header
                    HStack(spacing: 36) {
                        VStack(alignment: .leading, spacing: step == .appearance ? 12 : step == .sites ? 16 : 22) {
                            Text(tr(step.title)).font(.system(size: step == .sites ? (geometry.size.width < 960 ? 36 : 43) : (geometry.size.width < 960 ? 43 : 51), weight: .medium, design: .serif))
                                .tracking(-1.5).lineSpacing(5).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                            if let detail = step.detail {
                                Text(tr(detail)).font(.system(size: step == .sites ? 14 : 15)).foregroundStyle(secondary)
                            }
                            if step == .sites { siteLocationPreview(height: geometry.size.height < 660 ? 170 : 206) }
                            if ![.language, .transfer, .search, .sites].contains(step) { controls.padding(.top, 4) }
                            if step == .appearance {
                                BrowserAppearancePreview(appearance: preferences.values.resolvedSidebarAppearance, theme: preferences.values.theme)
                                    .frame(height: geometry.size.height < 660 ? 215 : 240).padding(.top, 6)
                            }
                        }.frame(width: (geometry.size.width - 132) * 0.37, alignment: .leading)
                            .id(step).transition(.opacity)
                        illustration.frame(maxWidth: .infinity).id(step).transition(.opacity)
                    }.padding(.horizontal, 58).frame(maxWidth: .infinity, maxHeight: .infinity)
                    footer
                }
            }.foregroundStyle(ink)
        }
        .environment(\.locale, Locale(identifier: preferences.values.language))
        .onChange(of: step) { _, step in if step == .ready { isDefaultBrowser = DefaultBrowser.isSuye } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if step == .ready { isDefaultBrowser = DefaultBrowser.isSuye }
        }
        .sheet(item: $importSelection) { selection in BrowserImportPanel(store: store, initialSource: selection.source) }
        .sheet(isPresented: $fileImporting) { ImportPanel(store: store) }
        .onChange(of: importedSites, initial: true) { _, sites in
            var choices = importedSiteChoices
            var existing = Dictionary(uniqueKeysWithValues: choices.enumerated().map { ($0.element.url, $0.offset) })
            for site in sites {
                if let index = existing[site.url] { choices[index] = site }
                else {
                    existing[site.url] = choices.count
                    choices.append(site)
                }
            }
            importedSiteChoices = choices
        }
    }

    private var background: some View {
        ZStack {
            Color(nsColor: NSColor(suyeHex: dark ? "252624" : "F5F3EE")!)
            RadialGradient(colors: [tint.opacity(dark ? 0.10 : 0.15), .clear], center: .trailing, startRadius: 20, endRadius: 680)
            RadialGradient(colors: [Color(nsColor: NSColor(suyeHex: dark ? "777568" : "D3C6B5")!).opacity(0.15), .clear], center: .bottomLeading, startRadius: 0, endRadius: 400)
        }.ignoresSafeArea().accessibilityHidden(true)
    }
    private var header: some View {
        HStack {
            Spacer()
            Button(tr("直接开始浏览"), action: finish).buttonStyle(.plain).foregroundStyle(secondary).padding(.leading, 16)
        }.padding(.horizontal, 40).frame(height: 78)
    }
    @ViewBuilder private var controls: some View {
        switch step {
        case .welcome:
            EmptyView()
        case .language:
            VStack(spacing: 12) {
                ForEach([("zh-Hans", "简体中文", "你好"), ("en", "English", "Hello")], id: \.0) { value, name, greeting in
                    choice(selected: preferences.values.language == value, title: name) { preferences.values.language = value } content: {
                        HStack(spacing: 18) {
                            Text(greeting).font(.system(size: 20, weight: .medium, design: .serif)).frame(width: 64)
                            Text(name).font(.system(size: 16, weight: .medium))
                            Spacer(minLength: 0)
                            Image(systemName: preferences.values.language == value ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(preferences.values.language == value ? accent : secondary.opacity(0.5))
                        }.padding(.horizontal, 20).frame(height: 88)
                    }
                }
            }
        case .appearance:
            EmptyView()
        case .search:
            VStack(spacing: 12) {
                ForEach(["Google", "Bing", "百度", "DuckDuckGo"], id: \.self) { name in
                    choice(selected: preferences.values.searchEngine == name, title: name) { preferences.values.searchEngine = name } content: {
                        HStack(spacing: 10) {
                            Text(name == "百度" ? "度" : String(name.prefix(1))).font(.system(size: 22, weight: .semibold, design: .rounded)).frame(width: 40)
                            Text(name).font(.system(size: 15, weight: .medium)); Spacer(minLength: 0)
                            if preferences.values.searchEngine == name { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)) }
                        }.padding(.horizontal, 18).frame(height: 64)
                    }
                }
            }
        case .transfer:
            VStack(alignment: .leading, spacing: 20) {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    ForEach([BrowserImportSource.chrome, .safari, .arc, .edge]) { browser in
                        Button { importSelection = WelcomeImportSelection(source: browser) } label: {
                            HStack(spacing: 12) {
                                Image(nsImage: BrowserImportIcons.image(browser)).resizable().frame(width: 30, height: 30)
                                Text(browser == .chrome ? "Chrome" : browser == .edge ? "Edge" : browser.title).font(.system(size: 13, weight: .medium))
                                Spacer(minLength: 0)
                            }.padding(.horizontal, 16).frame(height: 66)
                                .background(ink.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
                                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(ink.opacity(0.12), lineWidth: 1))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel(tr("从浏览器导入") + " · " + browser.title)
                    }
                }
                HStack(spacing: 22) {
                    Button(tr("更多浏览器")) { importSelection = WelcomeImportSelection(source: nil) }
                    Button(tr("从文件导入…")) { fileImporting = true }
                }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(secondary)
                if hasImportedData {
                    Label(tr("已导入"), systemImage: "checkmark.circle.fill").font(.system(size: 12)).foregroundStyle(accent)
                }
            }
        case .sites:
            siteChoices
        case .gestures:
            VStack(alignment: .leading, spacing: 10) {
                ForEach(GestureLesson.allCases) { item in
                    choice(selected: lesson == item, title: item.title) { lesson = item } content: {
                        HStack(spacing: 12) {
                            Image(systemName: completedLessons.contains(item) ? "checkmark.circle.fill" : item.symbol)
                                .font(.system(size: 17)).frame(width: 24)
                            Text(tr(item.title)).font(.system(size: 14, weight: .medium))
                            Spacer(minLength: 0)
                        }.padding(.horizontal, 14).frame(height: 48)
                    }
                }
            }
        case .ready:
            if isDefaultBrowser {
                Label(tr("Suye 已设为默认浏览器"), systemImage: "checkmark.circle")
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(secondary)
            } else {
                Button {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Desktop-Settings.extension")!)
                } label: {
                    HStack(spacing: 16) {
                        Text(tr("设为默认浏览器…"))
                        Image(systemName: "arrow.up.right").font(.system(size: 12, weight: .semibold))
                    }.font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 18).frame(minHeight: 44)
                    .contentShape(RoundedRectangle(cornerRadius: 12))
                }.buttonStyle(WelcomeDefaultBrowserStyle(background: accent, foreground: dark ? Color(nsColor: NSColor(suyeHex: "252624")!) : .white))
            }
        }
    }
    private var siteChoices: some View {
        let sites = importedSiteChoices.isEmpty ? BrowserShortcut.suggestions : importedSiteChoices
        let rows = (sites.count + 2) / 3
        return VStack(alignment: .leading, spacing: 16) {
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                    ForEach(sites, id: \.url) { site in
                        let selected = store.hasSuggestedShortcut(site)
                        choice(selected: selected, title: site.title) { store.setSuggestedShortcut(site, selected: !selected) } content: {
                            VStack(spacing: 9) {
                                HStack {
                                    Group {
                                        if let icon = site.customIcon { ResidentIconView(icon: icon, size: 19) }
                                        else if site.mark.count <= 2 { Text(site.mark) }
                                        else { Image(systemName: site.mark) }
                                    }.font(.system(size: 19, weight: .semibold, design: .rounded))
                                    Spacer(minLength: 0)
                                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 14)).foregroundStyle(selected ? accent : secondary.opacity(0.5))
                                }
                                Text(site.importedFromArc == true ? site.title : tr(site.title))
                                    .font(.system(size: 12, weight: .medium)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                            }.padding(12).frame(height: 62)
                        }.help(site.url)
                    }
                }
            }.frame(height: CGFloat(min(288, 72 * rows - 10)))
            Text(tr("选中后立即保存，之后可在侧栏右键移除或调整。"))
                .font(.system(size: 12)).foregroundStyle(secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
    // A local illustration of the destination, kept in sync with the saved tiles.
    // Do not instantiate browser views or request website icons during onboarding.
    private func siteLocationPreview(height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(tr("选中后显示在这里"), systemImage: "arrow.down.left")
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(accent)
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 4) {
                        ForEach(0..<3) { _ in Circle().fill(ink.opacity(0.25)).frame(width: 4, height: 4) }
                        Spacer(minLength: 0)
                        Image(systemName: "sidebar.left")
                        Image(systemName: "arrow.left")
                    }.font(.system(size: 8))
                    Text("example.com").font(.system(size: 8)).lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(6)
                        .background(ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
                    ScrollView(.vertical, showsIndicators: true) {
                        if previewShortcuts.isEmpty {
                            Text(tr("选择右侧网站，在这里预览"))
                                .font(.system(size: 10)).foregroundStyle(secondary)
                                .frame(maxWidth: .infinity, minHeight: 44)
                        } else {
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 3), spacing: 5) {
                                ForEach(previewShortcuts) { site in
                                    ResidentIconView(icon: site.customIcon ?? (site.mark.count <= 2 ? .text(site.mark) : .symbol(site.mark)), size: 12)
                                        .frame(maxWidth: .infinity).frame(height: 24)
                                        .background(ink.opacity(0.09), in: RoundedRectangle(cornerRadius: 5))
                                        .help(tr(site.title))
                                }
                            }
                        }
                    }.frame(height: height < 200 ? 40 : 62).padding(6)
                        .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(accent, lineWidth: 1.5))
                    Rectangle().fill(ink.opacity(0.12)).frame(height: 1)
                    Label(tr("新标签页"), systemImage: "plus").font(.system(size: 9))
                    Label("Example Domain", systemImage: "globe").font(.system(size: 9)).foregroundStyle(secondary).lineLimit(1)
                    Spacer(minLength: 0)
                }.padding(10).frame(width: 140).background(tint.opacity(0.13))
                VStack(alignment: .leading, spacing: 10) {
                    Text("Example Domain").font(.system(size: 13, weight: .medium, design: .serif)).lineLimit(1).minimumScaleFactor(0.7)
                    Rectangle().fill(ink.opacity(0.10)).frame(height: 1)
                    ForEach(0..<5) { index in
                        Capsule().fill(ink.opacity(0.06)).frame(height: 3).padding(.trailing, index % 2 == 0 ? 0 : 14)
                    }
                    Spacer(minLength: 0)
                }.padding(14).frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(ink.opacity(0.025))
            }.frame(height: height).clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(ink.opacity(0.12), lineWidth: 1))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(tr("常用网站位置预览：左侧栏地址栏下方，普通标签上方。") + " " + previewShortcuts.map { tr($0.title) }.joined(separator: ", "))
        }
    }
    private var importedSites: [BrowserShortcut] { store.shortcuts.filter { $0.importedFromArc == true && $0.favoriteRow != true } }
    private var hasImportedData: Bool { !store.bookmarks.isEmpty || !store.history.isEmpty || !importedSiteChoices.isEmpty }
    private var previewShortcuts: [BrowserShortcut] {
        importedSiteChoices.isEmpty ? store.shortcuts.filter { $0.favoriteRow != true } : importedSites
    }
    private var continueTitle: String {
        if step == .welcome { return "开始" }
        if step == .ready { return "开始浏览" }
        if step == .transfer && !hasImportedData { return "暂不导入，继续" }
        if step == .gestures && lesson.next != nil { return "下一项" }
        return "继续"
    }
    private func choice<Content: View>(selected: Bool, title: String, action: @escaping () -> Void, @ViewBuilder content: () -> Content) -> some View {
        Button(action: action) { content().foregroundStyle(selected ? ink : secondary).frame(maxWidth: .infinity)
                .background(ink.opacity(selected ? 0.09 : 0.035), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(selected ? accent.opacity(0.7) : ink.opacity(0.10), lineWidth: selected ? 1.5 : 1))
                .contentShape(RoundedRectangle(cornerRadius: 12))
        }.buttonStyle(.plain).accessibilityLabel(tr(title))
            .accessibilityRemoveTraits(selected ? [] : .isSelected).accessibilityAddTraits(selected ? .isSelected : [])
    }
    private var footer: some View {
        HStack(spacing: 24) {
            HStack(spacing: 9) {
                ForEach(WelcomeStep.allCases, id: \.rawValue) { item in
                    Button { move(to: item) } label: {
                        Capsule().fill(item == step ? accent : ink.opacity(0.15)).frame(width: item == step ? 24 : 6, height: 6).frame(height: 30)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(tr(item.label)).accessibilityAddTraits(item == step ? .isSelected : [])
                }
            }
            Spacer()
            if step == .gestures {
                Button(tr("跳过手势引导")) { move(to: .ready) }.buttonStyle(.plain).foregroundStyle(secondary)
            }
            if step != .welcome { Button {
                if step == .gestures, let previous = lesson.previous { lesson = previous }
                else { move(to: WelcomeStep(rawValue: step.rawValue - 1)!) }
            } label: {
                Image(systemName: "arrow.left").frame(width: 36, height: 36).contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(secondary).accessibilityLabel(tr("上一步")) }
            Button {
                if step == .ready { finish() }
                else if step == .gestures, let next = lesson.next { lesson = next }
                else { move(to: WelcomeStep(rawValue: step.rawValue + 1)!) }
            } label: {
                HStack(spacing: 24) {
                    Text(tr(continueTitle))
                    Image(systemName: "arrow.right")
                }.font(.system(size: 13, weight: .semibold)).padding(.horizontal, 24).frame(height: 46)
                    .foregroundStyle(dark ? Color(nsColor: NSColor(suyeHex: "2B302D")!) : .white)
                    .background(ink, in: RoundedRectangle(cornerRadius: 12))
                    .contentShape(RoundedRectangle(cornerRadius: 12))
            }.buttonStyle(.plain).keyboardShortcut(.defaultAction)
        }.padding(.horizontal, 58).padding(.bottom, 34).padding(.top, 20)
    }
    private func move(to next: WelcomeStep) {
        withAnimation(motionReduced ? nil : .easeInOut(duration: 0.22)) { step = next }
    }
    @ViewBuilder private var illustration: some View {
        if step == .welcome {
            ZStack {
                ForEach(0..<4) { index in
                    Circle().strokeBorder(ink.opacity(0.045 + Double(index) * 0.015), lineWidth: 1)
                        .frame(width: CGFloat(210 + index * 60), height: CGFloat(210 + index * 60))
                }
                VStack(spacing: 24) {
                    if let image = ApplicationIcon.image(for: preferences.values.selectedAppIcon) {
                        Image(nsImage: image).resizable().frame(width: 184, height: 184).rotationEffect(.degrees(-7))
                            .shadow(color: .black.opacity(dark ? 0.15 : 0.10), radius: 28, x: 0, y: 20)
                    }
                }
            }.frame(height: 410).accessibilityHidden(true)
        } else if step == .appearance {
            ScrollView(.vertical, showsIndicators: false) {
                ThemeEditor(appearance: Binding(get: { preferences.values.resolvedSidebarAppearance }, set: { preferences.values.sidebarAppearance = $0 }), theme: $preferences.values.theme)
                    .frame(maxWidth: .infinity)
            }
        } else if [.language, .transfer, .search, .sites].contains(step) {
            controls
        } else if step == .gestures {
            GestureGuide(lesson: lesson) { completedLessons.insert(lesson) }.id(lesson)
        } else {
            browserPreview
        }
    }
    private var browserPreview: some View {
        BrowserAppearancePreview(appearance: preferences.values.resolvedSidebarAppearance, theme: preferences.values.theme)
            .frame(height: 330)
            .rotationEffect(.degrees(motionReduced ? 0 : -3))
    }
}

private struct WelcomeDefaultBrowserStyle: ButtonStyle {
    var background: Color
    var foreground: Color
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.foregroundStyle(foreground)
            .background(background, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).fill(foreground.opacity(configuration.isPressed ? 0.12 : 0)))
    }
}
