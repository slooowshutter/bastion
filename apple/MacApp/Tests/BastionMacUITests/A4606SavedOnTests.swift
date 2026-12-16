import BastionKit
import Testing
@testable import BastionMacUI

private func a4606Post(_ text: String) -> BNXPost {
    a1802Post(#"{"data":{"id":"101","text":"\#(text)"}}"#, savedMinutesAgo: 1, seq: 1)
}

@MainActor @Test func a4606_reloadsTheSameIDAndRejectsStaleMalformedOrAmbiguousCopies() throws {
    let hosts = A1802Hosts()
    hosts.chips.removeLast()
    let x = DashboardX.of(a1802Model(hosts))
    @MainActor func list(_ posts: [BNXPost], more: Bool = false) throws {
        x.refresh(again: true)
        try hosts.answerLast("home", a1802Page(posts, more: more, account: a1802Account(signedIn: false)), isListXPosts)
    }
    let old = a4606Post("First")
    let new = a4606Post("Second")
    try list([old])
    #expect(x.rows.first?.content.text == "First")
    try list([new])
    #expect(x.rows.first?.content.text == "Second")
    var broken = new
    broken.json = "{"
    broken.seq = 2
    try list([broken], more: true)
    #expect(x.rows.isEmpty)
    try list([old], more: true)
    x.readOlder()
    try hosts.answerLast("home", a1802Page([new]), isListXPosts)
    #expect(x.rows.isEmpty)
    try list([old, new])
    #expect(x.rows.isEmpty)
    try list([old, broken])
    #expect(x.rows.isEmpty)
    var mismatch = old
    mismatch.postID = "102"
    try list([mismatch])
    #expect(x.rows.isEmpty)
    mismatch.postID = "e\u{301}"
    mismatch.json = #"{"data":{"id":"é"}}"#
    try list([mismatch])
    #expect(x.rows.isEmpty)
}

private struct A4606Mac: Sendable {
    let name: String
    let link: A3997Fixture
    var key: DashboardRowKey { DashboardRowKey(hostID: link.kind, id: "101") }

    func answer(_ posts: [BNXPost], changedAccount: Bool = false) async {
        let page = BNXPosts.with {
            $0.posts = posts
            $0.account = a1802Account()
            $0.account.userID = "account"
        }
        let sync = BNXSync.with {
            $0.account = page.account
            if changedAccount { $0.account.userID = "other" }
        }
        await link.wire.set { command in
            switch command.body {
            case .listXPosts: return .xPosts(page)
            case .syncX: return .xSync(sync)
            case .startBuild(let start):
                return .ask(.with {
                    $0.askID = start.askID; $0.projectID = start.projectID; $0.agent = start.agent
                    $0.door = "x_post"; $0.sourceID = start.xPostID
                    $0.state = "starting"; $0.createdMs = 10
                })
            default: return nil
            }
        }
    }

    @MainActor func install(in app: AppModel) async throws {
        var record = try #require(app.hosts["rec-box"]?.record)
        record.id = link.kind
        record.name = name
        record.shortName = name
        record.firstHostID = link.hostID
        app.dialer = { _ in link }
        try await app.addHost(record)
        try await a35Until("paired \(name)") {
            app.hosts[link.kind]?.state.epoch != nil && LiveMachineTarget.resolve(link.kind, in: app)?.welcome == link.hostID
        }
        app.hosts[link.kind]?.work.projects = [.with {
            $0.projectID = "repo-\(name)"; $0.name = "Notes"; $0.createdMs = 7; $0.kind = .git
        }]
        app.hosts[link.kind]?.work.agents = [.with { $0.agentID = "codex"; $0.name = "Codex"; $0.kind = .codex }]
    }

    var commands: [BNCommand.OneOf_Body] {
        get async {
            await link.wire.commands.compactMap {
                switch $0.command.body {
                case .listXPosts, .syncX, .readXMedia, .markXPost, .listAsks, .startBuild: $0.command.body
                default: nil
                }
            }
        }
    }
}

@MainActor @Test func a4606_selectsTheLocalCopyThenBuildsOnlyOnSeparateStart() async throws {
    try await withFixApp { app, _ in
        try await a35Until("initial Mac") { app.hosts["rec-box"]?.state.epoch != nil }
        let cabin = A4606Mac(name: "Cabin", link: A3997Fixture(kind: "rec-box"))
        let studio = A4606Mac(name: "Studio", link: A3997Fixture(kind: "studio-mac"))
        try await cabin.install(in: app)
        try await studio.install(in: app)
        let defaults = MemoryDefaults()
        let model = DashboardModel(style: StyleModel(defaults: defaults), defaults: defaults)
        model.registeredApp = { [weak app] in app }
        DashboardCommands.register(.controllers(work: app.work, chat: app.chat), for: model)
        model.page = .ideas
        let ideas = DashboardIdeas.of(model)
        let asks = DashboardAsks.of(model)
        asks.defaults = defaults
        asks.chatChoices = { _, _ in ("", "") }
        let x = DashboardX.of(model)
        @MainActor func refresh() async throws {
            x.refresh(again: true)
            try await a35Until("two bookmark lists and syncs") { !x.isLoading && x.hosts.count == 2 }
        }
        @MainActor func menu() -> DashboardXSourceChoice? {
            guard case .post(let front) = ideas.frontItem else { return nil }
            return DashboardXSourceChoice(front, in: ideas)
        }
        await cabin.answer([a4606Post("Original")])
        await studio.answer([a4606Post("Second")])
        try await refresh()
        ideas.pickPost(cabin.key)
        let original = try #require(ideas.frontItem)
        var draft = asks.draft(for: original)
        draft.note = "Keep here"
        let beforeCabin = await cabin.commands
        let beforeStudio = await studio.commands
        let held = try #require(menu())
        #expect(held.current.name == "Cabin")
        #expect(Set(held.copies.map(\.name)) == ["Cabin", "Studio"])
        ideas.search("Original")
        #expect(menu() == nil)
        ideas.search("")
        held.pick(studio.key, in: ideas)
        #expect(ideas.selection == .post(cabin.key))
        let visit = try #require(menu())
        visit.pick(studio.key, in: ideas)
        let selected = try #require(ideas.frontItem)
        #expect(selected.id == .post(studio.key))
        if case .post(let row) = selected { #expect(row.content.text == "Second") }
        let next = asks.draft(for: selected)
        #expect(next.projectID == "repo-Studio" && next.note.isEmpty && next.askID != draft.askID)
        #expect(asks.builds.isEmpty)
        #expect(await cabin.commands == beforeCabin)
        #expect(await studio.commands == beforeStudio)

        asks.start(next)
        try await a35Until("the chosen Mac starts") { asks.builds[selected.id] == .started(project: "Notes") }
        let receipt = try #require(asks.receipt(for: selected.id))
        let after = await studio.commands
        #expect(after.count == beforeStudio.count + 1)
        guard case .startBuild(let start) = after.last else { Issue.record("Missing Start"); return }
        #expect(start.xPostID == "101" && start.projectID == next.projectID && start.askID == next.askID)
        let back = try #require(menu())
        back.pick(cabin.key, in: ideas)
        #expect(ideas.frontItem == original)
        #expect(asks.receipt(for: original.id) == nil)
        visit.pick(studio.key, in: ideas)
        #expect(ideas.selection == .post(cabin.key))
        let again = try #require(menu())
        again.pick(studio.key, in: ideas)
        receipt.open()
        #expect(asks.receipt(for: selected.id) != nil)
        #expect(await studio.commands == after)
        #expect(await cabin.commands == beforeCabin)

        ideas.pickPost(cabin.key)
        let beforeRefresh = try #require(menu())
        try await refresh()
        beforeRefresh.pick(studio.key, in: ideas)
        #expect(ideas.selection == .post(cabin.key))
        let beforeEdit = try #require(menu())
        await studio.answer([a4606Post("Edited")])
        try await refresh()
        beforeEdit.pick(studio.key, in: ideas)
        #expect(ideas.selection == .post(cabin.key))
        #expect(x.row(studio.key)?.content.text == "Edited")
        await studio.answer([a4606Post("Edited")], changedAccount: true)
        try await refresh()
        #expect(menu() == nil)
        await studio.answer([a4606Post("Edited")])
        try await refresh()
        let beforeReplacement = try #require(menu())
        let replacement = A4606Mac(name: studio.name, link: A3997Fixture(kind: studio.link.kind))
        try await replacement.install(in: app)
        #expect(menu() == nil)
        beforeReplacement.pick(studio.key, in: ideas)
        #expect(ideas.selection == .post(cabin.key))
        #expect(await replacement.commands.isEmpty)
    }
}
