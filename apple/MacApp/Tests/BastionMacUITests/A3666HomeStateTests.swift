import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor
private func connectionNode66(_ root: NSView, _ id: String) -> AnyObject? {
    root.layoutSubtreeIfNeeded()
    var queue: [AnyObject] = [root]
    var next = 0
    var seen = Set<ObjectIdentifier>()
    while next < queue.count {
        let node = queue[next]
        next += 1
        guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
        if node.accessibilityIdentifier?() == id { return node }
        queue += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor @Test func a3666_realControlsReportOnlyTheRequestedConnectionAndRecognizeARetry() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    let spy = DataRequests()
    let model = spy.model
    let local = DataSample.local.connectionID
    let other = DataSample.preview.connectionID
    model.schemas = [:]
    let size = NSSize(width: 1490, height: 610)
    let root = NSHostingView(rootView: DataHomeView(model: model).frame(width: size.width, height: size.height)
        .buttonStyle(.plain).background(DataLook.work))
    let owner = host(root, size: size)
    defer { owner.close() }
    @MainActor func value(_ id: String) -> String? {
        guard let node = connectionNode66(root, id) else { return nil }
        let read: (() -> Any?)? = node.accessibilityValue
        return read?() as? String ?? node.accessibilityLabel?()
    }
    @MainActor func press(_ id: String) throws {
        try #require(connectionNode66(root, id)?.accessibilityPerformPress?() == true)
    }
    var wait: CheckedContinuation<Void, Never>?
    defer { wait?.resume() }
    let failure = "The database did not respond."
    spy.respond = { body in
        if case .readDataSchema = body {
            await withCheckedContinuation { wait = $0 }
            throw CommandError(code: .toolFailed, message: failure)
        }
        throw DataModel.unexpected
    }
    let status = "data.connection.state"
    let first = "data.connection.row.0"
    try await a923Until("the unopened connection") { value(status) == "Not opened" }
    #expect(spy.bodies.isEmpty)
    for (attempt, expected) in ["Connecting…", "Trying again…"].enumerated() {
        try press("data.open")
        try await a923Until("the active schema request") { wait != nil && value(status) == expected }
        #expect(model.homeState(local) == expected && model.homeState(other) == "Not opened")
        #expect(value(first) == expected && value("data.connection.row.1") == "Not opened")
        #expect(spy.bodies.count == attempt + 1)
        guard case .readDataSchema(let read) = spy.bodies.last else { Issue.record("Expected only a schema request"); return }
        #expect(read.workspaceID == model.workspaceID && read.connectionID == local && !read.refresh)
        wait?.resume()
        wait = nil
        try await a923Until("reported unavailable state") { !model.busy && value(status) == "Could not open" }
        #expect(value(first) == "Could not open")
        #expect(connectionNode66(root, first)?.accessibilityLabel?()?.contains(failure) != true)
        #expect((connectionNode66(root, "data.connection.repeated") != nil) == (attempt == 1))
    }
    Attachment.record(try Snapshotter.png(of: root, size: size, scale: 1), named: "a3666-retry.png")
    spy.respond = { try DataSample.answer($0) }
    try press("data.open")
    try await spy.wait { model.browsing && !model.busy }
    #expect(model.homeState(local) == "Open" && model.repeatedFailureID == nil)
    model.home()
    try await a923Until("the cached schema after leaving the browser") { value(status) == "Previously opened" }
    #expect(value(first) == "Previously opened")
    try press("data.connection.sort.3")
    try await a923Until("the first unopened row after sorting by State") { value(first) == "Not opened" }
    #expect(spy.bodies.count == 3 && model.selectedID == local)
}

@MainActor @Test func a3666_changedSelectionSourceOrHostAndDuplicateRowsRejectOldOpenCallbacks() async throws {
    let spy = DataRequests()
    let model = spy.model
    let target = DataSample.local
    let id = target.connectionID
    let original = model.pickerID
    model.select(DataSample.preview.connectionID)
    model.openFromHome(target, revision: original)
    model.select(id)
    let host = model.pickerID
    model.hostID = "second"
    model.openFromHome(target, revision: host)
    let workspace = model.pickerID
    model.workspaceID = "second-workspace"
    model.openFromHome(target, revision: workspace)
    let connection = model.pickerID
    let previous = model.request
    model.request = previous
    model.openFromHome(target, revision: connection)
    let filter = model.pickerID
    model.search = "neon"
    model.openFromHome(target, revision: filter)
    model.openFromHome(target, revision: model.pickerID)
    model.search = ""
    var replacement = target
    replacement.name = "renamed"
    model.connections = [replacement]
    model.openFromHome(target, revision: model.pickerID)
    model.connections = [target, replacement]
    model.search = "fitfight"
    model.openFromHome(target, revision: model.pickerID)
    #expect(!model.busy && spy.bodies.isEmpty && !model.uniqueConnection(id))
}

@MainActor @Test func a3666_interruptedAttemptsClearTheLiveStatusAndDifferentErrorsStayDistinct() async throws {
    let spy = DataRequests()
    let model = spy.model
    let source = DataSample.preview
    let id = source.connectionID
    var wait: CheckedContinuation<Void, Never>?
    defer { wait?.resume() }
    spy.respond = { _ in
        await withCheckedContinuation { wait = $0 }
        throw CommandError(code: .toolFailed, message: "Unavailable")
    }
    model.openFromHome(source, revision: model.pickerID)
    try await spy.wait { wait != nil }
    model.select(DataSample.local.connectionID)
    #expect(model.openingID == nil && !model.busy)
    wait?.resume()
    wait = nil
    model.failures[id] = "Earlier attempt did not finish."
    #expect(model.homeState(id) == "Previous attempt failed")
    spy.respond = { _ in throw CommandError(code: .toolFailed, message: "Connection attempt timed out.") }
    model.openFromHome(source, revision: model.pickerID)
    try await spy.settled()
    #expect(model.repeatedFailureID == nil && model.homeState(id) == "Could not open")
    #expect(spy.bodies.count == 2 && model.openingID == nil)
}
