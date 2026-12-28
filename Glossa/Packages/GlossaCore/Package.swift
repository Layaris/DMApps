// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "GlossaCore",
    defaultLocalization: "en",
    platforms: [.iOS("27.0"), .macOS("26.0")],
    products: [
        .library(name: "GlossaCore", targets: ["GlossaCore"]),
    ],
    targets: [
        .target(name: "GlossaCore", resources: [.process("Resources")]),
        .testTarget(name: "GlossaCoreTests", dependencies: ["GlossaCore"], resources: [.copy("Fixtures")]),
    ]
)
