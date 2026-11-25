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
            ("supabase/config.toml", .clean), ("web/app/api/v1/fights/[id]/standings/route.ts", .modified), ("web/lib/http.ts", .clean),
            ("web/lib/scoring/civil-day.ts", .clean), ("web/lib/scoring/score-fight.test.ts", .modified), (reviewFile, .modified),
            ("web/lib/supabase/client.ts", .clean), ("web/lib/types/database.ts", .clean), ("web/package.json", .clean),
        ]
        sample.listing.items = files.map { FileItem(path: $0.0, state: $0.1) }
        sample.expanded = [
            "web", "web/app", "web/app/api", "web/app/api/v1", "web/app/api/v1/fights", "web/app/api/v1/fights/[id]",
            "web/app/api/v1/fights/[id]/standings", "web/lib", "web/lib/scoring", "web/lib/types",
        ]
        sample.files[reviewFile] = reviewFileText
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

// Card A1402. The host of the fixture answers a change of agent (CONTRACTS-14.md
// 8.2 point 5): `update_chat` with `agent`, by 2.1 and 2.2, with a fixed
// handoff, so the tests and the pictures of the fixture show the change: the
// line `agent_changed` in the chat, the new agent in the chat's record, and
// `next_agent` while a turn runs.

extension Fixture {
    /// The turns of the fixed handoff: an agent that is new to the chat
    /// always gets 3.
    public static let handoffTurns: UInt32 = 3

    /// The handoff file of the first change of a chat (CONTRACTS-14.md 4.4
    /// rule 1), relative to the folder of the workspace.
    public static func handoffFile(of chatID: String) -> String {
        ".context/handoff/\(chatID)-1.md"
    }

    /// The model and the effort that a command gave the agent of a change
    /// that waits, as the engine keeps them in that agent's row of
    /// `chat_session` (2.1 rule 6), by chat and then by agent. The change
    /// at the end of the turn takes them (2.3).
    public typealias AgentPicks = [String: [String: (model: String, effort: String)]]

    /// What the host of the fixture answers to `update_chat` with `agent` for
    /// `chat` (`nil`: the host has no such chat), with the entries `agents`
    /// and the accounts of the organization `accounts`, by CONTRACTS-14.md 2.1:
    ///
    /// 1. No chat: `NOT_FOUND` "no chat <chat_id>".
    /// 2. `agent` is no entry of `agents`: `NOT_FOUND` "No agent <agent>.".
    /// 3. A nested chat: `FAILED_PRECONDITION` "A nested chat keeps its agent.".
    /// 4. With `account` or `new_session`: `INVALID_ARGUMENT` "Change the
    ///    account after the agent changes.".
    /// 5. `agent` is the agent of the chat: `next_agent` becomes empty.
    /// 6. A turn runs (`starting`, `running`, `compacting` or
    ///    `requires_action`): `next_agent` = `agent`, and a `model` or an
    ///    `effort` of the command goes into `picks` for that agent; the
    ///    change waits for `finishAgentChange`, at the end of the turn. Any
    ///    other state (the fixture stops an idle process at once): the change
    ///    of 2.2 now (`agentChange`), with the `model` and `effort` of the
    ///    command, else those that `picks` holds for that agent (2.3).
    ///
    /// `events`: the stored events that the change gives on the `session:`
    /// stream of the chat, numbered from `seq`, at `tsMs`. Empty for an
    /// error and for a change that waits.
    public static func updateChat(
        _ update: PWUpdateChat, of chat: PWChat?, agents: [PWAgent], accounts: [PWAgentAccount] = [], picks: inout AgentPicks, seq: UInt64,
        tsMs: UInt64
    ) -> (result: PWCommandResult.OneOf_Result, events: [PWAgentEvent]) {
        func error(_ code: PWErrorCode, _ message: String) -> (PWCommandResult.OneOf_Result, [PWAgentEvent]) {
            var error = PWError()
            error.code = code
            error.message = message
            return (.error(error), [])
        }
        guard var chat else { return error(.notFound, "no chat \(update.chatID)") }
        guard let entry = agents.first(where: { $0.agentID == update.agent }) else { return error(.notFound, "No agent \(update.agent).") }
        guard chat.parentChatID.isEmpty else { return error(.failedPrecondition, "A nested chat keeps its agent.") }
        guard !update.hasAccount, !update.hasNewSession else { return error(.invalidArgument, "Change the account after the agent changes.") }
        if update.hasTitle { chat.title = update.title }
        if update.agent == chat.agent {
            chat.nextAgent = ""
            return (.chat(chat), [])
        }
        // 2.1 rule 6: the row of that agent keeps what the command gave it.
        var row = picks[chat.chatID]?[update.agent] ?? (model: "", effort: "")
        if update.hasModel { row.model = update.model }
        if update.hasEffort { row.effort = update.effort }
        switch chat.state {
        case .starting, .running, .compacting, .requiresAction:
            chat.nextAgent = update.agent
            if update.hasModel || update.hasEffort { picks[chat.chatID, default: [:]][update.agent] = row }
            return (.chat(chat), [])
        default:
            picks[chat.chatID]?[update.agent] = nil
            let changed = agentChange(chat, to: entry, model: row.model, effort: row.effort, accounts: accounts, seq: seq, tsMs: tsMs)
            return (.chat(changed.chat), changed.events)
        }
    }

