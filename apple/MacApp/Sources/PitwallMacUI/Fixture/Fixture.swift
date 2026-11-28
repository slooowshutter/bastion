import AppKit
import PitwallKit

/// The sample data of the fixture mode: the app with no engine, for
/// screenshots and for a look by a person (ARCHITECTURE.md section 10,
/// "Agents verify their own UI work").
public enum Fixture {
    /// The model of `Resources/Fixtures/fixture.json`.
    public static func shellModel() throws -> ShellModel {
        let url = try resource("fixture", "json")
        return try JSONDecoder().decode(ShellModel.self, from: Data(contentsOf: url))
    }

    /// The bytes of a terminal recording and its size in cells.
    public static func recording(_ name: String) throws -> (bytes: Data, cols: Int, rows: Int) {
        struct Meta: Decodable {
            var cols: Int
            var rows: Int
        }
        let meta = try JSONDecoder().decode(Meta.self, from: Data(contentsOf: resource(name, "json")))
        return (try Data(contentsOf: resource(name, "bin")), meta.cols, meta.rows)
    }

    public struct Missing: Error, CustomStringConvertible {
        public var name: String
        public var description: String { "no fixture file \(name)" }
    }

    static func resource(_ name: String, _ ext: String) throws -> URL {
        guard let url = Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Fixtures") else {
            throw Missing(name: "\(name).\(ext)")
        }
        return url
    }
}

// Card A16. The sample data of part 2: two organizations, three projects and
// five workspaces in different states, on the host "home" of `fixture.json`.

extension Fixture {
    /// The host of `fixture.json` that has the sample projects.
    public static let workHostID = "home"
    /// The sample workspace that the window shows first.
    public static let workspaceID = "w-caracas"

    /// The sample projects and workspaces.
    public static func workState() -> WorkState {
        var state = WorkState()
        state.gitLogins = [login("l1", "Personal", account: "marc-dev"), login("l2", "Fitfight", account: "fitfight-team")]
        state.organizations = [
            organization("o1", "Personal", login: "l1", created: 1),
            organization("o2", "Fitfight", login: "l2", created: 2),
        ]
        state.projects = [
            project("p-fitfight", "fitfight", organization: "o2", kind: .git),
            project("p-ide", "ide", organization: "o1", kind: .git),
            project("p-notes", "notes", organization: "o1", kind: .folder),
        ]
        state.workspaces = [
            workspace("w-caracas", project: "p-fitfight", name: "caracas", branch: "marc/caracas", state: .ready, port: 41010, created: 1),
            workspace("w-lisbon", project: "p-fitfight", name: "lisbon", branch: "marc/lisbon", state: .creating, step: .copy, created: 2),
            workspace(
                "w-osaka", project: "p-fitfight", name: "osaka", branch: "marc/osaka", state: .failed, step: .shared,
                error: "git tracks data/cache", created: 3),
            workspace("w-nairobi", project: "p-ide", name: "nairobi", branch: "nairobi", state: .ready, port: 41020, created: 4),
            workspace("w-notes", project: "p-notes", name: "notes", branch: "", state: .ready, created: 5),
        ]
        return state
    }

    private static func login(_ id: String, _ name: String, account: String) -> PWGitLogin {
        var login = PWGitLogin()
        login.gitLoginID = id
        login.name = name
        login.account = account
        login.state = .loggedIn
        return login
    }

    private static func organization(_ id: String, _ name: String, login: String, created: UInt64) -> PWOrganization {
        var organization = PWOrganization()
        organization.organizationID = id
        organization.name = name
        organization.gitLoginID = login
        organization.createdMs = created
        if id == "o2" {
            organization.gitName = "Marc"
            organization.gitEmail = "marc@fitfight.example"
            organization.accounts = [("claude", "Claude Max 1"), ("claude", "Claude Max 2"), ("codex", "Codex Pro")].enumerated().map { index, pair in
                var account = PWAgentAccount()
                account.accountID = "a\(index + 1)"
                account.agent = pair.0
                account.name = pair.1
                return account
            }
        }
        return organization
    }

    private static func project(_ id: String, _ name: String, organization: String, kind: PWProjectKind) -> PWProject {
        var project = PWProject()
        project.projectID = id
        project.name = name
        project.folderName = name
        project.organizationID = organization
        project.kind = kind
        project.settings.baseBranch = "main"
        project.settings.copyList = [".env*"]
        if id == "p-fitfight" {
            project.settings.copyList = [".env*", "config/local.json"]
            project.settings.sharedFolders = ["data/cache"]
            project.settings.setupCommand = "npm install"
            project.settings.rebuildable = ["dist"]
            project.settingsSource = .file
            project.setupApproved = true
            project.branchPrefix = "marc/"
            // A GitHub origin: the branch can have a pull request (part 6).
            project.originURL = "https://github.com/fitfight/fitfight.git"
        } else {
            project.settingsSource = .engine
        }
        return project
    }

