import SwiftUI

struct WebAppsRequest: Identifiable {
    let id = UUID()
    var candidate: InstalledWebApp? = nil
}

struct InstalledWebApp: Codable, Equatable, Identifiable {
    let id: String
    let title: String
    let address: String
    let scope: String

    init?(page: String, title fallback: String, manifest: [AnyHashable: Any]) {
        guard let pageURL = URL(string: page), let origin = WebsiteOrigin.parse(page), origin.hasPrefix("https://"),
              let manifestAddress = manifest["url"] as? String, WebsiteOrigin.parse(manifestAddress) == origin,
              let manifestURL = URL(string: manifestAddress) else { return nil }
        func resolve(_ text: String, relativeTo base: URL) -> URL? {
            guard !text.isEmpty, text.utf8.count <= 8192, let url = URL(string: text, relativeTo: base)?.absoluteURL,
                  WebsiteOrigin.parse(url.absoluteString) == origin, url.user == nil, url.password == nil else { return nil }
            return url
        }
        let start = (manifest["start_url"] as? String).flatMap { resolve($0, relativeTo: manifestURL) } ?? pageURL
        let defaultScope = URL(string: ".", relativeTo: start)?.absoluteURL
        guard let scope = (manifest["scope"] as? String).map({ resolve($0, relativeTo: manifestURL) }) ?? defaultScope,
              Self.contains(start, in: scope) else { return nil }
        let identity = (manifest["id"] as? String).flatMap { resolve($0, relativeTo: start) } ?? start
        guard var id = URLComponents(url: identity, resolvingAgainstBaseURL: true) else { return nil }
        id.fragment = nil
        guard let key = id.url?.absoluteString else { return nil }
        let names: [String?] = [manifest["name"] as? String, manifest["short_name"] as? String, fallback, start.host]
        guard let name = names.compactMap({ $0?.trimmingCharacters(in: .whitespacesAndNewlines) }).first(where: { !$0.isEmpty }) else { return nil }
        self.id = key
        title = String(name.prefix(80))
        address = start.absoluteString
        self.scope = scope.absoluteString
    }

    func contains(_ address: String) -> Bool {
        guard let url = URL(string: address), let scope = URL(string: scope) else { return false }
        return Self.contains(url, in: scope)
    }

    private static func contains(_ url: URL, in scope: URL) -> Bool {
        guard let origin = WebsiteOrigin.parse(url.absoluteString), origin.hasPrefix("https://"),
              origin == WebsiteOrigin.parse(scope.absoluteString), url.user == nil, url.password == nil else { return false }
        let prefix = scope.path(percentEncoded: true)
        let path = url.path(percentEncoded: true)
        return path == prefix || path.hasPrefix(prefix.hasSuffix("/") ? prefix : prefix + "/")
    }
}

struct InstalledWebAppsPanel: View {
    @ObservedObject var store: BrowserStore
    var candidate: InstalledWebApp?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("网站应用")).font(.headline)
            if let candidate {
                VStack(alignment: .leading, spacing: 7) {
                    Text(candidate.title).font(.system(size: 14, weight: .semibold))
                    Text(candidate.address).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    Button(tr("安装到 Suye")) { if store.installWebApp(candidate) { dismiss() } }
                }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            }
            if !store.installedWebApps.isEmpty {
                ScrollView {
                    ForEach(store.installedWebApps) { app in
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(app.title).lineLimit(1)
                                Text(app.address).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            Button(tr("打开")) { dismiss(); store.openWebApp(app) }
                            Button(tr("移除"), role: .destructive) { store.removeWebApp(app.id) }
                        }.padding(.vertical, 4)
                    }
                }.frame(maxHeight: 270)
            } else if candidate == nil {
                Text(tr("尚未安装网站应用")).foregroundStyle(.secondary)
            }
            if let error = store.webAppError { Text(tr(error)).font(.caption).foregroundStyle(.red) }
            HStack { Spacer(); Button(tr("关闭")) { dismiss() }.keyboardShortcut(.cancelAction) }
        }.padding(18).frame(width: 460)
    }
}
