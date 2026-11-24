import AppKit
import JavaScriptCore

enum NoteDiagrams {
    static let workerArgument = "--render-note-diagram"
    private static let sourceLimit = 48 * 1024
    private static let outputLimit = 3 * 1024 * 1024
    private static let queue = DispatchQueue(label: "app.suye.notes.diagrams", qos: .userInitiated)
    private static let cache: NSCache<NSString, NSData> = {
        let cache = NSCache<NSString, NSData>(); cache.countLimit = 32; cache.totalCostLimit = 12 * 1024 * 1024
        return cache
    }()

    struct Result: Codable {
        let svg: String?
        let error: String?
    }

    private final class RenderRequest: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false
        var shouldRender: Bool { lock.lock(); defer { lock.unlock() }; return !cancelled }
        func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    }

    static func render(_ source: String) async -> Result {
        guard source.utf8.count <= sourceLimit else { return Result(svg: nil, error: tr("图表源码过长")) }
        if let cached = cache.object(forKey: source as NSString), let svg = String(data: cached as Data, encoding: .utf8) {
            return Result(svg: svg, error: nil)
        }
        let request = RenderRequest()
        return await withTaskCancellationHandler(operation: {
            await withCheckedContinuation { continuation in
                queue.async {
                    guard request.shouldRender else { continuation.resume(returning: Result(svg: nil, error: nil)); return }
                    let result = renderInWorker(source)
                    if let svg = result.svg { let data = Data(svg.utf8); cache.setObject(data as NSData, forKey: source as NSString, cost: data.count) }
                    continuation.resume(returning: result)
                }
            }
        }, onCancel: { request.cancel() })
    }

    private static func renderInWorker(_ source: String) -> Result {
        let fallback = Result(svg: nil, error: tr("无法渲染 PlantUML"))
        guard let executable = Bundle.main.executableURL else { return fallback }
        let input = Pipe(), output = Pipe(), process = Process()
        process.executableURL = executable
        process.arguments = [workerArgument]
        process.standardInput = input; process.standardOutput = output; process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return fallback }
        let timeout = DispatchWorkItem {
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 8, execute: timeout)
        do { try input.fileHandleForWriting.write(contentsOf: Data(source.utf8)) } catch {}
        try? input.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit(); timeout.cancel()
        guard data.count <= outputLimit, let value = try? JSONDecoder().decode(Result.self, from: data) else { return fallback }
        if let svg = value.svg, !SafeNoteSVG.accepts(svg) { return fallback }
        return value.error == "external" ? Result(svg: nil, error: tr("PlantUML 图表仅使用本地源码")) : value
    }

    static func runWorker() {
        var data = Data()
        do {
            while data.count <= sourceLimit, let chunk = try FileHandle.standardInput.read(upToCount: sourceLimit + 1 - data.count), !chunk.isEmpty {
                data.append(chunk)
            }
        } catch { return }
        guard data.count <= sourceLimit, let source = String(data: data, encoding: .utf8) else { return }
        let result = draw(source)
        if let bytes = try? JSONEncoder().encode(result), bytes.count <= outputLimit {
            try? FileHandle.standardOutput.write(contentsOf: bytes)
        }
    }

    private static func draw(_ source: String) -> Result {
        let failure = Result(svg: nil, error: "PlantUML")
        let lines = source.components(separatedBy: "\n")
        if lines.contains(where: { line in
            let text = line.trimmingCharacters(in: .whitespaces).lowercased()
            return text.hasPrefix("!include") || text.hasPrefix("!import") || text.hasPrefix("!theme") && text.contains(" from ")
        }) { return Result(svg: nil, error: "external") }
        guard let url = Bundle.main.url(forResource: "engine", withExtension: "js", subdirectory: "PlantUML"),
              let script = try? String(contentsOf: url, encoding: .utf8),
              let exports = script.range(of: "\nexport {", options: .backwards),
              let context = JSContext() else { return failure }
        var failed = false
        context.exceptionHandler = { _, _ in failed = true }
        // No filesystem, DOM, or networking APIs are installed in the worker's JS context.
        context.evaluateScript("globalThis.console={log(){},error(){},warn(){},debug(){}}; globalThis.jobs=[]; globalThis.setTimeout=(f,_ms,...args)=>jobs.push(()=>f(...args));")
        context.evaluateScript(String(script[..<exports.lowerBound]) + "\nglobalThis.drawNote = nsptjh_PlantUMLHeadless_renderSvg$exported$2;")
        guard !failed else { return failure }
        var prepared = lines
        if let start = prepared.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("@startuml") }) {
            prepared.insert("!pragma layout smetana", at: start + 1)
        } else if !prepared.contains(where: { $0.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("@start") }) {
            prepared.insert(contentsOf: ["@startuml", "!pragma layout smetana"], at: 0)
            prepared.append("@enduml")
        }
        context.setObject(prepared.joined(separator: "\n"), forKeyedSubscript: "diagramSource" as NSString)
        context.evaluateScript("globalThis.diagramResult=null; drawNote(diagramSource, value=>diagramResult=value);")
        for _ in 0..<512 {
            if failed { break }
            if let value = context.objectForKeyedSubscript("diagramResult"), !value.isNull, !value.isUndefined,
               let json = value.toString().data(using: .utf8), json.count <= outputLimit,
               let result = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any] {
                return Result(svg: result["svg"] as? String, error: result["errorMessage"] as? String)
            }
            context.evaluateScript("if (jobs.length) jobs.shift()();")
        }
        return failure
    }
}

private final class SafeNoteSVG: NSObject, XMLParserDelegate {
    private var root = true
    private var valid = true
    static func accepts(_ svg: String) -> Bool {
        guard !svg.localizedCaseInsensitiveContains("<!doctype"), !svg.localizedCaseInsensitiveContains("<?xml-stylesheet") else { return false }
        let parser = XMLParser(data: Data(svg.utf8)), check = SafeNoteSVG()
        parser.delegate = check
        parser.shouldResolveExternalEntities = false
        return parser.parse() && check.valid && !check.root
    }
    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        let name = elementName.lowercased().split(separator: ":").last ?? ""
        let unsuitable = ["script", "foreignobject", "style", "iframe", "audio", "video"].contains(name)
        let external = attributes.contains { key, value in
            let key = key.lowercased().split(separator: ":").last ?? ""
            let value = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if key.hasPrefix("on") { return true }
            if key == "href" || key == "src" { return !value.hasPrefix("#") && !value.hasPrefix("data:image/png;base64,") }
            return value.contains("@import") || value.components(separatedBy: "url(").dropFirst().contains { !$0.hasPrefix("#") }
        }
        if (root && name != "svg") || unsuitable || external { valid = false; parser.abortParsing() }
        root = false
    }
}
