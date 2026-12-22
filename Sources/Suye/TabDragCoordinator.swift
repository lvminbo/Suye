import SwiftUI

struct TabDropAnchor: NSViewRepresentable {
    enum Kind: Equatable {
        case sidebar, group(UUID), tabRow(UUID), pane(UUID), emptyPage, residentArea, resident(ResidentReference), favoriteArea, favoriteDivider
        case liveFolderContent(UUID)
        case favoriteFolder(UUID), favoriteRow(UUID, UUID?)
        case horizontalStrip, horizontalGroup(UUID)
    }
    let kind: Kind
    let windowID: UUID
    func makeNSView(context: Context) -> Region {
        let view = Region(); view.kind = kind; view.windowID = windowID
        TabDragCoordinator.shared.register(view); return view
    }
    func updateNSView(_ view: Region, context: Context) { view.kind = kind; view.windowID = windowID }
    final class Region: NSView {
        var kind: Kind = .sidebar
        var windowID = UUID()
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func isAccessibilityElement() -> Bool { false }
        var screenRect: NSRect? {
            guard let window, !isHiddenOrHasHiddenAncestor, bounds.width > 1, bounds.height > 1 else { return nil }
            let clipped = visibleRect.intersection(bounds)
            guard !clipped.isEmpty else { return nil }
            return window.convertToScreen(convert(clipped, to: nil))
        }
    }
}

