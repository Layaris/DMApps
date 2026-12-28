// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ScreenLingoCore",
    defaultLocalization: "en",
    platforms: [.iOS("27.0"), .macOS("26.0")],
    products: [
        .library(name: "ScreenLingoCore", targets: ["ScreenLingoCore"]),
    ],
    targets: [
        .target(name: "ScreenLingoCore", resources: [.process("Resources")]),
        .testTarget(name: "ScreenLingoCoreTests", dependencies: ["ScreenLingoCore"], resources: [.copy("Fixtures")]),
    ]
)
