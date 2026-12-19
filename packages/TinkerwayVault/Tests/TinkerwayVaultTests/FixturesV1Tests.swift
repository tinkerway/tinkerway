import CryptoKit
import Foundation
import XCTest
@testable import TinkerwayVault

final class FixturesV1Tests: XCTestCase {
    private struct VectorsFile: Decodable {
        struct FixedEnvelope: Decodable {
            let nonceHex: String
            let plaintextUtf8: String
            let expectedEnvelopeHex: String
        }
        struct FixedNoteNte1: Decodable {
            let id: String
            let capturedAt: UInt64
            let rawText: String
            let expectedPlaintextHex: String
        }
        struct FixedTreeV1: Decodable {
            let expectedPlaintextUtf8: String
            let expectedPlaintextHex: String
        }
        struct VaultRef: Decodable {
            let path: String
            let sampleNoteFile: String?
            let legacyNoteId: String?
            let newlineNodeId: String?
            let queuedNoteId: String?
            let snapshot: VaultSnapshot
        }
        struct BrokenPaths: Decodable {
            let tamperedByte: String
            let tamperedTag: String
            let badMagic: String
            let truncated: String
            let mismatchedNoteId: String
            let mismatchedExpectedId: String
            let badManifestVault: String
            let badTreeVersionVault: String
            let corruptTreeVault: String
        }

        let testKeyHex: String
        let wrongKeyHex: String
        let fixedEnvelope: FixedEnvelope
        let fixedNoteNte1: FixedNoteNte1
        let fixedTreeV1: FixedTreeV1
        let populatedVault: VaultRef
        let emptyTreeVault: VaultRef
        let broken: BrokenPaths
    }

    private struct VaultSnapshot: Decodable, Equatable {
        struct NoteDTO: Decodable, Equatable {
            let id: String
            let capturedAt: UInt64
            let rawText: String
        }
        struct StreamItemDTO: Decodable, Equatable {
            let id: String
            let capturedAt: UInt64
            let rawText: String
            let status: String
            let nodeId: String?
            let title: String?
        }
        struct TreeNodeDTO: Decodable, Equatable {
            let id: String
            let title: String
            let parentId: String?
            let childIds: [String]
            let sourceNoteId: String
            let createdAt: UInt64
            let children: [TreeNodeDTO]
        }

        let notes: [NoteDTO]
        let stream: [StreamItemDTO]
        let tree: [TreeNodeDTO]
    }

