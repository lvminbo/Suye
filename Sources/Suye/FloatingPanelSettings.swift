import SwiftUI

struct FloatingPanelSettings: View {
    @ObservedObject var preferences: Preferences
    let kind: FloatingPanelSettingsKind
    @Environment(\.colorScheme) private var scheme
    private var command: Bool { kind == .addressInput }
    private var style: Binding<FloatingPanelStyle> {
        Binding(get: { command ? preferences.values.resolvedCommandPanelStyle : preferences.values.resolvedPreviewPanelStyle }, set: {
            if command { preferences.values.commandPanelStyle = $0 } else { preferences.values.previewPanelStyle = $0 }
        })
    }
    var body: some View {
        FloatingPanelLayoutPreview(style: style.wrappedValue, kind: kind, themeColor: ThemeRGB(hex: preferences.values.resolvedSidebarAppearance.colorHex))
            .frame(height: 140).padding(.bottom, 8)
        SettingsSectionHeading(title: "大小与位置", symbol: "arrow.up.left.and.arrow.down.right", detail: "窗口空间不足时自动缩小，面板始终保留在窗口内。")
        SettingsControlRow(title: "宽度") { valueSlider(\.width, value: style.wrappedValue.safeWidth, range: command ? 320...900 : 420...1100, suffix: "pt") }
        SettingsControlRow(title: "高度") { valueSlider(\.height, value: style.wrappedValue.safeHeight, range: command ? 220...700 : 300...850, suffix: "pt") }
        HStack(spacing: 6) {
            ForEach(FloatingPanelPosition.allCases) { position in
                Button { style.wrappedValue.position = position.rawValue } label: {
                    VStack(spacing: 6) {
                        Image(systemName: position.symbol).font(.system(size: 20))
                        Text(tr(position.title)).font(.system(size: 11))
                    }.frame(maxWidth: .infinity).padding(.vertical, 8)
                        .foregroundStyle(style.wrappedValue.safePosition == position ? SettingsCategory.accent : .secondary)
                        .background(.primary.opacity(style.wrappedValue.safePosition == position ? 0.06 : 0), in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(style.wrappedValue.safePosition == position ? SettingsCategory.accent.opacity(0.55) : .primary.opacity(0.12)))
                        .contentShape(RoundedRectangle(cornerRadius: 6))
                }.buttonStyle(.plain).accessibilityLabel(tr("面板位置") + ": " + tr(position.title)).accessibilityAddTraits(style.wrappedValue.safePosition == position ? .isSelected : [])
            }
        }.padding(.bottom, 16)
        SettingsSectionHeading(title: "背景与层次", symbol: "square.3.layers.3d", detail: "透明度只调整面板背景，文字和网页内容保持清晰。")
        HStack(spacing: 8) {
            ForEach(FloatingPanelBackground.allCases) { background in
                let sample = FloatingPanelStyle(background: background.rawValue, colorHex: style.wrappedValue.safeColor)
                Button { style.wrappedValue.background = background.rawValue } label: {
                    VStack(spacing: 7) {
                        RoundedRectangle(cornerRadius: 8).fill(FloatingPanelPalette(style: sample, systemScheme: scheme).color)
                            .overlay(Image(systemName: background == .custom ? "paintpalette" : "circle.lefthalf.filled").font(.system(size: 16)).foregroundStyle(FloatingPanelPalette(style: sample, systemScheme: scheme).foreground))
                            .frame(height: 39).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.10)))
                        Text(tr(background.title)).font(.system(size: 11)).lineLimit(2)
                    }.padding(8).frame(maxWidth: .infinity)
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(style.wrappedValue.safeBackground == background ? SettingsCategory.accent.opacity(0.55) : .primary.opacity(0.12)))
                        .contentShape(RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(.plain).accessibilityLabel(tr("面板背景") + ": " + tr(background.title)).accessibilityAddTraits(style.wrappedValue.safeBackground == background ? .isSelected : [])
            }
        }.padding(.bottom, 12)
        if style.wrappedValue.safeBackground == .custom {
            SettingsControlRow(title: "背景颜色") {
                ColorPicker("", selection: Binding(get: { Color(nsColor: NSColor(suyeHex: style.wrappedValue.safeColor)!) }, set: { style.wrappedValue.colorHex = NSColor($0).suyeHex }), supportsOpacity: false).labelsHidden().accessibilityLabel(tr("背景颜色"))
            }
        }
        SettingsControlRow(title: "不透明度") { valueSlider(\.opacity, value: style.wrappedValue.safeOpacity, range: 0.4...1, suffix: "%", factor: 100) }
        SettingsControlRow(title: "网页背景压暗") { valueSlider(\.dimming, value: style.wrappedValue.safeDimming, range: 0...0.5, suffix: "%", factor: 100) }
        HStack { Spacer(); Button(tr(command ? "恢复输入弹层默认外观" : "恢复预览浮窗默认外观")) { style.wrappedValue = command ? .command : .preview } }.padding(.top, 8)
        Text(tr("系统开启减少透明度时，面板自动使用不透明背景。")).font(.caption).settingsSecondaryText().padding(.top, 12)
    }
    private func valueSlider(_ key: WritableKeyPath<FloatingPanelStyle, Double?>, value: Double, range: ClosedRange<Double>, suffix: String, factor: Double = 1) -> some View {
        HStack(spacing: 10) {
            Text("\(Int((value * factor).rounded())) \(suffix)").font(.system(size: 11, design: .monospaced)).settingsSecondaryText().frame(width: 55, alignment: .trailing)
            Slider(value: Binding(get: { value }, set: { style.wrappedValue[keyPath: key] = $0 }), in: range, step: factor == 100 ? 0.01 : 10).frame(width: 150)
                .accessibilityLabel(tr(key == \FloatingPanelStyle.width ? "宽度" : key == \FloatingPanelStyle.height ? "高度" : key == \FloatingPanelStyle.opacity ? "不透明度" : "网页背景压暗"))
        }
    }
}
// The features have separate settings destinations; only appearance controls are shared.
enum FloatingPanelSettingsKind { case addressInput, linkPreview }

