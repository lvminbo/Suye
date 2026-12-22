import Foundation

struct SoftwareUpdateSettings: Codable, Equatable {
    var automaticallyChecks: Bool
    var automaticallyInstalls: Bool
}

struct SettingsBackup: Codable {
    enum Failure: Error {
        case invalid, unsupportedVersion, tooLarge
    }

    private struct Header: Decodable {
        let format: String
        let version: Int
    }

    private static let format = "app.suye.settings"
    private static let version = 1
    private static let maximumBytes = 8 * 1024 * 1024

    let format: String
    let version: Int
    private(set) var preferences: PreferencesData
    let extensions: [String: ExtensionSettings]
    let softwareUpdates: SoftwareUpdateSettings

    init(preferences: PreferencesData, installedExtensions: [ImportedExtension],
         softwareUpdates: SoftwareUpdateSettings) {
        format = Self.format
        version = Self.version
        self.preferences = preferences
        self.preferences.onboardingCompleted = nil
        self.preferences.browserOptions?.recentSearches = nil
        // Profile identifiers belong to this installation and must never redirect links on another.
        self.preferences.browserOptions?.externalLinkRules = preferences.browserOptions?.externalLinkRules?.filter { $0.profileID == nil }
        self.preferences.browserOptions?.shortcuts = KeyboardAction.supportedOverrides(preferences.browserOptions?.shortcuts)
        self.preferences.extensionSettings = nil
        extensions = Dictionary(installedExtensions.map { ($0.id, ExtensionSettings($0)) }, uniquingKeysWith: { first, _ in first })
        self.softwareUpdates = softwareUpdates
    }

    func write(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(self)
        guard data.count <= Self.maximumBytes else { throw Failure.tooLarge }
        try data.write(to: url, options: .atomic)
    }

    static func read(from url: URL) throws -> Self {
        guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { throw Failure.invalid }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        return try decode(file.read(upToCount: maximumBytes + 1) ?? Data())
    }

    static func decode(_ data: Data) throws -> Self {
        guard data.count <= maximumBytes else { throw Failure.tooLarge }
        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(Header.self, from: data), header.format == format else { throw Failure.invalid }
        guard header.version == version else { throw Failure.unsupportedVersion }
        guard var backup = try? decoder.decode(Self.self, from: data) else { throw Failure.invalid }
        let shortcuts = KeyboardAction.supportedOverrides(backup.preferences.browserOptions?.shortcuts)
        backup.preferences.browserOptions?.shortcuts = shortcuts
        guard backup.isValid else { throw Failure.invalid }
        return backup
    }

    func restoredPreferences(over current: PreferencesData, installedExtensions: [ImportedExtension]) -> PreferencesData {
        var restored = preferences
        restored.onboardingCompleted = current.onboardingCompleted
        let local = current.browsing.externalLinkRules?.filter { $0.profileID != nil } ?? []
        if restored.browsing.externalLinkRules != nil || !local.isEmpty {
            let domains = Set(local.map(\.domain))
            restored.browsing.externalLinkRules = local + (preferences.browsing.externalLinkRules ?? []).filter {
                $0.profileID == nil && !domains.contains($0.domain)
            }
        }
        if let searches = current.browserOptions?.recentSearches {
            restored.browsing.recentSearches = searches
        } else {
            restored.browserOptions?.recentSearches = nil
        }
        let installedIDs = Set(installedExtensions.map(\.id))
        let settings = (current.extensionSettings ?? [:]).merging(extensions) { _, imported in imported }
            .filter { installedIDs.contains($0.key) }
        restored.extensionSettings = settings.isEmpty ? nil : settings
        var isDirectory: ObjCBool = false
        if !FileManager.default.fileExists(atPath: restored.downloadDirectory, isDirectory: &isDirectory) || !isDirectory.boolValue {
            restored.downloadDirectory = PreferencesData().downloadDirectory
        }
        return restored
    }

    private var isValid: Bool {
        let websites = preferences.websites
        let engines = preferences.browsing.engines
        let shortcuts = preferences.browsing.shortcuts ?? [:]
        guard ["en", "zh-Hans"].contains(preferences.language), ["system", "light", "dark"].contains(preferences.theme),
              (50...300).contains(preferences.zoom), preferences.downloadDirectory.hasPrefix("/"),
              !preferences.downloadDirectory.utf8.contains(0),
              engines.allSatisfy(\.valid), Set(engines.map(\.id)).count == engines.count,
              Set(engines.map { $0.keyword.lowercased() }).count == engines.count else { return false }
        guard shortcuts.allSatisfy({ id, key in
            key == .unassigned || (key.key.count == 1 && (0...15).contains(key.modifiers) && key.modifiers & 11 != 0 &&
                KeyboardAction.conflict(key, for: id, overrides: shortcuts) == nil)
        }) else { return false }
        guard websites.rules.allSatisfy({ origin, policies in
            WebsiteOrigin.parse(origin) == origin && policies.allSatisfy { kind, policy in
                WebsitePermission(rawValue: kind) != nil && ["allow", "block"].contains(policy)
            }
        }) else { return false }
        let launchPages = preferences.launchPages ?? []
        guard launchPages.count <= 20, Set(launchPages).count == launchPages.count,
              launchPages.allSatisfy({ PreferencesData.webAddress($0) == $0 }),
              preferences.homePage.map({ PreferencesData.webAddress($0) == $0 }) ?? true else { return false }
        return (preferences.siteAppearances ?? [:]).allSatisfy { origin, appearance in
            WebsiteOrigin.parse(origin) == origin && appearance.hasValidCustomStyle &&
                appearance.hiddenSelectors.count <= SiteAppearance.maximumHiddenElements &&
                appearance.hiddenSelectors.allSatisfy(SiteAppearance.isSafeSelector)
        }
    }
}
