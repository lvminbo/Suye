import Foundation

@main
enum BookmarkSyncTests {
    static func main() throws {
        let folder = BookmarkSyncItem(id: "10", parent: "@other", title: "Folder / 中文", url: nil, order: 0)
        let link = BookmarkSyncItem(id: "11", parent: folder.id, title: "Original", url: "https://example.org/", order: 0)
        let copyFolder = BookmarkSyncItem(id: "45", parent: "@other", title: folder.title, url: nil, order: 0)
        let copy = BookmarkSyncItem(id: "63", parent: copyFolder.id, title: link.title, url: link.url, order: 0)
        let first = try BookmarkSyncTree.capture([folder, link], bindings: [:], firstSync: true)
        let another = try BookmarkSyncTree.capture([copyFolder, copy], bindings: [:], firstSync: true)
        precondition(first.tree == another.tree, "Equivalent independently imported trees should merge once")
        let clean = BookmarkSyncTree()
        let initialMerge = try BookmarkSyncTree.merge(base: clean, local: first.tree, remote: another.tree)
        precondition(initialMerge.items.count == 2)

        var renamed = link
        renamed.title = "Edited offline"
        let local = try BookmarkSyncTree.capture([folder, renamed], bindings: first.bindings, firstSync: false)
        var moved = copy
        moved.parent = "@bookmarks-bar"
        let remote = try BookmarkSyncTree.capture([copyFolder, moved], bindings: another.bindings, firstSync: false)
        let merged = try BookmarkSyncTree.merge(base: first.tree, local: local.tree, remote: remote.tree)
        let result = merged.items.first(where: { $0.id == first.bindings[link.id] })
        precondition(result?.title == renamed.title && result?.parent == moved.parent)

        let absent = try BookmarkSyncTree.capture([copyFolder], bindings: another.bindings, firstSync: false)
        let removed = try BookmarkSyncTree.merge(base: first.tree, local: local.tree, remote: absent.tree)
        precondition(removed.items.count == 1 && removed.items[0].url == nil, "Deletion is not resurrected by edits")

        var newLink = link
        newLink.id = "19"
        newLink.order = 1
        let added = try BookmarkSyncTree.capture([folder, link, newLink], bindings: first.bindings, firstSync: false)
        let folderDeleted = try BookmarkSyncTree.merge(base: first.tree, local: added.tree, remote: clean)
        precondition(folderDeleted.items.count == 1 && folderDeleted.items[0].parent == "@other",
                     "Keep a new child when another device deletes its folder")

        let left = UUID().uuidString, right = UUID().uuidString
        let firstFolder = BookmarkSyncItem(id: left, parent: "@other", title: "A", url: nil, order: 0)
        let secondFolder = BookmarkSyncItem(id: right, parent: "@other", title: "B", url: nil, order: 1)
        var movedLeft = firstFolder; movedLeft.parent = right; movedLeft.order = 0
        var movedRight = secondFolder; movedRight.parent = left; movedRight.order = 0
        let repaired = try BookmarkSyncTree.merge(base: .init(items: [firstFolder, secondFolder]),
            local: .init(items: [movedLeft, secondFolder]), remote: .init(items: [firstFolder, movedRight]))
        precondition(repaired.items.count == 2 && repaired.items.contains { $0.parent == "@other" })
        precondition((try? BookmarkSyncTree(items: [movedLeft, movedRight]).validated()) == nil)

        print("PASS: bookmark identity, first-device merge, offline edits, deletes, descendants and concurrent folder moves")
    }
}
