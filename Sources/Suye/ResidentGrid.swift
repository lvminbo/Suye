import SwiftUI
import UniformTypeIdentifiers
import ImageIO

struct ResidentGrid: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var window: BrowserWindowState
    let width: CGFloat
    var maximumHeight: Double = 224
    var importData: () -> Void
    @EnvironmentObject private var preferences: Preferences
    @State private var editing: ResidentReference?
    @State private var hoveredItem: ResidentReference?
    @State private var pressedItem: ResidentReference?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var items: [ResidentReference] {
        var result = store.residentItems
        if let preview = store.dragPreview, case .resident(let windowID, let before) = preview.action, windowID == window.id {
            result.removeAll { $0 == preview.item }
            let index = before.flatMap { result.firstIndex(of: $0) } ?? result.count
            result.insert(preview.item, at: index)
        }
        return result
    }
    var body: some View {
        let items = self.items
        let gap = preferences.values.resolvedResidentSpacing
        let grid = ResidentGridGeometry(width: width, height: preferences.values.resolvedResidentHeight, spacing: gap)
        let size = grid.cellHeight
        let rows = max(1, (items.count + grid.columns - 1) / grid.columns)
        let height = CGFloat(rows) * (size + gap) - gap
        ScrollView(.vertical, showsIndicators: height > maximumHeight) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gap), count: grid.columns), spacing: gap) {
                ForEach(items) { item in
                    switch item {
                    case .shortcut(let id):
                        if let shortcut = store.shortcuts.first(where: { $0.id == id }) {
                            if let tab = store.shortcutTab(shortcut) {
                                ResidentShortcutTile(shortcut: shortcut, tab: tab, store: store, window: window, size: size, menu: { menu(item) })
                            } else {
                                tile(item, title: shortcut.title + " — " + tr("未打开"), size: size, selected: false) {
                                    ResidentShortcutIcon(shortcut: shortcut, size: min(20, size * 0.44))
                                } open: { store.openShortcut(shortcut, in: window) }
                            }
                        }
                    case .tab(let id):
                        if let tab = store.tabs[id] {
                            ResidentTabTile(tab: tab, store: store, window: window, size: size, menu: { menu(item) })
                        }
                    }
                }
            }
        }.frame(height: min(height, maximumHeight))
            .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.87), value: items)
            .background { TabDropAnchor(kind: .residentArea, windowID: window.id) }
            .sheet(item: $editing) { item in ResidentEditor(store: store, item: item) }
    }
    private func tile<Icon: View>(_ item: ResidentReference, title: String, size: CGFloat, selected: Bool, @ViewBuilder icon: () -> Icon, open: @escaping () -> Void) -> some View {
        let visual = AnyView(icon().frame(maxWidth: .infinity).frame(height: size).modifier(ShortcutSurface(selected: selected, hoveredOverride: hoveredItem == item, pressed: pressedItem == item)))
        return visual.opacity(store.draggingShortcutID == item.value ? 0 : 1)
            .overlay {
                NativeTabDrag(id: item.value, title: title, store: store, isShortcut: true, allowsHoverPreview: true, preview: visual, menuProvider: { menu(item) }, hoverChanged: { inside in
                    if inside { hoveredItem = item } else if hoveredItem == item { hoveredItem = nil }
                }, pressChanged: { down in
                    if down { pressedItem = item } else if pressedItem == item { pressedItem = nil }
                }, onSelect: open).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background { if store.draggingShortcutID == item.value { DragPlaceholder(radius: 8) } }
            .background { TabDropAnchor(kind: .resident(item), windowID: window.id) }
            .help(title)
    }
    private func menu(_ item: ResidentReference) -> NSMenu {
        let menu = NSMenu()
        if !store.isPrivate {
            menu.addItem(ActionMenuItem(tr("导入浏览器资料…"), handler: importData))
            menu.addItem(.separator())
        }
        menu.addItem(ActionMenuItem(tr("编辑名称与图标…")) { editing = item })
        let items = store.residentItems, index = items.firstIndex(of: item)
        let earlier = ActionMenuItem(tr("向前移动")) { store.moveResident(item, by: -1, in: window) }
        earlier.isEnabled = index.map { $0 > 0 } ?? false; menu.addItem(earlier)
        let later = ActionMenuItem(tr("向后移动")) { store.moveResident(item, by: 1, in: window) }
        later.isEnabled = index.map { $0 + 1 < items.count } ?? false; menu.addItem(later)
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem(tr("在新标签页打开固定网址")) { store.openResidentAddressInNewTab(item, in: window) })
        if case .tab(let id) = item, let tab = store.tabs[id] {
            TabActions.appendPinnedAddressItems(to: menu, tab: tab, store: store)
            TabActions.appendFavoriteFolderItems(to: menu, tab: tab, store: store, window: window)
            if store.owner(of: id) != nil {
                menu.addItem(ActionMenuItem(tr(tab.muted ? "取消静音" : "静音标签")) { tab.toggleMute() })
            }
            if !tab.suspended { menu.addItem(ActionMenuItem(tr("关闭网页")) { store.close(id) }) }
            menu.addItem(ActionMenuItem(tr("移出常驻区")) { store.removeResident(item) })
        } else {
            if case .shortcut(let id) = item, let shortcut = store.shortcuts.first(where: { $0.id == id }), let tab = store.shortcutTab(shortcut) {
                TabActions.appendPinnedAddressItems(to: menu, tab: tab, store: store)
                menu.addItem(ActionMenuItem(tr("关闭网页")) { store.close(tab.id) })
            }
            menu.addItem(ActionMenuItem(tr("移除常用网站")) { store.removeResident(item) })
        }
        return menu
    }
}
private struct ResidentShortcutTile: View {
    let shortcut: BrowserShortcut
    @ObservedObject var tab: BrowserTab
    @ObservedObject var store: BrowserStore
    @ObservedObject var window: BrowserWindowState
    let size: CGFloat
    var menu: () -> NSMenu
    @State private var hovered = false
    @State private var pressed = false
    var body: some View {
        let selected = window.active == tab.id
        let label = shortcut.title + " — " + tr(selected ? "当前网页" : "已打开")
        let pageColor = store.preferences.values.browsing.enabled(.tabPageColor) ? tab.contentColorHex : nil
        let visual = AnyView(ResidentShortcutIcon(shortcut: shortcut, pageIcon: tab.residentSiteIcon, size: min(20, size * 0.44))
            .frame(maxWidth: .infinity).frame(height: size)
            .modifier(ShortcutSurface(selected: selected, pageColor: pageColor, hoveredOverride: hovered, pressed: pressed))
            .overlay(alignment: .bottom) { ResidentOpenIndicator(pageColor: pageColor).padding(.bottom, 4) })
        return visual.opacity(store.draggingShortcutID == shortcut.id ? 0 : 1)
            .overlay {
                NativeTabDrag(id: shortcut.id, title: label, store: store, isShortcut: true, allowsHoverPreview: true, hoverPreviewActive: hovered, preview: visual,
                              middleClick: { if store.preferences.values.browsing.enabled(.middleClickClose) { store.close(tab.id) } },
                              menuProvider: menu, hoverChanged: { hovered = $0 }, pressChanged: { pressed = $0 },
                              selectWithModifiers: { store.openShortcut(shortcut, in: window, returnToEntry: $0.contains(.command)) },
                              onSelect: { store.openShortcut(shortcut, in: window) }).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background { if store.draggingShortcutID == shortcut.id { DragPlaceholder(radius: 8) } }
            .background { TabDropAnchor(kind: .resident(.shortcut(shortcut.id)), windowID: window.id) }
            .onHover { hovered = $0 }
    }
}
private struct ResidentOpenIndicator: View {
    var pageColor: String?
    var body: some View {
        Circle().fill(TabPagePalette(pageColor)?.foreground ?? Color.primary).frame(width: 4, height: 4)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}
private struct ResidentTabTile: View {
    @ObservedObject var tab: BrowserTab
    @ObservedObject var store: BrowserStore
    @ObservedObject var window: BrowserWindowState
    let size: CGFloat
    var menu: () -> NSMenu
    @State private var hovered = false
    @State private var pressed = false
    var body: some View {
        let visual = AnyView(Group {
            let iconSize = min(20, size * 0.44)
            if let custom = tab.customIcon { ResidentIconView(icon: custom, size: iconSize) }
            else { TabIcon(tab: tab, size: iconSize, usesResidentAddress: true) }
        }.frame(maxWidth: .infinity).frame(height: size).modifier(ShortcutSurface(selected: window.active == tab.id, pageColor: store.preferences.values.browsing.enabled(.tabPageColor) ? tab.contentColorHex : nil, hoveredOverride: hovered, pressed: pressed))
            .overlay(alignment: .bottom) {
                if !tab.suspended { ResidentOpenIndicator(pageColor: store.preferences.values.browsing.enabled(.tabPageColor) ? tab.contentColorHex : nil).padding(.bottom, 4) }
            }.overlay(alignment: .topTrailing) {
                TabMediaIcon(tab: tab, badge: true).padding(3)
            })
        return visual.opacity(store.draggingID == tab.id ? 0 : 1)
            .overlay {
                NativeTabDrag(id: tab.id, title: tab.displayTitle, store: store, opensResidentCopy: true,
                              allowsHoverPreview: true, hoverPreviewActive: hovered, preview: visual,
                              middleClick: { if !tab.suspended { store.closeFromInteraction(tab.id, middle: true) } },
                              menuProvider: menu, hoverChanged: { hovered = $0 }, pressChanged: { pressed = $0 },
                              selectWithModifiers: { store.openResidentTab(tab.id, in: window, returnToEntry: $0.contains(.command)) },
                              accessibilityValue: tab.mediaStatus,
                              onSelect: { store.openResidentTab(tab.id, in: window) }).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background { if store.draggingID == tab.id { DragPlaceholder(radius: 8) } }
            .background { TabDropAnchor(kind: .resident(.tab(tab.id)), windowID: window.id) }
            .onHover { hovered = $0 }
    }
}
// Keep the website's artwork and colors; custom icons remain an explicit override.
struct ResidentShortcutIcon: View {
    let shortcut: BrowserShortcut
    var pageIcon: NSImage? = nil
    let size: CGFloat
    var body: some View {
        Group {
            if let custom = shortcut.customIcon { ResidentIconView(icon: custom, size: size) }
            else if let pageIcon { Image(nsImage: pageIcon).renderingMode(.original).resizable().scaledToFit().frame(width: size, height: size) }
            else { WebsiteIcon(url: shortcut.url, size: size, fallback: .tab(shortcut.url)) }
        }.frame(width: size * 1.35, height: size * 1.35)
    }
}
struct ResidentIconView: View {
    let icon: ResidentIcon
    var size: CGFloat
    var body: some View {
        Group {
            switch icon {
            case .symbol(let symbol): Image(systemName: symbol).font(.system(size: size * 0.85, weight: .regular))
            case .text(let value): Text(value).font(.system(size: value.count > 2 ? size * 0.65 : size, weight: .medium, design: value == "W" ? .serif : .default)).lineLimit(1).minimumScaleFactor(0.5)
            case .image(let data):
                if let image = NSImage(data: data) { Image(nsImage: image).renderingMode(.original).resizable().scaledToFit() }
                else { Image(systemName: "globe") }
            }
        }.frame(width: size * 1.35, height: size * 1.35).foregroundStyle(.primary.opacity(0.85))
    }
}
struct ResidentEditor: View {
    @ObservedObject var store: BrowserStore
    let item: ResidentReference
    @State private var name: String
    @State private var icon: ResidentIcon?
    @State private var textIcon = ""
    @State private var error = ""
    @State private var restoredTitle: String?
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss
    init(store: BrowserStore, item: ResidentReference) {
        self.store = store; self.item = item
        _name = State(initialValue: store.residentTitle(item)); _icon = State(initialValue: store.residentIcon(item))
        if case .text(let text) = store.residentIcon(item) { _textIcon = State(initialValue: text) }
    }
    private let symbols = [("globe", "地球"), ("star.fill", "星标"), ("heart.fill", "爱心"), ("house.fill", "主页"), ("book.closed.fill", "书本"), ("briefcase.fill", "公文包"), ("chevron.left.forwardslash.chevron.right", "代码"), ("bolt.fill", "闪电"), ("music.note", "音乐"), ("play.rectangle.fill", "视频"), ("sparkles", "星芒"), ("leaf.fill", "树叶")]
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(tr("编辑常驻项目")).font(.title2)
            HStack(spacing: 18) {
                editorPreview.frame(width: 66, height: 66).modifier(ShortcutSurface())
                VStack(alignment: .leading, spacing: 6) {
                    Text(tr("名称")).font(.caption).foregroundStyle(.secondary)
                    TextField(tr("名称"), text: $name).textFieldStyle(.roundedBorder).focused($focused)
                }
            }
            Text(tr("图标")).font(.headline)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 8) {
                ForEach(symbols, id: \.0) { entry in
                    let symbol = entry.0
                    Button { icon = .symbol(symbol) } label: {
                        Image(systemName: symbol).font(.system(size: 18)).frame(maxWidth: .infinity).frame(height: 38)
                            .background(icon == .symbol(symbol) ? SuyeStyle.selected : .clear, in: RoundedRectangle(cornerRadius: 7))
                            .contentShape(RoundedRectangle(cornerRadius: 7))
                    }.buttonStyle(.plain).accessibilityLabel(tr("选择图标") + ": " + tr(entry.1)).help(tr(entry.1))
                }
            }
            HStack {
                TextField(tr("输入表情或文字"), text: $textIcon).textFieldStyle(.roundedBorder)
                    .onChange(of: textIcon) { _, text in
                        let value = String(text.prefix(4)); if text != value { textIcon = value }
                        if !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { icon = .text(value) }
                    }
                Button(tr("选择图片…"), action: chooseImage)
            }
            HStack {
                Button(tr("恢复默认图标")) { icon = nil; textIcon = "" }
                if case .tab = item { Button(tr("恢复网页标题")) { if case .tab(let id) = item, let tab = store.tabs[id] { name = tab.title.isEmpty ? tab.domain : tab.title; restoredTitle = name } } }
            }
            if !error.isEmpty { Text(tr(error)).font(.caption).foregroundStyle(.red) }
            HStack {
                Spacer(); Button(tr("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr("保存")) {
                    if store.editResident(item, title: name, icon: icon) {
                        if restoredTitle == name, case .tab(let id) = item { store.renameTab(id, to: "") }
                        dismiss()
                    }
                    else { error = "此项目已不可用，请重新打开。" }
                }.keyboardShortcut(.defaultAction).disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(24).frame(width: 400).onAppear { focused = true }
    }
    @ViewBuilder private var editorPreview: some View {
        if let icon { ResidentIconView(icon: icon, size: 32) }
        else if case .tab(let id) = item, let tab = store.tabs[id] { TabIcon(tab: tab, size: 32) }
        else if case .shortcut(let id) = item, let shortcut = store.shortcuts.first(where: { $0.id == id }) {
            WebsiteIcon(url: shortcut.url, size: 32, fallback: .tab(shortcut.url))
        }
    }
    private func chooseImage() {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff]; panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 128, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary),
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]), data.count <= 512 * 1024 else { error = "无法读取这张图片，请选择其他图片。"; return }
        icon = .image(data); error = ""
    }
}

