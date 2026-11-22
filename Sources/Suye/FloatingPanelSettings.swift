import SwiftUI

struct FloatingPanelSettings: View {
    @ObservedObject var preferences: Preferences
    @Binding var kind: FloatingPanelSettingsKind

    private var command: Bool { kind == .addressInput }
    private var defaultStyle: FloatingPanelStyle { command ? .command : .preview }
    private var style: Binding<FloatingPanelStyle> {
        let isAddressInput = command
        return Binding(get: {
            isAddressInput ? preferences.values.resolvedCommandPanelStyle : preferences.values.resolvedPreviewPanelStyle
        }, set: {
            if isAddressInput { preferences.values.commandPanelStyle = $0 }
            else { preferences.values.previewPanelStyle = $0 }
        })
    }

    var body: some View {
        let panel = style
        HStack {
            SettingsSubnavigation(selection: $kind, items: FloatingPanelSettingsKind.allCases.map { ($0, $0.title, $0.symbol) })
            Spacer(minLength: 8)
            SettingsIconButton("arrow.counterclockwise", title: "恢复默认") { panel.wrappedValue = defaultStyle }
                .disabled(panel.wrappedValue == defaultStyle)
        }.padding(.bottom, 12)
        .id("浮层外观")

        HStack(spacing: 16) {
            FloatingPanelLayoutPreview(style: panel.wrappedValue, kind: kind, themeColor: themeColor)
                .frame(width: 176, height: 104)
            VStack(alignment: .leading, spacing: 0) {
                SettingsControlRow(title: "位置") {
                    SettingsIconChoices {
                        ForEach(FloatingPanelPosition.allCases) { position in
                            SettingsIconButton(position.symbol, title: position.title, selected: panel.wrappedValue.safePosition == position) {
                                panel.wrappedValue.position = position.rawValue
                            }
                        }
                    }
                }
                SettingsControlRow(title: "面板背景") {
                    HStack(spacing: 6) {
                        SettingsIconChoices {
                            ForEach(FloatingPanelBackground.allCases) { background in
                                SettingsIconButton(background.symbol, title: background.title, selected: panel.wrappedValue.safeBackground == background) {
                                    panel.wrappedValue.background = background.rawValue
                                }
                            }
                        }
                        if panel.wrappedValue.safeBackground == .custom {
                            ColorPicker(tr("背景颜色"), selection: Binding(get: {
                                Color(nsColor: NSColor(suyeHex: panel.wrappedValue.safeColor) ?? .windowBackgroundColor)
                            }, set: { panel.wrappedValue.colorHex = NSColor($0).suyeHex }), supportsOpacity: false)
                            .labelsHidden()
                        }
                    }
                }
            }
        }.padding(.bottom, 8)

        valueRow("宽度", key: \.width, resolved: \.safeWidth, range: command ? 320...900 : 420...1100, step: 10, panel: panel)
        valueRow("高度", key: \.height, resolved: \.safeHeight, range: command ? 220...700 : 300...850, step: 10, panel: panel)
        valueRow("不透明度", key: \.opacity, resolved: \.safeOpacity, range: 0.4...1, step: 0.01, panel: panel)
        valueRow("网页背景压暗", key: \.dimming, resolved: \.safeDimming, range: 0...0.5, step: 0.01, panel: panel)
        if kind == .linkPreview {
            LinkPreviewSettings(preferences: preferences)
        }
    }

    private var themeColor: ThemeRGB? {
        ThemeRGB(hex: preferences.values.resolvedSidebarAppearance.colorHex)
    }

    private func valueRow(_ title: String, key: WritableKeyPath<FloatingPanelStyle, Double?>, resolved: KeyPath<FloatingPanelStyle, Double>,
                          range: ClosedRange<Double>, step: Double, panel: Binding<FloatingPanelStyle>) -> some View {
        SettingsControlRow(title: title) {
            SettingsValueSlider(title: title, value: Binding(get: { panel.wrappedValue[keyPath: resolved] },
                set: { panel.wrappedValue[keyPath: key] = $0 }), range: range, step: step, percent: step < 1)
        }
    }
}

private extension FloatingPanelBackground {
    var symbol: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon"
        case .custom: return "paintpalette"
        }
    }
}

