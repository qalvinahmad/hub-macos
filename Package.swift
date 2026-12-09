// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "HubMac",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "HubMac", path: "Sources/HubMac")
    ]
)
