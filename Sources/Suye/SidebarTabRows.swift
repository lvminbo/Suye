import Foundation

struct TabInactivity: Equatable {
    let days: Int
    let collected: Bool
    var deeplyFaded: Bool { days >= 3 }
    var age: String { days == 1 ? tr("1 天前") : String(format: tr("%lld 天前"), Int64(days)) }
    var lastViewed: String { String(format: tr("上次查看于 %@"), age) }
}

enum SidebarTabRow: Identifiable {
    enum ID: Hashable {
        case collection(UUID)
        case page(UUID?)
        case inactive
    }
    case collection(TabCollection)
    case page(PageLayout, TabInactivity?)
    case inactive([UUID])

    var id: ID {
        switch self {
        case .collection(let group): return .collection(group.id)
        case .page(let layout, _): return .page(layout.ids.first)
        case .inactive: return .inactive
        }
    }
    var pageIDs: [UUID] {
        if case .page(let layout, _) = self { return layout.ids }
        return []
    }
}

extension BrowserStore {
    // Only the presentation changes. The window's layouts remain the source of
    // truth for search, tab switching, drag transactions and session recovery.
    func sidebarTabRows(in window: BrowserWindowState, layouts: [PageLayout]? = nil,
                        iconsOnly: Bool = false, now: Date = Date()) -> [SidebarTabRow] {
        let mode = preferences.values.browsing.inactiveTabMode
        var memberships: [UUID: TabCollection] = [:]
        for group in tabCollections(in: window) {
            for id in group.members { memberships[id] = group }
        }
        var seen = Set<UUID>()
        var rows: [SidebarTabRow] = []
        var collected: [(UUID, TabInactivity)] = []
        for layout in layouts ?? window.groups {
            let ids = layout.ids
            let group = ids.first.flatMap { memberships[$0] }
            if !iconsOnly, let group, ids.allSatisfy({ memberships[$0]?.id == group.id }) {
                if seen.insert(group.id).inserted { rows.append(.collection(group)) }
                if group.collapsed { continue }
            }
            guard mode != .off, case .page(let id) = layout, id != window.active,
                  let tab = tabs[id], tab.favoriteID == nil, !isResidentTab(id),
                  !tab.playingMedia, window.sidebarPausedTab != id, window.previewSourceID != id,
                  !(draggingID == id && dragPreview != nil) else {
                rows.append(.page(layout, nil))
                continue
            }
            let elapsed = now.timeIntervalSince(tab.lastUsedAt)
            guard elapsed >= 86_400, let days = Int(exactly: (elapsed / 86_400).rounded(.down)),
                  tab.web?.capturingMedia != true else {
                rows.append(.page(layout, nil))
                continue
            }
            let fold = mode == .fold && days >= 7 && group == nil &&
                (window.inactiveTabsExpanded || !window.selectedSidebarTabs.contains(id))
            let inactivity = TabInactivity(days: days, collected: fold)
            if fold { collected.append((id, inactivity)) }
            else { rows.append(.page(layout, inactivity)) }
        }
        if !collected.isEmpty {
            rows.append(.inactive(collected.map(\.0)))
            if window.inactiveTabsExpanded {
                rows += collected.map { .page(.page($0.0), $0.1) }
            }
        }
        return rows
    }
}
