import AppKit
import SwiftUI

/// One outline row's title, edited in place. Text wraps; Enter, Tab,
/// Shift-Tab, ↑/↓ on the first or last line, ⌫ in an empty row, ⌘↑/⌘↓,
/// ⌥⌘↑/⌥⌘↓ and Esc are outline commands instead of text edits.
struct OutlineTitleField: NSViewRepresentable {
    enum Command {
        case newRow, indent, outdent, up, down, removeEmpty, collapse, expand, moveRowUp, moveRowDown, escape
    }

    @Binding var text: String
    var placeholder: String
    var isProminent: Bool
    /// Take the cursor whenever `focusRequest` changes while this is true.
    var wantsFocus: Bool
    var focusRequest: Int
    var onFocus: () -> Void
    var onCommand: (Command) -> Void
    var onEndEditing: () -> Void
    /// The row's menu, shown on right-click instead of the text editing menu.
    var menuItems: () -> [RowMenuItem]

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> FocusReportingTextField {
        let field = FocusReportingTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.isEditable = true
        field.isSelectable = true
        field.usesSingleLineMode = false
        field.cell?.wraps = true
        field.cell?.isScrollable = false
        field.lineBreakMode = .byWordWrapping
        field.maximumNumberOfLines = 0
        field.allowsEditingTextAttributes = false
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.delegate = context.coordinator
        field.stringValue = text
        field.onBecomeFirstResponder = { [weak coordinator = context.coordinator] in
            coordinator?.startReorderKeys()
            coordinator?.parent.onFocus()
        }
        field.makeMenu = { [weak coordinator = context.coordinator] in
            guard let items = coordinator?.parent.menuItems(), !items.isEmpty else { return nil }
            return RowMenuItem.menu(items)
        }
        // A new field for the selected row (after an indent, say) takes the cursor.
        context.coordinator.lastFocusRequest = -1
        return field
    }

