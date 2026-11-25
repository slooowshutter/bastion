import AppKit
import PitwallKit
import SwiftUI
import Testing

@testable import PitwallMacUI

// Tests of card A1802 (CONTRACTS-18.md 6.3 and 6.4): Build it and the Asks
// page. The sheet's defaults (the first project, the default agent) and the
// ones used last on a host; the `start_build` it sends; what the item says
// after; the Asks table in each state, from every connected Mac, with what
// each ask became; and the fixture's host answering the commands of part 18.

/// The work of a host: three projects, the registry of the samples, two workspaces with a chat each.
private func a1802Work() -> WorkState {
    var work = WorkState()
    work.projects = [("p-fitfight", "fitfight"), ("p-ide", "ide"), ("p-voice", "voice-agent")].map { id, name in
        var project = PWProject()
        project.projectID = id
        project.name = name
        return project
    }
    work.agents = AgentSamples.agents
    work.workspaces = [("ws-ready", "Push hooks", PWWorkspaceState.ready), ("ws-setup", "Agent trains", .creating)].map { id, name, state in
        var workspace = PWWorkspace()
        workspace.workspaceID = id
        workspace.projectID = "p-ide"
        workspace.name = name
        workspace.state = state
        return workspace
    }
    return work
}

private func a1802Ask(
    _ id: String, door: String = "x_post", source: String = "2124171199002345472", title: String = "@samrivera: Claude Code hooks", minutesAgo: Int64,
    state: String, project: String = "p-ide", agent: String = "claude", note: String = "", device: String = "iPhone", workspace: String = "",
    problem: String = ""
) -> PWAsk {
    var ask = PWAsk()
    ask.askID = id
    ask.door = door
    ask.sourceID = source
    ask.sourceTitle = title
    ask.projectID = project
    ask.agent = agent
    ask.note = note
    ask.deviceName = device
    ask.createdMs = a1802NowMs - minutesAgo * 60_000
    ask.state = state
    ask.problem = problem
    ask.workspaceID = workspace
    ask.chatID = workspace.isEmpty ? "" : "chat-\(workspace)"
    return ask
}

private func a1802Asks(_ asks: [PWAsk]) -> DashboardCommands.Answer {
    var list = PWAsks()
    list.asks = asks
    return .success(.asks(list))
}

private func isStartBuild(_ body: PWCommand.OneOf_Body) -> Bool { if case .startBuild = body { true } else { false } }
private func isListAsks(_ body: PWCommand.OneOf_Body) -> Bool { if case .listAsks = body { true } else { false } }

// MARK: - Build it

@MainActor @Test func a1802_buildItPicksTheFirstProjectAndTheDefaultAgentThenTheOnesUsedLast() throws {
    let hosts = A1802Hosts()
    hosts.works["home"] = a1802Work()
    let (page, x) = try a1802Read(hosts, posts: [a1802Post(XFixtures.longPost, savedMinutesAgo: 5, seq: 1)], ideas: [a1802Idea("i-1", "Leagues by city", minutesAgo: 9)])
    let model = try #require(hosts.model)
    let asks = DashboardAsks.of(model)
    asks.defaults = MemoryDefaults()
    let post = try #require(x.rows.first)

    // The defaults: the host's projects in its order, the first picked; its agents, Claude Code first.
    let draft = asks.draft(for: .post(post))
    #expect(draft.source.title == "Omar Haddad" && draft.source.handle == "@omarbuilds")
    #expect(draft.source.detail == "How we run eight coding agents at once without them stepping on each other & without a merge queue:")
    #expect(draft.projects.map(\.name) == ["fitfight", "ide", "voice-agent"] && draft.projectID == "p-fitfight")
    #expect(draft.agents.first?.agentID == "claude" && draft.agentID == "claude" && draft.agents.count == AgentSamples.agents.count)
    #expect(draft.note.isEmpty && draft.canStart)
    // The Chat settings' agent for a new chat comes first when the host has it.
    #expect(DashboardAsks.agents(AgentSamples.agents, preferred: "codex").map(\.agentID).prefix(2) == ["codex", "claude"])
    #expect(DashboardAsks.agents(AgentSamples.agents, preferred: "gone").first?.agentID == "claude")
    #expect(DashboardAsks.agents([], preferred: nil).map(\.agentID) == ["claude"], "a host of an older part: Claude Code")

    // An idea's sheet: its title and first line.
    let idea = try #require(page.rows.first)
    let ideaDraft = asks.draft(for: .idea(idea))
    #expect(ideaDraft.source.title == "Leagues by city" && ideaDraft.source.handle.isEmpty && ideaDraft.source.detail == "What it is about.")

    // Started with another project and agent: those come first next time, on that host.
    var chosen = draft
    chosen.projectID = "p-voice"
    chosen.agentID = "codex"
    asks.start(chosen)
    let next = asks.draft(for: .idea(idea))
    #expect(next.projectID == "p-voice" && next.agentID == "codex")
    // A project removed since: the first again.
    var work = a1802Work()
    work.projects.removeLast()
    hosts.works["home"] = work
    #expect(asks.draft(for: .idea(idea)).projectID == "p-fitfight")
    // No project on the host: Start waits.
    hosts.works["home"] = WorkState()
    let empty = asks.draft(for: .idea(idea))
    #expect(empty.projects.isEmpty && !empty.canStart)
    #expect(DashboardAsksWords.noProject("Home Mac") == "Home Mac has no project yet. Add one in Settings → Projects.")
}

