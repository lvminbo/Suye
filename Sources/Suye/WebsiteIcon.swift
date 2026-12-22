import SwiftUI
import CryptoKit

// Shared by resident tiles, bookmark rows and URL suggestions. Only visible views request icons;
// requests go directly to the website, without a third-party favicon service.
@MainActor final class WebsiteIconCache {
    final class Entry: ObservableObject {
        @Published var image: NSImage?
        var loading = false
        var attempted: Date?
        fileprivate var requestedDiskImage = false
    }
    static let shared = WebsiteIconCache(directory: LocalFiles.directory.appendingPathComponent("WebsiteIcons", isDirectory: true))
    private let directory: URL
    private let fetch: (URL) async -> Data?
    private var entries: [URL: Entry] = [:]
    private var pending: [(URL, Entry)] = []
    private var active = 0
    private let io = DispatchQueue(label: "app.suye.website-icons", qos: .utility)
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 12
        return URLSession(configuration: config)
    }()

    init(directory: URL, fetch: ((URL) async -> Data?)? = nil) {
        self.directory = directory
        self.fetch = fetch ?? Self.download
    }
    static func origin(for address: String?) -> URL? {
        guard let address, var parts = URLComponents(string: address),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.host, !host.isEmpty else { return nil }
        parts.scheme = scheme; parts.host = host.lowercased()
        parts.user = nil; parts.password = nil; parts.path = ""; parts.query = nil; parts.fragment = nil
        if parts.port == (scheme == "https" ? 443 : 80) { parts.port = nil }
        return parts.url
    }
    func entry(for address: String?) -> Entry {
        guard let origin = Self.origin(for: address) else { return Entry() }
        if let entry = entries[origin] { return entry }
        let entry = Entry(); entries[origin] = entry; return entry
    }
    func load(_ address: String?) {
        guard let origin = Self.origin(for: address) else { return }
        let entry = entry(for: address)
        guard entry.image == nil, !entry.loading,
              entry.attempted.map({ Date().timeIntervalSince($0) > 1800 }) ?? true else { return }
        entry.loading = true; pending.append((origin, entry)); drain()
    }
    func loadCached(_ address: String?) async {
        guard let origin = Self.origin(for: address) else { return }
        let entry = entry(for: address)
        guard entry.image == nil, !entry.loading, !entry.requestedDiskImage else { return }
        entry.requestedDiskImage = true
        if let image = await diskImage(for: origin), entry.image == nil { entry.image = image }
    }
    // Chromium supplies the actual declared favicon, including nonstandard paths.
    // Prefer it to the conventional /favicon.ico fallback, and reuse it on restart.
    func remember(_ image: NSImage, for address: String) {
        guard let origin = Self.origin(for: address), let data = Self.png(image) else { return }
        entry(for: address).image = NSImage(data: data)
        persist(data, for: origin)
    }
    private func drain() {
        while active < 4, !pending.isEmpty {
            let (origin, entry) = pending.removeFirst(); active += 1
            Task {
                defer { entry.loading = false; entry.attempted = Date(); active -= 1; drain() }
                if let image = await diskImage(for: origin) {
                    if entry.image == nil { entry.image = image }
                    return
                }
                guard entry.image == nil,
                      let data = await fetch(origin.appendingPathComponent("favicon.ico")),
                      data.count <= 1024 * 1024, let image = NSImage(data: data), let png = Self.png(image),
                      entry.image == nil else { return }
                entry.image = NSImage(data: png); persist(png, for: origin)
            }
        }
    }
    private func diskImage(for origin: URL) async -> NSImage? {
        let file = file(for: origin)
        let data: Data? = await withCheckedContinuation { continuation in
            io.async {
                let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
                let fresh = (attributes?[.modificationDate] as? Date).map { Date().timeIntervalSince($0) < 7 * 86400 } ?? false
                continuation.resume(returning: fresh ? try? Data(contentsOf: file) : nil)
            }
        }
        return data.flatMap(NSImage.init(data:))
    }
    private func file(for origin: URL) -> URL {
        let key = SHA256.hash(data: Data(origin.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(key + ".png")
    }
    private func persist(_ data: Data, for origin: URL) {
        let file = file(for: origin), directory = directory
        io.async {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try? data.write(to: file, options: .atomic)
        }
    }
    private static func png(_ image: NSImage) -> Data? {
        guard image.size.width > 0, image.size.height > 0 else { return nil }
        let side: CGFloat = 32
        let thumbnail = NSImage(size: NSSize(width: side, height: side))
        thumbnail.lockFocus()
        let scale = min(side / image.size.width, side / image.size.height)
        let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        image.draw(in: NSRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
        thumbnail.unlockFocus()
        guard let tiff = thumbnail.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
        return bitmap.representation(using: .png, properties: [:])
    }
    private static func download(_ url: URL) async -> Data? {
        // Download to a temporary file so a large response is never held in memory.
        guard let (file, response) = try? await session.download(from: url) else { return nil }
        defer { try? FileManager.default.removeItem(at: file) }
        guard let response = response as? HTTPURLResponse, response.statusCode == 200,
              let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size > 0, size <= 1024 * 1024 else { return nil }
        return try? Data(contentsOf: file)
    }
}

@MainActor struct WebsiteIcon: View {
    enum Fallback {
        case globe
        // A private tab can supply its address for display without passing it to the cache.
        case tab(String)
    }
    let url: String?
    var size: CGFloat = 15
    var cacheOnly = false
    var liveImage: NSImage? = nil
    var fallbackColor: Color = .secondary
    var artworkBackground: Color? = nil
    var fallback: Fallback = .globe

    var body: some View {
        WebsiteIconImage(entry: WebsiteIconCache.shared.entry(for: url), size: size, liveImage: liveImage,
                         fallbackColor: fallbackColor, artworkBackground: artworkBackground, fallback: fallback)
            .task(id: url) {
                if cacheOnly { await WebsiteIconCache.shared.loadCached(url) }
                else { WebsiteIconCache.shared.load(url) }
            }.accessibilityHidden(true)
    }
}

private struct WebsiteIconImage: View {
    @ObservedObject var entry: WebsiteIconCache.Entry
    let size: CGFloat
    let liveImage: NSImage?
    let fallbackColor: Color
    let artworkBackground: Color?
    let fallback: WebsiteIcon.Fallback
    var body: some View {
        Group {
            if let image = liveImage ?? entry.image {
                Image(nsImage: image).renderingMode(.original).resizable().scaledToFit()
                    .background {
                        if let artworkBackground {
                            RoundedRectangle(cornerRadius: 4).fill(artworkBackground).padding(-3)
                        }
                    }
            } else if case .tab(let address) = fallback {
                TabPlaceholderIcon(address: address, size: size, ink: fallbackColor)
            } else {
                Image(systemName: "globe").resizable().scaledToFit().foregroundStyle(fallbackColor)
            }
        }.frame(width: size, height: size)
    }
}

struct TabPlaceholderIcon: View {
    let address: String
    let size: CGFloat
    var ink: Color = .secondary
    @Environment(\.colorSchemeContrast) private var contrast

    static func initial(for address: String) -> String? {
        guard let parts = URLComponents(string: address), let scheme = parts.scheme?.lowercased(),
              scheme == "http" || scheme == "https", var host = parts.host?.lowercased() else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        guard let first = host.first, first.isLetter else { return nil }
        return String(first.uppercased().prefix(1))
    }

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(ink.opacity(0.20))
            .overlay {
                if let initial = Self.initial(for: address) {
                    Text(verbatim: initial)
                        .font(.system(size: size * 0.64, weight: .bold, design: .rounded))
                        .lineLimit(1).minimumScaleFactor(0.8)
                } else {
                    Capsule().frame(width: size * 0.55, height: size * 0.1)
                        .offset(y: -size * 0.20)
                }
            }
            .foregroundStyle(contrast == .increased ? Color.primary : ink)
            .padding(0.5)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
