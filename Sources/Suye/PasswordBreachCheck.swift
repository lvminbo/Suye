import CryptoKit
import Foundation

enum PasswordBreachCheck {
    struct Report: Sendable {
        var exposed = Set<BrowserLogin>()
        var unchecked = 0
    }

    static func scan(_ store: BrowserPasswordStore) async throws -> Report {
        let hashes = try await Task.detached(priority: .userInitiated) {
            try store.logins().map { login in
                let password = try store.password(for: login)
                let digest = Insecure.SHA1.hash(data: Data(password.utf8)).map { String(format: "%02X", $0) }.joined()
                return (login: login, prefix: String(digest.prefix(5)), suffix: String(digest.dropFirst(5)))
            }
        }.value
        try Task.checkCancellation()
        let grouped = Dictionary(grouping: hashes, by: \.prefix)
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 8
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        return try await withThrowingTaskGroup(of: (String, Set<String>?).self) { tasks in
            var prefixes = grouped.keys.sorted().makeIterator()
            func start(_ prefix: String) {
                tasks.addTask {
                    let matches = try? await lookup(prefix, session: session)
                    return (prefix, matches)
                }
            }
            for _ in 0..<4 { if let prefix = prefixes.next() { start(prefix) } }
            var report = Report()
            while let (prefix, matches) = try await tasks.next() {
                try Task.checkCancellation()
                let candidates = grouped[prefix] ?? []
                if let matches {
                    report.exposed.formUnion(candidates.filter { matches.contains($0.suffix) }.map(\.login))
                } else { report.unchecked += candidates.count }
                if let next = prefixes.next() { start(next) }
            }
            return report
        }
    }

    private static func lookup(_ prefix: String, session: URLSession) async throws -> Set<String> {
        let url = URL(string: "https://api.pwnedpasswords.com/range/" + prefix)!
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("true", forHTTPHeaderField: "Add-Padding")
        request.setValue("Suye Password Check", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse, response.statusCode == 200, response.url == url,
              let result = suffixes(in: data) else { throw URLError(.badServerResponse) }
        return result
    }

    static func suffixes(in data: Data) -> Set<String>? {
        guard !data.isEmpty, data.count <= 256_000, let source = String(data: data, encoding: .utf8) else { return nil }
        var exposed = Set<String>()
        for line in source.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: ":", omittingEmptySubsequences: false)
            guard fields.count == 2, fields[0].utf8.count == 35,
                  fields[0].utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }),
                  let count = Int(fields[1]), count >= 0 else { return nil }
            if count > 0 { exposed.insert(fields[0].uppercased()) }
        }
        return exposed
    }

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}
