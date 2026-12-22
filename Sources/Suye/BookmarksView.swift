import SwiftUI
import UniformTypeIdentifiers

private let bookmarkDragType = UTType(exportedAs: "app.suye.bookmark-node")
struct BookmarkEditRequest: Identifiable {
    let id = UUID()
    var node: BookmarkNode?
    var parent: String?
    var folder = false
    var title = ""
    var url = ""
}
struct BookmarkItemLabel: View {
    @Environment(\.locale) private var locale
    let node: BookmarkNode
    var path: String = ""
    var body: some View {
        HStack(spacing: 10) {
            if node.isFolder {
                Image(systemName: "folder.fill").foregroundStyle(Color.accentColor).frame(width: 18).accessibilityHidden(true)
            } else { WebsiteIcon(url: node.url, size: 16).frame(width: 18) }
            VStack(alignment: .leading, spacing: 3) {
                Text(node.displayTitle).lineLimit(1).foregroundStyle(.primary)
                if let url = node.url { Text(url).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                if !path.isEmpty { Text(path).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 0)
            if node.isFolder { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary).accessibilityHidden(true) }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 3).contentShape(Rectangle()).environment(\.locale, locale)
    }
}
struct BookmarksView: View {
    @EnvironmentObject private var preferences: Preferences
    @ObservedObject var store: BrowserStore
    @ObservedObject var service: ChromiumBookmarks
    var window: BrowserWindowState?
    var compact = false
    var close: () -> Void = {}
    @State private var folderID: String?
    @State private var browsingFolders = false
    @State private var query = ""
    @State private var selected = Set<String>()
    @State private var edit: BookmarkEditRequest?
    @State private var deleting: [String] = []
    @State private var importing = false
    private var current: BookmarkNode? { compact && !browsingFolders ? nil : folderID.flatMap(service.node) }
    private var rows: [BookmarkNode] {
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return service.matches(query) }
        if compact && !browsingFolders { return service.bookmarkNodes }
        return current?.children ?? service.roots
    }
    private var parent: String? { current?.unmodifiable == nil ? (current?.id ?? service.defaultFolder) : service.defaultFolder }
    var body: some View {
        HStack(spacing: 0) {
            if !compact {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        Button { folderID = nil; query = "" } label: {
                            Label(tr("所有书签"), systemImage: "star")
                                .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                                .background(folderID == nil ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 6))
                                .contentShape(RoundedRectangle(cornerRadius: 6))
                        }.buttonStyle(.plain)
                        ForEach(service.folders) { folder in
                            Button { folderID = folder.id; query = ""; selected = [] } label: {
                                Label(folder.title, systemImage: "folder").lineLimit(1).padding(.leading, CGFloat(folder.depth) * 12).frame(maxWidth: .infinity, alignment: .leading).padding(8)
                                    .background(folderID == folder.id ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 6))
                                    .contentShape(RoundedRectangle(cornerRadius: 6))
                            }.buttonStyle(.plain).help(folder.path)
                                .onDrop(of: [bookmarkDragType], isTargeted: nil) { drop($0, parent: folder.id, before: nil) }
                        }
                    }.padding(10)
                }.frame(width: 210).background(Color(nsColor: .windowBackgroundColor))
                Divider()
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(tr("书签")).font(compact ? .headline : .title2)
                    Spacer()
                    if service.busy || service.loading { ProgressView().controlSize(.small) }
                    if compact { iconButton("xmark", "关闭", action: close) }
                }
                TextField(tr("搜索书签"), text: $query).textFieldStyle(.roundedBorder)
                if compact {
                    Picker(tr("书签浏览方式"), selection: Binding(get: { browsingFolders }, set: { browsingFolders = $0; folderID = nil; query = "" })) {
                        Text(tr("所有书签")).tag(false)
                        Text(tr("按文件夹")).tag(true)
                    }.pickerStyle(.segmented)
                }
                HStack(spacing: 6) {
                    if let current {
                        iconButton("chevron.left", "返回") { folderID = service.node(current.parentId ?? "")?.id; query = ""; selected = [] }
                    }
                    Text(current.map { service.ancestors(of: $0.id).map(\.displayTitle).joined(separator: " / ") } ?? tr("所有书签"))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1).help(current?.displayTitle ?? tr("所有书签"))
                    Spacer(minLength: 0)
                }
                if let error = service.error {
                    HStack(alignment: .top) {
                        Text(tr("无法读取或保存书签") + ": " + error).font(.caption).foregroundStyle(.red).textSelection(.enabled)
                        Spacer(minLength: 4)
                        Button(tr("重试")) { service.ready ? refresh() : service.retry() }
                    }
                }
                if service.loading && rows.isEmpty {
                    Spacer(); ProgressView().frame(maxWidth: .infinity); Spacer()
                } else if rows.isEmpty || (query.isEmpty && current == nil && service.bookmarkNodes.isEmpty && service.roots.allSatisfy { $0.children?.isEmpty != false }) {
                    VStack(spacing: 10) {
                        Image(systemName: "star").font(.system(size: 28)).foregroundStyle(.tertiary)
                        Text(tr(query.isEmpty ? "这里还没有书签" : "没有匹配的书签")).foregroundStyle(.secondary)
                        if query.isEmpty { Button(tr("从浏览器导入…")) { importing = true } }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if compact {
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(rows) { row in
                                Button { open(row) } label: {
                                    BookmarkItemLabel(node: row, path: path(row)).padding(.horizontal, 6).padding(.vertical, 2).contentShape(Rectangle())
                                }
                                    .buttonStyle(ChromeIconButtonStyle()).contextMenu { actions(row) }
                            }
                        }
                    }
                } else {
                    List(selection: $selected) {
                        ForEach(rows) { row in
                            BookmarkItemLabel(node: row, path: path(row)).tag(row.id)
                                .onTapGesture(count: 2) { open(row) }
                                .contextMenu { actions(row) }
                                .onDrag { drag(row) }
                                .onDrop(of: [bookmarkDragType], isTargeted: nil) { providers in
                                    drop(providers, parent: row.isFolder ? row.id : (row.parentId ?? ""), before: row.isFolder ? nil : row.id)
                                }
                        }
                    }.listStyle(.inset).onKeyPress(.return) {
                        if let id = selected.first, let row = service.node(id) { open(row); return .handled }; return .ignored
                    }
                }
                Divider()
                HStack(spacing: 10) {
                    if compact {
                        Button(tr("添加当前网页书签…")) { if let window { store.addBookmarkForCurrentPage(in: window); close() } }
                            .disabled(window?.active == nil || !service.ready)
                        Spacer(minLength: 0)
                        Button(tr("管理书签…")) { close(); store.showBookmarkManager?() }
                    } else {
                        Menu {
                            Button(tr("添加书签…")) { edit = BookmarkEditRequest(parent: parent) }
                            Button(tr("新建文件夹…")) { edit = BookmarkEditRequest(parent: parent, folder: true) }
                            Button(tr("从浏览器导入…")) { importing = true }
                        } label: { Label(tr("添加"), systemImage: "plus") }.fixedSize().disabled(!service.ready || service.busy)
                        Button(tr("导出书签 HTML…"), action: exportBookmarks)
                            .disabled(!service.ready || service.busy || service.bookmarkNodes.isEmpty)
                        Spacer()
                        if !selected.isEmpty {
                            Menu(tr("移动到…")) {
                                ForEach(service.folders.filter { folder in !selected.contains(folder.id) && !service.ancestors(of: folder.id).contains { selected.contains($0.id) } }) { folder in
                                    Button(folder.path) { move(Array(selected), to: folder.id) }
                                }
                            }.disabled(service.busy)
                            Button(tr("删除")) { deleting = selected.filter { service.node($0)?.editable == true } }
                                .disabled(service.busy || !selected.contains { service.node($0)?.editable == true })
                        }
                    }
                }.font(.system(size: 12))
            }.padding(compact ? 16 : 20)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.locale, Locale(identifier: preferences.values.language))
        .onAppear { if service.ready { refresh() } else if !service.loading { service.retry() } }
        .sheet(item: $edit) { request in BookmarkEditForm(service: service, request: request) }
        .sheet(isPresented: $importing) { BrowserImportPanel(store: store) }
        .sheet(isPresented: Binding(get: { !deleting.isEmpty }, set: { if !$0 { deleting = [] } })) {
            SuyeDialog(title: tr("删除所选书签？"),
                       message: tr("文件夹中的书签也会删除。已打开的网页和收藏不受影响。"),
                       symbol: "bookmark", tone: .destructive, actionTitle: tr("删除"), cancel: { deleting = [] }) {
                let ids = deleting.filter { id in !service.ancestors(of: id).dropLast().contains { deleting.contains($0.id) } }
                deleting = []
                service.batch(ids.map { ["op": "remove", "nodeId": $0] })
                selected = []
            }
        }
        .onChange(of: service.roots) { _, _ in if let folderID, service.node(folderID) == nil { self.folderID = nil }; selected = selected.filter { service.node($0) != nil } }
    }
    private func exportBookmarks() {
        let panel = NSSavePanel()
        panel.title = tr("导出书签 HTML…")
        panel.allowedContentTypes = [.html]
        panel.nameFieldStringValue = "Suye Bookmarks.html"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try ChromiumBookmarks.exportHTML(service.roots).write(to: url, options: .atomic) }
        catch { service.error = error.localizedDescription }
    }
    private func path(_ row: BookmarkNode) -> String { query.isEmpty && !(compact && !browsingFolders) ? "" : service.ancestors(of: row.id).dropLast().map(\.displayTitle).joined(separator: " / ") }
    private func open(_ row: BookmarkNode) {
        if row.isFolder { browsingFolders = true; folderID = row.id; query = ""; selected = [] }
        else { store.openBookmark(row, in: window); close() }
    }
    @ViewBuilder private func actions(_ row: BookmarkNode) -> some View {
        if !row.isFolder {
            Button(tr("打开")) { open(row) }
            Button(tr("在后台标签页打开")) { store.openBookmark(row, in: window, background: true) }
            Button(tr("移入固定区")) { store.favoriteBookmark(row, in: window) }
            Divider()
        } else { Button(tr("打开文件夹")) { open(row) } }
        if row.editable {
            Button(tr("编辑…")) { edit = BookmarkEditRequest(node: row, parent: row.parentId, folder: row.isFolder, title: row.title, url: row.url ?? "") }
            if let index = row.index, index > 0 { Button(tr("上移")) { service.perform(["op": "move", "nodeId": row.id, "details": ["index": index - 1]]) } }
            if let index = row.index, let parentID = row.parentId, index + 1 < (service.node(parentID)?.children?.count ?? 0) {
                Button(tr("下移")) { service.perform(["op": "move", "nodeId": row.id, "details": ["index": index + 2]]) }
            }
            Button(tr("删除书签"), role: .destructive) { deleting = [row.id] }
        }
        if row.isFolder, row.unmodifiable == nil { Button(tr("新建文件夹…")) { edit = BookmarkEditRequest(parent: row.id, folder: true) } }
    }
    private func refresh() { Task { @MainActor in do { try await service.refresh(); service.error = nil } catch { service.error = error.localizedDescription } } }
    private func move(_ ids: [String], to parent: String, before: String? = nil) {
        let nodes = ids.compactMap(service.node).filter { $0.editable }
        let top = nodes.filter { row in !service.ancestors(of: row.id).dropLast().contains { ids.contains($0.id) } }
        guard !top.contains(where: { service.ancestors(of: parent).contains($0) }) else { return }
        var requests: [[String: Any]] = []
        for row in top {
            var details: [String: Any] = ["parentId": parent]
            if let before, let index = service.node(before)?.index { details["index"] = index }
            requests.append(["op": "move", "nodeId": row.id, "details": details])
        }
        service.batch(requests)
    }
    private func drag(_ row: BookmarkNode) -> NSItemProvider {
        let provider = NSItemProvider()
        guard row.editable else { return provider }
        provider.registerDataRepresentation(forTypeIdentifier: bookmarkDragType.identifier, visibility: .ownProcess) { completion in completion(Data(row.id.utf8), nil); return nil }
        return provider
    }
    private func drop(_ providers: [NSItemProvider], parent: String, before: String?) -> Bool {
        guard service.ready, !service.busy, service.node(parent)?.isFolder == true, service.node(parent)?.unmodifiable == nil, let provider = providers.first else { return false }
        provider.loadDataRepresentation(forTypeIdentifier: bookmarkDragType.identifier) { data, _ in
            guard let data, let id = String(data: data, encoding: .utf8), id != before else { return }
            DispatchQueue.main.async { move([id], to: parent, before: before) }
        }
        return true
    }
}

