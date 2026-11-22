import AppKit

enum ApplicationIcon {
    private static var images: [BrowserAppIcon: NSImage] = [:]
    private static var applied: BrowserAppIcon?

    static func image(for icon: BrowserAppIcon) -> NSImage? {
        if let image = images[icon] { return image }
        guard let url = Bundle.main.url(forResource: icon.resourceName, withExtension: "icns"),
              let image = NSImage(contentsOf: url) else { return nil }
        images[icon] = image
        return image
    }

    static func apply(_ icon: BrowserAppIcon) {
        guard applied != icon, let image = image(for: icon) else { return }
        NSApplication.shared.applicationIconImage = image
        applied = icon
    }
}
