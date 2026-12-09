import Foundation

struct ThemeRGB: Equatable {
    let red: Double
    let green: Double
    let blue: Double

    init(_ red: Double, _ green: Double, _ blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    init(gray: Double) { self.init(gray, gray, gray) }

    init?(hex: String?) {
        guard let hex, let (red, green, blue) = BrowserColor.rgb(hex) else { return nil }
        self.init(red, green, blue)
    }

    static let black = ThemeRGB(gray: 0)
    static let white = ThemeRGB(gray: 1)

    static func windowAccent(number: Int) -> ThemeRGB {
        // Consecutive window numbers span a wide range of hues without a short repeating palette.
        let hue = 215 + Double(max(1, number) - 1) * 137.507764
        let hex = ThemeColorMath.hex(hue: hue, saturation: 0.56, lightness: 0.65)
        return ThemeRGB(hex: hex)!
    }

    private static func linear(_ channel: Double) -> Double {
        channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
    }

    static func gray(luminance: Double) -> ThemeRGB {
        ThemeRGB(gray: encoded(luminance))
    }

    private static func encoded(_ channel: Double) -> Double {
        channel <= 0.0031308 ? 12.92 * channel : 1.055 * pow(channel, 1 / 2.4) - 0.055
    }

    var luminance: Double { 0.2126 * Self.linear(red) + 0.7152 * Self.linear(green) + 0.0722 * Self.linear(blue) }

    func mixed(with color: ThemeRGB, amount: Double) -> ThemeRGB {
        ThemeRGB(red + (color.red - red) * amount, green + (color.green - green) * amount, blue + (color.blue - blue) * amount)
    }

    func mixedInLinearLight(with color: ThemeRGB, amount: Double) -> ThemeRGB {
        func blend(_ from: Double, _ to: Double) -> Double {
            Self.encoded(Self.linear(from) * (1 - amount) + Self.linear(to) * amount)
        }
        return ThemeRGB(blend(red, color.red), blend(green, color.green), blend(blue, color.blue))
    }

    func contrast(against other: ThemeRGB) -> Double {
        (max(luminance, other.luminance) + 0.05) / (min(luminance, other.luminance) + 0.05)
    }

    func iconColor(backgroundLuminance: Double, light: Bool) -> ThemeRGB {
        let ink: ThemeRGB = light ? .white : .black
        let limit = light ? 3 * (backgroundLuminance + 0.05) - 0.05 : (backgroundLuminance + 0.05) / 3 - 0.05
        let tint = minimumThemeOpacity(from: 0) { weight in
            let iconLuminance = mixedInLinearLight(with: ink, amount: weight).luminance
            return light ? iconLuminance >= limit : iconLuminance <= limit
        }
        return mixedInLinearLight(with: ink, amount: tint)
    }

    func commandHighlight(against panel: ThemeRGB) -> ThemeRGB {
        let minimum = min(red, green, blue)
        let maximum = max(red, green, blue)
        let spread = maximum - minimum
        let midpoint = panel.luminance < ThemeTextPalette.blackTextLimit ? 0.44 : 0.37
        let strength = min(1.85, 0.58 / max(spread, 0.001))
        let center = (minimum + maximum) / 2
        let fill = ThemeRGB(midpoint + (red - center) * strength,
                            midpoint + (green - center) * strength,
                            midpoint + (blue - center) * strength)
        let contrastColor = ThemeTextPalette(background: panel).primary
        let adjustment = minimumThemeOpacity(from: 0) {
            fill.mixedInLinearLight(with: contrastColor, amount: $0).contrast(against: panel) >= 3
        }
        return fill.mixedInLinearLight(with: contrastColor, amount: adjustment)
    }
}

struct ThemeTextPalette {
    static let minimum = 4.5
    static let whiteTextLimit = 1.05 / minimum - 0.05
    static let blackTextLimit = 0.05 * minimum - 0.05

    let usesLightText: Bool
    let primary: ThemeRGB
    let secondary: ThemeRGB

    init(background: ThemeRGB) {
        let light = ThemeRGB.white.contrast(against: background) >= ThemeRGB.black.contrast(against: background)
        self.init(lightText: light, leastFavorableLuminance: background.luminance)
    }

    init(lightText: Bool, leastFavorableLuminance: Double) {
        usesLightText = lightText
        primary = lightText ? .white : .black
        let limit = lightText
            ? Self.minimum * (leastFavorableLuminance + 0.05) - 0.05
            : (leastFavorableLuminance + 0.05) / Self.minimum - 0.05
        let muted = lightText ? max(0.63, min(1, limit)) : min(0.15, max(0, limit))
        secondary = ThemeRGB.gray(luminance: muted)
    }
}

struct ThemeColorRange {
    let darkest: ThemeRGB
    let brightest: ThemeRGB

