// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "DebugGate",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "DebugGate", targets: ["DebugGate"]),
    ],
    targets: [
        .target(
            name: "DebugGateCore",
            path: "Sources/DebugGateCore"
        ),
        .executableTarget(
            name: "DebugGate",
            dependencies: ["DebugGateCore"],
            path: "Sources/DebugGate"
        ),
        .testTarget(
            name: "DebugGateTests",
            dependencies: ["DebugGateCore"],
            path: "Tests/DebugGateTests"
        ),
    ]
)
