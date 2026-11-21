// swift-tools-version: 6.0
import PackageDescription

// DockSpike (card A902): a spike of the Graphite Dock in AppKit, apart from
// the app. `DockModel` is the layout as plain values, with no AppKit, so the
// real card can move it to PitwallKit. `DockUI` draws it and drags its tabs.
let package = Package(
    name: "DockSpike",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(path: "../PitwallKit"),
    ],
    targets: [
        .target(name: "DockModel", swiftSettings: [.swiftLanguageMode(.v6)]),
        .target(
            name: "DockUI",
            dependencies: ["DockModel", "PitwallKit"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .executableTarget(
            name: "DockSpike",
            dependencies: ["DockUI"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "DockSpikeTests",
            dependencies: ["DockModel", "DockUI"],
            path: "Tests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
