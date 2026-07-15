// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Musa",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Musa", path: "Sources/Musa", resources: [.process("Resources")]),
        .testTarget(name: "MusaTests", dependencies: ["Musa"], path: "Tests/MusaTests")
    ]
)
