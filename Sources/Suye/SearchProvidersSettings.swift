import SwiftUI

struct SearchProvidersSettings: View {
    @ObservedObject var preferences: Preferences
    @State private var editing: SearchProvider?
    @State private var adding = false
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsControlRow(title: "自定义搜索引擎", symbol: "magnifyingglass") {
                SettingsIconButton("plus", title: "添加搜索引擎") { editing = nil; adding = true }
            }
            ForEach(preferences.values.browsing.engines) { engine in
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(engine.name).font(.system(size: 13))
                        Text(engine.keyword + " · " + engine.template)
                            .font(.caption).settingsSecondaryText().lineLimit(1)
                    }.help(engine.template)
                    Spacer()
                    SettingsIconButton("pencil", title: "编辑…") { editing = engine; adding = true }
                    SettingsIconButton("minus.circle", title: "移除") {
                        preferences.values.browsing.engines.removeAll { $0.id == engine.id }
                        if preferences.values.searchEngine == engine.id.uuidString { preferences.values.searchEngine = "Bing" }
                    }
                }.padding(.vertical, 5)
                SettingsDivider()
            }
            if !preferences.values.browsing.engines.isEmpty {
                Text(tr("输入关键词后按 Tab 进入站内搜索，也可直接输入 gh Swift。"))
                    .font(.caption).settingsSecondaryText().padding(.top, 8)
            }
        }
            .sheet(isPresented: $adding) {
                SearchProviderEditor(provider: editing ?? SearchProvider(name: "", keyword: "", template: "https://"), existing: preferences.values.browsing.engines) { provider in
                    if let index = preferences.values.browsing.engines.firstIndex(where: { $0.id == provider.id }) { preferences.values.browsing.engines[index] = provider }
                    else { preferences.values.browsing.engines.append(provider) }
                }
            }
    }
}
private struct SearchProviderEditor: View {
    @State var provider: SearchProvider
    let existing: [SearchProvider]
    var save: (SearchProvider) -> Void
    @Environment(\.dismiss) private var dismiss
    private var duplicate: Bool { existing.contains { $0.id != provider.id && $0.keyword.caseInsensitiveCompare(provider.keyword) == .orderedSame } }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(tr("编辑搜索引擎")).font(.title2)
            TextField(tr("名称"), text: $provider.name)
            TextField(tr("关键词"), text: $provider.keyword)
            TextField(tr("HTTPS 搜索网址，包含 %s"), text: $provider.template)
            Text(tr(duplicate ? "关键词已被其他搜索引擎使用。" : "使用 HTTPS 网址，并用 %s 标记查询位置。")).font(.caption).foregroundStyle(duplicate ? .red : .secondary)
            HStack { Spacer(); Button(tr("取消")) { dismiss() }.keyboardShortcut(.cancelAction); Button(tr("保存")) { save(provider); dismiss() }.keyboardShortcut(.defaultAction).disabled(!provider.valid || duplicate) }
        }.textFieldStyle(.roundedBorder).padding(24).frame(width: 470)
    }
}
