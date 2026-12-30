// swift-tools-version: 6.0
import PackageDescription

var dependencies: [Package.Dependency] = [
    .package(url: "https://github.com/apple/swift-asn1.git", exact: "1.6.0"),
]
var cryptoDependencies: [Target.Dependency] = []
var toolDependencies: [Target.Dependency] = []

#if os(Linux)
// Apple platforms use CryptoKit and Security. Linux is only used to run the tests.
dependencies.append(.package(url: "https://github.com/apple/swift-crypto.git", from: "3.0.0"))
cryptoDependencies.append(.product(name: "Crypto", package: "swift-crypto"))
toolDependencies.append(.product(name: "_CryptoExtras", package: "swift-crypto"))
#endif

let package = Package(
    name: "PinionKit",
    platforms: [.iOS("27.0"), .macOS(.v15)],
    products: [
        .library(name: "PinionKit", targets: ["PinionArchive", "PinionSigner", "PinionInstall", "PinionSources", "PinionBackup"]),
        .executable(name: "pinion", targets: ["pinion"]),
    ],
    dependencies: dependencies,
    targets: [
        .systemLibrary(name: "CZlib"),
        .systemLibrary(name: "CBzip2"),
        .target(name: "CZstd", exclude: ["LICENSE"]),
        .target(name: "PinionArchive", dependencies: ["CZlib", "CBzip2", "CZstd"] + cryptoDependencies),
        .target(
            name: "PinionSigner",
            dependencies: ["PinionArchive", .product(name: "SwiftASN1", package: "swift-asn1")] + cryptoDependencies
        ),
        .target(
            name: "PinionInstall",
            dependencies: ["PinionArchive", "PinionSigner", .product(name: "SwiftASN1", package: "swift-asn1")] + cryptoDependencies
        ),
        .target(name: "PinionSources"),
        .target(name: "PinionBackup", dependencies: cryptoDependencies + toolDependencies),
        .executableTarget(
            name: "pinion",
            dependencies: ["PinionArchive", "PinionSigner", "PinionInstall"] + toolDependencies
        ),
        .testTarget(
            name: "PinionTests",
            dependencies: ["PinionArchive", "PinionSigner", "PinionInstall", "PinionSources", "PinionBackup"] + cryptoDependencies + toolDependencies
        ),
    ]
)
