import Foundation

/// Immutable captured text stored verbatim in `notes/<id>.tw`.
public struct Note: Equatable, Sendable {
    public let id: NoteID
    public let rawText: String
    public let capturedAt: UInt64

    public init(id: NoteID, rawText: String, capturedAt: UInt64) {
        self.id = id
        self.rawText = rawText
        self.capturedAt = capturedAt
    }
}

enum NoteCodec {
    static let magic: [UInt8] = Array("NTE1".utf8)

    static func rejectEmpty(_ rawText: String) throws {
        if isAllUnicodeWhitespace(rawText) {
            throw VaultError.emptyBody
        }
    }

    static func encode(_ note: Note) -> Data {
        let idBytes = Array(note.id.rawValue.utf8)
        precondition(idBytes.count == 32)
        let textBytes = Array(note.rawText.utf8)
        var out = Data(capacity: 4 + 32 + 8 + textBytes.count)
        out.append(contentsOf: magic)
        out.append(contentsOf: idBytes)
        var bigEndianTimestamp = note.capturedAt.bigEndian
        withUnsafeBytes(of: &bigEndianTimestamp) { out.append(contentsOf: $0) }
        out.append(contentsOf: textBytes)
        return out
    }

    static func decode(expectedID: NoteID, manifestCapturedAt: UInt64, data: Data) throws -> Note {
        let bytes = Array(data)
        if bytes.count >= 4 && Array(bytes[0..<4]) == magic {
            return try decodeNTE1(expectedID: expectedID, bytes: bytes)
        }
        return try decodeLegacy(expectedID: expectedID, capturedAt: manifestCapturedAt, bytes: bytes)
    }

    private static func decodeNTE1(expectedID: NoteID, bytes: [UInt8]) throws -> Note {
        guard bytes.count >= 4 + 32 + 8 else {
            throw VaultError.crypto(.invalidEnvelope)
        }
        guard let idString = String(bytes: bytes[4..<36], encoding: .utf8) else {
            throw VaultError.crypto(.invalidEnvelope)
        }
        let id = try NoteID(parsing: idString)
        guard id == expectedID else {
            throw VaultError.crypto(.invalidEnvelope)
        }
        let capturedAt: UInt64 = bytes[36..<44].reduce(0) { acc, byte in
            (acc << 8) | UInt64(byte)
        }
        guard let rawText = String(bytes: bytes[44...], encoding: .utf8) else {
            throw VaultError.crypto(.invalidEnvelope)
        }
        return Note(id: id, rawText: rawText, capturedAt: capturedAt)
    }

    private static func decodeLegacy(expectedID: NoteID, capturedAt: UInt64, bytes: [UInt8]) throws -> Note {
        guard bytes.count >= 4 else {
            throw VaultError.crypto(.invalidEnvelope)
        }
        let titleLen = Int(
            (UInt32(bytes[0]) << 24)
                | (UInt32(bytes[1]) << 16)
                | (UInt32(bytes[2]) << 8)
                | UInt32(bytes[3])
        )
        guard 4 + titleLen <= bytes.count else {
            throw VaultError.crypto(.invalidEnvelope)
        }
        guard String(bytes: bytes[4..<(4 + titleLen)], encoding: .utf8) != nil else {
            throw VaultError.crypto(.invalidEnvelope)
        }
        guard let rawText = String(bytes: bytes[(4 + titleLen)...], encoding: .utf8) else {
            throw VaultError.crypto(.invalidEnvelope)
        }
        return Note(id: expectedID, rawText: rawText, capturedAt: capturedAt)
    }
}
