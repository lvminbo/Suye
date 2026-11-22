import SwiftUI

struct FloatingPanelPalette {
    let rgb: ThemeRGB
    let surface: FloatingThemeSurface
    let selection: ThemeRGB
    let selectionText: ThemeTextPalette

    init(style: FloatingPanelStyle, systemScheme: ColorScheme, neutral: Bool = false, themeColor: ThemeRGB? = nil, opaque: Bool = false) {
        let background = style.safeBackground
        let prefersDark = background == .dark || (background == .system && systemScheme == .dark)
        let base = neutral ? ThemeRGB(gray: prefersDark ? 0.15 : 0.98)
            : prefersDark ? ThemeRGB(0.13, 0.14, 0.18) : ThemeRGB(0.98, 0.975, 0.995)
        let panel: ThemeRGB
        if background == .custom {
            panel = ThemeRGB(hex: style.safeColor) ?? base
        } else if background == .system, let themeColor {
            panel = base.mixed(with: themeColor, amount: 0.16)
        } else {
            panel = base
        }
        let panelSurface = FloatingThemeSurface(color: panel, requestedOpacity: opaque ? 1 : style.safeOpacity)
        let tint = background == .custom ? panel : themeColor ?? panel
        let themedSelection = panel.mixed(with: tint, amount: 0.46)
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
    var themeColor: ThemeRGB? = nil
    @EnvironmentObject private var preferences: Preferences
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private var style: FloatingPanelStyle { preferences.values.resolvedPreviewPanelStyle }
    var body: some View {
        let palette = FloatingPanelPalette(style: style, systemScheme: scheme, themeColor: themeColor, opaque: reduceTransparency)
        GeometryReader { geometry in
            let rect = style.frame(in: geometry.size)
            ZStack(alignment: .topLeading) {
                Color.black.opacity(style.safeDimming).contentShape(Rectangle()).onTapGesture { store.close(tab.id) }
                VStack(spacing: 0) {
                    HStack {
                        Text(tab.domain).font(.system(size: 12)).foregroundStyle(palette.surface.text.secondary.color).lineLimit(1)
                        Spacer(minLength: 8)
                        Button(tr("转为标签")) { store.promotePreview(window) }
                        Button(tr("在右侧分屏打开")) { store.splitPreview(window) }.disabled((window.currentLayout?.ids.count ?? 4) >= 4)
                        iconButton("xmark", "关闭预览") { store.close(tab.id) }
                    }.padding(12)
                    Rectangle().fill(.primary.opacity(0.08)).frame(height: TabDropGeometry.stackedDividerHeight)
                        .overlay { PageLoadingIndicator(isLoading: tab.loading && tab.failure == nil) }
                    WebPage(tab: tab, windowID: window.id, revision: window.presentationRevision)
                        .overlay(alignment: .topTrailing) { if tab.showFind { PageFindBar(tab: tab).id(tab.findFocusRequest).padding(10) } }
                }.frame(width: rect.width, height: rect.height)
                    .foregroundStyle(palette.foreground).background { palette.background }
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(palette.foreground.opacity(0.10)))
                    .shadow(color: .black.opacity(0.22), radius: 24, y: 10)
                    .environment(\.colorScheme, palette.surface.text.scheme)
                    .position(x: rect.midX, y: rect.midY)
            }
        }
    }
}
