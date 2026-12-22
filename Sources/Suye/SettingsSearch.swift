import Foundation

enum FloatingPanelSettingsKind: CaseIterable, Hashable {
    case addressInput, linkPreview

}

struct SettingsSearchEntry: Identifiable {
    let category: String
    let title: String
    var terms = ""
    var searchSection: String?
    var advancedTabSettings = false
    var anchor: String?
    var targetID: String { anchor ?? title }
    var id: String { category + ":" + title }
    func matches(_ query: String, localizedTitle: String, localizedCategory: String) -> Bool {
        let haystack = [title, category, terms, localizedTitle, localizedCategory].joined(separator: " ").folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        let words = query.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).split(whereSeparator: \.isWhitespace)
        return !words.isEmpty && words.allSatisfy { word in
            if word == "arc" { return haystack.split(whereSeparator: { !$0.isLetter }).contains(word) }
            return haystack.contains(word)
        }
    }
    static let updates: [SettingsSearchEntry] = [
        .init(category: "通用", title: "自动检查更新", terms: "software update check app 版本"),
        .init(category: "通用", title: "自动下载并在退出时安装", terms: "software update auto download install 版本"),
    ]

    static let all: [SettingsSearchEntry] = [
        .init(category: "语言", title: "界面语言", terms: "language 中文 English"),
        .init(category: "通用", title: "启动时", terms: "startup restore session 恢复"),
        .init(category: "通用", title: "独立浏览资料", terms: "profile 账号 身份"),
        .init(category: "标签", title: "切换标签时自动画中画", terms: "pip picture in picture video 视频"),
        .init(category: "网站设置", title: "安全 DNS", terms: "secure dns doh 加密"),
        .init(category: "网站设置", title: "始终保持此网站的标签活跃", terms: "不休眠 免休眠 例外 keep active sleep exception", anchor: "按网站管理"),
        .init(category: "通用", title: "主页", terms: "home homepage 启动网址"),
        .init(category: "通用", title: "默认浏览器", terms: "default browser"),
        .init(category: "通用", title: "从其他浏览器导入", terms: "import Arc Chrome Safari Zen Edge Firefox 浏览器资料 迁移 书签 历史"),
        .init(category: "通用", title: "iCloud 书签同步", terms: "cloud sync bookmarks apple account 云同步 收藏夹"),
        .init(category: "通用", title: "iCloud 标签页同步", terms: "cloud sync tabs other devices apple account 跨设备 云同步"),
        .init(category: "通用", title: "设置备份", terms: "settings backup import export restore preferences json 导出设置 导入设置 恢复 迁移"),
        .init(category: "隐私与安全", title: "网站密码", terms: "password keychain login csv 钥匙串 导入 登录"),
        .init(category: "隐私与安全", title: "安全检查", terms: "safety check security update extensions 权限 扩展 更新"),
        .init(category: "隐私与安全", title: "联系地址", terms: "address autofill contact form 自动填充 表单 地址"),
        .init(category: "外观", title: "外观模式", terms: "appearance mode light dark system 浅色 深色 夜间"),
        .init(category: "外观", title: "侧栏主题", terms: "theme color grain opacity 颜色 颗粒 透明度"),
        .init(category: "外观", title: "窗口边框", terms: "border frame inset 留边 边距"),
        .init(category: "外观", title: "显示窗口边框", terms: "show hide border 隐藏 无边框"),
        .init(category: "外观", title: "边框宽度", terms: "border width thickness 厚度"),
        .init(category: "外观", title: "边框颜色", terms: "border color colour 配色"),
        .init(category: "外观", title: "顶部全宽拖动区", terms: "drag window move title bar full width 拖动窗口 移动窗口 标题栏 拖拽"),
        .init(category: "外观", title: "网站外观", terms: "website appearance dark light 明暗 深色 浅色"),
        .init(category: "外观", title: "默认网页缩放", terms: "zoom 字号 放大"),
        .init(category: "外观", title: "应用图标", terms: "app icon"),
        .init(category: "标签", title: "悬停预览标签页", terms: "hover thumbnail 缩略图"),
        .init(category: "标签", title: "久未查看的标签", terms: "inactive idle fade fold collapse 不活跃 闲置 未使用 淡化 收纳 折叠"),
        .init(category: "标签", title: "侧栏密度", terms: "density compact 紧凑"),
        .init(category: "标签", title: "新标签位置", terms: "new tab position 相邻 顶部"),
        .init(category: "标签", title: "始终显示关闭按钮", terms: "close button 叉号"),
        .init(category: "标签", title: "自动归档", terms: "auto archive"),
        .init(category: "标签", title: "自动休眠后台标签", terms: "memory saver sleep"),
        .init(category: "标签", title: "跟随 macOS 低电量模式", terms: "energy saver battery 省电 节能"),
        .init(category: "标签", title: "在网页上方显示标签条", terms: "horizontal top tab strip 横向 顶部 标签栏"),
        .init(category: "标签", title: "折叠时显示图标侧栏", terms: "compact icon sidebar"),
        .init(category: "网站设置", title: "拦截已知广告与跟踪域名", terms: "ad tracker blocker"),
        .init(category: "网站设置", title: "退出时清除网站数据和缓存", terms: "clear browsing data on exit"),
        .init(category: "网站设置", title: "外部链接协议", terms: "mailto tel"),
        .init(category: "下载", title: "按文件类型打开下载", terms: "file type download"),
        .init(category: "快捷键", title: "全局浏览快捷键", terms: "global hotkeys"),
        .init(category: "标签", title: "从其他应用打开链接", terms: "external link destination 外部链接 链接规则 站点规则"),
        .init(category: "标签", title: "拖动创建分屏", terms: "drag split 双页 多页 并排 四宫格"),
        .init(category: "标签", title: "高级设置", terms: "advanced width spacing 常驻 尺寸 间距"),
        .init(category: "命令栏", title: "命令栏", terms: "command bar ⌘T ⌘L new tab address bar input popup size position color opacity 新标签 地址栏 输入框 输入弹层外观 大小 位置 背景 透明度", anchor: "浮层外观"),
        .init(category: "链接预览", title: "链接预览", terms: "peek glance preview popup size position color opacity 浮窗外观 大小 位置 背景 透明度", anchor: "浮层外观"),
        .init(category: "链接预览", title: "启用链接预览", terms: "peek glance 浮窗"),
        .init(category: "链接预览", title: "预览链接修饰键", terms: "modifier option control shift command"),
        .init(category: "链接预览", title: "常驻标签的站外链接使用预览", terms: "pinned links external 站外"),
        .init(category: "搜索", title: "默认搜索引擎", terms: "search engine Google Bing 百度", searchSection: "搜索引擎"),
        .init(category: "搜索", title: "搜索引擎候选", terms: "autocomplete search engine 网页搜索 在线建议 联想", searchSection: "搜索引擎", anchor: "搜索引擎候选"),
        .init(category: "搜索", title: "地址框里的建议", terms: "address bar suggestions clipboard history bookmarks tabs 地址栏 命令栏 剪贴板 历史 书签", searchSection: "搜索来源", anchor: "search-sections"),
        .init(category: "搜索", title: "展示完整链接", terms: "full URL 草稿 address bar 地址栏", searchSection: "地址显示"),
        .init(category: "网站设置", title: "网站权限", terms: "permissions camera microphone location notifications clipboard 摄像头 麦克风 位置 通知 剪贴板 弹窗 popups 本地网络 局域网 回环 localhost local network loopback"),
        .init(category: "网站设置", title: "Cookie", terms: "third party 第三方 cookie"),
        .init(category: "网站设置", title: "按网站管理", terms: "site data storage localStorage indexedDB 单站点 数据 清理 缓存 权限"),
        .init(category: "语言", title: "网站语言", terms: "website language Accept-Language 网页 中文 English"),
        .init(category: "隐私与安全", title: "记录访问历史", terms: "privacy record history 停止记录"),
        .init(category: "隐私与安全", title: "清除浏览数据", terms: "clear history cookies cache 时间范围 清理 缓存"),
        .init(category: "隐私与安全", title: "资料存储", terms: "local storage 本机"),
        .init(category: "下载", title: "保存位置", terms: "download directory 文件夹"),
        .init(category: "下载", title: "每次下载前询问保存位置", terms: "ask download"),
        .init(category: "扩展", title: "扩展", terms: "extensions chrome 插件 迁移", anchor: "settings-top"),
        .init(category: "快捷键", title: "快捷键", terms: "keyboard shortcuts 改绑 冲突", anchor: "settings-top"),
        .init(category: "标签", title: "常驻标签高度", advancedTabSettings: true),
        .init(category: "标签", title: "常驻标签间隔", advancedTabSettings: true),
        .init(category: "标签", title: "标签行高", advancedTabSettings: true),
        .init(category: "标签", title: "标签之间的间隔", advancedTabSettings: true),
        .init(category: "标签", title: "标签栏宽度", advancedTabSettings: true),
        .init(category: "标签", title: "标签颜色跟随网页", advancedTabSettings: true),
        .init(category: "标签", title: "侧栏显示", terms: "专注 focus", advancedTabSettings: true),
        .init(category: "标签", title: "显示浮动侧栏按钮", advancedTabSettings: true),
        .init(category: "标签", title: "隐藏侧栏时移到左边缘临时显示", advancedTabSettings: true),
        .init(category: "标签", title: "隐藏侧栏时切换标签短暂显示侧栏", advancedTabSettings: true),
        .init(category: "标签", title: "在标签中打开弹出窗口", advancedTabSettings: true),
        .init(category: "标签", title: "鼠标中键关闭标签", advancedTabSettings: true),
        .init(category: "标签", title: "双击关闭标签", advancedTabSettings: true),
        .init(category: "标签", title: "无后退历史时关闭标签", advancedTabSettings: true),
        .init(category: "标签", title: "切换时跳过未加载和休眠标签", advancedTabSettings: true),
        .init(category: "标签", title: "切换时跳过常驻标签", advancedTabSettings: true),
        .init(category: "标签", title: "关闭后切换到最近使用的标签", advancedTabSettings: true),
        .init(category: "标签", title: "关闭常驻标签时", advancedTabSettings: true),
        .init(category: "标签", title: "启动时恢复常驻标签的固定网址", advancedTabSettings: true),
        .init(category: "标签", title: "切换到常驻标签时重置网址", terms: "固定网址 常驻方块 pinned URL", advancedTabSettings: true)
    ]
}
