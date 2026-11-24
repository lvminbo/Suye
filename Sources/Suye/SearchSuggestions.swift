import Foundation

struct SearchSuggestionRequest: Equatable {
    let url: URL

    init?(engine: String, query: String, customEngines: [SearchProvider]) {
        guard query.rangeOfCharacter(from: .alphanumerics) != nil, query.utf8.count <= 512, !AddressResolver.isAddress(query),
              !query.contains("://"), !query.contains("@"), !query.contains("/") else { return nil }
        if let firstWord = query.split(whereSeparator: \.isWhitespace).first,
           customEngines.contains(where: { $0.keyword.caseInsensitiveCompare(String(firstWord)) == .orderedSame }) {
            return nil
        }
        let endpoint: String
        let parameters: [URLQueryItem]
        switch engine {
        case "Google":
            endpoint = "https://www.google.com/complete/search"
            parameters = [.init(name: "client", value: "firefox"), .init(name: "q", value: query)]
        case "Bing":
            endpoint = "https://www.bing.com/osjson.aspx"
            parameters = [.init(name: "query", value: query)]
        case "百度":
            endpoint = "https://suggestion.baidu.com/su"
            parameters = [.init(name: "action", value: "opensearch"), .init(name: "ie", value: "utf-8"), .init(name: "wd", value: query)]
        case "DuckDuckGo":
            endpoint = "https://duckduckgo.com/ac/"
            parameters = [.init(name: "q", value: query)]
        default:
            return nil
        }
        var components = URLComponents(string: endpoint)
        components?.queryItems = parameters
        guard let url = components?.url else { return nil }
        self.url = url
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 3
        config.timeoutIntervalForResource = 5
        return URLSession(configuration: config)
    }()

    func fetch() async -> [String] {
        guard let (data, response) = try? await Self.session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 65_536,
              let list = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return [] }
        let values = list.dropFirst().first as? [String] ?? list.compactMap { ($0 as? [String: String])?["phrase"] }
        return values.compactMap { value in
            let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, clean.utf8.count <= 512, !clean.contains(where: \.isNewline),
                  !AddressResolver.isAddress(clean), !clean.contains("://") else { return nil }
            return clean
        }
    }
}
