import SwiftUI

struct BrowserSafetyPanel: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var preferences: Preferences
    @ObservedObject var updates: ApplicationUpdates
    let showSection: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    private var grantedOrigins: Int {
        let grants = preferences.values.websites.rules.filter { $0.value.values.contains("allow") }.keys
        return Set(grants).union(preferences.externalAppPermissions.map(\.origin)).count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(tr("安全检查")).font(.title2.weight(.semibold))
            GroupBox {
                control("Chromium", "\(PBEngine.version())") {
                    if updates.available {
                        Button(tr("检查更新…")) { updates.check() }.disabled(!updates.canCheck)
                    }
                }
                Divider()
                control(tr("连接安全"), preferences.websiteError ?? tr(preferences.values.websites.requireHTTPS == true ? "已启用 HTTPS 优先" : "使用内核默认设置")) {
                    Button(tr("网站设置")) { showSection("网站设置") }
                }
                Divider()
                control(tr("已记住的权限"), String(format: tr("%lld 个网站获准使用权限"), Int64(grantedOrigins))) {}
                Divider()
                control(tr("扩展"), String(format: tr("%lld 个已启用的扩展"), Int64(store.extensions.filter { $0.enabled != false }.count))) {
                    Button(tr("管理扩展")) { showSection("扩展") }
                }
            }
            HStack { Spacer(); Button(tr("关闭")) { dismiss() }.keyboardShortcut(.cancelAction) }
        }.padding(18).frame(width: 490)
    }

    private func control<Actions: View>(_ title: String, _ detail: String, @ViewBuilder actions: () -> Actions) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).fontWeight(.medium)
                Text(detail).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Spacer()
            actions()
        }.padding(7)
    }
}
