import SwiftUI

// A native, read-only sample. It shares the browser's backdrop renderer and
// never creates a web view, navigates, or touches the user's open tabs.
struct BrowserAppearancePreview: View {
    var appearance: SidebarAppearance
    var theme: String
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private var scheme: ColorScheme { theme == "dark" ? .dark : theme == "light" ? .light : systemScheme }
    private var palette: SidebarPalette {
        SidebarPalette(appearance: appearance, pageColor: "F4F6F8", systemDark: scheme == .dark, opaque: reduceTransparency)
    }
    private var value: String {
        (appearance.followPage ? tr("跟随网页主色") + " · #F4F6F8" : appearance.resolvedThemePoints.map { "#" + $0.hex }.joined(separator: ", "))
            + " · " + tr("背景透明度") + " " + appearance.backgroundTransparency.formatted(.percent.precision(.fractionLength(0)))
            + " · " + tr("颗粒") + " \(Int(appearance.safeGrain * 100))%"
    }
    var body: some View {
        let palette = self.palette
        GeometryReader { geometry in
            HStack(spacing: 0) {
                sidebar(palette).frame(width: min(148, max(104, geometry.size.width * 0.44)))
                    .foregroundStyle(palette.text.primary.color).environment(\.colorScheme, palette.text.scheme)
                page(compact: geometry.size.height < 340).padding(.vertical, 5).padding(.trailing, 5)
            }
            .background { SidebarBackdrop(appearance: appearance, palette: palette, isPreview: true) }
            .environment(\.colorScheme, scheme)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("浏览器外观预览"))
        .accessibilityValue(value)
    }
    private func sidebar(_ palette: SidebarPalette) -> some View {
        let ink = palette.text.primary.color
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                ForEach([Color.red, .yellow, .green], id: \.self) { color in Circle().fill(color.opacity(0.85)).frame(width: 5, height: 5) }
                Spacer(minLength: 3)
                Image(systemName: "sidebar.left")
                Image(systemName: "arrow.left").padding(.leading, 3)
            }.font(.system(size: 8)).frame(height: 13)
            Text("developer.mozilla.org").font(.system(size: 8, weight: .medium)).lineLimit(1)
                .padding(.horizontal, 6).frame(maxWidth: .infinity, alignment: .leading).frame(height: 21)
                .background(ink.opacity(0.055), in: RoundedRectangle(cornerRadius: 6))
            HStack(spacing: 5) {
                ForEach(["globe", "book.closed", "music.note"], id: \.self) { symbol in
                    Image(systemName: symbol).font(.system(size: 10)).frame(maxWidth: .infinity).frame(height: 24)
                        .background(ink.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
                }
            }.padding(.vertical, 2)
            Rectangle().fill(ink.opacity(0.12)).frame(height: 0.5)
            Label(tr("新标签页"), systemImage: "plus").font(.system(size: 8)).foregroundStyle(palette.text.secondary.color).padding(.vertical, 2)
            tab("CSS grid layout", symbol: "doc.text", selected: true, palette: palette)
            tab("Web APIs", symbol: "curlybraces", selected: false, palette: palette)
            Spacer(minLength: 0)
            HStack { Image(systemName: "arrow.down.to.line"); Spacer(); Image(systemName: "ellipsis") }.font(.system(size: 8)).opacity(0.6)
        }.padding(8)
    }
    private func tab(_ title: String, symbol: String, selected: Bool, palette: SidebarPalette) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 8)).opacity(0.7)
            Text(title).font(.system(size: 8, weight: selected ? .medium : .regular)).lineLimit(1)
            Spacer(minLength: 0)
            if selected { Image(systemName: "xmark").font(.system(size: 6)).opacity(0.5) }
        }.padding(.horizontal, 6).frame(height: 22)
            .foregroundStyle((selected ? palette.selectionText : palette.text).primary.color)
            .background(selected ? palette.selection.color : .clear, in: RoundedRectangle(cornerRadius: 6))
    }
    private func page(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 10) {
            HStack(spacing: 3) {
                Text("MDN").font(.system(size: 11, weight: .bold, design: .monospaced))
                Spacer(minLength: 0)
                Image(systemName: "magnifyingglass").font(.system(size: 8))
            }
            Rectangle().fill(Color.primary.opacity(0.1)).frame(height: 0.5)
            if !compact { Text("CSS").font(.system(size: 7, weight: .medium)).foregroundStyle(.secondary) }
            Text("CSS grid\nlayout").font(.system(size: compact ? 16 : 18, weight: .semibold)).tracking(-0.5).fixedSize(horizontal: false, vertical: true)
            Text("A flexible way to arrange content on the web.").font(.system(size: 8)).foregroundStyle(.secondary).lineLimit(compact ? 2 : 3)
            HStack(spacing: 4) {
                ForEach(0..<3) { _ in RoundedRectangle(cornerRadius: 3).fill(Color.blue.opacity(0.14)) }
            }.frame(height: compact ? 26 : 32)
            if !compact { ForEach(0..<2) { index in
                RoundedRectangle(cornerRadius: 2).fill(Color.primary.opacity(0.08)).frame(height: 3).padding(.trailing, index == 0 ? 0 : 16)
            } }
            Spacer(minLength: 0)
        }.padding(compact ? 10 : 12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .foregroundStyle(scheme == .dark ? Color(white: 0.9) : Color(white: 0.15))
            .background(scheme == .dark ? Color(white: 0.12) : Color(white: 0.99), in: RoundedRectangle(cornerRadius: 8))
    }
}
