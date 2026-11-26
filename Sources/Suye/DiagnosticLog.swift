import Foundation
import OSLog

enum DiagnosticLevel: String, CaseIterable {
    case debug, info, warning, error

    var label: String {
        switch self {
        case .debug: return "调试"
        case .info: return "信息"
        case .warning: return "警告"
        case .error: return "错误"
        }
    }

    var priority: Int { Self.allCases.firstIndex(of: self) ?? 0 }
}

// Use fixed event names and non-personal context. Never pass an underlying
// error description, a website address, clipboard text, or a user's path here.
final class DiagnosticLog: @unchecked Sendable {
    static let shared = DiagnosticLog(directory: {
        let standard = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/Suye", isDirectory: true)
        if CommandLine.arguments.contains(where: { $0.hasPrefix("--profile=") }) ||
            ProcessInfo.processInfo.environment["SUYE_PROFILE_DIR"] != nil ||
            ProcessInfo.processInfo.environment["PACE_PROFILE_DIR"] != nil {
            let alternate = LocalFiles.directory.appendingPathComponent("Diagnostics", isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: alternate, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
                return alternate
            } catch { return standard }
        }
        return standard
    }(), minimum: DiagnosticLevel(rawValue: UserDefaults.standard.string(forKey: minimumKey) ?? "") ?? .warning)

    private static let minimumKey = "SuyeDiagnosticLevel"
    private static let systemLog = Logger(subsystem: "com.suye.browser", category: "diagnostics")
    private let lock = NSLock()
    private let directory: URL
    private let session = UUID().uuidString
    private let pid = ProcessInfo.processInfo.processIdentifier
    private let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
    private let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"
    private let chromium = Bundle.main.object(forInfoDictionaryKey: "SuyeChromiumVersion") as? String ?? "unknown"
    private let os = ProcessInfo.processInfo.operatingSystemVersionString
    private let maxFileSize: Int
    private var minimum: DiagnosticLevel
    private var currentFile: URL?
    private var startupPhase: String?
    private var startupWatchdog: DispatchWorkItem?

    init(directory: URL, minimum: DiagnosticLevel = .warning, maxFileSize: Int = 512 * 1024) {
        self.directory = directory
        self.minimum = minimum
        self.maxFileSize = maxFileSize
    }

    var level: DiagnosticLevel {
        lock.lock(); defer { lock.unlock() }
        return minimum
    }

    func setLevel(_ level: DiagnosticLevel) {
        lock.lock(); defer { lock.unlock() }
        minimum = level
        UserDefaults.standard.set(level.rawValue, forKey: Self.minimumKey)
    }

    private var startupMarker: URL { directory.appendingPathComponent("startup-\(pid)-\(session).pending") }

    func beginStartup() {
        markStartup("profile")
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lock.lock(); defer { self.lock.unlock() }
            if let phase = self.startupPhase {
                self.write(.warning, "startup.first_window_timeout", ["phase": phase, "elapsed_seconds": "20"])
            }
        }
        startupWatchdog = work
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 20, execute: work)
    }

    func markStartup(_ phase: String) {
        lock.lock(); defer { lock.unlock() }
        guard startupPhase != phase else { return }
        startupPhase = phase
        write(.info, "startup.phase", ["phase": phase])
        do {
            try prepareDirectory()
            try line(.error, "startup.interrupted", ["phase": phase]).write(to: startupMarker, options: .atomic)
            for old in try recentFiles(prefix: "startup-", extension: "pending").dropFirst(12) { try? FileManager.default.removeItem(at: old) }
        } catch { Self.systemLog.error("diagnostics.startup_marker_failed") }
    }

    func finishStartup() {
        lock.lock(); defer { lock.unlock() }
        guard startupPhase != nil else { return }
        startupPhase = nil
        startupWatchdog?.cancel()
        startupWatchdog = nil
        try? FileManager.default.removeItem(at: startupMarker)
    }

    func record(_ level: DiagnosticLevel, _ event: String, _ context: [String: String] = [:], error: Error? = nil) {
        lock.lock(); defer { lock.unlock() }
        guard level.priority >= minimum.priority else { return }
        var fields = context
        if let error {
            let failure = error as NSError
            let safeDomains = [NSCocoaErrorDomain, NSPOSIXErrorDomain, NSURLErrorDomain, NSOSStatusErrorDomain]
            fields["error_domain"] = safeDomains.contains(failure.domain) ? failure.domain : "Suye"
            fields["error_code"] = String(failure.code)
        }
        write(level, event, fields)
    }

    func export(to destination: URL) throws {
        lock.lock(); defer { lock.unlock() }
        try prepareDirectory()
        let files = try recentFiles(prefix: "events-", extension: "jsonl").prefix(12).reversed()
        let attempts = try recentFiles(prefix: "startup-", extension: "pending").prefix(12).reversed().filter { file in
            guard let pid = file.lastPathComponent.split(separator: "-").dropFirst().first.flatMap({ Int32($0) }),
                  pid > 0 else { return false }
            return kill(pid, 0) == -1 && errno == ESRCH
        }
        var data = Data()
        // Ignore an incomplete final line if another process is writing to a log.
        for file in Array(files) + attempts {
            guard let contents = try? Data(contentsOf: file), let end = contents.lastIndex(of: 0x0A) else { continue }
            data.append(contents[...end])
        }
        try data.write(to: destination, options: .atomic)
    }

    private func prepareDirectory() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }

    private func recentFiles(prefix: String, extension ext: String) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.creationDateKey, .isRegularFileKey, .isSymbolicLinkKey])
            .filter {
                guard $0.lastPathComponent.hasPrefix(prefix), $0.pathExtension == ext,
                      let values = try? $0.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { return false }
                return values.isRegularFile == true && values.isSymbolicLink != true
            }.sorted {
                let left = (try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                let right = (try? $1.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                return left > right
            }
    }

    private func line(_ level: DiagnosticLevel, _ event: String, _ fields: [String: String]) throws -> Data {
        let time = ISO8601DateFormatter()
        time.formatOptions.insert(.withFractionalSeconds)
        let row: [String: Any] = [
            "schema_version": 1, "timestamp": time.string(from: Date()), "level": level.rawValue, "event": event,
            "session_id": session, "process_id": pid, "app_version": appVersion, "build": build, "chromium_version": chromium,
            "macos": os, "context": fields
        ]
        var data = try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])
        data.append(0x0A)
        return data
    }

    private func write(_ level: DiagnosticLevel, _ event: String, _ fields: [String: String]) {
        guard level.priority >= minimum.priority else { return }
        do {
            let data = try line(level, event, fields)
            let bytes = currentFile.flatMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize }
            if (bytes ?? maxFileSize) + data.count > maxFileSize {
                try prepareDirectory()
                let file = directory.appendingPathComponent("events-\(UUID().uuidString).jsonl")
                try data.write(to: file, options: .atomic)
                currentFile = file
                for old in try recentFiles(prefix: "events-", extension: "jsonl").dropFirst(12) { try? FileManager.default.removeItem(at: old) }
            } else if let currentFile {
                let handle = try FileHandle(forWritingTo: currentFile)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: data)
            }
        } catch {
            currentFile = nil
            Self.systemLog.error("diagnostics.write_failed event=\(event, privacy: .public) level=\(level.rawValue, privacy: .public)")
        }
    }
}
