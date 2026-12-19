/// 32 lowercase hex characters from 16 random bytes.
enum Hex32 {
    static func generate() -> String {
        var rng = SystemRandomNumberGenerator()
        return Hex.encode((0..<16).map { _ in UInt8.random(in: .min ... .max, using: &rng) })
    }

    /// Trim, require exactly 32 ASCII hex digits, lowercase.
    static func parse(_ s: String) -> String? {
        let trimmed = RustText.trim(s)
        let utf8 = Array(trimmed.utf8)
        guard utf8.count == 32, utf8.allSatisfy({ isHexDigit($0) }) else { return nil }
        return trimmed.lowercased()
    }

    private static func isHexDigit(_ b: UInt8) -> Bool {
        (0x30...0x39).contains(b) || (0x41...0x46).contains(b) || (0x61...0x66).contains(b)
    }
}

/// Opaque id of an immutable capture. Its file is `notes/<id>.tw`.
public struct NoteID: Hashable, Sendable, CustomStringConvertible {
    public let rawValue: String

    /// Nil unless `string` is 32 hex digits (surrounding whitespace is ignored).
    public init?(_ string: String) {
        guard let value = Hex32.parse(string) else { return nil }
        rawValue = value
    }

    init(parsing string: String) throws {
        guard let id = NoteID(string) else { throw VaultError.invalidNoteID }
        self = id
    }

    private init(trusted value: String) {
        rawValue = value
    }

    static func generate() -> NoteID {
        NoteID(trusted: Hex32.generate())
    }

    public var description: String { rawValue }
}

/// Opaque id of a derived node in the tree.
public struct NodeID: Hashable, Sendable, CustomStringConvertible {
    public let rawValue: String

    public init?(_ string: String) {
        guard let value = Hex32.parse(string) else { return nil }
        rawValue = value
    }

    init(parsing string: String) throws {
        guard let id = NodeID(string) else { throw VaultError.invalidNodeID }
        self = id
    }

    private init(trusted value: String) {
        rawValue = value
    }

    static func generate() -> NodeID {
        NodeID(trusted: Hex32.generate())
    }

    public var description: String { rawValue }
}