    private static func workspace(
        _ id: String, project: String, name: String, branch: String, state: PWWorkspaceState, step: PWWorkspaceStep = .setup,
        error: String = "", port: UInt32 = 0, created: UInt64
    ) -> PWWorkspace {
        var workspace = PWWorkspace()
        workspace.workspaceID = id
        workspace.projectID = project
        workspace.name = name
        workspace.branch = branch
        workspace.state = state
        workspace.step = step
        if !error.isEmpty {
            workspace.error.message = error
        }
        workspace.portBase = port
        workspace.createdMs = created
        return workspace
    }

    /// The sheet "Add a project" as the host "home" would fill it.
    static func addProjectModel(_ state: WorkState) -> AddProjectModel {
        var model = AddProjectModel()
        model.organizations = state.organizations
        model.organizationID = "o2"
        model.logins = state.gitLogins
        model.loginID = "l2"
        var list = PWFolderList()
        list.crumbs = ["Users", "marc", "Code"]
        list.folderToken = "code"
        list.parentToken = "home"
        list.entries = [
            ("fitfight", true, true), ("ide", true, true), ("notes", false, true), ("pitwall-site", true, false), ("scratch", false, false),
        ].map { name, isGit, isProject in
            var entry = PWFolderEntry()
            entry.folderToken = "folder-\(name)"
            entry.name = name
            entry.isGit = isGit
            entry.isProject = isProject
            return entry
        }
        model.picker.show(list)
        model.picker.selectedToken = "folder-pitwall-site"
        return model
    }
}

// Card A23. The sample data of design 15: eleven workspaces whose agents are
// in every state, the three chats of "Standings tie-break", and the two
// terminals of the Terminal drawer (`design/explorer/app/test/ide/shared/data.ts`).

extension Fixture {
    /// The workspace of the reference chat (`ChatSamples.reference()`).
    public static let chatWorkspaceID = "ws-standings"
    /// The three chats of that workspace, in the order of their tabs.
    public static let chatIDs = ["chat-tie-rule", "chat-review", "chat-badge"]

    /// The projects and workspaces of design 15, with the chats of each
    /// workspace. The rail shows three groups, of 6, 2 and 3 workspaces.
    public static func chatWorkState() -> WorkState {
        var state = WorkState()
        state.gitLogins = [login("l1", "Personal", account: "marc-dev"), login("l2", "Fitfight", account: "fitfight-team")]
        state.organizations = [
            organization("o2", "Fitfight", login: "l2", created: 1),
            organization("o1", "Personal", login: "l1", created: 2),
            organization("o3", "Amman", login: "l1", created: 3),
        ]
        state.projects = [
            project("p-fitfight", "fitfight", organization: "o2", kind: .git),
            project("p-pitlane", "pitlane", organization: "o2", kind: .git),
            project("p-ide", "ide", organization: "o1", kind: .git),
            project("p-voice", "voice-agent", organization: "o3", kind: .git),
        ]
        // Name, branch, project, and the state of the agent of its one chat.
        let rows: [(String, String, String, String, AgentDot)] = [
            (chatWorkspaceID, "Standings tie-break", "bern/standings-tie-break", "p-fitfight", .needsYou),
            ("ws-ide-rebuild", "Conductor IDE rebuild", "bern/conductor-ide-rebuild", "p-fitfight", .working),
            ("ws-voice-calls", "Voice agent call architecture", "bern/voice-agent-call-architecture", "p-fitfight", .unread),
            ("ws-strava", "Strava TOS workaround", "bern/strava-tos", "p-fitfight", .working),
            ("ws-f1", "F1 realtime dashboard", "bern/f1-realtime", "p-pitlane", .idle),
            ("ws-scaleway", "Scaleway auto scaling database", "bern/scaleway-autoscale", "p-pitlane", .error),
            ("ws-admin", "Admin charts", "bern/admin-charts", "p-ide", .idle),
            ("ws-images", "Group image sizes", "bern/group-image-sizes", "p-ide", .unread),
            ("ws-glossary", "Police Nationale glossary", "amman-v2/glossary", "p-voice", .idle),
            ("ws-cap", "50+ people challenge", "bern/remove-member-cap", "p-voice", .idle),
            ("ws-blend", "Blend replacement", "bern/blend-replacement", "p-voice", .idle),
        ]
        for (index, row) in rows.enumerated() {
            // The list shows the newest first, so the first row is the newest.
            state.workspaces.append(
                workspace(
                    row.0, project: row.3, name: row.1, branch: row.2, state: .ready, port: UInt32(41010 + 10 * index),
                    created: UInt64(rows.count - index)))
            guard row.0 != chatWorkspaceID else { continue }
            state.chats.append(chat("chat-\(row.0)", workspace: row.0, title: row.1, created: 1, agent: row.4))
        }
        // Two archived workspaces, for the group "Archived" of the list
        // (design 15, lines 218 to 250).
        for (id, name, days) in [("ws-onboarding", "Onboarding copy", UInt64(3)), ("ws-push-tokens", "Push token cleanup", 40)] {
            var archived = workspace(id, project: "p-fitfight", name: name, branch: "bern/\(id.dropFirst(3))", state: .archived, created: 0)
            archived.archivedMs = 1_794_493_380_000 - days * 86_400_000
            state.workspaces.append(archived)
        }
        // Part 5: the registry of agents of the host (card A42): the agent
        // chip of each chat, and the menu of the arrow after "+".
        state.agents = AgentSamples.agents
        let reference = ChatSamples.reference()
        var first = reference.chat
        first.lastSeq = reference.lastSeq
        first.pendingApprovals = UInt32(reference.approvals.count)
        state.chats.append(first)
        state.chats.append(chat(chatIDs[1], workspace: chatWorkspaceID, title: "Review before merge", created: first.createdMs + 1, agent: .working))
        state.chats.append(chat(chatIDs[2], workspace: chatWorkspaceID, title: "Tie badge copy", created: first.createdMs + 2, agent: .idle))
        return state
    }

