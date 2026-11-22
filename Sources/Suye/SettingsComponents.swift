import SwiftUI

struct SettingsIconButton<Icon: View>: View {
    let title: String
    var selected: Bool? = nil
    let action: () -> Void
    @ViewBuilder var icon: () -> Icon

    var body: some View {
        Button(action: action) {
            icon()
                .font(.system(size: 14, weight: .medium))
                .symbolRenderingMode(.monochrome)
                .frame(minWidth: 28, minHeight: 28)
        }
        .buttonStyle(SettingsIconButtonStyle(selected: selected == true))
        .help(tr(title))
        .accessibilityLabel(tr(title))
        .accessibilityAddTraits(selected == true ? .isSelected : [])
    }
}

extension SettingsIconButton where Icon == Image {
    init(_ symbol: String, title: String, selected: Bool? = nil, action: @escaping () -> Void) {
        self.init(title: title, selected: selected, action: action) { Image(systemName: symbol) }
    }
}

private struct SettingsIconButtonStyle: ButtonStyle {
    let selected: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let palette = SettingsPalette(dark: scheme == .dark, increasedContrast: contrast == .increased)
        let fill: Color = selected || configuration.isPressed ? palette.selected : hovered && enabled ? palette.hover : .clear
        configuration.label
            .foregroundStyle(selected ? palette.accent : palette.secondary)
            .background(fill, in: RoundedRectangle(cornerRadius: 5))
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(palette.accent.opacity(contrast == .increased ? 1 : 0.55))
                }
            }
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.36)
            .onHover { hovered = $0 }
    }
}

struct SettingsIconChoices<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(spacing: 2, content: content)
            .padding(2)
            .background(SettingsPalette(dark: scheme == .dark).control, in: RoundedRectangle(cornerRadius: 7))
    }
}

struct SettingsSectionHeading: View {
    var title: String
    var symbol: String
    var detail = ""
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol).font(.system(size: 13, weight: .medium)).settingsSecondaryText()
                .frame(width: 18, height: 18).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(tr(title)).font(.system(size: 14, weight: .medium)).accessibilityAddTraits(.isHeader)
                if !detail.isEmpty { Text(tr(detail)).font(.system(size: 12)).settingsSecondaryText().fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
        }.padding(.top, 16).padding(.bottom, 4).id(title)
    }
}
struct SettingsSubnavigation<Value: Hashable>: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Binding var selection: Value
    var items: [(Value, String, String)]

    var body: some View {
        let palette = SettingsPalette(dark: scheme == .dark, increasedContrast: contrast == .increased)
        HStack(spacing: 2) {
            ForEach(items, id: \.0) { value, title, symbol in
                Button { selection = value } label: {
                    Label(tr(title), systemImage: symbol)
                        .font(.system(size: 12, weight: selection == value ? .semibold : .regular))
                        .padding(.horizontal, 9).frame(minHeight: 28)
                        .foregroundStyle(selection == value ? palette.text : palette.secondary)
                        .background(selection == value ? palette.selected : .clear, in: RoundedRectangle(cornerRadius: 5))
                        .overlay {
                            if selection == value && contrast == .increased {
                                RoundedRectangle(cornerRadius: 5).strokeBorder(palette.secondary)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == value ? .isSelected : [])
            }
        }
        .padding(2)
        .background(palette.control, in: RoundedRectangle(cornerRadius: 7))
    }
}

struct SettingsValueSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    var percent = false

    var body: some View {
        HStack(spacing: 10) {
            Text(percent ? value.formatted(.percent.precision(.fractionLength(0))) :
                    value.formatted(.number.precision(.fractionLength(0...1))) + " pt")
                .font(.system(size: 11).monospacedDigit()).settingsSecondaryText()
                .frame(width: 48, alignment: .trailing)
                .accessibilityHidden(true)
            Slider(value: $value, in: range, step: step) { Text(tr(title)) }
                .labelsHidden().controlSize(.small).frame(width: 140)
        }
    }
}

struct SettingsControlRow<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    var title: String
    var detail = ""
    var symbol: String? = nil
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 13, weight: .medium))
                        .settingsSecondaryText().frame(width: 18).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(tr(title)).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                    if !detail.isEmpty { Text(tr(detail)).font(.system(size: 12)).foregroundStyle(SettingsPalette(dark: scheme == .dark, increasedContrast: contrast == .increased).secondary).fixedSize(horizontal: false, vertical: true) }
                }.frame(maxWidth: .infinity, alignment: .leading)
                content().fixedSize(horizontal: true, vertical: false)
            }.frame(minHeight: 26).padding(.vertical, 5)
            SettingsDivider()
        }.id(title)
    }
}
