// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Veil",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "VeilCore", targets: ["VeilCore"]),
        .library(name: "VeilUI", targets: ["VeilUI"]),
    ],
    dependencies: [
        .package(url: "https://github.com/livekit/webrtc-xcframework.git", exact: "137.7151.10"),
    ],
    targets: [
        .target(
            name: "CVeilCore",
            path: "Sources/CVeilCore",
            publicHeadersPath: "include"
        ),
        .target(
            name: "VeilCore",
            dependencies: [
                "CVeilCore",
                .product(name: "LiveKitWebRTC", package: "webrtc-xcframework"),
            ],
            path: "Sources/VeilCore",
            linkerSettings: [.linkedLibrary("veil_core")]
        ),
        .target(
            name: "VeilUI",
            dependencies: [
                "VeilCore",
                .product(name: "LiveKitWebRTC", package: "webrtc-xcframework"),
            ],
            path: "Sources/VeilUI",
            resources: [.process("Resources")]
        ),
    ]
)
