import SwiftUI

struct ExtensionsSettings: View {
    @ObservedObject var store: BrowserStore
    @State private var importing = false
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button(tr("从 Chrome 迁移扩展…")) { importing = true }
                Spacer()
                SettingsIconButton("arrow.up.right.square", title: "打开扩展管理") {
                    openExtensions(store, url: "chrome://extensions/")
                }
                SettingsIconButton("building.2", title: "查看 Chromium 管理策略") {
                    openExtensions(store, url: "chrome://policy/")
                }
            }
            if store.extensionRestartNeeded {
                HStack {
                    Text(tr("扩展配置已保存，重启后生效。")).font(.system(size: 12)).settingsSecondaryText()
                    Spacer(); Button(tr("重启 Suye")) { store.restartApplication?() }
                }.padding(12).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            }
            if store.extensions.isEmpty {
                Text(tr("尚未迁移扩展。")).font(.system(size: 12)).settingsSecondaryText()
            }
            ForEach(store.extensions) { item in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Image(systemName: "puzzlepiece.extension").font(.system(size: 20)).settingsSecondaryText()
                        VStack(alignment: .leading, spacing: 3) { Text(item.name).font(.system(size: 13, weight: .medium)); Text(item.version).font(.system(size: 11)).settingsSecondaryText() }
                        Spacer()
                        Toggle("", isOn: Binding(get: { store.extensions.first { $0.id == item.id }?.enabled != false },
                                                 set: { store.setExtensionEnabled(item.id, enabled: $0) }))
                            .labelsHidden().toggleStyle(.switch).controlSize(.small).accessibilityLabel(item.name)
                    }
                    if let permissions = item.permissions, !permissions.isEmpty {
                        DisclosureGroup(tr("权限")) {
                            Text(permissions.joined(separator: ", ")).font(.caption).settingsSecondaryText()
                                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }.font(.system(size: 12))
                    }
                    if let matches = item.siteMatches, !matches.isEmpty {
                        DisclosureGroup(tr("可运行内容脚本的网站")) {
                            Text(matches.joined(separator: "\n")).font(.caption).settingsSecondaryText()
                                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }.font(.system(size: 12))
                    }
                    SettingsDivider()
                }.padding(.vertical, 7)
            }
            Text(tr("Chrome 扩展在独立窗口中运行。"))
                .font(.system(size: 12)).settingsSecondaryText().fixedSize(horizontal: false, vertical: true)
        }.sheet(isPresented: $importing) { ExtensionImportPanel(store: store) }
    }
}
struct ExtensionImportPanel: View {
    @ObservedObject var store: BrowserStore
    @Environment(\.dismiss) private var dismiss
    @State private var candidates: [ExtensionCandidate] = []
    @State private var selected = Set<String>()
    @State private var error = ""
    @State private var busy = false
    @State private var completed: Int?
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(tr("迁移 Chrome 扩展")).font(.title2)
            if let completed {
                Text(tr("已迁移扩展数量") + ": \(completed)")
                Text(tr("扩展文件已复制到 Suye，重启后可以运行。源浏览器的资料不会修改。")) .font(.system(size: 12)).foregroundStyle(.secondary)
            } else {
                Text(tr("选择 Chrome 的 Extensions 文件夹或单个扩展目录。确认名称和权限后再迁移；重启后所选扩展将获得这些权限。")) .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button(tr("选择扩展文件夹…")) { choose() }.disabled(busy)
                if !candidates.isEmpty {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            ForEach(candidates) { item in
                                VStack(alignment: .leading, spacing: 6) {
                                    Toggle(isOn: Binding(get: { selected.contains(item.id) }, set: { if $0 { selected.insert(item.id) } else { selected.remove(item.id) } })) {
                                        let version = store.extensions.first(where: { $0.id == item.id }).map { $0.version + " → " + item.version } ?? item.version
                                        Text(item.name + " · " + version).font(.system(size: 13, weight: .medium))
                                    }.disabled(!item.supported || busy)
                                    Text(item.supported ? (tr("权限") + ": " + (item.permissions.isEmpty ? tr("无额外权限") : item.permissions.joined(separator: ", "))) : tr("当前仅支持 Manifest V3 扩展。")) .font(.system(size: 11)).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).padding(.leading, 21)
                                    if !item.siteMatches.isEmpty {
                                        LabeledContent(tr("可运行内容脚本的网站"), value: item.siteMatches.joined(separator: ", "))
                                            .font(.caption).textSelection(.enabled).padding(.leading, 21)
                                    }
                                    Divider()
                                }
                            }
                        }.padding(.trailing, 6)
                    }.frame(height: 240)
                }
                if !error.isEmpty { Text(error).font(.system(size: 12)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer(); Button(tr(completed == nil ? "取消" : "完成")) { dismiss() }.disabled(busy)
                if completed == nil { Button(tr("确认迁移并授权")) { install() }.buttonStyle(.borderedProminent).disabled(selected.isEmpty || busy) }
            }
        }.padding(25).frame(width: 540)
    }
    private func choose() {
        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let root = panel.url else { return }
        busy = true; error = ""; selected = []
        DispatchQueue.global(qos: .userInitiated).async {
            do { let items = try ExtensionInstaller.inspect(root); DispatchQueue.main.async { candidates = items; busy = false } }
            catch { DispatchQueue.main.async { self.error = tr(error.localizedDescription); busy = false } }
        }
    }
    private func install() {
        let items = candidates.filter { selected.contains($0.id) }
        busy = true; error = ""
        DispatchQueue.global(qos: .userInitiated).async {
            var installed: [ImportedExtension] = [], failures: [String] = []
            for item in items { do { installed.append(try ExtensionInstaller.install(item)) } catch { failures.append(item.name + ": " + error.localizedDescription) } }
            DispatchQueue.main.async {
                busy = false
                guard store.recordImportedExtensions(installed) else {
                    error = tr("无法保存本地资料")
                    return
                }
                if failures.isEmpty { completed = installed.count }
                else { error = failures.joined(separator: "\n"); candidates.removeAll { row in installed.contains { $0.id == row.id } }; selected.subtract(installed.map(\.id)) }
            }
        }
    }
}
func openExtensions(_ store: BrowserStore, url: String) {
    if !PBEngine.openExtensionBrowser(withURL: url, title: tr("Suye 扩展")) {
        store.message = .init(title: tr("无法打开扩展浏览窗口。"), symbol: "puzzlepiece.extension")
    }
}
struct ExtensionPicker: View {
    @ObservedObject var store: BrowserStore
    @EnvironmentObject private var preferences: Preferences
    var url: String
    var showBookmarks: () -> Void
    var showSiteAppearance: (() -> Void)?
    var dismiss: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let origin = WebsiteOrigin.parse(url), !store.isPrivate {
                Menu {
                    ForEach(WebsitePermission.allCases) { kind in
                        Picker(tr(kind.title), selection: preferences.websitePolicy(kind, origin: origin)) {
                            Text(tr("使用默认设置")).tag("default")
                            Text(tr("允许")).tag("allow")
                            Text(tr("阻止")).tag("block")
                        }.pickerStyle(.menu)
                    }
                } label: { Label(tr("当前网站权限"), systemImage: "hand.raised") }
                .help(origin)
            }
            if let showSiteAppearance {
                Button(action: showSiteAppearance) {
                    Label(tr("站点外观…"), systemImage: "paintbrush").frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(.borderless)
                Divider()
            }
            Text(tr("扩展")).font(.system(size: 14, weight: .semibold))
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), alignment: .leading, spacing: 12) {
                    tile(tr("书签"), action: showBookmarks) {
                        Image(systemName: "star").font(.system(size: 25))
                    }.overlay(alignment: .topTrailing) {
                        let pinned = preferences.values.showsBookmarkAddressBarIcon
                        let label = tr(pinned ? "隐藏书签图标" : "显示书签图标")
                        pinButton(pinned: pinned) {
                            store.setBookmarkAddressBarIconVisible(!pinned)
                        }.help(label).accessibilityLabel(label)
                    }
                    ForEach(store.extensions.filter { $0.enabled != false }) { item in
                        tile(item.name, action: { openExtensions(store, url: url); dismiss() }) {
                            ExtensionIcon(item: item, size: 25)
                        }.help(item.name + " · " + tr("在独立窗口中使用扩展"))
                            .disabled(!store.loadedExtensionIDs.contains(item.id) || store.extensionRestartNeeded)
                            .overlay(alignment: .topTrailing) {
                                let pinned = item.pinnedToAddressBar == true
                                let label = tr(pinned ? "从网址栏取消固定" : "固定到网址栏")
                                pinButton(pinned: pinned) {
                                    store.setExtensionPinned(item.id, pinned: !pinned)
                                }.help(label).accessibilityLabel(item.name + " · " + label)
                            }
                    }
                    tile(tr("添加扩展"), action: { dismiss(); store.showExtensionSettings?() }) {
                        Image(systemName: "plus").font(.system(size: 23, weight: .light))
                    }.help(tr("添加扩展…")).accessibilityLabel(tr("添加扩展…"))
                }.padding(.top, 4).padding(.trailing, 3)
            }.frame(height: min(260, CGFloat((store.extensions.filter { $0.enabled != false }.count + 5) / 4) * 96))
            Text(tr("点按图钉，将扩展固定到网址栏。")).font(.system(size: 11)).foregroundStyle(.secondary)
            if store.extensionRestartNeeded { Text(tr("扩展配置已保存，重启后生效。")).font(.system(size: 11)).foregroundStyle(.secondary) }
            Divider()
            Button(tr("管理与迁移扩展…")) { dismiss(); store.showExtensionSettings?() }
        }.padding(16).frame(width: 320)
    }

    private func tile<Icon: View>(_ title: String, action: @escaping () -> Void, @ViewBuilder icon: () -> Icon) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                icon().frame(maxWidth: .infinity).frame(height: 52).accessibilityHidden(true)
                    .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
                Text(title).font(.system(size: 10)).lineLimit(2).frame(height: 28, alignment: .top)
            }.contentShape(Rectangle())
        }.buttonStyle(ChromeIconButtonStyle())
    }

    private func pinButton(pinned: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: pinned ? "pin.fill" : "pin")
                .font(.system(size: 11, weight: .semibold)).frame(width: 23, height: 23)
                .background(.regularMaterial, in: Circle()).contentShape(Circle())
        }.buttonStyle(.plain)
            .accessibilityValue(tr(pinned ? "已固定" : "未固定"))
            .offset(x: 3, y: -3)
    }
}

