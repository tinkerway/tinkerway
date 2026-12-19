import AppKit
import SwiftUI

/// Multi-line native macOS text input where Enter submits, Shift+Enter inserts
/// a newline, Esc triggers `onEscape`, and height grows smoothly with content.
struct ComposeTextView: NSViewRepresentable {
    @Binding var text: String
    @Binding var measuredHeight: CGFloat
    var placeholder: String
    var focusToken: Int = 0
    var minHeight: CGFloat = 24
    var maxHeight: CGFloat = 140
    var onSubmit: () -> Void
    var onEscape: (() -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false

        let textView = KeyInterceptingTextView()
        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isContinuousSpellCheckingEnabled = true
        textView.drawsBackground = false
        textView.font = NSFont.systemFont(ofSize: 14)
        textView.textColor = NSColor.labelColor
        textView.insertionPointColor = NSColor.labelColor
        textView.textContainerInset = NSSize(width: 2, height: 4)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineFragmentPadding = 2
        textView.placeholderText = placeholder
        textView.onEnterKey = { [weak coordinator = context.coordinator] in
            coordinator?.parent.onSubmit()
        }
        textView.onEscapeKey = { [weak coordinator = context.coordinator] in
            coordinator?.parent.onEscape?()
        }

        scrollView.documentView = textView
        context.coordinator.textView = textView
        context.coordinator.lastFocusToken = focusToken
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? KeyInterceptingTextView else { return }

        if textView.string != text {
            textView.string = text
            textView.needsDisplay = true
        }
        if textView.placeholderText != placeholder {
            textView.placeholderText = placeholder
            textView.needsDisplay = true
        }

        if context.coordinator.lastFocusToken != focusToken {
            context.coordinator.lastFocusToken = focusToken
            DispatchQueue.main.async {
                textView.window?.makeFirstResponder(textView)
            }
        }

        context.coordinator.recalculateHeight()
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ComposeTextView
        weak var textView: KeyInterceptingTextView?
        var lastFocusToken: Int = 0

        init(_ parent: ComposeTextView) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView else { return }
            parent.text = textView.string
            textView.needsDisplay = true
            recalculateHeight()
        }

        func recalculateHeight() {
            guard let textView,
                  let layoutManager = textView.layoutManager,
                  let textContainer = textView.textContainer else { return }
            layoutManager.ensureLayout(for: textContainer)
            let usedRect = layoutManager.usedRect(for: textContainer)
            let rawHeight = ceil(usedRect.height + textView.textContainerInset.height * 2)
            let clamped = min(max(rawHeight, parent.minHeight), parent.maxHeight)
            if abs(parent.measuredHeight - clamped) > 0.5 {
                DispatchQueue.main.async {
                    self.parent.measuredHeight = clamped
                }
            }
        }
    }
}

final class KeyInterceptingTextView: NSTextView {
    var placeholderText: String = ""
    var onEnterKey: (() -> Void)?
    var onEscapeKey: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        // Return (36) or numpad Enter (76)
        if event.keyCode == 36 || event.keyCode == 76 {
            let mods = event.modifierFlags.intersection([.shift, .command, .option, .control])
            if mods.isEmpty {
                onEnterKey?()
                return
            }
            if mods == [.shift] {
                insertNewline(nil)
                return
            }
        }

        // Escape (53)
        if event.keyCode == 53 {
            onEscapeKey?()
            return
        }

        super.keyDown(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty && !placeholderText.isEmpty {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font ?? NSFont.systemFont(ofSize: 14),
                .foregroundColor: NSColor.placeholderTextColor,
            ]
            let inset = textContainerInset
            let padding = textContainer?.lineFragmentPadding ?? 0
            let point = NSPoint(x: inset.width + padding, y: inset.height)
            (placeholderText as NSString).draw(at: point, withAttributes: attrs)
        }
    }
}
