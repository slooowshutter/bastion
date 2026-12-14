import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a3969_verifiedPickerUsesTheSelectedMacAndWorkspaceWithoutFetchingOrNavigating() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    let record = setup.record.id
    let key = PhoneGitKey(recordID: record, workspaceID: BastionID.make())
    let chat = BastionID.make()
    var snapshot = phoneSnapshot(workspace: key.workspaceID, chat: chat)
    snapshot.projects[0].createdMs = 1000
    snapshot.workspaces[0].createdMs = 2000
    snapshot.chats[0].createdMs = 3000
    snapshot.workspaceProgress = [.with {
        $0.workspaceID = key.workspaceID
        $0.stage = .building
        $0.waitsOn = .idle
        $0.updatedMs = 9000
        $0.linesAdded = 8
        $0.linesRemoved = 0
        $0.next = "next: commit and push"
    }]
    var sibling = snapshot.chats[0]
    sibling.chatID = BastionID.make()
    sibling.createdMs = 4000
    snapshot.chats.append(sibling)
    var other = snapshot.workspaces[0]
    other.workspaceID = BastionID.make()
    snapshot.workspaces.append(other)
    var unrelated = sibling
    unrelated.chatID = BastionID.make()
    unrelated.workspaceID = other.workspaceID
    unrelated.activeMs = 8000
    snapshot.chats.append(unrelated)
    await setup.host.set(snapshot: snapshot)
    for row in snapshot.chats {
        var reset = phoneSession(chat: row.chatID)
        reset.chat = row
        await setup.host.set(session: reset, for: row.chatID)
    }
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("Both workspaces with the same name") { model.hosts.first?.work.workspaces.count == 2 }
    model.watchChat(chat, on: record)
    func values() -> ChatValues? { PhoneRoot.chatValues(of: model, recordID: record, workspaceID: key.workspaceID) }
    func history() -> PhoneAgentCalls? { values().flatMap { PhoneAgentCalls(model, values: $0) } }
    await phoneEventually("Current visit") { history() != nil }
    let visit = try #require(history())
    func facts() -> PhoneWorkspaceFacts? { PhoneWorkspaceFacts(key, model: model, calls: visit) }
    let initial = try #require(facts())
    let offset = model.hostClock(of: record).offset
    #expect(initial.project == "bastion")
    #expect(initial.created == Date(timeIntervalSince1970: 2 - offset))
    #expect(initial.activity == nil)
    #expect(initial.progress?.stage == "Building")
    #expect(initial.progress?.waits == "Idle")
    #expect(initial.progress?.changes == "8 added, 0 removed")
    #expect(initial.progress?.next == "commit and push")
    for wrong in [PhoneGitKey(recordID: record, workspaceID: other.workspaceID),
                  PhoneGitKey(recordID: "different", workspaceID: key.workspaceID)] {
        #expect(PhoneWorkspaceFacts(wrong, model: model, calls: visit) == nil)
    }
    sibling.activeMs = 5000
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = sibling })
    await phoneEventually("Latest activity is the helper’s, not the progress time") {
        facts()?.activity == Date(timeIntervalSince1970: 5 - offset)
    }
    let watches = await setup.host.subscribes
    #if os(macOS)
    let valuesNow = try #require(values())
    var navigation = false
    let sheet = ChatsSheet(workspace: valuesNow.workspace, tabs: valuesNow.tabs, select: { _ in navigation = true },
                           openTerminal: { navigation = true }, agentCalls: history)
        .environment(\.phoneWorkspaceFacts, { PhoneWorkspaceFacts(key, model: model, calls: $0) })
        .environment(\.scenePhase, .active)
        .frame(width: PhoneTheme.Drawer.width)
    let (window, view) = PhoneSnapshot.laidOutView(of: sheet, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let nodes = a3012Nodes(view)
    #expect(!nodes.contains { $0.id == "chats.details.project" })
    let disclosure = try #require(nodes.first { $0.id == "chats.details" })
    #expect(disclosure.press())
    await phoneEventually("VoiceOver can read the expanded details") {
        let ids = Set(a3012Nodes(view).compactMap(\.id))
        return ["project", "created", "activity", "stage", "waits", "changes", "next"].allSatisfy {
            ids.contains("chats.details." + $0)
        }
    }
    #expect(!navigation)
    #endif
    #expect(model.chat?.chatID == chat)
    #expect(await setup.host.subscribes == watches)
    #expect(model.gitWatchers.isEmpty)
    let reads = await setup.host.commands.filter {
        switch $0 {
        case .listModels, .readChatPreview, .readEvents: true
        default: false
        }
    }
    #expect(reads.isEmpty)
    var changed = snapshot.workspaces[0]
    changed.moveID = BastionID.make()
    try await setup.host.pushHostEvent(.with { $0.workspaceUpserted = changed })
    await phoneEventually("Moving hides the details") { facts() == nil }
    try await setup.host.pushHostEvent(.with { $0.workspaceUpserted = snapshot.workspaces[0] })
    await phoneEventually("Original workspace") { facts() != nil }
    var replacement = snapshot.projects[0]
    replacement.createdMs += 1
    try await setup.host.pushHostEvent(.with { $0.projectUpserted = replacement })
    await phoneEventually("A replaced project invalidates the visit") { facts() == nil }
    try await setup.host.pushHostEvent(.with { $0.projectUpserted = snapshot.projects[0] })
    await phoneEventually("Original project") { facts() != nil }
    model.watchChat(sibling.chatID, on: record)
    await phoneEventually("The selected chat changed") { history()?.id.ref.chatID == sibling.chatID }
    #expect(facts() == nil)
    let current = try #require(history())
    #expect(PhoneWorkspaceFacts(key, model: model, calls: current) != nil)
    model.setActive(false, chatID: nil)
    #expect(PhoneWorkspaceFacts(key, model: model, calls: current) == nil)
    model.setActive(true, chatID: sibling.chatID)
    #expect(PhoneWorkspaceFacts(key, model: model, calls: current) != nil)
    // WorkStore remembers Chief's home even if a later project row drops its flag.
    var chief = snapshot.projects[0]
    chief.chief = true
    try await setup.host.pushHostEvent(.with { $0.projectUpserted = chief })
    await phoneEventually("Chief has no workspace disclosure") {
        PhoneWorkspaceFacts(key, model: model, calls: current) == nil
    }
}

