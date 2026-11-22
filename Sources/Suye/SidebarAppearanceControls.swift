import SwiftUI

struct SidebarAppearanceControls: View {
    @Binding var appearance: SidebarAppearance
    @EnvironmentObject private var preferences: Preferences
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(tr("侧栏主题")).font(.system(size: 13, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button(tr("恢复默认")) { appearance = SidebarAppearance() }.font(.system(size: 11))
            }
            GeometryReader { geometry in
                let editorWidth = min(300, max(248, geometry.size.width * 0.5))
                HStack(alignment: .top, spacing: 16) {
                    ThemeEditor(appearance: $appearance, theme: $preferences.values.theme, compactPresets: true)
                        .frame(width: editorWidth)
                    VStack(alignment: .leading, spacing: 10) {
                        Text(tr("实时预览")).font(.system(size: 11, weight: .medium)).settingsSecondaryText()
                        BrowserAppearancePreview(appearance: appearance, theme: preferences.values.theme)
                            .frame(height: editorWidth + 60)
                    }.frame(maxWidth: .infinity)
                }
            }.frame(height: 450)
            HStack {
                Text(tr("跟随网页主色")).font(.system(size: 13))
                Spacer()
                Toggle("", isOn: $appearance.followPage).labelsHidden().toggleStyle(.switch).controlSize(.small).accessibilityLabel(tr("跟随网页主色"))
            }
            Text(tr(appearance.followPage ? "正在跟随网页主色，选色后切回自定主题。" : "仅改变侧栏和窗口边缘，系统减少透明度设置优先。"))
                .font(.system(size: 11)).settingsSecondaryText().fixedSize(horizontal: false, vertical: true)
            Divider()
        }.padding(.vertical, 12)
    }
}

