import SwiftUI

struct WebsitePermissionAddressAnchor: NSViewRepresentable {
    let window: BrowserWindowState

    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) {
        window.websitePermissionAddressAnchor = view
    }
}

@MainActor
final class WebsitePermissionPresentation: NSObject, NSPopoverDelegate {
    private var request: PBSitePermissionRequest?
    private var popover: NSPopover?

    func present(_ request: PBSitePermissionRequest, for page: PBWebView, addressAnchor: NSView?) -> Bool {
        guard self.request == nil, let owner = page.window, owner.isVisible, owner.attachedSheet == nil,
              !page.isHiddenOrHasHiddenAncestor else { return false }
        let address = addressAnchor.flatMap { view in
            view.window === owner && !view.isHiddenOrHasHiddenAncestor &&
                !view.bounds.intersection(view.visibleRect).isEmpty ? view : nil
        }
        let anchor = address ?? page
        let bounds = anchor.bounds.intersection(anchor.visibleRect)
        guard !bounds.isEmpty else { return false }
        let x = bounds.minX + min(max(0, bounds.width - 12), WebsitePermissionPopover.width / 2)
        let y = anchor === page
            ? (anchor.isFlipped ? bounds.minY + 8 : bounds.maxY - 8)
            : (anchor.isFlipped ? bounds.maxY - 1 : bounds.minY)
        let panel = NSPopover()
        panel.behavior = .transient
        let content = NSHostingController(rootView: WebsitePermissionPopover(request: request))
        panel.contentViewController = content
        panel.contentSize = content.view.fittingSize
        panel.delegate = self
        self.request = request
        popover = panel
        panel.show(relativeTo: NSRect(x: x, y: y, width: 1, height: 1), of: anchor,
                   preferredEdge: anchor.isFlipped ? .maxY : .minY)
        if !panel.isShown { dismiss(request) }
        return panel.isShown
    }

    func dismiss(_ request: PBSitePermissionRequest) {
        guard self.request === request else { return }
        self.request = nil
        popover?.delegate = nil
        popover?.close()
        popover = nil
    }

    func popoverDidClose(_ notification: Notification) {
        guard let request else { return }
        dismiss(request)
        request.resolve(.dismiss)
    }
}

struct WebsitePermissionPopover: View {
    static let width: CGFloat = 344
    let request: PBSitePermissionRequest

    private var kinds: [WebsitePermission] { request.kinds.compactMap(WebsitePermission.init(rawValue:)) }
    private var prompt: (title: String, symbol: String, detail: String?) {
        switch kinds {
        case [.camera]: return ("允许使用摄像头？", "video", nil)
        case [.microphone]: return ("允许使用麦克风？", "mic", nil)
        case [.camera, .microphone], [.microphone, .camera]:
            return ("允许使用摄像头和麦克风？", "video", nil)
        case [.location]: return ("允许获取你的位置？", "location", nil)
        case [.notifications]: return ("允许发送通知？", "bell", nil)
        case [.clipboard]: return ("允许读取剪贴板？", "clipboard", nil)
        case [.localNetwork]:
            return ("允许访问本地网络？", "network", "此网站想连接同一网络上的设备，例如打印机或电视。")
        case [.loopbackNetwork]:
            return ("允许连接此 Mac 上的服务？", "desktopcomputer", "此网站想与这台 Mac 上运行的应用通信。")
        case [.localNetwork, .loopbackNetwork], [.loopbackNetwork, .localNetwork]:
            return ("允许访问本机和本地网络？", "network", "此网站想连接这台 Mac 上的应用和同一网络上的设备。")
        default:
            return ("允许此网站使用以下功能？", "hand.raised",
                    ListFormatter.localizedString(byJoining: kinds.map { tr($0.title) }))
        }
    }

    var body: some View {
        let prompt = prompt
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 11) {
                Image(systemName: prompt.symbol)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.blue)
                    .frame(width: 36, height: 36)
                    .background(Color.blue.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(tr(prompt.title)).font(.system(size: 15, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    // Keep the entire requesting origin visible, including any non-default port.
                    Text(verbatim: request.origin).font(.system(size: 13, weight: .medium))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let detail = prompt.detail {
                Text(tr(detail)).font(.system(size: 13)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // A site can request permission while the user is typing. Never bind Return to a grant.
            VStack(spacing: 7) {
                if request.allowsOnce {
                    choice("仅允许一次", detail: "下次请求时，Suye 会再次询问。", symbol: "clock", decision: .allowOnce)
                        .accessibilityIdentifier(request.privateBrowsing ? "website-permission-private" : "website-permission-once")
                }
                if !request.privateBrowsing {
                    choice("始终允许此网站", detail: "以后自动允许，可在“网站设置”中撤销。", symbol: "checkmark.shield", decision: .allowAndRemember)
                        .accessibilityIdentifier("website-permission-remember")
                } else if !request.allowsOnce {
                    Button { request.resolve(.allowSession) } label: {
                        Text(tr("在此无痕会话中允许")).frame(maxWidth: .infinity)
                    }
                    .accessibilityIdentifier("website-permission-private")
                }
                Button { request.resolve(.dismiss) } label: {
                    Text(tr("暂不允许")).frame(maxWidth: .infinity, minHeight: 22)
                }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("website-permission-dismiss")
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
        }
        .padding(16)
        .frame(width: Self.width)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("website-permission-prompt")
    }

    private func choice(_ title: String, detail: String, symbol: String, decision: PBSitePermissionDecision) -> some View {
        Button { request.resolve(decision) } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .medium))
                    .frame(width: 20)
                    .foregroundStyle(decision == .allowOnce ? Color.blue : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr(title)).font(.system(size: 13, weight: .semibold))
                    Text(tr(detail)).font(.system(size: 12)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(PermissionChoiceStyle(once: decision == .allowOnce))
        .accessibilityLabel(tr(title))
        .accessibilityHint(tr(detail))
    }
}

private struct PermissionChoiceStyle: ButtonStyle {
    let once: Bool
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let tint = once ? Color.blue : Color.primary
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return configuration.label
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(tint.opacity((once ? 0.10 : 0.05) + (configuration.isPressed ? 0.14 : hovered ? 0.07 : 0)), in: shape)
            .overlay(shape.strokeBorder(tint.opacity(once ? 0.40 : 0.09)))
            .contentShape(shape)
            .onHover { hovered = $0 }
    }
}
