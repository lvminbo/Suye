import Foundation

enum BrowserCommand: String, CaseIterable, Identifiable {
    case settings, newWindow, restoreClosed, clearTabs, restoreCleared, toggleSidebar, splitRight, splitBottom, unsplit, detach
    case deduplicateTabs, restoreDeduplicated, capturePage, archive, toggleFavorite, fillPassword, promotePreview, revealTab
    case minimizeWindow, closeWindow, manageExtensions
    case focusNextPane, focusPreviousPane, swapSplitPanes, flipSplit, gridSplit, equalizeSplit, separateSplit, splitSelection
    case togglePaneZoom, splitPrevious, reverseSplitLinks
    case toggleSplitLinks, openLinkList, readerMode
    case savedSplits, saveSplit, readingList, saveToReadingList, pictureInPicture, feeds, playPauseMedia
    case copyURL, copyCleanURL, copySplitLinks, pin, resetPinned, mute, find, printPage, zoomIn, zoomOut, resetZoom, history, bookmarks, downloads, developerTools
    var id: String { rawValue }
    var titleKey: String {
        switch self {
        case .copyURL: return "复制网址"
        case .copyCleanURL: return "复制净化链接"
        case .copySplitLinks: return "复制分屏链接"
        case .togglePaneZoom: return "放大或还原当前分屏"
        case .splitPrevious: return "与上一个标签并排"
        case .reverseSplitLinks: return "反转分屏联动方向"
        case .focusNextPane: return "聚焦下一个分屏"
        case .focusPreviousPane: return "聚焦上一个分屏"
        case .flipSplit: return "切换分屏方向"
        case .gridSplit: return "整理为四宫格"
        case .separateSplit: return "全部拆为独立标签"
        case .splitSelection: return "将所选标签分屏"
        case .swapSplitPanes: return "交换两个分屏"
        case .equalizeSplit: return "均分分屏空间"
        case .toggleSplitLinks: return "切换分屏链接联动"
        case .openLinkList: return "打开多条网址…"
        case .readerMode: return "切换阅读模式"
        case .savedSplits: return "已保存的分屏"
        case .saveSplit: return "保存当前分屏…"
        case .readingList: return "稍后阅读"
        case .saveToReadingList: return "加入稍后阅读"
        case .pictureInPicture: return "切换视频画中画"
        case .feeds: return "RSS 动态目录"
        case .playPauseMedia: return "播放或暂停网页媒体"
        case .capturePage: return "截取网页…"
        case .archive: return "已归档的标签"
        case .promotePreview: return "转为标签"
        case .minimizeWindow: return "最小化窗口"
        case .closeWindow: return "关闭窗口"
        case .manageExtensions: return "管理与迁移扩展…"
        case .fillPassword: return "填写网站密码…"
        case .settings: return "打开设置"
        case .newWindow: return "新建窗口"
        case .restoreClosed: return "恢复最近关闭的标签"
        case .clearTabs: return "清理普通标签"
        case .deduplicateTabs: return "去重标签页"
        case .restoreDeduplicated: return "恢复上次去重关闭的标签"
        case .restoreCleared: return "恢复上次清理的标签"
        case .toggleSidebar: return "显示或隐藏侧栏"
        case .revealTab: return "在侧栏中定位当前标签"
        case .splitRight: return "新建右侧分屏"
        case .splitBottom: return "新建下方分屏"
        case .unsplit: return "移出分屏"
        case .detach: return "移到新窗口"
        case .pin: return "加入或移出常驻方块"
        case .toggleFavorite: return KeyboardAction.toggleFavorite.title
        case .resetPinned: return "回到固定网址"
        case .mute: return "切换标签静音"
        case .find: return "在网页中查找"
        case .printPage: return "打印网页…"
        case .zoomIn: return "放大网页"
        case .zoomOut: return "缩小网页"
        case .resetZoom: return "实际大小"
        case .history: return "访问历史记录"
        case .bookmarks: return "管理书签…"
        case .downloads: return "下载"
        case .developerTools: return "开发者工具"
        }
    }
    var aliases: String {
        switch self {
        case .copyURL: return "copy url link address 复制 网址 链接"
        case .copyCleanURL: return "copy clean url link tracking 复制 净化 去跟踪 网址 链接"
        case .copySplitLinks: return "copy split links share 复制 分享 分屏 网页 链接"
        case .togglePaneZoom: return "maximize restore split zoom 还原 放大"
        case .splitPrevious: return "split previous tab 最近 并排"
        case .reverseSplitLinks: return "reverse split links direction 左右 上下 联动"
        case .focusNextPane: return "focus next pane split 焦点 键盘"
        case .focusPreviousPane: return "focus previous pane split 焦点 键盘"
        case .flipSplit: return "flip split orientation rotate horizontal vertical 左右 上下 横向 纵向 翻转"
        case .gridSplit: return "split grid tiles 分屏 网格"
        case .separateSplit: return "unsplit all separate tabs 退出分屏 取消分屏 解除分屏"
        case .splitSelection: return "split selected tabs tile 多选 拼排"
        case .swapSplitPanes: return "swap panes split 对调 换位"
        case .equalizeSplit: return "equalize reset split size 分隔 比例"
        case .toggleSplitLinks: return "linked split route open links side 分屏 链接 联动"
        case .openLinkList: return "open paste clipboard multiple links URLs 批量 粘贴 链接"
        case .readerMode: return "reader reading view 文章 正文 专注"
        case .savedSplits: return "saved splits layout pinned 分屏 布局 收藏"
        case .saveSplit: return "save split layout 保存 分屏 组合"
        case .readingList: return "reading list queue saved articles 阅读 队列"
        case .saveToReadingList: return "read later bookmark 保存 文章 阅读"
        case .pictureInPicture: return "video media picture in picture PiP 视频 小窗"
        case .feeds: return "rss atom feeds subscriptions 订阅 资讯"
        case .playPauseMedia: return "play pause media audio video 音频 视频"
        case .capturePage: return "capture screenshot image 截图 截取 网页"
        case .archive: return "archive archived tabs 归档 归档库 标签"
        case .promotePreview: return "expand peek preview tab 展开 链接预览 转为标签"
        case .minimizeWindow: return "minimize window 最小化 窗口"
        case .closeWindow: return "close window 关闭 窗口"
        case .manageExtensions: return "manage extensions add extension 扩展 管理扩展 扩展设置"
        case .fillPassword: return "fill saved website login password credentials 填写 密码 登录"
        case .settings: return "settings preferences 设置 偏好"
        case .newWindow: return "new window 新窗口"
        case .restoreClosed: return "reopen restore closed tab undo close 恢复 误关"
        case .clearTabs: return "clear tabs clean 清理 清空 标签"
        case .deduplicateTabs: return "deduplicate duplicate tabs tidy 去重 重复 合并 标签"
        case .restoreDeduplicated: return "restore deduplicate duplicate tabs undo 恢复 去重 撤销"
        case .restoreCleared: return "restore clear tabs undo 恢复 清理 撤销"
        case .toggleSidebar: return "focus hide show sidebar 专注 侧栏"
        case .revealTab: return "reveal active tab in sidebar locate show current 定位 当前 标签 侧栏"
        case .splitRight: return "split right 分屏 右侧"
        case .splitBottom: return "split bottom 分屏 下方"
        case .unsplit: return "unsplit remove split 移出分屏"
        case .detach: return "detach move window 独立窗口"
        case .pin: return "pin unpin tab 固定 置顶"
        case .toggleFavorite: return "pin unpin favorite unfavorite add remove favorites 移到收藏区 移出收藏区 固定"
        case .resetPinned: return "reset pinned url 固定 重置 置顶"
        case .mute: return "mute unmute audio sound 静音 声音"
        case .find: return "find search page 查找 页面"
        case .printPage: return "print 打印"
        case .zoomIn: return "zoom in 放大"
        case .zoomOut: return "zoom out 缩小"
        case .resetZoom: return "reset zoom actual size 缩放 实际大小"
        case .history: return "view browsing history 查看 浏览 历史"
        case .bookmarks: return "bookmarks favorites 书签 收藏"
        case .downloads: return "downloads 下载"
        case .developerTools: return "developer devtools inspector 开发 检查"
        }
    }
    func matches(_ query: String) -> Bool {
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().split(whereSeparator: { $0.isWhitespace })
        let haystack = (titleKey + " " + tr(titleKey) + " " + aliases).lowercased()
        return words.allSatisfy { haystack.contains($0) }
    }

