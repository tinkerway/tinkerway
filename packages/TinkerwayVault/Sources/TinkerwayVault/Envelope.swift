import CryptoKit
import Foundation

/// Format v1 encrypted `.tw` envelope: `TW01 || nonce(12) || ciphertext(N) || tag(16)`.
public enum Envelope {
    static let magic = Data("TW01".utf8)
    static let nonceLength = 12
    static let tagLength = 16
    static let minimumLength = 4 + nonceLength + tagLength

    /// Seal plaintext bytes into a `TW01` envelope using AES-256-GCM with empty AAD.
    public static func seal(plaintext: Data, key: VaultKey) throws -> Data {
        try seal(plaintext: plaintext, key: key, nonce: AES.GCM.Nonce())
    }

    /// Internal deterministic seal helper for fixed-nonce test vectors.
    internal static func seal(plaintext: Data, key: VaultKey, nonce: AES.GCM.Nonce) throws -> Data {
        let sealedBox: AES.GCM.SealedBox
        do {
            sealedBox = try AES.GCM.seal(plaintext, using: key.symmetricKey, nonce: nonce)
        } catch {
            throw CryptoError.encryptFailed
        }
        guard let combined = sealedBox.combined else {
            throw CryptoError.encryptFailed
        }
        var out = Data(capacity: magic.count + combined.count)
        out.append(magic)
        out.append(combined)
        return out
    }

    /// Open and authenticate a `TW01` envelope back to plaintext bytes.
    public static func open(envelope: Data, key: VaultKey) throws -> Data {
        guard envelope.count >= minimumLength else {
            throw CryptoError.invalidEnvelope
        }
        guard envelope.prefix(4) == magic else {
            throw CryptoError.invalidEnvelope
        }
        let combined = envelope.dropFirst(4)
        let sealedBox: AES.GCM.SealedBox
        do {
            sealedBox = try AES.GCM.SealedBox(combined: combined)
        } catch {
            throw CryptoError.invalidEnvelope
        }
        do {
            return try AES.GCM.open(sealedBox, using: key.symmetricKey)
        } catch {
            throw CryptoError.decryptFailed
        }
    }
}
