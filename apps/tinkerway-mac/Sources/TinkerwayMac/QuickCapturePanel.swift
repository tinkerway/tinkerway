import AppKit
import SwiftUI
import TinkerwayMacCore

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

        let style: NSWindow.StyleMask = [.nonactivatingPanel, .titled, .fullSizeContentView]
        let newPanel = FloatingCapturePanel(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 148),
            styleMask: style,
            backing: .buffered,
            defer: false
        )
        newPanel.delegate = self
        newPanel.isFloatingPanel = true
        newPanel.level = .floating
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        newPanel.titleVisibility = .hidden
        newPanel.titlebarAppearsTransparent = true
        newPanel.isMovableByWindowBackground = true
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = true
        newPanel.standardWindowButton(.closeButton)?.isHidden = true
        newPanel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        newPanel.standardWindowButton(.zoomButton)?.isHidden = true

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
                Text("Quick Capture")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                Spacer()
                Text("Enter to save · ⇧↩ new line · Esc")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.muted)
            }

            if model.isUnlocked {
                HStack(alignment: .bottom, spacing: 10) {
                    ComposeTextView(
                        text: $state.text,
                        measuredHeight: $editorHeight,
                        placeholder: "Capture a thought to Stream…",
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
                    .help("Save to Stream (Enter)")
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
    }

    private func submit() {
        guard canSend else { return }
        if model.capture(state.text) {
            state.text = ""
            onDismiss()
        }
    }
}
