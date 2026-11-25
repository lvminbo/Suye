import SwiftUI

struct WindowPageBorder: ViewModifier {
    let appearance: WindowBorderAppearance
    let sidebarVisible: Bool

    func body(content: Content) -> some View {
        let inset = CGFloat(appearance.inset)
        let leading = sidebarVisible ? 0 : inset
        let clip = RoundedRectangle(cornerRadius: inset > 0 ? 10 : 0)
        content.clipShape(clip)
            .padding(EdgeInsets(top: inset, leading: leading, bottom: inset, trailing: inset))
            .background {
                if inset > 0, let color = appearance.colorHex.flatMap(NSColor.init(suyeHex:)) {
                    GeometryReader { geometry in
                        let outer = CGRect(origin: .zero, size: geometry.size)
                        let page = CGRect(x: leading, y: inset,
                                          width: outer.width - leading - inset, height: outer.height - 2 * inset)
                        Path { path in
                            path.addRect(outer)
                            if !page.isEmpty { path.addPath(clip.path(in: page)) }
                        }.fill(Color(nsColor: color), style: FillStyle(eoFill: true))
                    }.allowsHitTesting(false)
                }
            }
    }
}

final class BrowserNativeWindow: NSWindow {
    private enum TopDrag {
        case pressed(NSEvent)
        case moving
    }

    var allowsTopPageDrag = false
    var showsSidebarWindowControls = true
    private var topDrag: TopDrag?
    private var frameBeforeTitleBarFill: NSRect?

    func performTitleBarDoubleClick() {
        switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick")?.lowercased() {
        case "none": return
        case "minimize", "miniaturize": performMiniaturize(nil)
        case "maximize", "zoom": performZoom(nil)
        default:
            guard let usable = screen?.visibleFrame else { return }
            if frame == usable, let previous = frameBeforeTitleBarFill {
                frameBeforeTitleBarFill = nil
                setFrame(previous, display: true, animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            } else if frame != usable {
                frameBeforeTitleBarFill = frame
                setFrame(usable, display: true, animate: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            }
        }
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            topDrag = nil
            if canStartTopDrag(event) {
                topDrag = .pressed(event)
                return
            }
        case .leftMouseDragged:
            if case .pressed(let down) = topDrag {
                let start = down.locationInWindow
                let point = event.locationInWindow
                if hypot(point.x - start.x, point.y - start.y) >= 4 {
                    topDrag = .moving
                    performDrag(with: down)
                }
                return
            }
            if case .moving = topDrag { return }
        case .leftMouseUp:
            let drag = topDrag
            topDrag = nil
            if case .moving = drag { return }
            if case .pressed(let down) = drag {
                // Deliver an ordinary click to the webpage after ruling out a drag.
                super.sendEvent(down)
            }
        default:
            break
        }
        super.sendEvent(event)
    }

    private func canStartTopDrag(_ event: NSEvent) -> Bool {
        guard allowsTopPageDrag, isMovable, !styleMask.contains(.fullScreen), attachedSheet == nil,
              event.clickCount == 1,
              event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
              let contentView, let frameView = contentView.superview else { return false }
        let point = event.locationInWindow
        let top = contentView.convert(contentView.bounds, to: nil).maxY
        guard point.y <= top, point.y > top - 22 else { return false }

        // The hit view keeps sidebar controls, pane handles, and overlays out of the drag area.
        var view = frameView.hitTest(point)
        while let hit = view, hit !== contentView {
            if let page = hit as? WebPageHost {
                let x = page.convert(point, from: nil).x
                // Leave room for the webpage's scrollbar.
                return x < page.bounds.maxX - 16
            }
            view = hit.superview
        }
        return false
    }
}

struct WindowDragRegion: NSViewRepresentable {
    var supportsTitleBarDoubleClick = false
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ view: DragView, context: Context) { view.supportsTitleBarDoubleClick = supportsTitleBarDoubleClick }

    final class DragView: NSView {
        var supportsTitleBarDoubleClick = false
        private var pendingDrag: NSEvent?
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            guard let window, window.isMovable, !window.styleMask.contains(.fullScreen), window.attachedSheet == nil else { return }
            if supportsTitleBarDoubleClick {
                if event.clickCount == 2, let browser = window as? BrowserNativeWindow {
                    pendingDrag = nil
                    browser.performTitleBarDoubleClick()
                } else {
                    pendingDrag = event
                }
            } else {
                window.performDrag(with: event)
            }
        }
        override func mouseDragged(with event: NSEvent) {
            guard let pendingDrag else { return }
            let start = pendingDrag.locationInWindow
            let point = event.locationInWindow
            guard hypot(point.x - start.x, point.y - start.y) >= 4 else { return }
            self.pendingDrag = nil
            window?.performDrag(with: pendingDrag)
        }
        override func mouseUp(with event: NSEvent) {
            pendingDrag = nil
        }
    }
}