struct ThemeEditor: View {
    @Binding var appearance: SidebarAppearance
    @Binding var theme: String
    var compactPresets = false
    @Environment(\.colorScheme) private var scheme
    @State private var page = 0
    @State private var selected = 0
    @State private var preciseColor = false
    @State private var hexDraft = ""
    @FocusState private var focusedPoint: Int?
    private var points: [ThemeColorPoint] { appearance.resolvedThemePoints }
    private var selectedPoint: Int { min(max(0, selected), max(0, points.count - 1)) }
    private var harmony: String { appearance.colorHarmony ?? (points.count == 2 ? "complementary" : points.count == 3 ? "analogous" : "floating") }
    var body: some View {
        VStack(spacing: 10) {
            field
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            presets
            HStack(spacing: 26) {
                ThemeTransparencySlider(transparency: $appearance.backgroundTransparency)
                ThemeTextureDial(value: Binding(get: { appearance.safeGrain }, set: { appearance.grain = $0 }))
                    .frame(width: 82)
            }.padding(.horizontal, 14).padding(.bottom, 4)
        }.padding(10).frame(maxWidth: 380)
            .background(scheme == .dark ? Color(white: 0.17) : Color(white: 0.94), in: RoundedRectangle(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(.primary.opacity(0.08), lineWidth: 0.5))
            .popover(isPresented: $preciseColor) { preciseControls }
            .onChange(of: points.count) { _, _ in selected = selectedPoint }
    }
    private var field: some View {
        GeometryReader { geometry in
            ZStack {
                Rectangle().fill(.primary.opacity(0.035))
                Canvas { context, size in
                    for x in stride(from: 4.0, to: size.width, by: 6) {
                        for y in stride(from: 4.0, to: size.height, by: 6) {
                            context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1.4, height: 1.4)), with: .color(.primary.opacity(0.08)))
                        }
                    }
                }.contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                        movePoint(selectedPoint, to: event.location, size: geometry.size)
                    })
                    .accessibilityHidden(true)
                if points.isEmpty {
                    Text(tr("点击添加颜色")).font(.system(size: 12, weight: .semibold)).allowsHitTesting(false)
                }
                ForEach(points.indices, id: \.self) { index in
                    pointButton(index, size: geometry.size)
                }
                VStack {
                    HStack(spacing: 16) {
                        schemeButton("system", title: "跟随系统", icon: "sparkle")
                        schemeButton("light", title: "浅色", icon: "sun.max.fill")
                        schemeButton("dark", title: "深色", icon: "moon.fill")
                    }.padding(.top, 14)
                    Spacer()
                    HStack(spacing: 16) {
                        iconButton("plus", title: "添加颜色", disabled: points.isEmpty || points.count >= 3, action: addPoint)
                        iconButton("minus", title: "移除颜色", disabled: points.isEmpty, action: removePoint)
                        iconButton("circle.hexagongrid", title: "切换配色关系", disabled: points.count < 2, action: cycleHarmony)
                    }.padding(.bottom, 12)
                }.allowsHitTesting(true)
            }.coordinateSpace(name: "theme-field")
        }
    }
    private func pointButton(_ index: Int, size: CGSize) -> some View {
        let point = points[index], active = selectedPoint == index
        let diameter = active ? 46.0 : 26.0
        return Button { selected = index; focusedPoint = index } label: {
            Circle().fill(Color(nsColor: NSColor(suyeHex: point.hex) ?? .gray))
                .overlay(Circle().strokeBorder(.white, lineWidth: active ? 6 : 3))
                .shadow(color: .black.opacity(0.12), radius: 1)
                .frame(width: diameter, height: diameter)
                .contentShape(Circle())
        }.buttonStyle(.plain).focusable().focused($focusedPoint, equals: index)
            .position(x: min(size.width - 24, max(24, point.x * size.width)), y: min(size.height - 24, max(24, point.y * size.height)))
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("theme-field")).onChanged { event in
                selected = index; focusedPoint = index; movePoint(index, to: event.location, size: size)
            })
            .onKeyPress(.leftArrow) { nudge(index, x: -0.015, y: 0); return .handled }
            .onKeyPress(.rightArrow) { nudge(index, x: 0.015, y: 0); return .handled }
            .onKeyPress(.upArrow) { nudge(index, x: 0, y: -0.015); return .handled }
            .onKeyPress(.downArrow) { nudge(index, x: 0, y: 0.015); return .handled }
            .help(tr("主题颜色") + " \(index + 1) · #" + point.hex)
            .accessibilityLabel(tr("主题颜色") + " \(index + 1) · #" + point.hex)
            .accessibilityAddTraits(active ? .isSelected : [])
            .contextMenu {
                Button(tr("精确颜色")) { selected = index; hexDraft = point.hex; preciseColor = true }
                Button(tr("移除颜色")) { var next = points; next.remove(at: index); commit(next); selected = 0 }
            }
    }
    private var presets: some View {
        HStack(spacing: 8) {
            iconButton("chevron.left", title: "上一组颜色", disabled: page == 0) { page -= 1 }.frame(width: 16)
            HStack(spacing: 0) {
                ForEach(ThemePreset.pages[page].indices, id: \.self) { index in
                    let preset = ThemePreset.pages[page][index]
                    Button { selected = 0; commit(preset.points, algorithm: preset.points.count == 3 ? "analogous" : "floating") } label: {
                        ThemeSwatch(colors: preset.swatches).frame(width: compactPresets ? 21 : 25, height: compactPresets ? 21 : 25)
                            .overlay(Circle().strokeBorder(.primary.opacity(0.12), lineWidth: 0.5))
                            .overlay(Circle().strokeBorder(points == preset.points ? Color.primary.opacity(0.75) : .clear, lineWidth: 2).padding(-3))
                            .frame(maxWidth: .infinity).frame(height: 36).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .help(presetLabel(index, preset))
                        .accessibilityLabel(presetLabel(index, preset))
                        .accessibilityAddTraits(points == preset.points ? .isSelected : [])
                }
            }.accessibilityElement(children: .contain).accessibilityLabel(tr(ThemePreset.pageTitles[page]))
            iconButton("chevron.right", title: "下一组颜色", disabled: page == 4) { page += 1 }.frame(width: 16)
        }.padding(.horizontal, 2)
    }
    private func presetLabel(_ index: Int, _ preset: ThemePreset) -> String {
        tr(ThemePreset.pageTitles[page]) + " \(index + 1) · " + preset.swatches.map { "#" + $0 }.joined(separator: " / ")
    }
    private func iconButton(_ icon: String, title: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.system(size: 16)).frame(width: 30, height: 30).contentShape(Rectangle()) }
            .buttonStyle(.plain).disabled(disabled).opacity(disabled ? 0.35 : 0.8).help(tr(title)).accessibilityLabel(tr(title))
    }
    private func schemeButton(_ value: String, title: String, icon: String) -> some View {
        Button { theme = value } label: {
            Image(systemName: icon).font(.system(size: 20)).frame(width: 30, height: 30)
                .background(.primary.opacity(theme == value ? 0.10 : 0), in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
        }.buttonStyle(.plain).help(tr(title)).accessibilityLabel(tr(title)).accessibilityAddTraits(theme == value ? .isSelected : [])
    }
    private var preciseControls: some View {
        VStack(alignment: .leading, spacing: 14) {
            ColorPicker(tr("自定义颜色"), selection: Binding(get: {
                Color(nsColor: NSColor(suyeHex: points.isEmpty ? appearance.colorHex : points[selectedPoint].hex) ?? .gray)
            }, set: { color in setPrecise(NSColor(color).suyeHex) }), supportsOpacity: false)
            HStack {
                Text("#").foregroundStyle(.secondary)
                TextField("HEX", text: $hexDraft).font(.system(size: 12, design: .monospaced)).onSubmit { setPrecise(hexDraft) }
                Button(tr("应用")) { setPrecise(hexDraft) }.disabled(BrowserColor.rgb(hexDraft) == nil)
            }
        }.padding(18).frame(width: 260)
    }
    private func setPrecise(_ hex: String) {
        guard BrowserColor.rgb(hex) != nil else { return }
        var next = points
        if next.isEmpty { next = [ThemeColorPoint(hex: hex)] }
        else { next[selectedPoint] = ThemeColorPoint(hex: hex) }
        hexDraft = hex.uppercased(); commit(next, algorithm: "floating")
    }
    private func commit(_ next: [ThemeColorPoint], algorithm: String? = nil) {
        var value = appearance; value.setThemePoints(next, harmony: algorithm); appearance = value
    }
    private func movePoint(_ index: Int, to location: CGPoint, size: CGSize) {
        let x = location.x / max(1, size.width), y = location.y / max(1, size.height)
        var next = points
        if next.isEmpty { next = [ThemeColorPoint(x: 0.5, y: 0.5)] }
        let target = min(index, next.count - 1)
        next[target].move(x: x, y: y)
        next.swapAt(0, target)
        next = ThemeColorMath.harmonized(next, algorithm: harmony)
        next.swapAt(0, target)
        commit(next)
    }
    private func nudge(_ index: Int, x: Double, y: Double) {
        guard points.indices.contains(index) else { return }
        var next = points; next[index].move(x: next[index].x + x, y: next[index].y + y)
        next.swapAt(0, index); next = ThemeColorMath.harmonized(next, algorithm: harmony); next.swapAt(0, index)
        selected = index; commit(next)
    }
    private func addPoint() {
        guard !points.isEmpty, points.count < 3 else { return }
        var next = points; next.append(next[0])
        let algorithm = next.count == 2 ? "complementary" : "splitComplementary"
        commit(ThemeColorMath.harmonized(next, algorithm: algorithm), algorithm: algorithm)
    }
    private func removePoint() {
        var next = points; guard !next.isEmpty else { return }; next.removeLast(); selected = 0
        let algorithm = next.count == 2 ? "singleAnalogous" : "floating"
        commit(ThemeColorMath.harmonized(next, algorithm: algorithm), algorithm: algorithm)
    }
    private func cycleHarmony() {
        let choices = points.count == 2 ? ["complementary", "singleAnalogous"] : ["splitComplementary", "analogous", "triadic"]
        let next = choices[((choices.firstIndex(of: harmony) ?? -1) + 1) % choices.count]
        commit(ThemeColorMath.harmonized(points, algorithm: next), algorithm: next)
    }
}

