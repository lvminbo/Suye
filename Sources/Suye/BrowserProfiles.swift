import SwiftUI

struct BrowserProfile: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
}

enum BrowserProfileRegistry {
    private static var catalog: URL {
        LocalFiles.profileRoot.appendingPathComponent("Profiles", isDirectory: true).appendingPathComponent("Catalog.json")
    }

    static func read() throws -> [BrowserProfile] {
        try read(from: catalog)
    }

    private static func read(from url: URL) throws -> [BrowserProfile] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let data = try Data(contentsOf: url)
        let profiles = try JSONDecoder().decode([BrowserProfile].self, from: data)
        guard profiles.count <= 50, Set(profiles.map(\.id)).count == profiles.count else { throw CocoaError(.fileReadCorruptFile) }
        return profiles
    }

    static func save(name: String, id: UUID?) throws -> BrowserProfile {
        let file = catalog
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        guard !name.isEmpty else { throw CocoaError(.fileWriteInvalidFileName) }
        let profile = BrowserProfile(id: id ?? UUID(), name: name)
        var coordination: NSError?
        var result: Result<BrowserProfile, Error>?
        NSFileCoordinator().coordinate(writingItemAt: file, options: .forMerging, error: &coordination) { url in
            result = Result {
                var profiles = try read(from: url)
                guard !profiles.contains(where: { $0.id != id && $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
                    throw CocoaError(.fileWriteFileExists)
                }
                if let id {
                    guard let index = profiles.firstIndex(where: { $0.id == id }) else { throw CocoaError(.fileNoSuchFile) }
                    profiles[index] = profile
                } else {
                    guard profiles.count < 50 else { throw CocoaError(.fileWriteOutOfSpace) }
                    profiles.append(profile)
                }
                try JSONEncoder().encode(profiles).write(to: url, options: .atomic)
                return profile
            }
        }
        if let coordination { throw coordination }
        guard let result else { throw CocoaError(.fileWriteUnknown) }
        return try result.get()
    }

    @MainActor static func open(_ profile: BrowserProfile?, urls: [URL] = []) async throws {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        let root = LocalFiles.profileRoot.path
        var arguments = profile.map { ["--suye-profile-id=" + $0.id.uuidString, "--suye-profile-root=" + root] }
            ?? ["--profile=" + root]
        if Bundle.main.bundleIdentifier?.hasSuffix(".qa") == true, CommandLine.arguments.contains("--use-mock-keychain") {
            arguments.append("--use-mock-keychain")
        }
        // Both initial startup and CEF's process-singleton relaunch accept positional web URLs.
        configuration.arguments = arguments + urls.map(\.absoluteString)
        _ = try await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration)
    }

    static var currentName: String? {
        guard let id = LocalFiles.namedProfileID else { return nil }
        return try? read().first(where: { $0.id == id })?.name
    }
}

struct BrowserProfilesPanel: View {
    @Environment(\.dismiss) private var dismiss
    @State private var profiles: [BrowserProfile] = []
    @State private var draft = ""
    @State private var editing: BrowserProfile?
    @State private var message: String?
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("独立浏览资料")).font(.headline)
            Text(tr("各套资料分别保存网站登录、书签、历史、浏览设置和本地密码。"))
                .font(.callout).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 9) {
                    row(name: tr("默认资料"), profile: nil)
                    ForEach(profiles) { profile in row(name: profile.name, profile: profile) }
                }.frame(maxWidth: .infinity)
            }.frame(maxHeight: 190)
            if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
            HStack {
                TextField(tr("资料名称"), text: $draft).onSubmit(save)
                Button(tr(editing == nil ? "创建资料" : "保存名称"), action: save)
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if editing != nil { Button(tr("取消")) { editing = nil; draft = "" } }
            }
            HStack {
                Spacer()
                Button(tr("关闭")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(20).frame(width: 440).disabled(busy).onAppear(perform: reload)
    }

    private func row(name: String, profile: BrowserProfile?) -> some View {
        HStack {
            Text(name)
            Spacer()
            if let profile {
                Button(tr("重命名…")) { editing = profile; draft = profile.name }
            }
            let current = profile?.id == LocalFiles.namedProfileID
            Button(tr(current ? "当前资料" : "打开资料")) {
                Task { await open(profile) }
            }.disabled(current)
        }.frame(maxWidth: .infinity)
    }

    private func reload() {
        do { profiles = try BrowserProfileRegistry.read() }
        catch { message = tr("无法读取浏览资料列表") }
    }

    private func save() {
        do {
            let isNew = editing == nil
            let profile = try BrowserProfileRegistry.save(name: draft, id: editing?.id)
            editing = nil; draft = ""; message = nil
            reload()
            if isNew { Task { await open(profile) } }
        } catch let error as CocoaError where error.code == .fileWriteFileExists {
            message = tr("已有同名的浏览资料")
        } catch { message = tr("无法保存浏览资料") }
    }

    @MainActor private func open(_ profile: BrowserProfile?) async {
        busy = true
        defer { busy = false }
        do { try await BrowserProfileRegistry.open(profile) }
        catch { message = tr("无法打开浏览资料") }
    }
}
