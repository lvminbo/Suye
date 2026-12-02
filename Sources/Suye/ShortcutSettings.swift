import SwiftUI

struct ShortcutSettings: View {
    @ObservedObject var preferences: Preferences
    @State private var error = ""
    @State private var query = ""
    private let cycleLabel = "⌃ Tab / ⌃⇧ Tab"
    private let tabSelectionLabel = "⌘1–9"

    var body: some View {
        let overrides = preferences.values.browsing.shortcuts ?? [:]
        let visible = KeyboardAction.all.filter { matches($0.title, (overrides[$0.id] ?? $0.defaultKey).label) }
        let showsCycle = matches("切换最近使用的标签", cycleLabel)
        let showsTabSelection = matches("按位置选择标签", tabSelectionLabel)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                TextField(tr("搜索快捷键"), text: $query).textFieldStyle(.roundedBorder)
                SettingsIconButton("arrow.counterclockwise", title: "恢复所有默认快捷键") {
                    preferences.values.browsing.shortcuts = nil
                }.disabled(overrides.isEmpty)
            }.padding(.bottom, 8)
            if matches("全局浏览快捷键", "⌃⌥⌘N") {
                SettingsControlRow(title: "全局浏览快捷键", detail: "Suye 运行时，在其他应用中按 ⌃⌥⌘N 可打开临时浏览窗口。") {
                    Toggle(tr("全局浏览快捷键"), isOn: Binding(
                        get: { preferences.values.browsing.enabled(.globalBrowsingShortcuts) },
                        set: { preferences.values.browsing.set(.globalBrowsingShortcuts, $0) }
                    )).labelsHidden().toggleStyle(.switch)
                }
                if let error = preferences.globalShortcutError {
                    Text(error).font(.caption).foregroundStyle(.red).padding(.bottom, 8)
                }
            }
            if showsCycle {
                SettingsControlRow(title: "切换最近使用的标签") {
                    Text(cycleLabel).font(.system(size: 13)).settingsSecondaryText()
                }
            }
            if showsTabSelection {
                SettingsControlRow(title: "按位置选择标签", detail: "⌘9 选择最后一个标签。") {
                    Text(tabSelectionLabel).font(.system(size: 13)).settingsSecondaryText()
                }
            }
            ForEach(visible) { action in
                SettingsControlRow(title: action.title) {
                    HStack(spacing: 6) {
                        ShortcutRecorder(shortcut: overrides[action.id] ?? action.defaultKey) { candidate in
                            changeShortcut(action, to: candidate)
                        }.frame(width: 110, height: 26)
                        SettingsIconButton("arrow.counterclockwise", title: "恢复默认") {
                            _ = changeShortcut(action, to: nil)
                        }.disabled(overrides[action.id] == nil)
                    }
                }
            }
            if visible.isEmpty && !showsCycle && !showsTabSelection {
                Text(tr("没有找到设置")).font(.caption).settingsSecondaryText().padding(.top, 8)
            }
        }
        .sheet(isPresented: Binding(get: { !error.isEmpty }, set: { if !$0 { error = "" } })) {
            SuyeDialog(title: tr("快捷键冲突"), message: error,
                       symbol: "keyboard", tone: .warning, actionTitle: tr("知道了")) { error = "" }
        }
    }

    private func matches(_ title: String, _ shortcut: String) -> Bool {
        query.isEmpty || tr(title).localizedCaseInsensitiveContains(query) || shortcut.localizedCaseInsensitiveContains(query)
    }

    private func changeShortcut(_ action: KeyboardAction, to candidate: BrowserShortcutKey?) -> Bool {
        var keys = preferences.values.browsing.shortcuts ?? [:]
        if let conflict = KeyboardAction.conflict(candidate ?? action.defaultKey, for: action.id, overrides: keys) {
            error = tr("快捷键已用于") + ": " + tr(conflict)
            return false
        }
        keys[action.id] = candidate
        preferences.values.browsing.shortcuts = keys
        return true
    }

}
private struct ShortcutRecorder: NSViewRepresentable {
    var shortcut: BrowserShortcutKey
    var save: (BrowserShortcutKey) -> Bool
    func makeNSView(context: Context) -> Recorder { let view = Recorder(); updateNSView(view, context: context); return view }
    func updateNSView(_ view: Recorder, context: Context) { view.shortcut = shortcut; view.save = save; if !view.recording { view.title = shortcut.label }; view.setAccessibilityLabel(tr("修改快捷键") + ": " + shortcut.label) }
    final class Recorder: NSButton {
        var shortcut = BrowserShortcutKey(key: "", modifiers: 1)
        var save: ((BrowserShortcutKey) -> Bool)?
        var recording = false
        override var acceptsFirstResponder: Bool { true }
        init() { super.init(frame: .zero); bezelStyle = .rounded; target = self; action = #selector(record) }
        required init?(coder: NSCoder) { fatalError() }
        @objc func record() { recording = true; title = tr("按下快捷键…"); window?.makeFirstResponder(self) }
        override func resignFirstResponder() -> Bool { recording = false; title = shortcut.label; return super.resignFirstResponder() }
        override func keyDown(with event: NSEvent) {
            if !recording { super.keyDown(with: event); return }
            if event.keyCode == 53 { recording = false; title = shortcut.label; return }
            let flags = event.modifierFlags
            guard !flags.intersection([.command, .control, .option]).isEmpty, let key = event.charactersIgnoringModifiers?.lowercased(), key.count == 1 else { NSSound.beep(); return }
            let bits = (flags.contains(.command) ? 1 : 0) | (flags.contains(.option) ? 2 : 0) | (flags.contains(.shift) ? 4 : 0) | (flags.contains(.control) ? 8 : 0)
            recording = false; _ = save?(BrowserShortcutKey(key: key, modifiers: bits)); title = shortcut.label
        }
        // Menu key equivalents must not execute while recording a replacement.
        override func performKeyEquivalent(with event: NSEvent) -> Bool { if recording { keyDown(with: event); return true }; return super.performKeyEquivalent(with: event) }
    }
}
