import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a3506Start(_ folder: PhoneTempFolder) throws -> PhoneWorkspaceStart {
    let fixture = try FixtureHost.folder(in: folder.url)
    let wire = FixtureDialer(world: FixtureWorld())
    return PhoneWorkspaceStart(model: PhoneModel(
        records: fixture.records, pairing: fixture.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in wire },
        hasTailnet: { true }, timing: phoneTestTiming))
}

@MainActor @Test func a3506_reviewDismissalKeepsTheDraftAndConfirmedCreationClearsOnlyThatProject() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let start = try a3506Start(folder)
    let footer = PhoneHomeStart(start: start) { Issue.record("Opening requires a tap") }
    #expect(footer.unavailable == "Connect a Mac to start")
    start.model.start()
    await phoneEventually("paired projects ready") { start.projects.count == 2 }
    #expect(footer.unavailable == nil && start.target == nil && !start.canReview)
    let one = try #require(start.projects.first)
    let other = try #require(start.projects.last)
    start.select(one)
    start.draft = "   \n"
    #expect(!start.canReview)
    start.draft = String(repeating: "a", count: Limits.promptTextMaxBytes + 1)
    #expect(!start.canReview && start.draftProblem != nil)
    start.draft = "Keep this draft"
    start.select(other)
    #expect(start.draft.isEmpty)
    await start.loadModels()
    start.draft = "Review workspace output"
    let resumed = start.nextHomeStart()
    #expect(resumed.target == other && resumed.canReview && resumed.canCreate)
    #expect(resumed.workspace == nil && resumed.draft == "Review workspace output")
    resumed.create()
    #expect(resumed.busy && !resumed.canReview && resumed.nextHomeStart() === resumed)
    await phoneEventually("new workspace and first message accepted") { !resumed.busy }
    let destination = try #require(resumed.destination)
    #expect(resumed.phase == .sent && destination.recordID == other.id.recordID)
    #expect(destination.workspaceID == resumed.chat?.workspaceID)
    let fresh = resumed.nextHomeStart()
    #expect(fresh.target == nil && !fresh.canReview)
    fresh.select(other)
    #expect(fresh.draft.isEmpty)
    fresh.select(one)
    #expect(fresh.draft == "Keep this draft")
    await start.model.stop()
}

@MainActor @Test func a3506_sameProjectIDsNeverRedirectADraftOrReplayAnUnconfirmedCreate() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let keys = MemoryDeviceKeys()
    let home = PhoneTestHost()
    let work = PhoneTestHost()
    var snapshot = phoneSnapshot()
    snapshot.projects[0].kind = .git
    var records: [HostRecord] = []
    for (port, host) in [(7433, home), (7434, work)] {
        await host.set(snapshot: snapshot)
        let url = try #require(URL(string: "ws://127.0.0.1:\(port)/v1/socket"))
        records.append(try await pairedRecord(id: "rec-\(port)", url: url, host: host, keys: keys))
    }
    try folder.records.save(records)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { PhoneTestDialer(host: $0.port == 7434 ? work : home, url: $0) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    let start = PhoneWorkspaceStart(model: model)
    await phoneEventually("both Macs with matching project IDs") { start.projects.count == 2 }
    let first = try #require(start.projects.first { $0.id.recordID == records[0].id })
    let second = try #require(start.projects.first { $0.id.recordID == records[1].id })
    start.select(first)
    start.draft = "For the first Mac"
    try await home.pushHostEvent(.with { $0.projectRemoved.id = first.id.projectID })
    await phoneEventually("selected project removed") { start.draftProblem != nil }
    let resumed = start.nextHomeStart()
    #expect(resumed.target == first && !resumed.canReview && resumed.draft == "For the first Mac")
    resumed.select(second)
    #expect(resumed.draft.isEmpty)
    await resumed.loadModels()
    resumed.draft = "For the second Mac"
    resumed.create()
    await phoneEventually("unconfirmed creation") { resumed.phase == .stopped }
    #expect(!resumed.canReview && resumed.failure != nil)
    let fresh = resumed.nextHomeStart()
    fresh.select(second)
    #expect(fresh.draft.isEmpty && !fresh.canReview && !fresh.canCreate)
    func creates(_ host: PhoneTestHost) async -> Int {
        await host.commands.filter { if case .createWorkspace = $0 { return true }; return false }.count
    }
    #expect(await creates(home) == 0)
    #expect(await creates(work) == 1)
    try await work.pushHostEvent(.with { $0.projectRemoved.id = second.id.projectID })
    let footer = PhoneHomeStart(start: fresh) {}
    await phoneEventually("last project removed") { footer.unavailable == "No Git project available" }
    await model.stop()
}

#if os(macOS)
import AppKit

@MainActor @Test func a3506_narrowHomeOffersReviewOnlyOnALiveDashboard() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let start = try a3506Start(folder)
    start.model.start()
    await phoneEventually("paired projects ready") { !start.projects.isEmpty }
    var opened = 0
    let values = PhoneHomeValues.of(rows: [], needsYou: 1, machines: [])
    for live in [false, true] {
        let footer = PhoneHomeStart(start: start) { opened += 1 }
        let home = PhoneHomeScreen(values: values, workspaceStart: live ? footer : nil).frame(width: 320)
        let (window, view) = PhoneSnapshot.laidOutView(of: home, dynamicTypeSize: PhoneTheme.largestTextSize)
        defer { window.orderOut(nil) }
        let nodes = a3012Nodes(view)
        #expect(nodes.contains { $0.id == "home.needsYou" })
        let action = nodes.first { $0.id == "home.start" }
        if live {
            let button = try #require(action)
            #expect(button.press() && opened == 1)
        } else {
            #expect(action == nil && opened == 0)
        }
    }
    let sheet = NewWorkspaceMessage(start: start, open: { _, _ in Issue.record("Opening requires Create") }, fromHome: true)
        .frame(width: 320)
    let (window, view) = PhoneSnapshot.laidOutView(of: sheet, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let nodes = a3012Nodes(view)
    #expect(nodes.contains { $0.id == "home.start.review" })
    #expect(!nodes.contains { $0.id == "newWorkspace.create" })
    #expect(start.target == nil && start.workspace == nil)
    await start.model.stop()
}
#endif
