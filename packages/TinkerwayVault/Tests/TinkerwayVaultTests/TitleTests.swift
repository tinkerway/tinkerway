import Foundation
import XCTest
@testable import TinkerwayVault

/// Titles must match the Rust `DefaultNoteProcessor` exactly. The vectors in
/// `fixtures/vault-v1/titles.json` were computed by the Rust crate.
final class TitleTests: XCTestCase {
    struct Vectors: Decodable {
        struct Case: Decodable {
            let input: String
            let processorTitle: String
            let titleFromBody: String
        }
        let cases: [Case]
    }

    func testRustTitleVectors() throws {
        let data = try Data(contentsOf: Fixtures.root.appendingPathComponent("titles.json"))
        let vectors = try JSONDecoder().decode(Vectors.self, from: data)
        XCTAssertGreaterThan(vectors.cases.count, 30)
        for c in vectors.cases {
            let note = Note(id: NoteID(String(repeating: "0", count: 32))!, rawText: c.input, capturedAt: 0)
            XCTAssertEqual(try DefaultNoteProcessor().process(note).title, c.processorTitle, "input: \(c.input.debugDescription)")
            XCTAssertEqual(titleFromBody(c.input), c.titleFromBody, "input: \(c.input.debugDescription)")
        }
    }

    // Ports of the Rust processor unit tests.

    func testTitleFromFirstWords() {
        XCTAssertEqual(titleFromBody("one two three"), "one two three")
        XCTAssertEqual(titleFromBody("a b c d e f g h i j"), "a b c d e f g h\u{2026}")
        XCTAssertEqual(titleFromBody("   \n"), "Untitled")
    }

    func testDefaultIsDeterministic() throws {
        let note = Note(id: NoteID(String(repeating: "1", count: 32))!,
                        rawText: "  Plan   launch  2024-1-5  next\n\nbody", capturedAt: 0)
        let a = try DefaultNoteProcessor().process(note)
        XCTAssertEqual(a, try DefaultNoteProcessor().process(note))
        XCTAssertEqual(a.title, "Plan launch 2024-01-05 next")
    }

    func testSkipsBlankLeadingLinesAndCollapsesSpace() throws {
        XCTAssertEqual(title("\n\n   Hello    world  \nmore"), "Hello world")
    }

    func testSlashDatesNormalizeLikeDashes() {
        XCTAssertEqual(title("Ship 2024/3/9 build"), "Ship 2024-03-09 build")
    }

    func testLeavesNonDatesAlone() {
        XCTAssertEqual(title("Version 1.2.3 stays"), "Version 1.2.3 stays")
    }

    private func title(_ raw: String) -> String {
        let note = Note(id: NoteID(String(repeating: "2", count: 32))!, rawText: raw, capturedAt: 0)
        return try! DefaultNoteProcessor().process(note).title
    }
}
