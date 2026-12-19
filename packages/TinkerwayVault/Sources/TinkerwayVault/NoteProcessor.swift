import Foundation

/// Output of a single conversion pass over an immutable note.
public struct ProcessOutput: Equatable, Sendable {
    public let title: String

    public init(title: String) {
        self.title = title
    }
}

/// Pluggable conversion from an immutable note to derived node metadata.
public protocol NoteProcessor: Sendable {
    func process(_ note: Note) throws -> ProcessOutput
}

/// Default deterministic processor: pick the first non-empty line, collapse
/// whitespace, normalize `YYYY-M-D` / `YYYY/M/D` dates to `YYYY-MM-DD`, and
/// truncate to the first 8 words / 60 Unicode scalar values.
public struct DefaultNoteProcessor: NoteProcessor, Sendable {
    public init() {}

    public func process(_ note: Note) throws -> ProcessOutput {
        ProcessOutput(title: Self.titleFromNormalized(note.rawText))
    }

    /// Derive a short title from the first line of `body` without date normalization.
    public static func titleFromBody(_ body: String) -> String {
        let firstLine = splitRustLines(body).first.map(trimUnicodeWhitespace) ?? ""
        return titleFromLine(firstLine)
    }

    static func titleFromNormalized(_ raw: String) -> String {
        let firstNonEmpty = splitRustLines(raw)
            .map(trimUnicodeWhitespace)
            .first(where: { !$0.isEmpty }) ?? ""
        let collapsed = collapseWhitespace(firstNonEmpty)
        let dated = normalizeDates(collapsed)
        return titleFromLine(dated)
    }

    private static func titleFromLine(_ firstLine: String) -> String {
        if firstLine.isEmpty {
            return "Untitled"
        }
        let allWords = splitUnicodeWhitespace(firstLine)
        let words = Array(allWords.prefix(8))
        var title = words.joined(separator: " ")
        if title.unicodeScalars.count > 60 {
            title = String(title.unicodeScalars.prefix(57)) + "…"
        }
        if words.count == 8 && allWords.count > 8 {
            title.append("…")
        }
        return title
    }

    private static func collapseWhitespace(_ string: String) -> String {
        splitUnicodeWhitespace(string).joined(separator: " ")
    }

    private static func normalizeDates(_ string: String) -> String {
        let scalars = Array(string.unicodeScalars)
        var out = String.UnicodeScalarView()
        var index = 0
        while index < scalars.count {
            if let (consumed, iso) = matchYMD(scalars, start: index) {
                let beforeOK = index == 0 || !isASCIIDigit(scalars[index - 1])
                let after = index + consumed
                let afterOK = after >= scalars.count || !isASCIIDigit(scalars[after])
                if beforeOK && afterOK {
                    out.append(contentsOf: iso.unicodeScalars)
                    index += consumed
                    continue
                }
            }
            out.append(scalars[index])
            index += 1
        }
        return String(out)
    }

    private static func matchYMD(_ scalars: [Unicode.Scalar], start: Int) -> (Int, String)? {
        guard let (afterYear, year) = takeDigits(scalars, start: start, min: 4, max: 4),
              afterYear < scalars.count else {
            return nil
        }
        let separator = scalars[afterYear]
        guard separator == "-" || separator == "/" else {
            return nil
        }
        guard let (afterMonth, month) = takeDigits(scalars, start: afterYear + 1, min: 1, max: 2),
              afterMonth < scalars.count,
              scalars[afterMonth] == separator else {
            return nil
        }
        guard let (afterDay, day) = takeDigits(scalars, start: afterMonth + 1, min: 1, max: 2),
              (1...12).contains(month),
              (1...31).contains(day) else {
            return nil
        }
        let iso = String(format: "%04u-%02u-%02u", year, month, day)
        return (afterDay - start, iso)
    }

    private static func takeDigits(
        _ scalars: [Unicode.Scalar],
        start: Int,
        min: Int,
        max: Int
    ) -> (Int, UInt32)? {
        var value: UInt32 = 0
        var count = 0
        var index = start
        while index < scalars.count && isASCIIDigit(scalars[index]) && count < max {
            value = value * 10 + (scalars[index].value - 48)
            count += 1
            index += 1
        }
        return count < min ? nil : (index, value)
    }

    private static func isASCIIDigit(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value >= 48 && scalar.value <= 57
    }
}
