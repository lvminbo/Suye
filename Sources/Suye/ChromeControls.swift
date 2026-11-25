import SwiftUI

struct ChromeIconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Surface(label: configuration.label, pressed: configuration.isPressed)
    }
    private struct Surface<Label: View>: View {
        let label: Label
        let pressed: Bool
        @State private var hovered = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        var body: some View {
            label
                .background { ChromeControlHighlight(hovered: hovered && enabled, pressed: pressed && enabled) }
                .contentShape(Rectangle())
                .opacity(enabled ? 1 : 0.35)
                .onHover { hovered = $0 }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: pressed)
        }
    }
}
struct ChromeControlHighlight: View {
    var hovered: Bool
    var pressed: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.sidebarPalette) private var sidebarPalette
    var body: some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(.primary.opacity(sidebarPalette != nil ? (pressed ? 0.045 : hovered ? 0.035 : 0)
                                   : (pressed ? 0.14 : hovered ? (scheme == .dark ? 0.10 : 0.07) : 0)))
            .allowsHitTesting(false)
    }
}

struct DownloadButton: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var window: BrowserWindowState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var floating = false

    var body: some View {
        Button { window.showDownloads.toggle() } label: {
            Image(systemName: "arrow.down.to.line")
                .font(.system(size: floating ? 14 : 12))
                .symbolEffect(.bounce, value: reduceMotion ? 0 : window.downloadPulse)
                .frame(width: floating ? 36 : 22, height: floating ? 36 : 24)
                .overlay(alignment: .topTrailing) {
                    if window.hasUnseenDownloads {
                        Circle().fill(SuyeStyle.accent).frame(width: 6, height: 6).padding(3)
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(ChromeIconButtonStyle())
        .background {
            if floating { RoundedRectangle(cornerRadius: 9).fill(.regularMaterial) }
        }
        .help(tr("下载")).accessibilityLabel(tr("下载"))
        .accessibilityValue(window.hasUnseenDownloads ? tr("有新的下载") : "")
        .popover(isPresented: $window.showDownloads) { DownloadsPanel(store: store, window: window) }
    }
}

struct FloatingSidebarButton: View {
    @ObservedObject var window: BrowserWindowState
    @EnvironmentObject private var preferences: Preferences
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var hovered = false
    @State private var pressed = false
    @State private var origin: CGPoint?
    @State private var dragStart: CGPoint?
    var body: some View {
        GeometryReader { geometry in
            let frame = SidebarButtonGeometry.frame(in: geometry.size, fullScreen: window.isFullScreen, position: preferences.values.sidebarButtonPosition)
            let location = SidebarButtonGeometry.clamp(origin ?? frame.origin, in: geometry.size, fullScreen: window.isFullScreen)
            Image(systemName: "sidebar.left").font(.system(size: 16))
                .frame(width: SidebarButtonGeometry.size, height: SidebarButtonGeometry.size)
                .background {
                    if reduceTransparency { Color(nsColor: .windowBackgroundColor) }
                    else { Rectangle().fill(.regularMaterial) }
                }
                .overlay { ChromeControlHighlight(hovered: hovered, pressed: pressed) }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .shadow(color: .black.opacity(0.12), radius: 4, y: 1)
                .overlay {
                    FloatingSidebarDragHandle(hover: { hovered = $0 }, press: { pressed = $0 }, begin: {
                        window.draggingSidebarButton = true
                        window.sidebarRevealTask?.cancel(); window.sidebarPointerKnown = false
                    }, move: { delta in
                        if dragStart == nil { dragStart = frame.origin }
                        origin = SidebarButtonGeometry.clamp(CGPoint(x: (dragStart ?? frame.origin).x + delta.width, y: (dragStart ?? frame.origin).y + delta.height), in: geometry.size, fullScreen: window.isFullScreen)
                    }, finish: { moved in
                        if moved, let origin {
                            preferences.values.sidebarButtonPosition = SidebarButtonGeometry.position(for: origin, in: geometry.size, fullScreen: window.isFullScreen)
                        }
                        resetDrag()
                    }, cancel: resetDrag, dock: {
                        var position = preferences.values.sidebarButtonPosition ?? SidebarButtonPosition()
                        position.x = 0; preferences.values.sidebarButtonPosition = position
                    }, activate: {
                        resetDrag(); preferences.values.sidebarVisible = true; window.sidebarHidden = false
                    })
                }
                .position(x: location.x + SidebarButtonGeometry.size / 2, y: location.y + SidebarButtonGeometry.size / 2)
        }.onDisappear(perform: resetDrag)
    }
    private func resetDrag() { origin = nil; dragStart = nil; pressed = false; window.draggingSidebarButton = false }
}

private struct FloatingSidebarDragHandle: NSViewRepresentable {
    var hover: (Bool) -> Void
    var press: (Bool) -> Void
    var begin: () -> Void
    var move: (CGSize) -> Void
    var finish: (Bool) -> Void
    var cancel: () -> Void
    var dock: () -> Void
    var activate: () -> Void
    func makeNSView(context: Context) -> Handle { let view = Handle(); updateNSView(view, context: context); return view }
    func updateNSView(_ view: Handle, context: Context) {
        view.callbacks = self
        view.setAccessibilityRole(.button); view.setAccessibilityLabel(tr("显示侧栏"))
        view.toolTip = tr("点击显示侧栏；拖动调整位置，靠近左侧吸附。")
    }
    final class Handle: NSView {
        var callbacks: FloatingSidebarDragHandle?
        private var tracking: NSTrackingArea?
        private var start: CGPoint?
        private var moved = false
        private weak var previousResponder: NSResponder?
        override var acceptsFirstResponder: Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func isAccessibilityElement() -> Bool { true }
        override func accessibilityPerformPress() -> Bool { callbacks?.activate(); return true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
            addTrackingArea(area); tracking = area
        }
        override func mouseEntered(with event: NSEvent) { callbacks?.hover(true) }
        override func mouseExited(with event: NSEvent) { callbacks?.hover(false) }
        override func mouseDown(with event: NSEvent) {
            if event.modifierFlags.contains(.control) { rightMouseDown(with: event); return }
            previousResponder = window?.firstResponder
            window?.makeFirstResponder(self)
            start = event.locationInWindow; moved = false
            callbacks?.begin(); callbacks?.hover(true); callbacks?.press(true)
        }
        override func mouseDragged(with event: NSEvent) {
            guard let start else { return }
            let delta = CGSize(width: event.locationInWindow.x - start.x, height: start.y - event.locationInWindow.y)
            guard moved || hypot(delta.width, delta.height) >= 5 else { return }
            moved = true; callbacks?.press(false); NSCursor.closedHand.set(); callbacks?.move(delta)
        }
        override func mouseUp(with event: NSEvent) {
            guard start != nil else { return }
            let activate = !moved && bounds.contains(convert(event.locationInWindow, from: nil))
            start = nil; restoreFocus(); callbacks?.press(false); callbacks?.finish(moved); moved = false; NSCursor.openHand.set()
            if activate { callbacks?.activate() }
        }
        override func keyDown(with event: NSEvent) {
            if event.keyCode == 53 { start = nil; moved = false; restoreFocus(); callbacks?.cancel(); NSCursor.arrow.set() }
            else if event.keyCode == 36 || event.keyCode == 49 { callbacks?.activate() }
            else { super.keyDown(with: event) }
        }
        override func rightMouseDown(with event: NSEvent) {
            let menu = NSMenu()
            let item = NSMenuItem(title: tr("吸附到左侧"), action: #selector(dockLeft), keyEquivalent: "")
            item.target = self; menu.addItem(item); NSMenu.popUpContextMenu(menu, with: event, for: self)
        }
        private func restoreFocus() {
            if let view = previousResponder as? NSView, view.window === window { window?.makeFirstResponder(view) }
            else { window?.makeFirstResponder(nil) }
            previousResponder = nil
        }
        @objc private func dockLeft() { callbacks?.dock() }
    }
}
