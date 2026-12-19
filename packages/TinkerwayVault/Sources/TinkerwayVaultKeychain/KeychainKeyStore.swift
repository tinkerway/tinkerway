#if canImport(Security)
import Foundation
import Security
import TinkerwayVault

enum KeychainReadResult: Equatable {
    case found(Data)
    case notFound
    case error(OSStatus)
}

protocol KeychainBackend: Sendable {
    func readPassword(service: String, account: String) -> KeychainReadResult
    func addPassword(service: String, account: String, data: Data) -> OSStatus
}

struct SecurityKeychainBackend: KeychainBackend {
    func readPassword(service: String, account: String) -> KeychainReadResult {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data else {
                return .error(errSecDecode)
            }
            return .found(data)
        case errSecItemNotFound:
            return .notFound
        default:
            return .error(status)
        }
    }

    func addPassword(service: String, account: String, data: Data) -> OSStatus {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
        ]
        return SecItemAdd(query as CFDictionary, nil)
    }
}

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
    private let backend: any KeychainBackend

    public init(service: String = defaultService, account: String = defaultAccount) {
        self.init(service: service, account: account, backend: SecurityKeychainBackend())
    }

    internal init(service: String = defaultService,
                  account: String = defaultAccount,
                  backend: any KeychainBackend) {
        self.service = service
        self.account = account
        self.backend = backend
    }

    /// Read the existing key from Keychain, or create and store a new random
    /// one only when `root` has no existing vault files.
    ///
    /// If the key is missing or unreadable while vault files already exist on
    /// disk, fails with `VaultError.keystore` and never generates a new key
    /// over the existing vault.
    package func loadOrCreateKey(forVaultAt root: URL,
                                 fileManager: FileManager = .default) throws -> VaultKey {
        if let existing = try load() { return existing }
        if Self.vaultHasExistingData(at: root, fileManager: fileManager) {
            throw VaultError.keystore(
                "missing master key in Keychain for existing vault at \(root.path); refusing to create a new key"
            )
        }
        let key = VaultKey.generate()
        let status = backend.addPassword(service: service,
                                         account: account,
                                         data: Data(key.hexForKeychain.utf8))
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
        switch backend.readPassword(service: service, account: account) {
        case .found(let data):
            guard let hex = String(data: data, encoding: .utf8) else {
                throw VaultError.keystore("stored key is not text")
            }
            return try VaultKey(hex: hex)
        case .notFound:
            return nil
        case .error(let status):
            throw VaultError.keystore("could not read key (OSStatus \(status))")
        }
    }

    static func vaultHasExistingData(at root: URL, fileManager: FileManager) -> Bool {
        if fileManager.fileExists(atPath: root.appendingPathComponent("manifest").path) {
            return true
        }
        if fileManager.fileExists(atPath: root.appendingPathComponent("tree.tw").path) {
            return true
        }
        let notesDir = root.appendingPathComponent("notes", isDirectory: true)
        if let entries = try? fileManager.contentsOfDirectory(atPath: notesDir.path),
           entries.contains(where: { $0.hasSuffix(".tw") }) {
            return true
        }
        return false
    }
}

extension Vault {
    /// Unlock the vault with the Keychain master key, creating the key on
    /// first run only when `root` has no existing vault files. The folder
    /// defaults to today's path,
    /// `~/Library/Application Support/ai.tinkerway.app/vault/`.
    public static func unlock(at root: URL = VaultLocation.defaultRoot,
                              keyStore: KeychainKeyStore = KeychainKeyStore()) throws -> Vault {
        try Vault(root: root, key: keyStore.loadOrCreateKey(forVaultAt: root))
    }
}
#endif
