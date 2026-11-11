// swift-tools-version: 6.0
import PackageDescription

// PitwallKit: the protocol codec, the connection, the stores and the input
// path. No AppKit import here, so the iPhone app can use it
// (ARCHITECTURE.md section 10).
let package = Package(
    name: "PitwallKit",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "PitwallKit", targets: ["PitwallKit"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-protobuf.git", exact: "1.39.0"),
    ],
    targets: [
        .target(
            name: "PitwallKit",
            dependencies: [.product(name: "SwiftProtobuf", package: "swift-protobuf")],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "PitwallKitTests",
            dependencies: ["PitwallKit"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
