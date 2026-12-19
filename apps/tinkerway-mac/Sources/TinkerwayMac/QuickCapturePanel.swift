import AppKit
import SwiftUI
import TinkerwayMacCore
import TinkerwayVault

/// Floating non-activating panel that opens over any app when the global
/// quick-capture shortcut or menu bar item is triggered.
@MainActor
final class QuickCapturePanelController: NSObject, NSWindowDelegate {
    private let model: VaultModel
    private var panel: FloatingCapturePanel?
    private let state = QuickCaptureState()
    private var previousApp: NSRunningApplication?

    init(model: VaultModel) {
        self.model = model
        super.init()
    }

    func toggle() {
        if let panel, panel.isVisible {
            hide(restorePreviousApp: true)
        } else {
            show()
        }
    }

    func show() {
        let frontmost = NSWorkspace.shared.frontmostApplication
        if frontmost?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousApp = frontmost
        } else {
            previousApp = nil
        }

        let panel = ensurePanel()
        state.text = ""
        positionPanel(panel)
        NSApplication.shared.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        state.focusToken += 1
    }

    func hide(restorePreviousApp: Bool = false) {
        panel?.orderOut(nil)
        if restorePreviousApp, let app = previousApp {
            app.activate()
        }
        previousApp = nil
    }

    func windowDidResignKey(_ notification: Notification) {
        hide(restorePreviousApp: false)
    }

    private func ensurePanel() -> FloatingCapturePanel {
        if let panel { return panel }

        let style: NSWindow.StyleMask = [.nonactivatingPanel, .borderless, .fullSizeContentView]
        let newPanel = FloatingCapturePanel(
            contentRect: NSRect(x: 0, y: 0, width: 544, height: 224),
            styleMask: style,
            backing: .buffered,
            defer: false
        )
        newPanel.delegate = self
        newPanel.isFloatingPanel = true
        newPanel.level = .floating
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        newPanel.isMovableByWindowBackground = true
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = false
        newPanel.hidesOnDeactivate = false

        let rootView = QuickCaptureView(
            model: model,
            state: state,
            onDismiss: { [weak self] in self?.hide(restorePreviousApp: true) }
        )
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        newPanel.contentView = hostingView

        self.panel = newPanel
        return newPanel
    }

    private func positionPanel(_ panel: NSPanel) {
        let mouseLocation = NSEvent.mouseLocation
        let activeScreen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let visibleFrame = activeScreen?.visibleFrame else { return }

        let size = panel.frame.size
        let x = visibleFrame.midX - size.width / 2
        let y = visibleFrame.maxY - visibleFrame.height * 0.28 - size.height / 2
        panel.setFrameOrigin(NSPoint(x: round(x), y: round(y)))
    }
}

private final class FloatingCapturePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@Observable
@MainActor
private final class QuickCaptureState {
    var text: String = ""
    var focusToken: Int = 0
}

private struct QuickCaptureView: View {
    @Bindable var model: VaultModel
    @Bindable var state: QuickCaptureState
    var onDismiss: () -> Void
    @State private var editorHeight: CGFloat = 44

    private var canSend: Bool {
        model.isUnlocked && !state.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                Text("Quick Capture to")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .fixedSize()
                if model.isUnlocked {
                    destinationMenu
                }
                Spacer()
                Text("↩ save · Esc")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.muted)
                    .fixedSize()
                    .help("Enter saves, Shift+Enter adds a new line, Esc closes")
            }

            if model.isUnlocked {
                HStack(alignment: .bottom, spacing: 10) {
                    ComposeTextView(
                        text: $state.text,
                        measuredHeight: $editorHeight,
                        placeholder: model.quickCaptureTargetTitle.map { "Add to \(oneLine($0))…" }
                            ?? "Capture a thought to Stream…",
                        focusToken: state.focusToken,
                        minHeight: 40,
                        maxHeight: 160,
                        onSubmit: submit,
                        onEscape: onDismiss
                    )
                    .frame(height: editorHeight)

                    Button(action: submit) {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(canSend ? Theme.accent : Theme.muted.opacity(0.4), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSend)
                    .help(model.quickCaptureTargetTitle.map { "Add to \(oneLine($0)) (Enter)" } ?? "Save to Stream (Enter)")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Theme.cardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Theme.horizon, lineWidth: 1)
                )
            } else {
                Text("Vault is locked. Open Tinkerway to resolve unlock before capturing.")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .padding(.vertical, 8)
            }
        }
        .padding(16)
        .frame(width: 480)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Theme.horizon.opacity(0.8), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.20), radius: 18, y: 8)
        .padding(32)
    }

    /// Stream, or any node in outline order; the choice sticks until changed.
    private var destinationMenu: some View {
        Menu {
            Toggle("Stream", isOn: destinationBinding(nil))
            let choices = model.nodeChoices
            if !choices.isEmpty {
                Divider()
                ForEach(choices) { choice in
                    Toggle(String(repeating: "    ", count: choice.depth) + oneLine(choice.title),
                           isOn: destinationBinding(choice.id))
                }
            }
        } label: {
            // Menu labels ignore truncation modes, so long titles are cut here.
            Text(model.quickCaptureTargetTitle.map { title in
                let line = oneLine(title)
                return line.count > 24 ? line.prefix(23) + "…" : line
            } ?? "Stream")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Choose where Quick Capture files this thought")
    }

    /// On when `target` is the current destination; turning it on selects it.
    private func destinationBinding(_ target: NodeID?) -> Binding<Bool> {
        Binding(
            get: { model.quickCaptureTargetID == target },
            set: { if $0 { model.quickCaptureTargetID = target } }
        )
    }

    private func submit() {
        guard canSend else { return }
        if model.quickCapture(state.text) {
            state.text = ""
            onDismiss()
        }
    }
}
