import AppKit
import SwiftUI
import TinkerwayMacCore

@main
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
            SettingsLink {
                Text("Settings…")
            }
            Divider()
            Button("Quit Tinkerway") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q")
        }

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
    private var hotKeyManager: GlobalHotKeyManager?
    private var quickCapturePanel: QuickCapturePanelController?
    private var started = false

    init() {
        self.model = VaultModel()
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
