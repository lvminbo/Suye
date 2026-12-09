import SwiftUI

extension NSColor {
    convenience init?(suyeHex: String) {
        guard let (r,g,b) = BrowserColor.rgb(suyeHex) else { return nil }
        self.init(srgbRed: r, green: g, blue: b, alpha: 1)
    }
    var suyeHex: String {
        let color = usingColorSpace(.sRGB) ?? .systemPurple
        return String(format: "%02X%02X%02X", Int(round(color.redComponent * 255)), Int(round(color.greenComponent * 255)), Int(round(color.blueComponent * 255)))
    }
}
extension ThemeRGB {
    var color: Color { Color(red: red, green: green, blue: blue) }
    var nsColor: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: 1) }
}

extension ThemeTextPalette {
    var scheme: ColorScheme { usesLightText ? .dark : .light }
}

private struct SidebarPaletteKey: EnvironmentKey {
    static let defaultValue: SidebarPalette? = nil
}
extension EnvironmentValues {
    var sidebarPalette: SidebarPalette? {
        get { self[SidebarPaletteKey.self] }
        set { self[SidebarPaletteKey.self] = newValue }
    }
}

struct SidebarBackdrop: View {
    var appearance: SidebarAppearance
    var palette: SidebarPalette
    var isPreview = false

    private var gradientStart: UnitPoint {
        let radians = appearance.safeGradientAngle * .pi / 180
        return UnitPoint(x: 0.5 - sin(radians) * 0.5, y: 0.5 - cos(radians) * 0.5)
    }

    var body: some View {
        ZStack {
            if palette.fillOpacity < 1 {
                if isPreview {
                    // Give the preview a visible backdrop inside the opaque settings window.
                    LinearGradient(colors: [Color(red: 0.29, green: 0.47, blue: 0.49), Color(red: 0.65, green: 0.54, blue: 0.45)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                } else {
                    SidebarMaterial()
                }
                palette.base.color.opacity(1 - SidebarPalette.materialOpacity)
            }
            ZStack {
                palette.base.color
                if palette.usesThemePoints {
                    ThemeGradientSurface(colors: palette.colors.map(\.color))
                } else if let first = palette.colors.first {
                    LinearGradient(colors: [first.color, palette.colors.dropFirst().first?.color ?? first.color.opacity(palette.trailingOpacity)],
                                   startPoint: appearance.usesGradient ? gradientStart : .topLeading,
                                   endPoint: appearance.usesGradient ? UnitPoint(x: 1 - gradientStart.x, y: 1 - gradientStart.y) : .bottomTrailing)
                }
            }.compositingGroup().opacity(palette.fillOpacity)
            if let windowTint = palette.windowTint {
                windowTint.color.opacity(palette.windowTintOpacity)
            }
            if appearance.safeGrain > 0 {
                Image(nsImage: GrainTexture.image).resizable(resizingMode: .tile).interpolation(.none)
                    .blendMode(.softLight).opacity(appearance.safeGrain * 0.35)
            }
            palette.shade.color.opacity(palette.shadeOpacity)
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct ThemeGradientSurface: View {
    var colors: [Color]
    var body: some View {
        GeometryReader { geometry in
            let radius = hypot(geometry.size.width, geometry.size.height)
            ZStack {
                if colors.count == 1 { colors[0] }
                else if colors.count == 2 {
                    LinearGradient(stops: [.init(color: colors[1], location: 0.3), .init(color: colors[1].opacity(0.22), location: 1)], startPoint: .bottomLeading, endPoint: .topTrailing)
                    LinearGradient(stops: [.init(color: colors[0], location: 0.3), .init(color: colors[0].opacity(0.22), location: 1)], startPoint: .topTrailing, endPoint: .bottomLeading)
                } else if colors.count == 3 {
                    RadialGradient(stops: [.init(color: colors[0], location: 0.1), .init(color: .clear, location: 0.7)], center: .topLeading, startRadius: 0, endRadius: radius)
                    RadialGradient(colors: [colors[1], .clear], center: UnitPoint(x: 0.95, y: 0), startRadius: 0, endRadius: radius * 0.75)
                    LinearGradient(stops: [.init(color: colors[2], location: 0.1), .init(color: .clear, location: 0.8)], startPoint: UnitPoint(x: 0.54, y: 1), endPoint: UnitPoint(x: 0.46, y: 0))
                } else { Color.clear }
            }.frame(width: geometry.size.width, height: geometry.size.height)
        }
    }
}
private struct SidebarMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView(); view.material = .sidebar; view.blendingMode = .behindWindow; view.state = .active; return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}
enum GrainTexture {
    // One small, deterministic tile; no timers or per-frame random drawing.
    static let image: NSImage = {
        let size = 128
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: size * 4, bitsPerPixel: 32)!
        var seed: UInt32 = 87241
        if let bytes = bitmap.bitmapData {
            for i in 0..<(size * size) {
                seed = 1664525 &* seed &+ 1013904223
                let value = UInt8(seed >> 24)
                bytes[i*4] = value; bytes[i*4+1] = value; bytes[i*4+2] = value; bytes[i*4+3] = 255
            }
        }
        let image = NSImage(size: NSSize(width: size, height: size)); image.addRepresentation(bitmap); return image
    }()
}
struct ShortcutSurface: ViewModifier {
    var selected = false
    var pageColor: String? = nil
    var hoveredOverride: Bool? = nil
    var pressed = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.sidebarPalette) private var sidebarPalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    private var isHovered: Bool { hoveredOverride ?? hovered }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 8, style: .continuous) }
    func body(content: Content) -> some View {
        Group {
            if let palette = TabPagePalette(pageColor) {
                content.foregroundStyle(palette.foreground).environment(\.colorScheme, palette.scheme)
                    .background {
                        shape.fill(palette.background)
                        shape.fill(palette.interactionTint.opacity(pressed ? 0.10 : isHovered ? 0.06 : 0))
                    }
                    .overlay(shape.strokeBorder(palette.foreground.opacity(selected ? 0.55 : isHovered ? 0.28 : 0.08), lineWidth: selected ? 1.5 : 0.5).allowsHitTesting(false))
            } else if selected, let sidebarPalette {
                content.foregroundStyle(sidebarPalette.selectionText.primary.color)
                    .environment(\.colorScheme, sidebarPalette.selectionText.scheme)
                    .background(sidebarPalette.selection.color, in: shape)
                    .overlay(shape.strokeBorder(sidebarPalette.selectionText.primary.color.opacity(0.18), lineWidth: 1).allowsHitTesting(false))
            } else if let sidebarPalette {
                content.background(sidebarPalette.text.primary.color.opacity(pressed ? 0.09 : isHovered ? 0.07 : 0.045), in: shape)
            } else {
                let base = selected ? 0.16 : scheme == .dark ? 0.085 : 0.06
                content.background(.primary.opacity(base + (pressed ? 0.075 : isHovered ? 0.04 : 0)), in: shape)
                    .overlay { if selected { shape.strokeBorder(.primary.opacity(0.14), lineWidth: 1).allowsHitTesting(false) } }
            }
        }.contentShape(Rectangle())
            .onHover { if hoveredOverride == nil { hovered = $0 } }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: pressed)
    }
}

