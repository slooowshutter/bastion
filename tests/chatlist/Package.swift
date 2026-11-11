// swift-tools-version: 6.0
import PackageDescription

// Test D2 (IMPLEMENTATION.md section 10, test 12 of ARCHITECTURE.md section 16):
// three versions of the chat list on one chat of 5,000 messages. Not part of
// the app and not part of scripts/gate.sh. The version that wins is written
// again in the app, in part 3.
let package = Package(
    name: "ChatBench",
    platforms: [.macOS(.v14)],
    dependencies: [
        // Only candidate B uses it (research/03-client-stack.md, table 3.5).
        .package(url: "https://github.com/microsoft/SwiftStreamingMarkdown.git", revision: "5f7c04e0558df6146f90d482edb62cb456986bda") /* v0.7.0. By revision: it needs a package with no stable version */,
    ],
    targets: [
        .target(name: "ChatBenchCore", swiftSettings: [.swiftLanguageMode(.v6)]),
        .target(name: "CandidateA", dependencies: ["ChatBenchCore"], swiftSettings: [.swiftLanguageMode(.v6)]),
        .target(
            name: "CandidateB",
            dependencies: ["ChatBenchCore", .product(name: "SwiftStreamingMarkdown", package: "SwiftStreamingMarkdown")],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(name: "CandidateC", dependencies: ["ChatBenchCore"], swiftSettings: [.swiftLanguageMode(.v6)]),
        .executableTarget(
            name: "chatbench",
            dependencies: ["ChatBenchCore", "CandidateA", "CandidateB", "CandidateC"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "ChatBenchTests",
            dependencies: ["ChatBenchCore", "CandidateA", "CandidateB", "CandidateC"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
