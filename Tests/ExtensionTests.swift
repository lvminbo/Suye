import Foundation

@main enum ExtensionTests {
    static func main() throws {
        let fm = FileManager.default
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/SuyeCheckExtension")
        let original = try Data(contentsOf: fixture.appendingPathComponent("manifest.json"))
        let direct = try ExtensionInstaller.inspect(fixture)
        precondition(direct.count == 1 && direct[0].supported && direct[0].permissions.contains("scripting"))
        let chrome = LocalFiles.directory.appendingPathComponent("ChromeFixture")
        let id = String(repeating: "a", count: 32)
        for version in ["1.9.0_0", "1.10.0_0"] {
            let root = chrome.appendingPathComponent(id).appendingPathComponent(version)
            try fm.createDirectory(at: root.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: fixture, to: root)
        }
        let imported = try ExtensionInstaller.inspect(chrome)
        precondition(imported.count == 1 && imported[0].root.lastPathComponent == "1.10.0_0", "Chrome versions need numeric ordering")
        precondition(imported[0].sourceID == id)
        let record = try ExtensionInstaller.install(imported[0])
        precondition(ExtensionInstaller.activePaths([record]).count == 1)
        var disabled = record; disabled.enabled = false
        precondition(ExtensionInstaller.activePaths([disabled]).isEmpty)
        var escaped = record; escaped.folder = "../ChromeFixture"
        precondition(ExtensionInstaller.activePaths([escaped]).isEmpty, "Stored extension paths must stay inside Suye's extension directory")
        let after = try Data(contentsOf: fixture.appendingPathComponent("manifest.json"))
        precondition(after == original, "Source files must remain unchanged")
        let unsafe = LocalFiles.directory.appendingPathComponent("UnsafeFixture")
        try fm.copyItem(at: fixture, to: unsafe)
        try fm.createSymbolicLink(at: unsafe.appendingPathComponent("linked.js"), withDestinationURL: fixture.appendingPathComponent("content.js"))
        do { _ = try ExtensionInstaller.install(ExtensionInstaller.inspect(unsafe)[0]); preconditionFailure("Reject symlink payloads") }
        catch ExtensionInstaller.Failure.unsafe {}
        let old = LocalFiles.directory.appendingPathComponent("V2Fixture")
        try fm.createDirectory(at: old, withIntermediateDirectories: true)
        try Data("{\"name\":\"Legacy\",\"version\":\"1\",\"manifest_version\":2}".utf8).write(to: old.appendingPathComponent("manifest.json"))
        let legacy = try ExtensionInstaller.inspect(old)[0]
        precondition(!legacy.supported)
        do { _ = try ExtensionInstaller.install(legacy); preconditionFailure("Reject Manifest V2") }
        catch ExtensionInstaller.Failure.unsupported {}
        let changed = LocalFiles.directory.appendingPathComponent("ChangedFixture")
        try fm.copyItem(at: fixture, to: changed)
        let preview = try ExtensionInstaller.inspect(changed)[0]
        let manifest = changed.appendingPathComponent("manifest.json")
        var updated = try JSONSerialization.jsonObject(with: original) as! [String: Any]
        updated["permissions"] = preview.permissions + ["downloads"]
        try JSONSerialization.data(withJSONObject: updated).write(to: manifest)
        do { _ = try ExtensionInstaller.install(preview); preconditionFailure("Reject permissions changed after preview") }
        catch ExtensionInstaller.Failure.changed {}
        let reviewed = try ExtensionInstaller.inspect(changed)[0]
        let approved = try ExtensionInstaller.install(reviewed)
        precondition(approved.permissions?.contains("downloads") == true)
        updated["content_scripts"] = [["matches": ["https://example.test/*"], "js": ["content.js"]]]
        try JSONSerialization.data(withJSONObject: updated).write(to: manifest)
        do { _ = try ExtensionInstaller.install(reviewed); preconditionFailure("Reject expanded site access after preview") }
        catch ExtensionInstaller.Failure.changed {}
        let newlyReviewed = try ExtensionInstaller.inspect(changed)[0]
        precondition(newlyReviewed.siteMatches == ["https://example.test/*"])
        print("PASS: extension permission changes require another preview before installation")
        print("PASS: extension inspection, numeric version choice, read-only source, isolated copy, enabled-state filtering, path and symlink rejection, MV2 rejection")
    }
}
