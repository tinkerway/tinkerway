import Foundation

enum HexCodec {
    private static let hexChars: [UInt8] = Array("0123456789abcdef".utf8)

    static func encode(_ bytes: some Sequence<UInt8>) -> String {
        var out: [UInt8] = []
        for byte in bytes {
            out.append(hexChars[Int(byte >> 4)])
            out.append(hexChars[Int(byte & 0x0F)])
        }
        return String(decoding: out, as: UTF8.self)
    }

    static func decode(_ string: String) throws -> Data {
        let trimmed = trimUnicodeWhitespace(string)
        let utf8 = Array(trimmed.utf8)
        guard utf8.count % 2 == 0 else {
            throw CryptoError.invalidHex
        }
        var out = Data(capacity: utf8.count / 2)
        var index = 0
        while index < utf8.count {
            guard let hi = nibble(utf8[index]), let lo = nibble(utf8[index + 1]) else {
                throw CryptoError.invalidHex
            }
            out.append((hi << 4) | lo)
            index += 2
        }
        return out
    }

    static func generateHex32() -> String {
        var generator = SystemRandomNumberGenerator()
        var bytes = [UInt8](repeating: 0, count: 16)
        for index in bytes.indices {
            bytes[index] = UInt8.random(in: 0...255, using: &generator)
        }
        return encode(bytes)
    }

    static func parseHex32(_ string: String) -> String? {
        let trimmed = trimUnicodeWhitespace(string)
        let utf8 = Array(trimmed.utf8)
        guard utf8.count == 32 else { return nil }
        var lowered = [UInt8](repeating: 0, count: 32)
        for (index, byte) in utf8.enumerated() {
            switch byte {
            case UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "a")...UInt8(ascii: "f"):
                lowered[index] = byte
            case UInt8(ascii: "A")...UInt8(ascii: "F"):
                lowered[index] = byte + 32
            default:
                return nil
            }
        }
        return String(decoding: lowered, as: UTF8.self)
    }

    private static func nibble(_ byte: UInt8) -> UInt8? {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"):
            return byte - UInt8(ascii: "0")
        case UInt8(ascii: "a")...UInt8(ascii: "f"):
            return byte - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A")...UInt8(ascii: "F"):
            return byte - UInt8(ascii: "A") + 10
        default:
            return nil
        }
    }
}

/// Opaque note identifier (32 lowercase hex characters from 16 random bytes).
public struct NoteID: Hashable, Equatable, Comparable, Sendable, CustomStringConvertible {
    public let rawValue: String

    private init(validated: String) {
        self.rawValue = validated
    }

    public init(parsing value: String) throws {
        guard let normalized = HexCodec.parseHex32(value) else {
            throw VaultError.invalidNoteID
        }
        self.rawValue = normalized
    }

    public static func generate() -> NoteID {
        NoteID(validated: HexCodec.generateHex32())
    }

    public var description: String { rawValue }

    public static func < (lhs: NoteID, rhs: NoteID) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// Opaque node identifier (32 lowercase hex characters from 16 random bytes).
public struct NodeID: Hashable, Equatable, Comparable, Sendable, CustomStringConvertible {
    public let rawValue: String

    private init(validated: String) {
        self.rawValue = validated
    }

    public init(parsing value: String) throws {
        guard let normalized = HexCodec.parseHex32(value) else {
            throw VaultError.invalidNodeID
        }
        self.rawValue = normalized
    }

    public static func generate() -> NodeID {
        NodeID(validated: HexCodec.generateHex32())
    }

    public var description: String { rawValue }

    public static func < (lhs: NodeID, rhs: NodeID) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}
