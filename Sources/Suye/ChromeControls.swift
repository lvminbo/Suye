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

struct SpaceColorDot: View {
    var appearance: SidebarAppearance
    var body: some View {
        let colors = appearance.resolvedThemePoints.compactMap { ThemeRGB(hex: $0.hex)?.color }
        Circle()
            .fill(LinearGradient(colors: colors.isEmpty ? [.secondary, .secondary] : colors,
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(Circle().strokeBorder(.primary.opacity(0.18)))
            .accessibilityHidden(true)
    }
}

struct SpaceSwitcherPanel: View {
    let spaces: [BrowserSpace]
    let current: BrowserSpace?
    let defaultAppearance: SidebarAppearance
    let openSpaceIDs: Set<UUID?>
    let select: (UUID?) -> Void
    let create: () -> Void
    let edit: (BrowserSpace) -> Void

    var body: some View {
        VStack(spacing: 5) {
            ScrollView {
                VStack(spacing: 2) {
                    spaceRow(tr("默认空间"), appearance: defaultAppearance, id: nil)
                    ForEach(spaces) { space in
                        spaceRow(space.title, appearance: space.appearance, id: space.id)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: CGFloat(min(spaces.count + 1, 7) * 30 - 2))
            Divider().padding(.horizontal, 4)
            HStack(spacing: 4) {
                Button(action: create) {
                    Label(tr("新建空间…"), systemImage: "plus")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8).frame(height: 28)
                }.buttonStyle(ChromeIconButtonStyle())
                if let current {
                    Button { edit(current) } label: {
                        Image(systemName: "pencil").frame(width: 28, height: 28)
                    }
                    .buttonStyle(ChromeIconButtonStyle())
                    .accessibilityLabel(tr("编辑此空间…"))
                    .help(tr("编辑此空间…"))
                }
            }.foregroundStyle(.secondary)
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.primary)
        .padding(6)
        .frame(width: 204)
        .environment(\.sidebarPalette, nil)
    }

    private func spaceRow(_ title: String, appearance: SidebarAppearance, id: UUID?) -> some View {
        let selected = id == current?.id
        return Button { select(id) } label: {
            HStack(spacing: 7) {
                SpaceColorDot(appearance: appearance).frame(width: 11, height: 11)
                Text(title).lineLimit(1)
                Spacer(minLength: 5)
                if selected {
                    Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary).accessibilityHidden(true)
                } else if openSpaceIDs.contains(id) {
                    Image(systemName: "macwindow").font(.system(size: 10))
                        .foregroundStyle(.secondary).accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 8).frame(height: 28)
            .background(.primary.opacity(selected ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(ChromeIconButtonStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(tr(openSpaceIDs.contains(id) ? "切换到已有窗口" : "打开空间窗口"))
    }
}

struct WindowColorIcon: View {
    let number: Int
    var size: CGFloat = 13
    @Environment(\.colorScheme) private var scheme
    @Environment(\.sidebarPalette) private var sidebarPalette

    var body: some View {
        let dark = scheme == .dark
        let tint = sidebarPalette?.windowIcon ?? ThemeRGB.windowAccent(number: number)
            .iconColor(backgroundLuminance: dark ? 0.16 : 0.60, light: dark)
        Image(systemName: "square.stack")
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(tint.color)
            .frame(width: size + 7, height: 16)
            .accessibilityHidden(true)
    }
}

struct WindowSwitcherPanel: View {
    @ObservedObject var store: BrowserStore
    let current: BrowserWindowState
    let activate: (UUID) -> Void
    let rename: () -> Void
    let merge: () -> Void

    var body: some View {
        let windows = store.switchableWindows
        VStack(spacing: 4) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(windows) { window in
                            WindowSwitcherRow(store: store, window: window, selected: window.id == current.id) {
                                activate(window.id)
                            }
                        }
                    }.padding(.trailing, windows.count > 6 ? 6 : 0)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: CGFloat(min(windows.count, 6)) * WindowSwitcherRow.height)
                .onAppear { proxy.scrollTo(current.id, anchor: .center) }
            }
            Divider().padding(.horizontal, 4)
            Button(action: rename) {
                Label(tr("重命名窗口…"), systemImage: "pencil")
                    .font(.system(size: 12, weight: .medium))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 7).frame(height: 24)
            }.buttonStyle(ChromeIconButtonStyle())
                .foregroundStyle(.secondary)
            if store.canMergeAllWindows(into: current) {
                Button(action: merge) {
                    Label(tr("合并所有窗口"), systemImage: "rectangle.on.rectangle")
                        .font(.system(size: 12, weight: .medium))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 7).frame(height: 24)
                }.buttonStyle(ChromeIconButtonStyle())
                    .foregroundStyle(.secondary)
            }
        }
        .foregroundStyle(.primary)
        .padding(5)
        .frame(width: 220)
        .environment(\.sidebarPalette, nil)
    }
}

private struct WindowSwitcherRow: View {
    static let height: CGFloat = 28

