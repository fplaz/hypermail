// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Hypermail",
    platforms: [.macOS(.v15)],
    products: [.executable(name: "Hypermail", targets: ["Hypermail"])],
    targets: [
        .target(name: "HypermailCore"),
        .executableTarget(name: "Hypermail", dependencies: ["HypermailCore"]),
        .testTarget(name: "HypermailCoreTests", dependencies: ["HypermailCore"])
    ],
    swiftLanguageModes: [.v5]
)