struct ExtensionIcon: View {
    let item: ImportedExtension
    var size: CGFloat
    var body: some View {
        Group {
            if let image = ExtensionArtwork.image(for: item) { Image(nsImage: image).resizable().scaledToFit() }
            else { Image(systemName: "puzzlepiece.extension.fill").resizable().scaledToFit().foregroundStyle(.secondary) }
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}
private enum ExtensionArtwork {
    private static let cache = NSCache<NSString, NSImage>()
    static func image(for item: ImportedExtension) -> NSImage? {
        guard let root = ExtensionInstaller.activePaths([item]).first.map({ URL(fileURLWithPath: $0) }) else { return nil }
        let key = (root.path + "/" + item.version) as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let data = try? Data(contentsOf: root.appendingPathComponent("manifest.json")),
              let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let action = manifest["action"] as? [String: Any]
        let icons = action?["default_icon"] as? [String: String] ?? manifest["icons"] as? [String: String] ?? [:]
        let paths = icons.keys.sorted { (Int($0) ?? 0) > (Int($1) ?? 0) }.compactMap { icons[$0] }
            + [action?["default_icon"] as? String].compactMap { $0 }
        for path in paths {
            let file = root.appendingPathComponent(path).standardizedFileURL.resolvingSymlinksInPath()
            guard file.path.hasPrefix(root.resolvingSymlinksInPath().path + "/"),
                  let bytes = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, bytes <= 2_000_000,
                  let image = NSImage(contentsOf: file) else { continue }
            cache.setObject(image, forKey: key); return image
        }
        return nil
    }
}
