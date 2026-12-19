import Foundation
import TinkerwayMacCore

/// `Tinkerway --mcp` runs the stdio bridge that agents launch; anything else
/// starts the app.
@main
@MainActor
enum TinkerwayEntry {
    static func main() {
        if CommandLine.arguments.dropFirst().contains(AgentConnection.bridgeFlag) {
            let socketURL = AgentAccessLocation.socketURL(forVaultRoot: VaultModel.resolvedDefaultVaultRoot())
            exit(AgentBridge.run(socketURL: socketURL, launchApp: appLauncher()))
        }
        TinkerwayMacApp.main()
    }

    /// Opens Tinkerway in the background when the bridge runs from an app bundle.
    private static func appLauncher() -> (() -> Void)? {
        let bundleURL = Bundle.main.bundleURL
        guard bundleURL.pathExtension == "app" else { return nil }
        return {
            let open = Process()
            open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            open.arguments = ["-g", bundleURL.path]
            try? open.run()
        }
    }
}
