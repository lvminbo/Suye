import CoreImage.CIFilterBuiltins
import SwiftUI
import UniformTypeIdentifiers

struct PageQRCode: View {
    let address: String
    @Environment(\.dismiss) private var dismiss
    @State private var image: CGImage?
    @State private var error: String?

    var body: some View {
        VStack(spacing: 12) {
            Text(tr("分享网页二维码…")).font(.headline)
            if let image {
                Image(decorative: image, scale: 1).resizable().interpolation(.none).frame(width: 220, height: 220)
                    .accessibilityLabel(tr("网页二维码"))
            }
            Text(address).lineLimit(2).foregroundStyle(.secondary).textSelection(.enabled)
            if let error { Text(tr(error)).font(.caption).foregroundStyle(.secondary) }
            HStack {
                Button(tr("关闭")) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(tr("保存 PNG…"), action: save).disabled(image == nil)
            }
        }.padding(20).frame(width: 320).onAppear {
            image = Self.render(address)
            if image == nil { error = "无法为此网址生成二维码" }
        }
    }

    private static func render(_ address: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(address.utf8)
        filter.correctionLevel = "M"
        guard let code = filter.outputImage else { return nil }
        let padded = code.extent.insetBy(dx: -4, dy: -4)
        let composition = code.composited(over: CIImage(color: .white).cropped(to: padded))
            .transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        return CIContext().createCGImage(composition, from: composition.extent)
    }

    private func save() {
        guard let image, let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Suye QR.png"
        panel.allowedContentTypes = [.png]
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do { try png.write(to: url, options: .atomic) }
            catch { self.error = "无法保存二维码" }
        }
    }
}