    func updateNSView(_ field: FocusReportingTextField, context: Context) {
        context.coordinator.parent = self
        if field.currentEditor() == nil, field.stringValue != text {
            field.stringValue = text
        }
        field.placeholderString = placeholder
        field.font = .systemFont(ofSize: isProminent ? 14 : 13.5, weight: isProminent ? .semibold : .regular)
        field.textColor = NSColor(Theme.ink)
        field.invalidateIntrinsicContentSize()

        guard wantsFocus, context.coordinator.lastFocusRequest != focusRequest else { return }
        context.coordinator.lastFocusRequest = focusRequest
        DispatchQueue.main.async { Self.takeCursor(field, retries: 2) }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView field: FocusReportingTextField, context: Context) -> CGSize? {
        let width = max(proposal.width ?? 400, 40)
        guard let cell = field.cell?.copy() as? NSCell else { return nil }
        cell.stringValue = field.stringValue.isEmpty ? (field.placeholderString ?? " ") : field.stringValue
        let height = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)).height
        return CGSize(width: width, height: ceil(height))
    }

    /// Focus `field` with the cursor at the end of its text.
    private static func takeCursor(_ field: NSTextField, retries: Int) {
        guard let window = field.window else {
            if retries > 0 { DispatchQueue.main.async { takeCursor(field, retries: retries - 1) } }
            return
        }
        if field.currentEditor() == nil {
            window.makeFirstResponder(field)
        }
        let end = (field.stringValue as NSString).length
        field.currentEditor()?.selectedRange = NSRange(location: end, length: 0)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: OutlineTitleField
        var lastFocusRequest = -1
        nonisolated(unsafe) private var reorderMonitor: Any?

        init(_ parent: OutlineTitleField) {
            self.parent = parent
        }

        deinit {
            if let reorderMonitor { NSEvent.removeMonitor(reorderMonitor) }
        }

        /// ⌥⌘↑/⌥⌘↓ never reach the field editor's commands, so catch them
        /// while this field is being edited.
        func startReorderKeys() {
            guard reorderMonitor == nil else { return }
            reorderMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                let keyCode = event.keyCode, flags = event.modifierFlags
                let handled = MainActor.assumeIsolated { self?.handleReorderKey(keyCode, flags) ?? false }
                return handled ? nil : event
            }
        }

        private func handleReorderKey(_ keyCode: UInt16, _ flags: NSEvent.ModifierFlags) -> Bool {
            let modifiers = flags.intersection(.deviceIndependentFlagsMask).subtracting([.numericPad, .function])
            guard modifiers == [.command, .option] else { return false }
            switch keyCode {
            case 126: parent.onCommand(.moveRowUp)
            case 125: parent.onCommand(.moveRowDown)
            default: return false
            }
            return true
        }

        private func stopReorderKeys() {
            if let reorderMonitor { NSEvent.removeMonitor(reorderMonitor) }
            reorderMonitor = nil
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            stopReorderKeys()
            parent.onEndEditing()
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            let command: Command
            switch selector {
            case #selector(NSResponder.insertNewline(_:)): command = .newRow
            case #selector(NSResponder.insertTab(_:)): command = .indent
            case #selector(NSResponder.insertBacktab(_:)): command = .outdent
            case #selector(NSResponder.moveUp(_:)):
                guard caretLine(in: textView) == .first || caretLine(in: textView) == .only else { return false }
                command = .up
            case #selector(NSResponder.moveDown(_:)):
                guard caretLine(in: textView) == .last || caretLine(in: textView) == .only else { return false }
                command = .down
            case #selector(NSResponder.moveToBeginningOfDocument(_:)): command = .collapse
            case #selector(NSResponder.moveToEndOfDocument(_:)): command = .expand
            case #selector(NSResponder.cancelOperation(_:)): command = .escape
            case #selector(NSResponder.deleteBackward(_:)):
                guard textView.string.isEmpty else { return false }
                command = .removeEmpty
            default:
                return false
            }
            parent.text = textView.string
            parent.onCommand(command)
            return true
        }

        private enum CaretLine { case only, first, middle, last }

        /// Which wrapped line of the title holds the caret, so ↑/↓ move
        /// within a long title before moving between rows.
        private func caretLine(in textView: NSTextView) -> CaretLine {
            guard let layout = textView.layoutManager else { return .only }
            let length = (textView.string as NSString).length
            guard length > 0 else { return .only }
            func lineRect(_ characterIndex: Int) -> NSRect {
                let glyph = layout.glyphIndexForCharacter(at: min(max(characterIndex, 0), length - 1))
                return layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            }
            let first = lineRect(0), last = lineRect(length - 1)
            if first.minY == last.minY { return .only }
            let caret = lineRect(textView.selectedRange().location)
            if caret.minY == first.minY { return .first }
            if caret.minY == last.minY { return .last }
            return .middle
        }
    }
}

final class FocusReportingTextField: NSTextField {
    var onBecomeFirstResponder: (() -> Void)?
    var makeMenu: (() -> NSMenu?)?

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { onBecomeFirstResponder?() }
        return accepted
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        makeMenu?() ?? super.menu(for: event)
    }

    /// The field editor asks its delegate (this field) for its right-click menu.
    @objc(textView:menu:forEvent:atIndex:)
    func textView(_ textView: NSTextView, menu: NSMenu, for event: NSEvent, at charIndex: Int) -> NSMenu? {
        makeMenu?() ?? menu
    }
}

/// One entry of an outline row's menu, shown by its ⋯ button (SwiftUI) and on
/// right-click (AppKit) from the same list.
struct RowMenuItem {
    var title: String
    var isEnabled = true
    var isDestructive = false
    var startsGroup = false
    var action: () -> Void

    static func menu(_ items: [RowMenuItem]) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for item in items {
            if item.startsGroup, !menu.items.isEmpty { menu.addItem(.separator()) }
            let menuItem = ClosureMenuItem(title: item.title, action: item.action)
            menuItem.isEnabled = item.isEnabled
            menu.addItem(menuItem)
        }
        return menu
    }
}

private final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, action handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) {
        fatalError("not used")
    }

    @objc private func run() {
        handler()
    }
}
