import Foundation

struct SettingsSearchEntry: Identifiable {
    let category: String
    let title: String
    var terms = ""
    var searchSection: String?
    var advancedTabSettings = false
    var id: String { category + ":" + title }
    func matches(_ query: String, localizedTitle: String, localizedCategory: String) -> Bool {
        let haystack = [title, category, terms, localizedTitle, localizedCategory].joined(separator: " ").folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        let words = query.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current).split(whereSeparator: \.isWhitespace)
        return !words.isEmpty && words.allSatisfy { haystack.contains($0) }
    }
    static let all: [SettingsSearchEntry] = [
        .init(category: "通用", title: "界面语言", terms: "language 中文 English"),
        .init(category: "通用", title: "启动时", terms: "startup restore session 恢复"),
        .init(category: "通用", title: "默认浏览器", terms: "default browser"),
        .init(category: "通用", title: "浏览器资料", terms: "import 导入 迁移 书签 历史"),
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
        .init(category: "标签", title: "侧栏密度", terms: "density compact 紧凑"),
        .init(category: "标签", title: "新标签与地址输入", terms: "address input popup size 输入 弹层 大小 位置"),
        .init(category: "标签", title: "新标签位置", terms: "new tab position 相邻 顶部"),
        .init(category: "标签", title: "始终显示关闭按钮", terms: "close button 叉号"),
        .init(category: "标签", title: "拖动创建分屏", terms: "drag split"),
        .init(category: "标签", title: "高级设置", terms: "advanced width spacing 常驻 尺寸 间距"),
        .init(category: "链接预览", title: "启用链接预览", terms: "peek glance 浮窗"),
        .init(category: "链接预览", title: "预览链接修饰键", terms: "modifier option control shift command"),
        .init(category: "链接预览", title: "浮窗外观", terms: "size position background opacity 大小 位置 透明度"),
        .init(category: "搜索", title: "默认搜索引擎", terms: "search engine Google Bing 百度", searchSection: "搜索引擎"),
        .init(category: "搜索", title: "地址框里的建议", terms: "suggestions clipboard history bookmarks tabs 剪贴板 历史 书签", searchSection: "搜索来源"),
        .init(category: "搜索", title: "展示完整链接", terms: "full URL 草稿 address", searchSection: "地址显示"),
        .init(category: "网站设置", title: "网站权限", terms: "permissions camera microphone location notifications clipboard 摄像头 麦克风 位置 通知 剪贴板 弹窗 popups"),
        .init(category: "网站设置", title: "Cookie", terms: "third party 第三方 cookie"),
        .init(category: "网站设置", title: "按网站管理", terms: "site data storage localStorage indexedDB 单站点 数据 清理 缓存 权限"),
        .init(category: "语言", title: "网站语言", terms: "website language Accept-Language 网页 中文 English"),
        .init(category: "隐私与安全", title: "记录访问历史", terms: "privacy record history 停止记录"),
        .init(category: "隐私与安全", title: "清除浏览数据", terms: "clear history cookies cache 时间范围 清理 缓存"),
        .init(category: "隐私与安全", title: "资料存储", terms: "local storage 本机"),
        .init(category: "下载", title: "保存位置", terms: "download directory 文件夹"),
        .init(category: "下载", title: "每次下载前询问保存位置", terms: "ask download"),
        .init(category: "扩展", title: "扩展", terms: "extensions chrome 插件 迁移"),
        .init(category: "快捷键", title: "快捷键", terms: "keyboard shortcuts 改绑 冲突"),
        .init(category: "关于", title: "关于", terms: "about version 版本 Chromium license 许可"),
        .init(category: "标签", title: "常驻标签高度", advancedTabSettings: true),
        .init(category: "标签", title: "常驻标签间隔", advancedTabSettings: true),
        .init(category: "标签", title: "标签行高", advancedTabSettings: true),
        .init(category: "标签", title: "标签之间的间隔", advancedTabSettings: true),
        .init(category: "标签", title: "标签栏宽度", advancedTabSettings: true),
        .init(category: "标签", title: "标签颜色跟随网页", advancedTabSettings: true),
        .init(category: "标签", title: "侧栏显示", advancedTabSettings: true),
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
        .init(category: "标签", title: "再次选中常驻标签时回到固定网址", advancedTabSettings: true)
    ]
}
