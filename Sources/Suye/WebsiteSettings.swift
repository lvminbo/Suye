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
    @State private var busy = false
    @State private var result: String?
    @State private var storageEstimate: String?
    private var origin: String? { WebsiteOrigin.parse(originInput) }
    private var knownOrigins: [String] {
        Set(store.history.compactMap { WebsiteOrigin.parse($0.url) }
            + store.tabs.values.compactMap { WebsiteOrigin.parse($0.url) }
            + savedOrigins).sorted()
    }
    private var savedOrigins: [String] {
        Set(preferences.values.websites.rules.keys).union(preferences.externalAppPermissions.map(\.origin))
            .union(preferences.values.websites.contentBlockingExceptions ?? [])
            .union(preferences.values.websites.thirdPartyCookieExceptions ?? [])
            .union(preferences.values.websites.sleepExceptions ?? []).sorted()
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
        SettingsSectionHeading(title: "外部链接协议", symbol: "arrow.up.right.square")
        protocolRow("mailto", title: "邮件链接")
        protocolRow("tel", title: "电话链接")
        SettingsSectionHeading(title: "连接安全", symbol: "lock.shield")
        SettingsControlRow(title: "始终尝试使用 HTTPS", detail: "由 Chromium 尝试把网页连接升级到 HTTPS。") {
            Toggle("", isOn: Binding(get: { preferences.values.websites.requireHTTPS == true },
                                      set: { preferences.values.websites.requireHTTPS = $0 }))
                .labelsHidden().toggleStyle(.switch).accessibilityLabel(tr("始终尝试使用 HTTPS"))
        }
        SettingsControlRow(title: "安全 DNS", detail: "选择指定提供商后，浏览器的域名查询将发送给该服务。") {
            Picker(tr("安全 DNS"), selection: Binding(get: { preferences.values.websites.secureDNS },
                                                     set: { preferences.values.websites.secureDNS = $0 })) {
                Text(tr("使用内核默认设置")).tag(nil as WebsitePreferences.SecureDNS?)
                ForEach(WebsitePreferences.SecureDNS.allCases, id: \.self) { option in Text(tr(option.title)).tag(Optional(option)) }
            }.labelsHidden()
        }
        SettingsSectionHeading(title: "Cookie", symbol: "cookie")
        SettingsControlRow(title: "阻止第三方 Cookie", detail: "部分嵌入式登录或网站功能可能需要第三方 Cookie。") {
            Toggle("", isOn: Binding(get: { preferences.values.websites.blockThirdPartyCookies ?? (PBEngine.websiteConfiguration()["blockThirdPartyCookies"] as? Bool ?? false) }, set: { preferences.values.websites.blockThirdPartyCookies = $0 }))
                .labelsHidden().toggleStyle(.switch).controlSize(.small).accessibilityLabel(tr("阻止第三方 Cookie"))
        }
        SettingsControlRow(title: "退出时清除 Cookie", detail: "启用后，网站可能会在重新打开 Suye 时要求登录。") {
            Toggle(tr("退出时清除 Cookie"), isOn: Binding(get: { preferences.values.websites.sessionOnlyCookies == true },
                set: { preferences.values.websites.sessionOnlyCookies = $0 }))
                .labelsHidden().toggleStyle(.switch)
        }
        SettingsControlRow(title: "退出时清除网站数据和缓存", detail: "清除 Cookie、网站存储和缓存，保留书签与访问历史。") {
            Toggle(tr("退出时清除网站数据和缓存"), isOn: Binding(
                get: { preferences.values.websites.clearWebsiteDataOnQuit == true },
                set: { preferences.values.websites.clearWebsiteDataOnQuit = $0 }
            )).labelsHidden().toggleStyle(.switch)
        }
        SettingsControlRow(title: "拦截已知广告与跟踪域名", detail: "使用 Suye 内置列表阻止第三方请求。更改后可重新加载网页。") {
            Toggle(tr("拦截已知广告与跟踪域名"), isOn: Binding(
                get: { preferences.values.websites.blockKnownTrackers == true },
                set: { preferences.values.websites.blockKnownTrackers = $0 }
            )).labelsHidden().toggleStyle(.switch)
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
            SettingsControlRow(title: "允许此网站加载被拦截的资源") {
                Toggle(tr("允许此网站加载被拦截的资源"), isOn: exception(\.contentBlockingExceptions, origin: origin))
                    .labelsHidden().toggleStyle(.switch)
            }
            SettingsControlRow(title: "允许此网站使用第三方 Cookie") {
                Toggle(tr("允许此网站使用第三方 Cookie"), isOn: exception(\.thirdPartyCookieExceptions, origin: origin))
                    .labelsHidden().toggleStyle(.switch)
            }
            SettingsControlRow(title: "始终保持此网站的标签活跃") {
                Toggle(tr("始终保持此网站的标签活跃"), isOn: exception(\.sleepExceptions, origin: origin))
                    .labelsHidden().toggleStyle(.switch)
            }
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
                SettingsControlRow(title: "打开外部应用", detail: "此网站已获准在关联的应用中打开链接。") {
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
                Button(tr("清除此网站数据…")) { selectedOrigin = origin }.disabled(busy)
            }.padding(.vertical, 12)
            if let tab = store.tabs.values.first(where: { WebsiteOrigin.parse($0.url) == origin && $0.web != nil && !$0.loading }),
               let page = tab.web {
                SettingsControlRow(title: "网站存储估算") {
                    if let storageEstimate { Text(storageEstimate).settingsSecondaryText() }
                    Button(tr("检查用量")) {
                        page.estimateWebsiteStorage { data in
                            guard self.origin == origin else { return }
                            guard (data?["origin"] as? String).flatMap(WebsiteOrigin.parse) == origin,
                                  let amount = data?["usage"] as? NSNumber, amount.int64Value >= 0 else {
                                storageEstimate = tr("无法读取网站存储估算"); return
                            }
                            storageEstimate = ByteCountFormatter.string(fromByteCount: amount.int64Value, countStyle: .file)
                        }
                    }
                }
            }
        } else if !originInput.isEmpty {
            Text(tr("请输入包含 http:// 或 https:// 的完整网址。")).font(.caption).foregroundStyle(.red)
        }
        if busy { ProgressView().controlSize(.small) }
        if let result { Text(result).font(.caption).textSelection(.enabled).padding(.top, 8) }
        if let error = preferences.websiteError { Text(error).font(.caption).foregroundStyle(.red).padding(.top, 8) }
        if let error = preferences.cookieExceptionError { Text(error).font(.caption).foregroundStyle(.red).padding(.top, 8) }
        }
        .onChange(of: origin) { _, _ in storageEstimate = nil }
        .sheet(isPresented: Binding(get: { selectedOrigin != nil }, set: { if !$0 { selectedOrigin = nil } })) {
            if let origin = selectedOrigin {
                SuyeDialog(title: tr("清除此网站数据？"),
                           message: tr("将清除此网站的存储和缓存。同一主域名下的网站也可能退出登录，已打开的网页可能重新写入数据。"),
                           symbol: "trash", tone: .destructive, detail: origin, detailSymbol: "globe",
                           actionTitle: tr("清除数据"), cancel: { selectedOrigin = nil }) {
                    selectedOrigin = nil
                    clear(origin)
                }
            }
        }
    }
    private func protocolRow(_ kind: String, title: String) -> some View {
        SettingsControlRow(title: title) {
            let choice = Binding(get: { preferences.values.websites.externalProtocols?[kind] ?? "ask" }, set: { value in
                var current = preferences.values.websites.externalProtocols ?? [:]
                current[kind] = value
                preferences.values.websites.externalProtocols = current
            })
            Picker(tr(title), selection: choice) {
                Text(tr("先询问")).tag("ask")
                Text(tr("使用系统应用")).tag("open")
                Text(tr("阻止")).tag("block")
            }.labelsHidden().frame(width: 160)
        }
    }
    private func exception(_ key: WritableKeyPath<WebsitePreferences, [String]?>, origin: String) -> Binding<Bool> {
        Binding(get: { preferences.values.websites[keyPath: key]?.contains(origin) == true }, set: { enabled in
            var values = Set(preferences.values.websites[keyPath: key] ?? [])
            if enabled {
                guard values.count < 200 else { return }
                values.insert(origin)
            } else { values.remove(origin) }
            preferences.values.websites[keyPath: key] = values.isEmpty ? nil : values.sorted()
        })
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
