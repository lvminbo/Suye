import Foundation

@main enum SharedBrowserTabsTests {
    static func main() {
        let now = Date()
        let tab = SharedBrowserDevice.Tab(title: "Fixture", address: "https://example.test/docs#selection")!
        precondition(tab.address == "https://example.test/docs")
        precondition(SharedBrowserDevice.Tab(title: "Local file", address: "file:///tmp/test") == nil)
        precondition(SharedBrowserDevice.Tab(title: "Has credentials", address: "https://user:pass@example.test/") == nil)
        let id = UUID()
        let snapshot = SharedBrowserDevice(id: id, name: "First Mac", updatedAt: now, tabs: [tab, tab])
        let stale = SharedBrowserDevice(id: UUID(), name: "Old Mac", updatedAt: now.addingTimeInterval(-15 * 86400), tabs: [tab])
        let duplicate = SharedBrowserDevice(id: id, name: "Outdated", updatedAt: now.addingTimeInterval(-3600), tabs: [])
        let future = SharedBrowserDevice(id: UUID(), name: "Future", updatedAt: now.addingTimeInterval(3600), tabs: [])
        var shared = SharedBrowserTabs(devices: [stale, duplicate, future, snapshot])
        shared.repair(now: now)
        precondition(shared.devices == [SharedBrowserDevice(id: id, name: "First Mac", updatedAt: now, tabs: [tab])])
        print("PASS: cross-device tab snapshots remove credentials and local files, deduplicate tabs, and expire stale devices")
    }
}
