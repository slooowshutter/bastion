// swift-tools-version: 6.0
import PackageDescription

// BastionKit: the protocol codec, the connection, the stores and the input
// path. No AppKit import here, so the iPhone app can use it
// (ARCHITECTURE.md section 10).
let package = Package(
    name: "BastionKit",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "BastionKit", targets: ["BastionKit"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-protobuf.git", exact: "1.39.0"),
    ],
    targets: [
        .target(
            name: "BastionKit",
            dependencies: [.product(name: "SwiftProtobuf", package: "swift-protobuf")],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "BastionKitTests",
            dependencies: ["BastionKit"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
