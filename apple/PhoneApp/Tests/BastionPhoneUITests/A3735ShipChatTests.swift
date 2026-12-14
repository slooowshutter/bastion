import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

#if DEBUG || targetEnvironment(simulator)
@MainActor private final class A3735Destination {
    var visible = true
    var opened: [String] = []
}

@MainActor @Test func a3735_destinationRechecksTheLiveWorkspaceAndEveryRootChoiceWithoutSending() async throws {
    let folder = try PhoneTempFolder().make()
    try folder.records.save([FixtureHost.record])
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in FixtureDialer() },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    defer { Task { await model.stop(); folder.remove() } }
    let key = PhoneGitKey(recordID: FixtureHost.recordID, workspaceID: "ws-tie")
    let source = PhoneReviewSource(model: model, key: key)
    await phoneEventually("Current fixture") { source.shipLink?.id.epoch != nil }
    let live = try #require(source.shipLink)
    let details = try await model.readPullRequest(key)
    #expect(source.shipChat(details: details, readOn: live.id) == nil)
    #expect(model.gitWatchers.isEmpty && model.chat == nil)
    model.watchGit(key)
    await phoneEventually("Watched branch") { model.gits[key]?.state != nil }
    let values = try #require(PhoneRoot.shipValues(of: model, key))
    let target = try #require(source.shipChat(values, details: details, readOn: live.id))
    #expect(target.number == nil)
    #expect(Set(target.chats.map(\.id)) == Set(PhoneChatSample.tabs.map(\.id)))
    let choice = try #require(target.chats.first { $0.id == "tab-rule" })
    let destination = A3735Destination()
    let route = PhoneReviewRoute(showing: { $0 == key && destination.visible }, open: { opened, chat in
        if opened == key { destination.opened.append(chat) }
    })
    func open(_ item: PhoneShipChat, active: Bool = true) {
        item.open(choice, from: source, details: details, readOn: live.id, route: route, active: active)
    }
    open(target, active: false)
    destination.visible = false
    open(target)
    destination.visible = true
    let host = live.host
    let index = try #require(host.work.chats.firstIndex { $0.chatID == choice.id })
    let other = try #require(host.work.chats.firstIndex { $0.chatID == "tab-review" })
    let record = host.work.chats[index]
    let edits: [(inout PhoneHost) -> Void] = [
        { $0.work.chats[index].agent = "another" }, { $0.work.chats[index].createdMs += 1 },
        { $0.work.chats[index].parentChatID = "parent" }, { $0.work.chats[index].chatID = "changed" },
        { $0.work.chats[other].parentChatID = choice.id }, { $0.work.chats[other].title = "Renamed" },
        { $0.work.projects[0].createdMs += 1 }, { $0.record.deviceID = "other" },
        { $0.host.epoch = ($0.host.epoch ?? 0) &+ 1 }
    ]
    func updated(_ edit: (inout PhoneHost) -> Void) throws -> PhoneShipChat {
        var changed = host
        edit(&changed)
        let link = try #require(PhoneMachineLink(key.recordID, hosts: [changed], connection: live.connection,
                                               generation: live.id.source.generation))
        return try #require(PhoneShipChat(values, details: details, key: key, on: link))
    }
    for edit in edits {
        let changed = try updated(edit)
        #expect(changed != target)
        open(changed)
    }
    let ambiguous: [(inout PhoneHost) -> Void] = [
        { $0.work.chats.append(record) }, { $0.work.chats[other].title = " \(record.title) " },
        { $0.work.chats[index].createdMs = 0 }, { $0.work.chats[index].agent = "" }
    ]
    for edit in ambiguous {
        let changed = try updated(edit)
        #expect(changed.chats.isEmpty)
    }
    var branch = values
    branch.git?.branch = "wrong"
    #expect(source.shipChat(branch, details: details, readOn: live.id) == nil)
    #expect(source.shipChat(details: nil, readOn: live.id) == nil)
    #expect(source.shipChat(details: details, readOn: nil) == nil)
    #expect(destination.opened.isEmpty)
    open(target)
    #expect(destination.opened == [choice.id])
    #expect(model.chat == nil && model.gitWatchers == [key: 1])
    model.modelListsConnection[key.recordID, default: 0] += 1
    open(target)
    #expect(source.shipChat(details: details, readOn: live.id) == nil)
    model.unwatchGit(key)
    open(target)
    #expect(destination.opened == [choice.id] && model.gitWatchers.isEmpty)
}

