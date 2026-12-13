import BastionKit
import Foundation

// Card A3011. The sample of Chief's screens on the phone, for the pictures
// and the tests: the host of `ChiefSamples` (A3000) folded as the app folds
// it, with a third thread, and drawn through the root's own functions, so a
// picture shows what the app would. The clock is pinned to the sample's
// moment: the held message has 3 s left, the failed one ended 20 s ago.

enum PhoneChiefSample {
    /// The moment of the sample: 2:23 PM on 12 November 2026, in UTC.
    static let now = Date(timeIntervalSince1970: Double(ChiefSamples.nowMs) / 1000)
    static let recordID = "home"

    /// A third thread, older and idle: the list holds three.
    static let shipThreadID = "chat-chief-ship"

    /// What the app holds of the sample host once it folded its snapshot
    /// and the failed action that follows it.
    static let work: WorkState = {
        var snapshot = BNHostSnapshot()
        var organization = BNOrganization()
        organization.organizationID = "org-personal"
        organization.name = PhoneSample.organization
        snapshot.organizations = [organization]
        let host = ChiefSampleHost(nowMs: ChiefSamples.nowMs, organizationID: organization.organizationID, opened: true)
        host.fill(&snapshot)
        var ship = BNChat()
        ship.chatID = shipThreadID
        ship.workspaceID = ChiefSamples.workspaceID
        ship.agent = "claude"
        ship.title = "Is the phone PR ready to merge?"
        ship.state = .idle
        ship.createdMs = ChiefSamples.nowMs - 5 * 3_600_000
        ship.activeMs = ChiefSamples.nowMs - 3 * 3_600_000
        snapshot.chats.append(ship)
        var reset = BNHostMessage()
        reset.resumeReset.handle = 1
        reset.resumeReset.host.snapshot = snapshot
        var work = WorkState()
        WorkStore.reduce(&work, reset)
        for case .chiefActionUpserted(let action) in host.afterSnapshot { work.chief.fold(action) }
        return work
    }()

    // MARK: The tab

    /// The tab with its three threads, newest first.
    @MainActor static var tab: ChiefTabValues {
        ChiefTabValues(hosts: [host(threads: work.chiefThreads)], host: .home)
    }

    /// The tab of a Mac where Chief is open and has no thread yet.
    @MainActor static var emptyTab: ChiefTabValues {
        ChiefTabValues(hosts: [host(threads: [])], host: .home)
    }

    /// The tab with one thread: still a list, the owner picks.
    @MainActor static var oneThreadTab: ChiefTabValues {
        ChiefTabValues(hosts: [host(threads: Array(work.chiefThreads.prefix(1)))], host: .home)
    }

    @MainActor static func host(threads: [BNChat], phase: ChiefTabPhase = .ready) -> ChiefTabHost {
        ChiefTabHost(
            recordID: recordID, machine: .home, phase: phase,
            threads: threads.map { PhoneRoot.chiefThreadRow($0, in: work, facts: [:], now: now) })
    }

    // MARK: A thread

    /// The thread "Get the login fix moving": the owner's ask, Chief's
    /// reads and answer, and a wake of Bastion folded to its first event.
    /// Its strip: the held message to beijing, the draft for tokyo, and the
    /// plan that Chief changed, which waits for the owner's yes.
    @MainActor static var threadChat: ChatValues {
        let chief = work.chief
        let rows = chief.held(ofThread: ChiefSamples.threadID).map { ChiefStripRow.row($0, inItsChat: false) }
            + chief.drafts(ofThread: ChiefSamples.threadID).map { ChiefStripRow.row($0, inItsChat: false) }
            + chief.plans(ofThread: ChiefSamples.threadID).filter(PlanWords.waitsForYes).map(ChiefStripRow.row)
        var values = ChatValues(
            workspace: chiefWorkspace,
            tabs: work.chiefThreads.map { chat in
                PhoneChatTab(
                    id: chat.chatID, title: chat.title, state: PhoneAgentState(PhoneRoot.dot(of: chat, facts: [:])),
                    selected: chat.chatID == ChiefSamples.threadID)
            },
            blocks: threadBlocks, model: "Opus 5.5", effort: "High", catchingUp: false, chatID: ChiefSamples.threadID, running: true,
            hasOlder: false, loadingOlder: false)
        values.thread = true
        values.strip = rows
        return values
    }

