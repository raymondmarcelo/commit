// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Commit",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Commit", targets: ["Commit"])],
    targets: [
        .executableTarget(name: "Commit"),
        .testTarget(name: "CommitTests", dependencies: ["Commit"])
    ],
    swiftLanguageModes: [.v5]
)
