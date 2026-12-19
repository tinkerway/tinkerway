import Foundation
import XCTest
@testable import TinkerwayVault

/// The Rust-made test vaults must read back exactly, and re-encode to the
/// same bytes.
final class FixtureTests: XCTestCase {
    func testGoodVaultsMatchExpectedContent() throws {
        for name in Fixtures.goodVaults {
            let expected = try Fixtures.expected(name)
            XCTAssertEqual(expected.formatVersion, 1)
            let vault = try Vault(root: Fixtures.copy(name), key: Fixtures.key())

            let stream = vault.stream()
            XCTAssertEqual(stream.map(\.id.rawValue), expected.stream.map(\.id), name)
            for (item, want) in zip(stream, expected.stream) {
                XCTAssertEqual(item.rawText, want.rawText, "\(name) \(want.id)")
                XCTAssertEqual(item.capturedAt, want.capturedAt, "\(name) \(want.id)")
                XCTAssertEqual(item.nodeID?.rawValue, want.nodeId, "\(name) \(want.id)")
                XCTAssertEqual(item.nodeTitle, want.title, "\(name) \(want.id)")
                XCTAssertTrue(item.isReadable)
                let note = try vault.readNote(item.id)
                XCTAssertEqual(note.rawText, want.rawText)
            }

            let forest = try vault.forest()
            XCTAssertEqual(forest.map(\.id.rawValue), expected.roots, name)
            let flat = flatten(forest)
            XCTAssertEqual(flat.count, expected.nodes.count, name)
            for (tn, want) in zip(flat, expected.nodes) {
                XCTAssertEqual(tn.id.rawValue, want.id)
                XCTAssertEqual(tn.title, want.title)
                XCTAssertEqual(tn.parentID?.rawValue, want.parentId)
                XCTAssertEqual(tn.node.childIDs.map(\.rawValue), want.childIds)
                XCTAssertEqual(tn.children.map(\.id.rawValue), want.childIds)
                XCTAssertEqual(tn.sourceNoteID?.rawValue, want.sourceNoteId)
                XCTAssertEqual(tn.node.createdAt, want.createdAt)
                let source = try XCTUnwrap(try vault.source(of: tn.id))
                XCTAssertEqual(source.id.rawValue, want.sourceNoteId)
                XCTAssertEqual(try vault.node(tn.id), tn.node)
            }
        }
    }

    func testNestedFixtureHasTheInterestingCases() throws {
        let expected = try Fixtures.expected("nested")
        XCTAssertTrue(expected.nodes.contains { $0.title.contains("\n") }, "a title with a new line")
        XCTAssertTrue(expected.nodes.contains { node in
            node.parentId.map { parent in expected.nodes.contains { $0.id == parent && $0.parentId != nil } } ?? false
        }, "three levels deep")
        XCTAssertTrue(expected.stream.contains { $0.nodeId == nil }, "a queued capture")
        XCTAssertTrue(expected.stream.contains { $0.rawText.contains("\r\n") }, "CRLF kept verbatim")
        XCTAssertEqual(try Fixtures.expected("empty-tree").nodes.count, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: Fixtures.root.appendingPathComponent("empty-tree/tree.tw").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: Fixtures.root.appendingPathComponent("queued-only/tree.tw").path))
    }

    /// Decode, re-encode, compare bytes: manifest, tree plaintext, NTE1 payloads.
    func testReencodingIsByteForByte() throws {
        let key = try Fixtures.key()
        for name in Fixtures.goodVaults {
            let dir = Fixtures.root.appendingPathComponent(name)

            let manifestBytes = try Data(contentsOf: dir.appendingPathComponent("manifest"))
            XCTAssertEqual(try Manifest.parse(manifestBytes).render(), manifestBytes, name)

            let treeURL = dir.appendingPathComponent("tree.tw")
            if FileManager.default.fileExists(atPath: treeURL.path) {
                let plaintext = try Envelope.open(Data(contentsOf: treeURL), key: key)
                XCTAssertEqual(try NodeTree.parse(plaintext).render(), plaintext, name)
            }

            let manifest = try Manifest.parse(manifestBytes)
            for entry in manifest.entries {
                let url = dir.appendingPathComponent("notes/\(entry.id.rawValue).tw")
                let envelope = try Data(contentsOf: url)
                let payload = try Envelope.open(envelope, key: key)
                XCTAssertEqual(envelope.count, 4 + 12 + payload.count + 16, "envelope layout")
                XCTAssertEqual(Array(envelope.prefix(4)), Array("TW01".utf8))
                let note = try NoteCodec.decode(id: entry.id, manifestCapturedAt: entry.capturedAt, payload: payload)
                if payload.starts(with: Array("NTE1".utf8)) {
                    XCTAssertEqual(NoteCodec.encode(note), payload, "\(name) \(entry.id)")
                } else {
                    XCTAssertEqual(name, "legacy-payload", "only the legacy fixture lacks NTE1")
                    XCTAssertEqual(note.capturedAt, entry.capturedAt)
                }
            }
        }
    }

    func testEmptyTreeRendersLikeRust() throws {
        XCTAssertEqual(NodeTree.empty().render(), Data("TWTREE 1\nR\n".utf8))
        XCTAssertEqual(Manifest.empty().render(), Data("TWMANIFEST 1 aes-256-gcm\n".utf8))
    }

    func testReadingNeverChangesFiles() throws {
        let root = try Fixtures.copy("nested")
        let before = try snapshot(root)
        let vault = try Vault(root: root, key: Fixtures.key())
        _ = vault.stream()
        _ = vault.notes()
        _ = try vault.forest()
        for item in vault.stream() { _ = try vault.readNote(item.id) }
        XCTAssertEqual(try snapshot(root), before)
    }

    /// Writing with Swift on top of a Rust vault: old captures stay byte for
    /// byte, and the result still matches the expected content plus the new parts.
    func testSwiftWritesKeepRustCapturesUntouched() throws {
        let root = try Fixtures.copy("nested")
        let expected = try Fixtures.expected("nested")
        let before = try Dictionary(uniqueKeysWithValues: noteFiles(in: root).map { ($0.lastPathComponent, try Data(contentsOf: $0)) })

        let vault = try Vault(root: root, key: Fixtures.key())
        let queued = try XCTUnwrap(vault.stream().first { $0.isQueued })
        let converted = try vault.convert(queued.id)
        let parent = try XCTUnwrap(NodeID(expected.roots[0]))
        let child = try vault.addUnder(converted, rawText: "written by Swift")
        try vault.reparent(converted, to: parent)

        for (name, bytes) in before {
            XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("notes/\(name)")), bytes, name)
        }
        let reopened = try Vault(root: root, key: Fixtures.key())
        let forest = try reopened.forest()
        XCTAssertEqual(forest.map(\.id.rawValue), Array(expected.roots))
        let top = try XCTUnwrap(forest.first)
        XCTAssertEqual(top.children.last?.id, converted)
        XCTAssertEqual(top.children.last?.children.map(\.id), [child])
        XCTAssertEqual(try reopened.source(of: child)?.rawText, "written by Swift")
        XCTAssertEqual(reopened.stream().count, expected.stream.count + 1)
    }

    private func snapshot(_ root: URL) throws -> [String: Data] {
        var out: [String: Data] = [:]
        let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey])!
        for case let url as URL in e where (try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile ?? false) {
            out[url.path] = try Data(contentsOf: url)
        }
        return out
    }
}
