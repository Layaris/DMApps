// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ScreenLingoKit",
    platforms: [.iOS("27.0")],
    products: [
        .library(name: "ScreenLingoKit", targets: ["ScreenLingoKit"]),
    ],
    dependencies: [
        .package(path: "../ScreenLingoCore"),
    ],
    targets: [
        .target(name: "ScreenLingoKit", dependencies: ["ScreenLingoCore"]),
    ]
)
