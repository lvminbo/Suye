import SwiftUI

extension Preferences {
    func websitePolicy(_ kind: WebsitePermission, origin: String? = nil) -> Binding<String> {
        Binding(get: {
            if let origin { return self.values.websites.rules[origin]?[kind.rawValue] ?? "default" }
            return self.values.websites.policy(kind)
        }, set: { policy in
            if let origin { PBEngine.setWebsitePermission(kind.rawValue, origin: origin, policy: policy) }
            self.values.websites.setPolicy(policy, kind: kind, origin: origin)
        })
    }
}

struct WebsiteSettings: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var preferences: Preferences
    @State private var originInput = ""
    @State private var selectedOrigin: String?
    @State private var confirmingClear = false
    @State private var busy = false
    @State private var result: String?
    private var origin: String? { WebsiteOrigin.parse(originInput) }
    private var knownOrigins: [String] {
        Set(store.history.compactMap { WebsiteOrigin.parse($0.url) }
            + store.tabs.values.compactMap { WebsiteOrigin.parse($0.url) }
            + savedOrigins).sorted()
    }
    private var savedOrigins: [String] {
        Set(preferences.values.websites.rules.keys).union(preferences.externalAppPermissions.map(\.origin)).sorted()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
        SettingsSectionHeading(title: "网站权限", symbol: "hand.raised", detail: "权限更改后可重新加载网页。系统权限由 macOS 管理。")
        ForEach(WebsitePermission.allCases) { kind in
            SettingsControlRow(title: kind.title) {
                Picker(tr(kind.title), selection: preferences.websitePolicy(kind)) {
                    if kind == .popups { Text(tr("允许")).tag("allow") }
                    else { Text(tr("先询问")).tag("ask") }
                    Text(tr("阻止")).tag("block")
                }.labelsHidden().frame(width: 160)
            }
        }
        Text(tr("摄像头、麦克风等仅支持顶层网站请求；屏幕共享和跨来源嵌入仍需另行支持。"))
            .font(.caption).settingsSecondaryText().fixedSize(horizontal: false, vertical: true).padding(.top, 8)
        SettingsSectionHeading(title: "Cookie", symbol: "cookie")
        SettingsControlRow(title: "阻止第三方 Cookie", detail: "部分嵌入式登录或网站功能可能需要第三方 Cookie。") {
            Toggle("", isOn: Binding(get: { preferences.values.websites.blockThirdPartyCookies ?? (PBEngine.websiteConfiguration()["blockThirdPartyCookies"] as? Bool ?? false) }, set: { preferences.values.websites.blockThirdPartyCookies = $0 }))
                .labelsHidden().toggleStyle(.switch).controlSize(.small).accessibilityLabel(tr("阻止第三方 Cookie"))
        }
        SettingsSectionHeading(title: "按网站管理", symbol: "globe", detail: "选择最近访问的网站，或输入完整网址。权限按协议、域名和端口分别保存。")
        HStack {
            TextField(tr("网站网址，例如 https://example.com"), text: $originInput).textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("website-origin")
            if !knownOrigins.isEmpty {
                let recentOrigins = knownOrigins.filter { !savedOrigins.contains($0) }
                Menu {
                    if !savedOrigins.isEmpty {
                        Section(tr("已记住的权限")) { originOptions(savedOrigins) }
                    }
                    if !recentOrigins.isEmpty {
                        Section(tr("最近网站")) { originOptions(Array(recentOrigins.prefix(200))) }
                    }
                } label: {
                    Label(tr("选择网站"), systemImage: "globe").labelStyle(.iconOnly)
                }
                .fixedSize().help(tr("选择网站")).accessibilityLabel(tr("选择网站"))
            }
        }.padding(.vertical, 10)
        if let origin {
            Text(origin).font(.system(size: 12, design: .monospaced)).textSelection(.enabled).padding(.vertical, 6)
            ForEach(WebsitePermission.allCases) { kind in
                SettingsControlRow(title: kind.title) {
                    Picker(tr(kind.title), selection: preferences.websitePolicy(kind, origin: origin)) {
                        Text(tr("使用默认设置")).tag("default")
                        Text(tr("允许")).tag("allow")
                        Text(tr("阻止")).tag("block")
                    }.labelsHidden().frame(width: 160)
                }
            }
            let remaining = preferences.externalAppPermissions.filter { $0.origin != origin }
            if remaining.count != preferences.externalAppPermissions.count {
                SettingsControlRow(title: "打开飞书客户端", detail: "此网站已获准打开飞书。") {
                    Button(tr("撤销允许")) { preferences.updateExternalAppPermissions(remaining) }
                }
            }
            HStack {
                Button(tr("重置此网站权限")) {
                    for kind in WebsitePermission.allCases { PBEngine.setWebsitePermission(kind.rawValue, origin: origin, policy: "default") }
                    preferences.values.websites.rules[origin] = nil
                    preferences.updateExternalAppPermissions(remaining)
                }
                Spacer()
                Button(tr("清除此网站数据…")) { selectedOrigin = origin; confirmingClear = true }.disabled(busy)
            }.padding(.vertical, 12)
        } else if !originInput.isEmpty {
            Text(tr("请输入包含 http:// 或 https:// 的完整网址。")).font(.caption).foregroundStyle(.red)
        }
        if busy { ProgressView().controlSize(.small) }
        if let result { Text(result).font(.caption).textSelection(.enabled).padding(.top, 8) }
        if let error = preferences.websiteError { Text(error).font(.caption).foregroundStyle(.red).padding(.top, 8) }
        }
        .confirmationDialog(tr("清除此网站数据？"), isPresented: $confirmingClear, titleVisibility: .visible) {
            Button(tr("确认清除"), role: .destructive) { if let selectedOrigin { clear(selectedOrigin) } }
            Button(tr("取消"), role: .cancel) {}
        } message: {
            Text((selectedOrigin ?? "") + "\n" + tr("将删除此来源的本地存储、数据库、离线缓存和网络缓存。Cookie 会按同一主域名清理，其他子域名也可能退出登录。现有网页不会自动刷新，也可能重新写入数据。"))
        }
    }
    private func originOptions(_ origins: [String]) -> some View {
        ForEach(origins, id: \.self) { address in
            Button(address) { originInput = address }
        }
    }

    private func clear(_ origin: String) {
        busy = true; result = nil
        Task { @MainActor in
            do {
                _ = try await store.bookmarkService.call(["op": "clearBrowsingData", "since": 0, "origin": origin,
                    "types": ["cookies", "cache", "cacheStorage", "localStorage", "indexedDB", "fileSystems", "serviceWorkers"]])
                result = tr("已清除此网站数据")
            } catch { result = tr("清理未完成，请重试") + ": " + error.localizedDescription }
            busy = false
        }
    }
}

