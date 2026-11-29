import Foundation
import Testing

@testable import BastionKit

// Acceptance tests of card A903: the saved file of the dock, one for each workspace.

private func folder() -> URL {
    FileManager.default.temporaryDirectory.appending(path: "a903-\(UUID().uuidString)")
}

private func sample() -> DockLayout {
    var layout = DockLayout.standard(left: ["workspaces"], middle: ["chat:one", "chat:two"], right: ["changes"], bottom: ["term:zsh"])
    layout.activate("chat:two")
    layout.move("changes", toDockEdge: .right)
    return layout
}

@Test func a903_theStoreSavesThenLoadsTheSameLayout() throws {
    let directory = folder()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = DockStore(directory: directory.appending(path: "deeper/still"))
    let layout = sample()
    try store.save(layout, workspace: "ws-1")
    #expect(store.load(workspace: "ws-1") == layout)
    // One file for each workspace.
    var other = layout
    other.close("term:zsh")
    try store.save(other, workspace: "ws-2")
    #expect(store.load(workspace: "ws-1") == layout)
    #expect(store.load(workspace: "ws-2") == other)
    // A save replaces the file.
    try store.save(other, workspace: "ws-1")
    #expect(store.load(workspace: "ws-1") == other)
}

@Test func a903_noFileGivesNil() {
    let directory = folder()
    #expect(DockStore(directory: directory).load(workspace: "none") == nil)
    #expect(!FileManager.default.fileExists(atPath: directory.path))
}

@Test func a903_aFileThatCannotBeUsedGivesNilAndStays() throws {
    let directory = folder()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = DockStore(directory: directory)
    try store.save(sample(), workspace: "w")
    let url = store.file(workspace: "w")
    let layoutJSON = String(decoding: try JSONEncoder().encode(sample()), as: UTF8.self)

    let bodies = [
        "version 2": "{\"version\":2,\"layout\":\(layoutJSON)}",
        "version 0": "{\"version\":0,\"layout\":\(layoutJSON)}",
        "bad json": "not json",
        "no layout": "{\"version\":1}",
        "empty": "",
        // A split with one child and one extent: a dock cannot draw it.
        "unsound": #"{"version":1,"layout":{"root":{"axis":"row","children":[{"id":"g1","tabs":["a"],"active":"a"}],"extents":[{"share":1}]},"nextGroup":2}}"#,
        "wrong counts": #"{"version":1,"layout":{"root":{"axis":"row","children":[{"id":"g1","tabs":["a"],"active":"a"},{"id":"g2","tabs":["b"],"active":"b"}],"extents":[{"share":1}]},"nextGroup":3}}"#,
    ]
    for (name, body) in bodies {
        try Data(body.utf8).write(to: url)
        #expect(store.load(workspace: "w") == nil, "\(name)")
        #expect(try Data(contentsOf: url) == Data(body.utf8), "\(name) is kept")
    }
}

@Test func a903_theFileNameKeepsOnlyLettersDigitsDashAndUnderscore() throws {
    let directory = folder()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = DockStore(directory: directory)
    let url = store.file(workspace: "my repo/feature ../x-1_é")
    #expect(url.lastPathComponent == "my_repo_feature____x-1__.dock.json")
    #expect(url.deletingLastPathComponent().standardizedFileURL.path == directory.standardizedFileURL.path)
    try store.save(sample(), workspace: "my repo/feature ../x-1_é")
    #expect(store.load(workspace: "my repo/feature ../x-1_é") != nil)
    let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
    #expect(names == [url.lastPathComponent])
    #expect(!names[0].contains("/") && !names[0].contains(" "))
    // Two ids that differ only by a character outside the set share a file; that is the contract.
    #expect(store.file(workspace: "a b") == store.file(workspace: "a/b"))
    #expect(store.file(workspace: "").lastPathComponent == "_.dock.json")
}

@Test func a903_theFileHoldsTheVersionAndTheLayout() throws {
    let directory = folder()
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = DockStore(directory: directory)
    try store.save(sample(), workspace: "w")
    let saved = try JSONDecoder().decode(SavedDock.self, from: Data(contentsOf: store.file(workspace: "w")))
    #expect(saved.version == SavedDock.currentVersion)
    #expect(saved.layout == sample())
}