    /// The end of the turn of a chat whose `next_agent` waits (2.4): the
    /// change of 2.2 to that agent, with the model and the effort that
    /// `picks` keeps for it (2.3; empty: the agent's default). `nil` when no
    /// change waits, or when its agent is no entry of `agents`.
    public static func finishAgentChange(
        _ chat: PWChat, agents: [PWAgent], accounts: [PWAgentAccount] = [], picks: inout AgentPicks, seq: UInt64, tsMs: UInt64
    ) -> (chat: PWChat, events: [PWAgentEvent])? {
        guard !chat.nextAgent.isEmpty, let entry = agents.first(where: { $0.agentID == chat.nextAgent }) else { return nil }
        let row = picks[chat.chatID]?.removeValue(forKey: chat.nextAgent) ?? (model: "", effort: "")
        return agentChange(chat, to: entry, model: row.model, effort: row.effort, accounts: accounts, seq: seq, tsMs: tsMs)
    }

    /// The change of CONTRACTS-14.md 2.2 in the fixture: the record of the
    /// new agent (its account by 2.3, no native session, the capabilities
    /// "from the start" of its kind, `EXITED`, no `next_agent`), and the
    /// events of the note `agent` (3.1): the notice `agent_changed` with the
    /// fixed handoff and its text (section 7), then `session_state` `EXITED`.
    static func agentChange(
        _ chat: PWChat, to entry: PWAgent, model: String, effort: String, accounts: [PWAgentAccount], seq: UInt64, tsMs: UInt64
    ) -> (chat: PWChat, events: [PWAgentEvent]) {
        var chat = chat
        let provider = entry.hasModelProvider ? entry.modelProvider.provider : ""
        chat.agent = entry.agentID
        chat.account = provider.isEmpty ? AgentChoices.account(forNewChat: entry, accounts: accounts) : "provider:\(provider)"
        chat.model = model
        chat.effort = effort
        chat.nativeSessionID = ""
        chat.nextAgent = ""
        chat.state = .exited
        switch entry.kind {
        case .claude: chat.capabilities = ["images", "effort", "deny_message", "account", "limits"]
        case .codex: chat.capabilities = ["images", "model_list", "effort"] + (provider.isEmpty ? ["account", "limits"] : [])
        default: chat.capabilities = ["model_list"]
        }

        let notice = agentChangedNotice(
            AgentChoices.name(of: entry.agentID, in: [entry]), model: model, turns: handoffTurns, returning: false, file: handoffFile(of: chat.chatID))
        var exited = PWSessionStateChanged()
        exited.state = .exited
        let events = [PWAgentEvent.OneOf_Body.notice(notice), .sessionState(exited)].enumerated().map { offset, body in
            var event = PWAgentEvent()
            event.seq = seq + UInt64(offset)
            event.tsMs = tsMs
            event.body = body
            return event
        }
        return (chat, events)
    }
}

