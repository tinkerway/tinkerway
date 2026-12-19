import Foundation

/// An immutable capture: the exact text that was sent, and when.
/// After capture its file is never moved or rewritten.
public struct Note: Equatable, Sendable {
    public let id: NoteID
    public let rawText: String
    /// Unix seconds.
    public let capturedAt: UInt64

    public init(id: NoteID, rawText: String, capturedAt: UInt64) {
        self.id = id
        self.rawText = rawText
        self.capturedAt = capturedAt
    }
}

/// The plaintext inside `notes/<id>.tw`.
///
/// Current payload (NTE1):
///
///     "NTE1" | id (32 ASCII hex bytes) | captured_at (u64 big-endian) | raw text (UTF-8)
///
/// Older Demo v1 payload, still read, never written:
///
///     title_len (u32 big-endian) | title (UTF-8) | body (UTF-8)
package enum NoteCodec {
    package static let magic: [UInt8] = Array("NTE1".utf8)

    package static func encode(_ note: Note) -> Data {
        var out = Data(magic)
        out.append(contentsOf: Array(note.id.rawValue.utf8))
        out.append(contentsOf: bigEndianBytes(note.capturedAt))
        out.append(contentsOf: Array(note.rawText.utf8))
        return out
    }

    /// `manifestCapturedAt` is only used for the older payload, which has no
    /// timestamp of its own.
    package static func decode(id expected: NoteID, manifestCapturedAt: UInt64, payload: Data) throws -> Note {
        let bytes = [UInt8](payload)
        if bytes.starts(with: magic) {
            return try decodeNTE1(expected: expected, bytes: bytes)
        }
        return try decodeLegacy(id: expected, capturedAt: manifestCapturedAt, bytes: bytes)
    }

    private static func decodeNTE1(expected: NoteID, bytes: [UInt8]) throws -> Note {
        guard bytes.count >= 4 + 32 + 8 else { throw VaultError.crypto(.invalidEnvelope) }
        guard let idString = RustText.strictUTF8(bytes[4..<36]) else {
            throw VaultError.crypto(.invalidEnvelope)
        }
        let id = try NoteID(parsing: idString)
        guard id == expected else { throw VaultError.crypto(.invalidEnvelope) }
        let capturedAt = bytes[36..<44].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        guard let rawText = RustText.strictUTF8(bytes[44...]) else {
            throw VaultError.crypto(.invalidEnvelope)
        }
        return Note(id: id, rawText: rawText, capturedAt: capturedAt)
    }

    private static func decodeLegacy(id: NoteID, capturedAt: UInt64, bytes: [UInt8]) throws -> Note {
        guard bytes.count >= 4 else { throw VaultError.crypto(.invalidEnvelope) }
        let titleLength = Int(bytes[0..<4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
        guard titleLength <= bytes.count - 4 else { throw VaultError.crypto(.invalidEnvelope) }
        guard RustText.strictUTF8(bytes[4..<(4 + titleLength)]) != nil,
              let rawText = RustText.strictUTF8(bytes[(4 + titleLength)...])
        else { throw VaultError.crypto(.invalidEnvelope) }
        return Note(id: id, rawText: rawText, capturedAt: capturedAt)
    }

    /// A capture must contain something other than whitespace.
    static func rejectEmpty(_ rawText: String) throws {
        if rawText.unicodeScalars.allSatisfy(RustText.isWhitespace) {
            throw VaultError.emptyBody
        }
    }

    private static func bigEndianBytes(_ value: UInt64) -> [UInt8] {
        (0..<8).reversed().map { UInt8(truncatingIfNeeded: value >> (UInt64($0) * 8)) }
    }
}
