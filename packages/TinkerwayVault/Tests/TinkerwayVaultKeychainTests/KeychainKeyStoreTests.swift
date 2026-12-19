#if canImport(Security)
import Foundation
import Security
import XCTest
import TinkerwayVault
@testable import TinkerwayVaultKeychain

final class KeychainKeyStoreTests: XCTestCase {
    private final class MockKeychainBackend: KeychainBackend, @unchecked Sendable {
        var readResult: KeychainReadResult
        var addStatus: OSStatus = errSecSuccess
        var onDuplicateAddResult: KeychainReadResult?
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
            } else if addStatus == errSecDuplicateItem, let next = onDuplicateAddResult {
                readResult = next
            }
            return addStatus
        }
    }

    private func makeTempDir() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("tinkerway-keychain-tests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: url)
        }
        return url
    }

    private static var fixturesRoot: URL {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return url.appendingPathComponent("fixtures/vault-v1", isDirectory: true)
    }

    func testUnlocksExistingFixtureVaultWithStoredKey() throws {
        let keyHex = try String(contentsOf: Self.fixturesRoot.appendingPathComponent("test-key.hex"), encoding: .utf8)
        let dir = makeTempDir()
        try FileManager.default.copyItem(at: Self.fixturesRoot.appendingPathComponent("nested"), to: dir)

        let backend = MockKeychainBackend(readResult: .found(Data(keyHex.utf8)))
        let store = KeychainKeyStore(backend: backend)

        let vault = try Vault.unlock(at: dir, keyStore: store)
        XCTAssertFalse(vault.stream().isEmpty)
        XCTAssertFalse(try vault.forest().isEmpty)
        XCTAssertTrue(backend.addedItems.isEmpty)
    }

    func testCreatesAndReusesKeyForFreshEmptyVault() throws {
        let dir = makeTempDir().appendingPathComponent("vault", isDirectory: true)
        let backend = MockKeychainBackend(readResult: .notFound)
        let store = KeychainKeyStore(backend: backend)

        let vault = try Vault.unlock(at: dir, keyStore: store)
        XCTAssertEqual(backend.addedItems.count, 1)
        XCTAssertEqual(backend.addedItems[0].service, KeychainKeyStore.defaultService)
        XCTAssertEqual(backend.addedItems[0].account, KeychainKeyStore.defaultAccount)
        let storedHex = try XCTUnwrap(String(data: backend.addedItems[0].data, encoding: .utf8))
        XCTAssertEqual(storedHex.count, 64)

        let noteID = try vault.capture("First note on a brand-new vault")

        let reopened = try Vault.unlock(at: dir, keyStore: store)
        XCTAssertEqual(backend.addedItems.count, 1)
        XCTAssertEqual(try reopened.readNote(noteID).rawText, "First note on a brand-new vault")
    }

    func testRefusesToCreateNewKeyOverExistingManifest() throws {
        let dir = makeTempDir()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("TWMANIFEST 1 aes-256-gcm\n".utf8).write(to: dir.appendingPathComponent("manifest"))

        let backend = MockKeychainBackend(readResult: .notFound)
        let store = KeychainKeyStore(backend: backend)

        XCTAssertThrowsError(try Vault.unlock(at: dir, keyStore: store)) { error in
            guard case .keystore = error as? VaultError else {
                return XCTFail("expected VaultError.keystore, got \(error)")
            }
        }
        XCTAssertTrue(backend.addedItems.isEmpty)
    }

    func testRefusesToCreateNewKeyOverExistingTreeOrNoteFiles() throws {
        let backend = MockKeychainBackend(readResult: .notFound)
        let store = KeychainKeyStore(backend: backend)

        let dirWithTree = makeTempDir()
        try FileManager.default.createDirectory(at: dirWithTree, withIntermediateDirectories: true)
        try Data("TW01".utf8).write(to: dirWithTree.appendingPathComponent("tree.tw"))

        XCTAssertThrowsError(try Vault.unlock(at: dirWithTree, keyStore: store)) { error in
            guard case .keystore = error as? VaultError else {
                return XCTFail("expected VaultError.keystore, got \(error)")
            }
        }
        XCTAssertTrue(backend.addedItems.isEmpty)

        let dirWithNote = makeTempDir()
        let notesDir = dirWithNote.appendingPathComponent("notes", isDirectory: true)
        try FileManager.default.createDirectory(at: notesDir, withIntermediateDirectories: true)
        try Data("TW01".utf8).write(to: notesDir.appendingPathComponent("0102030405060708090a0b0c0d0e0f10.tw"))

        XCTAssertThrowsError(try Vault.unlock(at: dirWithNote, keyStore: store)) { error in
            guard case .keystore = error as? VaultError else {
                return XCTFail("expected VaultError.keystore, got \(error)")
            }
        }
        XCTAssertTrue(backend.addedItems.isEmpty)
    }

    func testPropagatesKeychainReadErrorWithoutCreatingKey() throws {
        let dir = makeTempDir()
        let backend = MockKeychainBackend(readResult: .error(errSecAuthFailed))
        let store = KeychainKeyStore(backend: backend)

        XCTAssertThrowsError(try Vault.unlock(at: dir, keyStore: store)) { error in
            guard case .keystore(let message) = error as? VaultError else {
                return XCTFail("expected VaultError.keystore, got \(error)")
            }
            XCTAssertTrue(message.contains("\(errSecAuthFailed)"), message)
        }
        XCTAssertTrue(backend.addedItems.isEmpty)
    }

    func testRejectsCorruptStoredKeyWithoutOverwriting() throws {
        let dir = makeTempDir()
        let backend = MockKeychainBackend(readResult: .found(Data("not-valid-hex".utf8)))
        let store = KeychainKeyStore(backend: backend)

        XCTAssertThrowsError(try Vault.unlock(at: dir, keyStore: store)) { error in
            XCTAssertEqual(error as? VaultError, .crypto(.invalidHex))
        }
        XCTAssertTrue(backend.addedItems.isEmpty)

        let binaryBackend = MockKeychainBackend(readResult: .found(Data([0xFF, 0xFE])))
        let binaryStore = KeychainKeyStore(backend: binaryBackend)
        XCTAssertThrowsError(try Vault.unlock(at: dir, keyStore: binaryStore)) { error in
            guard case .keystore = error as? VaultError else {
                return XCTFail("expected VaultError.keystore, got \(error)")
            }
        }
        XCTAssertTrue(binaryBackend.addedItems.isEmpty)
    }

    func testHandlesConcurrentDuplicateItemCreation() throws {
        let keyHex = try String(contentsOf: Self.fixturesRoot.appendingPathComponent("test-key.hex"), encoding: .utf8)
        let dir = makeTempDir()
        let backend = MockKeychainBackend(readResult: .notFound)
        backend.addStatus = errSecDuplicateItem
        backend.onDuplicateAddResult = .found(Data(keyHex.utf8))
        let store = KeychainKeyStore(backend: backend)

        let vault = try Vault.unlock(at: dir, keyStore: store)
        let noteID = try vault.capture("created after duplicate race")
        XCTAssertEqual(try vault.readNote(noteID).rawText, "created after duplicate race")
    }
}
#endif
