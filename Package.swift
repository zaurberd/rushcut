// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Rushcut",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Rushcut", path: "Sources/Rushcut")
    ]
)
