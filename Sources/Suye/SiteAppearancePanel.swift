import SwiftUI

struct SiteAppearancePanel: View {
    let store: BrowserStore
    let window: BrowserWindowState
    @ObservedObject var tab: BrowserTab
    let origin: String
    @EnvironmentObject private var preferences: Preferences
    @Environment(\.dismiss) private var dismiss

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
                Spacer()
                Button(tr("完成")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(20).frame(width: 410)
    }
}