private struct BookmarkFolderPicker: View {
    let folders: [BookmarkFolder]
    @Binding var selection: String
    @State private var expanded = Set<String>()

    private var visible: [BookmarkFolder] {
        var rows: [BookmarkFolder] = []
        var collapsedDepth: Int?
        for folder in folders {
            if let depth = collapsedDepth, folder.depth > depth { continue }
            collapsedDepth = nil
            rows.append(folder)
            if !expanded.contains(folder.id) { collapsedDepth = folder.depth }
        }
        return rows
    }
    private func hasChildren(_ folder: BookmarkFolder) -> Bool {
        guard let index = folders.firstIndex(where: { $0.id == folder.id }), index + 1 < folders.count else { return false }
        return folders[index + 1].depth > folder.depth
    }
    private func ancestors(of id: String) -> [BookmarkFolder] {
        guard let index = folders.firstIndex(where: { $0.id == id }) else { return [] }
        var depth = folders[index].depth
        var result: [BookmarkFolder] = []
        for folder in folders[..<index].reversed() where folder.depth < depth {
            result.append(folder); depth = folder.depth
        }
        return result
    }
    private func toggle(_ folder: BookmarkFolder) {
        if expanded.contains(folder.id) { expanded.remove(folder.id) }
        else { expanded.insert(folder.id) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(tr("文件夹"))
                Spacer(minLength: 8)
                if let selected = folders.first(where: { $0.id == selection }) {
                    Text(selected.title).lineLimit(1).help(selected.path)
                }
            }.font(.callout).foregroundStyle(.secondary)
            ScrollViewReader { proxy in
                List(selection: Binding<String?>(get: { selection }, set: { if let id = $0 { selection = id } })) {
                    ForEach(visible) { folder in
                        HStack(spacing: 6) {
                            if hasChildren(folder) {
                                Button { toggle(folder) } label: {
                                    Image(systemName: expanded.contains(folder.id) ? "chevron.down" : "chevron.right")
                                        .font(.system(size: 10, weight: .semibold)).frame(width: 18, height: 24).contentShape(Rectangle())
                                }.buttonStyle(.borderless)
                                    .accessibilityLabel(tr(expanded.contains(folder.id) ? "收起文件夹" : "展开文件夹") + ": " + folder.title)
                            } else { Color.clear.frame(width: 18, height: 24).accessibilityHidden(true) }
                            Image(systemName: "folder").foregroundStyle(.secondary).accessibilityHidden(true)
                            Text(folder.title).lineLimit(1)
                            Spacer(minLength: 0)
                        }.padding(.leading, CGFloat(folder.depth) * 14)
                            .contentShape(Rectangle()).help(folder.path).tag(folder.id).id(folder.id)
                            .listRowSeparator(.hidden)
                    }
                }.listStyle(.inset).accessibilityLabel(tr("文件夹"))
                    .onKeyPress(.rightArrow) {
                        guard let folder = folders.first(where: { $0.id == selection }), hasChildren(folder) else { return .ignored }
                        if expanded.contains(folder.id), let index = folders.firstIndex(where: { $0.id == folder.id }) {
                            selection = folders[index + 1].id
                        } else { expanded.insert(folder.id) }
                        return .handled
                    }
                    .onKeyPress(.leftArrow) {
                        if expanded.contains(selection), let folder = folders.first(where: { $0.id == selection }) { toggle(folder) }
                        else if let parent = ancestors(of: selection).first { selection = parent.id }
                        else { return .ignored }
                        return .handled
                    }
                    .onAppear {
                        expanded.formUnion(ancestors(of: selection).map(\.id))
                        DispatchQueue.main.async { proxy.scrollTo(selection) }
                    }
                    .onChange(of: selection) { _, id in
                        expanded.formUnion(ancestors(of: id).map(\.id))
                        proxy.scrollTo(id)
                    }
            }.frame(height: min(224, max(96, CGFloat(visible.count) * 32 + 20)))
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.12)))
        }
    }
}