    /// The sample state of the chats that the fixture can show or whose
    /// last turn failed.
    public static func chatStates() -> [String: ChatState] {
        var states = [chatIDs[0]: ChatSamples.reference()]
        states[chatIDs[1]] = review()
        var badge = ChatState()
        badge.chat = chat(chatIDs[2], workspace: chatWorkspaceID, title: "Tie badge copy", created: 3, agent: .idle)
        states[chatIDs[2]] = badge
        // The last turn of this chat failed: its workspace has the error dot.
        var failed = ChatState()
        failed.chat = chat("chat-ws-scaleway", workspace: "ws-scaleway", title: "Scaleway auto scaling database", created: 1, agent: .idle)
        var turn = ChatTurn()
        var completed = PWTurnCompleted()
        completed.status = .failed
        turn.completed = completed
        failed.entries = [ChatEntry(id: "turn-t1", turnID: "t1", tsMs: 1, body: .turn(turn))]
        states["chat-ws-scaleway"] = failed
        return states
    }

    /// The nested chat of `addNestedSample`.
    public static let nestedChatID = "chat-nested"
    /// The engine question of `addNestedSample`.
    public static let engineRequestID = "hub-notion-1"

    /// Card F2A (CONTRACTS-4.md 11.5, 11.6): in turn `t2` of "Tie-break
    /// rule", the agent called `run_agent`, which made the nested chat
    /// "Check the tie-break tests" (its `nested_run` event), and then waits
    /// on an engine question for the tool `search` of the server `notion`.
    /// Both come after the last row of the chat, so the window shows them
    /// with the end of the chat. The nested chat is a chat of the
    /// workspace: its tab sits right after its parent.
    static func addNestedSample(_ work: inout WorkState, _ chats: inout [String: ChatState]) {
        guard var parent = chats[chatIDs[0]], let index = work.chats.firstIndex(where: { $0.chatID == chatIDs[0] }) else { return }
        let last = parent.entries.map(\.tsMs).max() ?? parent.chat.activeMs
        var seq = parent.lastSeq
        func stored(_ body: PWAgentEvent.OneOf_Body, after ms: UInt64) {
            seq += 1
            var event = PWAgentEvent()
            event.seq = seq
            event.tsMs = last + ms
            event.turnID = "t2"
            event.body = body
            ChatStore.apply(&parent, event)
        }

        var child = chat(nestedChatID, workspace: chatWorkspaceID, title: "Check the tie-break tests", created: last + 2_000, agent: .idle)
        child.parentChatID = chatIDs[0]
        child.model = "sonnet"
        work.chats.append(child)
        var childState = ChatState()
        childState.chat = child
        chats[nestedChatID] = childState

        var run = PWNestedRun()
        run.chatID = child.chatID
        run.agent = child.agent
        run.model = child.model
        run.title = child.title
        stored(.nestedRun(run), after: 2_000)

        var question = PWApprovalRequested()
        question.requestID = engineRequestID
        question.toolName = "mcp__pitwall__notion__search"
        question.title = "notion: search"
        question.description_p = "Search the pages and databases of the workspace."
        question.inputJson = #"{"query":"tie-break rule"}"#
        question.options = [.allowOnce, .allowAlways, .deny]
        question.server = "notion"
        stored(.approvalRequested(question), after: 4_000)
        chats[chatIDs[0]] = parent

        // The question is the newest event of the parent: it stays the
        // chat that the window shows first.
        work.chats[index].activeMs = last + 4_000
        work.chats[index].lastSeq = parent.lastSeq
        work.chats[index].pendingApprovals = UInt32(parent.approvals.count)
    }

