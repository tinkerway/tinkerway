import Foundation

/// Default Apple file locations for the Tinkerway vault.
public enum VaultPaths {
    /// Application Support folder name shared with the reference Tauri app.
    public static let appDataFolderName = "ai.tinkerway.app"
    public static let vaultFolderName = "vault"

    /// Default app data directory (`~/Library/Application Support/ai.tinkerway.app` on macOS).
    public static func appDataDirectory(fileManager: FileManager = .default) throws -> URL {
        guard let appSupport = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else {
            throw KeystoreError.applicationSupportUnavailable
        }
        return appSupport.appendingPathComponent(appDataFolderName, isDirectory: true)
    }

    /// Default vault root (`~/Library/Application Support/ai.tinkerway.app/vault` on macOS).
    public static func defaultVaultDirectory(fileManager: FileManager = .default) throws -> URL {
        try appDataDirectory(fileManager: fileManager)
            .appendingPathComponent(vaultFolderName, isDirectory: true)
    }
}
