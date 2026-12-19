// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "MacRemoteProtocol",
    platforms: [
        .iOS(.v26),
        .macOS(.v26),
    ],
    products: [
        .library(name: "MacRemoteProtocol", targets: ["MacRemoteProtocol"]),
        .library(name: "MacRemoteCore", targets: ["MacRemoteCore"]),
    ],
    targets: [
        .target(name: "MacRemoteProtocol"),
        .target(
            name: "MacRemoteCore",
            dependencies: ["MacRemoteProtocol"]
        ),
        .testTarget(
            name: "MacRemoteProtocolTests",
            dependencies: ["MacRemoteProtocol", "MacRemoteCore"]
        ),
    ]
)
