import SwiftUI

extension Notification.Name { static let suyeDidCopy = Notification.Name("Suye.DidCopy") }

enum AddressCopy {
    @discardableResult static func copy(_ text: String, selection: NSRange? = nil, windowID: UUID? = nil) -> Bool {
        var value = text
        if let selection { value = AddressCopyText.value(text, selection: selection) }
        guard !value.isEmpty else { return false }
        NSPasteboard.general.clearContents()
        guard NSPasteboard.general.setString(value, forType: .string) else { return false }
        NotificationCenter.default.post(name: .suyeDidCopy, object: windowID?.uuidString ?? NSApp.keyWindow?.identifier?.rawValue)
        return true
    }
}

struct CopyConfirmationToast: View {
    var body: some View {
        Label(tr("已复制"), systemImage: "checkmark.circle.fill")
            .font(.system(size: 12, weight: .medium)).foregroundStyle(.primary)
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.primary.opacity(0.08)))
            .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
            .accessibilityLabel(tr("已复制"))
            .allowsHitTesting(false)
    }
}
