import Foundation

/// Cryptographic and binary envelope errors.
public enum CryptoError: Error, Equatable, Sendable, LocalizedError {
    case invalidKeyLength
    case invalidHex
    case invalidEnvelope
    case encryptFailed
    case decryptFailed

    public var errorDescription: String? {
        switch self {
        case .invalidKeyLength:
            return "master key must be 32 bytes"
        case .invalidHex:
            return "invalid hex master key"
        case .invalidEnvelope:
            return "invalid .tw envelope"
        case .encryptFailed:
            return "encryption failed"
        case .decryptFailed:
            return "decryption failed"
        }
    }
}

/// Vault IO, crypto, format, and domain errors.
public enum VaultError: Error, Equatable, Sendable, LocalizedError {
    case io(String)
    case crypto(CryptoError)
    case corruptManifest(String)
    case corruptTree(String)
    case invalidNoteID
    case invalidNodeID
    case noteNotFound
    case nodeNotFound
    case noteAlreadyExists
    case emptyBody
    case cycle
    case processFailed(String)

    public var errorDescription: String? {
        switch self {
        case .io(let message):
            return message
        case .crypto(let error):
            return error.errorDescription
        case .corruptManifest(let message):
            return "corrupt manifest: \(message)"
        case .corruptTree(let message):
            return "corrupt node tree: \(message)"
        case .invalidNoteID:
            return "invalid note id"
        case .invalidNodeID:
            return "invalid node id"
        case .noteNotFound:
            return "note not found"
        case .nodeNotFound:
            return "node not found"
        case .noteAlreadyExists:
            return "note file already exists"
        case .emptyBody:
            return "note body is empty"
        case .cycle:
            return "reparent would create a cycle"
        case .processFailed(let message):
            return "process failed: \(message)"
        }
    }
}