struct SidebarResizeHandle: NSViewRepresentable {
    let width: Double
    var resize: (Double, Bool) -> Void
    var commit: (Double, Bool) -> Void
    var cancel: () -> Void
    func makeNSView(context: Context) -> Handle { let view = Handle(); updateNSView(view, context: context); return view }
    func updateNSView(_ view: Handle, context: Context) { view.width = width; view.resize = resize; view.commit = commit; view.cancel = cancel; view.setAccessibilityLabel(tr("调整侧栏宽度")); view.setAccessibilityRole(.splitter) }
    final class Handle: NSView {
        var width = 252.0
        var resize: ((Double, Bool) -> Void)?
        var commit: ((Double, Bool) -> Void)?
        var cancel: (() -> Void)?
        private var startX: CGFloat?
        private var original = 252.0
        private var dragging = false
        override var acceptsFirstResponder: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
        override func mouseDown(with event: NSEvent) {
            startX = event.locationInWindow.x
            original = width
            dragging = false
        }
        override func mouseDragged(with event: NSEvent) { updateResize(at: event.locationInWindow.x, finished: false) }
        override func mouseUp(with event: NSEvent) {
            updateResize(at: event.locationInWindow.x, finished: true)
            startX = nil
        }
        private func updateResize(at x: CGFloat, finished: Bool) {
            guard let startX else { return }
            let offset = x - startX
            if !dragging {
                guard !finished, abs(offset) >= 4 else { return }
                dragging = true
                window?.makeFirstResponder(self)
            }
            let proposed = original + offset
            let adjusted = min(360, max(210, proposed))
            let collapsed = proposed <= 160
            if finished {
                dragging = false
                resize?(adjusted, collapsed)
                commit?(adjusted, collapsed)
            } else {
                resize?(adjusted, collapsed)
            }
        }
        override func keyDown(with event: NSEvent) {
            if dragging && event.keyCode == 53 { startX = nil; dragging = false; cancel?() }
            else if !dragging && (event.keyCode == 123 || event.keyCode == 124) { commit?(min(360, max(210, width + (event.keyCode == 123 ? -2 : 2))), false) }
            else { super.keyDown(with: event) }
        }
    }
}
