// swift-tools-version: 6.0
import PackageDescription

// MacApp: the AppKit shell and the heavy views (ARCHITECTURE.md section 10).
// `BastionMacUI` holds the views, so `swift test` can test them.
// `BastionApp` is the thin program. `project.yml` wraps it in an app bundle.
let package = Package(
    name: "MacApp",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "BastionMacUI", targets: ["BastionMacUI"]),
        .executable(name: "BastionApp", targets: ["BastionApp"]),
    ],
    dependencies: [
        .package(path: "../BastionKit"),
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", exact: "1.99.3"),
    ],
    targets: [
        .target(
            name: "BastionMacUI",
            dependencies: [
                "BastionKit",
                .product(name: "SwiftTerm", package: "SwiftTerm"),
            ],
            exclude: ["Settings/Vault/README.md"],
            resources: [.copy("Resources/Fixtures"), .copy("Resources/bastion-mark.png")],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .executableTarget(
            name: "BastionApp",
            dependencies: ["BastionMacUI"],
            exclude: ["AppIcon.icon"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "BastionMacUITests",
            dependencies: ["BastionMacUI"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
