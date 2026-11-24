import SwiftUI

struct NotesSidebar: View {
    @ObservedObject var library: NotesLibrary
    @ObservedObject var session: NotesSession
    let palette: SidebarPalette
    let openSettings: () -> Void
    @State private var query = ""
    @State private var results: Set<URL> = []
    @State private var preferencesOpen = false
    @State private var trashTarget: NoteFile?
    @State private var renameTarget: NoteFile?
    @State private var newName = ""
    private var searching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var entries: [NoteTreeEntry] {
        NoteTreeEntry.build(files: searching ? library.files.filter { results.contains($0.url) } : library.files, preferences: library.preferences)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 2) {
                Text(tr("笔记")).font(.system(size: 14, weight: .semibold)).padding(.leading, 6).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                iconButton("plus", "新建笔记", size: 13, width: 24, height: 27) { library.newNote(in: session) }
                    .accessibilityIdentifier("suye-note-new")
                Menu {
                    Button(tr("打开本地文件夹…")) { library.chooseFolder(importing: false) }
                    Button(tr("导入笔记目录…")) { library.chooseFolder(importing: true) }
                    Divider()
                    Button(tr("在 Finder 中显示")) { NSWorkspace.shared.activateFileViewerSelecting([library.root]) }
                    Button(tr("重新读取笔记目录")) { library.refresh() }
                } label: {
                    Image(systemName: "folder").font(.system(size: 14)).frame(width: 25, height: 27)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help(tr("笔记文件夹")).accessibilityLabel(tr("笔记文件夹"))
                    .accessibilityIdentifier("suye-note-folders").disabled(library.busy)
                iconButton("slider.horizontal.3", "笔记设置", size: 13, width: 26, height: 27) { preferencesOpen.toggle() }
                    .popover(isPresented: $preferencesOpen, arrowEdge: .trailing) {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(tr("笔记设置")).font(.system(size: 15, weight: .semibold))
                            NotesPreferencesControls(library: library)
                            Button(tr("打开完整设置…")) { preferencesOpen = false; openSettings() }.buttonStyle(.link)
                        }.padding(16).frame(width: 298)
                    }
            }
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").accessibilityHidden(true)
                TextField(tr("搜索笔记"), text: $query).textFieldStyle(.plain).accessibilityIdentifier("suye-note-search")
                if searching {
                    iconButton("xmark.circle.fill", "清除搜索", size: 12, width: 17, height: 18) { query = "" }
                }
            }.font(.system(size: 12)).padding(.horizontal, 8).frame(height: 28)
                .background(.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 7))
            if library.busy {
                HStack(spacing: 7) { ProgressView().controlSize(.small); Text(tr("正在导入笔记，请稍候")) }
                    .font(.system(size: 11)).foregroundStyle(palette.text.secondary.color).padding(.horizontal, 6)
            } else if let notice = library.notice {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle").accessibilityHidden(true)
                    Text(notice).lineLimit(2)
                    Spacer(minLength: 0)
                    iconButton("xmark", "关闭提示", width: 16, height: 16) { library.notice = nil }
                }.font(.system(size: 11)).foregroundStyle(palette.text.secondary.color).padding(.horizontal, 6)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        rootRow
                        if !library.folded.contains("") || searching {
                            ForEach(entries) { entry in treeRow(entry, depth: 1) }
                            if entries.isEmpty {
                                Text(tr(searching ? "没有匹配的笔记" : "文件夹还没有笔记"))
                                    .font(.system(size: 11)).foregroundStyle(palette.text.secondary.color)
                                    .padding(.horizontal, 13).padding(.vertical, 12)
                            }
                        }
                    }.padding(.bottom, 4)
                }.onChange(of: session.active) { _, selected in
                    guard library.preferences.revealCurrent, let selected, let path = NotesFiles.relative(selected, in: library.root) else { return }
                    library.reveal(selected)
                    DispatchQueue.main.async { proxy.scrollTo(path) }
                }
            }
        }
        .task(id: SearchState(query: query, files: library.files)) {
            guard searching else { results = []; return }
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            let matches = await library.search(query)
            if !Task.isCancelled { results = matches }
        }
        .onAppear { library.refresh() }
        .onChange(of: library.root) { _, root in query = ""; session.retain(in: root) }
        .alert(tr("将笔记移到废纸篓？"), isPresented: Binding(get: { trashTarget != nil }, set: { if !$0 { trashTarget = nil } }),
               presenting: trashTarget) { file in
            Button(tr("移到废纸篓"), role: .destructive) { library.trash(file.url, in: session) }
            Button(tr("取消"), role: .cancel) {}
        } message: { Text($0.url.lastPathComponent) }
        .alert(tr("重命名笔记"), isPresented: Binding(get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } }),
               presenting: renameTarget) { file in
            TextField(tr("文件名"), text: $newName)
            Button(tr("保存")) { library.rename(file.url, to: newName, in: session) }
            Button(tr("取消"), role: .cancel) {}
        }
    }

    private struct SearchState: Equatable { let query: String; let files: [NoteFile] }
    private var rowHeight: CGFloat { library.preferences.density == .compact ? 26 : 32 }

    private var rootRow: some View {
        folderRow(library.root.lastPathComponent, path: "", depth: 0)
            .contextMenu {
                Button(tr("新建笔记")) { library.newNote(in: session) }
                Button(tr("在 Finder 中显示")) { NSWorkspace.shared.activateFileViewerSelecting([library.root]) }
            }
    }

    private func treeRow(_ entry: NoteTreeEntry, depth: Int) -> AnyView {
        if let file = entry.file {
            return AnyView(noteRow(file, depth: depth).id(entry.path))
        }
        let folder = library.root.appendingPathComponent(entry.path, isDirectory: true)
        return AnyView(VStack(alignment: .leading, spacing: 0) {
            folderRow(entry.name, path: entry.path, depth: depth).contextMenu {
                Button(tr("新建笔记")) { library.newNote(in: session, folder: folder) }
                Button(tr("在 Finder 中显示")) { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
            }
            if searching || !library.folded.contains(entry.path) {
                ForEach(entry.children) { child in treeRow(child, depth: depth + 1) }
            }
        })
    }

    private func folderRow(_ name: String, path: String, depth: Int) -> some View {
        let folded = library.folded.contains(path) && !searching
        return Button { library.setFolded(!folded, path: path) } label: {
            HStack(spacing: 5) {
                Image(systemName: folded ? "chevron.right" : "chevron.down").font(.system(size: 8, weight: .semibold)).frame(width: 9)
                Image(systemName: "folder.fill").font(.system(size: 12)).opacity(0.8)
                Text(name).font(.system(size: 12, weight: depth == 0 ? .semibold : .medium)).lineLimit(1)
                Spacer(minLength: 0)
            }.foregroundStyle(depth == 0 ? palette.text.primary.color : palette.text.secondary.color)
                .padding(.leading, 5 + CGFloat(min(depth, 8)) * 10).padding(.trailing, 5)
                .frame(height: rowHeight).contentShape(Rectangle())
        }.buttonStyle(ChromeIconButtonStyle()).help(name).accessibilityLabel(name)
            .accessibilityValue(tr(folded ? "已折叠" : "已展开"))
    }

    private func noteRow(_ file: NoteFile, depth: Int) -> some View {
        let selected = session.active == file.url
        let name = library.preferences.showExtensions ? file.url.lastPathComponent : file.name
        return Button { library.open(file.url, in: session) } label: {
            HStack(spacing: 6) {
                Image(systemName: "folder").font(.system(size: 12)).accessibilityHidden(true)
                Text(name).font(.system(size: 12, weight: selected ? .medium : .regular)).lineLimit(1)
                Spacer(minLength: 0)
            }.foregroundStyle(selected ? palette.selectionText.primary.color : palette.text.primary.color)
                .padding(.leading, 13 + CGFloat(min(depth, 8)) * 10).padding(.trailing, 5)
                .frame(height: rowHeight).background(selected ? palette.selection.color : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }.buttonStyle(ChromeIconButtonStyle()).help(file.url.lastPathComponent)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("suye-note-file-" + file.relativePath)
            .contextMenu {
                Button(tr("重命名笔记")) { newName = file.name; renameTarget = file }
                Button(tr("在 Finder 中显示")) { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }
                Divider()
                Button(tr("移到废纸篓"), role: .destructive) { trashTarget = file }
            }
    }
}

struct NotesPreferencesControls: View {
    @ObservedObject var library: NotesLibrary
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(tr("目录")).settingsSecondaryText().accessibilityAddTraits(.isHeader)
            Divider()
            Picker(tr("显示密度"), selection: $library.preferences.density) {
                Text(tr("紧凑")).tag(NotesPreferences.Density.compact)
                Text(tr("舒适")).tag(NotesPreferences.Density.comfortable)
            }
            Picker(tr("笔记排序"), selection: $library.preferences.order) {
                Text(tr("名称")).tag(NotesPreferences.Order.name)
                Text(tr("最近修改")).tag(NotesPreferences.Order.modified)
            }
            Toggle(tr("文件夹优先"), isOn: $library.preferences.foldersFirst)
            Toggle(tr("显示 Markdown 扩展名"), isOn: $library.preferences.showExtensions)
            Toggle(tr("打开笔记时展开路径"), isOn: $library.preferences.revealCurrent)
            Text(tr("编辑器")).settingsSecondaryText().accessibilityAddTraits(.isHeader).padding(.top, 4)
            Divider()
            Picker(tr("正文字号"), selection: $library.preferences.fontSize) {
                ForEach([13, 15, 17, 19], id: \.self) { Text(String($0)).tag($0) }
            }
            Picker(tr("正文宽度"), selection: $library.preferences.width) {
                Text(tr("窄")).tag(NotesPreferences.Width.narrow)
                Text(tr("标准")).tag(NotesPreferences.Width.normal)
                Text(tr("宽")).tag(NotesPreferences.Width.wide)
            }
            Picker(tr("插入菜单触发键"), selection: $library.preferences.trigger) {
                Text("\\  /  /").tag(NotesPreferences.Trigger.both)
                Text("\\").tag(NotesPreferences.Trigger.backslash)
                Text("/").tag(NotesPreferences.Trigger.slash)
            }
        }.font(.system(size: 12)).controlSize(.small)
    }
}

