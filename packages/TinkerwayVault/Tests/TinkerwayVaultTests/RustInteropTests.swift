import Foundation
import XCTest
@testable import TinkerwayVault

/// Writes a real vault from Swift and checks that the Rust reference crate
/// (`crates/tinkerway-vault`) opens it and reads back the exact same notes,
/// stream, and tree.
final class RustInteropTests: XCTestCase {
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

    private struct FixedTitleProcessor: NoteProcessor {
        let title: String
        func process(_ note: Note) throws -> ProcessOutput {
            ProcessOutput(title: title)
        }
    }

    private static var repoRootURL: URL {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return url
    }

    private func snapshot(of vault: Vault) throws -> VaultSnapshot {
        let notes = vault.notes().map {
            VaultSnapshot.NoteDTO(id: $0.id.rawValue, capturedAt: $0.capturedAt, rawText: $0.rawText)
        }
        let stream = vault.stream().map { item -> VaultSnapshot.StreamItemDTO in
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
        func convert(_ tn: TreeNode) -> VaultSnapshot.TreeNodeDTO {
            VaultSnapshot.TreeNodeDTO(
                id: tn.id.rawValue,
                title: tn.title,
                parentId: tn.parentID?.rawValue,
                childIds: tn.node.childIDs.map(\.rawValue),
                sourceNoteId: tn.sourceNoteID.rawValue,
                createdAt: tn.node.createdAt,
                children: tn.children.map(convert)
            )
        }
        let tree = try vault.forest().map(convert)
        return VaultSnapshot(notes: notes, stream: stream, tree: tree)
    }

    func testSwiftWrittenVaultIsReadableByRustCrate() throws {
        guard let cargoPath = Self.findCargoExecutable() else {
            if ProcessInfo.processInfo.environment["CI"] != nil {
                XCTFail("cargo must be available on CI for Swift -> Rust interop verification")
            }
            throw XCTSkip("cargo not found on PATH; skipping Swift -> Rust interop check")
        }

        let keyHex = try String(
            contentsOf: Fixtures.root.appendingPathComponent("test-key.hex"),
            encoding: .utf8
        ).trimmingCharacters(in: .whitespacesAndNewlines)
        let key = try VaultKey(hex: keyHex)

        let dir = TempDir.make().appendingPathComponent("swift-to-rust", isDirectory: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: dir.deletingLastPathComponent())
        }

        let vault = try Vault(root: dir, key: key)
        let n1 = try vault.capture("  Launch  checklist  2026/12/9  morning\n\nKeep verbatim.\n")
        let root1 = try vault.convert(n1)
        let child1 = try vault.addUnder(
            root1,
            rawText: "One two three four five six seven eight nine ten"
        )
        _ = try vault.addUnder(
            child1,
            rawText: "Swift grandchild\nbody text",
            using: FixedTitleProcessor(title: "Swift node\nwith newline & café")
        )
        _ = try vault.capture("Still queued from Swift")
        let n2 = try vault.capture("Second Swift root")
        let root2 = try vault.convert(n2)
        try vault.reparent(child1, to: root2)

        let swiftSnapshot = try snapshot(of: vault)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: cargoPath)
        process.currentDirectoryURL = Self.repoRootURL
        process.arguments = [
            "run", "--quiet",
            "-p", "tinkerway-vault",
            "--example", "inspect_vault",
            "--", dir.path, keyHex,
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
