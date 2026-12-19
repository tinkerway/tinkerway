import Foundation
import Security
import XCTest
import TinkerwayVault
@testable import TinkerwayVaultApple

final class AppleVaultTests: XCTestCase {
    private final class MockKeychainBackend: KeychainBackend, @unchecked Sendable {
        var readResult: KeychainReadResult
        var addStatus: OSStatus = errSecSuccess
        private(set) var addedItems: [(service: String, account: String, data: Data)] = []

        init(readResult: KeychainReadResult) {
            self.readResult = readResult
        }

        func readPassword(service: String, account: String) -> KeychainReadResult {
            readResult
        }

        func addPassword(service: String, account: String, data: Data) -> OSStatus {
            addedItems.append((service, account, data))
            if addStatus == errSecSuccess {
                readResult = .found(data)
            }
            return addStatus
        }
    }

    private func makeTempDir() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("tinkerway-apple-vault-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: url)
        }
        return url
    }

    func testDefaultVaultPathAndKeychainConstantsMatchReferenceApp() throws {
        let vaultURL = try VaultPaths.defaultVaultDirectory()
        XCTAssertTrue(vaultURL.path.hasSuffix("Application Support/ai.tinkerway.app/vault"))
        XCTAssertEqual(KeychainConstants.service, "ai.tinkerway.app")
        XCTAssertEqual(KeychainConstants.account, "vault-master-key")
    }

    func testOpensExistingPopulatedFixtureViaKeychain() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let fixture = repoRoot.appendingPathComponent("fixtures/vault-v1/populated-vault", isDirectory: true)
        let dir = makeTempDir()
        try FileManager.default.copyItem(at: fixture, to: dir)

        let testKeyHex = "000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f"
        let backend = MockKeychainBackend(readResult: .found(Data(testKeyHex.utf8)))
        let keyStore = KeychainKeyStore(backend: backend)

        let vault = try AppleVault.open(at: dir, keyStore: keyStore)
        XCTAssertEqual(try vault.listNotes().count, 6)
        XCTAssertEqual(try vault.listTree().count, 2)
        XCTAssertTrue(backend.addedItems.isEmpty)
    }

    func testCreatesAndReusesKeyForFreshEmptyVault() throws {
        let dir = makeTempDir()
        let backend = MockKeychainBackend(readResult: .notFound)
        let keyStore = KeychainKeyStore(backend: backend)

        let vault = try AppleVault.open(at: dir, keyStore: keyStore)
        XCTAssertEqual(backend.addedItems.count, 1)
        XCTAssertEqual(backend.addedItems[0].service, KeychainConstants.service)
        XCTAssertEqual(backend.addedItems[0].account, KeychainConstants.account)
        let storedHex = try XCTUnwrap(String(data: backend.addedItems[0].data, encoding: .utf8))
        XCTAssertEqual(storedHex.count, 64)

        let noteID = try vault.captureNote("First thought on fresh install")

        let reopened = try AppleVault.open(at: dir, keyStore: keyStore)
        XCTAssertEqual(backend.addedItems.count, 1)
        XCTAssertEqual(try reopened.readNote(id: noteID).rawText, "First thought on fresh install")
    }

    func testRefusesToGenerateKeyOverExistingManifest() throws {
        let dir = makeTempDir()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("TWMANIFEST 1 aes-256-gcm\n".utf8).write(to: dir.appendingPathComponent("manifest"))

        let backend = MockKeychainBackend(readResult: .notFound)
        let keyStore = KeychainKeyStore(backend: backend)

        XCTAssertThrowsError(try AppleVault.open(at: dir, keyStore: keyStore)) { error in
            XCTAssertEqual(error as? KeystoreError, .missingKeyForExistingVault(dir))
        }
        XCTAssertTrue(backend.addedItems.isEmpty)
    }

    func testRefusesToGenerateKeyOverExistingNotesOrTree() throws {
        let dirWithNote = makeTempDir()
        let notesDir = dirWithNote.appendingPathComponent("notes", isDirectory: true)
        try FileManager.default.createDirectory(at: notesDir, withIntermediateDirectories: true)
        try Data("TW01".utf8).write(to: notesDir.appendingPathComponent("0102030405060708090a0b0c0d0e0f10.tw"))

        let backend = MockKeychainBackend(readResult: .notFound)
        let keyStore = KeychainKeyStore(backend: backend)
        XCTAssertThrowsError(try AppleVault.open(at: dirWithNote, keyStore: keyStore)) { error in
            XCTAssertEqual(error as? KeystoreError, .missingKeyForExistingVault(dirWithNote))
        }
        XCTAssertTrue(backend.addedItems.isEmpty)

        let dirWithTree = makeTempDir()
        try FileManager.default.createDirectory(at: dirWithTree, withIntermediateDirectories: true)
        try Data("TW01".utf8).write(to: dirWithTree.appendingPathComponent("tree.tw"))

        XCTAssertThrowsError(try AppleVault.open(at: dirWithTree, keyStore: keyStore)) { error in
            XCTAssertEqual(error as? KeystoreError, .missingKeyForExistingVault(dirWithTree))
        }
        XCTAssertTrue(backend.addedItems.isEmpty)
    }

    func testPropagatesKeychainReadErrorWithoutOverwriting() throws {
        let dir = makeTempDir()
        let backend = MockKeychainBackend(readResult: .error(errSecAuthFailed))
        let keyStore = KeychainKeyStore(backend: backend)

        XCTAssertThrowsError(try AppleVault.open(at: dir, keyStore: keyStore)) { error in
            XCTAssertEqual(error as? KeystoreError, .keychainReadFailed(errSecAuthFailed))
        }
        XCTAssertTrue(backend.addedItems.isEmpty)
    }

    func testRejectsCorruptStoredKeyWithoutOverwriting() throws {
        let dir = makeTempDir()
        let backend = MockKeychainBackend(readResult: .found(Data("not-hex".utf8)))
        let keyStore = KeychainKeyStore(backend: backend)

        XCTAssertThrowsError(try AppleVault.open(at: dir, keyStore: keyStore)) { error in
            XCTAssertEqual(error as? KeystoreError, .invalidStoredKey)
        }
        XCTAssertTrue(backend.addedItems.isEmpty)
    }
}