extension Fixture {
    /// The notice of a note `agent` (CONTRACTS-14.md 3.1): the level `info`,
    /// the action `agent_changed`, the handoff `file`, and the text of
    /// section 7 for an agent new to the chat or one that comes back.
    static func agentChangedNotice(_ name: String, model: String, turns: UInt32, returning: Bool, file: String) -> PWNotice {
        let count = turns == 1 ? "1 turn" : "\(turns) turns"
        var notice = PWNotice()
        notice.level = .info
        notice.action = "agent_changed"
        notice.subject = turns == 0 ? "" : file
        if returning {
            notice.text = "\(name) from here. It continues its own session\(turns == 0 ? "" : ", with the \(count) since it left")."
        } else if turns == 0 {
            notice.text = "\(name) from here."
        } else {
            notice.text = "\(name)\(model.isEmpty ? "" : " · \(model)") from here. It has this chat as text (\(count))."
        }
        return notice
    }

    /// Card A1402 (CONTRACTS-14.md 8.2 point 5). The changes of agent of the
    /// fixture window. In "Tie-break rule", after its first turn, the owner
    /// went on with Codex for one turn, then back to Claude Code, which
    /// continued its own session: each change is its line across the chat,
    /// between the turns. "Review before merge", whose turn runs, goes on
    /// with Codex at the end of it: its `next_agent`, the line "Codex after
    /// this turn" of its model menu.
    static func addAgentChangeSample(_ work: inout WorkState, _ chats: inout [String: ChatState]) {
        let chatID = chatIDs[0]
        if var reference = chats[chatID], let end = reference.entries.firstIndex(where: { $0.id == "turn-t1" }) {
            let from = reference.entries[end].tsMs
            let next = reference.entries.dropFirst(end + 1).first { $0.turnID == "t2" }?.tsMs ?? from + 360_000
            var codex = ChatState()
            // The numbers of these events come after every number of the chat.
            codex.lastSeq = reference.lastSeq + 1000
            var seq = codex.lastSeq
            func stored(_ body: PWAgentEvent.OneOf_Body, turn: String = "", item: String = "", at tsMs: UInt64) {
                seq += 1
                var event = PWAgentEvent()
                event.seq = seq
                event.tsMs = tsMs
                event.turnID = turn
                event.itemID = item
                event.body = body
                ChatStore.apply(&codex, event)
            }
            func completed(_ item: PWItem) -> PWAgentEvent.OneOf_Body {
                var body = PWItemCompleted()
                body.item = item
                return .itemCompleted(body)
            }
            let turn = "t-codex"
            stored(.notice(agentChangedNotice("Codex", model: "gpt-5.5", turns: 1, returning: false, file: ".context/handoff/\(chatID)-1.md")), at: from + 40_000)
            var prompt = PWItem()
            prompt.itemID = "prompt-codex-1"
            prompt.kind = .userMessage
            var block = PWPromptBlock()
            block.text = "Read the fix with fresh eyes: can two members still swap places between two refreshes?"
            prompt.blocks = [block]
            stored(completed(prompt), turn: turn, item: prompt.itemID, at: from + 55_000)
            var call = PWItem()
            call.itemID = "codex-call-1"
            call.kind = .toolCall
            call.name = "shell"
            call.toolKind = .execute
            call.inputJson = #"{"command":"npm test -- lib/scoring"}"#
            call.status = .completed
            call.output = "ℹ tests 14\nℹ pass 14\nℹ fail 0"
            stored(completed(call), turn: turn, item: call.itemID, at: from + 63_000)
            var text = PWItem()
            text.itemID = "codex-msg-0"
            text.kind = .assistantText
            text.model = "gpt-5.5"
            text.text = "No. Members with the same total now sort by `userId` after the rank, so they keep their order on every refresh. The 14 scoring tests pass."
            stored(completed(text), turn: turn, item: text.itemID, at: from + 74_000)
            var ended = PWTurnCompleted()
            ended.status = .completed
            ended.durationMs = 21_000
            stored(.turnCompleted(ended), turn: turn, at: from + 76_000)
            let back = agentChangedNotice("Claude Code", model: "", turns: 1, returning: true, file: ".context/handoff/\(chatID)-2.md")
            stored(.notice(back), at: max(from + 77_000, next - 15_000))
            reference.entries.insert(contentsOf: codex.entries, at: end + 1)
            chats[chatID] = reference
        }
        if let index = work.chats.firstIndex(where: { $0.chatID == chatIDs[1] }) { work.chats[index].nextAgent = "codex" }
    }
}
