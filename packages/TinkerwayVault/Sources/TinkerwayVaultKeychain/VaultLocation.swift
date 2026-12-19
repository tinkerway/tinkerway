import Foundation

/// Where the vault lives on disk. File-location code stays here, out of the
/// format, crypto and tree code.
public enum VaultLocation {
    /// Folder under Application Support, shared with the Rust/Tauri app.
    public static let appFolderName = "ai.tinkerway.app"
    public static let vaultFolderName = "vault"

    /// `~/Library/Application Support/ai.tinkerway.app/vault/` for an
    /// unsandboxed Mac app. A sandboxed app gets its container's Application
    /// Support folder instead, which is a different vault.
    public static var defaultRoot: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support", isDirectory: true)
        return base
            .appendingPathComponent(appFolderName, isDirectory: true)
            .appendingPathComponent(vaultFolderName, isDirectory: true)
    }
}
