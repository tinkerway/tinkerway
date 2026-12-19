import CryptoKit
import Foundation

/// 32-byte AES-256 master key.
///
/// Key material stays inside the package: there is no public accessor for the
/// raw bytes or hex representation, and descriptions always redact the value.
public struct VaultKey: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    internal let symmetricKey: SymmetricKey

    public init(bytes: Data) throws {
        guard bytes.count == 32 else {
            throw CryptoError.invalidKeyLength
        }
        self.symmetricKey = SymmetricKey(data: bytes)
    }

    public init(hex: String) throws {
        var decoded = try HexCodec.decode(hex)
        defer {
            decoded.resetBytes(in: 0..<decoded.count)
        }
        guard decoded.count == 32 else {
            throw CryptoError.invalidKeyLength
        }
        self.symmetricKey = SymmetricKey(data: decoded)
    }

    public static func generate() -> VaultKey {
        VaultKey(symmetricKey: SymmetricKey(size: .bits256))
    }

    private init(symmetricKey: SymmetricKey) {
        self.symmetricKey = symmetricKey
    }

    /// Package-internal serializer used only by the thin Apple Keychain layer
    /// when storing a newly generated master key.
    package func withHexUTF8<T>(_ body: (Data) throws -> T) rethrows -> T {
        try symmetricKey.withUnsafeBytes { rawBuffer in
            let hex = HexCodec.encode(rawBuffer)
            var data = Data(hex.utf8)
            defer {
                data.resetBytes(in: 0..<data.count)
            }
            return try body(data)
        }
    }

    public var description: String { "VaultKey(<redacted>)" }
    public var debugDescription: String { "VaultKey(<redacted>)" }
}
