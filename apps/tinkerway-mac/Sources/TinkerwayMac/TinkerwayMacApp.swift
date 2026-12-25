import AppKit
import SwiftUI
import TinkerwayMacCore

struct TinkerwayMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var coordinator = AppCoordinator()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        WindowGroup("Tinkerway", id: "main") {
            MainView(model: coordinator.model)
                .environment(coordinator.gatekeeper)
                .onAppear {
                    appDelegate.coordinator = coordinator
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 920, height: 640)
        .commands {
            CommandMenu("Outline") {
                // Ending the edit first saves the title being typed.
                Button("Zoom In") {
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    if let id = coordinator.model.selectedID { coordinator.model.zoom(into: id) }
                }
                .keyboardShortcut("]", modifiers: .command)
                Button("Zoom Out") {
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    coordinator.model.zoomOut()
                }
                .keyboardShortcut("[", modifiers: .command)
            }
        }

        MenuBarExtra("Tinkerway", systemImage: "point.3.connected.trianglepath.dotted") {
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
            SettingsView(model: coordinator.model)
        }
    }
}

@MainActor
final class AppCoordinator {
    let model: VaultModel
    let gatekeeper: AgentGatekeeper

    init() {
        let model = VaultModel()
        self.model = model
        self.gatekeeper = AgentGatekeeper(
            model: model,
            logFile: AgentAccessLogFile(url: AgentAccessLocation.logURL(forVaultRoot: model.vaultRoot))
        )
        gatekeeper.startServer(at: AgentAccessLocation.socketURL(forVaultRoot: model.vaultRoot))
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
        // Stay alive in the menu bar so agents can keep reading the shared branch.
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            sender.activate(ignoringOtherApps: true)
        }
        return true
    }
}
