import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

private func a3539Results(_ paths: [String], complete: Bool = true) -> BNSearchResults {
    .with { output in
        output.complete = complete
        output.files = paths.map { path in
            .with { file in
                file.path = path
                file.lines = [.with { $0.line = 3; $0.text = "private source snippet" }]
            }
        }
        output.fileCount = UInt32(paths.count)
        output.lineCount = output.fileCount
        output.matchCount = output.fileCount
    }
}

@MainActor
private final class A3539Files {
    let spy = DataRequests()
    var model: DataModel { spy.model }
    var search: DataStructureCode { model.structureCode }
    var key = ReviewController.Key(hostID: "host", workspaceID: "space")
    var listing: ChatFileListing?
    var available = true
    var opened: [ChatFileReference] = []

    init() {
        DataSample.show("structure", on: model)
        list([FileItem(path: "src/lib.rs")])
        model.codeSource = { [weak self] in
            guard let self, available else { return nil }
            return .init(key: key, listing: listing) { [weak self] in self?.opened.append($0) }
        }
        spy.respond = { _ in .searchResults(a3539Results(["src/lib.rs"])) }
    }

    func list(_ items: [FileItem]) {
        var files = FileListing()
        files.items = items
        listing = ChatFileListing(key, listing: files)
    }

    func run() async throws {
        search.find(model.object?.name ?? "", model: model, revision: model.gridID)
        try await spy.wait { !self.search.running }
    }

    func open(_ file: DataStructureCode.Match) {
        search.open(file, model: model, name: "fights", revision: model.gridID)
    }
}

