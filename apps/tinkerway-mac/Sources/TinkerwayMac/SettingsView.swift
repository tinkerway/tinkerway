import AppKit
import SwiftUI
import TinkerwayMacCore
import TinkerwayVaultKeychain

struct SettingsView: View {
    @Bindable var model: VaultModel
    var onShortcutChanged: (HotKeyShortcut) -> Void

    @State private var isRecording = false
    @State private var eventMonitor: Any?

    var body: some View {
        Form {
            Section("Quick Capture") {
                HStack {
                    Text("Global shortcut")
                    Spacer()

                    Button {
                        if isRecording {
                            stopRecording()
                        } else {
                            startRecording()
                        }
                    } label: {
                        Text(isRecording ? "Press shortcut… (Esc to cancel)" : model.quickCaptureShortcut.displayString)
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(
                                isRecording ? Theme.accent.opacity(0.2) : Theme.cardSurface,
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .stroke(isRecording ? Theme.accent : Theme.horizon, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)

                    Button("Reset") {
                        stopRecording()
                        model.resetQuickCaptureShortcut()
                        onShortcutChanged(model.quickCaptureShortcut)
                    }
                    .disabled(model.quickCaptureShortcut == .defaultQuickCapture)
                }

                if let error = model.hotKeyError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else {
                    Text("Uses the macOS Carbon Hot Key API, so it works over any app without Accessibility permission. Include ⌘, ⌥, or ⌃.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Vault") {
                LabeledContent("Folder") {
                    Text(model.vaultRoot.path)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .multilineTextAlignment(.trailing)
                }
                LabeledContent("Keychain item") {
                    Text("\(KeychainKeyStore.defaultService) / \(KeychainKeyStore.defaultAccount)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 295)
        .onDisappear {
            stopRecording()
        }
    }

    private func startRecording() {
        stopRecording()
        isRecording = true
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Esc cancels recording
            if event.keyCode == 53 {
                stopRecording()
                return nil
            }
            if let shortcut = HotKeyShortcut(event: event) {
                model.updateQuickCaptureShortcut(shortcut)
                onShortcutChanged(shortcut)
                stopRecording()
                return nil
            }
            NSSound.beep()
            return nil
        }
    }

    private func stopRecording() {
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
        isRecording = false
    }
}
