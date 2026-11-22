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
        print("PASS: selected-address copy, Unicode/emoji boundaries, empty and invalid selection fallback")
    }
}