private struct ThemeSwatch: View {
    var colors: [String]
    var body: some View {
        ZStack {
            Color(nsColor: NSColor(suyeHex: colors.last ?? "808080") ?? .gray)
            if colors.count == 3 {
                RadialGradient(colors: [Color(nsColor: NSColor(suyeHex: colors[1])!), .clear], center: .topTrailing, startRadius: 0, endRadius: 28)
                RadialGradient(colors: [Color(nsColor: NSColor(suyeHex: colors[0])!), .clear], center: .topLeading, startRadius: 0, endRadius: 28)
            }
        }.clipShape(Circle())
    }
}

private struct ThemeTransparencySlider: View {
    @Binding var transparency: Double
    @FocusState private var focused: Bool
    private let range = SidebarAppearance.editableTransparency
    private var position: Double { 1 - min(1, transparency / range.upperBound) }
    private var percentage: String { transparency.formatted(.percent.precision(.fractionLength(0))) }

    var body: some View {
        VStack(spacing: 8) {
            GeometryReader { geometry in
                let width = max(1, geometry.size.width - 24)
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.07)).frame(height: 14)
                    Canvas { context, size in
                        var wave = Path()
                        for x in stride(from: 0.0, through: size.width, by: 1) {
                            let point = CGPoint(x: x, y: size.height / 2 + sin(x / 14) * 12 * position)
                            if x == 0 { wave.move(to: point) } else { wave.addLine(to: point) }
                        }
                        context.stroke(wave, with: .color(.primary.opacity(0.3)), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    }.frame(height: 40).padding(.horizontal, 12)
                    Capsule().fill(.white).frame(width: 24, height: 42)
                        .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
                        .overlay(Capsule().strokeBorder(focused ? Color.accentColor : .black.opacity(0.12), lineWidth: focused ? 2 : 0.5))
                        .offset(x: position * width)
                }.frame(height: 44).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                        focused = true
                        setTransparency((1 - (event.location.x - 12) / width) * range.upperBound)
                    })
            }.frame(height: 44)
            HStack {
                Text(tr("背景透明度"))
                Spacer()
                Text(percentage).monospacedDigit()
            }.font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .focusable().focused($focused)
        .onKeyPress(.leftArrow) { setTransparency(transparency + 0.01); return .handled }
        .onKeyPress(.rightArrow) { setTransparency(transparency - 0.01); return .handled }
        .accessibilityRepresentation {
            Slider(value: $transparency, in: range, step: 0.01) { Text(tr("背景透明度")) }
                .accessibilityValue(percentage)
        }
    }
    private func setTransparency(_ value: Double) {
        transparency = min(range.upperBound, max(range.lowerBound, (value * 100).rounded() / 100))
    }
}

