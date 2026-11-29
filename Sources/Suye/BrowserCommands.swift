import Foundation

enum BrowserCommand: String, CaseIterable, Identifiable {
    case settings, newWindow, restoreClosed, clearTabs, restoreCleared, toggleSidebar, splitRight, splitBottom, unsplit, detach
    case deduplicateTabs, restoreDeduplicated, capturePage, archive, toggleFavorite, fillPassword, openSnippets, promotePreview
    case minimizeWindow, closeWindow, manageExtensions
    case focusNextPane, swapSplitPanes, equalizeSplit, toggleSplitLinks, openLinkList, readerMode
    case savedSplits, saveSplit, readingList, saveToReadingList, pictureInPicture, feeds, playPauseMedia
    case copyURL, copyCleanURL, copySplitLinks, pin, resetPinned, mute, find, printPage, zoomIn, zoomOut, resetZoom, history, bookmarks, downloads, developerTools
    var id: String { rawValue }
    var titleKey: String {
        switch self {
        case .copyURL: return "复制网址"
        case .copyCleanURL: return "复制净化链接"
        case .copySplitLinks: return "复制分屏链接"
        case .focusNextPane: return "聚焦下一个分屏"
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
        case .openSnippets: return KeyboardAction.openSnippets.title
        case .fillPassword: return "填写网站密码…"
        case .settings: return "打开设置"
        case .newWindow: return "新建窗口"
        case .restoreClosed: return "恢复最近关闭的标签"
        case .clearTabs: return "清理普通标签"
        case .deduplicateTabs: return "去重标签页"
        case .restoreDeduplicated: return "恢复上次去重关闭的标签"
        case .restoreCleared: return "恢复上次清理的标签"
        case .toggleSidebar: return "显示或隐藏侧栏"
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
        case .focusNextPane: return "focus next pane split 焦点 键盘"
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
        case .openSnippets: return "snippets quick reference saved text 速查 常用片段 查资料"
        case .fillPassword: return "fill saved website login password credentials 填写 密码 登录"
        case .settings: return "settings preferences 设置 偏好"
        case .newWindow: return "new window 新窗口"
        case .restoreClosed: return "reopen restore closed tab undo close 恢复 误关"
        case .clearTabs: return "clear tabs clean 清理 清空 标签"
        case .deduplicateTabs: return "deduplicate duplicate tabs tidy 去重 重复 合并 标签"
        case .restoreDeduplicated: return "restore deduplicate duplicate tabs undo 恢复 去重 撤销"
        case .restoreCleared: return "restore clear tabs undo 恢复 清理 撤销"
        case .toggleSidebar: return "focus hide show sidebar 专注 侧栏"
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
        let haystack = (titleKey + " " + aliases).lowercased()
        return words.allSatisfy { haystack.contains($0) }
    }
}
struct CommandResult: Identifiable {
    enum Target { case navigate(String), tab(UUID), url(String), search(String), folder(UUID), command(BrowserCommand) }
    enum Source: String {
        case tab = "标签页"
        case favorite = "固定标签"
        case folder = "固定目录"
        case bookmark = "书签"
        case history = "历史"
        case clipboard = "剪贴板网址"
        case recentSearch = "最近搜索"
        case webSearch = "网页搜索"
        case address = "网址"
        case command = "命令"

        var symbol: String {
            switch self {
            case .tab, .favorite, .bookmark, .history, .address: return "globe"
            case .clipboard: return "clipboard"
            case .recentSearch: return "clock.arrow.circlepath"
            case .webSearch: return "magnifyingglass"
            case .folder: return "folder"
            case .command: return "command"
            }
        }

        var showsWebsiteIcon: Bool {
            switch self {
            case .tab, .favorite, .bookmark, .history: return true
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

    var displayTitle: String {
        guard let address else { return title }
        let site = SiteSuggestions.site(for: address)
        if source == .address || source == .clipboard { return site ?? tr("打开网址") }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == address || trimmed == SiteSuggestions.displayAddress(address) {
            return site ?? tr("无标题页面")
        }
        return trimmed
    }
}