struct BookmarkEditForm: View {
    @EnvironmentObject private var preferences: Preferences
    @ObservedObject var service: ChromiumBookmarks
    var request: BookmarkEditRequest
    var finished: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var url: String
    @State private var parent: String
    @State private var failure = ""
    @State private var saving = false
    init(service: ChromiumBookmarks, request: BookmarkEditRequest, finished: (() -> Void)? = nil) {
        self.service = service; self.request = request; self.finished = finished
        _title = State(initialValue: request.title); _url = State(initialValue: request.url)
        _parent = State(initialValue: request.parent ?? UserDefaults.standard.string(forKey: "PaceLastBookmarkFolder") ?? service.defaultFolder ?? "")
    }
    private var available: [BookmarkFolder] {
        service.folders.filter { folder in request.node.map { node in !service.ancestors(of: folder.id).contains { $0.id == node.id } } ?? true }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(tr(request.node != nil ? "编辑书签" : request.folder ? "新建文件夹…" : "添加书签…")).font(.title3)
            TextField(tr("名称"), text: $title).textFieldStyle(.roundedBorder)
            if !request.folder { TextField(tr("网址"), text: $url).textFieldStyle(.roundedBorder) }
            BookmarkFolderPicker(folders: available, selection: $parent).disabled(saving)
            if !failure.isEmpty { Text(failure).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack { Spacer(); Button(tr("取消")) { finishDismiss() }.keyboardShortcut(.cancelAction).disabled(saving)
                Button(tr("保存"), action: save).keyboardShortcut(.defaultAction).disabled(saving || !service.ready || !available.contains { $0.id == parent }) }
        }.padding(24).frame(width: 440).interactiveDismissDisabled(saving)
            .environment(\.locale, Locale(identifier: preferences.values.language))
            .onAppear(perform: validateParent)
            .onChange(of: available.map(\.id)) { _, _ in validateParent() }
    }
    private func validateParent() {
        guard !available.contains(where: { $0.id == parent }) else { return }
        parent = available.first(where: { $0.id == service.defaultFolder })?.id ?? available.first?.id ?? ""
    }
    private func save() {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if !request.folder, !["http", "https", "file"].contains(URL(string: trimmed)?.scheme?.lowercased() ?? "") { failure = tr("请输入有效的 http、https 或 file 网址"); return }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { failure = tr("请输入名称"); return }
        saving = true; failure = ""
        var details: [String: Any] = ["title": name]
        if !request.folder { details["url"] = trimmed }
        if let node = request.node {
            var requests: [[String: Any]] = [["op": "update", "nodeId": node.id, "details": details]]
            if parent != node.parentId { requests.append(["op": "move", "nodeId": node.id, "details": ["parentId": parent]]) }
            service.batch(requests, completion: finish)
        } else {
            details["parentId"] = parent
            service.perform(["op": "create", "details": details], completion: finish)
        }
    }
    private func finish(_ result: Result<Any, Error>) {
        saving = false
        switch result { case .success: UserDefaults.standard.set(parent, forKey: "PaceLastBookmarkFolder"); finishDismiss()
        case .failure(let error): failure = error.localizedDescription }
    }
    private func finishDismiss() { if let finished { finished() } else { dismiss() } }
}

