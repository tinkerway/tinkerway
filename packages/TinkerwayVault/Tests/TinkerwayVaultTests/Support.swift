import Foundation
import XCTest
@testable import TinkerwayVault

/// Repo-root `fixtures/vault-v1/`, made by the Rust crate
/// (`crates/tinkerway-vault/examples/make_fixtures.rs`). Test keys only.
enum Fixtures {
    static let root: URL = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() } // file, target, Tests, package, packages
        return url.appendingPathComponent("fixtures/vault-v1", isDirectory: true)
    }()

    static let goodVaults = ["nested", "queued-only", "empty-tree", "legacy-payload"]

    static func key() throws -> VaultKey {
        try VaultKey(hex: String(contentsOf: root.appendingPathComponent("test-key.hex"), encoding: .utf8))
    }

    static func wrongKey() throws -> VaultKey {
        try VaultKey(hex: String(contentsOf: root.appendingPathComponent("wrong-test-key.hex"), encoding: .utf8))
    }

    /// A private copy, so opening (which may create `notes/`) never touches the repo.
    static func copy(_ name: String) throws -> URL {
        let dest = TempDir.make().appendingPathComponent("vault", isDirectory: true)
        try FileManager.default.copyItem(at: root.appendingPathComponent(name, isDirectory: true), to: dest)
        return dest
    }

    static func expected(_ name: String) throws -> Expected {
        let data = try Data(contentsOf: root.appendingPathComponent(name).appendingPathComponent("expected.json"))
        return try JSONDecoder().decode(Expected.self, from: data)
    }
}

struct Expected: Decodable {
    struct Item: Decodable {
        let id: String
        let capturedAt: UInt64
        let rawText: String
        let nodeId: String?
        let title: String?
    }

    struct ExpectedNode: Decodable {
        let id: String
        let title: String
        let parentId: String?
        let childIds: [String]
        let sourceNoteId: String
        let createdAt: UInt64
    }

    let formatVersion: Int
    let stream: [Item]
    let roots: [String]
    let nodes: [ExpectedNode]
}

enum TempDir {
    static func make() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("tinkerway-vault-tests-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

func flatten(_ forest: [TreeNode]) -> [TreeNode] {
    forest.flatMap { [$0] + flatten($0.children) }
}

func noteFiles(in root: URL) throws -> [URL] {
    try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("notes"),
                                                includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "tw" }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
}

func assertThrows<T>(_ expected: VaultError, file: StaticString = #filePath, line: UInt = #line,
                     _ body: () throws -> T) {
    XCTAssertThrowsError(try body(), file: file, line: line) { error in
        XCTAssertEqual(error as? VaultError, expected, file: file, line: line)
    }
}
