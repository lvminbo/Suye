import SwiftUI
import FoundationModels

struct FloatingPanelPalette {
    let rgb: ThemeRGB
    let surface: FloatingThemeSurface
    let selection: ThemeRGB
    let selectionText: ThemeTextPalette

    init(style: FloatingPanelStyle, systemScheme: ColorScheme, neutral: Bool = false, themeColor: ThemeRGB? = nil, opaque: Bool = false) {
        let background = style.safeBackground
        let panel = floatingPanelBackground(style: style, systemDark: systemScheme == .dark, neutral: neutral)
        let panelSurface = FloatingThemeSurface(color: panel, requestedOpacity: opaque ? 1 : style.safeOpacity)
        let tint = background == .custom ? panel : themeColor ?? panel
        let themedSelection = neutral ? tint.commandHighlight(against: panel) : panel.mixed(with: tint, amount: 0.46)
            .mixed(with: panelSurface.text.primary, amount: 0.16)
        rgb = panel
        surface = panelSurface
        selection = themedSelection
        selectionText = ThemeTextPalette(background: themedSelection)
    }
    var dark: Bool { surface.text.usesLightText }
    var color: Color { rgb.color }
    var foreground: Color { surface.text.primary.color }
    var background: some View { color.opacity(surface.opacity).allowsHitTesting(false) }
}
struct LinkPreviewPanel: View {
    @ObservedObject var tab: BrowserTab
    @ObservedObject var store: BrowserStore
    @ObservedObject var window: BrowserWindowState
    let webpageInsets: EdgeInsets
    var showsOrigin = false
    var themeColor: ThemeRGB? = nil
    @EnvironmentObject private var preferences: Preferences
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var dragOffset: CGFloat = 0
    @State private var summaryArticle: ReaderArticle?
    @State private var summaryRequest: UUID?
    @State private var showingSummary = false
    private var style: FloatingPanelStyle { preferences.values.resolvedPreviewPanelStyle }

    var body: some View {
        let palette = FloatingPanelPalette(style: style, systemScheme: scheme, themeColor: themeColor, opaque: reduceTransparency)
        GeometryReader { geometry in
            let webpage = CGRect(x: webpageInsets.leading, y: webpageInsets.top,
                                 width: max(0, geometry.size.width - webpageInsets.leading - webpageInsets.trailing),
                                 height: max(0, geometry.size.height - webpageInsets.top - webpageInsets.bottom))
            let originRoom: CGFloat = showsOrigin ? 18 : 0
            let area = CGRect(x: webpageInsets.trailing, y: webpage.minY + originRoom,
                              width: max(0, geometry.size.width - 2 * webpageInsets.trailing),
                              height: max(0, webpage.height - originRoom))
            let rect = style.previewFrame(in: area)
            let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
            let offset = reduceMotion ? 0 : dragOffset

            ZStack(alignment: .topLeading) {
                Color.black.opacity(style.safeDimming * (1 - min(0.8, offset / 240)))
                    .frame(width: webpage.width, height: webpage.height)
                    .contentShape(Rectangle())
                    .onTapGesture { store.close(tab.id) }
                    .gesture(dismissDrag)
                    .accessibilityHidden(true)
                    .offset(x: webpage.minX, y: webpage.minY)

                if showsOrigin {
                    Text(tab.domain).font(.system(size: 11, weight: .medium))
                        .lineLimit(1)
                        .padding(.horizontal, 9).frame(height: 18)
                        .background(palette.color.opacity(palette.surface.opacity), in: Capsule())
                        .help(tab.url)
                        .offset(x: rect.minX, y: rect.minY - 22 + offset)
                }

                WebPage(tab: tab, windowID: window.id, revision: nil)
                    .modifier(PageTranslationHost(tab: tab))
                    .overlay(alignment: .top) {
                        PageLoadingIndicator(isLoading: tab.loading && tab.failure == nil)
                            .frame(height: PageLoadingIndicator.trackHeight)
                            .allowsHitTesting(false)
                    }
                    .overlay(alignment: .topTrailing) {
                        if tab.showFind { PageFindBar(tab: tab, startsFocused: !window.showCommand).id(tab.findFocusRequest).padding(10) }
                    }
                    .frame(width: rect.width, height: rect.height)
                    .background { palette.background }
                    .clipShape(shape)
                    .overlay { shape.strokeBorder(palette.foreground.opacity(0.14)).allowsHitTesting(false) }
                    .shadow(color: .black.opacity(0.22), radius: 18, y: 7)
                    .offset(x: rect.minX, y: rect.minY + offset)
                    .accessibilityIdentifier("link-preview")

                VStack(spacing: 6) {
                    action("xmark", title: "关闭预览", palette: palette) { store.close(tab.id) }
                    action("arrow.up.left.and.arrow.down.right", title: "转为标签", palette: palette) { store.promotePreview(window) }
                    action("rectangle.split.2x1", title: "在右侧分屏打开", palette: palette) { store.splitPreview(window) }
                        .disabled((window.currentLayout?.ids.count ?? 4) >= 4)
                    if #available(macOS 26.0, *), case .available = SystemLanguageModel.default.availability,
                       AddressCopyText.isWebLink(tab.url), tab.failure == nil {
                        action("text.badge.star", title: "在本机生成摘要", palette: palette, perform: summarizePreview)
                            .disabled(tab.loading || summaryRequest != nil)
                            .popover(isPresented: $showingSummary) {
                                if let summaryArticle { ReaderSummary(article: summaryArticle) }
                            }
                    }
                }
                .offset(x: rect.maxX + FloatingPanelStyle.previewActionGap, y: rect.minY + offset)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("link-preview-actions")
                .onChange(of: tab.url) { _, _ in resetSummary() }
                .onChange(of: tab.loading) { _, loading in if loading { resetSummary() } }
                .onDisappear { resetSummary() }
            }
            .foregroundStyle(palette.foreground)
            .environment(\.colorScheme, palette.surface.text.scheme)
        }
    }

    private func resetSummary() {
        summaryRequest = nil
        showingSummary = false
        summaryArticle = nil
    }
    private func summarizePreview() {
        guard let web = tab.web, window.preview === tab, !tab.loading else { return }
        let request = UUID(), url = tab.url
        summaryRequest = request
        web.readArticle { [weak web] result in
            guard summaryRequest == request else { return }
            summaryRequest = nil
            guard let web, tab.web === web, window.preview === tab, tab.url == url, !tab.loading else { return }
            guard let article = ReaderArticle(result: result, fallbackTitle: tab.displayTitle) else {
                window.showTransientNotice(tr("未找到可用于阅读模式的正文"))
                return
            }
            summaryArticle = article
            showingSummary = true
        }
    }
    private var dismissDrag: some Gesture {
        DragGesture(minimumDistance: 10)
            .updating($dragOffset) { value, offset, _ in
                offset = max(0, value.translation.height)
            }
            .onEnded { value in
                if value.translation.height >= 80, value.translation.height > abs(value.translation.width) {
                    store.close(tab.id)
                }
            }
    }

    private func action(_ symbol: String, title: String, palette: FloatingPanelPalette, perform: @escaping () -> Void) -> some View {
        let size = FloatingPanelStyle.previewActionSize
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return iconButton(symbol, title, size: 13, width: size, height: size, weight: .medium, action: perform)
            .background(palette.color.opacity(palette.surface.opacity), in: shape)
            .overlay { shape.strokeBorder(palette.foreground.opacity(0.15)).allowsHitTesting(false) }
            .shadow(color: .black.opacity(0.13), radius: 5, y: 2)
    }
}
