import PDFKit
import SwiftUI
import UniformTypeIdentifiers

final class PDFWorkspace: ObservableObject {
    let url: URL
    let document: PDFDocument
    let view = PDFView()
    @Published var error: String?
    @Published private(set) var unlocked: Bool
    @Published private(set) var edited = false
    @Published private(set) var recognizing = false
    @Published private(set) var recognizedText: String?
    var onEdit: ((Bool) -> Void)?

    init?(url: URL) {
        guard let document = PDFDocument(url: url) else { return nil }
        self.url = url
        self.document = document
        unlocked = !document.isLocked
        view.document = document
        view.displayMode = .singlePageContinuous
        view.autoScales = true
    }

    func unlock(_ password: String) {
        unlocked = document.unlock(withPassword: password)
        error = unlocked ? nil : "PDF 密码不正确"
        if unlocked { view.document = document }
    }

    private func markEdited(_ edited: Bool = true) {
        self.edited = edited
        onEdit?(edited)
    }

    func highlight() {
        guard let selection = view.currentSelection, selection.string?.isEmpty == false else {
            error = "请先选择 PDF 中的文字"
            return
        }
        for line in selection.selectionsByLine() {
            for page in line.pages {
                let rect = line.bounds(for: page)
                guard !rect.isEmpty else { continue }
                let annotation = PDFAnnotation(bounds: rect, forType: .highlight, withProperties: nil)
                annotation.color = .systemYellow.withAlphaComponent(0.45)
                page.addAnnotation(annotation)
            }
        }
        view.clearSelection()
        error = nil
        markEdited()
    }

    func addNote(_ note: String) {
        guard let page = view.currentPage, !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let pageBounds = page.bounds(for: .cropBox)
        let bounds = CGRect(x: pageBounds.maxX - 42, y: pageBounds.maxY - 42, width: 24, height: 24)
        let annotation = PDFAnnotation(bounds: bounds, forType: .text, withProperties: nil)
        annotation.contents = note
        annotation.color = .systemYellow
        page.addAnnotation(annotation)
        markEdited()
    }

    func addSignature(_ strokes: [[CGPoint]]) {
        guard let page = view.currentPage, !strokes.isEmpty else { return }
        let pageBounds = page.bounds(for: .cropBox)
        let width = min(pageBounds.width * 0.35, 180)
        let height = min(pageBounds.height * 0.20, width * 0.45)
        let bounds = CGRect(x: pageBounds.midX - width / 2, y: pageBounds.minY + height * 0.4, width: width, height: height)
        let annotation = PDFAnnotation(bounds: bounds, forType: .ink, withProperties: nil)
        let border = PDFBorder()
        border.lineWidth = 1.7
        annotation.border = border
        annotation.color = .black
        for stroke in strokes where stroke.count > 1 {
            let path = NSBezierPath()
            for (index, point) in stroke.enumerated() {
                let position = CGPoint(x: point.x * width, y: (1 - point.y) * height)
                if index == 0 { path.move(to: position) } else { path.line(to: position) }
            }
            annotation.add(path)
        }
        page.addAnnotation(annotation)
        markEdited()
    }

    @MainActor func recognizePage() async {
        guard !recognizing, let page = view.currentPage else { return }
        if let text = page.string, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            recognizedText = text
            return
        }
        let image = page.thumbnail(of: CGSize(width: 2000, height: 2000), for: .cropBox)
        var rect = CGRect(origin: .zero, size: image.size)
        guard let raster = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return }
        recognizing = true
        defer { recognizing = false }
        do {
            recognizedText = try await ImageTextRecognition.text(in: raster)
            error = nil
        } catch { self.error = "无法识别此 PDF 页的文字" }
    }

    func saveCopy(then completion: (() -> Void)? = nil) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.directoryURL = url.deletingLastPathComponent()
        panel.nameFieldStringValue = url.deletingPathExtension().lastPathComponent + " - Suye.pdf"
        panel.begin { response in
            guard response == .OK, let destination = panel.url else { return }
            guard destination.resolvingSymlinksInPath() != self.url.resolvingSymlinksInPath(),
                  let data = self.document.dataRepresentation() else { self.error = "请选择其他位置保存 PDF 副本"; return }
            do {
                try data.write(to: destination, options: .atomic)
                self.markEdited(false)
                completion?()
            } catch { self.error = "无法保存 PDF 副本" }
        }
    }
}

final class PDFToolsController: NSWindowController, NSWindowDelegate {
    let workspace: PDFWorkspace
    var didClose: (() -> Void)?
    private var discardApproved = false

