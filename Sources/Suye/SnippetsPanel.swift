import SwiftUI

struct SnippetsPanel: View {
    @ObservedObject var library: SnippetsLibrary
    let windowID: UUID
    let themeColor: ThemeRGB
    let dismiss: () -> Void
    let openLink: (URL) -> Void

    private enum Screen: Equatable { case results, preview(UUID), editor }
    @State private var screen: Screen
    @State private var draft: SnippetDraft
    @State private var query = ""
    @State private var selection: UUID?
    @State private var querySelection = NSRange(location: 0, length: 0)
    @State private var error: String?
    @State private var deletion: Snippet?
    @FocusState private var editingTitle: Bool
    @EnvironmentObject private var preferences: Preferences
    @Environment(\.colorScheme) private var scheme

    init(library: SnippetsLibrary, presentation: SnippetsPresentation, windowID: UUID,
         themeColor: ThemeRGB, dismiss: @escaping () -> Void, openLink: @escaping (URL) -> Void) {
        self.library = library; self.windowID = windowID; self.themeColor = themeColor
        self.dismiss = dismiss; self.openLink = openLink
        _screen = State(initialValue: presentation.draft == nil ? .results : .editor)
        _draft = State(initialValue: presentation.draft ?? SnippetDraft())
    }

    private var searching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var style: FloatingPanelStyle { preferences.values.resolvedCommandPanelStyle }
    private var palette: FloatingPanelPalette {
        FloatingPanelPalette(style: style, systemScheme: scheme, neutral: true, themeColor: themeColor, opaque: true)
    }
    private var preview: Snippet? {
        guard case .preview(let id) = screen else { return nil }
        return library.entries.first { $0.id == id }
    }

