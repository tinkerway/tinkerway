import CryptoKit
import Foundation

/// The 32-byte vault master key.
///
/// `package` access only: the key never leaves this Swift package. App code
/// opens a vault through `TinkerwayVaultKeychain` and never holds the key.
/// It is never logged: `description`, `debugDescription` and reflection
/// (`dump`, debugger summaries) show no key bytes.
package struct VaultKey {
    let symmetricKey: SymmetricKey

    package init(rawBytes: [UInt8]) throws {
        guard rawBytes.count == 32 else { throw VaultError.crypto(.invalidKeyLength) }
        symmetricKey = SymmetricKey(data: rawBytes)
    }

    /// 64 hex characters, the form stored in the Keychain. Whitespace around
    /// it is ignored; either case is accepted.
    package init(hex: String) throws {
        try self.init(rawBytes: Hex.decode(hex))
    }

    package static func generate() -> VaultKey {
        VaultKey(symmetricKey: SymmetricKey(size: .bits256))
    }

    private init(symmetricKey: SymmetricKey) {
        self.symmetricKey = symmetricKey
    }

    /// Lowercase hex for the Keychain item. Only the keystore calls this.
    package var hexForKeychain: String {
        symmetricKey.withUnsafeBytes { Hex.encode($0) }
    }
}

extension VaultKey: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    package var description: String { "VaultKey(redacted)" }
    package var debugDescription: String { "VaultKey(redacted)" }
    package var customMirror: Mirror { Mirror(self, children: [], displayStyle: .struct) }
}

/// The `.tw` file envelope:
///
///     "TW01" (4 bytes) | nonce (12 bytes) | AES-256-GCM ciphertext | tag (16 bytes)
///
/// No associated data. A fresh random nonce for every seal.
package enum Envelope {
    package static let magic: [UInt8] = Array("TW01".utf8)
    package static let nonceLength = 12
    package static let tagLength = 16

    package static func seal(_ plaintext: Data, key: VaultKey) throws -> Data {
        let box: AES.GCM.SealedBox
        do {
            box = try AES.GCM.seal(plaintext, using: key.symmetricKey, nonce: AES.GCM.Nonce())
        } catch {
            throw VaultError.crypto(.encrypt)
        }
        // `combined` is nonce | ciphertext | tag, and is non-nil for 12-byte nonces.
        guard let combined = box.combined else { throw VaultError.crypto(.encrypt) }
        var out = Data(magic)
        out.append(combined)
        return out
    }

    package static func open(_ envelope: Data, key: VaultKey) throws -> Data {
        let bytes = [UInt8](envelope)
        guard bytes.count >= magic.count + nonceLength + tagLength,
              Array(bytes[0..<magic.count]) == magic
        else { throw VaultError.crypto(.invalidEnvelope) }
        let box: AES.GCM.SealedBox
        do {
            box = try AES.GCM.SealedBox(combined: Data(bytes[magic.count...]))
        } catch {
            throw VaultError.crypto(.invalidEnvelope)
        }
        do {
            return try AES.GCM.open(box, using: key.symmetricKey)
        } catch {
            throw VaultError.crypto(.decrypt)
        }
    }
}
