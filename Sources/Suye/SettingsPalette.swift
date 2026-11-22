import SwiftUI

// Settings use opaque surfaces so text stays readable independently of the
// browser sidebar tint, window wallpaper and Reduce Transparency preference.
struct SettingsPalette {
    var dark: Bool
    var increasedContrast = false
    private func color(_ light: UInt32, _ dark: UInt32) -> Color {
        let hex = self.dark ? dark : light
        return Color(red: Double((hex >> 16) & 255) / 255,
                     green: Double((hex >> 8) & 255) / 255,
                     blue: Double(hex & 255) / 255)
    }
    var canvas: Color { color(0xFAF9F8, 0x202020) }
    var sidebar: Color { color(0xF0EFED, 0x292929) }
    var text: Color { color(0x292827, 0xF5F5F5) }
    var secondary: Color { increasedContrast ? text : color(0x706D69, 0xA3A3A3) }
    var control: Color { color(0xFFFFFF, 0x303030) }
    var hover: Color { color(0xE7E5E2, 0x343434) }
    var selected: Color { color(0xDFDDDA, 0x424242) }
    var accent: Color { color(0x006BE6, 0x008CFF) }
    var separator: Color { color(increasedContrast ? 0x96938F : 0xDDDAD6,
                                 increasedContrast ? 0x858585 : 0x3C3C3C) }
}

struct SettingsDivider: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        SettingsPalette(dark: scheme == .dark, increasedContrast: contrast == .increased)
            .separator.frame(height: 0.5).accessibilityHidden(true)
    }
}

private struct SettingsSecondaryText: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    func body(content: Content) -> some View {
        content.foregroundStyle(SettingsPalette(dark: scheme == .dark, increasedContrast: contrast == .increased).secondary)
    }
}

extension View {
    func settingsSecondaryText() -> some View { modifier(SettingsSecondaryText()) }
}

struct SettingsActionButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        let palette = SettingsPalette(dark: scheme == .dark, increasedContrast: contrast == .increased)
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(configuration.role == .destructive ? Color.red : palette.text)
            .padding(.horizontal, 10).padding(.vertical, 5).frame(minHeight: 28)
            .background(configuration.isPressed ? palette.selected : palette.control, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(palette.separator, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 6))
            .opacity(enabled ? 1 : 0.45)
    }
}
