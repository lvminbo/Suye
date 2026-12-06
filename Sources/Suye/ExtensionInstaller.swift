import Foundation
import CryptoKit

struct ExtensionCandidate: Identifiable {
    var id: String
    var root: URL
    var name: String
    var version: String
    var permissions: [String]
    var siteMatches: [String]
    var sourceID: String?
    var supported: Bool
}
enum ExtensionInstaller {
    enum Failure: LocalizedError {
        case invalid, unsafe, tooLarge, unsupported, changed
        var errorDescription: String? {
            switch self {
            case .invalid: return "未找到有效的扩展 manifest.json。"
            case .unsafe: return "扩展包含符号链接，无法安全迁移。"
            case .tooLarge: return "扩展超过迁移大小或文件数量限制。"
            case .unsupported: return "当前仅支持 Manifest V3 扩展。"
            case .changed: return "扩展在预览后发生变化，请重新选择并确认。"
            }
        }
    }
    static func activePaths(_ records: [ImportedExtension]) -> [String] {
        records.filter { $0.enabled != false }.compactMap { record in
            guard let folder = record.folder, folder == URL(fileURLWithPath: folder).lastPathComponent,
                  !folder.contains(","), !folder.hasPrefix("."), !folder.contains("/"), !folder.isEmpty else { return nil }
            let root = LocalFiles.directory.appendingPathComponent("Extensions").appendingPathComponent(folder)
            guard (try? candidate(at: root))?.supported == true else { return nil }
            return root.path
        }
    }
    static func inspect(_ root: URL) throws -> [ExtensionCandidate] {
        if let direct = try? candidate(at: root) { return [direct] }
        let children = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles).prefix(300)
        var result: [ExtensionCandidate] = []
        for child in children {
            if let direct = try? candidate(at: child) { result.append(direct); continue }
            let versions = (try? FileManager.default.contentsOfDirectory(at: child, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []
            for version in versions.sorted(by: { $0.lastPathComponent.compare($1.lastPathComponent, options: .numeric) == .orderedDescending }) {
                if let item = try? candidate(at: version) { result.append(item); break }
            }
        }
        guard !result.isEmpty else { throw Failure.invalid }
        return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    private static func candidate(at root: URL) throws -> ExtensionCandidate {
        let manifest = root.appendingPathComponent("manifest.json")
        let values = try manifest.resourceValues(forKeys: [.isSymbolicLinkKey, .fileSizeKey])
        guard values.isSymbolicLink != true, (values.fileSize ?? 0) < 2_000_000,
              let json = try JSONSerialization.jsonObject(with: Data(contentsOf: manifest)) as? [String: Any],
              let name = json["name"] as? String, let version = json["version"] as? String else { throw Failure.invalid }
        var display = name
        if name.hasPrefix("__MSG_"), name.hasSuffix("__"), let locale = json["default_locale"] as? String,
           !locale.contains("/"), !locale.contains("..") {
            let messages = root.appendingPathComponent("_locales").appendingPathComponent(locale).appendingPathComponent("messages.json")
            if let size = try? messages.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 2_000_000,
               let data = try? Data(contentsOf: messages), let dictionary = try? JSONSerialization.jsonObject(with: data) as? [String: [String: Any]],
               let translated = dictionary[String(name.dropFirst(6).dropLast(2))]?["message"] as? String { display = translated }
        }
        let source = root.deletingLastPathComponent().lastPathComponent
        let sourceID = source.count == 32 && source.allSatisfy({ ("a"..."p").contains(String($0)) }) ? source : nil
        let identity = sourceID ?? SHA256.hash(data: Data(root.standardizedFileURL.path.utf8)).map { String(format: "%02x", $0) }.joined()
        let permissions = Array(Set((json["permissions"] as? [String] ?? []) + (json["host_permissions"] as? [String] ?? []) + (json["optional_permissions"] as? [String] ?? []) + (json["optional_host_permissions"] as? [String] ?? []))).sorted()
        let siteMatches = Array(Set((json["content_scripts"] as? [[String: Any]] ?? []).flatMap { $0["matches"] as? [String] ?? [] })).sorted()
        return ExtensionCandidate(id: identity, root: root, name: String(display.prefix(200)), version: String(version.prefix(80)),
                                  permissions: permissions, siteMatches: siteMatches, sourceID: sourceID, supported: json["manifest_version"] as? Int == 3)
    }
    static func install(_ item: ExtensionCandidate) throws -> ImportedExtension {
        guard item.supported else { throw Failure.unsupported }
        let manager = FileManager.default
        try validateFiles(at: item.root)
        let base = LocalFiles.directory.appendingPathComponent("Extensions", isDirectory: true)
        try manager.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let folder = UUID().uuidString
        let destination = base.appendingPathComponent(folder, isDirectory: true)
        do {
            try manager.copyItem(at: item.root, to: destination)
            try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: destination.path)
            try validateFiles(at: destination)
            let copied = try candidate(at: destination)
            guard copied.supported, copied.name == item.name, copied.version == item.version,
                  copied.permissions == item.permissions, copied.siteMatches == item.siteMatches else { throw Failure.changed }
        } catch { try? manager.removeItem(at: destination); throw error }
        return ImportedExtension(id: item.id, name: item.name, version: item.version, folder: folder,
                                 permissions: item.permissions, enabled: true, sourceID: item.sourceID, siteMatches: item.siteMatches)
    }

    private static func validateFiles(at root: URL) throws {
        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .fileSizeKey, .isRegularFileKey, .isDirectoryKey]
        guard try root.resourceValues(forKeys: keys).isSymbolicLink != true else { throw Failure.unsafe }
        var enumerationError: Error?
        guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys), errorHandler: { _, error in
            enumerationError = error; return false
        }) else { throw Failure.invalid }
        var count = 0, size = 0
        for case let url as URL in files {
            let value = try url.resourceValues(forKeys: keys)
            guard value.isSymbolicLink != true, value.isRegularFile == true || value.isDirectory == true else { throw Failure.unsafe }
            count += 1
            if value.isRegularFile == true { size += value.fileSize ?? 0 }
            guard count <= 20_000, size <= 100 * 1024 * 1024 else { throw Failure.tooLarge }
        }
        if let enumerationError { throw enumerationError }
    }
}