    init(_ colors: [ThemeRGB]) {
        // The channel bounds also cover intermediate colors in a gradient.
        darkest = ThemeRGB(colors.map(\.red).min() ?? 0, colors.map(\.green).min() ?? 0, colors.map(\.blue).min() ?? 0)
        brightest = ThemeRGB(colors.map(\.red).max() ?? 1, colors.map(\.green).max() ?? 1, colors.map(\.blue).max() ?? 1)
    }

    private init(darkest: ThemeRGB, brightest: ThemeRGB) {
        self.darkest = darkest
        self.brightest = brightest
    }

    func overlay(_ fill: ThemeColorRange, opacity: Double) -> ThemeColorRange {
        // Reserve room for both sRGB and linear-light compositing.
        ThemeColorRange(darkest: darkest.mixed(with: fill.darkest, amount: opacity),
                        brightest: brightest.mixedInLinearLight(with: fill.brightest, amount: opacity))
    }

    func including(_ other: ThemeColorRange) -> ThemeColorRange {
        ThemeColorRange([darkest, brightest, other.darkest, other.brightest])
    }

    func worstLuminance(lightText: Bool) -> Double {
        (lightText ? brightest : darkest).luminance
    }

    static let any = ThemeColorRange([.black, .white])
}

func minimumThemeOpacity(from requested: Double, meetsContrast: (Double) -> Bool) -> Double {
    if meetsContrast(requested) { return requested }
    var lower = requested
    var upper = 1.0
    for _ in 0..<12 {
        let middle = (lower + upper) / 2
        if meetsContrast(middle) { upper = middle } else { lower = middle }
    }
    return upper
}

func floatingPanelBackground(style: FloatingPanelStyle, systemDark: Bool, neutral: Bool) -> ThemeRGB {
    let light = neutral ? ThemeRGB(0.975, 0.981, 0.992) : ThemeRGB(0.962, 0.972, 0.991)
    let dark = neutral ? ThemeRGB(0.10, 0.105, 0.12) : ThemeRGB(0.105, 0.112, 0.145)
    switch style.safeBackground {
    case .custom: return ThemeRGB(hex: style.safeColor) ?? light
    case .light: return light
    case .dark: return dark
    case .system: return systemDark ? dark : light
    }
}

struct FloatingThemeSurface {
    let opacity: Double
    let text: ThemeTextPalette

    init(color: ThemeRGB, requestedOpacity: Double) {
        let lightText = ThemeTextPalette(background: color).usesLightText
        let fill = ThemeColorRange([color])
        func worst(_ alpha: Double) -> Double {
            ThemeColorRange.any.overlay(fill, opacity: alpha).worstLuminance(lightText: lightText)
        }
        opacity = minimumThemeOpacity(from: requestedOpacity) { alpha in
            lightText ? worst(alpha) <= ThemeTextPalette.whiteTextLimit : worst(alpha) >= ThemeTextPalette.blackTextLimit
        }
        text = ThemeTextPalette(lightText: lightText, leastFavorableLuminance: worst(opacity))
    }
}

struct SidebarPalette {
    static let materialOpacity = 0.83
    static let controlTint = 0.09

    let colors: [ThemeRGB]
    let accent: ThemeRGB
    let base: ThemeRGB
    let windowTint: ThemeRGB?
    let windowTintOpacity: Double
    let shade: ThemeRGB
    let shadeOpacity: Double
    let text: ThemeTextPalette
    let emptyText: ThemeTextPalette
    let spaceIcon: ThemeRGB
    let windowIcon: ThemeRGB?
    let selection: ThemeRGB
    let selectionText: ThemeTextPalette
    let fillOpacity: Double
    let trailingOpacity: Double
    let usesThemePoints: Bool

