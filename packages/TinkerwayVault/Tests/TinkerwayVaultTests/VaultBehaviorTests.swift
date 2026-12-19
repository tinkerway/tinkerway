import Foundation
import XCTest
@testable import TinkerwayVault

final class VaultBehaviorTests: XCTestCase {
    private func makeTempDir() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("tinkerway-vault-test-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: url)
        }
        return url
    }

    func testCaptureIsVerbatimAndImmutable() throws {
        let dir = makeTempDir()
        let key = VaultKey.generate()
        let vault = try Vault.open(at: dir, key: key)
        let raw = "  keep  this\nexactly\n"

        let noteID = try vault.captureNote(raw)
        let noteURL = dir.appendingPathComponent("notes/\(noteID.rawValue).tw")
        let beforeBytes = try Data(contentsOf: noteURL)
        XCTAssertEqual(beforeBytes.prefix(4), Data("TW01".utf8))
        XCTAssertFalse(String(decoding: beforeBytes, as: UTF8.self).contains("keep  this"))

        XCTAssertEqual(try vault.readNote(id: noteID).rawText, raw)

        let rootID = try vault.processNote(id: noteID)
        let childID = try vault.addSubnode(parentID: rootID, rawText: "child thought")
        try vault.reparentNode(id: childID, newParentID: nil)
        _ = try vault.listStream()
        _ = try vault.getSource(nodeID: rootID)

        let afterBytes = try Data(contentsOf: noteURL)
        XCTAssertEqual(beforeBytes, afterBytes)
        XCTAssertEqual(try vault.readNote(id: noteID).rawText, raw)
    }

    func testProcessIsDeterministicAndIdempotent() throws {
        let dir = makeTempDir()
        let vault = try Vault.open(at: dir, key: VaultKey.generate())
        let noteID = try vault.captureNote("  Meet  on 2024-1-5 about swift")

        let first = try vault.processNote(id: noteID)
        let second = try vault.processNote(id: noteID)
        XCTAssertEqual(first, second)

        let node = try vault.getNode(id: first)
        XCTAssertEqual(node.title, "Meet on 2024-01-05 about swift")
        XCTAssertEqual(node.sourceNoteID, noteID)
        XCTAssertNil(node.parentID)
    }

    func testNestingPreservesChildOrderAcrossReopen() throws {
        let dir = makeTempDir()
        let key = VaultKey.generate()
        let vault = try Vault.open(at: dir, key: key)
        let rootNote = try vault.captureNote("Project")
        let rootNode = try vault.processNote(id: rootNote)
        let a = try vault.addSubnode(parentID: rootNode, rawText: "first child")
        let b = try vault.addSubnode(parentID: rootNode, rawText: "second child")
        let c = try vault.addSubnode(parentID: rootNode, rawText: "third child")

        let reopened = try Vault.open(at: dir, key: key)
        let forest = try reopened.listTree()
        XCTAssertEqual(forest.count, 1)
        XCTAssertEqual(forest[0].children.map(\.id), [a, b, c])
        XCTAssertEqual(forest[0].children.map(\.title), ["first child", "second child", "third child"])
    }

    func testReparentMovesNodeAndRejectsCycles() throws {
        let dir = makeTempDir()
        let vault = try Vault.open(at: dir, key: VaultKey.generate())
        let left = try vault.processNote(id: try vault.captureNote("Left"))
        let right = try vault.processNote(id: try vault.captureNote("Right"))
        let child = try vault.addSubnode(parentID: left, rawText: "move me")
        let sourceBefore = try vault.getSource(nodeID: child)

        try vault.reparentNode(id: child, newParentID: right)
        let forest = try vault.listTree()
        XCTAssertTrue(forest.first(where: { $0.id == left })?.children.isEmpty == true)
        let rightNode = try XCTUnwrap(forest.first(where: { $0.id == right }))
        XCTAssertEqual(rightNode.children.map(\.id), [child])
        XCTAssertEqual(rightNode.children[0].parentID, right)
        XCTAssertEqual(try vault.getSource(nodeID: child), sourceBefore)

        XCTAssertThrowsError(try vault.reparentNode(id: right, newParentID: child)) { error in
            XCTAssertEqual(error as? VaultError, .cycle)
        }
        XCTAssertThrowsError(try vault.reparentNode(id: right, newParentID: right)) { error in
            XCTAssertEqual(error as? VaultError, .cycle)
        }
        XCTAssertThrowsError(try vault.reparentNode(id: NodeID.generate(), newParentID: nil)) { error in
            XCTAssertEqual(error as? VaultError, .nodeNotFound)
        }

        try vault.reparentNode(id: child, newParentID: nil)
        XCTAssertEqual(try vault.listTree().map(\.id), [left, right, child])
    }

    func testStreamTracksQueuedAndOrganizedItems() throws {
        let dir = makeTempDir()
        let vault = try Vault.open(at: dir, key: VaultKey.generate())
        let q1 = try vault.captureNote("First queued")
        let orgNote = try vault.captureNote("  Plan  2024/3/9  release")
        let orgNode = try vault.processNote(id: orgNote)
        let subNode = try vault.addSubnode(parentID: orgNode, rawText: "Nested step")
        let subSource = try vault.getSource(nodeID: subNode)

        let stream = try vault.listStream()
        XCTAssertEqual(stream.map(\.id), [q1, orgNote, subSource.id])
        XCTAssertEqual(stream[0].status, .queued)
        XCTAssertEqual(stream[1].status, .organized(nodeID: orgNode, title: "Plan 2024-03-09 release"))
        XCTAssertEqual(stream[2].status, .organized(nodeID: subNode, title: "Nested step"))

        let unprocessed = try vault.listUnprocessed()
        XCTAssertEqual(unprocessed.map(\.id), [q1])
    }

    func testRejectsEmptyCaptures() throws {
        let dir = makeTempDir()
        let vault = try Vault.open(at: dir, key: VaultKey.generate())
        for empty in ["", "   ", "\n\t  \r\n", "\u{00A0}"] {
            XCTAssertThrowsError(try vault.captureNote(empty)) { error in
                XCTAssertEqual(error as? VaultError, .emptyBody)
            }
        }
    }

    func testProcessorErrorWritesNoNode() throws {
        struct FailProcessor: NoteProcessor {
            func process(_ note: Note) throws -> ProcessOutput {
                throw VaultError.processFailed("nope")
            }
        }

        let dir = makeTempDir()
        let vault = try Vault.open(at: dir, key: VaultKey.generate())
        let noteID = try vault.captureNote("ok")
        XCTAssertThrowsError(try vault.processNote(id: noteID, processor: FailProcessor())) { error in
            XCTAssertEqual(error as? VaultError, .processFailed("nope"))
        }
        XCTAssertTrue(try vault.listTree().isEmpty)
        XCTAssertEqual(try vault.listUnprocessed().map(\.id), [noteID])
    }

    func testDefaultNoteProcessorRules() throws {
        let processor = DefaultNoteProcessor()
        func title(_ raw: String) throws -> String {
            try processor.process(Note(id: NoteID.generate(), rawText: raw, capturedAt: 0)).title
        }

        XCTAssertEqual(try title("\n\n   Hello    world  \nmore"), "Hello world")
        XCTAssertEqual(try title("  Plan   launch  2024-1-5  next\n\nbody"), "Plan launch 2024-01-05 next")
        XCTAssertEqual(try title("Ship 2024/3/9 build"), "Ship 2024-03-09 build")
        XCTAssertEqual(try title("Mixed 2024-3/9 stays"), "Mixed 2024-3/9 stays")
        XCTAssertEqual(try title("Bad 2024-13-01 and 2024-00-05 and 2024-1-32"), "Bad 2024-13-01 and 2024-00-05 and 2024-1-32")
        XCTAssertEqual(try title("Embedded 12024-1-5 and 2024-1-55"), "Embedded 12024-1-5 and 2024-1-55")
        XCTAssertEqual(try title("Version 1.2.3 stays"), "Version 1.2.3 stays")
        XCTAssertEqual(try title("a b c d e f g h i j"), "a b c d e f g h…")
        XCTAssertEqual(try title(String(repeating: "x", count: 70)), String(repeating: "x", count: 57) + "…")
        XCTAssertEqual(DefaultNoteProcessor.titleFromBody("   \n"), "Untitled")
        XCTAssertEqual(DefaultNoteProcessor.titleFromBody("one two three"), "one two three")
    }

    func testVaultKeyRedactsDescriptions() throws {
        let hex = "000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f"
        let key = try VaultKey(hex: hex)
        XCTAssertEqual(String(describing: key), "VaultKey(<redacted>)")
        XCTAssertEqual(String(reflecting: key), "VaultKey(<redacted>)")
        XCTAssertFalse(String(describing: key).contains("000102"))
    }

    func testVaultKeyRejectsBadHexAndLength() {
        XCTAssertThrowsError(try VaultKey(hex: "zz")) { error in
            XCTAssertEqual(error as? CryptoError, .invalidHex)
        }
        XCTAssertThrowsError(try VaultKey(hex: "001122")) { error in
            XCTAssertEqual(error as? CryptoError, .invalidKeyLength)
        }
        XCTAssertThrowsError(try VaultKey(bytes: Data(repeating: 0, count: 16))) { error in
            XCTAssertEqual(error as? CryptoError, .invalidKeyLength)
        }
    }
}
