import SwiftUI

private enum NoteInsertion: String, CaseIterable, Identifiable {
    case title, heading, list, task, quote, divider, link, table, code, diagram, page
    var id: Self { self }
    var metadata: (title: String, icon: String, aliases: String) {
        switch self {
        case .title: return ("一级标题", "textformat.size", "h1 heading biaoti")
        case .heading: return ("二级标题", "textformat.size", "h2 heading biaoti")
        case .list: return ("项目列表", "list.bullet", "bullet liebiao")
        case .task: return ("待办", "checkmark.square", "todo check daiban")
        case .quote: return ("引用", "quote.opening", "yinyong")
        case .divider: return ("分隔线", "minus", "rule")
        case .link: return ("链接", "link", "lianjie")
        case .table: return ("表格", "tablecells", "biaoge")
        case .code: return ("代码块", "chevron.left.forwardslash.chevron.right", "daimakuai")
        case .diagram: return ("PlantUML", "point.3.connected.trianglepath.dotted", "uml 时序图 流程图")
        case .page: return ("插入当前网页", "link", "website source 网页 网址")
        }
    }
}

struct NotesEditor: View {
    @ObservedObject var library: NotesLibrary
    @ObservedObject var session: NotesSession
    @ObservedObject var document: NoteDocument
    let pageTitle: String?
    let pageURL: String?

    private struct Edit {
        let token = UUID()
        let baseline: String
        let block: NoteMarkdownBlock
        let language: String?
        var draft: String
        var raw: String { language.map { NotesMarkdown.fenced(language: $0, body: draft) } ?? draft }
    }