struct NotesSettingsPage: View {
    @ObservedObject var library: NotesLibrary
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsControlRow(title: "笔记文件夹", symbol: "folder") {
                Text(library.root.path).lineLimit(1).truncationMode(.middle).settingsSecondaryText()
                    .help(library.root.path)
            }.id("笔记文件夹")
            HStack {
                Button(tr("打开本地文件夹…")) { library.chooseFolder(importing: false) }
                Button(tr("导入笔记目录…")) { library.chooseFolder(importing: true) }
                Button(tr("在 Finder 中显示")) { NSWorkspace.shared.activateFileViewerSelecting([library.root]) }
            }.disabled(library.busy)
            if library.root != library.managed {
                Button(tr("使用 Suye 笔记文件夹")) { library.useFolder(library.managed) }.disabled(library.busy)
            }
            if let notice = library.notice { Text(notice).settingsSecondaryText() }
            NotesPreferencesControls(library: library).id("笔记显示与编辑")
        }.alert(tr("笔记"), isPresented: Binding(get: { library.message != nil }, set: { if !$0 { library.message = nil } })) {
            Button(tr("好")) { library.message = nil }
        } message: { Text(library.message ?? "") }
    }
}

struct NotesWorkspace: View {
    @ObservedObject var library: NotesLibrary
    @ObservedObject var session: NotesSession
    let pageTitle: String?
    let pageURL: String?
    let openLink: (URL) -> Void
    @State private var hovered: URL?

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let active = session.active, let document = library.documents[active] {
                NotesEditor(library: library, session: session, document: document,
                            pageTitle: pageTitle, pageURL: pageURL).id(active)
                    .environment(\.openURL, OpenURLAction { url in
                        if NotesFiles.markdownExtensions.contains(url.pathExtension.lowercased()), url.scheme == nil || url.isFileURL {
                            let target = url.isFileURL ? url : URL(string: url.relativeString, relativeTo: active.deletingLastPathComponent().appendingPathComponent("", isDirectory: true))?.absoluteURL
                            if let target { library.open(target.standardizedFileURL, in: session); return .handled }
                        }
                        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else { return .discarded }
                        openLink(url); return .handled
                    })
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "book.closed").font(.system(size: 32, weight: .light)).foregroundStyle(.secondary)
                    Text(tr("选择一篇笔记")).font(.system(size: 18, weight: .semibold))
                    HStack(spacing: 13) {
                        Button(tr("新建笔记")) { library.newNote(in: session) }.buttonStyle(.borderedProminent)
                        Button(tr("导入笔记目录…")) { library.chooseFolder(importing: true) }
                    }.controlSize(.small)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .textBackgroundColor))
            .accessibilityIdentifier("suye-notes-workspace")
            .onAppear {
                session.retain(in: library.root)
                session.open.filter { library.documents[$0] == nil }.forEach(session.close)
            }
            .onChange(of: library.root) { _, folder in session.retain(in: folder) }
            .onChange(of: Set(library.documents.keys)) { _, docs in session.open.filter { !docs.contains($0) }.forEach(session.close) }
            .alert(tr("笔记"), isPresented: Binding(get: { library.message != nil }, set: { if !$0 { library.message = nil } })) {
                Button(tr("好")) { library.message = nil }
            } message: { Text(library.message ?? "") }
    }

    private var header: some View {
        HStack(spacing: 7) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(session.open, id: \.self) { url in fileButton(url).id(url) }
                    }.padding(.horizontal, 3).padding(.vertical, 4)
                }.onChange(of: session.active) { _, active in
                    if let active { DispatchQueue.main.async { proxy.scrollTo(active) } }
                }.onAppear { if let active = session.active { DispatchQueue.main.async { proxy.scrollTo(active) } } }
            }
            Button { session.showsOutline.toggle() } label: {
                Image(systemName: "list.bullet.indent").font(.system(size: 13, weight: .medium))
                    .frame(width: 29, height: 28)
                    .background(session.showsOutline && session.active != nil ? Color.primary.opacity(0.075) : .clear,
                                in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
            }.buttonStyle(ChromeIconButtonStyle()).help(tr("文内目录")).accessibilityLabel(tr("文内目录"))
                .accessibilityAddTraits(session.showsOutline ? .isSelected : [])
                .accessibilityIdentifier("suye-note-outline-toggle").disabled(session.active == nil)
        }.padding(.horizontal, 9).frame(height: 40)
    }

    private func fileButton(_ url: URL) -> some View {
        let name = url.deletingPathExtension().lastPathComponent
        let selected = session.active == url
        return Button { library.open(url, in: session) } label: {
            Text(name).font(.system(size: 12, weight: selected ? .semibold : .regular))
                .lineLimit(1).padding(.horizontal, 11).frame(minWidth: 54, maxWidth: 162, minHeight: 27)
                .foregroundStyle(selected ? .primary : .secondary)
                .background(selected || hovered == url ? Color.primary.opacity(selected ? 0.085 : 0.045) : .clear,
                            in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
        }.buttonStyle(.plain).help(name)
            .onHover { hovering in hovered = hovering ? url : hovered == url ? nil : hovered }
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("suye-note-tab-" + name)
            .contextMenu {
                Button(tr("关闭笔记")) { session.close(url) }
                Button(tr("在 Finder 中显示")) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
    }
}