    /// The same thread with every row that its strip can hold: the held
    /// message, the draft, the start that failed 20 s ago and both plans.
    @MainActor static var fullStripChat: ChatValues {
        var values = threadChat
        values.strip = ChiefStripRow.thread(work.chief, threadID: ChiefSamples.threadID, nowMs: ChiefSamples.nowMs)
        return values
    }

    static var chiefWorkspace: PhoneWorkspace {
        PhoneWorkspace(
            id: ChiefSamples.workspaceID, name: "Chief", branch: "", folder: "chief", group: .inProgress, state: .working, detail: "",
            ageSeconds: 2, added: 0, removed: 0, machine: .home, created: 0)
    }

    static let wake = PhoneAuthored.of(
        .bastion, time: "2:22 PM",
        text: """
            From Bastion, not from the owner:

            → Bastion / beijing / Fix the login: the turn ended. Stage Building, next: run the login tests. "2 of 14 login tests fail on the redirect."
            → fitfight / lisbon: the new chat failed: The workspace lisbon is archived.
            → Bastion / tokyo / Billing page: the turn ended. Stage Building.
            """, thread: true)

    static var threadBlocks: [PhoneChatEntry] {
        [
            PhoneChatEntry(
                id: "chief-owner-1",
                block: .owner(
                    time: "2:19 PM",
                    text: "The login on beijing is still broken. Get it moving, and tokyo should show euros on the billing page.")),
            PhoneChatEntry(id: "chief-read-1", block: .tool(title: "Read the overview", status: "done")),
            PhoneChatEntry(id: "chief-read-2", block: .tool(title: "Read the chat Fix the login", status: "done")),
            PhoneChatEntry(
                id: "chief-answer-1",
                block: .agentText([
                    .plain("beijing stopped on 2 failing login tests. I asked it to run them again and paste what fails: that message waits "),
                    .bold("5 seconds"), .plain(" before it goes, so you can undo it."),
                ])),
            PhoneChatEntry(
                id: "chief-answer-2",
                block: .agentText([
                    .plain("You steer tokyo, so I wrote a draft for its Billing page chat. It waits above, for your Send."),
                ])),
            PhoneChatEntry(id: "chief-end-1", block: .turnEnd(["Opus 5.5", "2:20 PM", "38s"])),
            PhoneChatEntry(id: "chief-wake-1", block: .authored(wake)),
            PhoneChatEntry(id: "chief-read-3", block: .tool(title: "Read the chat Fix the login", status: "done")),
            PhoneChatEntry(
                id: "chief-answer-3",
                block: .agentText([
                    .plain("The two tests fail on the redirect after sign-in. I added a lane for the new-device warning to the plan "),
                    .bold("After the login fix"), .plain(": it waits for your yes."),
                ])),
        ]
    }

    // MARK: A chat with a draft of Chief

    /// tokyo, at "Chief drafts": a prompt of Chief and one of the command
    /// line in its list, and Chief's draft for it above its message box.
    static var draftsChat: ChatValues {
        var values = ChatValues(
            workspace: tokyo,
            tabs: [
                PhoneChatTab(id: ChiefSamples.draftedChatID, title: "Billing page", state: .unread, selected: true),
                PhoneChatTab(id: "chat-tokyo-tests", title: "Billing tests", state: .idle, selected: false),
            ],
            blocks: draftsBlocks, model: "Sonnet 4.6", effort: "Medium", catchingUp: false, chatID: ChiefSamples.draftedChatID,
            running: false, hasOlder: false, loadingOlder: false)
        values.level = .chiefDrafts
        values.strip = ChiefStripRow.drafts(forChat: ChiefSamples.draftedChatID, in: draftsWork)
        return values
    }

    /// The draft row of `draftsChat`, for the picture of a draft in the message box.
    static var draftRow: ChiefStripRow? { draftsChat.strip.first }

    static let tokyo = PhoneWorkspace(
        id: ChiefSamples.draftedWorkspaceID, name: "tokyo", branch: "bern/billing-euros", folder: "tokyo", group: .inProgress, state: .unread,
        detail: "Unread", ageSeconds: 4 * 60, added: 46, removed: 12, machine: .home, created: 20, level: .chiefDrafts)

