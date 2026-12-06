import Foundation

struct SharedBrowserDevice: Codable, Equatable, Identifiable {
    struct Tab: Codable, Equatable, Hashable, Identifiable {
        let title: String
        let address: String
        var id: String { address }

        init?(title: String, address: String) {
            guard address.utf8.count <= 4096, var parts = URLComponents(string: address),
                  ["http", "https"].contains(parts.scheme?.lowercased() ?? ""),
                  let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil else { return nil }
            parts.fragment = nil
            guard let address = parts.url?.absoluteString else { return nil }
            self.address = address
            self.title = String(title.prefix(256))
        }
    }

    let id: UUID
    let name: String
    let updatedAt: Date
    let tabs: [Tab]
}

struct SharedBrowserTabs: Codable, Equatable {
    static let maximumDevices = 32
    static let maximumTabs = 60
    static let maximumBytes = 8 * 1024 * 1024
    var devices: [SharedBrowserDevice] = []

    mutating func repair(now: Date) {
        let expiry = now.addingTimeInterval(-14 * 86400)
        let future = now.addingTimeInterval(15 * 60)
        var ids = Set<UUID>()
        devices = devices.filter { $0.updatedAt >= expiry && $0.updatedAt <= future }
            .sorted {
                if $0.updatedAt != $1.updatedAt { return $0.updatedAt > $1.updatedAt }
                return $0.id.uuidString < $1.id.uuidString
            }
            .filter { ids.insert($0.id).inserted }
            .prefix(Self.maximumDevices)
            .map { device in
                var seen = Set<String>()
                let tabs = device.tabs.compactMap { SharedBrowserDevice.Tab(title: $0.title, address: $0.address) }
                    .filter { seen.insert($0.address).inserted }.prefix(Self.maximumTabs)
                return SharedBrowserDevice(id: device.id, name: String(device.name.prefix(80)), updatedAt: device.updatedAt, tabs: Array(tabs))
            }
    }
}