    func isExactMatch(_ query: String, title: String) -> Bool {
        let names = [title, titleKey, rawValue] + (self == .settings ? ["preferences", "设置", "偏好"] : [])
        return names.contains { LibrarySearchQuery.normalize($0.trimmingCharacters(in: CharacterSet(charactersIn: "…"))) == query }
    }

    func keyboardShortcut(in options: BrowsingOptions) -> BrowserShortcutKey? {
        if self == .settings { return BrowserShortcutKey(key: ",", modifiers: 1) }
        guard let action = KeyboardAction.all.first(where: { $0.title == titleKey }) else { return nil }
        let shortcut = options.shortcuts?[action.id] ?? action.defaultKey
        return shortcut.key.isEmpty ? nil : shortcut
    }

    var symbol: String {
        switch self {
        case .settings: return "gearshape"
        case .newWindow: return "macwindow.badge.plus"
        case .restoreClosed, .restoreCleared, .restoreDeduplicated: return "arrow.uturn.backward"
        case .clearTabs: return "trash"
        case .deduplicateTabs: return "square.on.square"
        case .toggleSidebar: return "sidebar.left"
        case .revealTab: return "location"
        case .splitRight, .unsplit: return "rectangle.split.2x1"
        case .splitBottom: return "rectangle.split.1x2"
        case .detach, .promotePreview: return "arrow.up.right.square"
        case .capturePage: return "camera"
        case .archive: return "archivebox"
        case .toggleFavorite, .pin: return "pin"
        case .fillPassword: return "key"
        case .minimizeWindow: return "minus.rectangle"
        case .closeWindow: return "xmark.rectangle"
        case .manageExtensions: return "puzzlepiece.extension"
        case .togglePaneZoom: return "arrow.up.left.and.arrow.down.right"
        case .splitPrevious: return "rectangle.split.2x1"
        case .reverseSplitLinks: return "arrow.left.arrow.right"
        case .focusNextPane: return "arrow.right"
        case .focusPreviousPane: return "arrow.left"
        case .swapSplitPanes: return "arrow.left.arrow.right"
        case .flipSplit: return "arrow.triangle.2.circlepath"
        case .gridSplit: return "square.grid.2x2"
        case .separateSplit: return "rectangle.on.rectangle"
        case .splitSelection: return "rectangle.split.2x1"
        case .equalizeSplit: return "equal"
        case .toggleSplitLinks, .openLinkList: return "link"
        case .readerMode: return "doc.text"
        case .savedSplits, .saveSplit: return "square.grid.2x2"
        case .readingList, .saveToReadingList: return "eyeglasses"
        case .pictureInPicture: return "pip"
        case .feeds: return "dot.radiowaves.left.and.right"
        case .playPauseMedia: return "playpause"
        case .copyURL, .copyCleanURL, .copySplitLinks: return "doc.on.doc"
        case .resetPinned: return "arrow.counterclockwise"
        case .mute: return "speaker.slash"
        case .find: return "magnifyingglass"
        case .printPage: return "printer"
        case .zoomIn: return "plus.magnifyingglass"
        case .zoomOut: return "minus.magnifyingglass"
        case .resetZoom: return "1.magnifyingglass"
        case .history: return "clock.arrow.circlepath"
        case .bookmarks: return "bookmark"
        case .downloads: return "arrow.down.to.line"
        case .developerTools: return "chevron.left.forwardslash.chevron.right"
        }
    }
}