struct WebsiteLanguageSettings: View {
    @ObservedObject var preferences: Preferences
    private let candidates = [("zh-CN", "简体中文"), ("en-US", "English"), ("zh-TW", "繁體中文"), ("ja", "日本語"), ("ko", "한국어"), ("fr", "Français"), ("de", "Deutsch"), ("es", "Español")]
    private var languages: [String] { preferences.values.websites.resolvedLanguages }
    var body: some View {
        SettingsSectionHeading(title: "网站语言", symbol: "globe", detail: "按顺序向网站提供语言偏好。为兼容跨域请求，发送的语言列表最多占 128 字节。")
        ForEach(Array(languages.enumerated()), id: \.element) { index, code in
            SettingsControlRow(title: Locale(identifier: preferences.values.language).localizedString(forLanguageCode: code) ?? code, detail: code) {
                HStack(spacing: 8) {
                    SettingsIconButton("arrow.up", title: "上移") { move(index, by: -1) }.disabled(index == 0)
                    SettingsIconButton("arrow.down", title: "下移") { move(index, by: 1) }.disabled(index == languages.count - 1)
                    SettingsIconButton("minus.circle", title: "移除") {
                        var list = languages
                        list.remove(at: index)
                        preferences.values.websites.languages = list
                    }.disabled(languages.count == 1)
                }
            }
        }
        HStack {
            Menu {
                ForEach(candidates, id: \.0) { code, title in
                    Button(title) { preferences.values.websites.languages = languages + [code] }
                        .disabled(languages.contains { $0.caseInsensitiveCompare(code) == .orderedSame } || WebsitePreferences.acceptLanguageByteCount(languages + [code]) > 128)
                }
            } label: {
                Label(tr("添加网站语言"), systemImage: "plus")
            }.fixedSize()
            Spacer()
            SettingsIconButton("arrow.counterclockwise", title: "使用系统语言顺序") {
                preferences.values.websites.languages = []
            }
        }.padding(.vertical, 8)
        if let error = preferences.websiteError { Text(error).font(.caption).foregroundStyle(.red) }
    }
    private func move(_ index: Int, by distance: Int) {
        var list = languages; let target = index + distance
        guard list.indices.contains(index), list.indices.contains(target) else { return }
        list.swapAt(index, target); preferences.values.websites.languages = list
    }
}
