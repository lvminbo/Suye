import SwiftUI

struct ShortcutSettings: View {
    @ObservedObject var preferences: Preferences
    @State private var error = ""
    @State private var query = ""
    var body: some View {
        VStack(spacing: 0) {
            TextField(tr("搜索快捷键"), text: $query).textFieldStyle(.roundedBorder)
                .padding(.bottom, 12)
            SettingsControlRow(title: "切换最近使用的标签") { Text("⌃ Tab / ⌃⇧ Tab").font(.system(size: 13)).settingsSecondaryText() }
            ForEach(KeyboardAction.all.filter { query.isEmpty || tr($0.title).localizedCaseInsensitiveContains(query) || $0.defaultKey.label.localizedCaseInsensitiveContains(query) }) { action in
                SettingsControlRow(title: action.title) {
                    HStack(spacing: 8) {
                    ShortcutRecorder(shortcut: preferences.values.browsing.shortcuts?[action.id] ?? action.defaultKey) { candidate in
                        if let conflict = KeyboardAction.conflict(candidate, for: action.id, overrides: preferences.values.browsing.shortcuts ?? [:]) { error = tr("快捷键已用于") + ": " + tr(conflict); return false }
                        var keys = preferences.values.browsing.shortcuts ?? [:]; keys[action.id] = candidate
                        preferences.values.browsing.shortcuts = keys; return true
                    }.frame(width: 130, height: 28)
                    Button(tr("恢复默认")) {
                        var keys = preferences.values.browsing.shortcuts ?? [:]
                        if let conflict = KeyboardAction.conflict(action.defaultKey, for: action.id, overrides: keys) { error = tr("快捷键已用于") + ": " + tr(conflict); return }
                        keys.removeValue(forKey: action.id); preferences.values.browsing.shortcuts = keys
                    }.disabled(preferences.values.browsing.shortcuts?[action.id] == nil)
                    }
                }
            }
            Button(tr("恢复所有默认快捷键")) { preferences.values.browsing.shortcuts = nil }.padding(.top, 12)
        }.alert(tr("快捷键冲突"), isPresented: Binding(get: { !error.isEmpty }, set: { if !$0 { error = "" } })) { Button(tr("好")) { error = "" } } message: { Text(error) }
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