final class TabDragCoordinator {
    static let shared = TabDragCoordinator()
    private final class WeakRegion { weak var value: TabDropAnchor.Region?; init(_ value: TabDropAnchor.Region) { self.value = value } }
    private struct Proposal {
        var action: TabDropAction?
        var folderPlacement: FavoriteFolderPlacement?
        var window: NSWindow?
        var rect: NSRect?
        var label = ""
        var style = "split"
        var pane: UUID?
        var edge: SplitEdge?
    }
    private var regions: [WeakRegion] = []
    private struct FrozenRegion {
        var kind: TabDropAnchor.Kind
        var windowID: UUID
        var window: NSWindow
        var screenRect: NSRect?
    }
    private var frozenRegions: [FrozenRegion] = []
    private var retainedSource: NSView?
    private weak var store: BrowserStore?
    private weak var sourceWindow: NSWindow?
    private var draggedID: UUID?
    private var draggingShortcut = false
    private var draggingFolder = false
    private var opensResidentCopy = false
    private var sourceRect = NSRect.zero
    private var grabOffset = NSPoint.zero
    private let ghostMargin: CGFloat = 12
    private var ghostScale: CGFloat = 1.045
    private var proposal = Proposal()
    private var keyMonitor: Any?
    private var ghost: NSPanel?
    private var highlight: NSPanel?
    private var highlightSignature = ""
    private var raiseTask: DispatchWorkItem?
    private var hoverWindow: Int?
    private var cursorPushed = false
    func register(_ view: TabDropAnchor.Region) {
        regions.removeAll { $0.value == nil }; regions.append(WeakRegion(view))
    }
    @MainActor func begin(id: UUID, isShortcut: Bool = false, isFolder: Bool = false, opensResidentCopy: Bool = false, title: String, store: BrowserStore, source: NSView, window: NSWindow, grabPoint: NSPoint? = nil, preview: AnyView? = nil, extraWidth: CGFloat = 0) {
        cancel()
        if isFolder {
            guard !store.isPrivate, !store.isQuitting, store.favoriteFolders.contains(where: { $0.id == id }) else { return }
        } else {
            guard isShortcut ? store.shortcuts.contains(where: { $0.id == id }) : store.owner(of: id) != nil else { return }
        }
        retainedSource = source
        frozenRegions = regions.compactMap { entry in
            guard let region = entry.value, let window = region.window, let rect = region.screenRect else { return nil }
            return FrozenRegion(kind: region.kind, windowID: region.windowID, window: window, screenRect: rect)
        }
        draggingShortcut = isShortcut
        draggingFolder = isFolder
        self.opensResidentCopy = isShortcut || opensResidentCopy
        self.store = store; sourceWindow = window; draggedID = id
        sourceRect = window.convertToScreen(source.convert(source.bounds, to: nil))
        sourceRect.size.width += extraWidth
        let point = grabPoint ?? NSPoint(x: sourceRect.midX, y: sourceRect.midY)
        grabOffset = NSPoint(x: min(sourceRect.width, max(0, point.x - sourceRect.minX)), y: min(sourceRect.height, max(0, point.y - sourceRect.minY)))
        ghostScale = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 1 : 1.045
        proposal = Proposal(); store.draggingID = isShortcut || isFolder ? nil : id; store.draggingShortcutID = isShortcut ? id : nil
        trace("begin \(id) windows=" + NSApp.orderedWindows.filter { $0.identifier != nil }.map { "\($0.identifier!.rawValue):\($0.frame)" }.joined(separator: ","))
        let panel = makePanel()
        let content = preview ?? AnyView(DragGhost(title: title))
        let size = preview == nil ? NSSize(width: 210, height: 36) : sourceRect.size
        if preview == nil { grabOffset = NSPoint(x: 25, y: 18) }
        let artwork = content.frame(width: size.width, height: size.height)
            .background(Color(nsColor: .windowBackgroundColor).opacity(0.96), in: RoundedRectangle(cornerRadius: 12))
            .scaleEffect(ghostScale).frame(width: size.width * ghostScale, height: size.height * ghostScale)
            .shadow(color: .black.opacity(0.28), radius: 7, x: 0, y: 4).padding(ghostMargin)
            .environment(\.colorScheme, window.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light)
        let renderer = ImageRenderer(content: artwork)
        renderer.scale = window.backingScaleFactor
        if let snapshot = renderer.nsImage {
            let view = NSImageView(); view.image = snapshot; view.imageScaling = .scaleProportionallyUpOrDown
            panel.contentView = view
            if Bundle.main.bundleIdentifier?.hasSuffix(".qa") == true,
               let data = snapshot.tiffRepresentation, let bitmap = NSBitmapImageRep(data: data),
               let png = bitmap.representation(using: .png, properties: [:]) {
                try? png.write(to: LocalFiles.directory.appendingPathComponent(isShortcut ? "ShortcutDragPreview.png" : "TabDragPreview.png"))
            }
        } else { panel.contentView = NSHostingView(rootView: artwork) }
        panel.setContentSize(NSSize(width: size.width * ghostScale + ghostMargin * 2, height: size.height * ghostScale + ghostMargin * 2)); panel.appearance = window.effectiveAppearance
        ghost = panel
        trace("preview source=\(sourceRect.size) lifted=\(panel.frame.size) scale=\(ghostScale)")
        NSCursor.closedHand.push(); cursorPushed = true
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            guard let self, self.draggedID != nil else { return event }
            if event.type == .leftMouseDragged || event.type == .leftMouseUp {
                let point = event.window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
                if event.type == .leftMouseUp { self.finish(at: point) } else { self.update(at: point) }
                return nil
            }
            if event.keyCode == 53 { self.cancel(); return nil }
            if event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers == "q" { self.cancel(); return event }
            // Never close or replace a tab while a pointer gesture owns it.
            return nil
        }
    }
    func update(at point: NSPoint) {
        guard draggedID != nil else { return }
        ghost?.setFrameOrigin(NSPoint(x: point.x - grabOffset.x * ghostScale - ghostMargin, y: point.y - grabOffset.y * ghostScale - ghostMargin)); ghost?.orderFront(nil)
        proposal = resolve(at: point)
        display(proposal)
        if draggingFolder { return }
        let item: ResidentReference = draggingShortcut ? .shortcut(draggedID!) : .tab(draggedID!)
        let next: TabDragPreviewState?
        if let action = proposal.action {
            switch action {
            case .resident, .favorite: next = TabDragPreviewState(item: item, action: action)
            case .tab where !opensResidentCopy: next = TabDragPreviewState(item: item, action: action)
            default: next = nil
            }
        } else { next = nil }
        if store?.dragPreview != next { store?.dragPreview = next }
        if let window = proposal.window, window !== sourceWindow {
            if hoverWindow != window.windowNumber {
                raiseTask?.cancel(); hoverWindow = window.windowNumber
                let task = DispatchWorkItem { [weak self, weak window] in
                    guard let self, let window, self.draggedID != nil, self.hoverWindow == window.windowNumber else { return }
                    window.orderFront(nil)
                }
                raiseTask = task; DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: task)
            }
        } else { raiseTask?.cancel(); hoverWindow = nil }
    }
    func finish(at point: NSPoint) {
        guard let id = draggedID, let store else { cleanup(animateBack: false); return }
        let final = resolve(at: point)
        trace("finish \(point) action=\(String(describing: final.action)) folder=\(String(describing: final.folderPlacement)) target=\(final.window?.identifier?.rawValue ?? "none")")
        var committed = false
        var openedID: UUID?
        if draggingFolder {
            if let placement = final.folderPlacement { committed = store.moveFavoriteFolder(id, to: placement) }
            cleanup(animateBack: !committed)
            return
        }
        if let action = final.action {
            if case .resident(let window, let before) = action {
                committed = store.dropResident(draggingShortcut ? .shortcut(id) : .tab(id), in: window, before: before,
                                               movePage: !opensResidentCopy)
            } else if opensResidentCopy {
                openedID = store.openResidentDrop(draggingShortcut ? .shortcut(id) : .tab(id), action: action)
                committed = openedID != nil
            } else if action == .detach, store.owner(of: id)?.ids == [id] {
                // A sole tab is already independent; move its existing window.
                committed = sourceWindow != nil
            } else {
                committed = store.applyDrop(id, action: action)
            }
        }
        let finishedID = openedID ?? id
        if committed, case .resident = final.action, opensResidentCopy {
            final.window?.makeKeyAndOrderFront(nil)
        } else if committed, let owner = store.owner(of: finishedID),
           let window = NSApp.windows.first(where: { $0.identifier?.rawValue == owner.id.uuidString }) {
            if final.action == .detach { place(window, at: point) }
            window.makeKeyAndOrderFront(nil)
            let active = owner.active ?? finishedID
            DispatchQueue.main.async { [weak store] in store?.tabs[active]?.web?.focusPage() }
        }
        cleanup(animateBack: !committed)
    }
    private func trace(_ line: String) {
        // Local QA builds record gesture decisions without URLs or page data.
        guard Bundle.main.bundleIdentifier?.hasSuffix(".qa") == true else { return }
        let url = LocalFiles.directory.appendingPathComponent("DragTrace.log")
        guard let data = (line + "\n").data(using: .utf8) else { return }
        if let file = try? FileHandle(forWritingTo: url) { defer { try? file.close() }; _ = try? file.seekToEnd(); try? file.write(contentsOf: data) }
        else { try? data.write(to: url) }
    }
    func cancel() { cleanup(animateBack: draggedID != nil) }
    private func resolve(at point: NSPoint) -> Proposal {
        guard let store, let id = draggedID else { return Proposal() }
        let item: ResidentReference = draggingShortcut ? .shortcut(id) : .tab(id)
        func canDrop(_ action: TabDropAction) -> Bool {
            opensResidentCopy ? store.canOpenResidentDrop(item, action: action) : store.canDrop(id, action: action)
        }
        regions.removeAll { $0.value == nil }
        // Preview panels never participate in hit testing. Other Suye windows,
        // including Settings, prevent tearing off behind an invalid target.
        let hit = NSApp.orderedWindows.first { $0 !== ghost && $0 !== highlight && !$0.ignoresMouseEvents && $0.isVisible && !$0.isMiniaturized && $0.frame.contains(point) }
        if draggingFolder {
            guard let window = hit, window === sourceWindow else { return Proposal() }
            return resolveFolder(id, at: point, in: window, store: store)
        }
        guard let window = hit else {
            if sourceWindow?.frame.insetBy(dx: -14, dy: -14).contains(point) == true { return Proposal() }
            return Proposal(action: .detach, rect: NSRect(x: point.x - 100, y: point.y - 95, width: 230, height: 135), label: tr("松开以新建窗口"), style: "window")
        }
        guard let rawID = window.identifier?.rawValue, let windowID = UUID(uuidString: rawID),
              let state = store.windows.first(where: { $0.id == windowID && !$0.closing && !$0.isQuickLink }) else { return Proposal(window: window) }
        let candidates = frozenRegions.filter { $0.windowID == windowID && $0.window === window }
        let favoriteList = candidates.first(where: { $0.kind == .favoriteArea })?.screenRect
        let favoriteDivider = candidates.first(where: { $0.kind == .favoriteDivider })?.screenRect?.insetBy(dx: 0, dy: -4)
        if !opensResidentCopy, let frame = favoriteList ?? favoriteDivider, (favoriteDivider.map { frame.union($0) } ?? frame).contains(point) {
            if candidates.contains(where: { region in
                guard case .liveFolderContent = region.kind else { return false }
                return region.screenRect?.contains(point) == true
            }) {
                return Proposal(window: window)
            }
            if let header = candidates.first(where: {
                guard case .favoriteFolder = $0.kind else { return false }
                return $0.screenRect?.contains(point) == true
            }), case .favoriteFolder(let folder) = header.kind {
                let action = TabDropAction.favorite(window: windowID, before: nil, folder: folder)
                guard store.canDrop(id, action: action) else { return Proposal(window: window) }
                return Proposal(action: action, window: window, rect: header.screenRect?.insetBy(dx: 2, dy: 1), style: "resident")
            }
            let rows = candidates.compactMap { region -> (id: UUID, folder: UUID?, rect: NSRect)? in
                guard case .favoriteRow(let rowID, let folder) = region.kind, let rect = region.screenRect else { return nil }
                return (rowID, folder, rect)
            }.sorted { $0.rect.midY > $1.rect.midY }
            let folder = rows.first { $0.rect.insetBy(dx: 0, dy: -2).contains(point) }?.folder
            let siblings = rows.filter { $0.id != id && $0.folder == folder }
            let before = siblings.first { point.y > $0.rect.midY }
            let action = TabDropAction.favorite(window: windowID, before: before?.id, folder: folder)
            guard store.canDrop(id, action: action) else { return Proposal(window: window) }
            let y = before?.rect.maxY ?? siblings.last?.rect.minY ?? frame.minY
            let x = (before?.rect.minX ?? siblings.last?.rect.minX ?? frame.minX) + 5
            return Proposal(action: action, window: window, rect: NSRect(x: x, y: y - 1.5, width: max(1, frame.maxX - x - 5), height: 3), style: "line")
        }
        if let area = candidates.first(where: { $0.kind == .residentArea }), let frame = area.screenRect, frame.contains(point) {
            let cells = candidates.compactMap { region -> (ResidentReference, CGRect)? in
                guard case .resident(let item) = region.kind, let rect = region.screenRect else { return nil }
                if item.value == id { return nil }; return (item, rect)
            }
            let insertion = ResidentGridGeometry.insertion(at: point, cells: cells, spacing: store.preferences.values.resolvedResidentSpacing)
            let before = insertion?.before
            guard store.canDropResident(item, in: windowID, before: before) else { return Proposal(window: window) }
            let target = frame.height < 24 ? frame.insetBy(dx: 4, dy: (frame.height - 28) / 2) : frame.insetBy(dx: 4, dy: 4)
            return Proposal(action: .resident(window: windowID, before: before), window: window,
                            rect: insertion?.rect ?? target, label: tr("松开以常驻"), style: insertion == nil ? "resident" : "resident-line")
        }
        if let strip = candidates.first(where: { $0.kind == .horizontalStrip }), let frame = strip.screenRect, frame.contains(point) {
            let rows = candidates.compactMap { region -> (UUID, NSRect)? in
                guard case .horizontalGroup(let first) = region.kind, first != id, let rect = region.screenRect else { return nil }
                return (first, rect)
            }.sorted { $0.1.midX < $1.1.midX }
            let next = rows.first { point.x < $0.1.midX }
            let action = TabDropAction.tab(window: windowID, before: next?.0)
            guard canDrop(action) else { return Proposal(window: window) }
            let x = next?.1.minX ?? rows.last?.1.maxX ?? frame.minX + 6
            return Proposal(action: action, window: window,
                            rect: NSRect(x: x - 1.5, y: frame.minY + 4, width: 3, height: max(1, frame.height - 8)), style: "line")
        }
        if let sidebar = candidates.first(where: { $0.kind == .sidebar }), let frame = sidebar.screenRect, frame.contains(point) {
            if !opensResidentCopy, !store.isResidentTab(id), store.preferences.values.dragSplit,
               !state.showCommand, state.preview == nil {
                for row in candidates {
                    guard case .tabRow(let target) = row.kind, target != id, let bounds = row.screenRect,
                          let edge = TabDropGeometry.sidebarSplitEdge(at: point, in: bounds) else { continue }
                    let action = TabDropAction.split(target: target, edge: edge)
                    if canDrop(action) {
                        return Proposal(action: action, window: window, rect: TabDropGeometry.preview(edge, in: bounds).insetBy(dx: 2, dy: 2), style: "resident")
                    }
                }
            }
            let rows = candidates.compactMap { region -> (UUID, NSRect)? in
                guard case .group(let first) = region.kind, first != id, let rect = region.screenRect else { return nil }; return (first, rect)
            }.sorted { $0.1.midY > $1.1.midY }
            let before = rows.first { point.y > $0.1.midY }
            let next = before?.0
            let y = before?.1.maxY ?? rows.last?.1.minY ?? frame.maxY - 6
            let action = TabDropAction.tab(window: windowID, before: next)
            guard canDrop(action) else { return Proposal(window: window) }
            return Proposal(action: action, window: window, rect: NSRect(x: frame.minX + 5, y: y - 1.5, width: max(1,frame.width - 10), height: 3), style: "line")
        }
        guard !state.showCommand, state.preview == nil else { return Proposal(window: window) }
        func openAsTab(in frame: NSRect) -> Proposal {
            let action = TabDropAction.tab(window: windowID, before: nil)
            guard opensResidentCopy, canDrop(action) else { return Proposal(window: window) }
            return Proposal(action: action, window: window, rect: frame.insetBy(dx: 5, dy: 5), label: tr("松开以新建标签页"))
        }
        if let empty = candidates.first(where: { $0.kind == .emptyPage })?.screenRect, empty.contains(point) {
            return openAsTab(in: empty)
        }
        for region in candidates {
            guard case .pane(let target) = region.kind, opensResidentCopy || target != id, state.presentedLayout?.ids.contains(target) == true,
                  let frame = region.screenRect, frame.contains(point) else { continue }
            let previous = proposal.pane == target ? proposal.edge : nil
            let ordinary = !opensResidentCopy && !store.isResidentTab(id)
            guard let edge = TabDropGeometry.pageSplitEdge(at: point, in: frame, retaining: previous, allowCenter: ordinary) else { return openAsTab(in: frame) }
            let action = TabDropAction.split(target: target, edge: edge)
            let allowed = store.preferences.values.dragSplit && canDrop(action) && TabDropGeometry.fits(edge, in: frame)
            if allowed {
                let center = ordinary && TabDropGeometry.edge(at: point, in: frame, retaining: previous) == nil
                return Proposal(action: action, window: window, rect: TabDropGeometry.preview(edge, in: frame).insetBy(dx: 5, dy: 5),
                                label: center ? tr("松开后在右侧并排") : "", pane: target, edge: edge)
            }
            let label = !store.preferences.values.dragSplit ? tr("拖动分屏已关闭") : !canDrop(action) ? tr("同一窗口的分屏最多四页") : tr("空间不足，请放大窗口或调整分屏")
            return Proposal(window: window, rect: NSRect(x: frame.midX - min(150,frame.width/2-8), y: frame.midY - 24, width: min(300,frame.width-16), height: 48), label: label, style: "unavailable", pane: target, edge: edge)
        }
        return Proposal(window: window)
    }

    private func resolveFolder(_ id: UUID, at point: NSPoint, in window: NSWindow, store: BrowserStore) -> Proposal {
        let candidates = frozenRegions.filter { $0.window === window }
        for region in candidates {
            guard case .favoriteFolder(let target) = region.kind,
                  let rect = region.screenRect, rect.insetBy(dx: 0, dy: -2).contains(point) else { continue }
            let middle = rect.insetBy(dx: 0, dy: rect.height * 0.32)
            if middle.contains(point) {
                let placement = FavoriteFolderPlacement.inside(target)
                guard store.canMoveFavoriteFolder(id, to: placement) else { return Proposal(window: window) }
                return Proposal(folderPlacement: placement, window: window, rect: rect,
                                label: tr("移入目录"), style: "folder")
            }
            let after = point.y < rect.midY
            let placement = FavoriteFolderPlacement.relative(target, after: after)
            guard store.canMoveFavoriteFolder(id, to: placement) else { return Proposal(window: window) }
            var y = rect.maxY
            if after {
                let subtree = store.favoriteFolderSubtree(target)
                let end = candidates.compactMap { child -> CGFloat? in
                    let folderID: UUID?
                    switch child.kind {
                    case .favoriteFolder(let id), .liveFolderContent(let id): folderID = id
                    case .favoriteRow(_, let id): folderID = id
                    default: return nil
                    }
                    guard folderID.flatMap({ subtree[$0] }) != nil else { return nil }
                    return child.screenRect?.minY
                }
                y = end.min() ?? rect.minY
            }
            return Proposal(folderPlacement: placement, window: window,
                            rect: NSRect(x: rect.minX + 5, y: y - 1.5, width: max(1, rect.width - 10), height: 3), style: "line")
        }
        let root = FavoriteFolderPlacement.inside(nil)
        if let divider = candidates.first(where: { $0.kind == .favoriteDivider })?.screenRect,
           divider.insetBy(dx: 0, dy: -4).contains(point), store.canMoveFavoriteFolder(id, to: root) {
            return Proposal(folderPlacement: root, window: window, rect: divider.insetBy(dx: 3, dy: min(0, (divider.height - 24) / 2)),
                            label: tr("移到固定区顶层"), style: "folder")
        }
        return Proposal(window: window)
    }
    private func display(_ proposal: Proposal) {
        guard let rect = proposal.rect else { highlight?.orderOut(nil); return }
        if highlight == nil { highlight = makePanel() }
        let signature = proposal.style + proposal.label
        if signature != highlightSignature {
            highlight?.contentView = NSHostingView(rootView: DropHighlight(style: proposal.style, label: proposal.label)); highlightSignature = signature
        }
        highlight?.appearance = proposal.window?.effectiveAppearance ?? sourceWindow?.effectiveAppearance
        highlight?.setFrame(rect, display: true); highlight?.orderFront(nil)
        ghost?.orderFront(nil)
    }
    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.ignoresMouseEvents = true; panel.hasShadow = false
        panel.level = .floating; panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.fullScreenAuxiliary, .canJoinAllSpaces, .ignoresCycle]
        return panel
    }
    private func place(_ window: NSWindow, at point: NSPoint) {
        let screen = NSScreen.screens.first { $0.frame.contains(point) } ?? window.screen ?? NSScreen.main
        guard let usable = screen?.visibleFrame else { return }
        var rect = window.frame
        rect.size.width = min(rect.width, usable.width); rect.size.height = min(rect.height, usable.height)
        rect.origin.x = min(max(point.x - 110, usable.minX), usable.maxX - rect.width)
        rect.origin.y = min(max(point.y + 80 - rect.height, usable.minY), usable.maxY - rect.height)
        window.setFrame(rect, display: true); window.makeKeyAndOrderFront(nil)
    }
    private func cleanup(animateBack: Bool) {
        let oldGhost = ghost; ghost = nil
        let target = sourceRect
        if animateBack, let oldGhost {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.20
                oldGhost.animator().setFrameOrigin(NSPoint(x: target.minX - self.ghostMargin, y: target.minY - self.ghostMargin)); oldGhost.animator().alphaValue = 0
            } completionHandler: { oldGhost.orderOut(nil) }
        } else if let oldGhost {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.10
                oldGhost.animator().alphaValue = 0
            } completionHandler: { oldGhost.orderOut(nil) }
        }
        highlight?.orderOut(nil); highlight = nil; highlightSignature = ""
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }; keyMonitor = nil
        raiseTask?.cancel(); raiseTask = nil; hoverWindow = nil
        if cursorPushed { NSCursor.pop(); cursorPushed = false }
        retainedSource = nil; frozenRegions = []
        store?.dragPreview = nil; store?.draggingID = nil; store?.draggingShortcutID = nil; draggingShortcut = false; draggingFolder = false; opensResidentCopy = false; store = nil; sourceWindow = nil; draggedID = nil; proposal = Proposal()
    }
}
private struct DragGhost: View {
    let title: String
    var body: some View {
        HStack(spacing: 8) { Image(systemName: "globe").foregroundStyle(.secondary); Text(title).lineLimit(1); Spacer(minLength: 0) }
            .font(.system(size: 12)).padding(.horizontal, 11).frame(height: 34)
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.primary.opacity(0.14))).padding(1)
    }
}
private struct DropHighlight: View {
    let style: String
    let label: String
    var body: some View {
        if style == "line" || style == "resident-line" { Capsule().fill(SuyeStyle.accent) }
        else if style == "unavailable" { Text(label).font(.system(size: 12)).padding(10).frame(maxWidth: .infinity, maxHeight: .infinity).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8)) }
        else {
            ZStack {
                RoundedRectangle(cornerRadius: 9).fill(SuyeStyle.accent.opacity(0.19))
                RoundedRectangle(cornerRadius: 9).strokeBorder(SuyeStyle.accent.opacity(0.85), lineWidth: 1.5)
                if style == "window" { Label(label, systemImage: "macwindow").font(.system(size: 12)).padding(10).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6)) }
                if style == "folder" || (style == "split" && !label.isEmpty) {
                    Text(label).font(.system(size: 11, weight: .medium)).lineLimit(1)
                        .padding(.horizontal, 8).padding(.vertical, 3).background(.regularMaterial, in: Capsule())
                }
            }.padding(1)
        }
    }
}
