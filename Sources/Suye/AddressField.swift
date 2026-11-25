import SwiftUI

// Native field-editor selection is retained before a copy button takes focus.
// Standard NSTextField editing keeps IME composition and macOS shortcuts intact.
struct AddressField: NSViewRepresentable {
    @Environment(\.colorScheme) private var scheme
    @Binding var text: String
    @Binding var selection: NSRange
    var submit: () -> Void
    var cancel: () -> Void
    var moveSelection: ((Int) -> Void)? = nil
    var submitBackwards: (() -> Void)? = nil
    var submitAlternate: (() -> Void)? = nil
    var handleTab: (() -> Bool)? = nil
    var handleBackspace: (() -> Bool)? = nil
    var placeholder = "搜索或输入网址"
    var fontSize: CGFloat = 16
    var fontWeight: NSFont.Weight = .regular
    var themeText: ThemeTextPalette? = nil
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: text)
        field.isBezeled = false; field.drawsBackground = false; field.focusRingType = .none
        field.font = .systemFont(ofSize: fontSize, weight: fontWeight); field.placeholderString = tr(placeholder)
        field.usesSingleLineMode = true; field.lineBreakMode = .byTruncatingTail
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        applyAppearance(to: field)
        field.delegate = context.coordinator; context.coordinator.field = field
        field.setAccessibilityLabel(tr(placeholder))
        context.coordinator.requestInitialFocus()
        return field
    }
    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        field.font = .systemFont(ofSize: fontSize, weight: fontWeight)
        applyAppearance(to: field)
        if field.stringValue != text, (field.currentEditor() as? NSTextView)?.hasMarkedText() != true { field.stringValue = text }
        field.setAccessibilityLabel(tr(placeholder))
        context.coordinator.requestInitialFocus()
    }
    static func dismantleNSView(_ field: NSTextField, coordinator: Coordinator) { coordinator.field = nil }
    private func applyAppearance(to field: NSTextField) {
        let name: NSAppearance.Name = scheme == .dark ? .darkAqua : .aqua
        if field.appearance?.name != name { field.appearance = NSAppearance(named: name) }
        let color = themeText?.primary.nsColor ?? (scheme == .dark ? NSColor.white.withAlphaComponent(0.94) : NSColor(srgbRed: 0.13, green: 0.14, blue: 0.18, alpha: 1))
        let placeholderColor = themeText?.secondary.nsColor ?? color.withAlphaComponent(0.48)
        field.textColor = color
        field.placeholderAttributedString = NSAttributedString(string: tr(placeholder), attributes: [.font: NSFont.systemFont(ofSize: fontSize, weight: fontWeight), .foregroundColor: placeholderColor])
        if let editor = field.currentEditor() as? NSTextView { editor.appearance = field.appearance; editor.textColor = color; editor.insertionPointColor = color }
    }
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: AddressField
        weak var field: NSTextField?
        private var observer: NSObjectProtocol?
        private var keyObserver: NSObjectProtocol?
        private var alternateKeyMonitor: Any?
        private var didFocus = false
        private var focusQueued = false
        init(_ parent: AddressField) {
            self.parent = parent; super.init()
            observer = NotificationCenter.default.addObserver(forName: NSTextView.didChangeSelectionNotification, object: nil, queue: .main) { [weak self] note in
                guard let self, let field = self.field, let editor = note.object as? NSTextView,
                      field.currentEditor() === editor, editor.window?.firstResponder === editor else { return }
                if let event = NSApp.currentEvent, event.type == .leftMouseDown || event.type == .leftMouseUp,
                   !field.bounds.contains(field.convert(event.locationInWindow, from: nil)) { return }
                self.parent.selection = editor.selectedRange()
            }
            keyObserver = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak self] note in
                guard let self, let window = self.field?.window, note.object as? NSWindow === window else { return }
                self.requestInitialFocus()
            }
            if parent.submitAlternate != nil {
                alternateKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                    guard event.keyCode == 36 || event.keyCode == 76,
                          event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
                          let self, let field = self.field, let window = field.window, event.window === window,
                          let editor = field.currentEditor() as? NSTextView, window.firstResponder === editor,
                          !editor.hasMarkedText(), let alternate = self.parent.submitAlternate else { return event }
                    self.parent.text = field.stringValue
                    alternate()
                    return nil
                }
            }
        }
        deinit {
            if let observer { NotificationCenter.default.removeObserver(observer) }
            if let keyObserver { NotificationCenter.default.removeObserver(keyObserver) }
            if let alternateKeyMonitor { NSEvent.removeMonitor(alternateKeyMonitor) }
        }
        func requestInitialFocus() {
            guard !didFocus, !focusQueued else { return }; focusQueued = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }; self.focusQueued = false
                guard !self.didFocus, let field = self.field, let window = field.window, window.isKeyWindow else { return }
                guard window.makeFirstResponder(field) else { return }
                self.didFocus = true; field.selectText(nil)
            }
        }
        func controlTextDidBeginEditing(_ notification: Notification) {
            didFocus = true
            if let field { parent.applyAppearance(to: field) }
        }
        func controlTextDidChange(_ notification: Notification) {
            guard let field, (field.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
            parent.text = field.stringValue
            parent.selection = (field.currentEditor() as? NSTextView)?.selectedRange() ?? NSRange(location: 0, length: 0)
        }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            // Let the input method consume arrows, Return and Escape while composing.
            guard !textView.hasMarkedText() else { return false }
            if commandSelector == #selector(NSResponder.insertTab(_:)), parent.handleTab?() == true { return true }
            if commandSelector == #selector(NSResponder.deleteBackward(_:)), parent.handleBackspace?() == true { return true }
            if commandSelector == #selector(NSResponder.moveDown(_:)), let move = parent.moveSelection { move(1); return true }
            if commandSelector == #selector(NSResponder.moveUp(_:)), let move = parent.moveSelection { move(-1); return true }
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                parent.text = field?.stringValue ?? parent.text
                if NSApp.currentEvent?.modifierFlags.contains(.shift) == true, let backwards = parent.submitBackwards { backwards() }
                else { parent.submit() }
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) { parent.cancel(); return true }
            return false
        }
    }
}
