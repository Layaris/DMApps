// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "GlossaKit",
    platforms: [.iOS("27.0")],
    products: [
        .library(name: "GlossaKit", targets: ["GlossaKit"]),
    ],
    dependencies: [
        .package(path: "../GlossaCore"),
    ],
    targets: [
        .target(name: "GlossaKit", dependencies: ["GlossaCore"]),
    ]
)
