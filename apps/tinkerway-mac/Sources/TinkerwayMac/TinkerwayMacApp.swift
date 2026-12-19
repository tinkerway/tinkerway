import AppKit
import SwiftUI
import TinkerwayMacCore

struct TinkerwayMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var coordinator = AppCoordinator()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        WindowGroup("Tinkerway", id: "main") {
            MainView(
                model: coordinator.model,
                onOpenQuickCapture: { coordinator.toggleQuickCapture() }
            )
            .environment(coordinator.gatekeeper)
            .onAppear {
                coordinator.startIfNeeded()
                appDelegate.coordinator = coordinator
            }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 920, height: 640)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Quick Capture") {
                    coordinator.toggleQuickCapture()
                }
            }
        }

        MenuBarExtra("Tinkerway", systemImage: "point.3.connected.trianglepath.dotted") {
            Button("Quick Capture (\(coordinator.model.quickCaptureShortcut.displayString))") {
                coordinator.toggleQuickCapture()
            }
            Button("Open Tinkerway") {
                NSApplication.shared.activate(ignoringOtherApps: true)
                openWindow(id: "main")
            }
            Divider()
            if let branch = coordinator.gatekeeper.grantedBranch {
                Text("Agents can read “\(branch.title.replacingOccurrences(of: "\n", with: " "))”")
                Button("Stop Sharing with Agents") {
                    coordinator.gatekeeper.revoke()
                }
            } else {
                Text("Agents: nothing shared")
            }
            Button("Agent Access…") {
                NSApplication.shared.activate(ignoringOtherApps: true)
                openWindow(id: AgentAccessView.windowID)
            }
            Divider()
            SettingsLink {
                Text("Settings…")
            }
            Divider()
            Button("Quit Tinkerway") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q")
        }

        Window("Agent Access", id: AgentAccessView.windowID) {
            AgentAccessView(gatekeeper: coordinator.gatekeeper, model: coordinator.model)
        }
        .defaultSize(width: 640, height: 620)

        Settings {
            SettingsView(
                model: coordinator.model,
                onShortcutChanged: { shortcut in
                    coordinator.registerHotKey(shortcut)
                }
            )
        }
    }
}

@MainActor
final class AppCoordinator {
    let model: VaultModel
    let gatekeeper: AgentGatekeeper
    private var hotKeyManager: GlobalHotKeyManager?
    private var quickCapturePanel: QuickCapturePanelController?
    private var started = false

    init() {
        let model = VaultModel()
        self.model = model
        self.gatekeeper = AgentGatekeeper(
            model: model,
            logFile: AgentAccessLogFile(url: AgentAccessLocation.logURL(forVaultRoot: model.vaultRoot))
        )
        gatekeeper.startServer(at: AgentAccessLocation.socketURL(forVaultRoot: model.vaultRoot))
    }

    func startIfNeeded() {
        guard !started else { return }
        started = true

        let panel = QuickCapturePanelController(model: model)
        self.quickCapturePanel = panel

        let manager = GlobalHotKeyManager { [weak panel] in
            panel?.toggle()
        }
        self.hotKeyManager = manager
        registerHotKey(model.quickCaptureShortcut)
    }

    func registerHotKey(_ shortcut: HotKeyShortcut) {
        if let manager = hotKeyManager {
            _ = manager.register(shortcut)
            model.hotKeyError = manager.lastRegistrationError
        }
    }

    func toggleQuickCapture() {
        startIfNeeded()
        quickCapturePanel?.toggle()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var coordinator: AppCoordinator?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Ensure `swift run` launches as a full foreground macOS app with menu bar and key focus.
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator?.gatekeeper.stopServer()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Stay alive in the menu bar so global quick capture keeps working.
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            sender.activate(ignoringOtherApps: true)
        }
        return true
    }
}
