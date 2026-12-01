import Foundation

/// The root of the repository, found from the place of this file.
let repoRoot: URL = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()  // BastionKitTests
    .deletingLastPathComponent()  // Tests
    .deletingLastPathComponent()  // BastionKit
    .deletingLastPathComponent()  // apple
    .deletingLastPathComponent()  // the repository

let framesDir = repoRoot.appendingPathComponent("tests/fixtures/frames")

struct ManifestEntry: Decodable {
    var file: String
    var kind: String
    var direction: String
    var body: String?
    var flags: UInt8?
    var stream: UInt16?
    var epoch: UInt32?
    var offset: String?
    var payload_len: Int?
}

func manifest() throws -> [ManifestEntry] {
    try JSONDecoder().decode([ManifestEntry].self, from: Data(contentsOf: framesDir.appendingPathComponent("manifest.json")))
}

func golden(_ file: String) throws -> Data {
    try Data(contentsOf: framesDir.appendingPathComponent(file))
}
