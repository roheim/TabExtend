// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "TabExtendKit",
    // macOS only so that `swift test` runs without a simulator.
    platforms: [.iOS(.v26), .macOS(.v15)],
    products: [.library(name: "TabExtendKit", targets: ["TabExtendKit"])],
    targets: [
        .target(name: "TabExtendKit"),
        .testTarget(name: "TabExtendKitTests", dependencies: ["TabExtendKit"]),
    ],
    swiftLanguageModes: [.v5]
)
