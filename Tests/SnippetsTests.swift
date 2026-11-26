import Foundation

@main enum SnippetsTests {
    static func main() throws {
        let markdown = "| 环境 | 地址 |\n| --- | --- |\n| 测试 | https://test.team.example |"
        let tsv = "环境\t地址\r\n测试\thttps://test.team.example\r\n"
        let table = SnippetTable(paste: markdown)!
        precondition(SnippetTable(paste: tsv) == table)
        precondition(table.headings == ["环境", "地址"] && table.rows[0][0] == "测试")
        precondition(table.rowMatches(table.rows[0], query: LibrarySearchQuery("测试")))
        let quoted = SnippetTable(paste: "Name\tValue\nDev\t\"one\t\"\"two\"\"\nthird\"\nProd\t")!
        precondition(quoted.rows == [["Dev", "one\t\"two\"\nthird"], ["Prod", ""]])
        precondition(SnippetTable(paste: quoted.clipboardText) == quoted)
        precondition(SnippetTable(paste: "Name\tValue\nOne column") == nil)
        precondition(SnippetTable(paste: "Name\tValue\nDev\t\"open quote") == nil)

        let library = SnippetsLibrary()
        let tableDraft = SnippetDraft(selection: markdown, source: "https://desk.team.example/217", asLink: false)
        var titledTable = tableDraft; titledTable.title = "环境地址"
        let savedTable = try library.save(titledTable)
        precondition(savedTable.content == .table(table) && savedTable.source == "https://desk.team.example/217")
        let savedLink = try library.save(SnippetDraft(selection: "https://guide.team.example/", source: nil, asLink: true))
        precondition(savedLink.title == "guide.team.example" && savedLink.content == .link("https://guide.team.example/"))
        var text = SnippetDraft()
        text.title = "测试复盘"; text.body = "  先验证登录流程\n"
        let savedText = try library.save(text)
        try library.togglePin(savedTable.id)
        try library.markUsed(savedLink.id, date: .distantFuture)
        precondition(library.matching("").map(\.id) == [savedTable.id, savedLink.id, savedText.id])
        precondition(library.matching("测试").map(\.id) == [savedText.id, savedTable.id])
        precondition(library.matching("回归").isEmpty)
        precondition(library.matching("ＴＥＳＴ").map(\.id) == [savedTable.id])
        precondition(library.matching("验证 登录").map(\.content.clipboardText) == [text.body])

        var edited = SnippetDraft(savedText)
        edited.title = "发布回顾"
        let updated = try library.save(edited)
        precondition(updated.id == savedText.id && library.matching("回顾").map(\.id) == [savedText.id])
        let bad = SnippetDraft(selection: "javascript:alert(1)", source: nil, asLink: true)
        do { _ = try library.save(bad); fatalError("Saved a non-web URL") }
        catch SnippetError.invalidLink {}
        precondition(Snippet.webURL("https://user:pass@test.team.example") == nil)
        try library.delete(savedLink.id)
        let reopened = SnippetsLibrary()
        precondition(reopened.matching("").map(\.id) == [savedTable.id, savedText.id])
        precondition(reopened.matching("测试").first?.content == .table(table))

        let shortcut = KeyboardAction.openSnippets
        precondition(KeyboardAction.preservingExistingShortcuts(["新标签页": shortcut.defaultKey]) ==
                     ["新标签页": shortcut.defaultKey, shortcut.id: .unassigned])
        let plainPaste = KeyboardAction.pastePlainText
        precondition(plainPaste.defaultKey.label == "⇧⌘V")
        precondition(KeyboardAction.preservingExistingShortcuts(["新标签页": plainPaste.defaultKey]) ==
            ["新标签页": plainPaste.defaultKey, plainPaste.id: .unassigned])
        print("PASS: snippet tables, clipboard round trip, local search, URL validation, persistence, and shortcut compatibility")
    }
}