struct AddressCompletion: Equatable {
    let resultID: String
    let input: String
    let text: String
    let suffixRange: NSRange

    init?(resultID: String, input: String, candidate: String) {
        guard !input.isEmpty, input == input.trimmingCharacters(in: .whitespacesAndNewlines),
              !candidate.contains(where: \.isNewline),
              let prefix = candidate.range(of: input, options: [.anchored, .caseInsensitive]),
              prefix.upperBound < candidate.endIndex else { return nil }
        let suffix = candidate[prefix.upperBound...]
        self.resultID = resultID
        self.input = input
        text = input + suffix
        suffixRange = NSRange(location: input.utf16.count, length: suffix.utf16.count)
    }
}

struct CommandResult: Identifiable {
    enum Target { case navigate(String), tab(UUID), url(String), search(String), siteSearch(SearchProvider, String), folder(UUID), command(BrowserCommand) }
    enum Source: String {
        case tab = "标签页"
        case favorite = "固定标签"
        case folder = "固定目录"
        case residentSite = "常驻方块"
        case bookmark = "书签"
        case history = "历史"
        case clipboard = "剪贴板网址"
        case recentSearch = "最近搜索"
        case webSearch = "网页搜索"
        case address = "网址"
        case command = "命令"

        var symbol: String {
            switch self {
            case .tab, .favorite, .residentSite, .bookmark, .address: return "link"
            case .history: return "clock"
            case .clipboard: return "clipboard"
            case .recentSearch: return "clock.arrow.circlepath"
            case .webSearch: return "magnifyingglass"
            case .folder: return "folder"
            case .command: return "command"
            }
        }

        var showsWebsiteIcon: Bool {
            switch self {
            case .tab, .favorite, .residentSite, .bookmark, .address: return true
            default: return false
            }
        }

