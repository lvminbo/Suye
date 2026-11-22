import SwiftUI

struct AppearanceModePicker: View {
    @Binding var selection: String
    private let modes = [("system", "跟随系统"), ("light", "浅色"), ("dark", "深色")]

    var body: some View {
        HStack(spacing: 18) {
            Text(tr("外观模式")).font(.system(size: 13))
            Spacer(minLength: 8)
            HStack(spacing: 16) {
                ForEach(modes, id: \.0) { mode in
                    let selected = selection == mode.0
                    Button { selection = mode.0 } label: {
                        AppearanceModeThumbnail(mode: mode.0)
                            .frame(width: 80, height: 60)
                            .clipShape(RoundedRectangle(cornerRadius: 11))
                            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(selected ? Color(red: 0.48, green: 0.72, blue: 0.93) : .primary.opacity(0.12), lineWidth: selected ? 2.5 : 1))
                            .contentShape(RoundedRectangle(cornerRadius: 11))
                    }
                    .buttonStyle(.plain)
                    .help(tr(mode.1))
                    .accessibilityLabel(tr(mode.1))
                    .accessibilityValue(tr(selected ? "已选择" : "未选择"))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("appearance-mode-" + mode.0)
                }
            }
        }
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) { SettingsDivider() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tr("外观模式"))
    }
}

private struct AppearanceModeThumbnail: View {
    var mode: String

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 140, y: size.height / 100)
            drawWindow(in: context, dark: mode == "dark")
            if mode == "system" {
                var darkHalf = context
                darkHalf.clip(to: Path(CGRect(x: 70, y: 0, width: 70, height: 100)))
                drawWindow(in: darkHalf, dark: true)
            }
        }.accessibilityHidden(true)
    }

    private func drawWindow(in context: GraphicsContext, dark: Bool) {
        let background = dark ? Color(white: 0.13) : Color(white: 0.96)
        let page = dark ? Color(white: 0.065) : Color.white
        let sidebar = dark ? Color(white: 0.23) : Color(white: 0.94)
        let line = dark ? Color(white: 0.34) : Color(white: 0.87)
        let blue = Color(red: 0.36, green: 0.65, blue: 0.89)
        let window = CGRect(x: 13, y: 12, width: 114, height: 76)
        let outline = Path(roundedRect: window, cornerRadius: 7)
        context.fill(Path(CGRect(x: 0, y: 0, width: 140, height: 100)), with: .color(background))
        var shadow = context
        shadow.addFilter(.shadow(color: .black.opacity(dark ? 0.2 : 0.12), radius: 3, y: 3))
        shadow.fill(outline, with: .color(page))
        var content = context
        content.clip(to: outline)
        content.fill(Path(CGRect(x: 13, y: 12, width: 22, height: 76)), with: .color(sidebar))
        content.stroke(Path(CGRect(x: 35, y: 12, width: 0, height: 76)), with: .color(line.opacity(0.6)), lineWidth: 0.7)
        content.draw(Text(Image(systemName: "sidebar.left")).font(.system(size: 8)).foregroundColor(dark ? .gray : Color(white: 0.55)), at: CGPoint(x: 24, y: 23))
        // Abstract page content keeps the light/dark comparison legible at a glance.
        for (x, y, width, highlighted) in [(67.0, 21.0, 52.0, true), (43, 32, 52, false), (43, 39, 40, false), (43, 46, 62, false), (52, 56, 67, true), (79, 63, 40, true)] {
            content.fill(Path(roundedRect: CGRect(x: x, y: y, width: width, height: 3), cornerRadius: 1.5), with: .color(highlighted ? blue : line))
        }
        content.stroke(Path(roundedRect: CGRect(x: 41, y: 73, width: 79, height: 11), cornerRadius: 5.5), with: .color(line), lineWidth: 0.7)
        content.fill(Path(ellipseIn: CGRect(x: 111, y: 76, width: 5, height: 5)), with: .color(blue))
        context.stroke(outline, with: .color(dark ? Color.white.opacity(0.06) : Color.black.opacity(0.12)), lineWidth: 0.7)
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
        }.padding(.top, 16).padding(.bottom, 6).id(title)
    }
}
struct SettingsSubnavigation: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Binding var selection: String
    var items: [(String, String)]
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: items.count), spacing: 4) {
            ForEach(items, id: \.0) { item in
                Button { selection = item.0 } label: {
                    HStack(spacing: 5) {
                        Image(systemName: item.1).font(.system(size: 12)).accessibilityHidden(true)
                        Text(tr(item.0)).font(.system(size: 12, weight: selection == item.0 ? .semibold : .regular))
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }.frame(maxWidth: .infinity, minHeight: 32).padding(.horizontal, 6).padding(.vertical, 4)
                        .foregroundStyle(selection == item.0 ? SettingsPalette(dark: scheme == .dark).text : SettingsPalette(dark: scheme == .dark, increasedContrast: contrast == .increased).secondary)
                        .background(selection == item.0 ? SettingsPalette(dark: scheme == .dark).selected : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(tr(item.0)).accessibilityAddTraits(selection == item.0 ? .isSelected : [])
            }
        }.padding(.bottom, 8)
    }
}
struct SettingsControlRow<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    var title: String
    var detail = ""
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(tr(title)).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                    if !detail.isEmpty { Text(tr(detail)).font(.system(size: 12)).foregroundStyle(SettingsPalette(dark: scheme == .dark, increasedContrast: contrast == .increased).secondary).fixedSize(horizontal: false, vertical: true) }
                }.frame(maxWidth: .infinity, alignment: .leading)
                content().fixedSize(horizontal: true, vertical: false)
            }.frame(minHeight: 24).padding(.vertical, 10)
            SettingsDivider()
        }.id(title)
    }
}