private struct LinkPreviewSettings: View {
    @ObservedObject var preferences: Preferences
    var body: some View {
        SettingsSectionHeading(title: "打开方式", symbol: "cursorarrow.click")
        SettingsControlRow(title: "启用链接预览") {
            Toggle("", isOn: $preferences.values.peek).labelsHidden().toggleStyle(.switch).controlSize(.small)
                .accessibilityLabel(tr("启用链接预览"))
        }
        Group {
            SettingsControlRow(title: "预览链接修饰键", detail: "按住修饰键点击网页链接，或从链接右键菜单打开预览。") {
                Picker(tr("预览链接修饰键"), selection: Binding(get: { preferences.values.browsing.choice("previewModifier", default: "alt") }, set: { preferences.values.browsing.choices["previewModifier"] = $0 })) {
                    Text("⌥ Option").tag("alt")
                    Text("⌃ Control").tag("control")
                    Text("⇧ Shift").tag("shift")
                    Text("⌘ Command").tag("command")
                }.labelsHidden().frame(width: 150)
            }
            SettingsControlRow(title: "常驻标签的站外链接使用预览") {
                Toggle("", isOn: Binding(get: { preferences.values.browsing.enabled(.previewPinnedLinks) }, set: { preferences.values.browsing.set(.previewPinnedLinks, $0) }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small).accessibilityLabel(tr("常驻标签的站外链接使用预览"))
            }
        }.disabled(!preferences.values.peek)
    }
}

private struct FloatingPanelLayoutPreview: View {
    var style: FloatingPanelStyle
    var kind: FloatingPanelSettingsKind
    var themeColor: ThemeRGB?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        GeometryReader { geometry in
            let available = CGSize(width: 1100, height: 650)
            let rect = style.frame(in: available)
            let sx = geometry.size.width / available.width, sy = geometry.size.height / available.height
            let palette = FloatingPanelPalette(style: style, systemScheme: scheme, neutral: kind == .addressInput, themeColor: themeColor, opaque: reduceTransparency)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 13).fill(.primary.opacity(0.035))
                HStack(spacing: 4) { ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0.opacity(0.6)).frame(width: 5, height: 5) }; Spacer() }.padding(10)
                VStack(alignment: .leading, spacing: 4) {
                    RoundedRectangle(cornerRadius: 3).fill(Color.accentColor.opacity(0.13)).frame(width: 36, height: 5)
                    ForEach(0..<4) { _ in RoundedRectangle(cornerRadius: 2).fill(.primary.opacity(0.055)).frame(height: 3) }
                }.padding(.horizontal, 17).padding(.top, 24)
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
        let rowHeight: CGFloat = 10
        let rowSpacing: CGFloat = 3
        let padding: CGFloat = 5
        let headerHeight = rowHeight + 1 + 2 * rowSpacing + 2 * padding
        let rowCount = min(3, max(0, Int((height - headerHeight) / (rowHeight + rowSpacing))))
        return VStack(alignment: .leading, spacing: rowSpacing) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").font(.system(size: 8))
                Capsule().fill(palette.surface.text.secondary.color).frame(height: 4)
            }.frame(height: rowHeight)
            Rectangle().fill(palette.foreground.opacity(0.18)).frame(height: 1)
            ForEach(0..<rowCount, id: \.self) { index in
                let color = index == 0 ? palette.selectionText.primary.color : palette.foreground
                HStack(spacing: 6) {
                    Image(systemName: index == 0 ? "globe" : "doc.text").font(.system(size: 7))
                    Capsule().fill(color.opacity(0.55)).frame(height: 3)
                    Spacer(minLength: CGFloat(index * 5))
                }
                .padding(.horizontal, 2).frame(height: rowHeight)
                .foregroundStyle(color)
                .background(index == 0 ? palette.selection.color : .clear, in: RoundedRectangle(cornerRadius: 3))
            }
            Spacer(minLength: 0)
        }.padding(padding)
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
            }.font(.system(size: 7)).padding(5)
            Divider()
            VStack(alignment: .leading, spacing: 5) {
                Text("Example Domain").font(.system(size: 9, weight: .semibold)).lineLimit(1)
                ForEach(0..<3) { index in
                    RoundedRectangle(cornerRadius: 2).fill(foreground.opacity(0.16)).frame(height: 3).padding(.trailing, CGFloat(index * 14))
                }
                Spacer(minLength: 0)
            }.padding(7).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .foregroundStyle(foreground).background(dark ? Color(white: 0.13) : .white)
        }
    }
}
