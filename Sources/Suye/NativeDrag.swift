import SwiftUI

// Native mouse capture owns the complete internal tab gesture. A text
// pasteboard would let the Chromium page consume a tab as website text.
struct NativeTabDrag: NSViewRepresentable {
    let id: UUID
    let title: String
    let store: BrowserStore
    var isShortcut = false
    var isFolder = false
    var opensResidentCopy = false
    var allowsHoverPreview = false
    var hoverPreviewActive = false
    var preview: AnyView? = nil
    var previewExtraWidth: CGFloat = 0
    var middleClick: (() -> Void)? = nil
    var doubleClick: (() -> Void)? = nil
    var menuProvider: (() -> NSMenu)? = nil
    var hoverChanged: ((Bool) -> Void)? = nil
    var pressChanged: ((Bool) -> Void)? = nil
    var selectWithModifiers: ((NSEvent.ModifierFlags) -> Void)? = nil
    var selectedForAccessibility: Bool? = nil
    var accessibilityValue: String? = nil
    var onSelect: () -> Void
    func makeNSView(context: Context) -> DragSource { let view = DragSource(); update(view); return view }
    func updateNSView(_ view: DragSource, context: Context) { update(view) }
    static func dismantleNSView(_ view: DragSource, coordinator: ()) { TabHoverPreview.shared.dismiss(for: view) }
    private func update(_ view: DragSource) { view.preview = preview; view.previewExtraWidth = previewExtraWidth; view.middleClick = middleClick; view.doubleClick = doubleClick; view.tabID = id; view.isShortcut = isShortcut; view.opensResidentCopy = opensResidentCopy; view.tabTitle = title; view.allowsHoverPreview = allowsHoverPreview; view.toolTip = allowsHoverPreview && store.preferences.values.browsing.enabled(.tabHoverPreview) ? nil : title; view.store = store; view.menuProvider = menuProvider; view.hoverChanged = hoverChanged; view.pressChanged = pressChanged; view.onSelect = onSelect; view.setAccessibilityLabel(title); view.setAccessibilityRole(.button)
        view.selectWithModifiers = selectWithModifiers
        view.isFolder = isFolder
        view.setAccessibilityValue(accessibilityValue)
        if let selectedForAccessibility { view.setAccessibilitySelected(selectedForAccessibility) }
        if view.hoverPreviewActive != hoverPreviewActive {
            view.hoverPreviewActive = hoverPreviewActive
            if hoverPreviewActive { TabHoverPreview.shared.enter(view) }
            else { TabHoverPreview.shared.dismiss(for: view) }
        }
    }
    final class DragSource: NSView {
        var tabID = UUID()
        var tabTitle = ""
        var isShortcut = false
        var isFolder = false
        var opensResidentCopy = false
        var allowsHoverPreview = false
        var hoverPreviewActive = false
        var preview: AnyView?
        var previewExtraWidth: CGFloat = 0
        var middleClick: (() -> Void)?
        var doubleClick: (() -> Void)?
        weak var store: BrowserStore?
        var onSelect: (() -> Void)?
        var selectWithModifiers: ((NSEvent.ModifierFlags) -> Void)?
        var menuProvider: (() -> NSMenu)?
        var hoverChanged: ((Bool) -> Void)?
        var pressChanged: ((Bool) -> Void)?
        private var tracking: NSTrackingArea?
        private var start: NSEvent?
        private var dragged = false
        override var acceptsFirstResponder: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func isAccessibilityElement() -> Bool { true }
        override func accessibilityPerformPress() -> Bool { onSelect?(); return true }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect, .enabledDuringMouseDrag], owner: self)
            addTrackingArea(area); tracking = area
        }
        override func mouseEntered(with event: NSEvent) { hoverChanged?(true); TabHoverPreview.shared.enter(self) }
        override func mouseExited(with event: NSEvent) { hoverChanged?(false); TabHoverPreview.shared.dismiss(for: self) }
        override func mouseDown(with event: NSEvent) {
            TabHoverPreview.shared.dismiss()
            if event.modifierFlags.contains(.control) { rightMouseDown(with: event); return }
            start = event; dragged = false; hoverChanged?(true); pressChanged?(true)
        }
        override func rightMouseDown(with event: NSEvent) {
            TabHoverPreview.shared.dismiss()
            if let menu = menuProvider?() { NSMenu.popUpContextMenu(menu, with: event, for: self) }
            else { super.rightMouseDown(with: event) }
        }
        override func mouseUp(with event: NSEvent) {
            if dragged { TabDragCoordinator.shared.finish(at: screenPoint(event)) }
            else if let start, bounds.contains(convert(event.locationInWindow, from: nil)) {
                if let selectWithModifiers, !start.modifierFlags.intersection([.shift, .command, .option]).isEmpty {
                    selectWithModifiers(start.modifierFlags)
                } else if event.clickCount == 2, let doubleClick { doubleClick() }
                else { onSelect?() }
            }
            start = nil; dragged = false; pressChanged?(false)
            hoverChanged?(bounds.contains(convert(event.locationInWindow, from: nil)))
        }
        override func mouseDragged(with event: NSEvent) {
            guard let start, let window, let store else { return }
            if !dragged {
                guard hypot(event.locationInWindow.x-start.locationInWindow.x, event.locationInWindow.y-start.locationInWindow.y) >= 6 else { return }
                dragged = true; pressChanged?(false)
                TabDragCoordinator.shared.begin(id: tabID, isShortcut: isShortcut, isFolder: isFolder, opensResidentCopy: opensResidentCopy, title: tabTitle, store: store, source: self, window: window, grabPoint: screenPoint(start), preview: preview, extraWidth: previewExtraWidth)
            }
            TabDragCoordinator.shared.update(at: screenPoint(event))
        }
        override func otherMouseUp(with event: NSEvent) {
            TabHoverPreview.shared.dismiss()
            if event.buttonNumber == 2 { middleClick?() } else { super.otherMouseUp(with: event) }
        }
        override func keyDown(with event: NSEvent) {
            TabHoverPreview.shared.dismiss()
            if event.keyCode == 53 { TabDragCoordinator.shared.cancel() }
            else if event.keyCode == 36 || event.keyCode == 49 { onSelect?() }
            else { super.keyDown(with: event) }
        }
        private func screenPoint(_ event: NSEvent) -> NSPoint { (event.window ?? window)?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation }
    }
}

struct DragPlaceholder: View {
    var radius: CGFloat = 8
    var body: some View {
        RoundedRectangle(cornerRadius: radius).fill(.primary.opacity(0.035))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(.primary.opacity(0.14), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
            .allowsHitTesting(false)
    }
}
struct TabDragRowPreview: View {
    @ObservedObject var tab: BrowserTab
    var selected: Bool
    var body: some View {
        HStack(spacing: 8) {
            TabIcon(tab: tab, size: 16)
            Text(tab.displayTitle).font(.system(size: 13, weight: selected ? .medium : .regular)).lineLimit(1)
            Spacer(minLength: 0)
            Image(systemName: "xmark").font(.system(size: 10)).foregroundStyle(.secondary).padding(.trailing, 5)
        }.padding(.leading, 10).frame(maxWidth: .infinity, maxHeight: .infinity)
            .modifier(TabRowSurface(hex: tab.store?.preferences.values.browsing.enabled(.tabPageColor) == true ? tab.contentColorHex : nil, selected: selected, hovered: false, dragging: false, lifted: true))
    }
}
