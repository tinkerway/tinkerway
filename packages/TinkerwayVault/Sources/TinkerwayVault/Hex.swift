enum Hex {
    private static let digits = Array("0123456789abcdef".utf8)

    /// Lowercase hex, as the Rust crate writes it.
    static func encode(_ bytes: some Sequence<UInt8>) -> String {
        var out: [UInt8] = []
        for b in bytes {
            out.append(digits[Int(b >> 4)])
            out.append(digits[Int(b & 0x0f)])
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// Trims surrounding whitespace, accepts either case, rejects odd lengths.
    static func decode(_ s: String) throws -> [UInt8] {
        let bytes = Array(RustText.trim(s).utf8)
        guard bytes.count % 2 == 0 else { throw VaultError.crypto(.invalidHex) }
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count / 2)
        var i = 0
        while i < bytes.count {
            out.append(try nibble(bytes[i]) << 4 | nibble(bytes[i + 1]))
            i += 2
        }
        return out
    }

    private static func nibble(_ b: UInt8) throws -> UInt8 {
        switch b {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): return b - UInt8(ascii: "0")
        case UInt8(ascii: "a")...UInt8(ascii: "f"): return b - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A")...UInt8(ascii: "F"): return b - UInt8(ascii: "A") + 10
        default: throw VaultError.crypto(.invalidHex)
        }
    }
}
