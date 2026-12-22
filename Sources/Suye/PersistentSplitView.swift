import SwiftUI

struct PersistentSplitView: View {
    let vertical: Bool
    @Binding var fraction: Double
    let firstMinimum: CGSize
    let secondMinimum: CGSize
    let first: AnyView
    let second: AnyView
    let firstID: UUID?
    let secondID: UUID?
    let store: BrowserStore
    @ObservedObject var window: BrowserWindowState

    @GestureState private var translation: CGSize?
    @State private var hovered = false
    @State private var highlightedPane: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        GeometryReader { geometry in
            let gap = TabDropGeometry.dividerThickness
            let length = max(1, (vertical ? geometry.size.height : geometry.size.width) - gap)
            let safe = resolved(fraction, length: length)
            let current = translation.map { dragged($0, from: safe, length: length) } ?? safe
            let leading = length * current
            if vertical {
                VStack(spacing: 0) {
                    pane(first, id: firstID).frame(height: leading)
                    divider(length: length, safe: safe, current: current).frame(height: gap)
                    pane(second, id: secondID).frame(height: length - leading)
                }
            } else {
                HStack(spacing: 0) {
                    pane(first, id: firstID).frame(width: leading)
                    divider(length: length, safe: safe, current: current).frame(width: gap)
                    pane(second, id: secondID).frame(width: length - leading)
                }
            }
        }
    }

    private func pane(_ content: AnyView, id: UUID?) -> some View {
        content.overlay {
            if let id, highlightedPane == id {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 2.5).allowsHitTesting(false)
            }
        }
    }

    private func resolved(_ value: Double, length: Double) -> Double {
        SplitProportion.resolve(value, length: length,
            firstMinimum: vertical ? firstMinimum.height : firstMinimum.width,
            secondMinimum: vertical ? secondMinimum.height : secondMinimum.width)
    }

    private func dragged(_ delta: CGSize, from start: Double, length: Double) -> Double {
        let offset = vertical ? delta.height : delta.width
        let position = start * length + offset
        return resolved(abs(position - length / 2) <= 5 ? 0.5 : position / length, length: length)
    }

    private func divider(length: Double, safe: Double, current: Double) -> some View {
        let dragging = translation != nil
        let highlighted = hovered || dragging
        let percent = Int((current * 100).rounded())
        let gripLength: CGFloat = highlighted ? 44 : 32
        let gripWidth: CGFloat = highlighted ? 4 : 3
        let grip = highlighted ? Color.accentColor : Color.primary.opacity(contrast == .increased ? 0.85 : 0.46)
        return Rectangle()
            .fill(highlighted ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.025))
            .overlay {
                if window.linkedSource != nil {
                    Image(systemName: vertical ? (window.linkReversed ? "arrow.up" : "arrow.down") :
                            (window.linkReversed ? "arrow.left" : "arrow.right"))
                        .resizable().scaledToFit().frame(width: 7, height: 7)
                        .foregroundStyle(Color.accentColor)
                        .offset(x: vertical ? 32 : 0, y: vertical ? 0 : 32).allowsHitTesting(false)
                }
                Capsule().fill(grip)
                    .frame(width: vertical ? gripLength : gripWidth, height: vertical ? gripWidth : gripLength)
                    // Leave the lower edge clear for the next page's loading indicator.
                    .offset(y: vertical ? -1 : 0)
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: highlighted)
            .overlay {
                if dragging {
                    Text("\(percent) : \(100 - percent)")
                        .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                        .padding(.horizontal, 11).padding(.vertical, 6)
                        .background(.regularMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(.primary.opacity(0.13)))
                        .shadow(color: .black.opacity(0.14), radius: 5, y: 2)
                        .fixedSize().offset(y: vertical ? -30 : -50)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .zIndex(1)
            .contentShape(Rectangle())
            .onHover { inside in
                hovered = inside
                if inside { (vertical ? NSCursor.resizeUpDown : NSCursor.resizeLeftRight).set() }
                else if !dragging { NSCursor.arrow.set() }
            }
            // Local preview avoids publishing or saving a session on every mouse move.
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .updating($translation) { value, state, _ in state = value.translation }
                .onEnded { value in
                    let next = dragged(value.translation, from: safe, length: length)
                    if next != safe { fraction = next }
                    if !hovered { NSCursor.arrow.set() }
                })
            .onTapGesture(count: 2) { fraction = 0.5 }
            .contextMenu { SplitMenuItems(store: store, window: window) }
            .help(tr("拖动调整比例，双击居中，右键查看分屏操作"))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(tr("调整分屏比例"))
            .accessibilityValue("\(percent)%")
            .accessibilityAdjustableAction { direction in
                let next = resolved(safe + (direction == .increment ? 0.05 : -0.05), length: length)
                if next != safe { fraction = next }
            }
            .accessibilityAction(named: Text(tr("分隔条居中"))) { fraction = 0.5 }
            // Each leaf has exactly one drag target on its nearest divider.
            // Keep both the hit areas and their artwork off website controls.
            .overlay(alignment: vertical ? .leading : .top) { handle(firstID, first: true) }
            .overlay(alignment: vertical ? .trailing : .bottom) { handle(secondID, first: false) }
    }

    @ViewBuilder private func handle(_ id: UUID?, first: Bool) -> some View {
        if let id, let tab = store.tabs[id], window.pendingSplit == nil {
            let direction = vertical ? (first ? "up" : "down") : (first ? "left" : "right")
            let selected = highlightedPane == id
            let gap = TabDropGeometry.dividerThickness
            Image(systemName: "arrowtriangle.\(direction).fill")
                .font(.system(size: 7))
                .accessibilityHidden(true)
                .foregroundStyle(selected ? Color.accentColor : Color.primary.opacity(hovered || contrast == .increased ? 0.78 : 0.46))
                .frame(width: vertical ? 28 : gap, height: vertical ? gap : 28)
                .background(Color.accentColor.opacity(selected ? 0.18 : 0), in: Capsule())
                .overlay {
                    let zoom = {
                        guard window.currentLayout?.ids.contains(id) == true else { return }
                        store.selectTab(id, resetResidentOnOpen: false)
                        store.performCommand(.togglePaneZoom, in: window)
                    }
                    NativeTabDrag(id: id, title: tab.displayTitle, store: store, doubleClick: zoom, menuProvider: {
                        let menu = NSMenu()
                        menu.addItem(withTitle: tab.displayTitle, action: nil, keyEquivalent: "")
                        menu.addItem(.separator())
                        menu.addItem(ActionMenuItem(tr("放大当前分屏"), handler: zoom))
                        menu.addItem(ActionMenuItem(tr("移出分屏")) { store.unsplit(id) })
                        menu.addItem(ActionMenuItem(tr("移到新窗口")) { store.detach(id) })
                        return menu
                    }, hoverChanged: { inside in
                        if inside { highlightedPane = id; NSCursor.openHand.set() }
                        else if highlightedPane == id {
                            highlightedPane = nil
                            if store.draggingID == nil { NSCursor.arrow.set() }
                        }
                    }, onSelect: { store.selectTab(id, resetResidentOnOpen: false) })
                }
                .help(tr("拖动重排分屏，双击放大") + " · " + tab.displayTitle)
                .padding(vertical ? .horizontal : .vertical, 6)
                .allowsHitTesting(translation == nil)
                .onDisappear { if highlightedPane == id { highlightedPane = nil } }
        }
    }
}

struct SplitMenuItems: View {
    let store: BrowserStore
    @ObservedObject var window: BrowserWindowState

    var body: some View {
        action(.togglePaneZoom)
        action(.flipSplit)
        action(.swapSplitPanes)
        action(.equalizeSplit)
        action(.gridSplit)
        if store.commandAvailable(.toggleSplitLinks, in: window) {
            Toggle(isOn: Binding(get: { window.linkedSplit == window.currentLayout },
                                 set: { _ in store.performCommand(.toggleSplitLinks, in: window) })) {
                Label(tr("分屏链接联动") + (window.linkedSource == nil ? "" : " · " + tr(window.linkDirection)), systemImage: "link")
            }
            action(.reverseSplitLinks)
        }
        if store.commandAvailable(.saveSplit, in: window) || store.commandAvailable(.copySplitLinks, in: window) {
            Divider()
            action(.saveSplit)
            action(.copySplitLinks)
        }
        Divider()
        action(.separateSplit)
    }

    @ViewBuilder private func action(_ command: BrowserCommand) -> some View {
        if store.commandAvailable(command, in: window) {
            Button { store.performCommand(command, in: window) } label: {
                Label(tr(command.titleKey), systemImage: command.symbol)
            }
        }
    }
}
