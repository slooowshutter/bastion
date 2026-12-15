import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private struct Build4363 {
    let hosts: A1802Hosts
    let asks: DashboardAsks
    let item: DashboardIdeasItem
    let folder = BNProject.with { $0.projectID = "folder"; $0.name = "Notes"; $0.kind = .folder }
    let git = BNProject.with { $0.projectID = "repo"; $0.name = "Journal"; $0.kind = .git; $0.createdMs = 8 }

    init() throws {
        let hosts = A1802Hosts()
        let (page, _) = try a1802Read(hosts, posts: [], ideas: [a1802Idea("source", "Notes", minutesAgo: 1)])
        let model = try #require(hosts.model)
        model.registeredApp = { nil }
        let asks = DashboardAsks.of(model)
        asks.defaults = MemoryDefaults()
        self.hosts = hosts
        self.asks = asks
        item = .idea(try #require(page.rows.first))
        hosts.sent = []
    }

    func offer(_ projects: [BNProject]) {
        var work = WorkState()
        work.projects = projects
        hosts.works["home"] = work
    }

    var starts: [BNStartBuild] {
        hosts.commands { if case .startBuild(let start) = $0 { start } else { nil } }.map(\.value)
    }

    func checkNoStart() {
        #expect(starts.isEmpty)
        #expect(asks.defaults.string(forKey: DashboardAsks.projectKey("home")) == nil)
        #expect(asks.defaults.string(forKey: DashboardAsks.agentKey("home")) == nil)
    }
}

@MainActor @Test func a4363_buildIgnoresRememberedAndNamedFoldersButKeepsOriginalSnapshots() throws {
    let f = try Build4363()
    f.offer([f.folder])
    let empty = f.asks.draft(for: f.item)
    #expect(empty.projects.isEmpty && !empty.canStart)
    f.asks.start(empty)
    f.checkNoStart()

    let legacy = BNProject.with { $0.projectID = "old"; $0.name = "Calendar" }
    let unknown = BNProject.with { $0.projectID = "future"; $0.name = "Future"; $0.kind = .UNRECOGNIZED(99) }
    let chief = BNProject.with { $0.projectID = "chief"; $0.name = "Chief"; $0.kind = .git; $0.chief = true }
    f.offer([f.folder, unknown, chief, f.git, legacy])
    let key = DashboardAsks.projectKey("home")
    f.asks.defaults.set(f.folder.projectID, forKey: key)
    let draft = f.asks.draft(for: f.item)
    #expect(draft.projects == [f.git, legacy] && draft.projectID == f.git.projectID)
    #expect(draft.suggestedProject == nil && f.asks.defaults.string(forKey: key) == f.folder.projectID)
    f.asks.defaults.set(legacy.projectID, forKey: key)
    f.asks.start(f.asks.draft(for: f.item))
    #expect(f.starts.map(\.projectID) == [legacy.projectID])
}

@MainActor @Test func a4363_newBuildRejectsReplacedOrAmbiguousProjectsBeforeSaving() throws {
    let f = try Build4363()
    f.offer([f.git])
    let draft = f.asks.draft(for: f.item)
    var replaced = f.git
    replaced.createdMs += 1
    var folder = f.folder
    folder.projectID = f.git.projectID
    for projects in [[replaced], [folder], [f.git, folder], [f.git, f.git]] {
        f.offer(projects)
        f.asks.start(draft)
        f.checkNoStart()
    }
    f.offer([f.git])
    f.asks.start(draft)
    #expect(f.starts.map(\.projectID) == [f.git.projectID])
}

@MainActor @Test func a4363_retryNeedsAnExplicitGitChoiceAndResendKeepsItsIdentity() throws {
    let f = try Build4363()
    f.offer([f.folder, f.git])
    let failed = BNAsk.with {
        $0.askID = BastionID.make(); $0.state = "failed"; $0.door = "idea"; $0.sourceID = "source"
        $0.projectID = f.folder.projectID; $0.agent = "claude"
    }
    f.asks.refresh()
    try f.hosts.answerLast("home", .success(.asks(.with { $0.asks = [failed] }))) {
        if case .listAsks = $0 { true } else { false }
    }
    let row = try #require(f.asks.rows.first)
    var draft = try #require(f.asks.retryDraft(for: row))
    #expect(draft.projects == [f.git] && !draft.canStart)
    draft.choose(f.git)
    var replaced = f.git
    replaced.createdMs += 1
    f.offer([replaced])
    f.asks.start(draft)
    f.checkNoStart()
    #expect(f.asks.retries[row.id] == .stale)
    f.offer([f.git])
    f.asks.start(draft)
    let request = try #require(f.starts.first)
    try f.hosts.answerLast("home", .failure(.unexpected)) { if case .startBuild = $0 { true } else { false } }
    f.offer([replaced])
    f.asks.resend(row)
    #expect(f.starts == [request])
    f.offer([f.git])
    f.asks.resend(row)
    #expect(f.starts == [request, request])
}
