import Foundation

extension BrowserStore {
    func startBookmarkService() {
        bookmarkService.onSnapshot = { [weak self] rows in
            guard let self else { return }
            self.bookmarks = rows
            self.scheduleSave()
        }
        bookmarkService.start(legacy: bookmarks)
    }
    func addBookmarkForCurrentPage(in window: BrowserWindowState) {
        guard let tab = focusedTab(in: window), tab.url != "about:blank" else { return }
        showBookmarkEditor?(tab.displayTitle, tab.url)
    }
    func openBookmark(_ node: BookmarkNode, in window: BrowserWindowState?, background: Bool = false) {
        guard let url = node.url, let scheme = URL(string: url)?.scheme?.lowercased(), ["https", "http", "file"].contains(scheme) else { return }
        let previous = window?.active
        newTab(url: url, in: window)
        if background, let previous { selectTab(previous) }
    }
    func favoriteBookmark(_ node: BookmarkNode, in window: BrowserWindowState?) {
        guard let url = node.url else { return }
        let destination: BrowserWindowState
        if let window, windows.contains(where: { $0 === window }) { destination = window }
        else if let first = windows.first { destination = first }
        else { newWindow(); guard let first = windows.first else { return }; destination = first }
        // Reuse an existing page when available; never rewrite its navigation.
        if let existing = tabs.values.first(where: { $0.url == url && owner(of: $0.id) != nil }) {
            _ = dropFavorite(existing.id, in: destination.id, before: nil)
        } else {
            newTab(url: url, in: destination)
            if let id = destination.active { _ = dropFavorite(id, in: destination.id, before: nil) }
        }
    }
    func importLibraryToChromium(bookmarks incoming: [Bookmark], history visits: [HistoryEntry], completion: @escaping (BrowserImportCounts?) -> Void) {
        guard !isQuitting else { completion(nil); return }
        guard incoming.isEmpty || bookmarkService.ready else {
            DiagnosticLog.shared.record(.warning, "import.bookmark_service_unavailable")
            message = Notice(title: tr("书签服务尚未就绪"), explanation: tr("请稍后重试。"), symbol: "bookmark")
            completion(nil)
            return
        }
        let previousHistory = history
        let merged = BrowserImportMerge.merge(bookmarks: [], history: history, incomingBookmarks: [], incomingHistory: visits)
        history = merged.history
        guard saveNow() else { history = previousHistory; completion(nil); return }
        guard !incoming.isEmpty else { completion(BrowserImportCounts(bookmarks: 0, history: merged.added.history)); return }
        bookmarkService.perform(["op": "import", "rows": ChromiumBookmarks.importRows(incoming)]) { result in
            switch result {
            case .success(let value): completion(BrowserImportCounts(bookmarks: (value as? [String: Any])?["added"] as? Int ?? 0, history: merged.added.history))
            case .failure:
                // History was durably imported; keep the partial result visible
                // and allow retrying bookmarks without duplicating history.
                if merged.added.history > 0 { completion(BrowserImportCounts(bookmarks: 0, history: merged.added.history)) }
                else { completion(nil) }
            }
        }
    }
    func importBrowserData(bookmarks: [Bookmark], history: [HistoryEntry], sidebar: [ArcSidebarLink],
                           completion: @escaping (BrowserImportCounts?, [ArcSidebarRole: Int], String) -> Void) {
        let restored = importArcSidebar(sidebar)
        importLibraryToChromium(bookmarks: bookmarks, history: history) { added in
            let error: String
            if restored == nil { error = tr("无法保存本地资料") }
            else if !bookmarks.isEmpty && !self.bookmarkService.ready {
                error = tr("书签服务尚未就绪，请稍后重试")
            } else {
                error = (!bookmarks.isEmpty ? self.bookmarkService.error : nil) ?? (added == nil ? tr("无法保存本地资料") : "")
            }
            DiagnosticLog.shared.record(error.isEmpty ? .info : .warning, "import.commit_completed",
                ["status": error.isEmpty ? "success" : "failed_or_partial",
                 "arc_tiles_added": String(restored?[.favorite] ?? 0)])
            completion(added ?? (restored?.isEmpty == false ? BrowserImportCounts(bookmarks: 0, history: 0) : nil),
                       restored ?? [:], error)
        }
    }
}