@MainActor @Test func a1802_startSendsStartBuildToTheItemsHostAndTheItemSaysWhatItBecame() throws {
    let hosts = A1802Hosts()
    hosts.works["home"] = a1802Work()
    let (page, x) = try a1802Read(hosts, posts: [a1802Post(XFixtures.text, savedMinutesAgo: 5, seq: 1)], ideas: [a1802Idea("i-1", "Leagues by city", minutesAgo: 9)])
    let model = try #require(hosts.model)
    let asks = DashboardAsks.of(model)
    asks.defaults = MemoryDefaults()
    asks.chatChoices = { agent, host in agent == "claude" && host == "home" ? ("claude-opus-4-5", "high") : ("", "") }
    let post = try #require(x.rows.first)

    var draft = asks.draft(for: .post(post))
    draft.projectID = "p-ide"
    draft.note = "  Make it stop force-pushes in every workspace.\n"
    hosts.sent = []
    asks.start(draft)
    let start = try #require(hosts.commands { if case .startBuild(let start) = $0 { start } else { nil } }.first)
    #expect(start.hostID == "home")
    #expect(PitwallID.isValid(start.value.askID), "a new ask ID, a UUID in lower case")
    #expect(start.value.xPostID == post.id.id && start.value.ideaID.isEmpty)
    #expect(start.value.projectID == "p-ide" && start.value.agent == "claude")
    #expect(start.value.model == "claude-opus-4-5" && start.value.effort == "high", "what a new chat of that agent gets on this Mac")
    #expect(start.value.note == "Make it stop force-pushes in every workspace.")
    // On its way, then started: the item says so, with the Asks page a click away.
    let item = DashboardIdeasItem.ID.post(post.id)
    #expect(asks.builds[item] == .starting(project: "ide"))
    #expect(DashboardAsksWords.starting("ide") == "Starting in ide…")
    var ask = a1802Ask(start.value.askID, minutesAgo: 0, state: "starting")
    ask.askID = start.value.askID
    try hosts.answerLast("home", .success(.ask(ask)), isStartBuild)
    #expect(asks.builds[item] == .started(project: "ide") && DashboardAsksWords.started("ide") == "Started in ide")
    asks.openAsks()
    #expect(model.page == .asks)

    // From an idea: its ID; a host that refuses: why.
    let idea = try #require(page.rows.first)
    asks.start(asks.draft(for: .idea(idea)))
    let ideaStart = try #require(hosts.commands { if case .startBuild(let start) = $0 { start } else { nil } }.last)
    #expect(ideaStart.value.ideaID == "i-1" && ideaStart.value.xPostID.isEmpty && ideaStart.value.note.isEmpty)
    try hosts.answerLast("home", .failure(DashboardCommandFailure("This idea is not on the host.")), isStartBuild)
    #expect(asks.builds[.idea(idea.id)] == .failed("This idea is not on the host."))
    #expect(DashboardAsksWords.notStarted("This idea is not on the host.") == "Build it did not start: This idea is not on the host.")

    // A note past the engine's limit: Start waits, and says why.
    var long = asks.draft(for: .idea(idea))
    long.note = String(repeating: "a", count: Limits.buildNoteMaxBytes + 1)
    #expect(!long.noteFits && !long.canStart)
    let count = hosts.sent.count
    asks.start(long)
    #expect(hosts.sent.count == count)

    // The sheet, drawn.
    let view = NSHostingView(rootView: DashboardBuildSheet(look: model.look, draft: draft, hostName: "Home Mac") { _ in })
    let size = view.fittingSize
    #expect(size.width == DashboardBuildSheet.width && size.height > 300)
    let window = host(view, size: size)
    let png = try Snapshotter.png(of: view, size: size)
    window.close()
    #expect(inkShare(of: png, background: model.look.tokens.work.color()) > 0.05)
}

