import SwiftUI

struct FeedSubscriptionsPanel: View {
    @ObservedObject var store: BrowserStore
    let open: (String) -> Void
    @State private var address = ""
    @State private var request: Task<Void, Never>?
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("RSS 动态目录")).font(.title2)
            HStack {
                TextField(tr("RSS 或 Atom 订阅网址"), text: $address).textFieldStyle(.roundedBorder)
                    .onSubmit { fetch(address, refreshing: false) }
                Button(tr("订阅")) { fetch(address, refreshing: false) }
                    .disabled(request != nil || store.feeds.count >= 20 || !AddressCopyText.isWebLink(address))
                if request != nil { ProgressView().controlSize(.small) }
            }
            if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
            if !store.feeds.isEmpty {
                List {
                    ForEach(store.feeds) { feed in
                        Section {
                            ForEach(feed.entries) { entry in
                                Button(entry.title) { if AddressCopyText.isWebLink(entry.url) { open(entry.url) } }
                                    .buttonStyle(.plain)
                            }
                        } header: {
                            HStack {
                                Text(feed.url).lineLimit(1).help(feed.url)
                                Spacer()
                                iconButton("arrow.clockwise", "刷新") { fetch(feed.url, refreshing: true) }.disabled(request != nil)
                                iconButton("minus.circle", "移除") { store.removeFeed(feed.url) }
                            }
                        }
                    }
                }.frame(minHeight: 240)
            }
        }.onDisappear { request?.cancel(); request = nil }
    }

    private func fetch(_ input: String, refreshing: Bool) {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard request == nil, AddressCopyText.isWebLink(text), let url = URL(string: text),
              refreshing || store.feeds.count < 20 else { return }
        message = nil
        request = Task { @MainActor in
            defer { request = nil }
            do {
                let entries = try await FeedReader.fetch(url)
                try Task.checkCancellation()
                store.saveFeed(text, entries: entries, refreshing: refreshing)
                if !refreshing { address = "" }
                if entries.isEmpty { message = tr("订阅源暂无条目") }
            } catch is CancellationError {
                return
            } catch { message = tr("无法读取此订阅源") }
        }
    }
}

private final class FeedReader: NSObject, XMLParserDelegate {
    private let base: URL
    private var level = 0
    private var entryLevel: Int?
    private var field: String?
    private var title = ""
    private var link = ""
    private var seen = Set<String>()
    private var entries: [FeedEntry] = []
    private var supported = false

    init(base: URL) { self.base = base }

    static func fetch(_ url: URL) async throws -> [FeedEntry] {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForResource = 20
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(from: url)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let base = http.url, AddressCopyText.isWebLink(base.absoluteString) else { throw URLError(.badServerResponse) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 1_048_576 else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        let reader = FeedReader(base: base)
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = reader
        guard parser.parse(), reader.supported else { throw URLError(.cannotDecodeContentData) }
        return reader.entries
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        level += 1
        if level == 1 {
            supported = ["rss", "feed", "rdf"].contains(name.lowercased())
            if !supported { parser.abortParsing(); return }
        }
        if entryLevel == nil, name == "item" || name == "entry" {
            entryLevel = level
            title = ""; link = ""; field = nil
        } else if let entryLevel, level == entryLevel + 1 {
            switch name {
            case "title": field = "title"
            case "link" where link.isEmpty:
                if let href = attributes["href"] {
                    if attributes["rel"] == nil || attributes["rel"] == "alternate" { link = href }
                } else { field = "link" }
            default: break
            }
        }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if field == "title", title.count < 512 { title += String(string.prefix(512 - title.count)) }
        if field == "link", link.count < 2048 { link += String(string.prefix(2048 - link.count)) }
    }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        defer { level -= 1 }
        guard let entryLevel else { return }
        if level == entryLevel + 1 { field = nil }
        if level == entryLevel {
            self.entryLevel = nil
            let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
            guard entries.count < 40, !text.isEmpty, let url = URL(string: text, relativeTo: base)?.absoluteURL.absoluteString,
                  AddressCopyText.isWebLink(url), seen.insert(url).inserted else { return }
            let label = title.trimmingCharacters(in: .whitespacesAndNewlines)
            entries.append(FeedEntry(title: label.isEmpty ? url : label, url: url))
        }
    }
}
