// swift-tools-version: 6.0
import PackageDescription

// PhoneApp: the iPhone app (part 7), on the same PitwallKit as the Mac app.
// `PitwallPhoneUI` holds every view, in SwiftUI. It builds on macOS too, so
// `swift test` and the tool `PhoneShots` draw the screens with no Simulator
// (a builder in the sandbox has none). `project.yml` wraps `App/` in the
// app bundle for iOS.
let package = Package(
    name: "PhoneApp",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "PitwallPhoneUI", targets: ["PitwallPhoneUI"]),
    ],
    dependencies: [
        .package(path: "../PitwallKit"),
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", exact: "1.99.3"),
    ],
    targets: [
        .target(
            name: "PitwallPhoneUI",
            dependencies: [
                "PitwallKit",
                .product(name: "SwiftTerm", package: "SwiftTerm"),
            ],
            resources: [.copy("Resources/Fixtures")],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .executableTarget(
            name: "PhoneShots",
            dependencies: ["PitwallPhoneUI"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "PitwallPhoneUITests",
            dependencies: ["PitwallPhoneUI"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
