import SwiftUI

struct SiteAppearancePanel: View {
    let store: BrowserStore
    let window: BrowserWindowState
    @ObservedObject var tab: BrowserTab
    let origin: String
    @EnvironmentObject private var preferences: Preferences
    @Environment(\.dismiss) private var dismiss
    @State private var showingStylesheet = false

    private var appearance: SiteAppearance { preferences.values.siteAppearances?[origin] ?? SiteAppearance() }
    private var canPick: Bool {
        WebsiteOrigin.parse(tab.url) == origin && tab.web != nil && !tab.loading && window.active == tab.id &&
        appearance.hiddenSelectors.count < SiteAppearance.maximumHiddenElements
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(tr("站点外观")).font(.headline)
                Text(origin).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            HStack {
                Text(tr("网页配色"))
                Spacer()
                Picker(tr("网页配色"), selection: Binding(get: { appearance.palette }, set: { palette in
                    var updated = appearance
                    updated.palette = palette
                    store.setSiteAppearance(updated, origin: origin)
                })) {
                    ForEach(SitePalette.allCases) { Text(tr($0.title)).tag($0) }
                }.labelsHidden().frame(width: 160)
            }
            VStack(spacing: 8) {
                colorControl("背景颜色", key: \.backgroundHex, fallback: "FFFFFF")
                colorControl("正文颜色", key: \.textHex, fallback: "202124")
                colorControl("链接颜色", key: \.linkHex, fallback: "2459A9")
                HStack {
                    Picker(tr("网页字体"), selection: Binding(
                        get: { appearance.font ?? .original },
                        set: { font in update { $0.font = font == .original ? nil : font } }
                    )) {
                        ForEach(SiteAppearance.Font.allCases, id: \.self) { Text(tr($0.title)).tag($0) }
                    }
                    Spacer()
                    let percent = appearance.fontPercent ?? 100
                    Stepper("\(tr("字体大小")) \(percent)%", value: Binding(
                        get: { percent }, set: { size in update { $0.fontPercent = size == 100 ? nil : size } }
                    ), in: 80...150, step: 5)
                }
            }
            Divider()
            HStack {
                Text(tr("隐藏的元素"))
                Spacer()
                Button(tr("选择网页元素…")) {
                    window.siteElementPick = SiteElementPick(tab: tab, origin: origin)
                    dismiss()
                }.disabled(!canPick)
            }
            if !appearance.hiddenSelectors.isEmpty {
                ScrollView {
                    VStack(spacing: 5) {
                        ForEach(appearance.hiddenSelectors, id: \.self) { selector in
                            HStack {
                                Text(selector).font(.system(.caption, design: .monospaced)).lineLimit(1).help(selector)
                                Spacer(minLength: 8)
                                Button {
                                    var updated = appearance
                                    updated.hiddenSelectors.removeAll { $0 == selector }
                                    store.setSiteAppearance(updated, origin: origin)
                                } label: { Image(systemName: "arrow.uturn.backward") }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel(tr("恢复元素") + " " + selector)
                            }.padding(.vertical, 3)
                        }
                    }
                }.frame(maxHeight: 130)
            }
            HStack {
                Button(tr("恢复原样")) { store.setSiteAppearance(SiteAppearance(), origin: origin) }.disabled(appearance.isEmpty)
                Button(tr("编辑站点 CSS…")) { showingStylesheet = true }
                Spacer()
                Button(tr("完成")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(20).frame(width: 460)
            .sheet(isPresented: $showingStylesheet) {
                SiteStylesheetEditor(origin: origin, stylesheet: appearance.stylesheet ?? "") { css in
                    update { $0.stylesheet = css }
                }
            }
    }

    private func update(_ change: (inout SiteAppearance) -> Void) {
        var next = appearance
        change(&next)
        store.setSiteAppearance(next, origin: origin)
    }

    private func colorControl(_ title: String, key: WritableKeyPath<SiteAppearance, String?>, fallback: String) -> some View {
        HStack {
            ColorPicker(tr(title), selection: Binding(
                get: {
                    let hex = appearance.resolvedColor(key, fallback: fallback)
                    guard let (red, green, blue) = BrowserColor.rgb(hex) else { return .primary }
                    return Color(.sRGB, red: red, green: green, blue: blue)
                },
                set: { color in
                    guard let color = NSColor(color).usingColorSpace(.sRGB) else { return }
                    let hex = [color.redComponent, color.greenComponent, color.blueComponent]
                        .map { String(format: "%02X", Int(($0 * 255).rounded())) }.joined()
                    update { $0[keyPath: key] = hex }
                }
            ), supportsOpacity: false)
            Button { update { $0[keyPath: key] = nil } } label: { Image(systemName: "arrow.uturn.backward") }
                .buttonStyle(.borderless).help(tr("恢复默认")).accessibilityLabel(Text(tr("恢复默认") + " " + tr(title)))
                .disabled(appearance[keyPath: key] == nil)
        }
    }
}
