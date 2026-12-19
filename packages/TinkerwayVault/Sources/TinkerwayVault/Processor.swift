/// What one conversion pass produces. Only the title is stored, on the
/// derived node; the capture keeps the original words.
public struct ProcessOutput: Equatable, Sendable {
    public var title: String

    public init(title: String) {
        self.title = title
    }
}

/// The single conversion pass from a capture to a node. Swap in another
/// implementation (an LLM pass, later) without changing storage.
public protocol NoteProcessor {
    func process(_ note: Note) throws -> ProcessOutput
}

/// Port of the Rust `DefaultNoteProcessor`: take the first non-blank line,
/// collapse whitespace, rewrite `YYYY-M-D` and `YYYY/M/D` dates to
/// `YYYY-MM-DD`, then keep at most 8 words and about 60 characters.
///
/// Deterministic: the same capture always gives the same title.
public struct DefaultNoteProcessor: NoteProcessor, Sendable {
    public init() {}

    public func process(_ note: Note) throws -> ProcessOutput {
        ProcessOutput(title: TitleRules.titleFromNormalized(note.rawText))
    }
}

/// Port of the Rust `title_from_body`: title from the first line only, without
/// whitespace collapsing or date rewriting. "Untitled" when that line is blank.
public func titleFromBody(_ body: String) -> String {
    let first = RustText.lines(RustText.scalars(body)).first ?? []
    return TitleRules.titleFromLine(RustText.trim(first))
}

enum TitleRules {
    static let maxWords = 8
    static let maxScalars = 60
    static let keptScalars = 57
    static let ellipsis: Unicode.Scalar = "\u{2026}"

    static func titleFromNormalized(_ raw: String) -> String {
        let line = RustText.lines(RustText.scalars(raw))
            .map(RustText.trim)
            .first { !$0.isEmpty } ?? []
        let collapsed = joinWords(RustText.splitWhitespace(line))
        return titleFromLine(normalizeDates(collapsed))
    }

    static func titleFromLine(_ line: Scalars) -> String {
        if line.isEmpty { return "Untitled" }
        let allWords = RustText.splitWhitespace(line)
        let words = Array(allWords.prefix(maxWords))
        var title = joinWords(words)
        if title.count > maxScalars {
            title = Array(title.prefix(keptScalars)) + [ellipsis]
        }
        // Both marks can apply, giving two ellipses, exactly as in Rust.
        if words.count == maxWords && allWords.count > maxWords {
            title.append(ellipsis)
        }
        return RustText.string(title)
    }

    private static func joinWords(_ words: [Scalars]) -> Scalars {
        Array(words.joined(separator: [" "]))
    }

    /// `YYYY-M-D` or `YYYY/M/D` (month 1-12, day 1-31, same separator twice,
    /// no ASCII digit directly before or after) becomes `YYYY-MM-DD`.
    static func normalizeDates(_ s: Scalars) -> Scalars {
        var out: Scalars = []
        var i = 0
        while i < s.count {
            if let (consumed, iso) = matchYMD(s, at: i) {
                let beforeOK = i == 0 || !RustText.isASCIIDigit(s[i - 1])
                let after = i + consumed
                let afterOK = after >= s.count || !RustText.isASCIIDigit(s[after])
                if beforeOK && afterOK {
                    out.append(contentsOf: iso)
                    i += consumed
                    continue
                }
            }
            out.append(s[i])
            i += 1
        }
        return out
    }

    private static func matchYMD(_ s: Scalars, at start: Int) -> (Int, Scalars)? {
        guard let (afterYear, year) = takeDigits(s, start, min: 4, max: 4), afterYear < s.count else { return nil }
        let sep = s[afterYear]
        guard sep == "-" || sep == "/" else { return nil }
        guard let (afterMonth, month) = takeDigits(s, afterYear + 1, min: 1, max: 2),
              afterMonth < s.count, s[afterMonth] == sep,
              let (afterDay, day) = takeDigits(s, afterMonth + 1, min: 1, max: 2),
              (1...12).contains(month), (1...31).contains(day)
        else { return nil }
        let iso = pad(year, 4) + "-" + pad(month, 2) + "-" + pad(day, 2)
        return (afterDay - start, RustText.scalars(iso))
    }

    private static func takeDigits(_ s: Scalars, _ start: Int, min: Int, max: Int) -> (Int, UInt32)? {
        var n: UInt32 = 0
        var count = 0
        var i = start
        while i < s.count, RustText.isASCIIDigit(s[i]), count < max {
            n = n * 10 + (s[i].value - 0x30)
            count += 1
            i += 1
        }
        return count < min ? nil : (i, n)
    }

    private static func pad(_ n: UInt32, _ width: Int) -> String {
        let digits = String(n)
        return String(repeating: "0", count: Swift.max(0, width - digits.count)) + digits
    }
}