    /// Card A42 (CONTRACTS-5.md 18): the Codex chat and the OpenCode chat of
    /// `AgentSamples`, each waiting for an approval, join the workspace of
    /// the reference chat. Their records and states are the samples
    /// themselves, with no second copy.
    static func addAgentSamples(_ work: inout WorkState, _ chats: inout [String: ChatState]) {
        work.chats.append(AgentSamples.codexChat)
        work.chats.append(AgentSamples.openCodeChat)
        chats[AgentSamples.codexChat.chatID] = AgentSamples.codexState()
        chats[AgentSamples.openCodeChat.chatID] = AgentSamples.openCodeState()
    }

    /// "Review before merge": the agent reads the change of the branch.
    private static func review() -> ChatState {
        var state = ChatState()
        var reset = PWSessionReset()
        reset.chat = chat(chatIDs[1], workspace: chatWorkspaceID, title: "Review before merge", created: 2, agent: .idle)
        ChatStore.reset(&state, reset)
        // 12 Nov 2026, 2:23 PM in UTC.
        let start: UInt64 = 1_794_493_380_000
        var seq: UInt64 = 0
        func stored(_ body: PWAgentEvent.OneOf_Body, item: String = "", after ms: UInt64 = 0) {
            seq += 1
            var event = PWAgentEvent()
            event.seq = seq
            event.tsMs = start + ms
            event.turnID = "t1"
            event.itemID = item
            event.body = body
            ChatStore.apply(&state, event)
        }
        func completed(_ item: PWItem) -> PWAgentEvent.OneOf_Body {
            var body = PWItemCompleted()
            body.item = item
            return .itemCompleted(body)
        }
        var started = PWTurnStarted()
        started.promptID = "p1"
        stored(.turnStarted(started))
        var block = PWPromptBlock()
        block.text = "Review the tie-break change before I merge it. Look for a case where two ranks could still jump."
        var prompt = PWItem()
        prompt.itemID = "prompt-p1"
        prompt.kind = .userMessage
        prompt.blocks = [block]
        stored(completed(prompt), item: prompt.itemID)
        var running = PWSessionStateChanged()
        running.state = .running
        stored(.sessionState(running))
        var diff = PWItem()
        diff.itemID = "tool-1"
        diff.kind = .toolCall
        diff.name = "Bash"
        diff.toolKind = .execute
        diff.title = "Read the change of the branch"
        diff.status = .completed
        diff.output = " web/lib/scoring/score-fight.ts      | 12 +++++++-----\n web/lib/scoring/score-fight.test.ts | 24 ++++++++++++++++++++++++\n 2 files changed, 31 insertions(+), 5 deletions(-)"
        stored(completed(diff), item: diff.itemID, after: 4_000)
        var text = PWItem()
        text.itemID = "text-1"
        text.kind = .assistantText
        text.text = "The rank itself is right now. I am checking the order of two members with the same total and the same `userId` prefix."
        stored(completed(text), item: text.itemID, after: 9_000)
        return state
    }

    /// A chat record whose agent is in this state, as its host would list it.
    private static func chat(_ id: String, workspace: String, title: String, created: UInt64, agent: AgentDot) -> PWChat {
        var chat = PWChat()
        chat.chatID = id
        chat.workspaceID = workspace
        chat.agent = "claude"
        chat.account = "a"
        chat.title = title
        chat.model = "opus"
        chat.effort = "xhigh"
        chat.createdMs = created
        chat.activeMs = created
        chat.state = .idle
        switch agent {
        case .needsYou:
            chat.state = .requiresAction
            chat.pendingApprovals = 1
        case .working:
            chat.state = .running
        case .unread:
            // Nothing of the fixture was seen: any event is a new one.
            chat.lastSeq = 12
        case .error, .idle:
            break
        }
        return chat
    }

