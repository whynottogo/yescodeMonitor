// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "YesCodeMonitor",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "YesCodeMonitor", targets: ["YesCodeMonitor"])
    ],
    targets: [
        .executableTarget(
            name: "YesCodeMonitor",
            path: "Sources/YesCodeMonitor"
        )
    ]
)