    @State private var expected: String
    @State private var blocks: [NoteMarkdownBlock]
    @State private var edit: Edit?
    @State private var selectedCommand = 0
    @State private var dismissedMenu: String?
    @State private var position: Int?
    @State private var jump: Int?
    @State private var confirmReload = false
    @State private var tableInsertion = false
    @State private var tableColumns = 2
    @State private var tableRows = 2
    @State private var tableToken: UUID?
    @State private var copied: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.undoManager) private var undoManager

    init(library: NotesLibrary, session: NotesSession, document: NoteDocument, pageTitle: String?, pageURL: String?) {
        self.library = library; self.session = session; self.document = document
        self.pageTitle = pageTitle; self.pageURL = pageURL
        _expected = State(initialValue: document.text)
        _blocks = State(initialValue: NotesMarkdown.parse(document.text))
        _position = State(initialValue: session.readingPositions[document.id])
    }

    private var font: CGFloat { library.preferences.resolvedFontSize }
    private var webURL: String? { pageURL.flatMap { AddressCopyText.isWebLink($0) ? $0 : nil } }
    private var headings: [(id: Int, level: Int, title: String)] {
        blocks.compactMap {
            guard case .heading(let level, let text) = $0.kind else { return nil }
            return ($0.id, level, plain(text))
        }
    }
    private var commands: [NoteInsertion] {
        guard let edit, edit.language == nil, edit.draft != dismissedMenu,
              let key = edit.draft.first, library.preferences.trigger.allows(key), !edit.draft.contains("\n") else { return [] }
        let query = edit.draft.dropFirst().trimmingCharacters(in: .whitespaces)
        return NoteInsertion.allCases.filter { item in
            let metadata = item.metadata
            let terms = metadata.title + " " + tr(metadata.title) + " " + item.rawValue + " " + metadata.aliases
            return (item != .page || webURL != nil) && (query.isEmpty || terms.localizedStandardContains(query))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if document.status == .changedOnDisk || document.status == .failed { saveBanner }
            GeometryReader { geometry in
                let narrow = geometry.size.width < 500
                HStack(spacing: 0) {
                    documentScroll
                    if session.showsOutline && !narrow { Divider(); outline.frame(width: 145) }
                }.overlay(alignment: .topTrailing) {
                    if session.showsOutline && narrow {
                        outline.frame(width: 158, height: min(270, geometry.size.height - 16))
                            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.08)) }
                            .shadow(color: .black.opacity(0.14), radius: 9, y: 3).padding(7)
                    }
                }
            }
        }
        .onChange(of: document.text) { _, next in
            if next != expected { edit = nil; rebuild(next) }
        }
        .onChange(of: position) { _, value in
            if let value { session.readingPositions[document.id] = value }
        }
        .onAppear {
            if document.text.isEmpty, let block = blocks.first { begin(block) }
        }
        .onDisappear {
            if let position { session.readingPositions[document.id] = position }
            if document.dirty { library.retry(document) }
        }
        .confirmationDialog(tr("读取磁盘上的文件？"), isPresented: $confirmReload, titleVisibility: .visible) {
            Button(tr("重新读取"), role: .destructive) {
                do { try library.reload(document) } catch { library.report(error) }
            }
            Button(tr("取消"), role: .cancel) {}
        }
        .popover(isPresented: $tableInsertion) { tablePicker }
    }

    private var documentScroll: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(blocks) { block in rendered(block).id(block.id) }
                    Button { addParagraph() } label: {
                        Label(tr("添加段落"), systemImage: "plus").font(.system(size: 12)).foregroundStyle(.secondary)
                            .padding(.horizontal, 7).frame(height: 27).contentShape(Rectangle())
                    }.buttonStyle(ChromeIconButtonStyle()).padding(.top, 9)
                        .accessibilityIdentifier("suye-note-add-paragraph")
                }.scrollTargetLayout().frame(maxWidth: library.preferences.width.points, alignment: .leading)
                    .padding(.horizontal, 27).padding(.top, 24).padding(.bottom, headings.count > 3 ? 175 : 35)
                    .frame(maxWidth: .infinity)
            }.scrollPosition(id: $position, anchor: .top)
                .accessibilityIdentifier("suye-note-document")
                .onAppear { if let position { DispatchQueue.main.async { proxy.scrollTo(position, anchor: .top) } } }
                .onChange(of: jump) { _, target in
                    guard let target else { return }
                    if reduceMotion { proxy.scrollTo(target, anchor: .top) }
                    else { withAnimation(.easeOut(duration: 0.24)) { proxy.scrollTo(target, anchor: .top) } }
                }
        }
    }

    private var outline: some View {
        let headings = self.headings
        let base = headings.map(\.level).min() ?? 1
        let current = headings.last { $0.id <= (position ?? 0) }?.id
        return VStack(alignment: .leading, spacing: 7) {
            Text(tr("目录")).font(.system(size: 12, weight: .semibold)).padding(.leading, 6).accessibilityAddTraits(.isHeader)
            if headings.isEmpty { Text(tr("暂无标题")).font(.system(size: 11)).foregroundStyle(.secondary).padding(.leading, 6) }
            else {
                ScrollView {
                    VStack(spacing: 1) {
                        ForEach(headings, id: \.id) { heading in
                            let selected = current == heading.id
                            Button { let target = mappedLocation(heading.id); finishEdit(); go(to: target) } label: {
                                Text(heading.title).font(.system(size: 11, weight: selected ? .medium : .regular)).lineLimit(1)
                                    .foregroundStyle(selected ? .primary : .secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.leading, 6 + CGFloat(min(4, heading.level - base)) * 8).padding(.trailing, 4)
                                    .frame(height: 24).contentShape(Rectangle())
                                    .background(selected ? Color.primary.opacity(0.075) : .clear, in: RoundedRectangle(cornerRadius: 5))
                            }.buttonStyle(ChromeIconButtonStyle()).help(heading.title)
                                .accessibilityIdentifier("suye-note-heading-" + heading.title).accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }.padding(.horizontal, 8).padding(.top, 13).padding(.bottom, 8)
            .frame(maxHeight: .infinity, alignment: .topLeading).accessibilityLabel(tr("文内目录"))
    }

    @ViewBuilder private func rendered(_ block: NoteMarkdownBlock) -> some View {
        if let edit, edit.block.id == block.id { activeBlock(edit) }
        else { formattedBlock(block) }
    }

    @ViewBuilder private func formattedBlock(_ block: NoteMarkdownBlock) -> some View {
        switch block.kind {
        case .blank: row(block, height: 11) { Color.clear }
        case .heading(let level, let title):
            row(block) { inlineText(title).font(.system(size: level == 1 ? font + 15 : level == 2 ? font + 4 : font, weight: .semibold)) }
                .padding(.top, level == 1 ? 1 : 5).accessibilityAddTraits(.isHeader)
        case .paragraph: row(block) { inlineText(block.raw).font(.system(size: font)) }
        case .quote(let text):
            row(block) {
                HStack(spacing: 8) {
                    Capsule().fill(Color.accentColor.opacity(0.55)).frame(width: 2)
                    inlineText(text).font(.system(size: font)).foregroundStyle(.secondary)
                }.fixedSize(horizontal: false, vertical: true)
            }
        case .list(let marker, let text, let checked):
            HStack(spacing: 4) {
                if let checked {
                    Button { toggleTask(block, checked: checked) } label: {
                        Image(systemName: checked ? "checkmark.square.fill" : "square").foregroundStyle(Color.accentColor).frame(width: 20, height: 23)
                    }.buttonStyle(.plain).accessibilityLabel(tr(checked ? "标记待办为未完成" : "标记待办为已完成"))
                } else { Text(marker).font(.system(size: font)).foregroundStyle(.secondary).frame(minWidth: 12) }
                row(block) { inlineText(text).font(.system(size: font)) }
            }.padding(.leading, 7)
        case .divider: row(block, height: 18) { Divider() }
        case .image(let alt, let path):
            row(block) {
                if let image = attachment(path) { Image(nsImage: image).resizable().scaledToFit().frame(maxHeight: 285).accessibilityLabel(alt) }
                else { Label(alt.isEmpty ? tr("图片") : alt, systemImage: "photo").foregroundStyle(.secondary) }
            }.padding(.vertical, 4)
        case .code(let language, let text): codeBlock(block, language: language, text: text)
        case .table(let table): tableBlock(block, table: table)
        }
    }

    private func row<Content: View>(_ block: NoteMarkdownBlock, height: CGFloat? = nil,
                                     @ViewBuilder content: () -> Content) -> some View {
        Button { begin(block) } label: {
            content().frame(maxWidth: .infinity, minHeight: height, alignment: .leading).padding(.horizontal, 7)
                .padding(.vertical, height == nil ? 4 : 0).contentShape(Rectangle())
        }.buttonStyle(NoteEditRowStyle()).accessibilityLabel(block.raw.isEmpty ? tr("编辑空行") : plain(block.raw))
    }

    private func activeBlock(_ state: Edit) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if let language = state.language {
                HStack {
                    Text(language.isEmpty ? tr("纯文本") : language).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    Spacer()
                    Button(tr("完成")) { finishEdit() }.buttonStyle(.borderless).controlSize(.small)
                }.padding(.horizontal, 7)
            }
            NotesTextInput(text: state.draft,
                           font: state.language == nil ? .systemFont(ofSize: font) : .monospacedSystemFont(ofSize: 13, weight: .regular),
                           minimumHeight: state.language == nil ? 31 : 80,
                           change: { stage($0, token: state.token) }, key: { handle($0, token: state.token) },
                           end: { if edit?.token == state.token && !tableInsertion { finishEdit() } })
                .id(state.token)
                .overlay(alignment: .topLeading) {
                    if state.draft.isEmpty {
                        Text(tr(state.language == nil ? "输入 Markdown…" : "输入代码…"))
                            .font(.system(size: state.language == nil ? font : 13)).foregroundStyle(.tertiary)
                            .padding(.leading, 10).padding(.top, 6).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .background(Color.accentColor.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor.opacity(0.65), lineWidth: 1) }
            if !commands.isEmpty { commandMenu }
            if state.language?.lowercased() == "plantuml", !state.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                NoteDiagramPreview(source: state.draft).padding(.top, 3)
            } else if state.language == nil, commands.isEmpty, let preview = draftPreview(state.draft) {
                formattedBlock(preview).allowsHitTesting(false).accessibilityHidden(true)
                    .padding(.leading, 5).padding(.vertical, 2)
                    .overlay(alignment: .leading) {
                        Capsule().fill(Color.accentColor.opacity(0.35)).frame(width: 2).padding(.vertical, 3)
                    }
            }
        }.padding(.vertical, 3)
    }

    private func draftPreview(_ draft: String) -> NoteMarkdownBlock? {
        guard draft.utf8.count <= 8_192, let block = NotesMarkdown.parse(draft).first else { return nil }
        switch block.kind {
        case .blank: return nil
        case .paragraph: return plain(block.raw) == block.raw ? nil : block
        default: return block
        }
    }

    private var commandMenu: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(tr("插入内容")).font(.system(size: 11)).foregroundStyle(.secondary).padding(.horizontal, 6).padding(.bottom, 3)
            ForEach(Array(commands.enumerated()), id: \.element.id) { index, item in
                Button { insert(item) } label: {
                    HStack(spacing: 7) {
                        Image(systemName: item.metadata.icon).frame(width: 17).foregroundStyle(Color.accentColor)
                        Text(tr(item.metadata.title)); Spacer(minLength: 0)
                        if index == selectedCommand { Image(systemName: "return").font(.system(size: 10)).foregroundStyle(.secondary) }
                    }.font(.system(size: 12)).padding(.horizontal, 7).frame(height: 23)
                        .background(index == selectedCommand ? Color.accentColor.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 5))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).onHover { if $0 { selectedCommand = index } }.accessibilityIdentifier("suye-note-insert-" + item.rawValue)
            }
        }.padding(6).frame(width: 191).background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.09)) }
            .shadow(color: .black.opacity(0.11), radius: 7, y: 3)
    }

    private var tablePicker: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(tr("插入表格")).font(.headline)
            Stepper(String(format: tr("%lld 行"), Int64(tableRows)), value: $tableRows, in: 2...15)
            Stepper(String(format: tr("%lld 列"), Int64(tableColumns)), value: $tableColumns, in: 1...12)
            HStack {
                Button(tr("取消")) { tableInsertion = false; tableToken = nil; finishEdit() }
                Spacer()
                Button(tr("插入")) {
                    let headers = (1...tableColumns).map { String(format: tr("列 %lld"), Int64($0)) }
                    let blank = Array(repeating: "", count: tableColumns)
                    let table = NoteMarkdownTable(rows: [headers] + Array(repeating: blank, count: tableRows - 1),
                                                  dividers: Array(repeating: "---", count: tableColumns))
                    if edit?.token == tableToken { replaceEdit(with: table.markdown) }
                    tableToken = nil; tableInsertion = false
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("suye-note-confirm-table")
            }
        }.padding(14).frame(width: 202)
    }

    private func tableBlock(_ block: NoteMarkdownBlock, table: NoteMarkdownTable) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(tr("表格")).font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                Menu {
                    Button(tr("添加行")) { transformTable(block.id) { $0.rows.append(Array(repeating: "", count: $0.dividers.count)) } }
                    Button(tr("添加列")) { transformTable(block.id) { value in
                        value.dividers.append("---")
                        for index in value.rows.indices { value.rows[index].append("") }
                    } }
                    Button(tr("移除末行")) { transformTable(block.id) { if $0.rows.count > 1 { $0.rows.removeLast() } } }.disabled(table.rows.count <= 1)
                    Button(tr("移除末列")) { transformTable(block.id) { value in
                        guard value.dividers.count > 1 else { return }
                        value.dividers.removeLast()
                        for index in value.rows.indices { value.rows[index].removeLast() }
                    } }.disabled(table.dividers.count <= 1)
                    Divider()
                    Button(tr("编辑 Markdown 源码")) { begin(block) }
                } label: { Image(systemName: "ellipsis").frame(width: 21, height: 21) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel(tr("表格操作"))
            }
            ViewThatFits(in: .horizontal) {
                tableGrid(block.id, table: table)
                ScrollView(.horizontal) { tableGrid(block.id, table: table) }
            }
        }.padding(7).background(.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 7))
            .padding(.vertical, 5).accessibilityIdentifier("suye-note-table")
    }

    private func tableGrid(_ block: Int, table: NoteMarkdownTable) -> some View {
        Grid(horizontalSpacing: 0, verticalSpacing: 0) {
            ForEach(table.rows.indices, id: \.self) { row in
                GridRow {
                    ForEach(table.rows[row].indices, id: \.self) { column in
                        NoteTableCell(value: table.rows[row][column]) { text in
                            transformTable(block, undo: false) { grid in
                                if grid.rows.indices.contains(row), grid.rows[row].indices.contains(column) { grid.rows[row][column] = text }
                            }
                        }.font(.system(size: 12, weight: row == 0 ? .semibold : .regular))
                            .padding(.horizontal, 7).frame(minWidth: 73, maxWidth: .infinity, minHeight: 28)
                            .background(row == 0 ? Color.primary.opacity(0.055) : .clear)
                            .overlay(alignment: .bottom) { Divider() }.overlay(alignment: .trailing) { Divider() }
                            .accessibilityLabel(String(format: tr("第 %lld 行，第 %lld 列"), Int64(row + 1), Int64(column + 1)))
                    }
                }
            }
        }.overlay { Rectangle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 1) }
    }

    private func codeBlock(_ block: NoteMarkdownBlock, language: String, text: String) -> some View {
        let diagram = language.lowercased() == "plantuml"
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 3) {
                Text(diagram ? "PlantUML" : language.isEmpty ? tr("纯文本") : language)
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                if !diagram {
                    Menu {
                        ForEach(["swift", "javascript", "typescript", "python", "json", "bash", "html", "css", "sql", ""], id: \.self) { value in
                            Button(value.isEmpty ? tr("纯文本") : value) { replace(block, with: NotesMarkdown.fenced(language: value, body: text)) }
                        }
                    } label: { Image(systemName: "chevron.up.chevron.down").font(.system(size: 8)).frame(width: 17, height: 17) }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel(tr("代码语言"))
                }
                Spacer()
                iconButton(copied == block.id ? "checkmark" : "doc.on.doc", "复制源码", size: 11, width: 22, height: 21) {
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
                    copied = block.id
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) { if copied == block.id { copied = nil } }
                }
                iconButton("pencil", "编辑源码", size: 11, width: 22, height: 21) { begin(block, language: language, draft: text) }
            }
            if diagram { NoteDiagramPreview(source: text).onTapGesture { begin(block, language: language, draft: text) } }
            else {
                Button { begin(block, language: language, draft: text) } label: {
                    Text(text.isEmpty ? AttributedString(tr("输入代码…")) : NoteCodeHighlight.render(text, language: language))
                        .font(.system(size: 12, design: .monospaced)).lineSpacing(3)
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }.padding(9).background(.primary.opacity(0.042), in: RoundedRectangle(cornerRadius: 8)).padding(.vertical, 5)
            .accessibilityIdentifier(diagram ? "suye-note-plantuml" : "suye-note-code")
    }

    private var saveBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
            Text(tr(document.status == .changedOnDisk ? "文件已在 Suye 外修改" : "笔记尚未保存")).lineLimit(2)
            Spacer(minLength: 4)
            if document.status == .changedOnDisk {
                Button(tr("重新读取")) { confirmReload = true }
                Button(tr("保存副本")) { library.resolveWithCopy(document, in: session) }
            } else {
                Button(tr("重试")) { library.retry(document) }
                Button(tr("保存副本")) { library.resolveWithCopy(document, in: session) }
            }
        }.font(.system(size: 12)).controlSize(.small).padding(8).background(Color.orange.opacity(0.08))
    }

    private func mappedLocation(_ id: Int) -> Int {
        guard let edit, id > edit.block.id else { return id }
        return id + (edit.raw as NSString).length - edit.block.range.length
    }

    private func begin(_ block: NoteMarkdownBlock, language: String? = nil, draft: String? = nil) {
        let location = mappedLocation(block.id)
        finishEdit()
        guard let current = blocks.first(where: { $0.id == location }) else { return }
        selectedCommand = 0; dismissedMenu = nil
        edit = Edit(baseline: expected, block: current, language: language, draft: draft ?? current.raw)
    }

    private func stage(_ draft: String, token: UUID) {
        guard var current = edit, current.token == token, current.draft != draft else { return }
        current.draft = draft
        dismissedMenu = nil; selectedCommand = 0
        guard let next = NotesMarkdown.replace(current.block.range, with: current.raw, in: current.baseline) else { return }
        if library.update(document, from: expected, to: next) { expected = next; edit = current }
        else { edit = nil; rebuild(document.text) }
    }

    private func finishEdit() {
        guard edit != nil else { return }
        edit = nil; selectedCommand = 0; dismissedMenu = nil
        rebuild(document.text)
    }

    private func rebuild(_ source: String) { expected = source; blocks = NotesMarkdown.parse(source) }

    private func registerUndo(_ before: String, after: String) {
        guard let undoManager, before != after else { return }
        library.registerUndo(document, previous: before, current: after, manager: undoManager)
    }

    private func setSource(_ value: String, undoFrom: String? = nil) {
        if library.update(document, from: expected, to: value) {
            rebuild(value)
            if let undoFrom { registerUndo(undoFrom, after: value) }
        } else { edit = nil; rebuild(document.text) }
    }

    private func replace(_ block: NoteMarkdownBlock, with value: String, undo: Bool = true) {
        let location = mappedLocation(block.id)
        finishEdit()
        guard let target = blocks.first(where: { $0.id == location }), let next = NotesMarkdown.replace(target.range, with: value, in: expected) else { return }
        setSource(next, undoFrom: undo ? expected : nil)
    }

    private func replaceEdit(with value: String, editInserted: Bool = false, language: String? = nil, body: String? = nil) {
        guard let previous = edit, let next = NotesMarkdown.replace(previous.block.range, with: value, in: previous.baseline) else { return }
        edit = nil
        setSource(next, undoFrom: previous.baseline)
        if editInserted, let block = blocks.first(where: { $0.id == previous.block.id }) {
            begin(block, language: language, draft: body)
        }
    }

    private func addParagraph() {
        finishEdit()
        if let last = blocks.last, last.kind == .blank { begin(last); go(to: last.id); return }
        let before = expected
        setSource(before + "\n\n", undoFrom: before)
        if let last = blocks.last { begin(last); go(to: last.id) }
    }

    private func nextParagraph() {
        guard let active = edit else { return }
        let end = active.block.id + (active.raw as NSString).length
        finishEdit()
        if let next = blocks.first(where: { $0.id == end + 1 && $0.kind == .blank }) { begin(next); return }
        guard let next = NotesMarkdown.replace(NSRange(location: end, length: 0), with: "\n", in: expected) else { return }
        setSource(next)
        if let block = blocks.first(where: { $0.id == end + 1 }) { begin(block); go(to: block.id) }
    }

    private func go(to id: Int) {
        if jump == id { jump = nil; DispatchQueue.main.async { jump = id } }
        else { jump = id }
    }

    private func handle(_ event: NSEvent, token: UUID) -> Bool {
        guard let edit, edit.token == token else { return false }
        let options = commands
        switch event.keyCode {
        case 53:
            if options.isEmpty { finishEdit() } else { dismissedMenu = edit.draft }
            return true
        case 125, 126:
            guard !options.isEmpty else { return false }
            let delta = event.keyCode == 125 ? 1 : -1
            selectedCommand = (selectedCommand + options.count + delta) % options.count
            return true
        case 36, 76:
            if event.modifierFlags.contains(.command) { finishEdit(); return true }
            if event.modifierFlags.contains(.shift) || edit.language != nil { return false }
            if options.indices.contains(selectedCommand) { insert(options[selectedCommand]) }
            else { nextParagraph() }
            return true
        default: return false
        }
    }

    private func insert(_ command: NoteInsertion) {
        switch command {
        case .title: replaceEdit(with: "# ", editInserted: true)
        case .heading: replaceEdit(with: "## ", editInserted: true)
        case .list: replaceEdit(with: "- ", editInserted: true)
        case .task: replaceEdit(with: "- [ ] ", editInserted: true)
        case .quote: replaceEdit(with: "> ", editInserted: true)
        case .divider: replaceEdit(with: "---")
        case .link: replaceEdit(with: "[" + tr("链接") + "](https://)", editInserted: true)
        case .table: tableToken = edit?.token; tableInsertion = true
        case .code: replaceEdit(with: NotesMarkdown.fenced(language: "swift", body: ""), editInserted: true, language: "swift", body: "")
        case .diagram:
            let template = "@startuml\nAlice -> Bob: Hello\n@enduml"
            replaceEdit(with: NotesMarkdown.fenced(language: "plantuml", body: template), editInserted: true, language: "plantuml", body: template)
        case .page:
            if let webURL { replaceEdit(with: AddressCopyText.markdownLink(title: pageTitle ?? webURL, url: webURL)) }
        }
    }

    private func transformTable(_ id: Int, undo: Bool = true, transform: (inout NoteMarkdownTable) -> Void) {
        guard let block = blocks.first(where: { $0.id == id }), case .table(var table) = block.kind else { return }
        transform(&table)
        replace(block, with: table.markdown, undo: undo)
    }

    private func toggleTask(_ block: NoteMarkdownBlock, checked: Bool) {
        guard let range = block.raw.range(of: checked ? #"\[[xX]\]"# : #"\[ \]"#, options: .regularExpression) else { return }
        var updated = block.raw
        updated.replaceSubrange(range, with: checked ? "[ ]" : "[x]")
        replace(block, with: updated)
    }

    private func inlineText(_ value: String) -> Text { Text(attributed(value)) }
    private func plain(_ value: String) -> String { String(attributed(value).characters) }
    private func attributed(_ value: String) -> AttributedString {
        (try? AttributedString(markdown: value, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(value)
    }

    private func attachment(_ path: String) -> NSImage? {
        guard URLComponents(string: path)?.scheme == nil, !path.hasPrefix("/"), let decoded = path.removingPercentEncoding else { return nil }
        let url = document.id.deletingLastPathComponent().appendingPathComponent(decoded).standardizedFileURL
        guard ["png", "jpg", "jpeg", "gif", "heic", "webp", "tif", "tiff"].contains(url.pathExtension.lowercased()),
              let file = try? NotesFiles.checkedFile(url, in: library.root) else { return nil }
        return NSImage(contentsOf: file)
    }
}

private struct NoteEditRowStyle: ButtonStyle {
    @State private var hovering = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background(hovering ? Color.primary.opacity(0.045) : .clear, in: RoundedRectangle(cornerRadius: 5))
            .onHover { hovering = $0 }.opacity(configuration.isPressed ? 0.8 : 1)
    }
}

private struct NoteTableCell: View {
    let value: String
    let change: (String) -> Void
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: Binding(get: { focused ? draft : value }, set: { text in draft = text; change(text) }))
            .textFieldStyle(.plain).focused($focused)
            .onChange(of: focused) { _, active in if active { draft = value } }
    }
}