    init(workspace: PDFWorkspace) {
        self.workspace = workspace
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 920, height: 650),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        super.init(window: window)
        window.delegate = self
        window.title = workspace.url.lastPathComponent
        window.contentView = NSHostingView(rootView: PDFTools(workspace: workspace))
        window.minSize = NSSize(width: 720, height: 460)
        window.isReleasedWhenClosed = false
        window.center()
        workspace.onEdit = { [weak window] edited in window?.isDocumentEdited = edited }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard workspace.edited, !discardApproved else { return true }
        guard sender.attachedSheet == nil else { return false }
        let alert = NSAlert()
        alert.messageText = tr("保存 PDF 更改？")
        alert.addButton(withTitle: tr("保存副本…"))
        alert.addButton(withTitle: tr("取消"))
        alert.addButton(withTitle: tr("不保存"))
        alert.beginSheetModal(for: sender) { [weak self, weak sender] response in
            guard let self, let sender else { return }
            if response == .alertFirstButtonReturn { self.workspace.saveCopy { sender.performClose(nil) } }
            if response == .alertThirdButtonReturn { self.discardApproved = true; sender.performClose(nil) }
        }
        return false
    }

    func windowWillClose(_ notification: Notification) { didClose?() }
}

private struct PDFSurface: NSViewRepresentable {
    let view: PDFView
    func makeNSView(context: Context) -> PDFView { view }
    func updateNSView(_ nsView: PDFView, context: Context) {}
}

struct PDFTools: View {
    @ObservedObject var workspace: PDFWorkspace
    @State private var note = ""
    @State private var noteEditor = false
    @State private var signatureEditor = false
    @State private var password = ""
    @State private var query = ""

    var body: some View {
        VStack(spacing: 0) {
            if workspace.unlocked {
                HStack(spacing: 10) {
                    Button(tr("高亮选区"), action: workspace.highlight)
                    Button(tr("添加批注…")) { note = ""; noteEditor = true }
                    Button(tr("手写签名…")) { signatureEditor = true }
                    Button(tr("提取本页文字")) { Task { await workspace.recognizePage() } }.disabled(workspace.recognizing)
                    if workspace.recognizing { ProgressView().controlSize(.small) }
                    Spacer()
                    Button(tr("保存副本…")) { workspace.saveCopy() }
                }.padding(10)
                Divider()
                HStack(spacing: 0) {
                    PDFSurface(view: workspace.view)
                    if let text = workspace.recognizedText {
                        Divider()
                        VStack(alignment: .leading, spacing: 12) {
                            TextField(tr("搜索提取的文字"), text: $query)
                            ScrollView {
                                Text(match(text)).textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }.padding(12).frame(width: 260)
                    }
                }
            } else {
                SecureField(tr("PDF 密码"), text: $password).onSubmit(unlock).frame(maxWidth: 280)
                Button(tr("解锁 PDF"), action: unlock).disabled(password.isEmpty)
            }
            if let error = workspace.error { Text(tr(error)).padding(8).foregroundStyle(.secondary) }
        }
        .frame(minWidth: 720, minHeight: 460)
        .sheet(isPresented: $noteEditor) {
            VStack(alignment: .leading, spacing: 12) {
                Text(tr("添加批注…")).font(.headline)
                TextEditor(text: $note).frame(width: 330, height: 120)
                HStack {
                    Spacer()
                    Button(tr("取消")) { noteEditor = false }.keyboardShortcut(.cancelAction)
                    Button(tr("添加")) { workspace.addNote(note); noteEditor = false }.keyboardShortcut(.defaultAction)
                }
            }.padding(16)
        }
        .sheet(isPresented: $signatureEditor) {
            SignatureSheet { workspace.addSignature($0); signatureEditor = false } cancel: { signatureEditor = false }
        }
    }

    private func unlock() { workspace.unlock(password); password = "" }

    private func match(_ text: String) -> String {
        if text.isEmpty { return tr("未识别到文字") }
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return text }
        let lines = text.split(separator: "\n").filter { $0.localizedCaseInsensitiveContains(term) }
        return lines.isEmpty ? tr("未找到结果") : lines.joined(separator: "\n")
    }
}

private struct SignatureSheet: View {
    var apply: ([[CGPoint]]) -> Void
    var cancel: () -> Void
    @State private var strokes: [[CGPoint]] = []
    @State private var current: [CGPoint] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("手写签名…")).font(.headline)
            Canvas { graphics, size in
                for stroke in strokes + [current] {
                    var path = Path()
                    for (index, point) in stroke.enumerated() {
                        let position = CGPoint(x: point.x * size.width, y: point.y * size.height)
                        if index == 0 { path.move(to: position) } else { path.addLine(to: position) }
                    }
                    graphics.stroke(path, with: .color(.primary), style: .init(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
            }.frame(width: 360, height: 160).background(.quaternary.opacity(0.4))
                .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                    current.append(CGPoint(x: min(1, max(0, event.location.x / 360)), y: min(1, max(0, event.location.y / 160))))
                }.onEnded { _ in
                    if current.count > 1 { strokes.append(current) }
                    current = []
                })
            HStack {
                Button(tr("清除签名")) { strokes = []; current = [] }.disabled(strokes.isEmpty)
                Spacer()
                Button(tr("取消"), action: cancel).keyboardShortcut(.cancelAction)
                Button(tr("添加到 PDF")) { apply(strokes) }.keyboardShortcut(.defaultAction).disabled(strokes.isEmpty)
            }
        }.padding(18)
    }
}
