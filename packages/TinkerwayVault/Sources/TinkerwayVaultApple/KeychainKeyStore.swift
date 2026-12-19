import Foundation
import Security
import TinkerwayVault

/// Errors from the Apple Keychain and path resolution layer.
public enum KeystoreError: Error, Equatable, Sendable, LocalizedError {
    case applicationSupportUnavailable
    case keychainReadFailed(OSStatus)
    case keychainWriteFailed(OSStatus)
    case missingKeyForExistingVault(URL)
    case invalidStoredKey

    public var errorDescription: String? {
        switch self {
        case .applicationSupportUnavailable:
            return "could not resolve Application Support directory"
        case .keychainReadFailed(let status):
            return "failed to read vault master key from Keychain (OSStatus \(status))"
        case .keychainWriteFailed(let status):
            return "failed to save vault master key to Keychain (OSStatus \(status))"
        case .missingKeyForExistingVault(let url):
            return "vault master key is missing from Keychain for existing vault at \(url.path); refusing to generate a new key"
        case .invalidStoredKey:
            return "stored Keychain master key is not a valid 32-byte hex key"
        }
    }
}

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
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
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
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecValueData: data,
        ]
        return SecItemAdd(query as CFDictionary, nil)
    }
}

/// Internal Keychain accessor matching the Rust crate's macOS Keychain entry:
/// generic password, service `ai.tinkerway.app`, account `vault-master-key`.
///
/// Key material stays package-internal and is never returned to UI callers.
public enum KeychainConstants {
    public static let service = "ai.tinkerway.app"
    public static let account = "vault-master-key"
}

struct KeychainKeyStore: Sendable {
    let service: String
    let account: String
    let backend: any KeychainBackend

    init(
        service: String = KeychainConstants.service,
        account: String = KeychainConstants.account,
        backend: any KeychainBackend = SecurityKeychainBackend()
    ) {
        self.service = service
        self.account = account
        self.backend = backend
    }

    /// Read the existing master key from Keychain, or generate and store a new one
    /// ONLY if no vault files exist on disk yet.
    ///
    /// Never overwrites or replaces a missing/unreadable key over an existing vault.
    func loadOrCreateKey(
        forVaultAt vaultDirectory: URL,
        fileManager: FileManager = .default
    ) throws -> VaultKey {
        switch backend.readPassword(service: service, account: account) {
        case .found(let data):
            return try decodeStoredKey(data)
        case .error(let status):
            throw KeystoreError.keychainReadFailed(status)
        case .notFound:
            if Self.vaultHasExistingData(at: vaultDirectory, fileManager: fileManager) {
                throw KeystoreError.missingKeyForExistingVault(vaultDirectory)
            }
            let newKey = VaultKey.generate()
            let addStatus = newKey.withHexUTF8 { hexData in
                backend.addPassword(service: service, account: account, data: hexData)
            }
            if addStatus == errSecSuccess {
                return newKey
            }
            if addStatus == errSecDuplicateItem {
                // Another process created the item concurrently; read what was stored.
                switch backend.readPassword(service: service, account: account) {
                case .found(let data):
                    return try decodeStoredKey(data)
                case .notFound:
                    throw KeystoreError.keychainReadFailed(errSecItemNotFound)
                case .error(let status):
                    throw KeystoreError.keychainReadFailed(status)
                }
            }
            throw KeystoreError.keychainWriteFailed(addStatus)
        }
    }

    private func decodeStoredKey(_ data: Data) throws -> VaultKey {
        guard let hex = String(data: data, encoding: .utf8) else {
            throw KeystoreError.invalidStoredKey
        }
        do {
            return try VaultKey(hex: hex)
        } catch {
            throw KeystoreError.invalidStoredKey
        }
    }

    static func vaultHasExistingData(at vaultDirectory: URL, fileManager: FileManager) -> Bool {
        let manifestPath = vaultDirectory.appendingPathComponent("manifest").path
        if fileManager.fileExists(atPath: manifestPath) {
            return true
        }
        let treePath = vaultDirectory.appendingPathComponent("tree.tw").path
        if fileManager.fileExists(atPath: treePath) {
            return true
        }
        let notesDir = vaultDirectory.appendingPathComponent("notes", isDirectory: true)
        if let contents = try? fileManager.contentsOfDirectory(atPath: notesDir.path),
           contents.contains(where: { $0.hasSuffix(".tw") }) {
            return true
        }
        return false
    }
}
