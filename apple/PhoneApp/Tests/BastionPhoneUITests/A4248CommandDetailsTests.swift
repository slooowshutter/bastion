import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI
#if os(macOS)
import AppKit
#endif

@MainActor private struct Commands4248 {
    let setup: A710Setup
    let search: PhoneDrawerActionSearch
    let snapshot: BNHostSnapshot

    init() async throws {
        let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
        var snapshot = phoneSnapshot()
        snapshot.organizations = [.with { $0.organizationID = "org"; $0.gitLoginID = "login" }]
        snapshot.projects[0].kind = .git
        snapshot.projects[0].organizationID = "org"
        snapshot.projects[0].originURL = "git@github.com:team/board.git"
        snapshot.workspaces[0].branch = "topic"
        snapshot.workspaces[0].createdMs = 1
        var progress = BNWorkspaceProgress()
        progress.workspaceID = snapshot.workspaces[0].workspaceID
        progress.stage = .readyForPr
        progress.linesAdded = 19
        progress.linesRemoved = 0
        progress.left = [
            .with { $0.id = "agent_done"; $0.state = .done },
            .with { $0.id = "committed"; $0.state = .done },
            .with { $0.id = "questions"; $0.state = .done },
            .with { $0.id = "pr_open"; $0.state = .notDone },
            .with { $0.id = "merge"; $0.state = .notDone }
        ]
        snapshot.workspaceProgress = [progress]
        self.setup = setup
        self.snapshot = snapshot
        search = PhoneDrawerActionSearch(model: setup.model, talkReady: { false },
                                         start: { _ in Issue.record("Unexpected project") })
        await setup.host.set(snapshot: snapshot)
        setup.model.start()
        await phoneEventually("Current branch") {
            setup.model.hosts.first?.catchingUp == false && setup.model.hosts.first?.work.progress[progress.workspaceID] != nil
        }
    }

    var values: PhoneDrawerValues {
        let model = setup.model
        return PhoneDrawerValues(rows: PhoneRoot.drawerRows(hosts: model.hosts, facts: model.chatFacts, now: Date()),
                                 groupHosts: PhoneDrawerGroups.live(model))
    }

    func action(_ query: String) throws -> PhoneDrawerSearchAction {
        try #require(search.find(query, in: values).first)
    }

    func update(_ event: BNHostEvent) async throws {
        try await setup.host.pushHostEvent(event)
        let seq = await setup.host.hostSeq
        await phoneEventually("Updated drawer") { setup.model.hosts.first?.host.seq == seq }
    }

    func pickStale(_ action: PhoneDrawerSearchAction, query: String) {
        let actions = PhoneDrawerActions(workspaceAction: { _, _, _ in Issue.record("Stale workspace") }, canOpenPlaces: { true })
        search.open(action, query: query, term: query, actions: actions) { Issue.record("Dismissed for a stale selection") }
    }
}

@MainActor @Test func a4248_createUsesOnlyMeasuredChangesAndRechecksThemOnReturn() async throws {
    let commands = try await Commands4248()
    defer { Task { await commands.setup.end() } }
    let first = try commands.action("create pr")
    #expect(first.detail == "Home Mac · +19 −0 · topic")
    #expect(commands.search.suggestions(in: commands.values).contains { $0.stillOffers(first) })
    #expect(commands.search.find("19", in: commands.values).isEmpty)
    var progress = commands.snapshot.workspaceProgress[0]
    progress.clearLinesRemoved()
    try await commands.update(.with { $0.workspaceProgressUpserted = progress })
    let partial = try commands.action("create")
    #expect(partial.detail == "Home Mac · +19 · topic")
    #expect(!PhoneDrawerSelection.command(first).matches(.command(partial)))
    commands.pickStale(first, query: "create pr")
    progress.clearLinesAdded()
    try await commands.update(.with { $0.workspaceProgressUpserted = progress })
    #expect(try commands.action("create").detail == "Home Mac · topic")
    var duplicate = commands.values
    duplicate.groupHosts += commands.values.groupHosts
    #expect(commands.search.find("create", in: duplicate).isEmpty)
}

@MainActor @Test func a4248_mergeAndViewUseTheVerifiedRequestAndNeverCopyCheckText() async throws {
    let commands = try await Commands4248()
    defer { Task { await commands.setup.end() } }
    let url = "https://github.com/team/board/pull/42"
    var progress = commands.snapshot.workspaceProgress[0]
    progress.stage = .readyToMerge
    progress.left[3].state = .done
    progress.left[3].url = url
    progress.left[4].url = url
    try await commands.update(.with { $0.workspaceProgressUpserted = progress })
    let merge = try commands.action("merge")
    #expect(merge.detail == "Home Mac · PR #42 · topic")
    progress.left[3].url = "https://github.com/other/board/pull/42"
    try await commands.update(.with { $0.workspaceProgressUpserted = progress })
    #expect(try commands.action("merge").detail == "Home Mac · topic")
    commands.pickStale(merge, query: "merge")
    progress.left[3].url = url
    progress.stage = .inReview
    progress.left.append(.with {
        $0.id = "ci"
        $0.state = .notDone
        $0.who = .github
        $0.url = url + "/checks"
        $0.text = "Untrusted description"
    })
    try await commands.update(.with { $0.workspaceProgressUpserted = progress })
    let view = try commands.action("view")
    #expect(view.detail == "Home Mac · Checks pending · topic")
    #expect(view.spoken == "Action, \(view.title), \(view.detail)")
    #if os(macOS)
    let button = PhoneDrawerSearchRow(action: view, marked: true) { Issue.record("Unexpected selection") }
    let (window, root) = PhoneSnapshot.laidOutView(of: button.frame(width: 280), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let node = try #require(a3012Nodes(root).first { $0.id == "drawer.action.view.\(view.id.record).\(view.id.item)" })
    #expect(node.object.accessibilityLabel?() == view.spoken)
    #endif
    progress.left[5].who = .agent
    try await commands.update(.with { $0.workspaceProgressUpserted = progress })
    #expect(try commands.action("view").detail == "Home Mac · topic")
    commands.pickStale(view, query: "view")
    #expect(commands.setup.model.gitWatchers.isEmpty)
}

@MainActor @Test func a4248_newWorkspaceShowsOnlyAParsedRepositoryAndKeepsAmbiguousTargetsHidden() async throws {
    let commands = try await Commands4248()
    defer { Task { await commands.setup.end() } }
    let project = try commands.action("new workspace")
    #expect(project.detail == "Home Mac · team/board")
    #expect(commands.search.find("board", in: commands.values).isEmpty)
    var changed = commands.snapshot.projects[0]
    for origin in ["https://person@github.com/team/board", "https://github.com/team/board?x=sample", "/Projects/board", ""] {
        changed.originURL = origin
        try await commands.update(.with { $0.projectUpserted = changed })
        #expect(try commands.action("new").detail == "Home Mac")
        commands.pickStale(project, query: "new workspace")
    }
    changed.originURL = "https://github.com/team/second.git"
    changed.projectID = "another"
    try await commands.update(.with { $0.projectUpserted = changed })
    #expect(commands.search.find("new", in: commands.values).isEmpty)
}
