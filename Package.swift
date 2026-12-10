// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Narezka",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Narezka", path: "Sources/Narezka")
    ]
)
