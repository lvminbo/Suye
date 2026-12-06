import AppKit
import CloudKit
import Combine
import CryptoKit

@MainActor
final class BookmarkCloudSync: ObservableObject {
    enum Status: String {
        case unavailable = "当前安装包未配置 iCloud"
        case off = "已关闭"
        case waiting = "等待同步"
        case syncing = "正在同步书签…"
        case synced = "书签已同步"
        case offline = "等待网络连接"
        case signedOut = "请在系统设置中登录 iCloud"
        case otherAccount = "Apple 账号已更改，书签同步已暂停"
        case failed = "书签同步失败，请重试"
    }

    private struct ApplyJob: Codable, Equatable {
        var id = UUID()
        var expected: [BookmarkSyncItem]
        var target: BookmarkSyncTree
        var server: Snapshot
        var serverTag: String?
    }

    private struct Snapshot: Codable, Equatable {
        var tree = BookmarkSyncTree()
        var recentCommits: [UUID] = []
    }

    private struct Outgoing: Codable, Equatable {
        var id = UUID()
        var tree: BookmarkSyncTree
    }

    private struct Journal: Codable, Equatable {
        var enabled = false
        var account: String?
        var library: UUID?
        var ancestor: BookmarkSyncTree?
        var serverTag: String?
        var recentCommits: [UUID] = []
        var outgoing: Outgoing?
        var bindings: [String: String] = [:]
        var apply: ApplyJob?
    }

    private struct Library: Decodable {
        var identity: UUID
        var items: [BookmarkSyncItem]
    }

    private struct ApplyReply: Decodable {
        var stale: Bool?
        var bindings: [String: String]?
    }

    private static let journalName = "BookmarkCloudSync.json"
    private let bookmarks: ChromiumBookmarks
    private let container: CKContainer?
    private let recordID = CKRecord.ID(recordName: "bookmarks-v1")
    private var journal: Journal
    private var subscriptions = Set<AnyCancellable>()
    private var task: Task<Void, Never>?
    private var generation = UUID()

    @Published private(set) var enabled = false
    @Published private(set) var status: Status

    var available: Bool { container != nil }

    init(bookmarks: ChromiumBookmarks) {
        self.bookmarks = bookmarks
        let identifier = LocalFiles.namedProfileID == nil ? Bundle.main.object(forInfoDictionaryKey: "SuyeBookmarkSyncContainer") as? String : nil
        container = identifier.map { CKContainer(identifier: $0) }
        journal = LocalFiles.read(Journal.self, name: Self.journalName) ?? Journal()
        let startsEnabled = journal.enabled && container != nil
        enabled = startsEnabled
        status = container == nil ? .unavailable : startsEnabled ? .waiting : .off
    }

