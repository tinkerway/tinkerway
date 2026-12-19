import Foundation
import XCTest
@testable import TinkerwayVault

/// Ports of the Rust store tests, plus the rules from docs/architecture.md and
/// docs/notes-ui.md: captures are never rewritten or moved, structure lives
/// only in tree.tw.
final class VaultTests: XCTestCase {
    private func newVault(key: VaultKey = .generate()) throws -> (Vault, URL) {
        let root = TempDir.make().appendingPathComponent("vault")
        return (try Vault(root: root, key: key), root)
    }

    private func noteURL(_ root: URL, _ id: NoteID) -> URL {
        root.appendingPathComponent("notes/\(id.rawValue).tw")
    }

    func testOpenCreatesLayout() throws {
        let (_, root) = try newVault()
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("manifest")),
                       Data("TWMANIFEST 1 aes-256-gcm\n".utf8))
        var isDir: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("notes").path, isDirectory: &isDir))
        XCTAssertTrue(isDir.boolValue)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("tree.tw").path))
    }

    func testCaptureIsVerbatimAndImmutable() throws {
        let (vault, root) = try newVault()
        let raw = "  keep  this\nexactly\n"
        let id = try vault.capture(raw)
        let path = noteURL(root, id)
        let before = try Data(contentsOf: path)
        XCTAssertEqual(Array(before.prefix(4)), Array("TW01".utf8))
        XCTAssertNil(before.range(of: Data("keep  this".utf8)))
        XCTAssertEqual(try vault.readNote(id).rawText, raw)

        let nodeID = try vault.convert(id)
        _ = try vault.addUnder(nodeID, rawText: "child thought")
        let child = try XCTUnwrap(vault.forest().first?.children.first)
        try vault.reparent(child.id, to: nil)
        _ = try vault.source(of: nodeID)

        XCTAssertEqual(try Data(contentsOf: path), before)
        XCTAssertEqual(try vault.readNote(id).rawText, raw)
    }

    func testCaptureWritesNTE1AndManifestLine() throws {
        let (vault, root) = try newVault()
        let id = try vault.capture("hello")
        let manifest = try String(contentsOf: root.appendingPathComponent("manifest"), encoding: .utf8)
        let note = try vault.readNote(id)
        XCTAssertEqual(manifest, "TWMANIFEST 1 aes-256-gcm\n\(id.rawValue) \(note.capturedAt)\n")
    }

    func testConvertIsDeterministicAndIdempotent() throws {
        let (vault, root) = try newVault()
        let id = try vault.capture("  Meet  on 2024-1-5 about rust")
        let a = try vault.convert(id)
        let treeBytes = try Data(contentsOf: root.appendingPathComponent("tree.tw"))
        let b = try vault.convert(id)
        XCTAssertEqual(a, b)
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("tree.tw")), treeBytes, "no rewrite")
        let node = try vault.node(a)
        XCTAssertEqual(node.title, "Meet on 2024-01-05 about rust")
        XCTAssertEqual(node.sourceNoteID, id)
        XCTAssertNil(node.parentID)
    }

    func testNestingKeepsChildOrderAcrossReopen() throws {
        let key = VaultKey.generate()
        let (vault, root) = try newVault(key: key)
        let rootNode = try vault.convert(vault.capture("Project"))
        let a = try vault.addUnder(rootNode, rawText: "first child")
        let b = try vault.addUnder(rootNode, rawText: "second child")
        let c = try vault.addUnder(rootNode, rawText: "third child")
        let reopened = try Vault(root: root, key: key)
        let forest = try reopened.forest()
        XCTAssertEqual(forest.count, 1)
        XCTAssertEqual(forest[0].children.map(\.id), [a, b, c])
        XCTAssertEqual(forest[0].children.map(\.title), ["first child", "second child", "third child"])
    }

    func testReparentMovesNodeAndKeepsSource() throws {
        let (vault, _) = try newVault()
        let left = try vault.convert(vault.capture("Left"))
        let right = try vault.convert(vault.capture("Right"))
        let child = try vault.addUnder(left, rawText: "move me")
        let sourceBefore = try XCTUnwrap(try vault.source(of: child))

        try vault.reparent(child, to: right)
        var forest = try vault.forest()
        XCTAssertTrue(try XCTUnwrap(forest.first { $0.id == left }).children.isEmpty)
        let rightNode = try XCTUnwrap(forest.first { $0.id == right })
        XCTAssertEqual(rightNode.children.map(\.id), [child])
        XCTAssertEqual(rightNode.children[0].parentID, right)
        XCTAssertEqual(try vault.source(of: child), sourceBefore)
        XCTAssertEqual(sourceBefore.rawText, "move me")

        try vault.reparent(child, to: nil)
        forest = try vault.forest()
        XCTAssertEqual(forest.map(\.id), [left, right, child])
    }

    func testReparentRejectsCyclesAndUnknownNodes() throws {
        let (vault, _) = try newVault()
        let root = try vault.convert(vault.capture("Root"))
        let child = try vault.addUnder(root, rawText: "Child")
        let grandchild = try vault.addUnder(child, rawText: "Grandchild")
        assertThrows(.cycle) { try vault.reparent(root, to: child) }
        assertThrows(.cycle) { try vault.reparent(root, to: grandchild) }
        assertThrows(.cycle) { try vault.reparent(root, to: root) }
        let unknown = NodeID(String(repeating: "f", count: 32))!
        assertThrows(.nodeNotFound) { try vault.reparent(unknown, to: nil) }
        assertThrows(.nodeNotFound) { try vault.reparent(child, to: unknown) }
        assertThrows(.nodeNotFound) { try vault.addUnder(unknown, rawText: "x") }
        XCTAssertEqual(vault.stream().count, 3, "a failed add under captures nothing")
    }

    func testQueuedThenConvert() throws {
        let (vault, _) = try newVault()
        let a = try vault.capture("inbox a")
        let b = try vault.capture("inbox b")
        XCTAssertEqual(vault.queuedNotes().count, 2)
        _ = try vault.convert(a)
        XCTAssertEqual(vault.queuedNotes().map(\.id), [b])
    }

    func testStreamIsOldestFirstAndKeepsOrganizedItems() throws {
        var now: UInt64 = 1_000
        let root = TempDir.make().appendingPathComponent("vault")
        let vault = try Vault(root: root, key: .generate(), clock: { now += 1; return now })
        let queued = try vault.capture("still waiting")
        let organized = try vault.capture("  Meet  on 2024-1-5 about rust")
        let later = try vault.capture("after the meeting")
        let nodeID = try vault.convert(organized)

        let stream = vault.stream()
        XCTAssertEqual(stream.map(\.id), [queued, organized, later])
        XCTAssertEqual(stream.map(\.capturedAt), [1_001, 1_002, 1_003])
        XCTAssertEqual(stream[0].status, .queued)
        XCTAssertEqual(stream[1].status, .organized(nodeID: nodeID, title: "Meet on 2024-01-05 about rust"))
        XCTAssertEqual(stream[1].rawText, "  Meet  on 2024-1-5 about rust")
        XCTAssertTrue(stream[2].isQueued)
        XCTAssertEqual(vault.notes().map(\.id), [later, organized, queued], "notes() is newest first")
    }

    func testStreamTiesKeepManifestOrder() throws {
        let root = TempDir.make().appendingPathComponent("vault")
        let vault = try Vault(root: root, key: .generate(), clock: { 42 })
        let ids = try (0..<5).map { try vault.capture("same second \($0)") }
        XCTAssertEqual(vault.stream().map(\.id), ids)
    }

    func testRejectsEmpty() throws {
        let (vault, root) = try newVault()
        assertThrows(.emptyBody) { try vault.capture("   ") }
        assertThrows(.emptyBody) { try vault.capture("") }
        assertThrows(.emptyBody) { try vault.capture("\u{3000}\n\t") }
        XCTAssertTrue(try noteFiles(in: root).isEmpty)
    }

    func testDiskIsCiphertextAndTreeIsSeparate() throws {
        let key = VaultKey.generate()
        let (vault, root) = try newVault(key: key)
        let id = try vault.capture("super secret content")
        _ = try vault.convert(vault.capture("secret tree title"))
        for url in try noteFiles(in: root) + [root.appendingPathComponent("tree.tw")] {
            XCTAssertNil(try Data(contentsOf: url).range(of: Data("secret".utf8)), url.lastPathComponent)
        }
        assertThrows(.crypto(.decrypt)) { try Vault(root: root, key: .generate()) }
        let reopened = try Vault(root: root, key: key)
        XCTAssertEqual(try reopened.readNote(id).rawText, "super secret content")
        XCTAssertEqual(try reopened.forest().first?.title, "secret tree title")
    }

    struct FailProcessor: NoteProcessor {
        func process(_ note: Note) throws -> ProcessOutput { throw VaultError.process("nope") }
    }

    func testProcessorErrorWritesNoNode() throws {
        let (vault, root) = try newVault()
        let id = try vault.capture("ok")
        assertThrows(.process("nope")) { try vault.convert(id, using: FailProcessor()) }
        XCTAssertTrue(try vault.forest().isEmpty)
        XCTAssertEqual(vault.queuedNotes().first?.id, id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("tree.tw").path))
    }

    struct TwoLineTitle: NoteProcessor {
        func process(_ note: Note) throws -> ProcessOutput {
            ProcessOutput(title: "first line\nsecond line")
        }
    }

    func testTitleWithNewLineRoundTrips() throws {
        let key = VaultKey.generate()
        let (vault, root) = try newVault(key: key)
        let node = try vault.convert(vault.capture("x"), using: TwoLineTitle())
        XCTAssertEqual(try Vault(root: root, key: key).node(node).title, "first line\nsecond line")
    }

    func testNotesAreNeverMovedOrRewritten() throws {
        let (vault, root) = try newVault()
        var ids: [NoteID] = []
        for text in ["a", "b", "c"] { ids.append(try vault.capture(text)) }
        let snapshot = try noteFiles(in: root).map { ($0.lastPathComponent, try Data(contentsOf: $0)) }
        let a = try vault.convert(ids[0])
        let b = try vault.convert(ids[1])
        _ = try vault.addUnder(a, rawText: "d")
        try vault.reparent(b, to: a)
        try vault.reparent(b, to: nil)
        let after = try noteFiles(in: root).map { ($0.lastPathComponent, try Data(contentsOf: $0)) }
        XCTAssertEqual(after.count, snapshot.count + 1)
        for (name, bytes) in snapshot {
            XCTAssertEqual(after.first { $0.0 == name }?.1, bytes, name)
        }
    }

    func testOpenCreatesMissingNotesFolder() throws {
        let root = try Fixtures.copy("empty-tree")
        XCTAssertNoThrow(try Vault(root: root, key: Fixtures.key()))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("notes").path))
    }

    func testCreateDirectNodesRoundTripWithDashInTWTREE1() throws {
        let key = VaultKey.generate()
        let (vault, root) = try newVault(key: key)

        let projectA = try vault.createNode(title: "  Project Alpha  ")
        let projectB = try vault.createNode(title: "Project Beta")
        let subArea = try vault.createNode(title: "Milestone 1\nQ1", under: projectA)
        let capturedChild = try vault.addUnder(subArea, rawText: "First captured task under Milestone 1")

        // Direct nodes never touch notes/ or manifest; only addUnder created one note.
        XCTAssertEqual(try noteFiles(in: root).count, 1)
        XCTAssertEqual(vault.stream().count, 1)
        XCTAssertNil(try vault.source(of: projectA))
        XCTAssertNil(try vault.source(of: projectB))
        XCTAssertNil(try vault.source(of: subArea))
        XCTAssertEqual(try vault.source(of: capturedChild)?.rawText, "First captured task under Milestone 1")
        let unknown = NodeID(String(repeating: "f", count: 32))!
        assertThrows(.nodeNotFound) { _ = try vault.source(of: unknown) }

        // Verify raw TWTREE 1 plaintext uses `-` for direct nodes and a NoteID for derived nodes.
        let treePlaintext = try String(
            decoding: Envelope.open(Data(contentsOf: root.appendingPathComponent("tree.tw")), key: key),
            as: UTF8.self
        )
        let projectANode = try vault.node(projectA)
        let subAreaNode = try vault.node(subArea)
        XCTAssertTrue(
            treePlaintext.contains("N \(projectA.rawValue) \(projectANode.createdAt) - - 1 \(subArea.rawValue)\n"),
            treePlaintext
        )
        XCTAssertTrue(
            treePlaintext.contains("N \(subArea.rawValue) \(subAreaNode.createdAt) - \(projectA.rawValue) 1 \(capturedChild.rawValue)\n"),
            treePlaintext
        )

        // Reparent a direct node and verify everything round-trips across reopen.
        try vault.reparent(subArea, to: projectB)
        let reopened = try Vault(root: root, key: key)
        let forest = try reopened.forest()
        XCTAssertEqual(forest.map(\.id), [projectA, projectB])
        XCTAssertEqual(forest[0].title, "Project Alpha")
        XCTAssertNil(forest[0].sourceNoteID)
        XCTAssertTrue(forest[0].children.isEmpty)
        XCTAssertEqual(forest[1].children.map(\.id), [subArea])
        XCTAssertEqual(forest[1].children[0].title, "Milestone 1\nQ1")
        XCTAssertNil(forest[1].children[0].sourceNoteID)
        XCTAssertEqual(forest[1].children[0].children.map(\.id), [capturedChild])
        XCTAssertNotNil(forest[1].children[0].children[0].sourceNoteID)
        XCTAssertNil(try reopened.source(of: subArea))
        XCTAssertEqual(try reopened.source(of: capturedChild)?.rawText, "First captured task under Milestone 1")
    }

    // MARK: Step 2 edits, on a copy of fixtures/vault-v1/nested
    //
    //   Plan launch (P)            ae3c Groceries (G)       9392 moved back (M)
    //   ├─ 1169 first child (F)    └─ 1b96 Two-line title
    //   │  ├─ 5efd Café
    //   │  └─ 4c7a one two …
    //   └─ a236 second child (S)

    private enum Nested {
        static let p = NodeID("5ab610c2c28eb109ac0a006e9f2899a4")!
        static let f = NodeID("116937bff15e88c61d9f50085fd5b28a")!
        static let cafe = NodeID("5efde91601f5cc26ff62e49d3d76bfe2")!
        static let eight = NodeID("4c7acc7d1f8fe893f12f47c5a186ac1f")!
        static let s = NodeID("a236ea18fbc7c670c8e328de75a7dbea")!
        static let g = NodeID("ae3c9d07a495027a1a9d90f9758a962e")!
        static let twoLine = NodeID("1b963079afc05acbd2b4e56d0a7d4f7d")!
        static let m = NodeID("93920ca835beb91550341444c951c4fb")!
        static let fNote = NoteID("fcf4f222f2c6da2aa59d2e683303818b")!
        static let twoLineNote = NoteID("0194339e8dff5618b9058747395c8b13")!
    }

    private func openNested() throws -> (Vault, URL) {
        let root = try Fixtures.copy("nested")
        return (try Vault(root: root, key: Fixtures.key()), root)
    }

    private func treeBytes(_ root: URL) throws -> Data {
        try Data(contentsOf: root.appendingPathComponent("tree.tw"))
    }

    func testDeletePromotesChildrenInPlaceAndRequeuesCapture() throws {
        let (vault, root) = try openNested()
        let notesBefore = try noteFiles(in: root).map { try Data(contentsOf: $0) }

        try vault.deleteNode(Nested.f)
        try vault.deleteNode(Nested.g)

        let reopened = try Vault(root: root, key: Fixtures.key())
        let forest = try reopened.forest()
        XCTAssertEqual(forest.map(\.id), [Nested.p, Nested.twoLine, Nested.m], "root children take the root's place")
        XCTAssertEqual(forest[0].children.map(\.id), [Nested.cafe, Nested.eight, Nested.s], "children replace F before S")
        XCTAssertEqual(try reopened.node(Nested.cafe).parentID, Nested.p)
        XCTAssertNil(try reopened.node(Nested.twoLine).parentID)
        assertThrows(.nodeNotFound) { _ = try reopened.node(Nested.f) }
        assertThrows(.nodeNotFound) { try reopened.deleteNode(Nested.f) }

        let item = try XCTUnwrap(reopened.stream().first { $0.id == Nested.fNote })
        XCTAssertTrue(item.isQueued)
        XCTAssertEqual(item.rawText, "first child")
        XCTAssertEqual(try noteFiles(in: root).map { try Data(contentsOf: $0) }, notesBefore)
    }

    func testMoveNodeReordersAndInsertsAtClampedIndex() throws {
        let (vault, root) = try openNested()

        try vault.moveNode(Nested.s, to: Nested.p, at: 0)
        XCTAssertEqual(try vault.node(Nested.p).childIDs, [Nested.s, Nested.f])

        try vault.moveNode(Nested.m, to: Nested.f, at: 1)
        XCTAssertEqual(try vault.node(Nested.f).childIDs, [Nested.cafe, Nested.m, Nested.eight])

        // Index counts positions without the moved node, so index 2 of three siblings is last.
        try vault.moveNode(Nested.eight, to: Nested.f, at: 0)
        try vault.moveNode(Nested.cafe, to: Nested.f, at: 2)
        XCTAssertEqual(try vault.node(Nested.f).childIDs, [Nested.eight, Nested.m, Nested.cafe])

        try vault.moveNode(Nested.cafe, to: nil, at: -3)
        try vault.moveNode(Nested.eight, to: nil, at: 99)
        XCTAssertEqual(try vault.forest().map(\.id), [Nested.cafe, Nested.p, Nested.g, Nested.eight])

        assertThrows(.cycle) { try vault.moveNode(Nested.p, to: Nested.m, at: 0) }
        assertThrows(.cycle) { try vault.moveNode(Nested.p, to: Nested.p, at: 0) }
        let unknown = NodeID(String(repeating: "d", count: 32))!
        assertThrows(.nodeNotFound) { try vault.moveNode(unknown, to: nil, at: 0) }
        assertThrows(.nodeNotFound) { try vault.moveNode(Nested.m, to: unknown, at: 0) }

        let before = try treeBytes(root)
        try vault.moveNode(Nested.eight, to: nil, at: 3)
        XCTAssertEqual(try treeBytes(root), before, "a move that changes nothing writes nothing")

        let reopened = try Vault(root: root, key: Fixtures.key())
        XCTAssertEqual(try reopened.forest().map(\.id), [Nested.cafe, Nested.p, Nested.g, Nested.eight])
        XCTAssertEqual(try reopened.node(Nested.f).childIDs, [Nested.m])
        XCTAssertEqual(try reopened.node(Nested.m).parentID, Nested.f)
    }

    func testRenameChangesOnlyTheNodeTitle() throws {
        let (vault, root) = try openNested()
        let capturedBefore = try vault.readNote(Nested.twoLineNote).rawText

        try vault.renameNode(Nested.twoLine, to: "  Shipping list\n")
        assertThrows(.emptyTitle) { try vault.renameNode(Nested.twoLine, to: " \n ") }
        assertThrows(.nodeNotFound) { try vault.renameNode(NodeID(String(repeating: "c", count: 32))!, to: "x") }

        let before = try treeBytes(root)
        try vault.renameNode(Nested.twoLine, to: "Shipping list")
        XCTAssertEqual(try treeBytes(root), before, "an unchanged title writes nothing")

        let reopened = try Vault(root: root, key: Fixtures.key())
        XCTAssertEqual(try reopened.node(Nested.twoLine).title, "Shipping list")
        XCTAssertEqual(try reopened.readNote(Nested.twoLineNote).rawText, capturedBefore)
        XCTAssertEqual(reopened.stream().first { $0.id == Nested.twoLineNote }?.nodeTitle, "Shipping list")
    }

    func testCreateNodeRejectsEmptyTitleAndUnknownParent() throws {
        let (vault, root) = try newVault()
        assertThrows(.emptyTitle) { try vault.createNode(title: "") }
        assertThrows(.emptyTitle) { try vault.createNode(title: "   \t\n\u{3000} ") }
        let unknown = NodeID(String(repeating: "e", count: 32))!
        assertThrows(.nodeNotFound) { try vault.createNode(title: "Orphan", under: unknown) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("tree.tw").path))
        XCTAssertTrue(vault.stream().isEmpty)
    }
}
