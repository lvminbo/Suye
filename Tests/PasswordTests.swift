import Foundation

@main struct PasswordTests {
    static func main() throws {
        let csv = "\u{FEFF}name,url,username,password,note\r\n" +
            "\"A, B\",https://example.test:443/login,李,\" comma, \"\"quoted\"\"\r\n line \",ignored\r\n" +
            "duplicate,https://example.test/account,李,other,\r\n" +
            "http,http://example.test,李,secret,\r\n" +
            "port,https://example.test:8443,李,port password,\r\n" +
            "credentials,https://user:secret@example.test,李,bad,\r\n" +
            "short,https://example.test,bob,missing-last-column\r\n"
        let result = try PasswordImport.parse(Data(csv.utf8))
        precondition(result.items.count == 2 && result.skipped == 4)
        precondition(result.items[0].login.origin == "https://example.test")
        precondition(result.items[0].login.username == "李")
        precondition(result.items[0].password == " comma, \"quoted\"\r\n line ")
        precondition(result.items[1].login.origin == "https://example.test:8443")
        let reused = result.items.map { PasswordImport.Item(login: $0.login, password: "AAAA") }
        let risks = BrowserPasswordStore.checkPasswords(reused + Array(reused.prefix(1)))
        precondition(risks.count == 2 && risks.values.allSatisfy { $0 == [.short, .reused] })
        let breached = String(repeating: "a", count: 35)
        let padding = String(repeating: "B", count: 35)
        let range = Data("\(breached):22\r\n\(padding):0\r\n".utf8)
        precondition(PasswordBreachCheck.suffixes(in: range) == [breached.uppercased()])
        precondition(PasswordBreachCheck.suffixes(in: Data("<html>Unavailable</html>".utf8)) == nil)
        for item in result.items {
            precondition(BrowserLogin(keychainAccount: item.login.keychainAccount) == item.login)
        }
        precondition(!PasswordImport.acceptsPassword("") && !PasswordImport.acceptsPassword("a\0b"))
        precondition(BrowserLogin(website: "https://sub.example.test", username: "李") != result.items[0].login)
        precondition((try? PasswordImport.parse(Data("url,username,password\nhttps://example.test,u,\"unterminated".utf8))) == nil)
        precondition((try? PasswordImport.parse(Data("name,value\nname,value".utf8))) == nil)
        let production = BrowserPasswordStore.local(profile: URL(filePath: "/profiles/production"), bundleID: "app.pace.browser")
        let qaA = BrowserPasswordStore.local(profile: URL(filePath: "/profiles/qa-a"), bundleID: "app.suye.browser.drag.qa")
        let qaB = BrowserPasswordStore.local(profile: URL(filePath: "/profiles/qa-b"), bundleID: "app.suye.browser.drag.qa")
        precondition(Set([production.service, qaA.service, qaB.service]).count == 3)
        let exported = try PasswordImport.exportData(result.items)
        let roundTrip = try PasswordImport.parse(exported)
        precondition(roundTrip.skipped == 0 && roundTrip.items.map(\.password) == result.items.map(\.password))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let destination = directory.appendingPathComponent("fixture.csv")
        try Data().write(to: destination)
        try PasswordImport.writeExport(exported, to: destination)
        let attributes = try FileManager.default.attributesOfItem(atPath: destination.path)
        let contents = try Data(contentsOf: destination)
        precondition((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600 && contents == exported)
        let generated = (0..<20).map { _ in BrowserPasswordStore.generatePassword() }
        precondition(Set(generated).count == 20)
        for password in generated {
            precondition(password.count == 24 && password.contains(where: \.isUppercase) &&
                         password.contains(where: \.isLowercase) && password.contains(where: \.isNumber) &&
                         password.contains(where: { "!@#$%+-_".contains($0) }))
        }
        print("PASS: password CSV quoting, origins, ports, duplicate handling and QA Keychain isolation")
    }
}
