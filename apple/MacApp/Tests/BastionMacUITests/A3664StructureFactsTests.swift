import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor
private func inspect64(_ root: NSView) -> [String: AnyObject] {
    root.layoutSubtreeIfNeeded()
    var nodes: [String: AnyObject] = [:]
    var queue: [AnyObject] = [root]
    var next = 0
    var seen = Set<ObjectIdentifier>()
    while next < queue.count {
        let item = queue[next]
        next += 1
        guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
        if let id = item.accessibilityIdentifier?() { nodes[id] = item }
        queue += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nodes
}

@MainActor
private func structure64(_ table: String) async throws -> DataRequests {
    let spy = DataRequests()
    try await spy.opened(table)
    spy.model.show(.structure)
    try await spy.settled()
    try #require(spy.model.currentStructure != nil)
    #expect(spy.bodies.count == 2 && spy.reads.count == 1)
    return spy
}

@MainActor @Test func a3664_countUsesTheRenderedTableAndSurvivesOnlyTheSameObject() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    let spy = try await structure64("profiles")
    let model = spy.model
    let size = NSSize(width: 940, height: 640)
    let root = NSHostingView(rootView: DataStructureView(model: model)
        .frame(width: size.width, height: size.height).buttonStyle(.plain).background(DataLook.work))
    let window = host(root, size: size)
    defer { window.close() }
    try await a923Until("Count and the RLS warning for profiles") {
        let nodes = inspect64(root)
        return nodes["data.count"] != nil && nodes["data.structure.rls.warning"] != nil
    }
    #expect(spy.bodies.count == 2 && model.count == nil)
    try #require(inspect64(root)["data.count"]?.accessibilityPerformPress?() == true)
    try await a923Until("the exact count in Structure") { inspect64(root)["data.structure.count"] != nil }
    #expect(model.count == String(DataSample.profiles.rowEstimate))
    #expect(spy.bodies.count == 3 && model.statements.isEmpty)
    guard case .runDataQuery(let query) = spy.bodies.last else { Issue.record("Missing count query"); return }
    #expect(query.connectionID == model.selectedID && query.workspaceID == model.workspaceID && !query.runID.isEmpty)
    #expect(query.sql == Connection.dataCountSQL(namespace: "public", name: "profiles"))
    Attachment.record(try Snapshotter.png(of: root, size: size, scale: 1), named: "a3664-count.png")
    model.show(.rows)
    model.show(.structure)
    #expect(model.count != nil && spy.bodies.count == 3)
    model.showStructure(namespace: "public", name: "fights", part: .policies, revision: model.structureID)
    try await a923Until("policies for the newly selected table") {
        guard let frame = inspect64(root)["data.structure.policy.0"]?.accessibilityFrame?() else { return false }
        return frame.intersects(window.frame)
    }
    #expect(inspect64(root)["data.structure.rls.warning"] == nil)
    #expect(model.currentStructure?.rowSecurity == true && model.count == nil && spy.bodies.count == 4)
    Attachment.record(try Snapshotter.png(of: root, size: size, scale: 1), named: "a3664-policies.png")
}

@MainActor @Test func a3664_discardTheInFlightCountOnHostSchemaOrTabReplacement() async throws {
    for change in ["host", "schema", "tab"] {
        let spy = try await structure64("fights")
        let model = spy.model
        var waiting: CheckedContinuation<Void, Never>?
        var finished = false
        spy.respond = { body in
            if case .runDataQuery = body {
                await withCheckedContinuation { waiting = $0 }
                finished = true
            }
            return try DataSample.answer(body)
        }
        defer { waiting?.resume() }
        model.requestCount()
        try await spy.wait { waiting != nil }
        model.requestCount()
        #expect(spy.bodies.count == 3 && model.counting)
        guard case .runDataQuery(let query) = spy.bodies.last else { Issue.record("Missing count query"); return }
        switch change {
        case "host": model.hostID = "another-host"
        case "schema": model.schemas[model.selectedID] = DataSample.schema
        default: model.show(.rows)
        }
        waiting?.resume()
        waiting = nil
        try await spy.wait { finished && spy.bodies.count >= 4 }
        #expect(spy.bodies.last == .stopDataRun(.with { $0.runID = query.runID }))
        #expect(!model.busy && !model.counting && model.count == nil)
        if change != "tab" {
            model.requestCount()
            #expect(!model.busy && spy.bodies.count == 4)
        }
    }
}

@MainActor @Test func a3664_viewAndMissingMetadataCannotTriggerAnUnexpectedCount() async throws {
    let view = try await structure64("fight_standings")
    view.model.requestCount()
    #expect(!view.model.busy && !view.model.canCountStructure && view.bodies.count == 2)
    let stored = try await structure64("weekly_leaderboard")
    #expect(stored.model.canCountStructure)
    stored.model.cut = true
    stored.model.requestCount()
    #expect(!stored.model.busy && stored.bodies.count == 2)
    stored.model.cut = false
    stored.model.requestCount()
    try await stored.settled()
    #expect(stored.model.count == "1")
    stored.model.schemas = [:]
    #expect(stored.model.count == nil && !stored.model.canCountStructure)
}

@MainActor @Test func a3664_summariesIdentifyReportedRolesAndCommandsWithoutGuessingPermissions() throws {
    var policy = try #require(DataSample.fightStructure.policies.first)
    policy.roles = ["public", "team lead", "a\"b"]
    #expect(DataStructureView.policySummary(policy) == #"This policy covers reading rows for PUBLIC, "team lead", "a""b"."#)
    policy.command = "UPDATE"
    #expect(DataStructureView.policySummary(policy)?.contains("changing rows") == true)
    policy.command = "UNKNOWN"
    #expect(DataStructureView.policySummary(policy) == nil)
    policy.command = "INSERT"
    for roles in [[], [""], ["a\nb"], ["example\u{202e}"]] {
        policy.roles = roles
        #expect(DataStructureView.policySummary(policy) == nil && DataStructureView.policyRoles(policy) == nil)
    }
}