    /// What the two terminals of the drawer hold, by the ID of their tab:
    /// the lines of design 15, in the colors of the sheet.
    static let terminalLines: [String: String] = {
        func color(_ hex: UInt32) -> String { "\u{1B}[38;2;\((hex >> 16) & 0xFF);\((hex >> 8) & 0xFF);\(hex & 0xFF)m" }
        let text = color(0xF4F4F5), body = color(0xD0D0D4), soft = color(0xA0A0A6), mute = color(0x6C6C73)
        let add = color(0x74D39A), del = color(0xF0766B)
        func prompt(_ machine: UInt32, _ command: String) -> String {
            "\(color(machine))standings-tie-break\(mute) git:(\(body)bern/standings-tie-break\(mute)) \(text)\(command)"
        }
        let home: UInt32 = 0x4ADE80, this: UInt32 = 0x60A5FA
        let tests = [
            prompt(home, "npm test -- lib/scoring"),
            "\(mute)> fitfight-web@0.1.0 test",
            "\(mute)> tsx --test lib/scoring/*.test.ts",
            "",
            "\(text)▶ competitionRank",
            "\(add)  ✔ tied members share a rank (0.41ms)",
            "\(add)  ✔ next rank skips tied places (0.12ms)",
            "\(text)▶ scoreFight",
            "\(add)  ✔ ties sort by user id (0.88ms)",
            "\(add)  ✔ goal is hit at exactly the goal (0.10ms)",
            "\(add)  ✔ synced today uses the member time zone (1.92ms)",
            "",
            "\(soft)ℹ tests 14",
            "\(add)ℹ pass 14",
            "\(soft)ℹ fail 0",
            "\(mute)ℹ duration_ms 412",
            prompt(home, ""),
        ]
        let zsh = [
            prompt(this, "git status --short"),
            "\(soft) M web/app/api/v1/fights/[id]/standings/route.ts",
            "\(soft) M web/lib/scoring/score-fight.test.ts",
            "\(soft) M web/lib/scoring/score-fight.ts",
            prompt(this, "curl -s home-mac:3000/api/v1/fights/duel/standings | jq '.standings[0]'"),
            "\(del)curl: (7) Failed to connect to home-mac port 3000: Connection refused",
            prompt(this, ""),
        ]
        return ["t-tests": tests.joined(separator: "\r\n"), "t-zsh": zsh.joined(separator: "\r\n")]
    }()
}

// Card A35. The sample of the review of "Standings tie-break": the files,
// the changes and the checks of design 15 (`v15-drawer-files.png`,
// `v15-drawer-changes.png`, `v15-drawer-checks.png`).

extension Fixture {
    /// The file that the Files drawer shows as open, and whose diff shows.
    public static let reviewFile = "web/lib/scoring/score-fight.ts"

    public static func reviewSample() -> ReviewSample {
        var sample = ReviewSample()
        let files: [(String, FileState)] = [
            (".github/workflows/ci.yml", .clean), ("AGENTS.md", .clean), ("FitFight/App.swift", .clean), ("docs/README.md", .clean),
            ("supabase/config.toml", .clean), (envSample, .clean), (envLocal, .ignored), ("web/app/api/v1/fights/[id]/standings/route.ts", .modified),
            ("web/lib/http.ts", .clean),
            ("web/lib/scoring/civil-day.ts", .clean), ("web/lib/scoring/score-fight.test.ts", .modified), (reviewFile, .modified),
            ("web/lib/supabase/client.ts", .clean), ("web/lib/types/database.ts", .clean), ("web/package.json", .clean),
        ]
        sample.listing.items = files.map { FileItem(path: $0.0, state: $0.1) }
        sample.expanded = [
            "web", "web/app", "web/app/api", "web/app/api/v1", "web/app/api/v1/fights", "web/app/api/v1/fights/[id]",
            "web/app/api/v1/fights/[id]/standings", "web/lib", "web/lib/scoring", "web/lib/types",
        ]
        sample.files[reviewFile] = reviewFileText
        sample.files[envLocal] = envLocalText
        sample.files[envSample] = envSampleText
        sample.searchFiles = searchFiles
        sample.openFile = reviewFile
        sample.selectedChange = reviewFile

        sample.diff.base = "origin/main"
        sample.diff.added = 32
        sample.diff.removed = 4
        // In the order of the host: by path.
        sample.diff.files = [
            ("web/app/api/v1/fights/[id]/standings/route.ts", 2, 1), ("web/lib/scoring/score-fight.test.ts", 18, 0), (reviewFile, 12, 3),
        ].map { path, added, removed in
            var entry = PWDiffEntry()
            entry.path = path
            entry.status = .modified
            entry.added = UInt32(added)
            entry.removed = UInt32(removed)
            return entry
        }
        sample.fileDiffs[reviewFile] = reviewDiff
        sample.fileDiffs["web/lib/scoring/score-fight.test.ts"] = [
            "@@ -3,3 +3,6 @@ import { competitionRank } from \"./score-fight\";",
            " test(\"tied members share a rank\", () => {",
            "+    assert.equal(competitionRank(9000, [9000, 9000, 7000]), 1);",
            "+});",
            "+test(\"next rank skips tied places\", () => {",
            "     assert.equal(competitionRank(7000, [9000, 9000, 7000]), 3);",
            " });",
        ].joined(separator: "\n")
        sample.fileDiffs["web/app/api/v1/fights/[id]/standings/route.ts"] = [
            "@@ -17,4 +17,5 @@ export async function GET(request: Request) {",
            "     rank: row.rank,",
            "-    total: row.total,",
            "+    total: row.total,",
            "+    tied: row.tiedWith,",
            " }));",
        ].joined(separator: "\n")

        sample.git.branch = "bern/standings-tie-break"
        sample.git.ahead = 2
        // Card A28c: the three modified files of the Files drawer (and of
        // the terminal's `git status`), so the header offers "Commit and push".
        sample.git.uncommitted = 3
        var pullRequest = PWPullRequest()
        pullRequest.number = 412
        pullRequest.url = "https://github.com/fitfight/fitfight/pull/412"
        pullRequest.state = .open
        pullRequest.checks = [
            ("Bugbot review", PWCheckState.skipped), ("Database tests", .passed), ("Typecheck", .passed), ("Web tests", .passed),
            ("iOS simulator build", .pending),
        ].map { name, state in
            var check = PWCheck()
            check.name = name
            check.state = state
            check.url = "https://github.com/fitfight/fitfight/actions"
            return check
        }
        pullRequest.checksPassed = 3
        pullRequest.checksPending = 1
        sample.git.pullRequest = pullRequest

        return sample
    }

