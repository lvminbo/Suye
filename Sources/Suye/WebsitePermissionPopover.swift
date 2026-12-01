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
        case [.localNetwork]: return ("允许访问本地网络？", "network", "此网站想连接同一网络中的设备或服务。")
        case [.loopbackNetwork]: return ("允许连接此 Mac 上的服务？", "desktopcomputer", "此网站想连接此 Mac 上运行的应用或服务。")
        default:
            return ("允许此网站使用以下功能？", "hand.raised",
                    ListFormatter.localizedString(byJoining: kinds.map { tr($0.title) }))
        }
    }

    var body: some View {
        let prompt = prompt
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 11) {
                Image(systemName: prompt.symbol)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(SuyeStyle.accent)
                    .frame(width: 36, height: 36)
                    .background(SuyeStyle.accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 9))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(tr(prompt.title)).font(.system(size: 15, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text(verbatim: request.origin).font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .truncationMode(.middle)
                        .lineLimit(2)
                        .help(request.origin)
                }
            }
            if let detail = prompt.detail {
                Text(tr(detail)).font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 7) {
                Spacer(minLength: 0)
                Button(tr("暂不允许")) { request.resolve(.dismiss) }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("website-permission-dismiss")
                if request.allowsOnce && !request.privateBrowsing {
                    Button(tr("仅允许一次")) { request.resolve(.allowOnce) }
                        .accessibilityIdentifier("website-permission-once")
                }
                Button(tr(primaryTitle)) { request.resolve(primaryDecision) }
                    .buttonStyle(.borderedProminent)
                    .tint(SuyeStyle.accent)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier(request.privateBrowsing ? "website-permission-private" : "website-permission-remember")
            }
            .controlSize(.regular)
        }
        .padding(16)
        .frame(width: Self.width)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("website-permission-prompt")
    }

    private var primaryTitle: String {
        if !request.privateBrowsing { return "允许并记住" }
        return request.allowsOnce ? "仅允许一次" : "在此无痕会话中允许"
    }

    private var primaryDecision: PBSitePermissionDecision {
        if !request.privateBrowsing { return .allowAndRemember }
        return request.allowsOnce ? .allowOnce : .allowSession
    }
}
