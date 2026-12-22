import SwiftUI

struct DuplicateTabMatch {
    let keeper: UUID
    let url: String
}

enum TabClearAge: CaseIterable {
    case hour, threeHours, sixHours, day, week, month, all

    var title: String {
        switch self {
        case .hour: return "1 小时以前"
        case .threeHours: return "3 小时以前"
        case .sixHours: return "6 小时以前"
        case .day: return "1 天以前"
        case .week: return "7 天以前"
        case .month: return "30 天以前"
        case .all: return "所有普通标签"
        }
    }

    func cutoff(from now: Date) -> Date? {
        switch self {
        case .hour: return now.addingTimeInterval(-3_600)
        case .threeHours: return now.addingTimeInterval(-3 * 3_600)
        case .sixHours: return now.addingTimeInterval(-6 * 3_600)
        case .day: return now.addingTimeInterval(-86_400)
        case .week: return now.addingTimeInterval(-7 * 86_400)
        case .month: return now.addingTimeInterval(-30 * 86_400)
        case .all: return nil
        }
    }
}

// Requests are serialized so each page gets its own Chromium beforeunload decision.
final class PendingTabClear {
    let id = UUID()
    let window: SavedWindow
    var remaining: [UUID]
    var current: UUID?
    var keepRecovery = true
    let duplicateMatches: [UUID: DuplicateTabMatch]?
    var isDeduplication: Bool { duplicateMatches != nil }
    init(window: BrowserWindowState, ids: [UUID], duplicateMatches: [UUID: DuplicateTabMatch]? = nil) {
        self.window = window.snapshot; remaining = ids; self.duplicateMatches = duplicateMatches
    }
}

extension BrowserStore {
    func canArchiveTab(_ tab: BrowserTab, in window: BrowserWindowState) -> Bool {
        !isPrivate && !isQuitting && !window.closing && owner(of: tab.id) === window &&
        !isResidentTab(tab.id) && !tab.pendingArchive && !tab.pendingSuspend && tab.url != "about:blank" &&
        window.groups.contains(.page(tab.id)) && pendingTabClears[window.id] == nil
    }
    func archiveTab(_ tab: BrowserTab, in window: BrowserWindowState) {
        guard canArchiveTab(tab, in: window) else { return }
        tab.pendingArchive = true
        close(tab.id)
    }
    func recordArchive(_ tab: SavedTab, date: Date, recoveryID: UUID) {
        archivedTabs.append(ArchivedTab(tab: tab, date: date, recoveryID: recoveryID))
        if archivedTabs.count > 500 { archivedTabs.removeFirst(archivedTabs.count - 500) }
    }
    func archiveInactiveTabs(now: Date = Date()) {
        guard !isPrivate, !isQuitting, draggingID == nil, draggingShortcutID == nil,
              let interval = preferences.values.browsing.archiveInterval.seconds else { return }
        let cutoff = now.addingTimeInterval(-interval)
        for window in windows where window.library == nil {
            let visibleIDs = Set(window.currentLayout?.ids ?? [])
            let candidates = window.ids.compactMap { tabs[$0] }.filter {
                // A live renderer may still hold form state, audio or background work.
                $0.web == nil && !visibleIDs.contains($0.id) && $0.lastUsedAt <= cutoff && canArchiveTab($0, in: window)
            }
            for tab in candidates { archiveTab(tab, in: window) }
        }
    }
    func restoreArchivedTab(_ id: UUID, in window: BrowserWindowState) {
        guard !isPrivate, !isQuitting, !window.closing, windows.contains(where: { $0 === window }),
              let index = archivedTabs.firstIndex(where: { $0.id == id }) else { return }
        let archived = archivedTabs[index]
        if let recoveryID = archived.recoveryID,
           closedTabs.contains(where: { $0.id == recoveryID }) ||
           clearedTabBatches.contains(where: { $0.entries.contains { $0.id == recoveryID } }) {
            restoreClosedTab(in: window, entryID: recoveryID)
            return
        }
        let saved = archivedTabs.remove(at: index).tab
        newTab(url: saved.url, in: window)
        if let id = window.active, let tab = tabs[id] {
            tab.title = saved.title
            tab.customTitle = saved.customTitle
            tab.customIcon = saved.customIcon
            tab.contentColorHex = saved.contentColorHex
            tab.isResidentCopy = saved.openedFromResidentDrag == true
        }
        scheduleSave()
    }
    func forgetArchivedTab(_ id: UUID) {
        archivedTabs.removeAll { $0.id == id }
        scheduleSave()
    }

