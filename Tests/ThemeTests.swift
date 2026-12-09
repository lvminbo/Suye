import Foundation

@main
enum ThemeTests {
    static func main() throws {
        precondition(ThemePreset.pages.map(\.count) == [8,8,8,8,9])
        precondition(ThemePreset.pages[0].map { $0.swatches[0] } == ["F4EFDF","F0B8CD","E9C3E3","DA7682","EB8570","DCCE7F","5BECAD","919BB5"])
        precondition(ThemePreset.pages[2].map { $0.swatches[0] } == ["5D566A","997096","956066","9C6645","517B6C","576E75","836D5F","447464"])
        for (page, presets) in ThemePreset.pages.enumerated() {
            for preset in presets {
                let points = preset.points
                precondition(points.count == (page == 1 || page == 3 ? 3 : 1))
                precondition(points.allSatisfy(\.isValid))
                var appearance = SidebarAppearance()
                appearance.setThemePoints(points, harmony: "analogous")
                appearance.opacity = 0.3; appearance.grain = 0.9375
                let restored = try JSONDecoder().decode(SidebarAppearance.self, from: JSONEncoder().encode(appearance))
                precondition(restored == appearance && restored.resolvedThemePoints == points)
                appearance.followPage = true
                precondition(!appearance.usesGradient && appearance.resolvedThemePoints == points)
            }
        }
        print("PASS: 41 Zen presets, five pages, point counts, persistence and page-follow override")
        var legacy = try JSONDecoder().decode(SidebarAppearance.self, from: Data(#"{"colorHex":"123456","opacity":0.4,"grain":0.2,"followPage":false,"gradientEnabled":true,"gradientColorHex":"ED7181","gradientAngle":270}"#.utf8))
        precondition(legacy.themePoints == nil && legacy.resolvedThemePoints.map(\.hex) == ["123456","ED7181"])
        precondition(legacy.safeGradientAngle == 270)
        for hex in ["000000", "FFFFFF", "808080", "F4F1EA", "8F9E91"] {
            let point = ThemeColorPoint(hex: hex)
            precondition(point.isValid && point.hex == hex, "Legacy grayscale and neutral colors must retain valid editable positions")
        }
        legacy.setThemePoints(legacy.resolvedThemePoints)
        precondition(legacy.resolvedThemePoints.map(\.hex) == ["123456","ED7181"])
        legacy.setThemePoints([])
        let neutral = try JSONDecoder().decode(SidebarAppearance.self, from: JSONEncoder().encode(legacy))
        precondition(neutral.themePoints == [] && !neutral.usesGradient)
        print("PASS: legacy two-color migration preserves exact RGB; zero-point neutral theme persists")
        let primary = ThemeColorPoint(x: 0.75, y: 0.5, mode: "explicit", lightness: 0.6)
        for (algorithm, count) in [("complementary",2),("singleAnalogous",2),("splitComplementary",3),("analogous",3),("triadic",3)] {
            let points = ThemeColorMath.harmonized(Array(repeating: primary, count: count), algorithm: algorithm)
            precondition(points.first == primary && points.allSatisfy(\.isValid))
            for point in points { precondition(abs(hypot(point.x - 0.5, point.y - 0.5) - 0.25) < 0.000001) }
        }
        let complement = ThemeColorMath.harmonized([primary, primary], algorithm: "complementary")
        precondition(abs(complement[1].x - 0.25) < 0.000001 && abs(complement[1].y - 0.5) < 0.000001)
        var point = primary
        point.move(x: 100, y: -100)
        precondition(point.isValid && abs(hypot(point.x-0.5, point.y-0.5) - 0.5) < 0.000001)
        let before = point; point.move(x: .nan, y: .infinity); precondition(point == before)
        var appearance = SidebarAppearance()
        appearance.setThemePoints(Array(repeating: primary, count: 5)); precondition(appearance.resolvedThemePoints.count == 3)
        var invalid = primary; invalid.hex = "invalid"
        appearance.setThemePoints([invalid]); precondition(appearance.resolvedThemePoints.isEmpty)
        let grays = ThemePreset.pages[4].map { ThemeColorMath.hsl($0.points[0].hex) }
        precondition(grays.allSatisfy { $0.s == 0 } && grays.last!.l == 0)
        precondition(zip(grays, grays.dropFirst()).allSatisfy { $0.l >= $1.l })
        print("PASS: five harmony relationships, bounded pointer input, invalid colors, three-point cap and grayscale")

        try verifySidebarTransparency()
        for neutral in [true, false] {
            var explicit = FloatingPanelStyle.command
            explicit.background = FloatingPanelBackground.dark.rawValue
            precondition(floatingPanelBackground(style: .command, systemDark: true, neutral: neutral) ==
                         floatingPanelBackground(style: explicit, systemDark: false, neutral: neutral))
            explicit.background = FloatingPanelBackground.light.rawValue
            precondition(floatingPanelBackground(style: .command, systemDark: false, neutral: neutral) ==
                         floatingPanelBackground(style: explicit, systemDark: true, neutral: neutral))
        }
        verifyThemeContrast()
    }

    private static func verifySidebarTransparency() throws {
        let defaults = PreferencesData().resolvedSidebarAppearance
        precondition(defaults.colorHex == "9EAFCB" && defaults.safeGrain == 0.02)
        precondition(abs(defaults.backgroundTransparency - 0.24) < 0.000001)
        let saved = try JSONDecoder().decode(SidebarAppearance.self, from: Data(#"{"colorHex":"8F9E91","opacity":0.72,"grain":0.08,"followPage":false}"#.utf8))
        var preferences = PreferencesData()
        preferences.sidebarAppearance = saved
        precondition(preferences.resolvedSidebarAppearance == saved)
        preferences.sidebarAppearance = nil
        precondition(preferences.resolvedSidebarAppearance == defaults)

        var appearance = SidebarAppearance()
        appearance.opacity = 0.8
        let legacy = try JSONDecoder().decode(SidebarAppearance.self, from: JSONEncoder().encode(appearance))
        precondition(abs(legacy.backgroundTransparency - 0.2) < 0.000001)
        for transparency in [SidebarAppearance.editableTransparency.lowerBound, 0.35, SidebarAppearance.editableTransparency.upperBound] {
            appearance.backgroundTransparency = transparency
            let palette = SidebarPalette(appearance: appearance, pageColor: nil, systemDark: true, opaque: false)
            let reduced = SidebarPalette(appearance: appearance, pageColor: nil, systemDark: true, opaque: true)
            precondition(abs(palette.fillOpacity - (1 - transparency)) < 0.000001 && reduced.fillOpacity == 1)
        }
        print("PASS: default and saved sidebar themes, transparency endpoints and reduced transparency")
    }

    private static func checkText(_ text: ThemeTextPalette, on background: ThemeRGB) {
        precondition(text.primary.contrast(against: background) >= 4.49999)
        precondition(text.secondary.contrast(against: background) >= 4.49999)
    }

    private static func verifyThemeContrast() {
        for hex in ["000000", "757575", "808080", "FFFFFF", "FFED00", "FF007F", "005B4B"] {
            let color = ThemeRGB(hex: hex)!
            for opacity in [0.4, 0.8, 0.98, 1.0] {
                let surface = FloatingThemeSurface(color: color, requestedOpacity: opacity)
                precondition(surface.opacity >= opacity && surface.opacity <= 1)
                for underlay in [ThemeRGB.black, .white] {
                    checkText(surface.text, on: underlay.mixed(with: color, amount: surface.opacity))
                    checkText(surface.text, on: underlay.mixedInLinearLight(with: color, amount: surface.opacity))
                }
            }
        }
        let gray = ThemeRGB(hex: "808080")!
        for tint in [gray, ThemeRGB(hex: SidebarAppearance.defaultColorHex)!, ThemeRGB(hex: "0AE550")!] {
            for dark in [false, true] {
                let panel = floatingPanelBackground(style: .command, systemDark: dark, neutral: true)
                let selection = tint.commandHighlight(against: panel)
                precondition(selection.contrast(against: panel) >= 3)
                checkText(ThemeTextPalette(background: selection), on: selection)
            }
        }
        let grayPanel = FloatingThemeSurface(color: gray, requestedOpacity: 0.4)
        precondition(grayPanel.opacity > 0.4 && !grayPanel.text.usesLightText)
        precondition(ThemeTextPalette(background: gray).primary.contrast(against: gray) > 5.3)

        let stressPoints = [["757575"], ["101010", "F9F2E8"], ["192645", "FFE170", "0AE550"], []]
        let pointSets = ThemePreset.pages.flatMap { $0 }.map(\.points)
            + stressPoints.map { $0.map { ThemeColorPoint(hex: $0) } }
        for (index, points) in pointSets.enumerated() {
            var appearance = SidebarAppearance()
            appearance.setThemePoints(points)
            appearance.grain = 0.9375
            for opacity in [0.0, 0.3, 0.65, 0.8, 1.0] {
                appearance.opacity = opacity
                for dark in [false, true] {
                    verifySidebar(appearance, systemDark: dark, opaque: false)
                    verifySidebar(appearance, systemDark: dark, opaque: true)
                    verifySidebar(appearance, systemDark: dark, opaque: false, windowTint: .windowAccent(number: index + 1))
                }
            }
        }
        var webpage = SidebarAppearance()
        webpage.followPage = true
        for color in ["000000", "8F9E91", "FFFFFF"] {
            verifySidebar(webpage, pageColor: color, systemDark: false, opaque: false)
            verifySidebar(webpage, pageColor: color, systemDark: true, opaque: true)
        }
        for dark in [false, true] {
            verifySidebar(SidebarAppearance(), systemDark: dark, opaque: false)
            verifySidebar(SidebarAppearance(), systemDark: dark, opaque: true)
        }
        let windowAccents = (1...12).map { ThemeRGB.windowAccent(number: $0) }
        for (index, accent) in windowAccents.enumerated() {
            precondition(!windowAccents.prefix(index).contains(accent), "Typical groups of windows have distinct colors")
            verifySidebar(SidebarAppearance(), systemDark: index.isMultiple(of: 2), opaque: true, windowTint: accent)
        }
        print("PASS: window colors and sidebar, selection, empty state and floating-panel contrast across themes")
    }

    private static func verifySidebar(_ appearance: SidebarAppearance, pageColor: String? = nil, systemDark: Bool, opaque: Bool,
                                      windowTint: ThemeRGB? = nil) {
        let palette = SidebarPalette(appearance: appearance, pageColor: pageColor, systemDark: systemDark,
                                     opaque: opaque, windowTint: windowTint)
        checkText(palette.selectionText, on: palette.selection)
        let swatches = palette.colors.isEmpty ? [palette.base] : palette.colors
        let mayFade = palette.usesThemePoints ? swatches.count != 1 : !appearance.usesGradient
        let minimum = palette.usesThemePoints ? 0 : palette.trailingOpacity
        let opacities = mayFade ? [minimum, 1] : [1]
        for linear in [false, true] {
            func blend(_ base: ThemeRGB, _ color: ThemeRGB, _ opacity: Double) -> ThemeRGB {
                linear ? base.mixedInLinearLight(with: color, amount: opacity) : base.mixed(with: color, amount: opacity)
            }
            for endpoint in [ThemeRGB.black, .white] {
                let material = blend(palette.base, endpoint, opaque ? 0 : SidebarPalette.materialOpacity)
                for swatch in swatches {
                    for opacity in opacities {
                        let theme = blend(palette.base, swatch, opacity)
                        let colored = blend(material, theme, palette.fillOpacity)
                        let tinted = palette.windowTint.map { blend(colored, $0, palette.windowTintOpacity) } ?? colored
                        let textured = blend(tinted, endpoint, appearance.safeGrain * 0.35)
                        let background = blend(textured, palette.shade, palette.shadeOpacity)
                        checkText(palette.text, on: background)
                        let controlBackground = blend(background, palette.text.primary, SidebarPalette.controlTint)
                        checkText(palette.text, on: controlBackground)
                        precondition(palette.spaceIcon.contrast(against: background) >= 3)
                        precondition(palette.spaceIcon.contrast(against: controlBackground) >= 3)
                        if let icon = palette.windowIcon {
                            precondition(icon.contrast(against: background) >= 3)
                            precondition(icon.contrast(against: controlBackground) >= 3)
                        }
                        let empty = blend(background, .white, 0.08)
                        checkText(palette.emptyText, on: blend(empty, palette.emptyText.primary, 0.045))
                    }
                }
            }
        }
    }
}
