import Foundation
import XCTest
import TinkerwayVaultKeychain

final class VaultLocationTests: XCTestCase {
    func testDefaultRootIsTodaysPath() {
        let path = VaultLocation.defaultRoot.path
        XCTAssertTrue(path.hasSuffix("/ai.tinkerway.app/vault"), path)
        #if os(macOS)
        XCTAssertTrue(path.contains("/Library/"), path)
        XCTAssertTrue(path.contains("Application Support"), path)
        #endif
    }

    #if canImport(Security)
    func testKeychainItemNamesMatchTheRustCrate() {
        // Not touching the real Keychain in CI; just the item's identity.
        XCTAssertEqual(KeychainKeyStore.defaultService, "ai.tinkerway.app")
        XCTAssertEqual(KeychainKeyStore.defaultAccount, "vault-master-key")
    }
    #endif
}