private struct ThemeTextureDial: View {
    @Binding var value: Double
    @FocusState private var focused: Bool
    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                ForEach(0..<16) { index in
                    Circle().fill(.primary.opacity(Double(index) / 16 <= value ? 0.5 : 0.12))
                        .frame(width: 3, height: 3)
                        .offset(y: -28).rotationEffect(.degrees(Double(index) * 22.5))
                }
                Circle().fill(.primary.opacity(0.035)).frame(width: 40, height: 40)
                    .overlay(Circle().strokeBorder(focused ? Color.accentColor : .primary.opacity(0.16), lineWidth: focused ? 2 : 1))
                Capsule().fill(.white).frame(width: 5, height: 11).offset(y: -28)
                    .shadow(color: .black.opacity(0.2), radius: 1)
                    .rotationEffect(.degrees(value * 360))
            }.frame(width: 66, height: 66).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                    focused = true
                    // Sixteen texture detents, clockwise from twelve o'clock.
                    let dx = event.location.x - 33, dy = 33 - event.location.y
                    guard hypot(dx, dy) > 10 else { return }
                    let degrees = atan2(dx, dy) * 180 / .pi
                    value = ((degrees + 360).truncatingRemainder(dividingBy: 360) / 360 * 16).rounded() / 16
                })
            Text(tr("颗粒") + "  \(Int(value * 100))%")
                .font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
        }
        .focusable().focused($focused)
        .onKeyPress(.leftArrow) { adjust(-0.0625); return .handled }
        .onKeyPress(.rightArrow) { adjust(0.0625); return .handled }
        .onKeyPress(.upArrow) { adjust(0.0625); return .handled }
        .onKeyPress(.downArrow) { adjust(-0.0625); return .handled }
        .accessibilityRepresentation {
            Slider(value: $value, in: 0...1, step: 0.0625) { Text(tr("颗粒强度")) }
                .accessibilityValue("\(Int(value * 100))%")
        }
    }
    private func adjust(_ delta: Double) { value = min(1, max(0, value + delta)) }
}