    init(appearance: SidebarAppearance, pageColor: String?, systemDark: Bool, opaque: Bool, windowTint: ThemeRGB? = nil) {
        self.windowTint = windowTint
        let themePoints = appearance.themePoints != nil && !appearance.followPage
        usesThemePoints = themePoints
        let points = appearance.resolvedThemePoints.compactMap { ThemeRGB(hex: $0.hex) }
        let primary = ThemeRGB(hex: appearance.followPage ? pageColor ?? appearance.colorHex : appearance.colorHex)
            ?? ThemeRGB(hex: SidebarAppearance.defaultColorHex)!
        let gradient = ThemeRGB(hex: appearance.resolvedGradientColorHex) ?? primary
        let pureBlack = !appearance.followPage && (themePoints
            ? !points.isEmpty && points.allSatisfy { $0 == .black }
            : primary == .black && (!appearance.usesGradient || gradient == .black))
        let darkNeutral = ThemeRGB(0.115, 0.126, 0.152)
        let neutral = systemDark || pureBlack ? darkNeutral : ThemeRGB(0.955, 0.963, 0.981)
        base = neutral

        func darkStrength(_ color: ThemeRGB) -> Double {
            systemDark ? min(1, max(0, (0.5 - max(color.red, color.green, color.blue)) / 0.25)) : 0
        }
        func tint(_ color: ThemeRGB) -> ThemeRGB {
            if pureBlack { return .black }
            let manual = !appearance.followPage
            let strength = systemDark ? max(manual ? 0.55 : 0.32, 0.32 + 0.68 * darkStrength(color)) : manual ? 0.55 : 0.30
            let mixed = neutral.mixed(with: color, amount: strength)
            guard systemDark, manual, mixed.luminance > 0.12 else { return mixed }
            let shift = 1 - minimumThemeOpacity(from: 0) { mixed.mixed(with: neutral, amount: $0).luminance <= 0.12 }
            return neutral.mixed(with: mixed, amount: shift)
        }

        let swatches = themePoints ? points : (appearance.usesGradient ? [tint(primary), tint(gradient)] : [tint(primary)])
        colors = swatches
        let accentColor = (themePoints ? points.first : primary) ?? neutral
        accent = accentColor
        let alpha = opaque ? 1 : appearance.safeOpacity
        fillOpacity = alpha
        let tintOpacity = 0.34 * alpha
        windowTintOpacity = tintOpacity
        let trailing = pureBlack ? 1 : systemDark ? 0.87 + 0.13 * darkStrength(primary) : 0.7
        trailingOpacity = trailing

        let average = swatches.enumerated().reduce(neutral) { color, item in
            color.mixed(with: item.element, amount: 1 / Double(item.offset + 1))
        }
        let themedSample = neutral.mixed(with: average, amount: alpha)
        let sample = windowTint.map { themedSample.mixed(with: $0, amount: tintOpacity) } ?? themedSample
        let lightText = pureBlack || ThemeTextPalette(background: sample).usesLightText
        let ink: ThemeRGB = lightText ? .white : .black
        let contrastFill: ThemeRGB = lightText ? darkNeutral : .white
        shade = contrastFill

        let neutralRange = ThemeColorRange([neutral])
        var themeRange = neutralRange
        if !swatches.isEmpty {
            let fill = ThemeColorRange(swatches)
            let minimumFill = themePoints ? (swatches.count > 1 ? 0 : 1) : (appearance.usesGradient ? 1 : trailing)
            themeRange = fill.including(neutralRange.overlay(fill, opacity: minimumFill))
        }
        let materialRange = neutralRange.overlay(.any, opacity: Self.materialOpacity)
        let themedRange = materialRange.overlay(themeRange, opacity: alpha)
        let tintedRange = windowTint.map { themedRange.overlay(ThemeColorRange([$0]), opacity: tintOpacity) } ?? themedRange
        let range = tintedRange.overlay(.any, opacity: appearance.safeGrain * 0.35)

        let shadeRange = ThemeColorRange([contrastFill])
        let inkRange = ThemeColorRange([ink])
        func controlBackground(_ opacity: Double) -> ThemeColorRange {
            range.overlay(shadeRange, opacity: opacity).overlay(inkRange, opacity: Self.controlTint)
        }
        func emptyBackground(_ opacity: Double) -> ThemeColorRange {
            range.overlay(shadeRange, opacity: opacity).overlay(ThemeColorRange([.white]), opacity: 0.08)
                .overlay(inkRange, opacity: 0.045)
        }
        let correction = minimumThemeOpacity(from: 0) { opacity in
            let worst = controlBackground(opacity).including(emptyBackground(opacity)).worstLuminance(lightText: lightText)
            return ink.contrast(against: .gray(luminance: worst)) >= 4.6
        }
        shadeOpacity = correction
        let controlLuminance = controlBackground(correction).worstLuminance(lightText: lightText)
        text = ThemeTextPalette(lightText: lightText, leastFavorableLuminance: controlLuminance)
        spaceIcon = accentColor.iconColor(backgroundLuminance: controlLuminance, light: lightText)
        windowIcon = windowTint?.iconColor(backgroundLuminance: controlLuminance, light: lightText)
        emptyText = ThemeTextPalette(lightText: lightText, leastFavorableLuminance: emptyBackground(correction).worstLuminance(lightText: lightText))
        let selected = sample.mixed(with: contrastFill, amount: correction).mixed(with: ink, amount: lightText ? 0.23 : 0.14)
        selection = selected
        selectionText = ThemeTextPalette(background: selected)
    }
}
