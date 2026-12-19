/// Every failure the vault reports. Messages never contain key material or
/// note text.
public enum VaultError: Error, Equatable, Sendable {
    case io(String)
    case crypto(CryptoFailure)
    case keystore(String)
    case corruptManifest(String)
    case corruptTree(String)
    case invalidNoteID
    case invalidNodeID
    case noteNotFound
    case nodeNotFound
    case emptyBody
    case emptyTitle
    case cycle
    case process(String)
}

public enum CryptoFailure: Error, Equatable, Sendable {
    case invalidKeyLength
    case invalidHex
    /// Too short, wrong magic, or a payload that does not decode.
    case invalidEnvelope
    case encrypt
    /// Authentication failed: wrong key, or a changed byte.
    case decrypt
}

extension VaultError: CustomStringConvertible {
    public var description: String {
        switch self {
        case .io(let msg): return msg
        case .crypto(let failure): return failure.description
        case .keystore(let msg): return "keychain: \(msg)"
        case .corruptManifest(let msg): return "corrupt manifest: \(msg)"
        case .corruptTree(let msg): return "corrupt node tree: \(msg)"
        case .invalidNoteID: return "invalid note id"
        case .invalidNodeID: return "invalid node id"
        case .noteNotFound: return "note not found"
        case .nodeNotFound: return "node not found"
        case .emptyBody: return "note body is empty"
        case .emptyTitle: return "node title is empty"
        case .cycle: return "reparent would create a cycle"
        case .process(let msg): return "process failed: \(msg)"
        }
    }
}

extension CryptoFailure: CustomStringConvertible {
    public var description: String {
        switch self {
        case .invalidKeyLength: return "master key must be 32 bytes"
        case .invalidHex: return "invalid hex master key"
        case .invalidEnvelope: return "invalid .tw envelope"
        case .encrypt: return "encryption failed"
        case .decrypt: return "decryption failed"
        }
    }
}
