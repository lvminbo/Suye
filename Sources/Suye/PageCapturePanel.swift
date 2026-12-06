import ImageIO
import SwiftUI
import UniformTypeIdentifiers

struct PageCapturePanel: View {
    let tab: BrowserTab
    let windowID: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var image: CGImage?
    @State private var originalPNG: Data?
    @State private var selection: CGRect?
    @State private var fullPage = false
    @State private var pending = false
    @State private var saving = false
    @State private var recognizing = false
    @State private var recognizedText: String?
    @State private var error: String?
    @State private var originalURL: String?
    @State private var requestID = UUID()
    private let previewSize = CGSize(width: 520, height: 300)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(tr("网页截图")).font(.headline)
                Spacer()
                Picker(tr("截图范围"), selection: Binding(get: { fullPage }, set: capture)) {
                    Text(tr("可见区域")).tag(false)
                    Text(tr("整页")).tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 210).disabled(pending || saving)
            }
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.055))
                if let image { preview(image) }
                if pending { ProgressView().padding(12).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8)) }
            }.frame(width: previewSize.width, height: previewSize.height)
            if let recognizedText {
                TextEditor(text: Binding(get: { self.recognizedText ?? "" }, set: { self.recognizedText = $0 }))
                    .font(.callout).frame(height: 86).accessibilityLabel(tr("识别出的文字"))
                Button(tr("搜索识别出的文字"), action: searchText)
                    .disabled(recognizedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if let error { Text(tr(error)).font(.callout).foregroundStyle(.secondary) }
            HStack {
                if selection != nil {
                    Button(tr("清除选区")) { selection = nil }.disabled(pending || saving)
                } else if image != nil {
                    Text(tr("拖动选择要保留的区域")).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button(tr("识别截图文字")) { Task { await recognizeText() } }
                    .disabled(image == nil || pending || saving || recognizing)
                if recognizing { ProgressView().controlSize(.small) }
                Button(tr("关闭")) { dismiss() }.keyboardShortcut(.cancelAction).disabled(saving)
                Button(tr("保存 PNG…"), action: save).disabled(image == nil || pending || saving)
                Button(tr("复制图像"), action: copy).keyboardShortcut(.defaultAction)
                    .disabled(image == nil || pending || saving)
            }
        }.padding(18)
            .onAppear { capture(false) }
            .onChange(of: selection) { _, _ in recognizedText = nil }
            .onDisappear { requestID = UUID() }
    }

    private func preview(_ image: CGImage) -> some View {
        let width = CGFloat(image.width), height = CGFloat(image.height)
        let scale = min(previewSize.width / width, previewSize.height / height)
        let size = CGSize(width: width * scale, height: height * scale)
        return Image(decorative: image, scale: 1)
            .resizable().frame(width: size.width, height: size.height)
            .accessibilityLabel(tr("网页截图预览"))
            .overlay(alignment: .topLeading) {
                if let selection {
                    Rectangle().fill(.blue.opacity(0.16))
                        .overlay(Rectangle().strokeBorder(.white.opacity(0.9)))
                        .frame(width: selection.width * size.width, height: selection.height * size.height)
                        .offset(x: selection.minX * size.width, y: selection.minY * size.height)
                        .allowsHitTesting(false)
                }
            }
            .gesture(DragGesture(minimumDistance: 3).onChanged { drag in
                guard !pending, !saving, !recognizing else { return }
                func clamp(_ value: CGFloat) -> CGFloat { min(1, max(0, value)) }
                let start = CGPoint(x: clamp(drag.startLocation.x / size.width), y: clamp(drag.startLocation.y / size.height))
                let end = CGPoint(x: clamp(drag.location.x / size.width), y: clamp(drag.location.y / size.height))
                selection = start.x == end.x || start.y == end.y ? nil : CGRect(
                    x: min(start.x, end.x), y: min(start.y, end.y), width: abs(start.x - end.x), height: abs(start.y - end.y)
                )
            })
    }

    private func capture(_ fullPage: Bool) {
        guard !pending, !saving, !recognizing else { return }
        guard let web = tab.web, !tab.loading, originalURL == nil || originalURL == tab.url else {
            error = "网页已变化，请重新截取"
            return
        }
        originalURL = tab.url
        let id = UUID()
        requestID = id
        pending = true
        error = nil
        web.capturePageImage(fullPage) { [weak web] data, tooLarge in
            guard requestID == id else { return }
            pending = false
            guard let web, tab.web === web, tab.url == originalURL, !tab.loading else {
                error = "网页已变化，请重新截取"
                return
            }
            if tooLarge { error = "网页过长或过宽，可截取可见区域"; return }
            guard let data, let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int, width > 0, width <= 16_000,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int, height > 0, height <= 16_000,
                  width * height <= 36_000_000,
                  let captured = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                error = "无法生成网页截图"
                return
            }
            self.fullPage = fullPage
            originalPNG = data
            image = captured
            selection = nil
            recognizedText = nil
        }
    }

    private func selectedImage() -> CGImage? {
        guard let image else { return nil }
        guard let selection else { return image }
        let width = CGFloat(image.width), height = CGFloat(image.height)
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let pixels = CGRect(x: selection.minX * width, y: selection.minY * height,
                            width: selection.width * width, height: selection.height * height).integral
        return image.cropping(to: bounds.intersection(pixels))
    }

    private func png() -> Data? {
        guard selection != nil else { return originalPNG }
        guard let cropped = selectedImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, cropped, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    @MainActor private func recognizeText() async {
        guard let cropped = selectedImage() else { return }
        guard cropped.width * cropped.height <= 8_000_000 else {
            error = "请缩小截图选区再识别文字"
            return
        }
        error = nil
        recognizing = true
        defer { recognizing = false }
        let current = requestID
        do {
            let text = try await ImageTextRecognition.text(in: cropped)
            guard requestID == current else { return }
            recognizedText = text.isEmpty ? nil : text
            if text.isEmpty { error = "截图中未识别到文字" }
        } catch { if requestID == current { self.error = "无法识别截图中的文字" } }
    }

    private func searchText() {
        guard let store = tab.store, let window = store.windows.first(where: { $0.id == windowID }),
              let recognizedText else { return }
        let query = String(recognizedText.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(400))
        guard let url = AddressResolver.search(query, preferences: store.preferences.values) else { return }
        dismiss()
        store.newTab(url: url, in: window)
    }

    private func copy() {
        guard let data = png() else { error = "无法生成网页截图"; return }
        NSPasteboard.general.clearContents()
        guard NSPasteboard.general.setData(data, forType: .png) else { error = "无法复制图像"; return }
        NotificationCenter.default.post(name: .suyeDidCopy, object: windowID.uuidString)
        dismiss()
    }

    private func save() {
        guard let data = png() else { error = "无法生成网页截图"; return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "Suye.png"
        saving = true
        panel.begin { response in
            saving = false
            guard response == .OK, let url = panel.url else { return }
            do {
                try data.write(to: url, options: .atomic)
                dismiss()
            } catch {
                self.error = "无法保存图像"
            }
        }
    }
}
