import SwiftUI

struct NotesTextInput: NSViewRepresentable {
    let text: String
    let font: NSFont
    let minimumHeight: CGFloat
    let change: (String) -> Void
    let key: (NSEvent) -> Bool
    let end: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(owner: self) }

    func makeNSView(context: Context) -> NoteNativeTextView {
        let view = NoteNativeTextView()
        view.delegate = context.coordinator
        view.isRichText = false
        view.drawsBackground = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticLinkDetectionEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.allowsUndo = true
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = true
        view.textContainerInset = NSSize(width: 5, height: 6)
        view.textContainer?.widthTracksTextView = true
        view.font = font
        view.textColor = .labelColor
        view.string = text
        view.setAccessibilityLabel(tr("编辑 Markdown 段落"))
        view.setAccessibilityIdentifier("suye-markdown-source")
        view.onKey = key
        return view
    }

    func updateNSView(_ view: NoteNativeTextView, context: Context) {
        context.coordinator.owner = self
        view.onKey = key
        if view.font != font { view.font = font }
        if !view.hasMarkedText(), view.string != text {
            let selection = view.selectedRange()
            view.string = text
            view.setSelectedRange(NSRange(location: min(selection.location, (text as NSString).length), length: 0))
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: NoteNativeTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 12, let container = view.textContainer, let manager = view.layoutManager else { return nil }
        let innerWidth = width - 2 * view.textContainerInset.width
        if abs(container.containerSize.width - innerWidth) > 0.5 {
            container.containerSize = NSSize(width: innerWidth, height: .greatestFiniteMagnitude)
        }
        manager.ensureLayout(for: container)
        let textHeight = manager.usedRect(for: container).height + 2 * view.textContainerInset.height + 1
        return CGSize(width: width, height: max(minimumHeight, textHeight))
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var owner: NotesTextInput
        init(owner: NotesTextInput) { self.owner = owner }
        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView, !view.hasMarkedText() else { return }
            owner.change(view.string)
        }
        func textDidEndEditing(_ notification: Notification) {
            if let view = notification.object as? NSTextView { owner.change(view.string) }
            // The outgoing SwiftUI tree can still be in the middle of changing focus.
            let end = owner.end
            DispatchQueue.main.async(execute: end)
        }
    }
}

final class NoteNativeTextView: NSTextView {
    var onKey: ((NSEvent) -> Bool)?
    private var requestedFocus = false
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, !requestedFocus else { return }
        requestedFocus = true
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window else { return }
            window.makeFirstResponder(self)
            self.setSelectedRange(NSRange(location: (self.string as NSString).length, length: 0))
        }
    }
    override func keyDown(with event: NSEvent) {
        if !hasMarkedText(), onKey?(event) == true { return }
        super.keyDown(with: event)
    }
}
