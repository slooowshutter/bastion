import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI
#if os(macOS)
import AppKit
#endif

@MainActor private func a4467Values(_ model: PhoneModel) -> PhoneDrawerValues {
    PhoneDrawerValues(rows: PhoneRoot.drawerRows(hosts: model.hosts, facts: model.chatFacts, now: Date()),
                      groupHosts: PhoneDrawerGroups.live(model))
}

@MainActor private func a4467Row(_ action: PhoneDrawerSearchAction, detail: String, spoken: String) throws {
    let row = PhoneDrawerSearchRow(action: action, marked: true) { Issue.record("Search activated a command") }
    #expect(row.detail == detail)
    #expect(row.spoken == spoken)
    #if os(macOS)
    let (window, root) = PhoneSnapshot.laidOutView(of: row.frame(width: 280), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let button = try #require(a3012Nodes(root).first { $0.id == row.id })
    #expect(button.object.accessibilityLabel?() == spoken)
    #endif
}

@MainActor @Test func a4467_talkExplainsTheStartOnceAndRechecksItsOwner() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    let model = setup.model
    let search = PhoneDrawerActionSearch(model: model, talkReady: { true }, start: { _ in Issue.record("Unexpected project") })
    let values = a4467Values(model)
    let talk = try #require(search.find("talk", in: values).first)
    try a4467Row(talk, detail: "Home Mac · Starts a talk with your voice agent",
                 spoken: "Action, Starts a talk with your voice agent, Home Mac")
    #expect(search.suggestions(in: values).contains { $0.stillOffers(talk) })
    #expect(search.find("voice agent", in: values).isEmpty)
    let commands = await setup.host.commands
    #expect(!commands.contains { if case .startVoice = $0 { true } else { false } })

    var prior = try #require(model.hosts.first)
    prior.commandGeneration += 1
    var other = values
    other.groupHosts = [PhoneDrawerGroups(prior, machine: talk.source.machine, connection: model.connection(ofRecord: prior.id),
                                          recordGeneration: talk.source.recordGeneration)]
    let stale = try #require(search.find("talk", in: other).first)
    var starts = 0
    let actions = PhoneDrawerActions(talk: { starts += 1 }, canOpenPlaces: { true })
    search.open(stale, query: "talk", term: "talk", actions: actions) { Issue.record("Dismissed for another owner") }
    #expect(starts == 0)
    search.open(talk, query: "talk", term: "talk", actions: actions) {}
    #expect(starts == 1)
}

@MainActor @Test func a4467_archiveRequiresLiveMergeEvidenceAndDoesNotWrite() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    var snapshot = phoneSnapshot(name: "Charts")
    snapshot.projects[0].kind = .git
    snapshot.workspaces[0].branch = "topic"
    var progress = BNWorkspaceProgress()
    progress.workspaceID = snapshot.workspaces[0].workspaceID
    progress.stage = .merged
    progress.left = [.with { $0.id = "merge"; $0.state = .done },
                     .with { $0.id = "ci"; $0.state = .done; $0.text = "Untrusted check message" }]
    snapshot.workspaceProgress = [progress]
    await setup.host.set(snapshot: snapshot)
    model.start()
    await phoneEventually("Merged workspace") {
        model.hosts.first?.catchingUp == false && model.hosts.first?.work.progress[progress.workspaceID]?.stage == .merged
    }
    let search = PhoneDrawerActionSearch(model: model, talkReady: { false }, start: { _ in Issue.record("Unexpected project") })
    let values = a4467Values(model)
    let shown = try #require(search.find("archive", in: values).first)
    try a4467Row(shown, detail: "Home Mac · Merged · topic", spoken: "Action, \(shown.title), Home Mac · Merged · topic")
    #expect(search.find("merged", in: values).isEmpty)
    var opened: [String] = []
    let actions = PhoneDrawerActions(workspaceAction: { action, row, source in
        guard case .archive = action, row.recordID == source.recordID else { Issue.record("Wrong action"); return }
        opened.append(row.workspace.branch)
    }, canOpenPlaces: { true })
    search.open(shown, query: "archive", term: "archive", actions: actions) {}
    #expect(opened == ["topic"])
    for stage in [BNWorkspaceStage.merged, .closed] {
        progress.stage = stage
        progress.left[0].state = .notDone
        try await setup.host.pushHostEvent(.with { $0.workspaceProgressUpserted = progress })
        let sequence = await setup.host.hostSeq
        await phoneEventually("Updated progress") { model.hosts.first?.host.seq == sequence }
        #expect(!search.find("archive", in: values).contains { $0.detail.contains("Merged") })
        let latest = search.find("archive", in: a4467Values(model))
        #expect(!latest.contains { $0.detail.contains("Merged") })
        if stage == .closed { #expect(latest.isEmpty) }
        search.open(shown, query: "archive", term: "archive", actions: actions) { Issue.record("Dismissed a stale archive") }
    }
    #expect(opened == ["topic"])
    let commands = await setup.host.commands
    #expect(!commands.contains { command in
        switch command {
        case .previewArchive, .archiveWorkspace, .mergePullRequest: true
        default: false
        }
    })
    #expect(model.gitWatchers.isEmpty)
}