    private static var repoRootURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // TinkerwayVaultTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // TinkerwayVault
            .deletingLastPathComponent() // packages
            .deletingLastPathComponent() // repo root
    }

    private static var fixturesRootURL: URL {
        repoRootURL.appendingPathComponent("fixtures/vault-v1", isDirectory: true)
    }

    private func loadVectors() throws -> VectorsFile {
        let data = try Data(contentsOf: Self.fixturesRootURL.appendingPathComponent("vectors.json"))
        return try JSONDecoder().decode(VectorsFile.self, from: data)
    }

    private func copyFixtureToTemp(_ relativePath: String) throws -> URL {
        let source = Self.fixturesRootURL.appendingPathComponent(relativePath, isDirectory: true)
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("tinkerway-swift-fixture-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.copyItem(at: source, to: dest)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: dest)
        }
        return dest
    }

    private func snapshot(of vault: Vault) throws -> VaultSnapshot {
        let notes = try vault.listNotes().map {
            VaultSnapshot.NoteDTO(id: $0.id.rawValue, capturedAt: $0.capturedAt, rawText: $0.rawText)
        }
        let stream = try vault.listStream().map { item -> VaultSnapshot.StreamItemDTO in
            switch item.status {
            case .queued:
                return VaultSnapshot.StreamItemDTO(
                    id: item.id.rawValue,
                    capturedAt: item.capturedAt,
                    rawText: item.rawText,
                    status: "queued",
                    nodeId: nil,
                    title: nil
                )
            case .organized(let nodeID, let title):
                return VaultSnapshot.StreamItemDTO(
                    id: item.id.rawValue,
                    capturedAt: item.capturedAt,
                    rawText: item.rawText,
                    status: "organized",
                    nodeId: nodeID.rawValue,
                    title: title
                )
            }
        }
        func convert(_ node: TreeNode) -> VaultSnapshot.TreeNodeDTO {
            VaultSnapshot.TreeNodeDTO(
                id: node.id.rawValue,
                title: node.title,
                parentId: node.parentID?.rawValue,
                childIds: node.childIDs.map(\.rawValue),
                sourceNoteId: node.sourceNoteID.rawValue,
                createdAt: node.createdAt,
                children: node.children.map(convert)
            )
        }
        let tree = try vault.listTree().map(convert)
        return VaultSnapshot(notes: notes, stream: stream, tree: tree)
    }

    func testFixedEnvelopeByteForByte() throws {
        let vectors = try loadVectors()
        let key = try VaultKey(hex: vectors.testKeyHex)
        let nonceData = try HexCodec.decode(vectors.fixedEnvelope.nonceHex)
        let nonce = try AES.GCM.Nonce(data: nonceData)
        let plaintext = Data(vectors.fixedEnvelope.plaintextUtf8.utf8)

        let sealed = try Envelope.seal(plaintext: plaintext, key: key, nonce: nonce)
        XCTAssertEqual(HexCodec.encode(sealed), vectors.fixedEnvelope.expectedEnvelopeHex)

        let opened = try Envelope.open(envelope: sealed, key: key)
        XCTAssertEqual(opened, plaintext)
    }

    func testFixedNoteNte1ByteForByte() throws {
        let vectors = try loadVectors()
        let id = try NoteID(parsing: vectors.fixedNoteNte1.id)
        let note = Note(
            id: id,
            rawText: vectors.fixedNoteNte1.rawText,
            capturedAt: vectors.fixedNoteNte1.capturedAt
        )
        let encoded = NoteCodec.encode(note)
        XCTAssertEqual(HexCodec.encode(encoded), vectors.fixedNoteNte1.expectedPlaintextHex)

        let decoded = try NoteCodec.decode(expectedID: id, manifestCapturedAt: 0, data: encoded)
        XCTAssertEqual(decoded, note)
    }

    func testFixedTreeV1ByteForByte() throws {
        let vectors = try loadVectors()
        let parentID = try NodeID(parsing: "11111111111111111111111111111111")
        let childID = try NodeID(parsing: "22222222222222222222222222222222")
        let parentSource = try NoteID(parsing: "0102030405060708090a0b0c0d0e0f10")
        let childSource = try NoteID(parsing: "1112131415161718191a1b1c1d1e1f20")

        var tree = NodeTree.empty()
        try tree.insert(Node(
            id: parentID,
            title: "Parent",
            parentID: nil,
            childIDs: [],
            sourceNoteID: parentSource,
            createdAt: 10
        ))
        try tree.insert(Node(
            id: childID,
            title: "Child\nwith newline…",
            parentID: parentID,
            childIDs: [],
            sourceNoteID: childSource,
            createdAt: 11
        ))

        let rendered = TreeCodec.render(tree)
        XCTAssertEqual(HexCodec.encode(rendered), vectors.fixedTreeV1.expectedPlaintextHex)
        XCTAssertEqual(String(data: rendered, encoding: .utf8), vectors.fixedTreeV1.expectedPlaintextUtf8)

        let parsed = try TreeCodec.parse(rendered)
        XCTAssertEqual(parsed, tree)
    }

    func testReadsPopulatedVaultFixture() throws {
        let vectors = try loadVectors()
        let key = try VaultKey(hex: vectors.testKeyHex)
        let dir = try copyFixtureToTemp(vectors.populatedVault.path)

        let vault = try Vault.open(at: dir, key: key)
        XCTAssertEqual(try snapshot(of: vault), vectors.populatedVault.snapshot)

        if let legacyIDString = vectors.populatedVault.legacyNoteId {
            let legacyID = try NoteID(parsing: legacyIDString)
            let legacy = try vault.readNote(id: legacyID)
            XCTAssertEqual(legacy.rawText, "Legacy title\n\nOriginal Demo v1 body.")
            XCTAssertEqual(legacy.capturedAt, 1_700_000_001)
        }

        if let newlineNodeIDString = vectors.populatedVault.newlineNodeId {
            let newlineNodeID = try NodeID(parsing: newlineNodeIDString)
            let node = try vault.getNode(id: newlineNodeID)
            XCTAssertEqual(node.title, "Nested item\nwith newline & café")
            let source = try vault.getSource(nodeID: newlineNodeID)
            XCTAssertEqual(source.rawText, "Nested item\nwith newline & café\nDetails here.")
        }

        if let queuedIDString = vectors.populatedVault.queuedNoteId {
            let queuedID = try NoteID(parsing: queuedIDString)
            let streamItem = try XCTUnwrap(try vault.listStream().first(where: { $0.id == queuedID }))
            XCTAssertTrue(streamItem.isQueued)
        }
    }

    func testReadsEmptyTreeVaultFixture() throws {
        let vectors = try loadVectors()
        let key = try VaultKey(hex: vectors.testKeyHex)
        let dir = try copyFixtureToTemp(vectors.emptyTreeVault.path)

        let vault = try Vault.open(at: dir, key: key)
        XCTAssertEqual(try snapshot(of: vault), vectors.emptyTreeVault.snapshot)
        XCTAssertTrue(try vault.listTree().isEmpty)
    }

    func testRejectsBrokenFilesAndWrongKey() throws {
        let vectors = try loadVectors()
        let key = try VaultKey(hex: vectors.testKeyHex)
        let wrongKey = try VaultKey(hex: vectors.wrongKeyHex)

        let tamperedByte = try Data(contentsOf: Self.fixturesRootURL.appendingPathComponent(vectors.broken.tamperedByte))
        XCTAssertThrowsError(try Envelope.open(envelope: tamperedByte, key: key)) { error in
            XCTAssertEqual(error as? CryptoError, .decryptFailed)
        }

        let tamperedTag = try Data(contentsOf: Self.fixturesRootURL.appendingPathComponent(vectors.broken.tamperedTag))
        XCTAssertThrowsError(try Envelope.open(envelope: tamperedTag, key: key)) { error in
            XCTAssertEqual(error as? CryptoError, .decryptFailed)
        }

        let badMagic = try Data(contentsOf: Self.fixturesRootURL.appendingPathComponent(vectors.broken.badMagic))
        XCTAssertThrowsError(try Envelope.open(envelope: badMagic, key: key)) { error in
            XCTAssertEqual(error as? CryptoError, .invalidEnvelope)
        }

        let truncated = try Data(contentsOf: Self.fixturesRootURL.appendingPathComponent(vectors.broken.truncated))
        XCTAssertThrowsError(try Envelope.open(envelope: truncated, key: key)) { error in
            XCTAssertEqual(error as? CryptoError, .invalidEnvelope)
        }

        let mismatchedEnvelope = try Data(contentsOf: Self.fixturesRootURL.appendingPathComponent(vectors.broken.mismatchedNoteId))
        let mismatchedPlaintext = try Envelope.open(envelope: mismatchedEnvelope, key: key)
        let expectedID = try NoteID(parsing: vectors.broken.mismatchedExpectedId)
        XCTAssertThrowsError(try NoteCodec.decode(expectedID: expectedID, manifestCapturedAt: 0, data: mismatchedPlaintext)) { error in
            XCTAssertEqual(error as? VaultError, .crypto(.invalidEnvelope))
        }

        // Wrong key fails when opening populated vault (tree.tw cannot decrypt).
        let popDir = try copyFixtureToTemp(vectors.populatedVault.path)
        XCTAssertThrowsError(try Vault.open(at: popDir, key: wrongKey)) { error in
            XCTAssertEqual(error as? VaultError, .crypto(.decryptFailed))
        }

        // Wrong key fails when reading individual note in empty-tree vault.
        let emptyDir = try copyFixtureToTemp(vectors.emptyTreeVault.path)
        let wrongEmptyVault = try Vault.open(at: emptyDir, key: wrongKey)
        let firstNoteID = try XCTUnwrap(try wrongEmptyVault.listNotes().first?.id)
        XCTAssertThrowsError(try wrongEmptyVault.readNote(id: firstNoteID)) { error in
            XCTAssertEqual(error as? VaultError, .crypto(.decryptFailed))
        }

        // Broken vaults fail on open.
        let badManifestDir = try copyFixtureToTemp(vectors.broken.badManifestVault)
        XCTAssertThrowsError(try Vault.open(at: badManifestDir, key: key)) { error in
            guard case .corruptManifest = error as? VaultError else {
                return XCTFail("expected corruptManifest, got \(error)")
            }
        }

        let badTreeVerDir = try copyFixtureToTemp(vectors.broken.badTreeVersionVault)
        XCTAssertThrowsError(try Vault.open(at: badTreeVerDir, key: key)) { error in
            guard case .corruptTree = error as? VaultError else {
                return XCTFail("expected corruptTree, got \(error)")
            }
        }

        let corruptTreeDir = try copyFixtureToTemp(vectors.broken.corruptTreeVault)
        XCTAssertThrowsError(try Vault.open(at: corruptTreeDir, key: key)) { error in
            guard case .corruptTree = error as? VaultError else {
                return XCTFail("expected corruptTree, got \(error)")
            }
        }
    }

    func testSwiftWrittenVaultIsReadableByRustCrate() throws {
        guard let cargoPath = Self.findCargoExecutable() else {
            if ProcessInfo.processInfo.environment["CI"] != nil {
                XCTFail("cargo must be available on CI for Swift -> Rust interop verification")
            }
            throw XCTSkip("cargo not found on PATH; skipping Swift -> Rust interop check")
        }

        let vectors = try loadVectors()
        let key = try VaultKey(hex: vectors.testKeyHex)
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tinkerway-swift-to-rust-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: dir)
        }

        struct NewlineTitleProcessor: NoteProcessor {
            func process(_ note: Note) throws -> ProcessOutput {
                ProcessOutput(title: "Swift node\nwith newline & café")
            }
        }

        let vault = try Vault.open(at: dir, key: key)
        let n1 = try vault.captureNote("  Launch  checklist  2026/12/9  morning\n\nKeep verbatim.\n")
        let root1 = try vault.processNote(id: n1)
        let child1 = try vault.addSubnode(
            parentID: root1,
            rawText: "One two three four five six seven eight nine ten"
        )
        _ = try vault.addSubnode(
            parentID: child1,
            rawText: "Swift grandchild\nbody text",
            processor: NewlineTitleProcessor()
        )
        _ = try vault.captureNote("Still queued from Swift")
        let n2 = try vault.captureNote("Second Swift root")
        let root2 = try vault.processNote(id: n2)
        try vault.reparentNode(id: child1, newParentID: root2)

        let swiftSnapshot = try snapshot(of: vault)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: cargoPath)
        process.currentDirectoryURL = Self.repoRootURL
        process.arguments = [
            "run", "--quiet",
            "-p", "tinkerway-vault",
            "--example", "inspect_vault",
            "--", dir.path, vectors.testKeyHex,
        ]
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()

        let outData = stdout.fileHandleForReading.readDataToEndOfFile()
        let errData = stderr.fileHandleForReading.readDataToEndOfFile()
        XCTAssertEqual(
            process.terminationStatus,
            0,
            "Rust inspect_vault failed: \(String(decoding: errData, as: UTF8.self))"
        )

        let rustSnapshot = try JSONDecoder().decode(VaultSnapshot.self, from: outData)
        XCTAssertEqual(rustSnapshot, swiftSnapshot)
    }

    private static func findCargoExecutable() -> String? {
        let envPath = ProcessInfo.processInfo.environment["PATH"] ?? ""
        var candidates = envPath.split(separator: ":").map { "\($0)/cargo" }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        candidates.append(contentsOf: [
            "\(home)/.cargo/bin/cargo",
            "\(home)/.local/share/mise/shims/cargo",
            "/opt/mise/shims/cargo",
            "/opt/homebrew/bin/cargo",
            "/usr/local/bin/cargo",
        ])
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}
