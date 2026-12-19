// Text helpers that match the Rust standard library exactly.
//
// The v1 format and the title rules were written against Rust's `str` API.
// Swift's `Character` works on grapheme clusters and its whitespace test is
// different, so everything here works on Unicode scalars instead:
//
// - whitespace is the Unicode `White_Space` property (Rust `char::is_whitespace`)
// - `lines` splits on "\n" and drops one trailing "\r" per line (Rust `str::lines`)
// - counts are scalar counts (Rust `chars().count()`)

typealias Scalars = [Unicode.Scalar]

enum RustText {
    static func isWhitespace(_ s: Unicode.Scalar) -> Bool {
        s.properties.isWhitespace
    }

    static func isASCIIDigit(_ s: Unicode.Scalar) -> Bool {
        s.value >= 0x30 && s.value <= 0x39
    }

    static func scalars(_ s: String) -> Scalars {
        Array(s.unicodeScalars)
    }

    static func string(_ s: some Sequence<Unicode.Scalar>) -> String {
        var view = String.UnicodeScalarView()
        view.append(contentsOf: s)
        return String(view)
    }

    /// Rust `str::lines`: split on "\n", strip one trailing "\r" from each line,
    /// and yield no final empty line after a trailing "\n".
    static func lines(_ s: Scalars) -> [Scalars] {
        var out: [Scalars] = []
        var current: Scalars = []
        for scalar in s {
            if scalar == "\n" {
                out.append(stripCR(current))
                current = []
            } else {
                current.append(scalar)
            }
        }
        if !current.isEmpty {
            out.append(stripCR(current))
        }
        return out
    }

    private static func stripCR(_ line: Scalars) -> Scalars {
        line.last == "\r" ? Array(line.dropLast()) : line
    }

    /// Rust `str::trim`.
    static func trim(_ s: Scalars) -> Scalars {
        guard let start = s.firstIndex(where: { !isWhitespace($0) }),
              let end = s.lastIndex(where: { !isWhitespace($0) })
        else { return [] }
        return Array(s[start...end])
    }

    static func trim(_ s: String) -> String {
        string(trim(scalars(s)))
    }

    /// Rust `str::split_whitespace`.
    static func splitWhitespace(_ s: Scalars) -> [Scalars] {
        s.split(whereSeparator: isWhitespace).map(Array.init)
    }

    static func splitWhitespace(_ s: String) -> [String] {
        splitWhitespace(scalars(s)).map { string($0) }
    }

    /// Rust `u32::from_str` / `u64::from_str` / `usize::from_str`: optional
    /// leading "+", then one or more ASCII digits, no overflow.
    static func parseUnsigned<T: FixedWidthInteger & UnsignedInteger>(_ s: String, as _: T.Type = T.self) -> T? {
        var digits = Substring(s)
        if digits.first == "+" { digits = digits.dropFirst() }
        guard !digits.isEmpty else { return nil }
        var value: T = 0
        for unit in digits.utf8 {
            guard unit >= 0x30, unit <= 0x39 else { return nil }
            let (times10, o1) = value.multipliedReportingOverflow(by: 10)
            let (sum, o2) = times10.addingReportingOverflow(T(unit - 0x30))
            if o1 || o2 { return nil }
            value = sum
        }
        return value
    }

    /// Strict UTF-8: nil for any invalid byte sequence. A leading BOM is kept,
    /// as Rust `str::from_utf8` keeps it.
    static func strictUTF8<C: Collection>(_ bytes: C) -> String? where C.Element == UInt8 {
        let s = String(decoding: bytes, as: UTF8.self)
        return s.utf8.elementsEqual(bytes) ? s : nil
    }
}
