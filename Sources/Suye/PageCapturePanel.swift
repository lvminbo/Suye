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
            if let error { Text(tr(error)).font(.callout).foregroundStyle(.secondary) }
            HStack {
                if selection != nil {
                    Button(tr("清除选区")) { selection = nil }.disabled(pending || saving)
                } else if image != nil {
                    Text(tr("拖动选择要保留的区域")).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button(tr("关闭")) { dismiss() }.keyboardShortcut(.cancelAction).disabled(saving)
                Button(tr("保存 PNG…"), action: save).disabled(image == nil || pending || saving)
                Button(tr("复制图像"), action: copy).keyboardShortcut(.defaultAction)
                    .disabled(image == nil || pending || saving)
            }
        }.padding(18)
            .onAppear { capture(false) }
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
                guard !pending, !saving else { return }
                func clamp(_ value: CGFloat) -> CGFloat { min(1, max(0, value)) }
                let start = CGPoint(x: clamp(drag.startLocation.x / size.width), y: clamp(drag.startLocation.y / size.height))
                let end = CGPoint(x: clamp(drag.location.x / size.width), y: clamp(drag.location.y / size.height))
                selection = start.x == end.x || start.y == end.y ? nil : CGRect(
                    x: min(start.x, end.x), y: min(start.y, end.y), width: abs(start.x - end.x), height: abs(start.y - end.y)
                )
            })
    }

    private func capture(_ fullPage: Bool) {
        guard !pending, !saving else { return }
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
        }
    }

    private func png() -> Data? {
        guard let selection else { return originalPNG }
        guard let image else { return nil }
        let width = CGFloat(image.width), height = CGFloat(image.height)
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let pixels = CGRect(x: selection.minX * width, y: selection.minY * height,
                            width: selection.width * width, height: selection.height * height).integral
        guard let cropped = image.cropping(to: bounds.intersection(pixels)) else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, cropped, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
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
