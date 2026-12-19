// swift-tools-version: 5.9
//
// TinkerwayMac: native SwiftUI macOS 14+ app over TinkerwayVault.
// Apple frameworks only (SwiftUI, AppKit, Carbon). No third-party packages.

import PackageDescription

let package = Package(
    name: "TinkerwayMac",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(path: "../../packages/TinkerwayVault"),
    ],
    targets: [
        .target(
            name: "TinkerwayMacCore",
            dependencies: [
                .product(name: "TinkerwayVault", package: "TinkerwayVault"),
                .product(name: "TinkerwayVaultKeychain", package: "TinkerwayVault"),
            ]
        ),
        .executableTarget(
            name: "TinkerwayMac",
            dependencies: [
                "TinkerwayMacCore",
                .product(name: "TinkerwayVault", package: "TinkerwayVault"),
                .product(name: "TinkerwayVaultKeychain", package: "TinkerwayVault"),
            ]
        ),
        .testTarget(
            name: "TinkerwayMacCoreTests",
            dependencies: [
                "TinkerwayMacCore",
                .product(name: "TinkerwayVault", package: "TinkerwayVault"),
            ]
        ),
    ]
)
