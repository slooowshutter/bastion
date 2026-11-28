import AppKit
import Foundation
import BastionKit
import Testing

@testable import BastionMacUI

// The second half of the snapshot proof (CONTRACTS.md section 7.6). The
// screen model of the host and the terminal view of the app are two
// different programs. The host writes snapshots of five recordings at six
// cut points into `tests/fixtures/snapshots/` (the test
// `e05_the_snapshot_fixtures_for_the_app_are_current` of the engine). Here
// the view of the app reads a snapshot and then the rest of the log, and must
// show the same screen as a view that read the whole log.

private struct SnapshotCase: Decodable {
    struct Cut: Decodable {
        var file: String
        var offset: Int
    }
    var recording: String
    var cols: Int
    var rows: Int
    var log: String
    var cuts: [Cut]
}

private let snapshotsDir = repoRoot.appendingPathComponent("tests/fixtures/snapshots")

@MainActor
private func lines(after feeds: [Data], cols: Int, rows: Int) -> [String] {
    let surface = SwiftTermSurface(frame: NSRect(x: 0, y: 0, width: 1200, height: 800))
    surface.reset(cols: cols, rows: rows)
    for bytes in feeds {
        surface.feed(bytes)
    }
    // Spaces at the end of a row are not text: an erased row and a row that
    // was never written look the same.
    return surface.screenLines().map { line in
        var line = line
        while line.hasSuffix(" ") { line.removeLast() }
        return line
    }
}

@MainActor
@Test func a09_aSnapshotAndTheRestOfTheLogShowTheScreenOfTheWholeLog() throws {
    let manifest = try JSONDecoder().decode([SnapshotCase].self, from: Data(contentsOf: snapshotsDir.appendingPathComponent("manifest.json")))
    #expect(manifest.map(\.recording).sorted() == ["claude", "codex", "htop", "shell", "vim"])
    for entry in manifest {
        let log = try Data(contentsOf: snapshotsDir.appendingPathComponent(entry.log))
        let straight = lines(after: [log], cols: entry.cols, rows: entry.rows)
        #expect(straight.contains { !$0.isEmpty }, "\(entry.recording): the whole log shows something")
        #expect(entry.cuts.count == 6)
        for cut in entry.cuts {
            let snapshot = try Data(contentsOf: snapshotsDir.appendingPathComponent(cut.file))
            let viewer = lines(after: [snapshot, log.subdata(in: cut.offset..<log.count)], cols: entry.cols, rows: entry.rows)
            #expect(
                viewer == straight,
                "\(cut.file): the view after the snapshot and the rest differs from the view of the whole log\nsnapshot:\n\(viewer.joined(separator: "\n"))\nwhole log:\n\(straight.joined(separator: "\n"))")
        }
    }
}
