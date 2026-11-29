// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "TaskWidget",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "TaskWidget", path: "Sources/TaskWidget", swiftSettings: [.unsafeFlags(["-swift-version", "5"])])
    ]
)