struct LinkPreviewSettings: View {
    @ObservedObject var preferences: Preferences
    var body: some View {
        SettingsSectionHeading(title: "预览网页链接", symbol: "rectangle.on.rectangle", detail: "在当前网页上方打开链接浮窗，关闭后继续原来的浏览；也可转为标签或加入分屏。")
        SettingsControlRow(title: "启用链接预览") {
            Toggle("", isOn: $preferences.values.peek).labelsHidden().toggleStyle(.switch).controlSize(.small)
                .accessibilityLabel(tr("启用链接预览"))
        }
        Group {
            SettingsControlRow(title: "预览链接修饰键", detail: "按住修饰键点击网页链接，或从链接右键菜单打开预览。") {
                Picker(tr("预览链接修饰键"), selection: Binding(get: { preferences.values.browsing.choice("previewModifier", default: "alt") }, set: { preferences.values.browsing.choices["previewModifier"] = $0 })) {
                    Text("Option").tag("alt"); Text("Control").tag("control"); Text("Shift").tag("shift"); Text("Command").tag("command")
                }.labelsHidden().frame(width: 150)
            }
            SettingsControlRow(title: "常驻标签的站外链接使用预览") {
                Toggle("", isOn: Binding(get: { preferences.values.browsing.enabled(.previewPinnedLinks) }, set: { preferences.values.browsing.set(.previewPinnedLinks, $0) }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small).accessibilityLabel(tr("常驻标签的站外链接使用预览"))
            }
        }.disabled(!preferences.values.peek)
        SettingsSectionHeading(title: "浮窗外观", symbol: "rectangle.inset.filled")
        FloatingPanelSettings(preferences: preferences, kind: .linkPreview)
    }
}

struct FloatingPanelLayoutPreview: View {
    var style: FloatingPanelStyle
    var kind: FloatingPanelSettingsKind
    var themeColor: ThemeRGB?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        GeometryReader { geometry in
            let rect = style.frame(in: CGSize(width: 1100, height: 650))
            let sx = geometry.size.width / 1100, sy = geometry.size.height / 650
            let palette = FloatingPanelPalette(style: style, systemScheme: scheme, neutral: kind == .addressInput, themeColor: themeColor, opaque: reduceTransparency)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 13).fill(.primary.opacity(0.035))
                HStack(spacing: 4) { ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0.opacity(0.6)).frame(width: 5, height: 5) }; Spacer() }.padding(10)
                VStack(alignment: .leading, spacing: 10) {
                    RoundedRectangle(cornerRadius: 3).fill(SettingsCategory.accent.opacity(0.12)).frame(width: 140, height: 12)
                    ForEach(0..<4) { _ in RoundedRectangle(cornerRadius: 2).fill(.primary.opacity(0.055)).frame(height: 5) }
                }.padding(32).padding(.top, 8)
                Color.black.opacity(style.safeDimming).clipShape(RoundedRectangle(cornerRadius: 13))
                VStack(spacing: 0) {
                    if kind == .addressInput {
                        inputContents(height: rect.height * sy, palette: palette)
                    } else {
                        webpageContents(dark: palette.dark)
                    }
                }.foregroundStyle(palette.foreground)
                    .frame(width: rect.width * sx, height: rect.height * sy)
                    .background(palette.color.opacity(palette.surface.opacity), in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(palette.foreground.opacity(0.12)))
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                    .shadow(color: .black.opacity(0.12), radius: 6, y: 3).position(x: rect.midX * sx, y: rect.midY * sy)
            }
        }.accessibilityHidden(true)
    }

    private func inputContents(height: CGFloat, palette: FloatingPanelPalette) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) { Image(systemName: "magnifyingglass").font(.system(size: 9)); RoundedRectangle(cornerRadius: 2).fill(palette.surface.text.secondary.color).frame(height: 4) }
            Divider()
            ForEach(0..<min(3, max(0, Int((height - 32) / 15))), id: \.self) { index in
                let color = index == 0 ? palette.selectionText.primary.color : palette.foreground
                HStack(spacing: 7) { Image(systemName: index == 0 ? "globe" : "doc.text").font(.system(size: 9)); RoundedRectangle(cornerRadius: 2).fill(color.opacity(0.55)).frame(height: 4); Spacer(minLength: CGFloat(index * 10)) }
                    .padding(2).foregroundStyle(color).background(index == 0 ? palette.selection.color : .clear, in: RoundedRectangle(cornerRadius: 3))
            }
            Spacer(minLength: 0)
        }.padding(8)
    }

    private func webpageContents(dark: Bool) -> some View {
        let foreground: Color = dark ? .white : .black
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("example.org").font(.system(size: 8)).lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "arrow.up.forward.app")
                Image(systemName: "rectangle.split.2x1")
                Image(systemName: "xmark")
            }.font(.system(size: 8)).padding(7)
            Divider()
            VStack(alignment: .leading, spacing: 7) {
                Text("Example Domain").font(.system(size: 12, weight: .semibold)).lineLimit(1)
                ForEach(0..<3) { index in
                    RoundedRectangle(cornerRadius: 2).fill(foreground.opacity(0.16)).frame(height: 3).padding(.trailing, CGFloat(index * 14))
                }
                Text("More information…").font(.system(size: 7)).foregroundStyle(.blue).lineLimit(1)
                Spacer(minLength: 0)
            }.padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .foregroundStyle(foreground).background(dark ? Color(white: 0.13) : .white)
        }
    }
}