        // A typed address may have an icon but is not a page suggestion to disambiguate.
        var showsPageDetails: Bool {
            switch self {
            case .tab, .favorite, .residentSite, .bookmark, .history: return true
            default: return false
            }
        }
    }
    var id: String
    var title: String
    var source: Source
    var address: String? = nil
    var location: String? = nil
    var target: Target
    var hasRelatedHistory = false

    var symbol: String {
        if case .command(let command) = target { return command.symbol }
        return source.symbol
    }

    var displayTitle: String {
        guard let address else { return title }
        let site = SiteSuggestions.site(for: address)
        if source == .address || source == .clipboard { return site ?? tr("打开网址") }
        return CommandPageGroup.pageTitle(title, address: address) ?? site ?? tr("无标题页面")
    }

    var displaySite: String? {
        guard source.showsPageDetails, let address, let site = SiteSuggestions.site(for: address),
              site.caseInsensitiveCompare(displayTitle) != .orderedSame else { return nil }
        return site
    }

    static func distinctAddressDetails(in rows: [CommandResult]) -> [String: String] {
        var groups: [CommandPageGroup: [CommandResult]] = [:]
        for row in rows where row.source.showsPageDetails {
            guard let address = row.address, let group = CommandPageGroup(title: row.title, address: address) else { continue }
            groups[group, default: []].append(row)
        }
        var details: [String: String] = [:]
        for group in groups.values {
            for row in group where group.count > 1 || row.hasRelatedHistory {
                guard let address = row.address,
                      let url = URLComponents(string: LibrarySearchRow.commandAddressKey(address)) else { continue }
                let site = group.count == 1 ? row.displaySite ?? "" : ""
                let path = url.percentEncodedPath.isEmpty ? "/" : url.percentEncodedPath
                let query = url.percentEncodedQuery.map { "?" + $0 } ?? ""
                let fragment = url.percentEncodedFragment.map { "#" + $0 } ?? ""
                details[row.id] = site + path + query + fragment
            }
        }
        return details
    }

    func inlineCompletion(for input: String) -> AddressCompletion? {
        switch target {
        case .tab, .url:
            guard source != .clipboard, let address, var parts = URLComponents(string: address),
                  parts.user == nil, parts.password == nil, SiteSuggestions.site(for: address) != nil else { return nil }
            if parts.percentEncodedPath == "/", parts.percentEncodedQuery == nil, parts.percentEncodedFragment == nil {
                parts.percentEncodedPath = ""
            }
            guard let full = parts.string, let display = SiteSuggestions.displayAddress(full) else { return nil }
            let withoutWWW = display.hasPrefix("www.") ? String(display.dropFirst(4)) : display
            for candidate in [withoutWWW, display, full] {
                if let completion = AddressCompletion(resultID: id, input: input, candidate: candidate) { return completion }
            }
            return nil
        case .search(let suggestion):
            return AddressCompletion(resultID: id, input: input, candidate: suggestion)
        default: return nil
        }
    }

    static func preferred(among candidates: [CommandResult], for input: String, activeTab: UUID?, activeURL: String?) -> CommandResult? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let query = LibrarySearchQuery.normalize(trimmed)
        guard !query.isEmpty, !AddressResolver.isAddress(trimmed) else { return nil }
        let exactCommands = candidates.filter { row in
            if case .command(let command) = row.target { return command.isExactMatch(query, title: row.title) }
            return false
        }
        if exactCommands.count == 1 { return exactCommands.first }
        if let folder = candidates.first(where: { $0.source == .folder && LibrarySearchQuery.normalize($0.title) == query }) { return folder }
        guard !query.contains(where: \.isWhitespace) else { return nil }

        var best: CommandResult?
        var bestScore = 0
        for row in candidates {
            let score: Int
            switch row.target {
            case .tab(let id) where id != activeTab:
                let title = LibrarySearchQuery.normalize(row.title)
                let words = title.split { !$0.isLetter && !$0.isNumber }
                if row.matchesSiteName(query) { score = 4 }
                else if title == query { score = 3 }
                else if words.contains(Substring(query)) { score = 2 }
                else { score = 0 }
            case .url where (row.source == .history || row.source == .bookmark) && row.address != activeURL:
                score = row.matchesSiteName(query) ? 1 : 0
            default:
                score = 0
            }
            if score > bestScore { best = row; bestScore = score }
        }
        return best
    }

    private func matchesSiteName(_ query: String) -> Bool {
        guard let address, let site = SiteSuggestions.site(for: address),
              let hostName = site.split(separator: ".").first else { return false }
        return LibrarySearchQuery.normalize(String(hostName)) == query
    }
}
