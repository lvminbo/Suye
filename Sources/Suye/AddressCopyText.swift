import Foundation

// NSTextField selections use UTF-16; reject ranges inside a Unicode scalar.
enum AddressCopyText {
    private static let trackingParameters: Set<String> = [
        "utm_source", "utm_medium", "utm_campaign", "utm_term", "utm_content", "utm_id",
        "utm_source_platform", "utm_creative_format", "utm_marketing_tactic",
        "gclid", "dclid", "fbclid", "msclkid", "ttclid", "twclid", "igshid"
    ]
    private static let signingParameters: Set<String> = [
        "sig", "signature", "token", "access_token", "auth", "auth_key", "policy", "key-pair-id", "awsaccesskeyid"
    ]

    static func isWebLink(_ text: String) -> Bool {
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http", let host = url.host, !host.isEmpty else { return false }
        return url.user == nil && url.password == nil
    }

    static func cleanLink(_ text: String) -> String {
        guard isWebLink(text) else { return text }
        let fragmentStart = text.firstIndex(of: "#") ?? text.endIndex
        guard let queryStart = text[..<fragmentStart].firstIndex(of: "?") else { return text }
        let parameters = text[text.index(after: queryStart)..<fragmentStart].split(separator: "&", omittingEmptySubsequences: false)
        let names = parameters.map { parameter in
            let name = parameter.prefix { $0 != "=" }
            return name.removingPercentEncoding?.lowercased() ?? ""
        }
        // Preserve the complete URL when its query appears to be authenticated.
        guard !names.contains(where: { signingParameters.contains($0) || $0.hasPrefix("x-amz-") || $0.hasPrefix("x-goog-") }) else { return text }
        let kept = zip(parameters, names).filter { !trackingParameters.contains($0.1) }.map { $0.0 }
        guard kept.count != parameters.count else { return text }
        let query = kept.contains { !$0.isEmpty } ? "?" + kept.joined(separator: "&") : ""
        return String(text[..<queryStart]) + query + text[fragmentStart...]
    }

    static func markdownLink(title: String, url: String) -> String {
        let label = title.split(whereSeparator: \.isNewline).joined(separator: " ")
            .replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "[", with: "\\[")
            .replacingOccurrences(of: "]", with: "\\]")
        let address = url.replacingOccurrences(of: "(", with: "%28").replacingOccurrences(of: ")", with: "%29")
        return "[" + label + "](" + address + ")"
    }

    static func textFragmentLink(_ address: String, selection: String) -> String? {
        guard isWebLink(address), selection.utf8.count <= 2_048 else { return nil }
        let text = selection.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let literal = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._~")
        guard !text.isEmpty, let encoded = text.addingPercentEncoding(withAllowedCharacters: literal) else { return nil }
        let parts = address.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        let anchor = parts.dropFirst().first?.components(separatedBy: ":~:").first ?? ""
        return String(parts[0]) + "#" + anchor + ":~:text=" + encoded
    }

    static func linkList(_ text: String) -> (urls: [String], skipped: Int) {
        var urls: [String] = []
        var seen: Set<String> = []
        var skipped = 0
        for line in text.split(whereSeparator: \.isNewline) {
            let address = line.trimmingCharacters(in: .whitespaces)
            guard !address.isEmpty else { continue }
            if urls.count < 50, !address.contains(where: \.isWhitespace), isWebLink(address), seen.insert(address).inserted {
                urls.append(address)
            } else { skipped += 1 }
        }
        return (urls, skipped)
    }

    static func value(_ text: String, selection: NSRange) -> String {
        let units = text.utf16
        guard selection.location >= 0, selection.length > 0,
              selection.location <= units.count, selection.length <= units.count - selection.location else { return text }
        let first = units.index(units.startIndex, offsetBy: selection.location)
        let last = units.index(first, offsetBy: selection.length)
        guard let start = String.Index(first, within: text), let end = String.Index(last, within: text) else { return text }
        return String(text[start..<end])
    }
}
