import Foundation
import XCTest
@testable import TinkerwayVault

/// Files that must not open.
final class BrokenFileTests: XCTestCase {
    func testChangedByteInANoteFails() throws {
        let vault = try Vault(root: Fixtures.copy("broken/tampered-note"), key: Fixtures.key())
        let stream = vault.stream()
        XCTAssertEqual(stream.count, 2)
        let broken = stream[0]
        assertThrows(.crypto(.decrypt)) { try vault.readNote(broken.id) }
        XCTAssertFalse(broken.isReadable)
        XCTAssertEqual(broken.rawText, "")
        XCTAssertTrue(stream[1].isReadable)
        XCTAssertEqual(stream[1].rawText, "this note is untouched")
    }

    func testChangedByteInTheTreeFailsToOpen() throws {
        let root = try Fixtures.copy("broken/tampered-tree")
        assertThrows(.crypto(.decrypt)) { try Vault(root: root, key: Fixtures.key()) }
    }

    func testWrongKeyFailsToOpen() throws {
        let root = try Fixtures.copy("broken/wrong-key")
        assertThrows(.crypto(.decrypt)) { try Vault(root: root, key: Fixtures.key()) }

        let manifest = try Manifest.parse(Data(contentsOf: root.appendingPathComponent("manifest")))
        let id = try XCTUnwrap(manifest.entries.first?.id)
        let envelope = try Data(contentsOf: root.appendingPathComponent("notes/\(id.rawValue).tw"))
        assertThrows(.crypto(.decrypt)) { try Envelope.open(envelope, key: Fixtures.key()) }

        // The files themselves are fine: the right key opens them.
        let vault = try Vault(root: root, key: Fixtures.wrongKey())
        XCTAssertEqual(try vault.readNote(id).rawText, "sealed with the wrong test key")
    }

    func testTestKeyDoesNotOpenGoodVaultsWithTheOtherKey() throws {
        assertThrows(.crypto(.decrypt)) { try Vault(root: Fixtures.copy("nested"), key: Fixtures.wrongKey()) }
    }

    func testEveryChangedByteIsCaught() throws {
        let key = try Fixtures.key()
        let manifest = try Manifest.parse(Data(contentsOf: Fixtures.root.appendingPathComponent("queued-only/manifest")))
        let id = try XCTUnwrap(manifest.entries.first?.id)
        let original = try Data(contentsOf: Fixtures.root.appendingPathComponent("queued-only/notes/\(id.rawValue).tw"))
        XCTAssertNoThrow(try Envelope.open(original, key: key))
        for index in 0..<original.count {
            var changed = [UInt8](original)
            changed[index] ^= 0x80
            XCTAssertThrowsError(try Envelope.open(Data(changed), key: key), "byte \(index)") { error in
                let expected: CryptoFailure = index < 4 ? .invalidEnvelope : .decrypt
                XCTAssertEqual(error as? VaultError, .crypto(expected), "byte \(index)")
            }
        }
    }

    func testShortOrUnknownEnvelopesFail() throws {
        let key = try Fixtures.key()
        assertThrows(.crypto(.invalidEnvelope)) { try Envelope.open(Data(), key: key) }
        assertThrows(.crypto(.invalidEnvelope)) { try Envelope.open(Data("TW01".utf8) + Data(count: 27), key: key) }
        assertThrows(.crypto(.invalidEnvelope)) { try Envelope.open(Data("TW02".utf8) + Data(count: 40), key: key) }
        assertThrows(.crypto(.decrypt)) { try Envelope.open(Data("TW01".utf8) + Data(count: 28), key: key) }
    }

    func testCorruptTreePlaintextFails() throws {
        let cases: [(String, VaultError)] = [
            ("", .corruptTree("empty tree")),
            ("TWTREE 2\nR\n", .corruptTree("unsupported tree version 2")),
            ("NOTTREE 1\nR\n", .corruptTree("bad magic NOTTREE")),
            ("TWTREE 1\nX\n", .corruptTree("expected R, got X")),
            ("TWTREE 1\nR 0123\n", .invalidNodeID),
            ("TWTREE 1\nR \(String(repeating: "a", count: 32))\n", .corruptTree("root missing node")),
            ("TWTREE 1\nR\nN \(String(repeating: "a", count: 32)) 1 \(String(repeating: "b", count: 32)) - 0\n9\nshort\n",
             .corruptTree("title overruns tree")),
            ("TWTREE 1\nR\nN \(String(repeating: "a", count: 32)) 1 \(String(repeating: "b", count: 32)) - 0\n2\nhi\n",
             .corruptTree("orphan root node")),
            ("TWTREE 1\nR \(String(repeating: "a", count: 32))\nN \(String(repeating: "a", count: 32)) 1 not-a-note-id - 0\n2\nhi\n",
             .invalidNoteID),
        ]
        for (text, error) in cases {
            assertThrows(error) { try NodeTree.parse(Data(text.utf8)) }
        }
    }

    func testCorruptManifestFails() throws {
        assertThrows(.corruptManifest("empty manifest")) { try Manifest.parse(Data("\n\n".utf8)) }
        assertThrows(.corruptManifest("bad magic NOPE")) { try Manifest.parse(Data("NOPE 1 aes-256-gcm\n".utf8)) }
        assertThrows(.corruptManifest("unsupported aead chacha")) { try Manifest.parse(Data("TWMANIFEST 1 chacha\n".utf8)) }
        assertThrows(.invalidNoteID) { try Manifest.parse(Data("TWMANIFEST 1 aes-256-gcm\nnot-an-id 1\n".utf8)) }
        // Lenient parts, as in Rust: blank lines, any version, missing timestamp.
        let m = try Manifest.parse(Data("\nTWMANIFEST 7 aes-256-gcm extra\n\n\(String(repeating: "A", count: 32))\n".utf8))
        XCTAssertEqual(m.version, 7)
        XCTAssertEqual(m.entries.map(\.id.rawValue), [String(repeating: "a", count: 32)])
        XCTAssertEqual(m.entries.map(\.capturedAt), [0])
    }
}