    func start() {
        guard available, subscriptions.isEmpty else { return }
        bookmarks.$roots.removeDuplicates().dropFirst()
            .debounce(for: .seconds(2), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.syncNow() }.store(in: &subscriptions)
        bookmarks.$ready.removeDuplicates().filter { $0 }
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.syncNow() }.store(in: &subscriptions)
        Timer.publish(every: 60, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in self?.syncNow() }.store(in: &subscriptions)
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.syncNow() }.store(in: &subscriptions)
        NotificationCenter.default.publisher(for: .CKAccountChanged).receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.cancel()
                self?.syncNow()
            }.store(in: &subscriptions)
    }

    func setEnabled(_ wanted: Bool) {
        guard available, wanted != enabled else { return }
        var next = journal
        next.enabled = wanted
        do {
            try save(next)
            if wanted { status = .waiting; syncNow() }
            else { cancel(); status = .off }
        } catch { status = .failed }
    }

    func useCurrentAccount() {
        guard enabled, status == .otherAccount else { return }
        do {
            try save(Journal(enabled: true))
            status = .waiting
            syncNow()
        } catch { status = .failed }
    }

    func syncNow() {
        guard enabled, bookmarks.ready, let container, task == nil else { return }
        let run = generation
        status = .syncing
        task = Task { [weak self] in
            guard let self else { return }
            defer { if self.generation == run { self.task = nil } }
            var conflicts = 0
            while true {
                do {
                    try await self.synchronize(container)
                    self.status = .synced
                    return
                } catch {
                    guard !Task.isCancelled, self.generation == run else { return }
                    if conflicts < 2 && self.canRetryImmediately(error) {
                        conflicts += 1
                        continue
                    }
                    self.report(error)
                    return
                }
            }
        }
    }

    private func cancel() {
        generation = UUID()
        task?.cancel()
        task = nil
    }

    private func save(_ next: Journal) throws {
        guard next != journal else { return }
        try LocalFiles.write(next, name: Self.journalName)
        journal = next
        enabled = next.enabled && available
    }

    private func checkAccount(_ container: CKContainer) async throws -> String {
        let accountStatus = try await container.accountStatus()
        try Task.checkCancellation()
        if accountStatus == .temporarilyUnavailable { throw CKError(.serviceUnavailable) }
        guard accountStatus == .available else { throw CKError(.notAuthenticated) }
        let id = try await container.userRecordID().recordName
        try Task.checkCancellation()
        // Keep an opaque binding in the local profile, independent of the Apple email.
        let key = SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
        if let previous = journal.account, previous != key { throw BookmarkSyncError.accountChanged }
        return key
    }

    private func synchronize(_ container: CKContainer) async throws {
        let account = try await checkAccount(container)
        if journal.account == nil {
            var next = journal
            next.account = account
            try save(next)
        }
        if let job = journal.apply {
            let library = try await readLocal()
            try Task.checkCancellation()
            if journal.library == library.identity { try await finish(job) }
        }
        let database = container.privateCloudDatabase
        let (record, remote) = try await fetch(database)
        try Task.checkCancellation()

        let latest = try await readLocal()
        try Task.checkCancellation()
        if journal.library != latest.identity {
            // A fresh Chromium profile has no deletions to share with other Macs.
            var next = journal
            next.library = latest.identity
            next.ancestor = nil
            next.bindings = [:]
            next.outgoing = nil
            next.apply = nil
            try save(next)
        }
        let local = latest.items
        var base = journal.ancestor
        if let pending = journal.outgoing, remote.recentCommits.contains(pending.id) {
            // The previous upload committed even though the app did not receive
            // its reply. Use that snapshot as the common ancestor.
            base = pending.tree
        }
        let captured = try BookmarkSyncTree.capture(local, bindings: journal.bindings, firstSync: base == nil)
        let merged = try BookmarkSyncTree.merge(base: base ?? BookmarkSyncTree(), local: captured.tree, remote: remote.tree)
        var next = journal
        next.bindings = captured.bindings
        if merged != captured.tree {
            _ = try await checkAccount(container)
            let job = ApplyJob(expected: local, target: merged, server: remote, serverTag: record?.recordChangeTag)
            next.apply = job
            try save(next)
            try await finish(job)
            next = journal
        }

        var tag = record?.recordChangeTag
        var commits = remote.recentCommits
        if merged != remote.tree {
            _ = try await checkAccount(container)
            let outgoing = Outgoing(tree: merged)
            commits = Array((commits + [outgoing.id]).suffix(32))
            next.outgoing = outgoing
            try save(next)
            tag = try await upload(Snapshot(tree: merged, recentCommits: commits), over: record, to: database)
            try Task.checkCancellation()
        }
        next.outgoing = nil
        next.ancestor = tag == nil ? nil : merged
        next.serverTag = tag
        next.recentCommits = commits
        try save(next)
    }

    private func readLocal() async throws -> Library {
        let raw = try await bookmarks.call(["op": "syncTree"])
        let data = try JSONSerialization.data(withJSONObject: raw)
        guard data.count <= BookmarkSyncTree.maximumBytes else { throw BookmarkSyncError.invalidTree }
        return try JSONDecoder().decode(Library.self, from: data)
    }

    private func finish(_ job: ApplyJob) async throws {
        let encoder = JSONEncoder()
        func json<T: Encodable>(_ value: T) throws -> Any {
            try JSONSerialization.jsonObject(with: encoder.encode(value))
        }
        guard let library = journal.library else { throw BookmarkSyncError.invalidTree }
        let reply = try await bookmarks.call(["op": "syncApply", "operation": job.id.uuidString,
            "identity": library.uuidString.lowercased(), "expected": try json(job.expected),
            "items": try json(job.target.items), "bindings": journal.bindings])
        try Task.checkCancellation()
        let result = try JSONDecoder().decode(ApplyReply.self, from: JSONSerialization.data(withJSONObject: reply))
        var next = journal
        next.apply = nil
        if result.stale == true {
            try save(next)
            throw BookmarkSyncError.interrupted
        }
        guard let bindings = result.bindings else { throw BookmarkSyncError.invalidTree }
        next.bindings = bindings
        // A cloud write can fail after local projection. Keep its remote parent
        // so subsequent rounds can still recognize both sets of edits.
        next.ancestor = job.serverTag == nil ? nil : job.server.tree
        next.serverTag = job.serverTag
        next.recentCommits = job.server.recentCommits
        next.outgoing = nil
        try save(next)
        try await bookmarks.refresh()
    }

    private func fetch(_ database: CKDatabase) async throws -> (CKRecord?, Snapshot) {
        let metadata = try await database.records(for: [recordID], desiredKeys: [])
        guard let response = metadata[recordID] else { throw BookmarkSyncError.cloudRejected }
        let record: CKRecord
        do { record = try response.get() }
        catch let error as CKError where error.code == .unknownItem {
            // An unexpected missing cloud database is not a collection-wide deletion.
            if journal.serverTag != nil { throw BookmarkSyncError.cloudReset }
            return (nil, Snapshot())
        }
        if record.recordChangeTag == journal.serverTag, let cached = journal.ancestor {
            return (record, Snapshot(tree: try cached.validated(), recentCommits: journal.recentCommits))
        }
        let full = try await database.record(for: recordID)
        guard let attachment = full["snapshot"] as? CKAsset, let url = attachment.fileURL,
              let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= BookmarkSyncTree.maximumBytes else { throw BookmarkSyncError.invalidTree }
        let data = try Data(contentsOf: url)
        var snapshot = try JSONDecoder().decode(Snapshot.self, from: data)
        guard snapshot.recentCommits.count <= 32 else { throw BookmarkSyncError.invalidTree }
        snapshot.tree = try snapshot.tree.validated()
        return (full, snapshot)
    }

    private func upload(_ snapshot: Snapshot, over previous: CKRecord?, to database: CKDatabase) async throws -> String {
        let data = try JSONEncoder().encode(snapshot)
        guard data.count <= BookmarkSyncTree.maximumBytes else { throw BookmarkSyncError.invalidTree }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("Bookmarks.json")
        try data.write(to: file)
        let record = previous ?? CKRecord(recordType: "SuyeBookmarkLibrary", recordID: recordID)
        record["snapshot"] = CKAsset(fileURL: file)
        let outcome = try await database.modifyRecords(saving: [record], deleting: [],
                                                         savePolicy: .ifServerRecordUnchanged, atomically: false)
        guard let result = outcome.saveResults[recordID],
              let tag = try result.get().recordChangeTag else { throw BookmarkSyncError.cloudRejected }
        return tag
    }

    private func canRetryImmediately(_ error: Error) -> Bool {
        (error as? BookmarkSyncError) == .interrupted || (error as? CKError)?.code == .serverRecordChanged
    }

    private func report(_ error: Error) {
        if (error as? BookmarkSyncError) == .accountChanged { status = .otherAccount; return }
        let code = (error as? CKError)?.code
        switch code {
        case .notAuthenticated: status = .signedOut
        case .networkFailure, .networkUnavailable, .serviceUnavailable, .requestRateLimited: status = .offline
        default:
            status = .failed
            let value = error as NSError
            DiagnosticLog.shared.record(.warning, "bookmarks.cloud_sync_failed",
                                        ["domain": value.domain, "code": String(value.code)])
        }
    }
}
