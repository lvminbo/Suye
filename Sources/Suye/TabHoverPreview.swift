import SwiftUI

// A nonactivating child panel sits above Chromium without taking webpage focus.
// Only one preview exists at a time; images stay in memory for this hover only.
final class TabHoverPreview {
    static let shared = TabHoverPreview()
    private weak var source: NativeTabDrag.DragSource?
    private var pending: DispatchWorkItem?
    private var timer: Timer?
    private var panel: NSPanel?
    private var generation = UUID()
    private var presentedAddress: String?
    private var focusObservers: [NSObjectProtocol] = []
    private init() {
        for name in [NSWindow.didResignKeyNotification, NSApplication.didResignActiveNotification] {
            focusObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.dismiss() })
        }
    }

    func enter(_ source: NativeTabDrag.DragSource) {
        dismiss()
        guard source.allowsHoverPreview, source.store?.preferences.values.browsing.enabled(.tabHoverPreview) == true else { return }
        self.source = source
        let generation = generation
        let task = DispatchWorkItem { [weak self, weak source] in
            guard let self, let source, self.generation == generation, let tab = self.validTab(source) else { return }
            self.show(tab, from: source)
        }
        pending = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55, execute: task)
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self else { return }
            guard let source = self.source, let tab = self.validTab(source),
                  self.presentedAddress == nil || self.presentedAddress == tab.url else { self.dismiss(); return }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func dismiss(for source: NativeTabDrag.DragSource? = nil) {
        if let source, self.source !== source { return }
        generation = UUID(); pending?.cancel(); pending = nil
        timer?.invalidate(); timer = nil
        if let panel { panel.parent?.removeChildWindow(panel); panel.orderOut(nil) }
        panel = nil; self.source = nil; presentedAddress = nil
    }

    private func validTab(_ source: NativeTabDrag.DragSource) -> BrowserTab? {
        guard let store = source.store, store.preferences.values.browsing.enabled(.tabHoverPreview),
              store.draggingID == nil, store.draggingShortcutID == nil,
              let window = source.window, window.isVisible, !window.isMiniaturized, source.hoverPreviewActive,
              window.attachedSheet == nil, NSEvent.pressedMouseButtons == 0 else { return nil }
        if source.isShortcut {
            return store.shortcuts.first(where: { $0.id == source.tabID }).flatMap { store.shortcutTab($0) }
        }
        return store.tabs[source.tabID]
    }

    private func show(_ tab: BrowserTab, from source: NativeTabDrag.DragSource) {
        guard let window = source.window, let screen = window.screen else { return }
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 280, height: 218),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false; panel.isOpaque = false; panel.backgroundColor = .clear
        panel.hasShadow = true; panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.fullScreenAuxiliary, .transient]
        panel.appearance = window.effectiveAppearance
        self.panel = panel
        presentedAddress = tab.url
        render(tab, image: nil)
        let anchor = window.convertToScreen(source.convert(source.bounds, to: nil))
        let visible = screen.visibleFrame.insetBy(dx: 8, dy: 8)
        let right = anchor.maxX + 12
        let x = right + panel.frame.width <= visible.maxX ? right : anchor.minX - panel.frame.width - 12
        panel.setFrameOrigin(NSPoint(x: min(max(x, visible.minX), visible.maxX - panel.frame.width),
                                     y: min(max(anchor.maxY - panel.frame.height, visible.minY), visible.maxY - panel.frame.height)))
        window.addChildWindow(panel, ordered: .above); panel.orderFront(nil)
        guard !tab.suspended, let web = tab.web else { return }
        let generation = generation, address = tab.url
        web.captureThumbnail { [weak self, weak tab, weak web] image in
            guard let self, let tab, let web, self.generation == generation,
                  tab.web === web, tab.url == address, !tab.suspended else { return }
            self.render(tab, image: image)
        }
    }

    private func render(_ tab: BrowserTab, image: NSImage?) {
        panel?.contentView = NSHostingView(rootView: TabHoverCard(tab: tab, image: image))
    }
}

private struct TabHoverCard: View {
    @ObservedObject var tab: BrowserTab
    let image: NSImage?
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                Color(nsColor: .textBackgroundColor)
                if let image, !tab.suspended {
                    Image(nsImage: image).resizable().scaledToFill().frame(width: 280, height: 156).clipped()
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: tab.suspended ? "moon.zzz" : "globe").font(.system(size: 24)).accessibilityHidden(true)
                        Text(tr(tab.suspended ? "标签页已休眠" : tab.web == nil ? "标签页尚未加载" : "预览暂不可用"))
                            .font(.system(size: 12))
                    }.foregroundStyle(.secondary)
                }
            }.frame(width: 280, height: 156)
            VStack(alignment: .leading, spacing: 4) {
                Text(tab.displayTitle).font(.system(size: 12, weight: .medium)).lineLimit(1)
                Text(tab.domain).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }.padding(.horizontal, 12).frame(height: 62, alignment: .leading)
        }.frame(width: 280, height: 218)
            .background(Color(nsColor: .windowBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.12), lineWidth: 0.5))
            .accessibilityElement(children: .combine)
    }
}
