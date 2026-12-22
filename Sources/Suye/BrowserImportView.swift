import SwiftUI

enum BrowserImportIcons {
    private static var cache: [BrowserImportSource: NSImage] = [:]
    static func image(_ source: BrowserImportSource) -> NSImage {
        if let value = cache[source] { return value }
        let image = source.bundleIDs.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first.map { NSWorkspace.shared.icon(forFile: $0.path) }
            ?? NSImage(systemSymbolName: source == .safari ? "safari" : "globe", accessibilityDescription: source.title)!
        cache[source] = image; return image
    }
}

struct BrowserImportPanel: View {
    private enum FileImport: String, Identifiable {
        case general, arc
        var id: String { rawValue }
    }

    @ObservedObject var store: BrowserStore
    var initialSource: BrowserImportSource? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var source: BrowserImportSource?
    @State private var profiles: [BrowserImportProfile] = []
    @State private var accessDenied = false
    @State private var selectedID: String?
    @State private var kinds: Set<BrowserImportKind> = []
    @State private var request = ImportRequestState()
    @State private var busy = false
    @State private var preview: BrowserImportPreview?
    @State private var result: BrowserImportCounts?
    @State private var error = ""
    @State private var fileImport: FileImport?
    @State private var managePasswords = false
    @State private var restoreArcSidebar = true
    @State private var includeArcOpenTabs = false
    @State private var includeArcSidebar = true
    @State private var arcCounts: [ArcSidebarRole: Int] = [:]
    private var sidebarProfile: BrowserImportProfile? { profiles.first(where: \.isArcSidebar) }
    private var personalProfiles: [BrowserImportProfile] { profiles.filter { !$0.isArcSidebar } }
    private var selectableProfiles: [BrowserImportProfile] { personalProfiles.isEmpty ? profiles : personalProfiles }
    private var selected: BrowserImportProfile? { selectableProfiles.first { $0.id == selectedID } }
    private var additionalSidebar: BrowserImportProfile? {
        includeArcSidebar && selected?.isArcSidebar == false ? sidebarProfile : nil
    }
    private var canPreview: Bool { selected != nil && (!kinds.isEmpty || additionalSidebar != nil) }
    private var selectedArcLinks: [ArcSidebarLink] {
        guard restoreArcSidebar else { return [] }
        return (preview?.arcSidebar ?? []).filter { $0.role != .open || includeArcOpenTabs }
    }
    private var canCommitPreview: Bool {
        guard let preview else { return false }
        return !preview.bookmarks.isEmpty || !preview.history.isEmpty || !selectedArcLinks.isEmpty
    }
    private var accent: Color { Color(nsColor: NSColor(suyeHex: scheme == .dark ? "B8C6B8" : "526959")!) }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 7) {
                    Text(tr(result == nil ? "从浏览器导入" : "导入完成")).font(.system(size: 25, weight: .semibold)).accessibilityAddTraits(.isHeader)
                    Text(tr("书签与历史"))
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: result == nil ? "arrow.down.document" : "checkmark.circle").font(.system(size: 26, weight: .light)).foregroundStyle(accent)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let result {
                        destinations
                        summary(tr("书签"), value: importCount(result.bookmarks, available: preview?.bookmarks.count), symbol: "star")
                        summary(tr("访问历史记录"), value: importCount(result.history, available: preview?.history.count), symbol: "clock")
                        let selectedCounts = Dictionary(grouping: selectedArcLinks, by: \.role).mapValues(\.count)
                        ForEach(ArcSidebarRole.allCases, id: \.self) { role in
                            if let available = selectedCounts[role] {
                                summary(tr(role.label), value: importCount(arcCounts[role, default: 0], available: available), symbol: "sidebar.left")
                            }
                        }
                        ForEach((preview?.items ?? []).filter { $0.warning != nil }) { item in
                            if let warning = item.warning { Text(tr(warning)).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
                        }
                        if let error = preview?.sidebarItem?.error ?? preview?.sidebarItem?.warning {
                            Text(tr("Arc 侧栏") + " · " + tr(error)).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                        if !error.isEmpty {
                            Text(tr("部分资料未导入，请重试。") + " " + error).font(.caption).foregroundStyle(.red).textSelection(.enabled)
                            Button(tr("重试")) { self.result = nil; commit() }.disabled(busy)
                        }
                        if !store.isPrivate && !store.isGuest {
                            Text(tr("密码和扩展需单独确认，登录状态不会随链接导入。"))
                                .font(.caption).foregroundStyle(.secondary)
                            HStack {
                                Button(tr("管理密码…")) { managePasswords = true }
                                Button(tr("管理扩展…")) {
                                    dismiss()
                                    DispatchQueue.main.async { store.showExtensionSettings?() }
                                }
                            }
                        }
                    } else {
                        browserChoices
                        if source != nil {
                            Divider()
                            if source == .arc {
                                HStack {
                                    Label(tr("本机 Arc 资料"), systemImage: "internaldrive").font(.headline)
                                    Spacer()
                                    Button(tr("选择已保存的 Arc 导出文件…")) { fileImport = .arc }.disabled(busy)
                                }
                                Text(tr("无需启动 Arc。导出文件只包含链接，无法恢复访问历史或登录状态。"))
                                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                            profileChoices
                        }
                        if let preview {
                            Divider()
                            destinations
                            if let item = preview.sidebarItem {
                                let summary = item.error ?? String(item.count)
                                Text(tr("Arc 侧栏") + " · " + tr(summary))
                                    .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                                if let warning = item.warning {
                                    Text(tr(warning)).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            if !preview.arcSidebar.isEmpty {
                                ArcSidebarImportOptions(links: preview.arcSidebar, restoresSidebar: $restoreArcSidebar,
                                                       includesOpenTabs: $includeArcOpenTabs).disabled(busy)
                            }
                            ForEach(preview.items.filter { $0.error != nil }) { item in
                                if let error = item.error {
                                    Text(importTitle(item.kind) + " · " + tr(error)).font(.system(size: 11)).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            ForEach(preview.items.filter { $0.warning != nil }) { item in
                                if let warning = item.warning {
                                    Text(tr(warning)).font(.system(size: 11)).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            if preview.sidebarItem?.error != nil || preview.items.contains(where: { $0.error != nil }) {
                                Text(tr("仅导入成功读取的项目。"))
                                    .font(.system(size: 11)).foregroundStyle(.secondary)
                            } else if !canCommitPreview {
                                Text(tr("所选项目中没有可导入的记录。")) .font(.system(size: 12)).foregroundStyle(.secondary)
                            }
                        }
                        if !error.isEmpty { Text(tr(error)).font(.system(size: 12)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
                    }
                }.padding(.vertical, 2).padding(.trailing, 3)
            }.frame(maxHeight: .infinity)
            Divider()
            HStack {
                if result == nil { Button(tr("从文件导入…")) { fileImport = .general }.disabled(busy) }
                Spacer()
                Button(tr(result == nil ? "取消" : "完成")) { dismiss() }
                if result == nil {
                    Button(tr(preview == nil ? "预览资料" : "确认导入")) {
                        if preview == nil { readPreview() } else { commit() }
                    }.buttonStyle(.borderedProminent).disabled(busy || !canPreview || (preview != nil && !canCommitPreview))
                }
            }
        }.padding(28).frame(width: 650, height: 520)
            .background(Color(nsColor: .windowBackgroundColor)).tint(accent)
            .sheet(isPresented: $managePasswords) {
                BrowserCredentialPanel(store: .local(profile: LocalFiles.directory, bundleID: Bundle.main.bundleIdentifier))
            }
            .sheet(item: $fileImport) { ImportPanel(store: store, arcOnly: $0 == .arc) }
            .onAppear { if let initialSource, source == nil { chooseSource(initialSource) } }
            .onDisappear { request.invalidate() }
    }

    private var destinations: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let preview, !preview.bookmarks.isEmpty || !preview.history.isEmpty {
                Text(tr("书签可在书签管理器查看，历史记录可按 ⇧⌘H 查看。"))
            }
            if result != nil && !selectedArcLinks.isEmpty {
                Text(tr("Favorites → 常驻方块　固定标签 → 固定目录　普通标签 → 可选"))
            }
        }.font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
    @ViewBuilder private var profileChoices: some View {
        if let selected {
            Text(tr("个人资料")).font(.system(size: 13, weight: .semibold))
            if selectableProfiles.count > 1 {
                Picker(tr("个人资料"), selection: Binding(get: { selectedID ?? selected.id }, set: { selectProfile($0) })) {
                    ForEach(selectableProfiles) { profile in Text(profileName(profile)).tag(profile.id) }
                }.labelsHidden().disabled(busy)
            } else {
                Text(profileName(selected)).font(.system(size: 13))
            }

            HStack(spacing: 24) {
                ForEach(selected.isArcSidebar ? [.bookmarks] : BrowserImportKind.allCases, id: \.self) { kind in
                    Toggle(kindTitle(kind), isOn: Binding(get: { kinds.contains(kind) }, set: { value in
                        if value { kinds.insert(kind) } else { kinds.remove(kind) }
                        resetPreview()
                    })).disabled(busy || !selected.availableKinds.contains(kind))
                }
            }.toggleStyle(.checkbox).font(.system(size: 13))
            if !selected.isArcSidebar && sidebarProfile != nil {
                Toggle(tr("导入 Arc 侧栏"), isOn: $includeArcSidebar)
                    .toggleStyle(.checkbox).font(.system(size: 13)).disabled(busy)
                    .onChange(of: includeArcSidebar) { _, _ in resetPreview() }
            } else if selected.isArcSidebar {
                Text(tr("访问历史需从 Arc 个人资料导入。")).font(.caption).foregroundStyle(.secondary)
            }
        }

        if busy {
            HStack(spacing: 9) {
                ProgressView().controlSize(.small)
                Text(tr(selected == nil ? "正在查找浏览器资料…" : "正在读取资料…")).font(.system(size: 12)).foregroundStyle(.secondary)
            }
        } else if accessDenied, let source {
            VStack(alignment: .leading, spacing: 8) {
                Text(tr("部分浏览器资料需要 macOS 授权。请在系统设置的「文件与文件夹」中允许 Suye 访问所选浏览器。"))
                    .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button(tr("打开系统设置…")) {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_FilesAndFolders")!)
                    }
                    Button(tr("重新查找")) { chooseSource(source) }
                }
            }
        } else if profiles.isEmpty {
            Text(tr("未找到可导入的书签或历史。也可以从文件导入。"))
                .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func profileName(_ profile: BrowserImportProfile) -> String {
        profile.isArcSidebar || profile.source == .safari ? tr(profile.name) : profile.name
    }

    private var browserChoices: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
            ForEach(BrowserImportSource.allCases) { browser in
                Button { chooseSource(browser) } label: {
                    HStack(spacing: 9) {
                        Image(nsImage: BrowserImportIcons.image(browser)).resizable().frame(width: 26, height: 26)
                        Text(browser == .chrome ? "Chrome" : browser == .edge ? "Edge" : browser.title).font(.system(size: 11, weight: .medium)).lineLimit(2)
                        Spacer(minLength: 0)
                    }.padding(12).frame(maxWidth: .infinity).frame(height: 46)
                        .background(accent.opacity(source == browser ? 0.16 : 0.035), in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(source == browser ? accent : .primary.opacity(0.10), lineWidth: source == browser ? 1.5 : 1))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(busy).accessibilityLabel(browser.title).accessibilityAddTraits(source == browser ? .isSelected : [])
            }
        }
    }
    private func importTitle(_ kind: BrowserImportKind) -> String {
        tr(kind == .bookmarks && selected?.isArcSidebar == true ? "Arc 侧栏" : kind.title)
    }
    private func kindTitle(_ kind: BrowserImportKind) -> String {
        guard let item = preview?.items.first(where: { $0.kind == kind }) else { return importTitle(kind) }
        return importTitle(kind) + " · " + (item.error == nil ? String(item.count) : tr("无法读取"))
    }
    private func summary(_ title: String, value: String, symbol: String) -> some View {
        HStack(spacing: 10) { Image(systemName: symbol).foregroundStyle(accent).frame(width: 20); Text(title); Spacer(); Text(value).monospacedDigit().fontWeight(.medium) }.font(.system(size: 13))
    }
    private func importCount(_ added: Int, available: Int?) -> String {
        guard error.isEmpty, let available, available > added else { return String(added) }
        return String(format: tr("已添加 %lld · 已跳过 %lld"), Int64(added), Int64(available - added))
    }
    private func resetPreview() { request.invalidate(); preview = nil; error = "" }
    private func selectProfile(_ id: String) {
        selectedID = id; resetPreview()
        kinds = selected?.availableKinds ?? []
    }
    private func chooseSource(_ value: BrowserImportSource) {
        source = value; profiles = []; selectedID = nil; accessDenied = false; preview = nil; error = ""; busy = true
        includeArcSidebar = true
        restoreArcSidebar = true
        includeArcOpenTabs = false
        let token = request.begin(kind: value.rawValue)
        let home = BrowserImportEnvironment.home
        DispatchQueue.global(qos: .userInitiated).async {
            let found = BrowserProfileDiscovery.discover(value, home: home)
            DispatchQueue.main.async {
                guard request.accepts(token, kind: value.rawValue), source == value else { return }
                profiles = found.profiles; accessDenied = found.accessDenied; busy = false
                if let first = selectableProfiles.first { selectProfile(first.id) }
            }
        }
    }
    private func readPreview() {
        guard let profile = selected, canPreview else { return }
        busy = true; error = ""
        let selectedKinds = kinds, sidebar = additionalSidebar, token = request.begin(kind: profile.id)
        DispatchQueue.global(qos: .userInitiated).async {
            let data = BrowserImportReader.preview(profile, kinds: selectedKinds, includingSidebar: sidebar)
            DispatchQueue.main.async {
                guard request.accepts(token, kind: profile.id), selectedID == profile.id, kinds == selectedKinds,
                      additionalSidebar?.id == sidebar?.id else { return }
                preview = data; busy = false
            }
        }
    }
    private func commit() {
        guard let preview, preview.profileID == selectedID, preview.kinds == kinds,
              preview.sidebarProfileID == additionalSidebar?.id, canCommitPreview, !busy, result == nil else { return }
        busy = true
        let sidebar = selectedArcLinks
        store.importBrowserData(bookmarks: preview.bookmarks, history: preview.history, sidebar: sidebar) { added, restored, failure in
            busy = false
            result = added
            arcCounts = restored
            error = failure
        }
    }
}

struct ArcSidebarImportOptions: View {
    let links: [ArcSidebarLink]
    @Binding var restoresSidebar: Bool
    @Binding var includesOpenTabs: Bool

    var body: some View {
        let counts = Dictionary(grouping: links, by: \.role).mapValues(\.count)
        let folders = Set(links.lazy.filter { $0.role == .pinned }.map {
            $0.destinationPath.isEmpty ? tr("固定区") : $0.destinationPath.joined(separator: " › ")
        }).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        VStack(alignment: .leading, spacing: 7) {
            Toggle(tr("同时恢复 Arc 侧栏标签"), isOn: $restoresSidebar)
            Text(tr("Favorites → 常驻方块　固定标签 → 固定目录　普通标签 → 可选"))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if restoresSidebar {
                ForEach([ArcSidebarRole.favorite, .pinned], id: \.self) { role in
                    if let count = counts[role] {
                        Label(tr(role.label) + " · \(count)", systemImage: role == .favorite ? "square.grid.2x2" : "folder")
                            .foregroundStyle(.secondary)
                    }
                }
                if !folders.isEmpty {
                    DisclosureGroup(tr("查看固定目录")) {
                        ForEach(folders, id: \.self) { folder in
                            Text(folder).foregroundStyle(.secondary).lineLimit(1).help(folder)
                        }
                    }
                }
                if let count = counts[.open] {
                    Toggle(tr("同时导入普通标签") + " · \(count)", isOn: $includesOpenTabs)
                }
            }
        }.font(.system(size: 12))
    }
}
