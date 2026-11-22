#!/bin/zsh
# Standalone macOS uninstaller; never permanently erases application data.
set -eu
suye_script_dir="${0:A:h}"
suye_uninstall_temp="$(/usr/bin/mktemp -d "${TMPDIR:-/tmp/}suye-uninstall.XXXXXX")"
trap '/bin/rm -rf -- "$suye_uninstall_temp"' EXIT
cat > "$suye_uninstall_temp/main.swift" <<'SWIFT'
import AppKit
import CoreFoundation

let fm = FileManager.default
let suyeIDs: Set<String> = [
    "app.pace.browser", "app.pace.browser.qa", "app.pace.browser.drag.qa", "app.pace.browser.bookmarks.qa",
    "app.suye.browser.qa", "app.suye.browser.drag.qa", "app.suye.browser.bookmarks.qa"
]
struct UninstallError: Error, CustomStringConvertible { let description: String }
func exists(_ u: URL) -> Bool { fm.fileExists(atPath: u.path) || (try? u.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true }
func suyeApp(_ u: URL) -> Bool {
    guard u.pathExtension == "app", (try? u.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true,
          let data = try? Data(contentsOf: u.appendingPathComponent("Contents/Info.plist")), data.count < 1_048_576,
          let p = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
          let id = p["CFBundleIdentifier"] as? String else { return false }
    return suyeIDs.contains(id)
}
func apps(in root: URL, depth: Int = 3) -> [URL] {
    var found: [URL] = []
    var budget = 6000
    func walk(_ u: URL, _ remaining: Int) {
        guard budget > 0 else { return }; budget -= 1
        guard let v = try? u.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey]), v.isSymbolicLink != true else { return }
        if u.pathExtension == "app" { if suyeApp(u) { found.append(u) }; return }
        guard v.isDirectory == true, remaining > 0, !["node_modules", ".git", ".vendor", "Chromium", "Chromium-Suye"].contains(u.lastPathComponent) else { return }
        for child in (try? fm.contentsOfDirectory(at: u, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles])) ?? [] {
            walk(child, remaining - 1)
        }
    }
    walk(root, depth)
    return found
}
func compact(_ urls: [URL]) -> [URL] {
    let ordered = Array(Set(urls.map { $0.standardizedFileURL })).sorted { $0.path.count < $1.path.count }
    var result: [URL] = []
    for u in ordered where !result.contains(where: { u.path.hasPrefix($0.path + "/") }) { result.append(u) }
    return result.sorted { $0.path < $1.path }
}
func dataPaths(home: URL) -> [URL] {
    let library = home.appendingPathComponent("Library")
    var paths = ["Suye", "Pace"].flatMap { name in
        ["Application Support", "Caches", "Logs"].map { library.appendingPathComponent($0).appendingPathComponent(name) }
    }
    for id in suyeIDs {
        for path in ["Caches/\(id)", "Preferences/\(id).plist", "Saved Application State/\(id).savedState", "WebKit/\(id)", "HTTPStorages/\(id)", "HTTPStorages/\(id).binarycookies", "Logs/\(id)", "Containers/\(id)"] {
            paths.append(library.appendingPathComponent(path))
        }
        let byHost = library.appendingPathComponent("Preferences/ByHost")
        paths += ((try? fm.contentsOfDirectory(at: byHost, includingPropertiesForKeys: nil)) ?? []).filter { $0.lastPathComponent.hasPrefix(id + ".") && $0.pathExtension == "plist" }
    }
    return paths.filter(exists)
}
func moveAll(_ paths: [URL], move: (URL) throws -> Void) -> [String] {
    var failures: [String] = []
    for path in compact(paths) where exists(path) {
        do { try move(path); print("已移到废纸篓：\(path.path)") }
        catch { failures.append("\(path.path)：\(error.localizedDescription)") }
    }
    return failures
}
func selfTest() throws {
    let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("suye-uninstall-test-" + UUID().uuidString)
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    func fake(_ name: String, _ id: String) throws -> URL {
        let app = root.appendingPathComponent("Applications/" + name + ".app")
        try fm.createDirectory(at: app.appendingPathComponent("Contents"), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id], format: .xml, options: 0).write(to: app.appendingPathComponent("Contents/Info.plist"))
        return app
    }
    let suye = try fake("Renamed Suye", "app.pace.browser")
    let other = try fake("Suye", "other.vendor.browser")
    let qa = try fake("QA", "app.suye.browser.drag.qa")
    let alias = root.appendingPathComponent("Applications/Alias.app")
    try fm.createSymbolicLink(at: alias, withDestinationURL: other)
    let discovered = apps(in: root.appendingPathComponent("Applications"))
    guard discovered.count == 2, Set(discovered.map(\.lastPathComponent)) == Set([suye.lastPathComponent, qa.lastPathComponent]) else { throw UninstallError(description: "应用身份／符号链接测试失败") }
    let profile = root.appendingPathComponent("Library/Application Support/Pace")
    let freshProfile = root.appendingPathComponent("Library/Application Support/Suye")
    let chrome = root.appendingPathComponent("Library/Application Support/Google/Chrome")
    try fm.createDirectory(at: profile, withIntermediateDirectories: true)
    try fm.createDirectory(at: freshProfile, withIntermediateDirectories: true)
    try fm.createDirectory(at: chrome, withIntermediateDirectories: true)
    try Data("test".utf8).write(to: profile.appendingPathComponent("Preferences.json"))
    let paths = compact(discovered + dataPaths(home: root) + [profile.appendingPathComponent("Preferences.json")])
    guard paths.count == 4, exists(suye), exists(profile), exists(freshProfile), !paths.contains(chrome) else { throw UninstallError(description: "预览／去重／来源保护测试失败") }
    let trash = root.appendingPathComponent("TestTrash"); try fm.createDirectory(at: trash, withIntermediateDirectories: true)
    let failures = moveAll(paths) { try fm.moveItem(at: $0, to: trash.appendingPathComponent(UUID().uuidString + "-" + $0.lastPathComponent)) }
    guard failures.isEmpty, exists(chrome), exists(other), exists(alias), !exists(profile), !exists(freshProfile), apps(in: root.appendingPathComponent("Applications")).isEmpty,
          moveAll(paths, move: { _ in throw UninstallError(description: "重复执行不应移动不存在的项目") }).isEmpty else { throw UninstallError(description: "移动／保留其他应用／重复执行测试失败") }
    let protected = try fake("Protected", "app.pace.browser")
    guard moveAll([protected], move: { _ in throw UninstallError(description: "模拟权限不足") }).count == 1, exists(protected) else { throw UninstallError(description: "失败处理测试失败") }
    print("PASS：身份校验、别名保护、预览无修改、目录去重、资料范围、移动恢复、重复执行及失败反馈。")
}
func execute() throws {
    let arguments = Array(CommandLine.arguments.dropFirst())
    if arguments.contains("--self-test") { try selfTest(); return }
    if arguments.contains("--help") {
        print("用法：卸载SUYE.command [--preview | --yes] [额外的 SUYE.app 路径]\n默认先展示清单并确认；--preview 只预览；--yes 直接执行。移到废纸篓，不清空废纸篓。")
        return
    }
    var project: URL?
    var extras: [URL] = []
    var i = 0
    while i < arguments.count {
        let arg = arguments[i]
        if arg == "--project-root" {
            i += 1; guard i < arguments.count else { throw UninstallError(description: "缺少项目路径") }
            let u = URL(fileURLWithPath: arguments[i]).standardizedFileURL
            guard exists(u.appendingPathComponent("Sources/Suye/App.swift")), exists(u.appendingPathComponent("Resources/CEF.lock.json")) else { throw UninstallError(description: "项目目录无效") }
            project = u
        } else if !["--yes", "--preview"].contains(arg) {
            guard !arg.hasPrefix("-"), suyeApp(URL(fileURLWithPath: arg)) else { throw UninstallError(description: "只接受已校验身份的 SUYE.app 路径：\(arg)") }
            extras.append(URL(fileURLWithPath: arg))
        }
        i += 1
    }
    let home = fm.homeDirectoryForCurrentUser
    var roots = [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications"), home.appendingPathComponent("Downloads"), home.appendingPathComponent("Desktop")]
    if let project { roots += [project.appendingPathComponent("dist"), project.appendingPathComponent(".build")] }
    // Previous local test/build copies only; no traversal of other temporary data.
    let appPrefixes = ["suye-", "pace-"]
    for temp in compact([URL(fileURLWithPath: "/private/tmp"), fm.temporaryDirectory.resolvingSymlinksInPath()]) {
        roots += ((try? fm.contentsOfDirectory(at: temp, includingPropertiesForKeys: nil)) ?? []).filter { item in
            appPrefixes.contains { item.lastPathComponent.lowercased().hasPrefix($0) } || suyeApp(item)
        }
    }
    let running = NSWorkspace.shared.runningApplications.filter { suyeIDs.contains($0.bundleIdentifier ?? "") }
    let runningApps = running.compactMap(\.bundleURL).filter(suyeApp)
    let applications = compact(roots.flatMap { apps(in: $0, depth: 4) } + extras + runningApps)
    var data = dataPaths(home: home)
    if let project {
        data += ["qa-drag-only-profile", "qa-gestures-profile"].map { project.appendingPathComponent(".build/" + $0) }.filter(exists)
    }
    let targets = compact(applications + data)
    print("SUYE 卸载清单（\(applications.count) 个应用副本）：")
    for target in targets { print("  " + target.path) }
    print("\n将重置标签、收藏／书签、历史、Cookie、扩展和设置。保留源码、ZIP、已下载文件、其他浏览器及钥匙串条目。")
    if arguments.contains("--preview") { print("预览结束，未退出应用或修改资料。"); return }
    if !arguments.contains("--yes") {
        print("\n卸载并重置 SUYE？输入 y 后回车：", terminator: " "); fflush(stdout)
        guard readLine()?.lowercased() == "y" else { print("已取消。"); return }
    }
    for app in running { _ = app.terminate() }
    let deadline = Date().addingTimeInterval(15)
    while running.contains(where: { !$0.isTerminated }) && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
    guard running.allSatisfy(\.isTerminated) else { throw UninstallError(description: "SUYE 尚未退出。请处理网页退出提示、正常退出后重试；本次未移动任何资料。") }
    // All main apps have exited; refuse to move any app whose helper is still using it.
    let ps = Process(); ps.executableURL = URL(fileURLWithPath: "/bin/ps"); ps.arguments = ["-axo", "comm="]
    let pipe = Pipe(); ps.standardOutput = pipe; try ps.run()
    let processPaths = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""; ps.waitUntilExit()
    guard !applications.contains(where: { app in processPaths.split(separator: "\n").contains(where: { $0.hasPrefix(app.path + "/Contents/") }) }) else { throw UninstallError(description: "SUYE 子进程尚未结束，请稍后重新运行；本次未移动资料。") }
    var failures = moveAll(targets) { try fm.trashItem(at: $0, resultingItemURL: nil) }
    // Clear only Suye's cached CFPreferences domains so cfprefsd cannot restore old settings.
    for id in suyeIDs {
        for host in [kCFPreferencesAnyHost, kCFPreferencesCurrentHost] {
            if let keys = CFPreferencesCopyKeyList(id as CFString, kCFPreferencesCurrentUser, host) {
                CFPreferencesSetMultiple(nil, keys, id as CFString, kCFPreferencesCurrentUser, host)
                if !CFPreferencesSynchronize(id as CFString, kCFPreferencesCurrentUser, host) { failures.append("无法同步偏好：" + id) }
            }
        }
    }
    failures += moveAll(dataPaths(home: home)) { try fm.trashItem(at: $0, resultingItemURL: nil) }
    let leftovers = applications.filter(exists) + dataPaths(home: home)
    guard failures.isEmpty, leftovers.isEmpty else { throw UninstallError(description: "部分项目未完成：\n" + (failures + leftovers.map(\.path)).joined(separator: "\n")) }
    print("\n卸载完成。重新解压 SUYE.app 即可体验首次打开；可以反复运行。需要恢复时在废纸篓中找回原项目；不会自动清空废纸篓。")
    print("开发构建缓存及隔离测试资料保留；默认日常资料已重置。")
}
do { try execute() } catch { fputs("\n卸载未完成：\(error)\n", stderr); exit(1) }
SWIFT
suye_sdk="$(/usr/bin/xcrun --show-sdk-path)"
if [[ -d /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk ]]; then
  suye_sdk=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
fi
/usr/bin/xcrun swiftc -module-cache-path "${TMPDIR:-/tmp/}suye-uninstall-modules" -sdk "$suye_sdk" -target arm64-apple-macos14.0 "$suye_uninstall_temp/main.swift" -o "$suye_uninstall_temp/uninstall"
suye_project_args=()
if [[ -f "$suye_script_dir/../Sources/Suye/App.swift" && -f "$suye_script_dir/../Resources/CEF.lock.json" ]]; then
  suye_project_args=(--project-root "$suye_script_dir/..")
fi
"$suye_uninstall_temp/uninstall" "${suye_project_args[@]}" "$@"
