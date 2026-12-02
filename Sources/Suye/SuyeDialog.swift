import Accessibility
import SwiftUI

enum SuyeDialogTone {
    case standard, warning, destructive

    var color: Color {
        switch self {
        case .standard: SuyeStyle.accent
        case .warning: Color(nsColor: .systemOrange)
        case .destructive: Color(nsColor: .systemRed)
        }
    }
}

struct SuyeDialogHeading: View {
    let title: String
    var message: String? = nil
    let symbol: String
    var tone: SuyeDialogTone = .standard

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(tone.color)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.primary)
                    .accessibilityAddTraits(.isHeader)
            }
            if let message, !message.isEmpty {
                Text(message)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineSpacing(2)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SuyeDialogActions: View {
    let title: String
    var destructive = false
    var disabled = false
    var cancelTitle: String? = nil
    var cancel: (() -> Void)? = nil
    let action: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            if let cancel {
                Button(cancelTitle ?? tr("取消"), role: .cancel, action: cancel)
                    .buttonStyle(.bordered)
                    .tint(.secondary)
                    .keyboardShortcut(.cancelAction)
            }
            if destructive {
                Button(title, role: .destructive, action: action)
                    .buttonStyle(.bordered)
                    .tint(SuyeDialogTone.destructive.color)
                    .disabled(disabled)
            } else {
                Button(title, action: action)
                    .buttonStyle(.borderedProminent)
                    .tint(SuyeStyle.accent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(disabled)
            }
        }
        .controlSize(.regular)
    }
}

struct SuyeDialog: View {
    let title: String
    var message: String? = nil
    let symbol: String
    var tone: SuyeDialogTone = .standard
    var detail: String? = nil
    var detailSymbol = "doc.text"
    let actionTitle: String
    var cancel: (() -> Void)? = nil
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SuyeDialogHeading(title: title, message: message, symbol: symbol, tone: tone)
            if let detail, !detail.isEmpty {
                SuyeDialogDetail(text: detail, symbol: detailSymbol)
            }
            SuyeDialogActions(title: actionTitle, destructive: tone == .destructive, cancel: cancel, action: action)
                .padding(.top, 4)
        }
        .padding(18)
        .frame(width: 380)
        .background(Color(nsColor: .windowBackgroundColor))
        .foregroundStyle(Color.primary)
        .onExitCommand(perform: cancel ?? action)
    }

    @MainActor static func showNotice(title: String, message: String? = nil, symbol: String,
                                      tone: SuyeDialogTone = .warning, detail: String? = nil,
                                      on parent: NSWindow?) {
        let window = SuyeNoticeWindow(contentRect: .zero, styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = title
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        let content = NSHostingView(rootView: SuyeDialog(title: title, message: message, symbol: symbol,
            tone: tone, detail: detail, actionTitle: tr("知道了")) { [weak window] in window?.dismissNotice() })
        content.safeAreaRegions = []
        window.contentView = content
        window.setContentSize(content.fittingSize)
        if let parent { parent.beginSheet(window) }
        else {
            window.center()
            NSApp.runModal(for: window)
            window.close()
        }
    }
}

struct BrowserNoticeCard: View {
    let notice: BrowserStore.Notice
    let tint: Color
    var dismiss: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @State private var expanded = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 13)
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: notice.symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(SuyeDialogTone.warning.color)
                .frame(width: 18, height: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(notice.title)
                    .font(.system(size: 13, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                if let explanation = notice.explanation {
                    Text(explanation)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineSpacing(1)
                }
                if let detail = notice.detail, !detail.isEmpty {
                    Button {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) { expanded.toggle() }
                    } label: {
                        HStack(spacing: 4) {
                            Text(tr(expanded ? "收起详情" : "查看详情"))
                            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 8, weight: .semibold))
                                .accessibilityHidden(true)
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .frame(minHeight: 20)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 2)
                    if expanded { SuyeDialogDetail(text: detail, symbol: "doc.text") }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .frame(width: 20, height: 20)
                    .background(Color.primary.opacity(0.06), in: Circle())
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel(tr("关闭"))
            .help(tr("关闭"))
        }
        .padding(12)
        .frame(width: 326)
        .foregroundStyle(Color.primary)
        .background {
            shape.fill(Color(nsColor: .windowBackgroundColor))
                .overlay { shape.fill(.linearGradient(colors: [tint.opacity(0.15), .clear], startPoint: .topLeading, endPoint: .bottomTrailing)) }
        }
        .overlay { shape.strokeBorder(Color.primary.opacity(scheme == .dark ? 0.16 : 0.10)).allowsHitTesting(false) }
        .shadow(color: .black.opacity(scheme == .dark ? 0.28 : 0.13), radius: 14, y: 5)
        .accessibilityElement(children: .contain)
        .onAppear {
            AccessibilityNotification.Announcement([notice.title, notice.explanation].compactMap { $0 }.joined(separator: " ")).post()
        }
    }
}

private struct SuyeDialogDetail: View {
    let text: String
    let symbol: String

    var body: some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: symbol).accessibilityHidden(true)
            ViewThatFits(in: .vertical) {
                detailText
                ScrollView { detailText }
            }
            .frame(maxHeight: 90)
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .padding(8)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))
    }

    private var detailText: some View {
        Text(verbatim: text)
            .font(.system(size: 11, design: .monospaced))
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private final class SuyeNoticeWindow: NSWindow {
    func dismissNotice() {
        if let parent = sheetParent { parent.endSheet(self) }
        else if NSApp.modalWindow === self { NSApp.stopModal() }
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == 53,
           event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty {
            if !event.isARepeat { dismissNotice() }
            return
        }
        super.sendEvent(event)
    }
}
