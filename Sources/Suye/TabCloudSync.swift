import AppKit
import CloudKit
import Combine
import CryptoKit
import SwiftUI

@MainActor
final class TabCloudSync: ObservableObject {
    enum Status: String {
        case unavailable = "当前版本尚未开放 iCloud 标签页同步"
        case disabled = "已关闭"
        case syncing = "正在同步标签页…"
        case synced = "标签页已同步"
        case differentAccount = "Apple 账号已更改，标签页同步已暂停"
        case signedOut = "请在系统设置中登录 iCloud"
        case failed = "标签页同步失败，请重试"
        case removalPending = "等待从 iCloud 移除此设备的标签页"
    }

    private struct Settings: Codable {
        var device = UUID()
        var enabled = false
        var account: String?
        var removalPending = false
    }

    private let store: BrowserStore
    private let container: CKContainer?
    private let recordID = CKRecord.ID(recordName: "open-tabs-v1")
    private static let file = "TabCloudSync.json"
    private var settings: Settings
    private var observations = Set<AnyCancellable>()
    private var task: Task<Void, Never>?
    private var generation = UUID()

    @Published private(set) var status: Status
    @Published private(set) var enabled: Bool
    @Published private(set) var remoteDevices: [SharedBrowserDevice] = []

    var available: Bool { container != nil }

    init(store: BrowserStore) {
        self.store = store
        let identifier = LocalFiles.namedProfileID == nil ? Bundle.main.object(forInfoDictionaryKey: "SuyeTabSyncContainer") as? String : nil
        container = identifier.map { CKContainer(identifier: $0) }
        settings = LocalFiles.read(Settings.self, name: Self.file) ?? Settings()
        enabled = container != nil && settings.enabled
        status = container == nil ? .unavailable : settings.removalPending ? .removalPending : .disabled
    }

    func start() {
        guard available, observations.isEmpty else { return }
        Timer.publish(every: 75, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in self?.refresh() }.store(in: &observations)
        NotificationCenter.default.publisher(for: .CKAccountChanged).receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.accountDidChange() }.store(in: &observations)
        refresh()
    }

    func setEnabled(_ value: Bool) {
        guard available, enabled != value else { return }
        var next = settings
        next.enabled = value
        next.removalPending = !value && next.account != nil
        do {
            try save(next)
            invalidate()
            remoteDevices = []
            status = next.removalPending ? .removalPending : .disabled
            refresh()
        } catch { status = .failed }
    }

    func refresh() {
        guard (enabled || settings.removalPending), let container, task == nil, !store.isQuitting else { return }
        let run = generation
        status = settings.removalPending ? .removalPending : .syncing
        task = Task { [weak self] in
            guard let self else { return }
            defer {
                self.task = nil
                if run != self.generation { self.refresh() }
            }
            for attempt in 0..<3 {
                do { try await self.sync(container, run: run); return }
                catch let error as CKError where error.code == .serverRecordChanged && attempt < 2 { continue }
                catch {
                    guard self.generation == run, !Task.isCancelled else { return }
                    self.remoteDevices = []
                    if case SyncFailure.accountChanged = error { self.status = .differentAccount }
                    else if (error as? CKError)?.code == .notAuthenticated { self.status = .signedOut }
                    else { self.status = self.settings.removalPending ? .removalPending : .failed }
                    return
                }
            }
        }
    }

    private enum SyncFailure: Error { case accountChanged, invalidSnapshot, superseded }

    private func invalidate() {
        generation = UUID()
    }

    private func accountDidChange() {
        invalidate()
        remoteDevices = []
        refresh()
    }

    func useCurrentAccount() {
        guard status == .differentAccount else { return }
        var next = Settings()
        next.enabled = settings.enabled
        do {
            try save(next)
            invalidate()
            refresh()
        } catch { status = .failed }
    }

    func open(_ tab: SharedBrowserDevice.Tab) {
        guard enabled, !store.isQuitting,
              let destination = SharedBrowserDevice.Tab(title: tab.title, address: tab.address) else { return }
        store.openInRegularBrowserWindow(destination.address)
    }

    private func save(_ next: Settings) throws {
        try LocalFiles.write(next, name: Self.file)
        settings = next
        enabled = next.enabled
    }

    private func localTabs() -> [SharedBrowserDevice.Tab] {
        let regular = store.windows.filter { !$0.closing && !$0.isQuickLink }.flatMap(\.ids)
        let tabs = regular.compactMap { store.tabs[$0] }.sorted { $0.lastUsedAt > $1.lastUsedAt }
        var seen = Set<String>()
        return Array(tabs.compactMap { SharedBrowserDevice.Tab(title: $0.displayTitle, address: $0.url) }
            .filter { seen.insert($0.address).inserted }.prefix(SharedBrowserTabs.maximumTabs))
    }

    private func sync(_ container: CKContainer, run: UUID) async throws {
        guard try await container.accountStatus() == .available else { throw CKError(.notAuthenticated) }
        let recordName = try await container.userRecordID().recordName
        guard generation == run else { throw SyncFailure.superseded }
        let account = SHA256.hash(data: Data(recordName.utf8)).map { String(format: "%02x", $0) }.joined()
        if let previous = settings.account, previous != account { throw SyncFailure.accountChanged }
        if settings.account == nil {
            var next = settings
            next.account = account
            try save(next)
        }
        let database = container.privateCloudDatabase
        let (record, existing) = try await fetch(database)
        guard generation == run else { throw SyncFailure.superseded }
        let now = Date()
        var snapshot = existing
        let own = snapshot.devices.first { $0.id == settings.device }
        snapshot.devices.removeAll { $0.id == settings.device }
        if enabled {
            let tabs = localTabs()
            let name = String((Host.current().localizedName ?? "Mac").prefix(80))
            if let own, own.tabs == tabs, own.name == name, now.timeIntervalSince(own.updatedAt) < 3600 {
                snapshot.devices.append(own)
            } else {
                snapshot.devices.append(SharedBrowserDevice(id: settings.device, name: name, updatedAt: now, tabs: tabs))
            }
        }
        snapshot.repair(now: now)
        if snapshot != existing, enabled || record != nil {
            try await upload(snapshot, record: record, database: database)
        }
        guard generation == run else { return }
        if settings.removalPending {
            var next = settings
            next.removalPending = false
            try save(next)
        }
        remoteDevices = enabled ? snapshot.devices.filter { $0.id != settings.device && !$0.tabs.isEmpty } : []
        status = enabled ? .synced : .disabled
    }

    private func fetch(_ database: CKDatabase) async throws -> (CKRecord?, SharedBrowserTabs) {
        let record: CKRecord
        do { record = try await database.record(for: recordID) }
        catch let error as CKError where error.code == .unknownItem { return (nil, SharedBrowserTabs()) }
        guard let asset = record["snapshot"] as? CKAsset, let file = asset.fileURL,
              let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= SharedBrowserTabs.maximumBytes else { throw SyncFailure.invalidSnapshot }
        let snapshot = try JSONDecoder().decode(SharedBrowserTabs.self, from: Data(contentsOf: file))
        return (record, snapshot)
    }

    private func upload(_ snapshot: SharedBrowserTabs, record previous: CKRecord?, database: CKDatabase) async throws {
        let encoded = try JSONEncoder().encode(snapshot)
        guard encoded.count <= SharedBrowserTabs.maximumBytes else { throw SyncFailure.invalidSnapshot }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("Tabs.json")
        try encoded.write(to: file)
        let record = previous ?? CKRecord(recordType: "SuyeOpenTabs", recordID: recordID)
        record["snapshot"] = CKAsset(fileURL: file)
        let outcome = try await database.modifyRecords(saving: [record], deleting: [], savePolicy: .ifServerRecordUnchanged, atomically: false)
        guard let result = outcome.saveResults[recordID] else { throw SyncFailure.invalidSnapshot }
        _ = try result.get()
    }
}