struct BookmarkPageEditor: View {
    @EnvironmentObject private var preferences: Preferences
    @ObservedObject var service: ChromiumBookmarks
    let title: String
    let url: String
    var close: () -> Void
    @State private var chosen: String = ""
    private var matches: [BookmarkNode] { service.matches(url).filter { $0.url == url } }
    var body: some View {
        VStack(spacing: 0) {
            if service.loading { ProgressView().padding(.top, 16) }
            if let error = service.error { HStack { Text(tr("无法读取或保存书签") + ": " + error).font(.caption).foregroundStyle(.red); Button(tr("重试")) { service.retry() } }.padding(16) }
            if !matches.isEmpty {
                Picker(tr("书签位置"), selection: $chosen) {
                    Text(tr("保存到另一个位置")).tag("")
                    ForEach(matches) { row in Text(service.ancestors(of: row.id).map(\.displayTitle).joined(separator: " / ")).tag(row.id) }
                }.padding(.horizontal, 24).padding(.top, 20)
            }
            if let node = service.node(chosen) {
                BookmarkEditForm(service: service, request: BookmarkEditRequest(node: node, parent: node.parentId, title: node.title, url: node.url ?? url), finished: close).id(node.id)
            } else { BookmarkEditForm(service: service, request: BookmarkEditRequest(title: title, url: url), finished: close).id("new") }
        }.environment(\.locale, Locale(identifier: preferences.values.language)).onAppear { chosen = matches.first?.id ?? "" }
    }
}
