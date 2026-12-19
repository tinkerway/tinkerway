#if canImport(Security)
import Foundation
import Security
import TinkerwayVault

/// The vault master key in the macOS Keychain: a generic password with
/// service `ai.tinkerway.app` and account `vault-master-key`, whose value is
/// the 32-byte key as 64 lowercase hex characters (UTF-8). This is the same
/// item the Rust crate reads and writes through the `keyring` crate.
///
/// The key never leaves this package: loading it is `package` access, and
/// errors carry only the Keychain status code.
public struct KeychainKeyStore: Sendable {
    public static let defaultService = "ai.tinkerway.app"
    public static let defaultAccount = "vault-master-key"

    public let service: String
    public let account: String

    public init(service: String = defaultService, account: String = defaultAccount) {
        self.service = service
        self.account = account
    }

    /// Read the key, or create and store a new random one if there is none.
    package func loadOrCreateKey() throws -> VaultKey {
        if let existing = try load() { return existing }
        let key = VaultKey.generate()
        let status = SecItemAdd(addQuery(hex: key.hexForKeychain) as CFDictionary, nil)
        switch status {
        case errSecSuccess:
            return key
        case errSecDuplicateItem:
            // Another process created it first; use theirs.
            guard let raced = try load() else { throw VaultError.keystore("key vanished after create") }
            return raced
        default:
            throw VaultError.keystore("could not store key (OSStatus \(status))")
        }
    }

    private func load() throws -> VaultKey? {
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data, let hex = String(data: data, encoding: .utf8) else {
                throw VaultError.keystore("stored key is not text")
            }
            return try VaultKey(hex: hex)
        case errSecItemNotFound:
            return nil
        default:
            throw VaultError.keystore("could not read key (OSStatus \(status))")
        }
    }

    private func baseQuery() -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    private func addQuery(hex: String) -> [String: Any] {
        var query = baseQuery()
        query[kSecValueData as String] = Data(hex.utf8)
        return query
    }
}

extension Vault {
    /// Unlock the vault with the Keychain master key, creating the key on
    /// first run. The folder defaults to today's path,
    /// `~/Library/Application Support/ai.tinkerway.app/vault/`.
    public static func unlock(at root: URL = VaultLocation.defaultRoot,
                              keyStore: KeychainKeyStore = KeychainKeyStore()) throws -> Vault {
        try Vault(root: root, key: keyStore.loadOrCreateKey())
    }
}
#endif
