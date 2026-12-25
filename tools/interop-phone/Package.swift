// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "interop-phone",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(path: "../../packages/MacRemoteProtocol")
    ],
    targets: [
        .executableTarget(
            name: "interop-phone",
            dependencies: [
                .product(name: "MacRemoteProtocol", package: "MacRemoteProtocol"),
                .product(name: "MacRemoteCore", package: "MacRemoteProtocol"),
            ]
        )
    ]
)
