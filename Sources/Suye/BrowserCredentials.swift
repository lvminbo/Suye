import Foundation
import Security

struct BrowserLogin: Codable, Hashable, Identifiable {
    let origin: String
    let username: String
    var id: Self { self }

    init?(website: String, username: String) {
        guard let origin = WebsiteOrigin.parse(website), origin.hasPrefix("https://"),
              !username.isEmpty, username.utf8.count <= 1_024 else { return nil }
        self.origin = origin
        self.username = username
    }

    var keychainAccount: String {
        Data(origin.utf8).base64EncodedString() + "." + Data(username.utf8).base64EncodedString()
    }

    init?(keychainAccount: String) {
        let parts = keychainAccount.split(separator: ".")
        guard parts.count == 2, let originData = Data(base64Encoded: String(parts[0])),
              let usernameData = Data(base64Encoded: String(parts[1])),
              let origin = String(data: originData, encoding: .utf8),
              let username = String(data: usernameData, encoding: .utf8),
              let login = Self(website: origin, username: username), origin == login.origin else { return nil }
        self = login
    }
}

struct PasswordImport {
    struct Item {
        let login: BrowserLogin
        let password: String
    }

    enum InvalidFile: Error { case format, tooLarge }

    let items: [Item]
    let skipped: Int
    static let maximumBytes = 10 * 1024 * 1024

    static func read(_ url: URL) throws -> Self {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        return try parse(file.read(upToCount: maximumBytes + 1) ?? Data())
    }

    static func acceptsPassword(_ password: String) -> Bool {
        let length = password.utf8.count
        return length > 0 && length <= 16 * 1024 && !password.contains("\0")
    }

    static func parse(_ data: Data) throws -> Self {
        guard data.count <= maximumBytes else { throw InvalidFile.tooLarge }
        guard let text = String(data: data, encoding: .utf8) else { throw InvalidFile.format }
        let rows = try csvRows(text)
        guard let first = rows.first else { throw InvalidFile.format }
        let header = first.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        guard let site = header.firstIndex(where: { ["url", "origin", "hostname", "website"].contains($0) }),
              let user = header.firstIndex(of: "username"), let password = header.firstIndex(of: "password") else {
            throw InvalidFile.format
        }
        var items: [Item] = []
        var skipped = 0
        var seen = Set<BrowserLogin>()
        for row in rows.dropFirst() {
            guard row.count == header.count, let login = BrowserLogin(website: row[site], username: row[user]),
                  acceptsPassword(row[password]), seen.insert(login).inserted else {
                skipped += 1
                continue
            }
            items.append(Item(login: login, password: row[password]))
        }
        return Self(items: items, skipped: skipped)
    }

    private static func csvRows(_ text: String) throws -> [[String]] {
        enum Field { case start, plain, quoted, afterQuote }
        var state = Field.start
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""

        func endField() {
            row.append(field)
            field = ""
            state = .start
        }
        func endRow() {
            endField()
            if row.count > 1 || row[0] != "" { rows.append(row) }
            row = []
        }

        for character in text.drop(while: { $0 == "\u{FEFF}" }) {
            switch (state, character) {
            case (.start, "\""):
                state = .quoted
            case (.quoted, "\""):
                state = .afterQuote
            case (.afterQuote, "\""):
                field.append(character)
                state = .quoted
            case (.quoted, _):
                field.append(character)
            case (_, ","):
                endField()
            case (_, "\n"), (_, "\r"), (_, "\r\n"):
                endRow()
            case (.afterQuote, _), (.plain, "\""):
                throw InvalidFile.format
            default:
                state = .plain
                field.append(character)
            }
        }
        guard state != .quoted else { throw InvalidFile.format }
        endRow()
        return rows
    }
}

struct BrowserPasswordStore: Sendable {
    static func generatePassword() -> String {
        let groups = ["ABCDEFGHJKLMNPQRSTUVWXYZ", "abcdefghijkmnopqrstuvwxyz", "23456789", "!@#$%+-_"]
        let alphabet = Array(groups.joined())
        var random = SystemRandomNumberGenerator()
        var result = groups.compactMap { $0.randomElement(using: &random) }
        while result.count < 24 {
            result.append(alphabet[Int.random(in: alphabet.indices, using: &random)])
        }
        result.shuffle(using: &random)
        return String(result)
    }
    struct Failure: Error {
        let status: OSStatus
    }
    struct ImportResult {
        var imported = 0
        var retained = 0
        var failed = 0
    }

    let service: String

    static func local(profile: URL, bundleID: String?) -> Self {
        let identity = bundleID ?? "app.suye.browser.local"
        if identity == "app.pace.browser" { return Self(service: "Suye Website Passwords") }
        return Self(service: "Suye Website Passwords (" + identity + " " + profile.path + ")")
    }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
    }
    private func attributes(for login: BrowserLogin) -> [String: Any] {
        query.merging([kSecAttrAccount as String: login.keychainAccount]) { _, account in account }
    }
    private func requireSuccess(_ status: OSStatus) throws {
        if status != errSecSuccess { throw Failure(status: status) }
    }

    func logins() throws -> [BrowserLogin] {
        var result: CFTypeRef?
        var selection = query
        selection[kSecReturnAttributes as String] = true
        selection[kSecMatchLimit as String] = kSecMatchLimitAll
        let status = SecItemCopyMatching(selection as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        try requireSuccess(status)
        guard let rows = result as? [[String: Any]] else { throw Failure(status: errSecDecode) }
        return rows.compactMap { row in
            (row[kSecAttrAccount as String] as? String).flatMap(BrowserLogin.init(keychainAccount:))
        }.sorted { ($0.origin, $0.username) < ($1.origin, $1.username) }
    }

    func password(for login: BrowserLogin) throws -> String {
        var selection = attributes(for: login)
        selection[kSecReturnData as String] = true
        var result: CFTypeRef?
        try requireSuccess(SecItemCopyMatching(selection as CFDictionary, &result))
        guard let bytes = result as? Data, let value = String(data: bytes, encoding: .utf8) else {
            throw Failure(status: errSecDecode)
        }
        return value
    }

    private func add(_ item: PasswordImport.Item) -> OSStatus {
        var entry = attributes(for: item.login)
        entry[kSecAttrLabel as String] = "Suye · " + item.login.origin
        entry[kSecValueData as String] = Data(item.password.utf8)
        return SecItemAdd(entry as CFDictionary, nil)
    }

    func save(_ item: PasswordImport.Item, replacing: Bool) throws {
        let status = add(item)
        if status == errSecDuplicateItem && replacing {
            try requireSuccess(SecItemUpdate(attributes(for: item.login) as CFDictionary,
                                             [kSecValueData as String: Data(item.password.utf8)] as CFDictionary))
        } else {
            try requireSuccess(status)
        }
    }

    func importPasswords(_ batch: PasswordImport) -> ImportResult {
        var result = ImportResult()
        for item in batch.items {
            switch add(item) {
            case errSecSuccess: result.imported += 1
            case errSecDuplicateItem: result.retained += 1
            default: result.failed += 1
            }
        }
        return result
    }

    func delete(_ login: BrowserLogin) throws {
        let status = SecItemDelete(attributes(for: login) as CFDictionary)
        if status != errSecItemNotFound { try requireSuccess(status) }
    }
}
