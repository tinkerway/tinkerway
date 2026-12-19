// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "TinkerwayVault",
    platforms: [
        .macOS(.v13),
        .iOS(.v16),
    ],
    products: [
        .library(
            name: "TinkerwayVault",
            targets: ["TinkerwayVault"]
        ),
        .library(
            name: "TinkerwayVaultApple",
            targets: ["TinkerwayVaultApple"]
        ),
    ],
    targets: [
        .target(
            name: "TinkerwayVault"
        ),
        .target(
            name: "TinkerwayVaultApple",
            dependencies: ["TinkerwayVault"]
        ),
        .testTarget(
            name: "TinkerwayVaultTests",
            dependencies: ["TinkerwayVault"]
        ),
        .testTarget(
            name: "TinkerwayVaultAppleTests",
            dependencies: ["TinkerwayVault", "TinkerwayVaultApple"]
        ),
    ]
)
