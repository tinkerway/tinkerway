import CryptoKit
import Foundation
import XCTest
@testable import TinkerwayVault

final class KeyTests: XCTestCase {
    func testHexRoundTripAndValidation() throws {
        let key = VaultKey.generate()
        let hex = key.hexForKeychain
        XCTAssertEqual(hex.count, 64)
        XCTAssertEqual(hex, hex.lowercased())
        XCTAssertEqual(try VaultKey(hex: "  \(hex.uppercased())\n").hexForKeychain, hex)
        assertThrows(.crypto(.invalidKeyLength)) { try VaultKey(hex: "00ff") }
        assertThrows(.crypto(.invalidHex)) { try VaultKey(hex: "abc") }
        assertThrows(.crypto(.invalidHex)) { try VaultKey(hex: String(repeating: "zz", count: 32)) }
    }

    func testTestKeyIsTheDocumentedBytes() throws {
        XCTAssertEqual(try Fixtures.key().hexForKeychain,
                       Hex.encode(UInt8(0)...UInt8(31)))
    }

    func testKeyIsNeverPrinted() throws {
        let key = try Fixtures.key()
        let hex = key.hexForKeychain
        let vault = try Vault(root: Fixtures.copy("nested"), key: key)
        var dumped = ""
        dump(key, to: &dumped)
        dump(vault, to: &dumped)
        let texts = [
            String(describing: key), String(reflecting: key), "\(key)",
            String(describing: vault), String(reflecting: vault), dumped,
        ]
        for text in texts {
            XCTAssertFalse(text.lowercased().contains(hex), text)
            XCTAssertFalse(text.contains("0x00, 0x01"), text)
        }
    }

    func testSealUsesFreshNonces() throws {
        let key = VaultKey.generate()
        let a = try Envelope.seal(Data("same".utf8), key: key)
        let b = try Envelope.seal(Data("same".utf8), key: key)
        XCTAssertNotEqual(a, b)
        XCTAssertNotEqual(a[4..<16], b[4..<16])
        XCTAssertEqual(try Envelope.open(a, key: key), Data("same".utf8))
    }

    /// Our envelope is exactly "TW01" + CryptoKit's combined nonce|ciphertext|tag.
    func testEnvelopeIsTW01PlusNonceCiphertextTag() throws {
        let key = try Fixtures.key()
        let plaintext = Data("layout".utf8)
        let envelope = try Envelope.seal(plaintext, key: key)
        XCTAssertEqual(envelope.count, 4 + 12 + plaintext.count + 16)
        let nonce = try AES.GCM.Nonce(data: envelope[4..<16])
        let box = try AES.GCM.SealedBox(nonce: nonce,
                                        ciphertext: envelope[16..<(16 + plaintext.count)],
                                        tag: envelope[(16 + plaintext.count)...])
        XCTAssertEqual(try AES.GCM.open(box, using: SymmetricKey(data: Array(UInt8(0)...UInt8(31)))), plaintext)
    }
}
