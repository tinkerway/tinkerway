// swift-tools-version: 5.9
//
// TinkerwayVault: the encrypted vault core (format v1), with no UI code.
// Apple frameworks only. Adding any third-party package needs an explicit yes
// (see docs/data-and-privacy.md).

import PackageDescription

let package = Package(
    name: "TinkerwayVault",
    platforms: [.macOS(.v13)],
    products: [
        // Format, crypto, notes, tree, stream, convert. Foundation + CryptoKit only.
        .library(name: "TinkerwayVault", targets: ["TinkerwayVault"]),
        // Thin layer: Keychain key and the default vault folder.
        .library(name: "TinkerwayVaultKeychain", targets: ["TinkerwayVaultKeychain"]),
    ],
    targets: [
        .target(name: "TinkerwayVault"),
        .target(name: "TinkerwayVaultKeychain", dependencies: ["TinkerwayVault"]),
        .testTarget(name: "TinkerwayVaultTests", dependencies: ["TinkerwayVault"]),
        .testTarget(name: "TinkerwayVaultKeychainTests", dependencies: ["TinkerwayVault", "TinkerwayVaultKeychain"]),
    ]
)
