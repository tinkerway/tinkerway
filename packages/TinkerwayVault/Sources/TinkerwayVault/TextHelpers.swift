import Foundation

/// Split a string into lines matching Rust `str::lines()`: splits on `\n` and
/// strips a single immediately preceding `\r`, omitting a single trailing empty
/// element when the string ends with `\n`.
func splitRustLines(_ string: String) -> [String] {
    guard !string.isEmpty else { return [] }
    let scalars = Array(string.unicodeScalars)
    var lines: [String] = []
    var start = 0
    var i = 0
    while i < scalars.count {
        if scalars[i] == "\n" {
            let end = (i > start && scalars[i - 1] == "\r") ? (i - 1) : i
            lines.append(String(String.UnicodeScalarView(scalars[start..<end])))
            start = i + 1
        }
        i += 1
    }
    if start < scalars.count {
        lines.append(String(String.UnicodeScalarView(scalars[start..<scalars.count])))
    }
    return lines
}

/// Trim leading and trailing Unicode whitespace scalars (matching Rust `str::trim`).
func trimUnicodeWhitespace(_ string: String) -> String {
    let scalars = string.unicodeScalars
    var start = scalars.startIndex
    var end = scalars.endIndex
    while start < end && scalars[start].properties.isWhitespace {
        start = scalars.index(after: start)
    }
    while end > start {
        let prev = scalars.index(before: end)
        if scalars[prev].properties.isWhitespace {
            end = prev
        } else {
            break
        }
    }
    return String(scalars[start..<end])
}

/// Split on runs of Unicode whitespace scalars (matching Rust `str::split_whitespace`).
func splitUnicodeWhitespace(_ string: String) -> [String] {
    let scalars = string.unicodeScalars
    var words: [String] = []
    var currentStart: String.UnicodeScalarView.Index?
    var index = scalars.startIndex
    while index < scalars.endIndex {
        if scalars[index].properties.isWhitespace {
            if let start = currentStart {
                words.append(String(scalars[start..<index]))
                currentStart = nil
            }
        } else if currentStart == nil {
            currentStart = index
        }
        index = scalars.index(after: index)
    }
    if let start = currentStart {
        words.append(String(scalars[start..<scalars.endIndex]))
    }
    return words
}

/// True when every Unicode scalar is whitespace (or the string is empty).
func isAllUnicodeWhitespace(_ string: String) -> Bool {
    string.unicodeScalars.allSatisfy { $0.properties.isWhitespace }
}