    let store: BrowserStore
    @ObservedObject var window: BrowserWindowState
    let selected: Bool
    let activate: () -> Void

    var body: some View {
        let label = store.windowLabel(window)
        let count = store.openTabCount(in: window)
        let countLabel = count == 1 ? tr("1 个标签页") : String(format: tr("%lld 个标签页"), Int64(count))
        let tab = store.isPrivate ? nil : window.active.flatMap { store.tabs[$0] }
        let page = tab.flatMap { $0.url == "about:blank" ? nil : $0.displayTitle }
        let detail = [label, page, countLabel].compactMap { $0 }.joined(separator: " · ")
        Button(action: activate) {
            HStack(spacing: 6) {
                WindowColorIcon(number: window.number, size: 11)
                Text(label).font(.system(size: 12, weight: .medium)).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(count.formatted()).monospacedDigit().font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Image(systemName: "checkmark").font(.system(size: 9, weight: .semibold))
                    .frame(width: 10).foregroundStyle(.secondary).opacity(selected ? 1 : 0)
                    .accessibilityHidden(true)
            }.padding(.horizontal, 7).frame(height: Self.height)
                .background(.primary.opacity(selected ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(ChromeIconButtonStyle())
        .help(detail)
        .accessibilityLabel(label)
        .accessibilityValue(countLabel)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct WindowNamePanel: View {
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State var name: String
    let save: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("重命名窗口…")).font(.headline)
            TextField(tr("窗口名称"), text: $name).focused($focused)
            HStack {
                Button(tr("恢复默认名称")) { save(""); dismiss() }.disabled(name.isEmpty)
                Spacer()
                Button(tr("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr("保存")) { save(name); dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(18).frame(width: 350)
        .onAppear { focused = true }
    }
}

struct DownloadButtonAnchor: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

struct DownloadFlightOverlay: View {
    let flights: [DownloadFlight]
    let target: Anchor<CGRect>
    let palette: SidebarPalette

    var body: some View {
        GeometryReader { proxy in
            let rect = proxy[target]
            TimelineView(.animation) { context in
                ForEach(flights) { flight in
                    let progress = min(1, max(0, context.date.timeIntervalSince(flight.startedAt) / DownloadFlight.duration))
                    let travel = progress * progress * (3 - 2 * progress)
                    let point = flight.position(at: travel, target: CGPoint(x: rect.midX, y: rect.midY), in: proxy.size)
                    Image(systemName: "arrow.down.to.line")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(palette.selectionText.primary.color)
                        .frame(width: 25, height: 25)
                        .background(palette.selection.color, in: Circle())
                        .overlay(Circle().strokeBorder(palette.selectionText.primary.color.opacity(0.18)))
                        .shadow(color: .black.opacity(0.2), radius: 4, y: 2)
                        .scaleEffect(1 - 0.54 * travel)
                        .opacity(min(1, (1 - progress) / 0.14))
                        .position(point)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct DownloadButton: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var window: BrowserWindowState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var floating = false

    var body: some View {
        let activity = store.downloadActivity
        Button { window.showDownloads.toggle() } label: {
            ZStack(alignment: .center) {
                if activity.count > 0 {
                    DownloadProgressRing(fraction: activity.fraction, reduceMotion: reduceMotion)
                        .frame(width: floating ? 25 : 20, height: floating ? 25 : 20)
                }
                Image(systemName: "arrow.down.to.line")
                    .font(.system(size: activity.count > 0 ? (floating ? 11 : 9) : (floating ? 14 : 12)))
                    .symbolEffect(.bounce, value: reduceMotion ? 0 : window.downloadPulse)
            }
            .frame(width: floating ? 36 : 22, height: floating ? 36 : 24)
            .overlay(alignment: .topTrailing) {
                if activity.count == 0 && window.hasUnseenDownloads {
                    Circle().fill(SuyeStyle.accent).frame(width: 6, height: 6).padding(3)
                        .accessibilityHidden(true)
                }
            }.contentShape(Rectangle())
        }
        .buttonStyle(ChromeIconButtonStyle())
        .background {
            if floating { RoundedRectangle(cornerRadius: 9).fill(.regularMaterial) }
        }
        .help(tr("下载")).accessibilityLabel(tr("下载"))
        .accessibilityValue(activity.count > 0 ? activity.summary : window.hasUnseenDownloads ? tr("有新的下载") : "")
        .background { DownloadPopoverAnchor(store: store, window: window, isPresented: window.showDownloads) }
        .anchorPreference(key: DownloadButtonAnchor.self, value: .bounds) { $0 }
    }
}

private struct DownloadPopoverAnchor: NSViewRepresentable {
    let store: BrowserStore
    let window: BrowserWindowState
    let isPresented: Bool
    @EnvironmentObject private var preferences: Preferences
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> NSView { NSView() }
    func makeCoordinator() -> Presentation { Presentation() }

    func updateNSView(_ view: NSView, context: Context) {
        let presentation = context.coordinator
        presentation.window = window
        guard isPresented else {
            if presentation.popover.isShown { presentation.popover.close() }
            return
        }
        guard !presentation.popover.isShown else { return }
        DispatchQueue.main.async { [weak view, weak presentation] in
            guard let view, view.window != nil, let presentation, window.showDownloads,
                  !presentation.popover.isShown else { return }
            let popover = presentation.popover
            let content = NSHostingController(rootView: DownloadsPanel(store: store, window: window)
                .environmentObject(preferences).environment(\.colorScheme, scheme)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGSize.self, of: { $0.size }) { [weak popover] size in
                    guard let popover, popover.isShown, popover.contentSize != size else { return }
                    popover.contentSize = size
                })
            popover.contentViewController = content
            popover.contentSize = content.view.fittingSize
            popover.animates = !reduceMotion
            popover.show(relativeTo: view.bounds, of: view, preferredEdge: .maxY)
        }
    }

    static func dismantleNSView(_ view: NSView, coordinator: Presentation) {
        coordinator.popover.delegate = nil
        coordinator.popover.close()
    }

    final class Presentation: NSObject, NSPopoverDelegate {
        let popover = NSPopover()
        weak var window: BrowserWindowState?

        override init() {
            super.init()
            popover.behavior = .transient
            popover.delegate = self
        }

        func popoverDidClose(_ notification: Notification) {
            if let window, window.showDownloads { window.showDownloads = false }
            popover.contentViewController = nil
        }
    }
}

private struct DownloadProgressRing: View {
    let fraction: Double?
    let reduceMotion: Bool

    var body: some View {
        Circle().strokeBorder(.primary.opacity(0.20), lineWidth: 1.5)
            .overlay {
                if let fraction {
                    arc(max(0.04, fraction)).rotationEffect(.degrees(-90))
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: fraction)
                } else if reduceMotion {
                    arc(0.28).rotationEffect(.degrees(-90))
                } else {
                    TimelineView(.animation) { context in
                        let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.2) / 1.2
                        arc(0.28).rotationEffect(.degrees(360 * phase))
                    }
                }
            }.accessibilityHidden(true)
    }

    private func arc(_ end: Double) -> some View {
        Circle().inset(by: 0.75).trim(from: 0, to: end)
            .stroke(.primary, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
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