    var body: some View {
        let palette = self.palette
        GeometryReader { geometry in
            let width = min(558, max(1, geometry.size.width - 32))
            let top = min(56, max(16, geometry.size.height * 0.08))
            let contentHeight = max(86, geometry.size.height - top - 94)
            ZStack(alignment: .top) {
                Color.black.opacity(style.safeDimming).allowsHitTesting(false).accessibilityHidden(true)
                Color.clear.contentShape(Rectangle()).onTapGesture(perform: dismiss).accessibilityHidden(true)
                VStack(spacing: 0) {
                    header
                    if let error {
                        Label(error, systemImage: "exclamationmark.circle")
                            .font(.system(size: 12)).foregroundStyle(.orange)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8).background(.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 7))
                            .padding(.horizontal, 12).padding(.bottom, 8)
                    }
                    switch screen {
                    case .results: results(height: contentHeight, palette: palette)
                    case .preview: if let preview { previewContent(preview, width: width, height: contentHeight, palette: palette) }
                    case .editor: ScrollView { editor }.frame(height: min(238, contentHeight))
                    }
                }
                .frame(width: width).foregroundStyle(palette.foreground)
                .background { palette.background }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(palette.foreground.opacity(0.16)).allowsHitTesting(false) }
                .shadow(color: .black.opacity(palette.dark ? 0.32 : 0.18), radius: 28, y: 12)
                .environment(\.colorScheme, palette.surface.text.scheme)
                .padding(.top, top)
                .accessibilityIdentifier("snippets-panel")
            }
        }
        .onExitCommand { if screen == .results { dismiss() } else { showResults() } }
        .onChange(of: library.entries) { _, _ in
            if case .preview = screen, preview == nil { showResults() }
        }
        .alert(tr("删除这条速查？"), isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }), presenting: deletion) { entry in
            Button(tr("删除"), role: .destructive) {
                report { try library.delete(entry.id) }
                if case .preview = screen { showResults() }
            }
            Button(tr("取消"), role: .cancel) {}
        } message: { Text($0.title) }
    }

    private var header: some View {
        HStack(spacing: 8) {
            if screen != .results {
                iconButton("chevron.left", "返回速查结果", width: 28, height: 28, action: showResults)
            }
            Image(systemName: "bolt.fill").font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.accentColor).frame(width: 28, height: 28)
                .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 7))
                .accessibilityHidden(true)
            Text(preview?.title ?? tr(screen == .editor ? (draft.id == nil ? "新增速查" : "编辑速查") : "速查"))
                .font(.system(size: 15, weight: .semibold)).lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 5)
            if screen == .results {
                Button { edit(SnippetDraft()) } label: { Label(tr("新增"), systemImage: "plus").font(.system(size: 12)) }
                    .buttonStyle(.borderless).accessibilityIdentifier("snippets-add")
            } else if let preview {
                Menu { entryActions(preview) } label: { Image(systemName: "ellipsis").frame(width: 25, height: 25) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel(tr("速查条目操作"))
            }
            iconButton("xmark", "关闭速查", width: 28, height: 28, weight: .semibold, action: dismiss)
        }.padding(.horizontal, 12).frame(height: 48)
    }

    private func results(height: CGFloat, palette: FloatingPanelPalette) -> some View {
        let rows = library.matching(query)
        let current = rows.first { $0.id == selection } ?? rows.first
        let groupCount = searching || rows.isEmpty ? 0 : rows.contains(where: \.pinned) && rows.contains(where: { !$0.pinned }) ? 2 : 1
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(palette.surface.text.secondary.color).accessibilityHidden(true)
                AddressField(text: $query, selection: $querySelection, submit: { if let current { copy(current) } },
                             cancel: dismiss, moveSelection: { step($0, rows: rows) },
                             submitAlternate: { if let current { showPreview(current) } },
                             placeholder: "搜索已保存的文本、链接和表格", fontSize: 14, themeText: palette.surface.text)
                    .accessibilityIdentifier("snippets-query")
            }.padding(.horizontal, 10).frame(height: 39)
                .background(palette.foreground.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(palette.foreground.opacity(0.09)).allowsHitTesting(false) }
                .padding(.horizontal, 12).padding(.bottom, 9)
            if rows.isEmpty {
                Text(tr(library.entries.isEmpty ? "还没有速查条目" : "没有匹配的条目"))
                    .font(.system(size: 13)).foregroundStyle(palette.surface.text.secondary.color)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18).frame(height: 59)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(rows.enumerated()), id: \.element.id) { index, item in
                                if !searching && (index == 0 || rows[index - 1].pinned != item.pinned) {
                                    Text(tr(item.pinned ? "置顶" : "最近使用"))
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(palette.surface.text.secondary.color)
                                        .padding(.leading, 7).frame(height: 17)
                                        .accessibilityAddTraits(.isHeader)
                                }
                                result(item, active: item.id == current?.id, palette: palette).id(item.id)
                            }
                        }.padding(.horizontal, 8).padding(.bottom, 6)
                    }.frame(height: min(max(47, height - 84), CGFloat(rows.count) * 47 + CGFloat(groupCount) * 19 + 6))
                        .onChange(of: selection) { _, id in if let id { proxy.scrollTo(id) } }
                        .onChange(of: query) { _, _ in selection = nil; if let first = rows.first { proxy.scrollTo(first.id, anchor: .top) } }
                }
            }
            Divider()
            HStack(spacing: 11) {
                shortcut("↑ ↓", "选择")
                Spacer(minLength: 0)
                shortcut("⌘↵", "查看")
                shortcut("↵", "复制")
            }.foregroundStyle(palette.surface.text.secondary.color)
                .padding(.horizontal, 13).frame(height: 33)
                .background(palette.foreground.opacity(0.04))
                .accessibilityHidden(true)
        }
    }

    private func shortcut(_ keys: String, _ name: String) -> some View {
        HStack(spacing: 4) {
            Text(keys).font(.system(size: 11, design: .monospaced))
                .padding(.horizontal, 4).padding(.vertical, 2)
                .background(.primary.opacity(0.09), in: RoundedRectangle(cornerRadius: 4))
            Text(tr(name)).font(.system(size: 11))
        }
    }

    private func result(_ item: Snippet, active: Bool, palette: FloatingPanelPalette) -> some View {
        let text = active ? palette.selectionText : palette.surface.text
        return HStack(spacing: 5) {
            Button { showPreview(item) } label: {
                HStack(spacing: 8) {
                    Image(systemName: item.content.kind.symbol).font(.system(size: 13, weight: .medium))
                        .frame(width: 29, height: 29)
                        .background(text.primary.color.opacity(0.09), in: RoundedRectangle(cornerRadius: 7))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        Text(summary(item)).font(.system(size: 11)).foregroundStyle(text.secondary.color).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityAddTraits(active ? .isSelected : [])
                .accessibilityIdentifier("snippet-result-" + item.title)
            Button { showPreview(item) } label: {
                HStack(spacing: 5) {
                    Text(tr("查看")).font(.system(size: 11, weight: .medium))
                    Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold))
                }.padding(.horizontal, 7).frame(height: 27).contentShape(Rectangle())
            }.buttonStyle(ChromeIconButtonStyle()).foregroundStyle(text.secondary.color)
                .accessibilityLabel("\(tr("查看")) \(item.title)")
        }.padding(.horizontal, 7).frame(height: 45).foregroundStyle(text.primary.color)
            .background(active ? palette.selection.color : .clear, in: RoundedRectangle(cornerRadius: 8))
            .contextMenu { entryActions(item) }
    }

    private func summary(_ item: Snippet) -> String {
        let match = LibrarySearchQuery(query)
        switch item.content {
        case .link(let url):
            if let parsed = Snippet.webURL(url), let host = parsed.host {
                return host + (parsed.path == "/" ? "" : parsed.path)
            }
            return url
        case .text(let text):
            let lines = text.split(whereSeparator: \.isNewline).map(String.init)
            return lines.first(where: { searching && match.matches($0) }) ?? lines.first ?? ""
        case .table(let table):
            if searching, let row = table.rows.first(where: { table.rowMatches($0, query: match) }) {
                return row.map { $0.replacingOccurrences(of: "\n", with: " ") }.joined(separator: " · ")
            }
            return tr("表格") + " · " + String(format: tr("%lld 行"), Int64(table.rows.count))
        }
    }

    private func previewContent(_ item: Snippet, width: CGFloat, height: CGFloat, palette: FloatingPanelPalette) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            switch item.content {
            case .table(let table):
                tablePreview(table, entry: item, width: width - 24, height: max(40, height - 45), palette: palette)
            case .text(let text), .link(let text):
                ViewThatFits(in: .vertical) {
                    paragraph(text, item: item).fixedSize(horizontal: false, vertical: true)
                    ScrollView { paragraph(text, item: item) }
                }.frame(maxHeight: max(40, height - 45), alignment: .topLeading)
                    .background(palette.foreground.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
            }
            HStack(spacing: 9) {
                if let source = item.source.flatMap(Snippet.webURL), item.content.kind != .link {
                    Button { openLink(source) } label: {
                        Label(source.host ?? tr("来源网页"), systemImage: "arrow.up.right").lineLimit(1)
                    }.buttonStyle(.borderless).help(tr("来源网页"))
                }
                Spacer(minLength: 5)
                Button { copy(item) } label: {
                    Label(tr(copyTitle(item.content.kind)), systemImage: "doc.on.doc")
                }.accessibilityIdentifier("snippet-copy")
                if case .link(let address) = item.content, let url = Snippet.webURL(address) {
                    Button { open(item, url: url) } label: {
                        Label(tr("在新标签页打开"), systemImage: "arrow.up.right")
                    }.accessibilityIdentifier("snippet-open-link")
                }
            }.font(.system(size: 12)).lineLimit(1).controlSize(.small)
        }.padding(.horizontal, 12).padding(.bottom, 12)
    }

    private func paragraph(_ content: String, item: Snippet) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(tr(item.content.kind.titleKey)).font(.system(size: 11)).foregroundStyle(.secondary)
            Text(content).font(.system(size: 13)).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }.padding(11).accessibilityIdentifier("snippet-paragraph")
    }

    private func tablePreview(_ table: SnippetTable, entry: Snippet, width: CGFloat, height: CGFloat, palette: FloatingPanelPalette) -> some View {
        let count = max(1, table.headings.count)
        let column = max(110, floor(width / CGFloat(count)))
        let first = count == 2 ? max(89, floor(width * 0.28)) : column
        let rest = count == 2 ? max(200, width - first - 1) : column
        let fullWidth = first + rest * CGFloat(count - 1)
        let query = LibrarySearchQuery(self.query)
        return ScrollView([.horizontal, .vertical]) {
            LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    ForEach(table.rows.indices, id: \.self) { row in
                        let matched = searching && table.rowMatches(table.rows[row], query: query)
                        let colors = matched ? palette.selectionText : palette.surface.text
                        HStack(spacing: 0) {
                            ForEach(table.rows[row].indices, id: \.self) { index in
                                let value = table.rows[row][index]
                                Button { copy(entry, value: value) } label: {
                                    HStack(spacing: 6) {
                                        Text(value).lineLimit(1).truncationMode(.middle)
                                        Spacer(minLength: 0)
                                        if !value.isEmpty { Image(systemName: "doc.on.doc").font(.system(size: 10)).opacity(0.65) }
                                    }.padding(.horizontal, 8).frame(height: 33).contentShape(Rectangle())
                                }.buttonStyle(ChromeIconButtonStyle()).help(value)
                                    .frame(width: index == 0 ? first : rest, alignment: .leading).disabled(value.isEmpty)
                                    .accessibilityLabel(String(format: tr("复制单元格 %@"), value))
                                    .accessibilityIdentifier("snippet-cell-\(row)-\(index)")
                            }
                        }.foregroundStyle(colors.primary.color)
                            .background(matched ? palette.selection.color : .clear)
                            .overlay(alignment: .bottom) { Rectangle().fill(palette.foreground.opacity(0.1)).frame(height: 1).allowsHitTesting(false) }
                    }
                } header: {
                    HStack(spacing: 0) {
                        ForEach(table.headings.indices, id: \.self) { index in
                            Text(table.headings[index]).font(.system(size: 11, weight: .medium)).lineLimit(1).help(table.headings[index])
                                .padding(.horizontal, 8).frame(width: index == 0 ? first : rest, height: 27, alignment: .leading)
                        }
                    }.foregroundStyle(palette.surface.text.secondary.color).background(palette.color)
                        .overlay(alignment: .bottom) { Rectangle().fill(palette.foreground.opacity(0.14)).frame(height: 1).allowsHitTesting(false) }
                }
            }.frame(width: fullWidth).font(.system(size: 12))
        }.frame(height: min(height, 28 + CGFloat(table.rows.count) * 33))
            .background(palette.foreground.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(palette.foreground.opacity(0.14)).allowsHitTesting(false) }
            .accessibilityIdentifier("snippet-table")
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(tr("类型")).foregroundStyle(.secondary)
                    Picker(tr("类型"), selection: $draft.kind) {
                        ForEach(SnippetKind.allCases) { Text(tr($0.titleKey)).tag($0) }
                    }.labelsHidden().frame(width: 86).accessibilityIdentifier("snippet-kind")
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(tr("标题")).foregroundStyle(.secondary)
                    TextField(tr("标题"), text: $draft.title).textFieldStyle(.roundedBorder)
                        .focused($editingTitle).accessibilityIdentifier("snippet-title")
                }
            }
            if draft.kind == .link {
                TextField("https://", text: $draft.body).textFieldStyle(.roundedBorder)
                    .accessibilityLabel(tr("链接地址")).accessibilityIdentifier("snippet-link-address")
            } else {
                Text(tr(draft.kind == .table ? "粘贴表格（含表头）" : "内容")).foregroundStyle(.secondary)
                Group {
                    if draft.kind == .table {
                        SnippetTableEditor(text: $draft.body)
                    } else {
                        TextEditor(text: $draft.body).font(.system(size: 13)).scrollContentBackground(.hidden)
                    }
                }.padding(4).frame(height: 89)
                    .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))
                    .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(.primary.opacity(0.12)).allowsHitTesting(false) }
                    .accessibilityLabel(tr("内容")).accessibilityIdentifier("snippet-content")
            }
            HStack {
                if let source = draft.source.flatMap(Snippet.webURL), let host = source.host {
                    Label(host, systemImage: "link").lineLimit(1).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button(tr("取消"), action: showResults)
                Button(tr("保存"), action: save).buttonStyle(.borderedProminent).accessibilityIdentifier("snippet-save")
            }.controlSize(.small)
        }.font(.system(size: 12)).padding(.horizontal, 12).padding(.bottom, 12)
            .task { editingTitle = true }
    }

    @ViewBuilder private func entryActions(_ item: Snippet) -> some View {
        Button(tr(item.pinned ? "取消速查置顶" : "置顶")) { report { try library.togglePin(item.id) } }
        Button(tr("编辑")) { edit(SnippetDraft(item)) }
        Divider()
        Button(tr("删除"), role: .destructive) { deletion = item }
    }

    private func step(_ offset: Int, rows: [Snippet]) {
        guard !rows.isEmpty else { return }
        let index = rows.firstIndex { $0.id == selection } ?? 0
        selection = rows[min(max(0, index + offset), rows.count - 1)].id
    }

    private func edit(_ draft: SnippetDraft) { self.draft = draft; error = nil; screen = .editor }
    private func showResults() { error = nil; screen = .results }
    private func showPreview(_ item: Snippet) { selection = item.id; error = nil; screen = .preview(item.id) }

    private func save() {
        report {
            let item = try library.save(draft)
            query = ""; selection = item.id
            showResults()
        }
    }

    private func copyTitle(_ kind: SnippetKind) -> String {
        switch kind {
        case .text: return "复制全文"
        case .link: return "复制链接"
        case .table: return "复制整表"
        }
    }

    private func copy(_ item: Snippet, value: String? = nil) {
        guard AddressCopy.copy(value ?? item.content.clipboardText, windowID: windowID) else {
            error = tr("无法复制速查内容。"); return
        }
        try? library.markUsed(item.id)
        dismiss()
    }

    private func open(_ item: Snippet, url: URL) {
        try? library.markUsed(item.id)
        openLink(url)
    }

    private func report(_ action: () throws -> Void) {
        do { error = nil; try action() }
        catch let issue as SnippetError { error = tr(issue.titleKey) }
        catch { self.error = tr("无法保存速查，请重试。") }
    }
}

