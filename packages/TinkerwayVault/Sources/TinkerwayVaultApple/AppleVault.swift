import Foundation
import TinkerwayVault

/// Apple entry point for opening a vault with the OS Keychain master key.
///
/// Keeps key lookup and vault construction inside the package so SwiftUI/AppKit
/// targets only ever handle `Vault` and plain value types.
public enum AppleVault {
    /// Open the vault at `directory` (defaulting to
    /// `~/Library/Application Support/ai.tinkerway.app/vault`) using the Keychain
    /// generic password `ai.tinkerway.app` / `vault-master-key`.
    public static func open(
        at directory: URL? = nil,
        fileManager: FileManager = .default
    ) throws -> Vault {
        try open(at: directory, keyStore: KeychainKeyStore(), fileManager: fileManager)
    }

    internal static func open(
        at directory: URL? = nil,
        keyStore: KeychainKeyStore,
        fileManager: FileManager = .default
    ) throws -> Vault {
        let targetURL = try directory ?? VaultPaths.defaultVaultDirectory(fileManager: fileManager)
        let key = try keyStore.loadOrCreateKey(forVaultAt: targetURL, fileManager: fileManager)
        return try Vault.open(at: targetURL, key: key, fileManager: fileManager)
    }
}