    /// The sample host with tokyo listed at "Chief drafts", and its chat.
    static let draftsWork: WorkState = {
        var work = PhoneChiefSample.work
        var space = BNWorkspace()
        space.workspaceID = ChiefSamples.draftedWorkspaceID
        space.projectID = ChiefSamples.workProjectID
        space.name = "tokyo"
        space.state = .ready
        space.level = .chiefDrafts
        work.workspaces.append(space)
        var chat = BNChat()
        chat.chatID = ChiefSamples.draftedChatID
        chat.workspaceID = ChiefSamples.draftedWorkspaceID
        chat.title = "Billing page"
        work.chats.append(chat)
        return work
    }()

    static var draftsBlocks: [PhoneChatEntry] {
        [
            PhoneChatEntry(
                id: "tokyo-chief-1",
                block: .authored(
                    .of(
                        .chief, time: "2:02 PM",
                        text: """
                            From Chief, the owner's main agent, for the owner:

                            Find where the billing page formats money. Done is: the list, with nothing changed.
                            """, thread: false))),
            PhoneChatEntry(
                id: "tokyo-answer-1",
                block: .agentList([
                    [.plain("The three totals in "), .file(name: "BillingPage.tsx", line: 42), .plain(".")],
                    [.code("formatMoney"), .plain(" in "), .file(name: "money.ts", line: 8), .plain(", which they call.")],
                ])),
            PhoneChatEntry(id: "tokyo-end-1", block: .turnEnd(["Sonnet 4.6", "2:03 PM", "21s"])),
            PhoneChatEntry(
                id: "tokyo-cli-1",
                block: .authored(
                    .of(
                        .cli, time: "2:11 PM",
                        text: """
                            From the bastion command line, not from the app:

                            Run the billing tests.
                            """, thread: false))),
            PhoneChatEntry(id: "tokyo-answer-2", block: .agentText([.plain("31 tests pass. None covers the rounding of a total.")])),
        ]
    }

    // MARK: The level

    /// "IDE rebuild", which Chief steers, with its chat.
    static var steeredChat: ChatValues {
        var workspace = PhoneSample.workspaces.first { $0.id == "ws-ide" } ?? PhoneSample.chatWorkspace
        workspace.level = .chiefSteers
        var values = ChatValues.sample
        values.workspace = workspace
        values.tabs = [PhoneChatTab(id: "tab-scoring", title: "Scoring tests", state: .working, selected: true)]
        values.blocks = PhoneChatSample.blocks.filter { if case .approval = $0.block { false } else { true } }
        values.chatID = "tab-scoring"
        values.level = .chiefSteers
        return values
    }

    static var levelSheet: LevelSheetValues {
        LevelSheetValues(workspace: steeredChat.workspace.name, level: .chiefSteers)
    }

    // MARK: Who wrote a prompt

    /// One prompt of each of the six authors, as the chat draws them.
    static var authors: [PhoneChatEntry] {
        let texts: [(PromptAuthor, String)] = [
            (.owner, "Is the phone PR ready to merge?"),
            (.chief, "From Chief, the owner's main agent, for the owner:\n\nRun the login tests again and paste what fails."),
            (.bastion, "From Bastion, not from the owner:\n\nThe plan Ten things from the walk asks this lane to start: Fix \"Recieve\"."),
            (.cli, "From the bastion command line, not from the app:\n\nRun the billing tests and paste the summary."),
            (.agent, "Read the three files that format money and say which one rounds."),
            (
                .voice,
                "From the owner, by voice. His own words, as the ears heard them:\n\n```\nTell beijing to try the login again, and ping me when it's green.\n```\n\nThe voice agent's message (its reading of them, not his words):\n\n```\nRetry the login tests on beijing; tell the owner when they pass.\n```"
            ),
        ]
        return texts.enumerated().map { index, item in
            let (author, text) = item
            let block: PhoneBlock =
                author == .owner ? .owner(time: "2:0\(index) PM", text: text) : .authored(.of(author, time: "2:0\(index) PM", text: text, thread: true))
            return PhoneChatEntry(id: "author-\(author.word.isEmpty ? "owner" : author.word)", block: block)
        }
    }
}