// Page colors are opaque so text contrast is independent of sidebar material.
struct TabPagePalette {
    let background: Color
    let foreground: Color
    let scheme: ColorScheme
    let interactionTint: Color
    init?(_ hex: String?) {
        guard let color = ThemeRGB(hex: hex) else { return nil }
        let text = ThemeTextPalette(background: color)
        background = color.color
        foreground = text.primary.color
        scheme = text.scheme
        let luminance = color.luminance
        let dark = text.usesLightText
        // Keep hover visible at pure white/black, while moving borderline
        // colors away from the foreground's contrast threshold.
        interactionTint = dark ? (luminance < 0.10 ? .white : .black) : (luminance > 0.30 ? .black : .white)
    }
}
struct TabRowSurface: ViewModifier {
    var hex: String?
    var selected: Bool
    var hovered: Bool
    var dragging: Bool
    var lifted = false
    @Environment(\.sidebarPalette) private var sidebarPalette
    @ViewBuilder func body(content: Content) -> some View {
        if let palette = TabPagePalette(hex) {
            content.foregroundStyle(palette.foreground).environment(\.colorScheme, palette.scheme)
                .background(dragging ? .clear : palette.background, in: RoundedRectangle(cornerRadius: 8))
                .overlay { if !dragging { RoundedRectangle(cornerRadius: 8).strokeBorder(palette.foreground.opacity(selected ? 0.55 : hovered ? 0.28 : 0.08), lineWidth: selected ? 1.5 : 0.5) } }
        } else if lifted {
            content.background(Color(nsColor: selected ? .selectedContentBackgroundColor : .windowBackgroundColor).opacity(selected ? 0.18 : 0.96), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.10)))
        } else if selected, !dragging, let sidebarPalette {
            content.foregroundStyle(sidebarPalette.selectionText.primary.color)
                .environment(\.colorScheme, sidebarPalette.selectionText.scheme)
                .background(sidebarPalette.selection.color, in: RoundedRectangle(cornerRadius: 8))
        } else {
            content.background(dragging ? Color.clear : Color.primary.opacity(selected ? 0.09 : hovered ? 0.045 : 0), in: RoundedRectangle(cornerRadius: 8))
        }
    }
}