// Keep this bridge mounted when the sidebar disappears: removing its alignment
// anchor alone does not hide AppKit's independently owned titlebar buttons.
struct WindowControlsVisibility: NSViewRepresentable {
    var visible: Bool
    func makeNSView(context: Context) -> VisibilityView { VisibilityView(visible: visible) }
    func updateNSView(_ view: VisibilityView, context: Context) { view.visible = visible; view.updateButtons(); view.scheduleUpdate() }
    final class VisibilityView: NSView {
        var visible: Bool
        private var observers: [NSObjectProtocol] = []
        init(visible: Bool) { self.visible = visible; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver); observers = []
            if let window {
                for name in [NSWindow.didResizeNotification, NSWindow.didBecomeKeyNotification, NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
                    observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in self?.updateButtons() })
                }
            }
            updateButtons()
        }
        override func layout() { super.layout(); updateButtons() }
        func scheduleUpdate() {
            DispatchQueue.main.async { [weak self] in self?.updateButtons() }
        }
        func updateButtons() {
            (window as? BrowserNativeWindow)?.showsSidebarWindowControls = visible
            for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                guard let button = window?.standardWindowButton(type), button.isHidden == visible else { continue }
                button.isHidden = !visible
            }
        }
        deinit { observers.forEach(NotificationCenter.default.removeObserver) }
    }
}

// Use the actual SwiftUI row coordinates after AppKit has laid out its titlebar.
// Retain the system buttons, actions, hover behavior and full-screen management.
struct WindowControlsAnchor: NSViewRepresentable {
    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ view: Anchor, context: Context) { view.scheduleAlignment() }
    final class Anchor: NSView {
        private var observers: [NSObjectProtocol] = []
        private var alignmentQueued = false
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver); observers = []
            if let window {
                for name in [NSWindow.didResizeNotification, NSWindow.didEndLiveResizeNotification, NSWindow.didBecomeKeyNotification, NSWindow.didExitFullScreenNotification] {
                    observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in self?.scheduleAlignment() })
                }
            }
            scheduleAlignment()
        }
        override func layout() { super.layout(); scheduleAlignment() }
        func scheduleAlignment() {
            guard !alignmentQueued else { return }; alignmentQueued = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }; self.alignmentQueued = false; self.alignButtons()
            }
        }
        private func alignButtons() {
            guard let window, bounds.width > 0, bounds.height > 0, !window.styleMask.contains(.fullScreen), !isHiddenOrHasHiddenAncestor else { return }
            for (index, type) in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].enumerated() {
                guard let button = window.standardWindowButton(type), let parent = button.superview else { continue }
                let center = convert(NSPoint(x: 8 + CGFloat(index) * 20, y: bounds.midY), to: parent)
                let origin = NSPoint(x: (center.x - button.frame.width / 2).rounded(), y: (center.y - button.frame.height / 2).rounded())
                if button.frame.origin != origin { button.setFrameOrigin(origin) }
                if button.isHidden, (window as? BrowserNativeWindow)?.showsSidebarWindowControls == true { button.isHidden = false }
            }
            if Bundle.main.bundleIdentifier?.hasSuffix(".qa") == true {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self, weak window] in
                    guard let self, let window, self.window === window else { return }
                    let row = self.convert(NSPoint(x: 0, y: self.bounds.midY), to: nil)
                    var geometry = ["rowCenter": [Double(row.x), Double(row.y)]]
                    for (name, type) in [("close", NSWindow.ButtonType.closeButton), ("minimize", .miniaturizeButton), ("zoom", .zoomButton)] {
                        guard let button = window.standardWindowButton(type), let parent = button.superview else { continue }
                        let point = parent.convert(NSPoint(x: button.frame.midX, y: button.frame.midY), to: nil)
                        geometry[name] = [Double(point.x), Double(point.y)]
                    }
                    try? LocalFiles.write(geometry, name: "WindowChromeGeometry.json")
                }
            }
        }
        deinit { observers.forEach(NotificationCenter.default.removeObserver) }
    }
}