private enum NoteCodeHighlight {
    private static let tokens = try! NSRegularExpression(pattern: #"(//[^\n]*|#[^\n]*)|("(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*')|\b(let|var|const|func|function|def|class|struct|type|import|return|if|else|for|while|async|await|throw|try|switch|case|public|true|false|null|nil|SELECT|FROM|WHERE)\b|\b(\d+(?:\.\d+)?)\b"#)
    static func render(_ code: String, language: String) -> AttributedString {
        var result = AttributedString(code)
        guard !language.isEmpty, code.utf16.count < 80_000 else { return result }
        for token in tokens.matches(in: code, range: NSRange(location: 0, length: code.utf16.count)) {
            guard let range = Range(token.range, in: code), let start = AttributedString.Index(range.lowerBound, within: result),
                  let end = AttributedString.Index(range.upperBound, within: result) else { continue }
            let color: Color = token.range(at: 1).location != NSNotFound ? .secondary : token.range(at: 2).location != NSNotFound ? .green : token.range(at: 3).location != NSNotFound ? .purple : .blue
            result[start..<end].foregroundColor = color
        }
        return result
    }
}

private struct NoteDiagramPreview: View {
    let source: String
    @State private var result: NoteDiagrams.Result?
    var body: some View {
        Group {
            if let svg = result?.svg, let image = NSImage(data: Data(svg.utf8)) {
                Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: 600, maxHeight: 365)
                    .padding(7).background(.white, in: RoundedRectangle(cornerRadius: 6))
                    .accessibilityLabel("PlantUML").accessibilityIdentifier("suye-note-diagram-image")
            } else if let error = result?.error {
                Label(error, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.secondary)
            } else { ProgressView().controlSize(.small).padding(7) }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .task(id: source) {
                try? await Task.sleep(for: .milliseconds(430))
                guard !Task.isCancelled else { return }
                let drawn = await NoteDiagrams.render(source)
                if !Task.isCancelled { result = drawn }
            }
    }
}