@MainActor @Test func a3969_missingCountsAreNotZerosAndContradictoryLiveFactsVetoProgress() {
    var snapshot = phoneSnapshot()
    let space = snapshot.workspaces[0]
    var report = BNWorkspaceProgress()
    report.workspaceID = space.workspaceID
    report.stage = .readyForPr
    report.waitsOn = .idle
    report.next = "next: open the PR"
    var git = BNGitState()
    git.branch = space.branch
    git.ahead = 1
    git.linesAdded = 9
    git.linesRemoved = 0
    func progress() -> PhoneWorkspaceFacts.Progress? {
        .init(report, space: space, chats: snapshot.chats, watched: PhoneGit(state: git))
    }
    #expect(progress()?.stage == "Ready for PR")
    #expect(progress()?.changes == nil)
    report.linesAdded = 9
    #expect(progress()?.changes == nil)
    report.linesRemoved = 0
    #expect(progress()?.changes == "9 added, 0 removed")
    report.linesAdded = 10
    #expect(progress() == nil)
    report.linesAdded = 9
    git.branch = "changed"
    #expect(progress() == nil)
    git.branch = space.branch
    git.uncommitted = 1
    #expect(progress() == nil)
    git.uncommitted = 0
    git.pullRequest.state = .open
    #expect(progress() == nil)
    report.stage = .inReview
    report.next = "next: \u{202e}reversed"
    #expect(progress()?.stage == "In review")
    #expect(progress()?.next == nil)
    snapshot.chats[0].state = .requiresAction
    #expect(progress() == nil)
    report.waitsOn = .you
    #expect(progress()?.waits == "You")
    report.workspaceID = "another"
    #expect(progress() == nil)
}