struct TabCloudSettings: View {
    @ObservedObject var sync: TabCloudSync
    @State private var showingDevices = false
    @State private var confirmingAccount = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsControlRow(title: "iCloud 标签页同步", detail: "将此设备名和打开标签的标题与网址同步到你的 iCloud。", symbol: "rectangle.on.rectangle") {
                HStack(spacing: 8) {
                    if sync.status == .differentAccount {
                        Button(tr("使用当前账号…")) { confirmingAccount = true }
                    } else if sync.enabled {
                        Button(tr("其他设备的标签页…")) { showingDevices = true }
                    }
                    Toggle(tr("iCloud 标签页同步"), isOn: Binding(get: { sync.enabled }, set: sync.setEnabled))
                        .labelsHidden().toggleStyle(.switch).controlSize(.small).disabled(!sync.available)
                }
            }
            Text(tr(sync.status.rawValue)).font(.caption).settingsSecondaryText().padding(.vertical, 5)
        }
        .alert(tr("使用当前账号…"), isPresented: $confirmingAccount) {
            Button(tr("取消"), role: .cancel) {}
            Button(tr("继续")) { sync.useCurrentAccount() }
        } message: {
            Text(tr("此 Mac 将重新绑定标签页同步。旧账号中的设备记录十四天后不再显示。"))
        }
        .sheet(isPresented: $showingDevices) {
            SharedBrowserTabsPanel(sync: sync)
        }
    }
}

struct SharedBrowserTabsPanel: View {
    @ObservedObject var sync: TabCloudSync
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(tr("其他设备的标签页…")).font(.headline)
                Spacer()
                Button(tr("立即同步")) { sync.refresh() }.disabled(sync.status == .syncing)
                Button(tr("关闭")) { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding([.top, .leading, .trailing], 14)
            if sync.remoteDevices.isEmpty {
                Text(tr(sync.status == .synced ? "其他设备暂无可打开的标签页" : sync.status.rawValue))
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(sync.remoteDevices) { device in
                        Section(device.name) {
                            ForEach(device.tabs) { tab in
                                Button {
                                    dismiss()
                                    sync.open(tab)
                                } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(tab.title.isEmpty ? tab.address : tab.title).lineLimit(1)
                                        Text(tab.address).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }.frame(width: 500, height: 380).onAppear { sync.refresh() }
    }
}