// MARK: - Asks

@MainActor @Test func a1802_theAsksTableShowsEveryAskNewestFirstWithWhatItBecame() throws {
    let hosts = A1802Hosts()
    hosts.works["home"] = a1802Work()
    let model = a1802Model(hosts)
    let asks = DashboardAsks.of(model)
    // A chat of the workspace that started, as the app holds it: its agent works.
    let chat = DashboardAgent(
        id: "chat-ws-ready", hostID: "home", workspaceID: "ws-ready", name: "Push hooks", model: "Opus 4.5", task: "Push hooks", status: .running)
    model.read = {
        var state = DashboardState()
        state.leads = [chat]
        return state
    }
    model.refresh()

    asks.refresh()
    #expect(hosts.commands { if case .listAsks = $0 { true } else { nil } }.map(\.hostID) == ["home", "work"])
    try hosts.answerLast(
        "home",
        a1802Asks([
            a1802Ask("a-started", minutesAgo: 30, state: "started", note: "Stop force-pushes.", workspace: "ws-ready"),
            a1802Ask("a-starting", door: "idea", source: "i-1", title: "Leagues by city", minutesAgo: 1, state: "starting", device: "MacBook Pro"),
            a1802Ask("a-setup", minutesAgo: 60, state: "started", agent: "codex", workspace: "ws-setup"),
            a1802Ask("a-gone", minutesAgo: 90, state: "started", workspace: "ws-removed"),
        ]), isListAsks)
    try hosts.answerLast(
        "work", a1802Asks([a1802Ask("a-failed", minutesAgo: 10, state: "failed", project: "p-x", problem: "The workspace was not ready after 10 minutes.")]),
        isListAsks)
    let rows = asks.rows
    #expect(rows.map(\.id.id) == ["a-starting", "a-failed", "a-started", "a-setup", "a-gone"])
    let row = { (id: String) throws -> DashboardAskRow in try #require(rows.first { $0.id.id == id }) }

    // What each became.
    #expect(asks.became(try row("a-starting")) == .starting && DashboardAsksWords.startingWord == "Starting…")
    #expect(asks.became(try row("a-started")) == .workspace(name: "Push hooks", stage: "Running", chat: model.state.all.first))
    #expect(asks.became(try row("a-setup")) == .workspace(name: "Agent trains", stage: "Setting up", chat: nil))
    #expect(asks.became(try row("a-gone")) == .gone)
    #expect(asks.became(try row("a-failed")) == .failed("The workspace was not ready after 10 minutes."))
    #expect(DashboardAsksWords.failed("why") == "Failed: why")
    // Its project, its agent, its device, by the names of its host.
    let (started, failed, setup) = (try row("a-started"), try row("a-failed"), try row("a-setup"))
    #expect(asks.project(started) == "ide" && asks.project(failed) == "A removed project")
    #expect(asks.agent(started) == "Claude Code" && asks.agent(setup) == "Codex")
    #expect(try row("a-starting").ask.deviceName == "MacBook Pro" && asks.hostName("work") == "Work Mac")

    // From: a click opens it on the Ideas page, in front; a post's as a post.
    model.page = .asks
    asks.openSource(try row("a-starting"))
    let ideas = DashboardIdeas.of(model)
    #expect(model.page == .ideas && ideas.reveal == DashboardRowKey(hostID: "home", id: "i-1"))
    asks.openSource(try row("a-started"))
    #expect(ideas.revealPost == DashboardRowKey(hostID: "home", id: "2124171199002345472"))
    #expect(ideas.frontItem == nil || ideas.kind == .all)
    // Became: a click opens its chat.
    var opened: [String] = []
    model.openChat = { opened.append($0.id) }
    asks.openChat(chat)
    #expect(opened == ["chat-ws-ready"])

    // The table, wide; each ask as a card, narrow.
    model.page = .asks
    for (width, name) in [(CGFloat(1280), "wide"), (760, "narrow")] {
        let view = NSHostingView(rootView: DashboardView(model: model))
        let size = NSSize(width: width, height: 760)
        let window = host(view, size: size)
        view.layoutSubtreeIfNeeded()
        let png = try Snapshotter.png(of: view, size: size)
        window.close()
        #expect(inkShare(of: png, background: model.look.tokens.work.color()) > 0.03, "\(name)")
    }
    #expect(DashboardAsksMetrics.flexible(1140).from > DashboardAsksMetrics.flexible(1140).note)

    // Nothing yet: it says so.
    let none = A1802Hosts()
    let empty = DashboardAsks.of(a1802Model(none))
    empty.refresh()
    try none.answerLast("home", a1802Asks([]), isListAsks)
    try none.answerLast("work", .failure(DashboardCommandFailure("This command needs protocol 2.")), isListAsks)
    #expect(empty.rows.isEmpty && empty.lists.notes("asks").map(\.text) == ["Work Mac could not list its asks: This command needs protocol 2."])
    #expect(DashboardAsksWords.emptyTitle == "No asks yet")
}

// MARK: - The fixture's host

@MainActor @Test func a1802_theFixturesHostAnswersTheCommandsOfPart18() throws {
    let host = DashboardXSampleHost.fixture()
    let home = Fixture.workHostID
    // Before the first sync, its five older posts; the sync brings two; then nothing new.
    guard case .success(.xPosts(let before))? = host.answer(.listXPosts(PWListXPosts()), onHost: home) else { Issue.record("no list"); return }
    #expect(before.posts.count == 5 && before.account.signedIn && before.account.username == "bern_builds")
    guard case .success(.xSync(let sync))? = host.answer(.syncX(PWSyncX()), onHost: home) else { Issue.record("no sync"); return }
    #expect(sync.newPosts == 2)
    guard case .success(.xSync(let again))? = host.answer(.syncX(PWSyncX()), onHost: home) else { Issue.record("no sync"); return }
    #expect(again.newPosts == 0)
    guard case .success(.xPosts(let after))? = host.answer(.listXPosts(PWListXPosts()), onHost: home) else { Issue.record("no list"); return }
    #expect(after.posts.map(\.seq) == [7, 6, 5, 4, 3, 2, 1] && after.folders.map(\.count) == [3, 3, 2])
    // Paging and a folder.
    var older = PWListXPosts()
    older.beforeSeq = 3
    older.folderID = "1590000000000000001"
    guard case .success(.xPosts(let page))? = host.answer(.listXPosts(older), onHost: home) else { Issue.record("no page"); return }
    #expect(page.posts.map(\.seq) == [1])
    // Dated in the fixture's day, read by `XPostContent`.
    let contents = after.posts.compactMap { XPostContent(json: $0.json) }
    #expect(contents.count == 7 && contents.allSatisfy { ($0.createdAt?.timeIntervalSince1970 ?? 0) < a1802Now.timeIntervalSince1970 })
    // Its pictures, a chunk at a time; a video's own bytes are not on it.
    var read = PWReadXMedia()
    read.mediaKey = "3_2124118300000000001"
    guard case .success(.xMediaChunk(let chunk))? = host.answer(.readXMedia(read), onHost: home) else { Issue.record("no chunk"); return }
    #expect(chunk.offset == 0 && chunk.totalBytes == UInt64(chunk.data.count) && DashboardXPicture.decode(chunk.data, edge: 200)?.pixels == CGSize(width: 390, height: 844))
    read.mediaKey = "13_2124099887766554433"
    #expect(host.answer(.readXMedia(read), onHost: home) == .failure(DashboardCommandFailure("This media is not on the host.")))
    read.preview = true
    #expect({ if case .success(.xMediaChunk)? = host.answer(.readXMedia(read), onHost: home) { true } else { false } }())
    // Build it adds an ask, starting; a retry gets it back.
    var start = PWStartBuild()
    start.askID = PitwallID.make()
    start.xPostID = "2124171199002345472"
    start.projectID = "p-ide"
    guard case .success(.ask(let ask))? = host.answer(.startBuild(start), onHost: home) else { Issue.record("no ask"); return }
    #expect(ask.state == "starting" && ask.sourceTitle == "@samrivera: Claude Code hooks can stop a git push before it happens. 12…")
    #expect(host.answer(.startBuild(start), onHost: home) == .success(.ask(ask)))
    guard case .success(.asks(let list))? = host.answer(.listAsks(PWListAsks()), onHost: home) else { Issue.record("no asks"); return }
    #expect(list.asks.count == 6 && list.asks.first?.askID == ask.askID)
    #expect(Set(list.asks.map(\.state)) == ["starting", "started", "failed"])
    // The other host is not signed in; a command of another part is not its.
    guard case .success(.xPosts(let other))? = host.answer(.listXPosts(PWListXPosts()), onHost: "this") else { Issue.record("no list"); return }
    #expect(other.posts.isEmpty && !other.account.signedIn)
    #expect(host.answer(.listIdeas(PWListIdeas()), onHost: home) == nil)
}