    /// Card A1301. The env file of the web's sample (testing-ui/app/shared/env-samples.ts), copied into the
    /// workspace by the copy list (so git ignores it), and its template. Every value is made up and says so.
    public static let envLocal = "web/.env.local"
    public static let envSample = "web/.env.example"

    static let envLocalText = #"""
        # FitFight web, on this Mac. Each workspace gets a copy (Files to copy: .env*).
        # Never commit it: .gitignore has .env*.local.

        # App
        NEXT_PUBLIC_APP_URL=http://localhost:3000
        LOG_LEVEL=debug # info in production
        CRON_SECRET=cron_FAKE-7f3c9a1e5b2d8f4a6c0e9b1d
        INVITES_PER_HOUR=40

        # Supabase, the local stack (supabase start)
        NEXT_PUBLIC_SUPABASE_URL=http://127.0.0.1:54321
        NEXT_PUBLIC_SUPABASE_ANON_KEY=eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJyb2xlIjoiYW5vbiIsImZha2UiOnRydWV9.FAKE-signature-anon-00000000
        SUPABASE_SERVICE_ROLE_KEY=eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJyb2xlIjoic2VydmljZV9yb2xlIiwiZmFrZSI6dHJ1ZX0.FAKE-signature-service-0000
        DATABASE_URL=postgresql://postgres:postgres@127.0.0.1:54322/postgres

        # Cache, rate limits and jobs
        UPSTASH_REDIS_REST_URL=https://eu1-stirring-falcon-41822.upstash.io
        UPSTASH_REDIS_REST_TOKEN=AaPeASQgFAKE00000000000000000000000000000000000000
        REDIS_URL=rediss://default:FAKEpassword0000@eu1-stirring-falcon-41822.upstash.io:6379
        QSTASH_URL=https://qstash.upstash.io
        QSTASH_TOKEN=FAKE-qstash-token-000000000000000000000000000000
        # Signs the calls QStash makes to /api/jobs. Two keys, so one can rotate.
        QSTASH_CURRENT_SIGNING_KEY=sig_FAKE-current-000000000000000000
        QSTASH_NEXT_SIGNING_KEY=sig_FAKE-next-000000000000000000000

        # Group pictures and exports
        R2_ACCOUNT_ID=FAKE0000000000000000000000000000
        R2_ACCESS_KEY_ID=FAKE0000000000000000F3QA
        R2_SECRET_ACCESS_KEY=FAKE-r2-secret-000000000000000000000000000000000
        R2_BUCKET=fitfight-group-images
        R2_PUBLIC_URL=https://images.fitfight.app

        # Raw step data and search
        MONGODB_URI=mongodb+srv://ingest:FAKEpassword@fitfight-raw.x7qpl.mongodb.net/fitfight_raw?retryWrites=true&w=majority
        QDRANT_URL=https://3f9c1a2e-7b44-4d0e-9a1d-5c2b8e6f0a13.eu-central-1-0.aws.cloud.qdrant.io:6333
        QDRANT_API_KEY=FAKE-qdrant-000000000000000000000000000
        GOOGLE_APPLICATION_CREDENTIALS=./secrets/analytics-reader.json
        BIGQUERY_DATASET=fitfight_analytics

