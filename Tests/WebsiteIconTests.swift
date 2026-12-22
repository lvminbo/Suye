import AppKit

@main struct WebsiteIconTests {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("suye-icon-tests-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let image = NSImage(size: NSSize(width: 16, height: 16))
        image.lockFocus(); NSColor.systemBlue.setFill(); NSRect(x: 0, y: 0, width: 16, height: 16).fill(); image.unlockFocus()
        let data = NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!
        precondition(TabPlaceholderIcon.initial(for: "https://user:secret@WWW.Example.org:8443/path?q=private") == "E")
        precondition(TabPlaceholderIcon.initial(for: "https://notes.example.org/") == "N")
        precondition(TabPlaceholderIcon.initial(for: "https://中文.example/") == "中")
        for url in ["http://127.0.0.1:8080", "https://[::1]", "about:blank", "file:///tmp/page.html", ""] {
            precondition(TabPlaceholderIcon.initial(for: url) == nil)
        }
        print("PASS: tab placeholders use the website initial or a generic page for IP and non-web addresses")
        precondition(WebsiteIconCache.origin(for: "https://name:secret@EXAMPLE.org:443/path?q=private#top")?.absoluteString == "https://example.org")
        for url in ["file:///tmp/page.html", "about:blank", "javascript:alert(1)", "https:///", ""] {
            precondition(WebsiteIconCache.origin(for: url) == nil)
        }
        var requests: [URL] = [], active = 0, peak = 0
        let cache = WebsiteIconCache(directory: directory) { url in
            requests.append(url); active += 1; peak = max(peak, active)
            try? await Task.sleep(nanoseconds: 20_000_000)
            active -= 1
            return url.host == "missing.test" ? Data("not an icon".utf8) : data
        }
        cache.load("https://example.org/first"); cache.load("https://example.org/second")
        for i in 0..<8 { cache.load("https://site\(i).test/page") }
        cache.load("https://missing.test/page"); cache.load("about:blank")
        try await wait { !cache.entry(for: "https://missing.test").loading }
        precondition(cache.entry(for: "https://example.org/first") === cache.entry(for: "https://example.org/second"))
        precondition(cache.entry(for: "https://example.org").image != nil)
        precondition(requests.count == 10 && peak == 4)
        precondition(requests.allSatisfy { $0.path == "/favicon.ico" && $0.query == nil && $0.user == nil })
        precondition(cache.entry(for: "https://missing.test").image == nil)
        cache.load("https://missing.test/another")
        precondition(requests.count == 10, "Missing icons must not retry on each row appearance")
        let live = "https://declared.test/custom-icon-page"
        cache.remember(image, for: live); cache.load(live)
        precondition(cache.entry(for: live).image != nil && requests.count == 10)
        // Atomic writes can temporarily expose an empty destination on macOS.
        // Wait for readable PNGs, not merely ten filenames.
        try await wait { ((try? FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.hasSuffix(".png") && NSImage(contentsOf: directory.appendingPathComponent($0)) != nil }.count) ?? 0) == 10 }
        let restored = WebsiteIconCache(directory: directory) { _ in preconditionFailure("Cached icons must not need the network") }
        restored.load(live)
        try await wait { !restored.entry(for: live).loading }
        precondition(restored.entry(for: live).image != nil)
        let cachedOnly = WebsiteIconCache(directory: directory) { _ in
            preconditionFailure("The command bar must never fetch a favicon")
        }
        await cachedOnly.loadCached(live)
        await cachedOnly.loadCached("https://uncached.test/never-opened")
        precondition(cachedOnly.entry(for: live).image != nil)
        precondition(cachedOnly.entry(for: "https://uncached.test").image == nil)
        let racing = WebsiteIconCache(directory: directory.appendingPathComponent("race")) { _ in
            try? await Task.sleep(nanoseconds: 30_000_000); return data
        }
        racing.load(live); racing.remember(image, for: live)
        let observed = racing.entry(for: live).image
        try await wait { !racing.entry(for: live).loading }
        precondition(racing.entry(for: live).image === observed, "Fallback must not replace a newer Chromium icon")
        print("PASS: website icons, origin privacy, coalescing, four-request limit, invalid-image fallback, retry limit, Chromium preference and disk restore")
    }
    @MainActor static func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<200 { if condition() { return }; try await Task.sleep(nanoseconds: 10_000_000) }
        preconditionFailure("Timed out waiting for favicon cache")
    }
}