@MainActor @Test func a3735_statusBelongsToTheWatchedRepositoryAndTheSelectedReview() async throws {
    let folder = try PhoneTempFolder().make()
    try folder.records.save([FixtureHost.record])
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in FixtureDialer() },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    defer { Task { await model.stop(); folder.remove() } }
    let key = PhoneGitKey(recordID: FixtureHost.recordID, workspaceID: PhoneShipSample.readyID)
    let source = PhoneReviewSource(model: model, key: key)
    await phoneEventually("Connected workspace") { source.shipLink?.id.epoch != nil }
    model.watchGit(key)
    await phoneEventually("Current review") { model.gits[key]?.state?.pullRequest.number == 205 }
    let details = try await model.readPullRequest(key)
    let live = try #require(source.shipLink)
    let values = try #require(PhoneRoot.shipValues(of: model, key))
    let target = try #require(source.shipChat(values, details: details, readOn: live.id))
    #expect(target.chats.count == 1 && target.number == 205)
    var other = details
    other.pullRequest.number += 1
    #expect(source.shipChat(details: other, readOn: live.id) == nil)
    other = details
    other.pullRequest.url = "https://github.com/other/project/pull/205"
    var changed = values
    changed.git?.pullRequest = other.pullRequest
    #expect(PhoneShipChat(changed, details: other, key: key, on: live) == nil)
    model.unwatchGit(key)
    #expect(source.shipChat(values, details: details, readOn: live.id) == nil)
}
#endif

@Test func a3735_missingOrIncompleteChecksNeverEarnAReviewCheckmark() throws {
    func inspect(_ checks: [BNCheck], extra: UInt32 = 0, expected: String, stage: BNWorkspaceStage = .inReview) throws {
        var pull = PhoneShipSample.pullRequest(205, checks: checks, review: "APPROVED")
        pull.checksPassed += extra
        var values = PhoneShipSample.values(of: PhoneShipSample.readyID)
        values.git?.branch = values.workspace.branch
        values.git?.pullRequest = pull
        let track = try #require(PhoneShipTrack(values))
        #expect(track.stage == stage)
        #expect(PhoneShipTrack.Checks(pull).summary == expected)
    }
    let pass = PhoneShipSample.check("Build", .passed)
    try inspect([pass], expected: "1 check passed", stage: .readyToMerge)
    try inspect([], expected: "No checks reported")
    try inspect([], extra: 1, expected: "Check details incomplete")
    try inspect([pass, pass], expected: "Check details incomplete")
    try inspect([pass, PhoneShipSample.check("Tests", .cancelled)], expected: "1 passed · 1 cancelled")
    try inspect([PhoneShipSample.check("Tests", .pending)], expected: "1 running")
    try inspect([PhoneShipSample.check("Tests", .unspecified)], expected: "Status unknown")
}

#if os(macOS)
import AppKit

@MainActor @Test func a3735_narrowLayoutKeepsChecksStageAndMergeControlsWithoutANavigationRoute() throws {
    let details = PhoneShipSample.details(of: PhoneShipSample.readyID, now: PhoneShipSample.now)
    var values = PhoneShipSample.values(of: PhoneShipSample.readyID)
    values.git?.branch = values.workspace.branch
    let sheet = PhoneShipSheet(values: values, details: details, now: PhoneShipSample.now)
        .frame(width: PhoneTheme.Drawer.width)
    let (window, view) = PhoneSnapshot.laidOutView(of: sheet, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let nodes = a3012Nodes(view)
    let checks = try #require(nodes.first { $0.id == "ship.checks.toggle" })
    #expect(checks.object.accessibilityLabel?() == "Checks, All 3 passed")
    let ids = Set(nodes.map(\.id))
    #expect(ids.contains("ship.stage") && ids.contains("ship.merge") && ids.contains("ship.next"))
    #expect(!ids.contains("ship.chat"))
}
#endif