        # AI coach
        OPENAI_API_KEY=sk-proj-FAKE-000000000000000000000000000000000000000
        OPENAI_MODEL=gpt-5-mini
        ANTHROPIC_API_KEY=sk-ant-api03-FAKE-0000000000000000000000000000000

        # Strava
        STRAVA_CLIENT_ID=118204
        STRAVA_CLIENT_SECRET=FAKE00000000000000000000000000000000000ab
        STRAVA_WEBHOOK_VERIFY_TOKEN=fitfight-local

        # Payments, test mode
        STRIPE_SECRET_KEY=sk_test_FAKE-51PqRs-000000000000000000000000000000000
        NEXT_PUBLIC_STRIPE_PUBLISHABLE_KEY=pk_test_FAKE-51PqRs-0000000000000000000000000000000
        # STRIPE_WEBHOOK_SECRET=whsec_FAKE-000000000000000000000000000 # only with stripe listen

        # Push to the iPhone app
        APNS_KEY_ID=FAKE7Q2K9M
        APNS_TEAM_ID=FAKE4R8T2N
        APNS_PRIVATE_KEY="-----BEGIN PRIVATE KEY-----
        MIGTAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBHkwdwIBAQQgFAKEFAKEFAKEFAKE
        FAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKEoAoGCCqGSM49AwEHoUQDQgAEFAKEFAKE
        FAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKE
        -----END PRIVATE KEY-----"

        # Product analytics and errors
        NEXT_PUBLIC_POSTHOG_KEY=phc_FAKE000000000000000000000000000000000000
        NEXT_PUBLIC_POSTHOG_HOST=https://eu.i.posthog.com
        SENTRY_DSN=https://FAKE0000000000000000000000000000@o4508123.ingest.de.sentry.io/4508124
        SENTRY_AUTH_TOKEN=sntrys_FAKE-000000000000000000000000000

        # To try the app on the phone over Wi-Fi. Set again, so this one wins.
        NEXT_PUBLIC_APP_URL=http://fitfight.local:3000

        """#

    static let envSampleText = #"""
        # FitFight web: every variable the app reads. Copy it to .env.local and fill it in.
        # Placeholders only. Never a real key in this file.

        # App
        NEXT_PUBLIC_APP_URL=http://localhost:3000
        LOG_LEVEL=info
        CRON_SECRET=
        INVITES_PER_HOUR=40

        # Supabase: supabase start prints these
        NEXT_PUBLIC_SUPABASE_URL=http://127.0.0.1:54321
        NEXT_PUBLIC_SUPABASE_ANON_KEY=
        SUPABASE_SERVICE_ROLE_KEY=
        DATABASE_URL=postgresql://postgres:postgres@127.0.0.1:54322/postgres

        # Cache, rate limits and jobs (Upstash console)
        UPSTASH_REDIS_REST_URL=
        UPSTASH_REDIS_REST_TOKEN=
        REDIS_URL=
        QSTASH_URL=https://qstash.upstash.io
        QSTASH_TOKEN=
        QSTASH_CURRENT_SIGNING_KEY=
        QSTASH_NEXT_SIGNING_KEY=

        # Group pictures and exports (Cloudflare R2)
        R2_ACCOUNT_ID=
        R2_ACCESS_KEY_ID=
        R2_SECRET_ACCESS_KEY=
        R2_BUCKET=fitfight-group-images
        R2_PUBLIC_URL=https://images.fitfight.app

        # Raw step data and search
        MONGODB_URI=
        QDRANT_URL=
        QDRANT_API_KEY=
        GOOGLE_APPLICATION_CREDENTIALS=./secrets/analytics-reader.json
        BIGQUERY_DATASET=fitfight_analytics

        # AI coach
        OPENAI_API_KEY=
        OPENAI_MODEL=gpt-5-mini
        ANTHROPIC_API_KEY=

        # Strava: strava.com/settings/api
        STRAVA_CLIENT_ID=
        STRAVA_CLIENT_SECRET=
        STRAVA_WEBHOOK_VERIFY_TOKEN=

        # Payments: the test keys of the Stripe dashboard
        STRIPE_SECRET_KEY=sk_test_...
        STRIPE_WEBHOOK_SECRET=whsec_...
        NEXT_PUBLIC_STRIPE_PUBLISHABLE_KEY=pk_test_...

        # Email: invites and the weekly results
        RESEND_API_KEY=re_...
        EMAIL_FROM="FitFight <fights@fitfight.app>"

