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
    var handleTab: (() -> Bool)? = nil
    var handleBackspace: (() -> Bool)? = nil
    var completion: AddressCompletion? = nil
    var dismissCompletion: ((String) -> Void)? = nil
    var submitCompletion: ((AddressCompletion) -> Void)? = nil
    var placeholder = "搜索或输入网址"
    var fontSize: CGFloat = 16
    var fontWeight: NSFont.Weight = .regular
    var themeText: ThemeTextPalette? = nil
    var startsFocused = true
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSTextField {
        let field = FocusField(frame: .zero)
        field.stringValue = text
        field.isBezeled = false; field.drawsBackground = false; field.focusRingType = .none
        field.font = .systemFont(ofSize: fontSize, weight: fontWeight); field.placeholderString = tr(placeholder)
        field.usesSingleLineMode = true; field.lineBreakMode = .byTruncatingTail
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        applyAppearance(to: field)
        field.delegate = context.coordinator; context.coordinator.field = field
        field.attachedToWindow = { [weak coordinator = context.coordinator] in coordinator?.requestInitialFocus() }
        field.setAccessibilityLabel(tr(placeholder))
        context.coordinator.requestInitialFocus()
        return field
    }
    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        let font = NSFont.systemFont(ofSize: fontSize, weight: fontWeight)
        if field.font != font { field.font = font }
        applyAppearance(to: field)
        context.coordinator.updateText(in: field)
        field.setAccessibilityLabel(tr(placeholder))
        context.coordinator.requestInitialFocus()
    }
    static func dismantleNSView(_ field: NSTextField, coordinator: Coordinator) { coordinator.field = nil }
    private final class FocusField: NSTextField {
        var attachedToWindow: (() -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { attachedToWindow?() }
        }
    }
    private func applyAppearance(to field: NSTextField) {
        let name: NSAppearance.Name = scheme == .dark ? .darkAqua : .aqua
        if field.appearance?.name != name { field.appearance = NSAppearance(named: name) }
        let color = themeText?.primary.nsColor ?? (scheme == .dark ? NSColor.white.withAlphaComponent(0.94) : NSColor(srgbRed: 0.13, green: 0.14, blue: 0.18, alpha: 1))
        let placeholderColor = themeText?.secondary.nsColor ?? color.withAlphaComponent(0.48)
        if field.textColor != color { field.textColor = color }
        let hint = NSAttributedString(string: tr(placeholder), attributes: [.font: NSFont.systemFont(ofSize: fontSize, weight: fontWeight), .foregroundColor: placeholderColor])
        if field.placeholderAttributedString != hint { field.placeholderAttributedString = hint }
        if let editor = field.currentEditor() as? NSTextView {
            if editor.appearance?.name != field.appearance?.name { editor.appearance = field.appearance }
            if editor.textColor != color { editor.textColor = color }
            if editor.insertionPointColor != color { editor.insertionPointColor = color }
        }
    }
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: AddressField
        weak var field: NSTextField?
        private var observer: NSObjectProtocol?
        private var keyObserver: NSObjectProtocol?
        private var didFocus = false
        private var focusQueued = false
        private var shownCompletion: AddressCompletion?
        private var updatingEditor = false
        init(_ parent: AddressField) {
            self.parent = parent; super.init()
            observer = NotificationCenter.default.addObserver(forName: NSTextView.didChangeSelectionNotification, object: nil, queue: .main) { [weak self] note in
                guard let self, !self.updatingEditor, let field = self.field, let editor = note.object as? NSTextView,
                      field.currentEditor() === editor, editor.window?.firstResponder === editor, !editor.hasMarkedText() else { return }
                if let event = NSApp.currentEvent, event.type == .leftMouseDown || event.type == .leftMouseUp,
                   !field.bounds.contains(field.convert(event.locationInWindow, from: nil)) { return }
                self.selectionChanged(in: editor)
            }
            keyObserver = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak self] note in
                guard let self, let window = self.field?.window, note.object as? NSWindow === window else { return }
                self.requestInitialFocus()
            }
        }
        deinit {
            if let observer { NotificationCenter.default.removeObserver(observer) }
            if let keyObserver { NotificationCenter.default.removeObserver(keyObserver) }
        }
        func requestInitialFocus() {
            guard parent.startsFocused, !didFocus, !focusQueued else { return }; focusQueued = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }; self.focusQueued = false
                guard self.parent.startsFocused, !self.didFocus, let field = self.field,
                      let window = field.window, window.isKeyWindow else { return }
                guard window.makeFirstResponder(field) else { return }
                field.selectText(nil)
                self.didFocus = field.currentEditor() != nil
            }
        }
        func controlTextDidBeginEditing(_ notification: Notification) {
            didFocus = true
            if let field { parent.applyAppearance(to: field) }
        }
        func updateText(in field: NSTextField) {
            guard let editor = field.currentEditor() as? NSTextView else {
                shownCompletion = nil
                if field.stringValue != parent.text { field.stringValue = parent.text }
                return
            }
            guard !editor.hasMarkedText() else { return }
            let isShowingCompletion = shownCompletion?.text == editor.string
            let atEndOfInput = editor.string == parent.text && editor.selectedRange() == endOf(parent.text)
            if let completion = parent.completion, completion.input == parent.text, isShowingCompletion || atEndOfInput {
                if completion != shownCompletion || !isShowingCompletion {
                    shownCompletion = completion
                    setText(completion.text, selection: completion.suffixRange, in: editor)
                }
            } else if editor.string != parent.text {
                shownCompletion = nil
                setText(parent.text, selection: endOf(parent.text), in: editor)
            }
        }
        private func endOf(_ text: String) -> NSRange {
            NSRange(location: text.utf16.count, length: 0)
        }
        private func setText(_ text: String, selection: NSRange, in editor: NSTextView) {
            updatingEditor = true
            if editor.string != text { editor.string = text }
            editor.setSelectedRange(selection)
            updatingEditor = false
        }
        private func selectionChanged(in editor: NSTextView) {
            let range = editor.selectedRange()
            if let completion = shownCompletion, editor.string == completion.text {
                guard range != completion.suffixRange else { return }
                shownCompletion = nil
                if NSMaxRange(range) <= completion.suffixRange.location {
                    setText(completion.input, selection: range, in: editor)
                    parent.dismissCompletion?(completion.input)
                } else {
                    parent.text = editor.string
                }
            }
            parent.selection = range
        }
        func controlTextDidChange(_ notification: Notification) {
            guard !updatingEditor, let field, let editor = field.currentEditor() as? NSTextView,
                  !editor.hasMarkedText() else { return }
            let input = editor.string
            if input.utf16.count < parent.text.utf16.count || shownCompletion?.input == input {
                parent.dismissCompletion?(input)
            }
            shownCompletion = nil
            parent.text = input
            parent.selection = editor.selectedRange()
        }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            // Let the input method consume arrows, Return and Escape while composing.
            guard !textView.hasMarkedText() else { return false }
            if commandSelector == #selector(NSResponder.insertTab(_:)), parent.handleTab?() == true { return true }
            if commandSelector == #selector(NSResponder.deleteBackward(_:)) || commandSelector == #selector(NSResponder.deleteForward(_:)),
               let completion = shownCompletion, textView.selectedRange() == completion.suffixRange {
                shownCompletion = nil
                setText(completion.input, selection: endOf(completion.input), in: textView)
                parent.dismissCompletion?(completion.input)
                return true
            }
            if commandSelector == #selector(NSResponder.deleteBackward(_:)), parent.handleBackspace?() == true { return true }
            if commandSelector == #selector(NSResponder.moveDown(_:)), let move = parent.moveSelection { move(1); return true }
            if commandSelector == #selector(NSResponder.moveUp(_:)), let move = parent.moveSelection { move(-1); return true }
            if commandSelector == #selector(NSResponder.moveLeft(_:)) {
                textView.moveLeft(nil)
                return true
            }
            if commandSelector == #selector(NSResponder.moveRight(_:)) {
                textView.moveRight(nil)
                return true
            }
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                if let completion = shownCompletion, textView.string == completion.text,
                   textView.selectedRange() == completion.suffixRange, let submitCompletion = parent.submitCompletion {
                    submitCompletion(completion)
                    return true
                }
                parent.text = textView.string
                if NSApp.currentEvent?.modifierFlags.contains(.shift) == true, let backwards = parent.submitBackwards { backwards() }
                else { parent.submit() }
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) { parent.cancel(); return true }
            return false
        }
    }
}
