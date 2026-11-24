import SwiftUI

struct SettingsCategory: Identifiable {
    let title: String
    let symbol: String
    let color: Color
    var id: String { title }

    static let all: [SettingsCategory] = [
        .init(title: "通用", symbol: "gearshape.fill", color: Color(white: 0.56)),
        .init(title: "外观", symbol: "circle.lefthalf.filled", color: Color(red: 0.39, green: 0.33, blue: 0.91)),
        .init(title: "标签", symbol: "sidebar.left", color: Color(red: 0.16, green: 0.67, blue: 0.75)),
        .init(title: "笔记", symbol: "book.closed.fill", color: Color(red: 0.26, green: 0.49, blue: 0.68)),
        .init(title: "输入弹层", symbol: "text.cursor", color: Color(red: 0.38, green: 0.42, blue: 0.91)),
        .init(title: "链接预览", symbol: "rectangle.on.rectangle", color: Color(red: 0.30, green: 0.50, blue: 0.80)),
        .init(title: "搜索", symbol: "magnifyingglass", color: Color(red: 0.02, green: 0.51, blue: 1)),
        .init(title: "扩展", symbol: "puzzlepiece.extension.fill", color: Color(red: 0.66, green: 0.33, blue: 0.90)),
        .init(title: "网站设置", symbol: "globe", color: Color(red: 0.15, green: 0.57, blue: 0.71)),
        .init(title: "语言", symbol: "character.bubble", color: Color(red: 0.44, green: 0.49, blue: 0.70)),
        .init(title: "隐私与安全", symbol: "checkmark.shield.fill", color: Color(red: 0.07, green: 0.62, blue: 0.49)),
        .init(title: "下载", symbol: "arrow.down.to.line", color: Color(red: 0.92, green: 0.44, blue: 0.16)),
        .init(title: "快捷键", symbol: "keyboard", color: Color(red: 0.85, green: 0.31, blue: 0.65)),
    ]
}

struct SettingsCategoryIcon: View {
    let category: SettingsCategory
    var size: CGFloat = 28
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        Image(systemName: category.symbol)
            .font(.system(size: size * 0.48, weight: .semibold))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(category.color, in: RoundedRectangle(cornerRadius: size * 0.25, style: .continuous))
            .overlay {
                if contrast == .increased {
                    RoundedRectangle(cornerRadius: size * 0.25, style: .continuous)
                        .strokeBorder(.white.opacity(0.7), lineWidth: 1)
                }
            }
            .accessibilityHidden(true)
    }
}

struct SettingsNavigationRow: View {
    let category: SettingsCategory
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                SettingsCategoryIcon(category: category, size: 20)
                Text(tr(category.title)).font(.system(size: 13, weight: selected ? .medium : .regular))
                Spacer(minLength: 0)
            }
            .foregroundStyle(SettingsPalette(dark: scheme == .dark).text)
            .padding(.horizontal, 8).padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            // The expanded label, including its empty trailing area, is the hit target.
            .contentShape(Rectangle())
        }
        .buttonStyle(SettingsNavigationButtonStyle(selected: selected, hovered: hovered,
                                                  palette: SettingsPalette(dark: scheme == .dark, increasedContrast: contrast == .increased)))
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovered)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: selected)
        .accessibilityLabel(tr(category.title))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("settings-category-" + category.title)
    }
}

private struct SettingsNavigationButtonStyle: ButtonStyle {
    let selected: Bool
    let hovered: Bool
    let palette: SettingsPalette
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                RoundedRectangle(cornerRadius: 7)
                    .fill(selected ? palette.selected : hovered ? palette.hover : .clear)
                    .overlay {
                        if selected && palette.increasedContrast {
                            RoundedRectangle(cornerRadius: 7).strokeBorder(palette.text, lineWidth: 1)
                        }
                    }
            }
            .opacity(configuration.isPressed ? 0.78 : 1)
    }
}