        # Push to the iPhone app
        APNS_KEY_ID=
        APNS_TEAM_ID=
        APNS_PRIVATE_KEY=

        # Product analytics and errors
        NEXT_PUBLIC_POSTHOG_KEY=
        NEXT_PUBLIC_POSTHOG_HOST=https://eu.i.posthog.com
        SENTRY_DSN=
        SENTRY_AUTH_TOKEN=

        """#

    /// The diff of `v15-drawer-changes.png` (lines 677 to 702 of the design).
    static let reviewDiff = [
        "diff --git a/web/lib/scoring/score-fight.ts b/web/lib/scoring/score-fight.ts",
        "--- a/web/lib/scoring/score-fight.ts",
        "+++ b/web/lib/scoring/score-fight.ts",
        "@@ -6,5 +6,6 @@ export type ScoreMemberResult = {",
        "     currentValue: number;",
        "     rank: number;",
        "+    tiedWith: number;",
        "     hitGoal: boolean;",
        " };",
        " ",
        "@@ -11,5 +13,7 @@ export type ScoreMemberResult = {",
        "+// Members with the same total share a rank. The next rank skips",
        "+// the tied places, so 1, 1, 3 (standard competition ranking).",
        " export function competitionRank(value: number, values: number[]): number {",
        "-    return values.filter((other) => other >= value).length;",
        "+    return values.filter((other) => other > value).length + 1;",
        " }",
        "@@ -28,6 +31,8 @@ export function scoreFight(",
        "         const rank = competitionRank(member.steps, values);",
        "+        const tiedWith = values.filter((other) => other === member.steps).length;",
        "         return {",
        "+            tiedWith,",
        "-    .sort((a, b) => a.rank - b.rank);",
        "+    .sort((a, b) => a.rank - b.rank || a.userId.localeCompare(b.userId));",
        "",
    ].joined(separator: "\n")

    /// The file of the peek of design 15 (lines 538 to 606).
    static let reviewFileText = [
        "import { civilDay } from \"./civil-day\";",
        "",
        "export type ScoreMemberResult = {",
        "    userId: string;",
        "    currentValue: number;",
        "    rank: number;",
        "    tiedWith: number;",
        "    hitGoal: boolean;",
        "};",
        "",
        "// Members with the same total share a rank. The next rank skips",
        "// the tied places, so 1, 1, 3 (standard competition ranking).",
        "export function competitionRank(value: number, values: number[]): number {",
        "    return values.filter((other) => other > value).length + 1;",
        "}",
        "",
        "export function scoreFight(members: Member[], goal: number): ScoreMemberResult[] {",
        "    const values = members.map((member) => member.steps);",
        "    return members",
        "        .map((member) => {",
        "            const rank = competitionRank(member.steps, values);",
        "            const tiedWith = values.filter((other) => other === member.steps).length;",
        "            return { userId: member.userId, currentValue: member.steps, rank, tiedWith, hitGoal: member.steps >= goal };",
        "        })",
        "        .sort((a, b) => a.rank - b.rank || a.userId.localeCompare(b.userId));",
        "}",
        "",
    ].joined(separator: "\n")
}

// Card A408. The sample data of part 4, read from the files
// `Resources/Fixtures/chat-tools.json` (a `ChatTools`), `mcp-servers.json`
// and `subagents.json` (a `HostSnapshot` with only those lists), and
// `device-request.json` (a `DeviceRunRequest`), in the JSON form of
// SwiftProtobuf. The fixture window shows them: the Tools drawer of the
// sample chat, the servers and sub-agents of the host "home".

extension Fixture {
    /// The tools of the sample chat: a Claude chat with every kind of row
    /// of CONTRACTS-4.md 10.4.
    public static func chatTools() throws -> PWChatTools {
        try PWChatTools(jsonUTF8Data: Data(contentsOf: resource("chat-tools", "json")))
    }

    /// The outside servers of the host "home": one in each state.
    public static func mcpServers() throws -> [PWMcpServer] {
        try PWHostSnapshot(jsonUTF8Data: Data(contentsOf: resource("mcp-servers", "json"))).mcpServers
    }

    /// The sub-agents of the sample organizations.
    public static func subAgents() throws -> [PWSubAgent] {
        try PWHostSnapshot(jsonUTF8Data: Data(contentsOf: resource("subagents", "json"))).subagents
    }

    /// A device request whose command holds a U+202E and a line end.
    public static func deviceRequest() throws -> PWDeviceRunRequest {
        try PWDeviceRunRequest(jsonUTF8Data: Data(contentsOf: resource("device-request", "json")))
    }
}
