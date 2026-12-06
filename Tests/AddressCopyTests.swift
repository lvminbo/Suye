import Foundation

@main struct AddressCopyTests {
    static func main() {
        let url = "https://例子.test/路径/🚀/appearance-check"
        let selection = (url as NSString).range(of: "路径/🚀")
        precondition(AddressCopyText.value(url, selection: selection) == "路径/🚀")
        precondition(AddressCopyText.value(url, selection: NSRange(location: 0, length: 0)) == url)
        precondition(AddressCopyText.value(url, selection: NSRange(location: 999, length: 4)) == url)
        precondition(AddressCopyText.value(url, selection: NSRange(location: NSNotFound, length: 1)) == url)
        let emoji = "a🚀b"
        precondition(AddressCopyText.value(emoji, selection: NSRange(location: 1, length: 1)) == emoji)
        precondition(AddressCopyText.value(url, selection: (url as NSString).range(of: "appearance-check")) == "appearance-check")
        let preview = AddressCopyText.linkList("https://example.org/a\r\n https://example.org/b \nhttps://example.org/a\nfile:///example\nhttps://name:secret@example.org\nhttps://example.org/a b")
        precondition(preview.urls == ["https://example.org/a", "https://example.org/b"] && preview.skipped == 4)
        let capped = AddressCopyText.linkList((0..<52).map { "https://example.org/\($0)" }.joined(separator: "\n"))
        precondition(capped.urls.count == 50 && capped.skipped == 2)
        let fragment = AddressCopyText.textFragmentLink("https://example.org/a#section:~:text=old", selection: " 你好\nA-B,C& ")
        precondition(fragment == "https://example.org/a#section:~:text=%E4%BD%A0%E5%A5%BD%20A%2DB%2CC%26")
        precondition(AddressCopyText.textFragmentLink("file:///a", selection: "secret") == nil)
        precondition(AddressCopyText.textFragmentLink(url, selection: " \n") == nil)
        print("PASS: selected-address copy, Unicode/emoji boundaries, empty and invalid selection fallback")
    }
}