@MainActor
private func a3539Read(_ root: NSView, _ inspect: ([String: AnyObject]) throws -> Void) throws {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let app: NSObject = NSApplication.shared
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    root.layoutSubtreeIfNeeded()
    var nodes: [String: AnyObject] = [:]
    var pending: [AnyObject] = [root]
    while let node = pending.popLast() {
        let value: (() -> Any?)? = node.accessibilityValue
        if let label = node.accessibilityLabel?() { nodes[label] = node }
        if let text = value?() as? String { nodes[text] = node }
        pending += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    try inspect(nodes)
}

@MainActor @Test func a3539_explicitPressListsOnlyPathsAndOpensTheEditorAtTheMatchedLine() async throws {
    let dock = try FixtureDock.chat()
    var sample = ReviewSample()
    sample.listing.items = [FileItem(path: "src/lib.rs")]
    sample.files["src/lib.rs"] = "One\nTwo\nThree\nFour"
    dock.review.sample = sample
    dock.review.forget()
    dock.refresh()
    let key = try #require(dock.review.key)
    let listing = try #require(dock.review.chatFiles(for: key))
    let files = A3539Files()
    let model = files.model
    model.hostID = key.hostID
    model.workspaceID = key.workspaceID
    model.codeSource = { .init(key: key, listing: listing, open: dock.review.openChatFile) }
    let root = NSHostingView(rootView: DataStructureView(model: model).background(DataLook.work))
    let size = NSSize(width: 520, height: 690)
    let window = host(root, size: size)
    defer { window.close() }
    try a3539Read(root) { nodes in
        #expect(files.spy.bodies.isEmpty && dock.review.fileInFront == nil)
        try #require(nodes["Search in files"]?.accessibilityPerformPress?() == true)
    }
    try await files.spy.wait { !files.search.running }
    let expected = BNSearchFiles.with { $0.workspaceID = key.workspaceID; $0.query = "fights" }
    #expect(files.spy.bodies == [.searchFiles(expected)])
    try a3539Read(root) { nodes in
        #expect(!nodes.keys.contains { $0.contains("private source snippet") })
        #expect(dock.review.fileInFront == nil)
        Attachment.record(try Snapshotter.png(of: root, size: size, scale: 1), named: "a3539-structure.png")
        try #require(nodes["src/lib.rs"]?.accessibilityPerformPress?() == true)
    }
    dock.root.layoutSubtreeIfNeeded()
    #expect(dock.review.fileInFront?.path == "src/lib.rs")
    #expect((find(dock.root, EditorID.code) as? CodeView)?.cursorLine == 3)
    #expect(files.spy.bodies.count == 1)
}

@MainActor @Test func a3539_validatesTheUnmodifiedNameAndNeverUsesASearchPattern() async throws {
    let files = A3539Files()
    for query in ["", "a", " leading", "trailing ", "a\nb", "a\u{0}b", String(repeating: "a", count: Limits.searchQueryMaxBytes) + "é"] {
        files.model.object?.name = query
        files.model.structure?.object.name = query
        try await files.run()
    }
    #expect(files.spy.bodies.isEmpty)
    let query = "Größe.+[β]*"
    files.model.object?.name = query
    files.model.structure?.object.name = query
    try await files.run()
    let request = BNSearchFiles.with { $0.workspaceID = files.key.workspaceID; $0.query = query }
    #expect(files.spy.bodies == [.searchFiles(request)])
}

@MainActor @Test func a3539_onlyExactUnambiguousLiveFilesAreActionableAndCountsDiscloseCuts() async throws {
    let files = A3539Files()
    files.list([
        FileItem(path: "src/lib.rs"), FileItem(path: "gone", state: .deleted), FileItem(path: "link", kind: .link),
        FileItem(path: "double"), FileItem(path: "double"), FileItem(path: "café"), FileItem(path: "badline"),
    ])
    files.spy.respond = { _ in
        var result = a3539Results(["src/lib.rs", "src/lib.rs", "gone", "link", "double", "cafe\u{301}", "badline", "unknown", "../x", "/tmp/y"], complete: false)
        result.files[0].lines[0].line = 0
        result.files[1].lines[0].cut = true
        result.files[6].lines[0].line = 0
        result.fileCount += 1
        return .searchResults(result)
    }
    try await files.run()
    #expect(files.search.matches.count == 7)
    #expect(files.search.matches.filter(\.linked).map(\.path) == ["src/lib.rs"])
    #expect(files.search.status.contains("11+ files") && files.search.status.contains("incomplete"))
    #expect(files.search.status.contains("omitted"))
    for match in files.search.matches { files.open(match) }
    #expect(files.opened.count == 1 && files.opened.first?.line == 3)
}

@MainActor @Test func a3539_emptyIncompleteAndRefusedSearchesNeverEchoSourceOrErrors() async throws {
    let files = A3539Files()
    files.spy.respond = { _ in .searchResults(a3539Results([])) }
    try await files.run()
    #expect(files.search.status == "No files mention this name.")
    files.spy.respond = { _ in .searchResults(a3539Results([], complete: false)) }
    try await files.run()
    #expect(files.search.status.contains("incomplete") && !files.search.status.contains("No files"))
    files.spy.respond = { _ in throw CommandError(code: .invalidArgument, message: "private source snippet") }
    try await files.run()
    #expect(files.search.status.contains("failed") && !files.search.status.contains("private"))
    #expect(files.search.matches.isEmpty && files.opened.isEmpty)
}

@MainActor @Test func a3539_changedSourceListingWorkspaceOrSearchMakesTheOldActionInert() async throws {
    let changes: [(A3539Files) -> Void] = [
        { $0.available = false }, { $0.key.hostID = "moved" }, { $0.model.hostID = "elsewhere" },
        { $0.model.workspaceID = "other" }, { $0.model.selectedID = DataSample.production.connectionID },
        { $0.model.show(.console) }, { $0.list([FileItem(path: "src/lib.rs")]) },
        { $0.model.object = DataSample.profiles }, { $0.model.connections[0].tag = .production },
        { $0.model.structure?.object.name = "renamed" },
    ]
    for change in changes {
        let files = A3539Files()
        try await files.run()
        let file = try #require(files.search.matches.first)
        change(files)
        files.open(file)
        #expect(files.opened.isEmpty && files.spy.bodies.count == 1)
    }
    let files = A3539Files()
    try await files.run()
    let old = try #require(files.search.matches.first)
    try await files.run()
    files.open(old)
    #expect(files.opened.isEmpty)
    files.available = false
    try await files.run()
    #expect(files.spy.bodies.count == 2)
}

@MainActor @Test func a3539_cancelDropsAnOldReplyEvenAfterANewSearch() async throws {
    let files = A3539Files()
    var delayed: CheckedContinuation<Void, Never>?
    var cancelled = false
    files.spy.respond = { _ in
        await withCheckedContinuation { delayed = $0 }
        cancelled = Task.isCancelled
        return .searchResults(a3539Results(["old.rs"]))
    }
    files.search.find("fights", model: files.model, revision: files.model.gridID)
    try await files.spy.wait { delayed != nil }
    files.search.cancel()
    files.spy.respond = { _ in .searchResults(a3539Results(["new.rs"])) }
    try await files.run()
    delayed?.resume()
    try await files.spy.wait { cancelled }
    #expect(files.search.matches.map(\.path) == ["new.rs"] && files.opened.isEmpty)
}