private struct SnippetTableEditor: NSViewRepresentable {
    @Binding var text: String

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let editor = TableTextView(frame: scroll.contentView.bounds)
        editor.isRichText = false
        editor.importsGraphics = false
        editor.drawsBackground = false
        editor.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        editor.textContainerInset = NSSize(width: 3, height: 4)
        editor.isVerticallyResizable = true
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        editor.allowsUndo = true
        editor.delegate = context.coordinator
        editor.setAccessibilityLabel(tr("粘贴表格（含表头）"))
        editor.setAccessibilityIdentifier("snippet-content")
        scroll.documentView = editor
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.text = $text
        if let editor = scroll.documentView as? TableTextView, editor.string != text { editor.string = text }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }
        func textDidChange(_ notification: Notification) {
            if let editor = notification.object as? NSTextView { text.wrappedValue = editor.string }
        }
    }

    final class TableTextView: NSTextView {
        override func paste(_ sender: Any?) {
            let clipboard = NSPasteboard.general
            let table = clipboard.string(forType: .string).flatMap { SnippetTable(paste: $0) }
                ?? clipboard.data(forType: .html).flatMap { SnippetTable(clipboardHTML: $0) }
            if let table { insertText(table.editorText, replacementRange: selectedRange()) }
            else { pasteAsPlainText(sender) }
        }
    }
}