    func ordinaryTabIDs(in window: BrowserWindowState) -> [UUID] {
        window.ids.filter { tabs[$0] != nil && tabs[$0]?.favoriteID == nil && !isResidentTab($0) }
    }
    func deduplicationTabIDs(in window: BrowserWindowState) -> [UUID] {
        let singletons = Set(window.groups.filter { $0.ids.count == 1 }.flatMap(\.ids))
        return ordinaryTabIDs(in: window).filter {
            singletons.contains($0) && tabs[$0]?.pendingSuspend == false && tabs[$0]?.url.isEmpty == false && tabs[$0]?.url != "about:blank"
        }
    }
    func duplicateTabMatches(in window: BrowserWindowState) -> [UUID: DuplicateTabMatch] {
        let eligible = deduplicationTabIDs(in: window), allowed = Set(eligible)
        var visited = Set<UUID>(), keepers: [String: UUID] = [:], matches: [UUID: DuplicateTabMatch] = [:]
        // Active first, then most recently selected; sidebar order is a stable fallback.
        for id in (window.active.map { [$0] } ?? []) + window.recentIDs + eligible where allowed.contains(id) && visited.insert(id).inserted {
            guard let url = tabs[id]?.url else { continue }
            if let keeper = keepers[url] { matches[id] = DuplicateTabMatch(keeper: keeper, url: url) }
            else { keepers[url] = id }
        }
        return matches
    }
    func deduplicateTabs(in window: BrowserWindowState, confirmed: [UUID: DuplicateTabMatch]? = nil) {
        guard !isQuitting, !window.closing, windows.contains(where: { $0 === window }),
              pendingTabClears[window.id] == nil, draggingID == nil, draggingShortcutID == nil else { return }
        let matches = confirmed ?? duplicateTabMatches(in: window)
        let closing = Set(matches.keys)
        guard matches.values.allSatisfy({ !closing.contains($0.keeper) }) else { return }
        if let active = window.active, let match = matches[active] {
            let eligible = Set(deduplicationTabIDs(in: window))
            guard eligible.contains(active), eligible.contains(match.keeper), tabs[active]?.url == match.url,
                  tabs[match.keeper]?.url == match.url else { return }
            selectTab(match.keeper, resetResidentOnOpen: false)
        }
        guard !matches.isEmpty else { window.showTransientNotice(tr("没有重复标签")); return }
        window.transientNoticeTask?.cancel(); window.transientNotice = nil
        window.clearConfirmationTask?.cancel(); window.clearConfirmationBatchID = nil
        pendingTabClears[window.id] = PendingTabClear(window: window, ids: window.ids.filter { matches[$0] != nil }, duplicateMatches: matches)
        advanceTabClear(in: window.id)
    }
    func ordinaryTabIDs(in window: BrowserWindowState, olderThan age: TabClearAge, now: Date = Date()) -> [UUID] {
        let ids = ordinaryTabIDs(in: window)
        guard let cutoff = age.cutoff(from: now) else { return ids }
        let visible = Set(window.currentLayout?.ids ?? [])
        return ids.filter { id in
            !visible.contains(id) && tabs[id].map { $0.lastUsedAt <= cutoff } == true
        }
    }
    func clearOrdinaryTabs(in window: BrowserWindowState, olderThan age: TabClearAge = .all) {
        clearTabs(in: window, matching: Set(ordinaryTabIDs(in: window, olderThan: age)))
    }
    func clearTabs(in window: BrowserWindowState, matching selected: Set<UUID>) {
        guard !isQuitting, !window.closing, windows.contains(where: { $0 === window }),
              pendingTabClears[window.id] == nil, draggingID == nil, draggingShortcutID == nil else { return }
        let ids = ordinaryTabIDs(in: window).filter { selected.contains($0) }
        guard !ids.isEmpty else { return }
        window.transientNoticeTask?.cancel(); window.transientNotice = nil
        window.clearConfirmationTask?.cancel(); window.clearConfirmationBatchID = nil
        pendingTabClears[window.id] = PendingTabClear(window: window, ids: ids)
        advanceTabClear(in: window.id)
    }
    func advanceTabClear(in windowID: UUID) {
        guard let operation = pendingTabClears[windowID], operation.current == nil else { return }
        guard !isQuitting, let window = windows.first(where: { $0.id == windowID && !$0.closing }) else {
            pendingTabClears.removeValue(forKey: windowID); return
        }
        while !operation.remaining.isEmpty {
            let id = operation.remaining.removeFirst()
            // A page moved or pinned while an earlier page was asking to close is excluded.
            guard owner(of: id) === window, let tab = tabs[id], tab.favoriteID == nil, !isResidentTab(id), !tab.pendingSuspend else { continue }
            if let matches = operation.duplicateMatches {
                let eligible = Set(deduplicationTabIDs(in: window))
                guard let match = matches[id], eligible.contains(id), eligible.contains(match.keeper), window.active != id,
                      tab.url == match.url, tabs[match.keeper]?.url == match.url else { continue }
            }
            operation.current = id
            close(id)
            return
        }
        pendingTabClears.removeValue(forKey: windowID)
        if let batch = clearedTabBatches.first(where: { $0.id == operation.id }), !batch.entries.isEmpty {
            window.clearConfirmationBatchID = batch.id
            let task = DispatchWorkItem { [weak window] in window?.clearConfirmationBatchID = nil }
            window.clearConfirmationTask = task
            DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: task)
        } else if operation.isDeduplication && operation.keepRecovery {
            window.showTransientNotice(tr("未关闭重复标签"))
        }
        scheduleSave()
    }
    func recordClearedTab(_ tab: BrowserTab) -> ClosedTab? {
        guard !isQuitting, let operation = pendingTabClears.values.first(where: { $0.current == tab.id }),
              operation.keepRecovery, let index = operation.window.groups.firstIndex(where: { $0.ids.contains(tab.id) }) else { return nil }
        let entry = ClosedTab(tab: tab.snapshot, windowID: operation.window.id, layout: operation.window.groups[index], index: index)
        if let batch = clearedTabBatches.firstIndex(where: { $0.id == operation.id }) {
            clearedTabBatches[batch].entries.append(entry)
        } else {
            // Retain the complete latest batch for each window, independently of the 30-tab list.
            clearedTabBatches.removeAll { $0.window.id == operation.window.id && $0.isDeduplication == operation.isDeduplication }
            clearedTabBatches.append(ClearedTabsBatch(id: operation.id, window: operation.window, entries: [entry], deduplicated: operation.isDeduplication))
        }
        return entry
    }
    func finishTabClearRequest(_ id: UUID) {
        guard let operation = pendingTabClears.values.first(where: { $0.current == id }) else { return }
        operation.current = nil
        let windowID = operation.window.id
        DispatchQueue.main.async { [weak self] in self?.advanceTabClear(in: windowID) }
    }
    func clearedBatch(in window: BrowserWindowState, deduplicated: Bool = false) -> ClearedTabsBatch? {
        // An orphaned batch is recoverable from a new window after its original window closes.
        clearedTabBatches.last { $0.window.id == window.id && $0.isDeduplication == deduplicated }
            ?? clearedTabBatches.last { batch in batch.isDeduplication == deduplicated && !windows.contains { $0.id == batch.window.id && !$0.closing } }
    }
    func canRestoreClearedTabs(in window: BrowserWindowState, deduplicated: Bool = false) -> Bool {
        guard let batch = clearedBatch(in: window, deduplicated: deduplicated) else { return false }
        return pendingTabClears[batch.window.id] == nil && pendingTabClears[window.id] == nil
    }
    func forgetClearedEntry(_ id: UUID) {
        for index in clearedTabBatches.indices { clearedTabBatches[index].entries.removeAll { $0.id == id } }
        clearedTabBatches.removeAll { $0.entries.isEmpty }
    }
    func restoreClearedTabs(in window: BrowserWindowState, deduplicated: Bool = false) {
        guard !isQuitting, !window.closing, windows.contains(where: { $0 === window }), canRestoreClearedTabs(in: window, deduplicated: deduplicated),
              let batch = clearedBatch(in: window, deduplicated: deduplicated) else { return }
        clearedTabBatches.removeAll { $0.id == batch.id }
        let entryIDs = Set(batch.entries.map(\.id))
        closedTabs.removeAll { entryIDs.contains($0.id) }
        archivedTabs.removeAll { $0.recoveryID.map(entryIDs.contains) == true }
        var replacements: [UUID: UUID] = [:]
        for entry in batch.entries {
            let saved = entry.tab, tab = BrowserTab(url: saved.url, title: saved.title)
            tab.isResidentCopy = saved.openedFromResidentDrag == true
            tab.store = self; tab.customTitle = saved.customTitle; tab.customIcon = saved.customIcon; tab.contentColorHex = saved.contentColorHex
            tabs[tab.id] = tab; replacements[saved.id] = tab.id
        }
        let restoredIDs = Set(replacements.keys)
        for (index, original) in batch.window.groups.enumerated() where original.ids.contains(where: restoredIDs.contains) {
            let remaining = restoredIDs.reduce(Optional(original)) { $0?.removing($1) }
            let matching = window.id == batch.window.id ? remaining.flatMap { window.groups.firstIndex(of: $0) } : nil
            // Only merge with an unchanged surviving group. User rearrangements take precedence.
            let allowed = matching == nil ? restoredIDs : Set(original.ids)
            guard var layout = original.ids.filter({ !allowed.contains($0) }).reduce(Optional(original), { $0?.removing($1) }) else { continue }
            for (old, new) in replacements { layout = layout.replacing(old, with: new) }
            if let matching { window.groups[matching] = layout }
            else { window.groups.insert(layout, at: min(index, window.groups.count)) }
            if layout.ids.count == original.ids.count {
                for (key, fraction) in batch.window.splitFractions ?? [:] where original.storageKey.contains(key) {
                    var updated = key
                    for (old, new) in replacements { updated = updated.replacingOccurrences(of: old.uuidString, with: new.uuidString) }
                    window.splitFractions[updated] = fraction
                }
            }
        }
        window.clearConfirmationTask?.cancel(); window.clearConfirmationBatchID = nil
        window.showCommand = false
        if let active = batch.window.active.flatMap({ replacements[$0] }) ?? batch.entries.first.flatMap({ replacements[$0.tab.id] }) { selectTab(active) }
        scheduleSave()
    }
}

struct ClearTabsConfirmationToast: View {
    let count: Int
    var deduplicated = false
    var undo: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Text(String(format: tr(deduplicated ? "已关闭 %ld 个重复标签" : "已清理 %ld 个标签"), count))
            Button(tr("撤销"), action: undo).buttonStyle(.plain).fontWeight(.semibold)
        }
        .font(.system(size: 12, weight: .medium))
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.primary.opacity(0.08)))
        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
    }
}
