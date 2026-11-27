// swift-tools-version: 6.0
import PackageDescription

// MacApp: the AppKit shell and the heavy views (ARCHITECTURE.md section 10).
// `PitwallMacUI` holds the views, so `swift test` can test them.
// `PitwallApp` is the thin program. `project.yml` wraps it in an app bundle.
let package = Package(
    name: "MacApp",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "PitwallMacUI", targets: ["PitwallMacUI"]),
        .executable(name: "PitwallApp", targets: ["PitwallApp"]),
    ],
    dependencies: [
        .package(path: "../PitwallKit"),
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", exact: "1.99.3"),
    ],
    targets: [
        .target(
            name: "PitwallMacUI",
            dependencies: [
                "PitwallKit",
                .product(name: "SwiftTerm", package: "SwiftTerm"),
            ],
            exclude: ["Settings/Vault/README.md"],
            resources: [.copy("Resources/Fixtures")],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .executableTarget(
            name: "PitwallApp",
            dependencies: ["PitwallMacUI"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "PitwallMacUITests",
            dependencies: ["PitwallMacUI"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
