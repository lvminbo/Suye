import Foundation

@main enum DiagnosticLogTests {
    static func main() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SuyeDiagnosticTests-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = DiagnosticLog(directory: folder, maxFileSize: 1)
        let destination = folder.appendingPathComponent("export.jsonl")

        log.record(.debug, "test.debug")
        log.record(.info, "test.info")
        log.record(.warning, "test.warning")
        log.record(.error, "test.error", error: NSError(domain: NSCocoaErrorDomain, code: 257,
            userInfo: [NSLocalizedDescriptionKey: "/private/personal-file.html"]))
        log.beginStartup()
        try log.export(to: destination)
        let first = try String(contentsOf: destination, encoding: .utf8)
        precondition(!first.contains("personal-file") && !first.contains("startup.interrupted"))
        let rows = try first.split(separator: "\n").map { try JSONSerialization.jsonObject(with: Data($0.utf8)) as! [String: Any] }
        precondition(Set(rows.compactMap { $0["level"] as? String }) == ["warning", "error"])
        let errorRow = rows.first { $0["event"] as? String == "test.error" }!
        precondition(errorRow["schema_version"] as? Int == 1 && errorRow["session_id"] is String)
        precondition((errorRow["context"] as? [String: String])?["error_code"] == "257")
        log.finishStartup()
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        precondition(files.allSatisfy { !$0.hasSuffix(".pending") })

        for index in 0..<20 { log.record(.warning, "test.rotation", ["index": String(index)]) }
        try log.export(to: destination)
        let rotated = try String(contentsOf: destination, encoding: .utf8)
        precondition(rotated.split(separator: "\n").count == 12)
        precondition(rotated.contains("\"index\":\"19\"") && !rotated.contains("test.error"))
        print("PASS: diagnostic levels, structured export, startup marker cleanup, privacy and rotation")
    }
}
