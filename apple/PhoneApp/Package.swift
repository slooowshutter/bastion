// swift-tools-version: 6.0
import PackageDescription

// PhoneApp: the iPhone app (part 7), on the same BastionKit as the Mac app.
// `BastionPhoneUI` holds every view, in SwiftUI. It builds on macOS too, so
// `swift test` and the tool `PhoneShots` draw the screens with no Simulator
// (a builder in the sandbox has none). `project.yml` wraps `App/` in the
// app bundle for iOS.
let package = Package(
    name: "PhoneApp",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "BastionPhoneUI", targets: ["BastionPhoneUI"]),
    ],
    dependencies: [
        .package(path: "../BastionKit"),
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", exact: "1.99.3"),
    ],
    targets: [
        .target(
            name: "BastionPhoneUI",
            dependencies: [
                "BastionKit",
                .product(name: "SwiftTerm", package: "SwiftTerm"),
            ],
            resources: [.copy("Resources/Fixtures"), .copy("Resources/bastion-mark.png")],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .executableTarget(
            name: "PhoneShots",
            dependencies: ["BastionPhoneUI"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "BastionPhoneUITests",
            dependencies: ["BastionPhoneUI"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
