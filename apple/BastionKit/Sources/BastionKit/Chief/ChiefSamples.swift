import Foundation

// Card A3000 (CONTRACTS-30.md 10.1 point 3). Sample data of Chief for the
// tests, the fixture hosts and the pictures of both apps: Chief's project
// with two threads; one plan that runs, the ten things of docs/TODO.md 93.8;
// one plan that waits for the yes; one plan that runs and that Chief changed
// after the yes, which waits for "Yes, go on"; three actions (held, draft,
// failed); three items (a question with choices, a result with two
// decisions, a test). Made up: it holds no secret and no path of a real
// machine.
//
// Every time counts back from `nowMs`, so a fixture with a pinned clock and
// one with the clock of the day both show "2 s ago".

public enum ChiefSamples {
    /// The moment of the fixtures of the Mac app: 2:23 PM on 12 November
    /// 2026, in UTC.
    public static let nowMs: UInt64 = 1_794_493_380_000

    // MARK: The IDs

    public static let projectID = "p-chief"
    public static let workspaceID = "ws-chief"
    /// The thread "Get the login fix moving": the three actions, the
    /// question, the result, the proposed plan and the changed plan are its.
    public static let threadID = "chat-chief-login"
    /// The thread "Ten things from the walk": the running plan and the test
    /// are its.
    public static let planThreadID = "chat-chief-walk"
    /// The plan that runs.
    public static let planID = "plan-walk"
    /// The plan that waits for the yes.
    public static let proposedPlanID = "plan-talks"
    /// The plan that runs and that Chief changed after the yes: it waits
    /// for "Yes, go on".
    public static let changedPlanID = "plan-login"
    /// Its lanes: the one that started and goes on, and the one that Chief
    /// added, which waits for the yes.
    public static let sessionsLaneID = "lane-sessions"
    public static let newDeviceLaneID = "lane-new-device"
    /// The lanes of the plan that runs: Queue A, Lane B and Lane C of 93.8.
    public static let queueLaneID = "lane-fixes"
    public static let ideasLaneID = "lane-ideas"
    public static let shareLaneID = "lane-share"
    public static let heldActionID = "act-held"
    public static let draftActionID = "act-draft"
    public static let failedActionID = "act-failed"
    public static let questionItemID = "item-question"
    public static let resultItemID = "item-result"
    public static let testItemID = "item-test"
    /// The project that the plans and two of the actions work in.
    public static let workProjectID = "p-bastion"
    /// The workspace that Chief steers, where the held message goes, and
    /// the one at "Chief drafts", where the draft waits.
    public static let steeredWorkspaceID = "ws-beijing"
    public static let draftedWorkspaceID = "ws-tokyo"
    /// The chats of those two.
    public static let steeredChatID = "chat-beijing-login"
    public static let draftedChatID = "chat-tokyo-billing"

    // MARK: Chief's project

    public static var home: BNChiefHome {
        var home = BNChiefHome()
        home.projectID = projectID
        home.workspaceID = workspaceID
        return home
    }

    /// Chief's project: a plain folder named "Chief", with `chief` true
    /// (section 1).
    public static func project(organizationID: String = "", nowMs: UInt64 = nowMs) -> BNProject {
        var project = BNProject()
        project.projectID = projectID
        project.name = "Chief"
        project.organizationID = organizationID
        project.kind = .folder
        project.folderName = "chief"
        project.chief = true
        project.createdMs = nowMs - 3 * day
        return project
    }

    /// Its one workspace. Always "You steer" (section 3 rule 4).
    public static func workspace(nowMs: UInt64 = nowMs) -> BNWorkspace {
        var workspace = BNWorkspace()
        workspace.workspaceID = workspaceID
        workspace.projectID = projectID
        workspace.name = "Chief"
        workspace.state = .ready
        workspace.level = .youSteer
        workspace.createdMs = nowMs - 3 * day
        return workspace
    }

    /// The two threads, newest first. The first one works: its turn held a
    /// message two seconds ago.
    public static func threads(nowMs: UInt64 = nowMs) -> [BNChat] {
        [
            thread(threadID, "Get the login fix moving", .running, createdMs: nowMs - 50 * minute, activeMs: nowMs - 2 * second),
            thread(planThreadID, "Ten things from the walk", .idle, createdMs: nowMs - 35 * minute, activeMs: nowMs - 90 * second),
        ]
    }

    // MARK: The plan that runs (docs/TODO.md 93.8)

    /// The ten things said on a walk, 28 minutes after the yes. Queue A
    /// runs its first task, and its second waits for the answer to 9. Lane
    /// B built 4 and then 5, and waits for the owner's test (`testItemID`).
    /// Lane C was reviewed by Codex in two rounds, tested, and its PR is
    /// open. 7 went to Ideas, 8 was answered at once, 9 is asked.
    ///
    /// On show: the lane states RUNNING, NEEDS_YOU and IN_REVIEW, the task
    /// states RUNNING, WAITING and DONE, the step states WAITING, RUNNING
    /// and DONE. A plan of three lanes cannot hold every state at once:
    /// `ChiefSampleHost` reaches STOPPED, DROPPED and OFF with its commands.
    public static func plan(nowMs: UInt64 = nowMs) -> BNPlan {
        var plan = BNPlan()
        plan.planID = planID
        plan.threadID = planThreadID
        plan.title = "Ten things from the walk"
        plan.state = .running
        plan.createdMs = nowMs - 30 * minute
        plan.startedMs = nowMs - 28 * minute
        plan.changedMs = nowMs - 28 * minute
        plan.cost = "3 workspaces, 3 at once, 3 PRs. 7 tasks. 1 waits for your answer."
        plan.items = [
            item(1, "In Settings it says Recieve, fix that", .task),
            item(2, "The orange of the Run button is too bright", .task),
            item(3, "The Voice row in the Settings sidebar has the wrong icon", .task),
            item(4, "A button in an idea that starts a workspace", .task),
            item(5, "And a badge of where each idea is", .task),
            item(6, "Share from Instagram straight into an idea", .task),
            item(7, "Maybe one day Bastion in the car", .idea, ideaID: "idea-car"),
            item(8, "Is the phone PR green?", .questionToChief, note: "Yes. Its checks passed 20 minutes ago."),
            item(9, "Make the accent darker", .questionForOwner, note: "The accent of the Mac app, or the orange of 2?"),
            item(10, "The Talks page says No talk yet, make it No talks yet", .task),
        ]

        var queue = lane(queueLaneID, "Small fixes", model: "sonnet", state: .running, workspace: "ws-plan-fixes")
        queue.queue = true
        queue.tasks = [
            task(1, "Fix \"Recieve\"", "copy", "S", .running, files: ["Settings/NotificationsPage.swift"]),
            task(2, "Run button orange", "style", "S", .waiting, files: ["Theme.swift"], waitsFor: 9),
            task(3, "Voice icon, Settings", "style", "S", .waiting, files: ["Settings/SettingsSidebar.swift"]),
            task(10, "\"No talks yet\"", "copy", "S", .waiting, files: ["Dashboard/Pages/DashboardTalksPage.swift"]),
        ]
        queue.steps = [step(.ownerTest, .waiting)]

        var ideas = lane(ideasLaneID, "Ideas start a workspace", model: "opus", state: .needsYou, workspace: "ws-plan-ideas")
        ideas.why = "5 after 4: both change the screen of one idea"
        ideas.waits = "waits for your test"
        ideas.tasks = [
            task(4, "Start a workspace", "feature", "M", .done, files: ["Ideas/IdeaScreen.swift", "Ideas/IdeaActions.swift"]),
            task(5, "Badge of an idea", "feature", "M", .done, files: ["Ideas/IdeaScreen.swift"]),
        ]
        var test = step(.ownerTest, .running)
        test.itemID = testItemID
        ideas.steps = [test]

        var share = lane(shareLaneID, "Share into an idea", model: "opus", state: .inReview, workspace: "ws-plan-share")
        share.effort = "high"
        share.pullRequestURL = pullRequest(181)
        var shared = task(6, "Share into an idea", "feature", "L", .done, files: ["Share/ShareExtension.swift", "Share/SharedInbox.swift"])
        shared.highRisk = true
        share.tasks = [shared]
        var review = step(.review, .done)
        review.agent = "codex"
        review.rounds = 2
        review.chatID = "chat-plan-share-review"
        review.note = "The token of the host was written into the shared folder. Fixed in the second round."
        var tested = step(.ownerTest, .done)
        tested.itemID = "item-test-share"
        share.steps = [review, tested]

        plan.lanes = [queue, ideas, share]
        return plan
    }

    // MARK: The plan that waits for the yes

    /// Three things about the Talks page, proposed 50 seconds ago: a chain
    /// of three lanes, each after the one before because all three change
    /// one file, and an idea. Nothing has a state but WAITING, and no
    /// workspace exists yet.
    public static func proposedPlan(nowMs: UInt64 = nowMs) -> BNPlan {
        var plan = BNPlan()
        plan.planID = proposedPlanID
        plan.threadID = threadID
        plan.title = "Tidy the Talks page"
        plan.state = .proposed
        plan.createdMs = nowMs - 50 * second
        plan.changedMs = nowMs - 50 * second
        plan.cost = "3 workspaces, 1 at once, 3 PRs. 3 tasks."
        plan.items = [
            item(1, "The Talk button sits too low on a small phone", .task),
            item(2, "Show how long each talk was", .task),
            item(3, "And let me search my talks", .task),
            item(4, "One day, talks in the car", .idea),
        ]
        let file = ["Ideas/TalksPage.swift"]
        var button = lane("lane-talk-button", "Talk button", model: "sonnet", state: .waiting, workspace: "")
        button.tasks = [task(1, "Move the Talk button up", "style", "S", .waiting, files: file, prefix: "talks-task")]
        button.steps = [step(.ownerTest, .waiting)]
        var length = lane("lane-talk-length", "Length of a talk", model: "opus", state: .waiting, workspace: "")
        length.afterLaneID = button.laneID
        length.why = "Length of a talk after Talk button: both change Ideas/TalksPage.swift"
        length.tasks = [task(2, "Show the length of a talk", "feature", "M", .waiting, files: file, prefix: "talks-task")]
        length.steps = [step(.ownerTest, .waiting)]
        var search = lane("lane-talk-search", "Search the talks", model: "opus", state: .waiting, workspace: "")
        search.afterLaneID = length.laneID
        search.why = "Search the talks after Length of a talk: both change Ideas/TalksPage.swift"
        var searching = task(3, "Search the talks", "feature", "L", .waiting, files: file + ["Ideas/TalksStore.swift"], prefix: "talks-task")
        searching.highRisk = true
        search.tasks = [searching]
        search.steps = [step(.review, .waiting), step(.ownerTest, .waiting)]
        plan.lanes = [button, length, search]
        return plan
    }

    // MARK: The plan that Chief changed after the yes

    /// Two things about the login, started 40 minutes ago. A minute ago the
    /// owner asked in the thread for a third, and Chief changed the plan: a
    /// lane for it, and an idea. So `started_ms` is older than `changed_ms`
    /// and the plan waits for the owner's yes to this version (CONTRACTS-30.md
    /// 8.1): the lane that started goes on, the new one waits ("waits for
    /// your yes to the change"), and the new idea is saved at the yes (8.4).
    public static func changedPlan(nowMs: UInt64 = nowMs) -> BNPlan {
        var plan = BNPlan()
        plan.planID = changedPlanID
        plan.threadID = threadID
        plan.title = "After the login fix"
        plan.state = .running
        plan.createdMs = nowMs - 45 * minute
        plan.startedMs = nowMs - 40 * minute
        plan.changedMs = nowMs - 1 * minute
        plan.cost = "2 workspaces, 2 at once, 2 PRs. 3 tasks."
        plan.items = [
            item(1, "Sign me out everywhere else when I change the password", .task),
            item(2, "Show when I last signed in on the Account page", .task),
            item(3, "Also tell me when someone signs in from a new device", .task),
            item(4, "Passkeys one day, maybe", .idea),
        ]

        var sessions = lane(sessionsLaneID, "Sessions", model: "sonnet", state: .running, workspace: "ws-plan-sessions")
        sessions.tasks = [
            task(1, "Sign out the other sessions", "feature", "M", .done, files: ["Account/Sessions.swift"], prefix: "login-task"),
            task(2, "Last sign-in on Account", "feature", "S", .running, files: ["Account/AccountPage.swift"], prefix: "login-task"),
        ]
        sessions.steps = [step(.ownerTest, .waiting)]

        var newDevice = lane(newDeviceLaneID, "Warn of a new device", model: "opus", state: .waiting, workspace: "")
        newDevice.waits = "waits for your yes to the change"
        var warn = task(3, "Warn of a sign-in from a new device", "feature", "M", .waiting, files: ["Account/SignInAlerts.swift"], prefix: "login-task")
        warn.highRisk = true
        newDevice.tasks = [warn]
        newDevice.steps = [step(.review, .waiting), step(.ownerTest, .waiting)]
        plan.lanes = [sessions, newDevice]
        return plan
    }

    // MARK: Three actions

    /// A draft, a failed action and a held one, oldest first: all of the
    /// thread `threadID`.
    ///
    /// - Held: a message to "Bastion / beijing / Fix the login", a
    ///   workspace that Chief steers, asked 2 s ago: it runs in 3 s.
    /// - Draft: a message to "Bastion / tokyo / Billing page", a workspace
    ///   at "Chief drafts", written 4 minutes ago.
    /// - Failed: a new chat in "fitfight / lisbon", which was archived: it
    ///   ended 20 s ago.
    public static func actions(nowMs: UInt64 = nowMs) -> [BNChiefAction] {
        var held = action(heldActionID, .send, .held, "Bastion", "beijing", "Fix the login", createdMs: nowMs - 2 * second)
        held.projectID = workProjectID
        held.workspaceID = steeredWorkspaceID
        held.chatID = steeredChatID
        held.text = "Run the login tests again and paste what fails.\nDone is: all 14 pass, and the PR says so."
        held.runsAtMs = held.createdMs + UInt64(Limits.chiefUndoWait * 1000)

        var draft = action(draftActionID, .send, .draft, "Bastion", "tokyo", "Billing page", createdMs: nowMs - 4 * minute)
        draft.projectID = workProjectID
        draft.workspaceID = draftedWorkspaceID
        draft.chatID = draftedChatID
        draft.text =
            "The owner wants the totals in euros, with two decimals.\n"
            + "Change the three totals of the billing page and add a test for the rounding.\n"
            + "Done is: the page shows euros and the test passes."

        var failed = action(failedActionID, .startChat, .failed, "fitfight", "lisbon", "", createdMs: nowMs - 25 * second)
        failed.projectID = "p-fitfight"
        failed.workspaceID = "ws-lisbon"
        failed.text = "Find out why the nightly build is red.\nDone is: the cause in two sentences, and nothing changed."
        failed.problem = "The workspace lisbon is archived."
        failed.endedMs = nowMs - 20 * second
        return [draft, failed, held]
    }

    // MARK: Three items

    /// A question with three choices, a result with two decisions, and the
    /// test of Lane B of the plan, oldest first.
    public static func items(nowMs: UInt64 = nowMs) -> [BNChiefItem] {
        var question = BNChiefItem()
        question.itemID = questionItemID
        question.threadID = threadID
        question.kind = .question
        question.workspaceID = draftedWorkspaceID
        question.title = "Which currency on the billing page?"
        question.body = "tokyo shows the totals in dollars. You said euros, but the Stripe account of this project is in dollars."
        question.choices = [choice("eur", "Euros"), choice("usd", "Keep dollars"), choice("both", "Both, euros first")]
        question.createdMs = nowMs - 6 * minute

        var result = BNChiefItem()
        result.itemID = resultItemID
        result.threadID = threadID
        result.kind = .result
        result.workspaceID = steeredWorkspaceID
        result.title = "beijing"
        result.body = "The login works again: the session cookie was dropped on the redirect. 14 tests pass, 2 of them new."
        result.choices = [choice("right", "Looks right"), choice("wrong", "Something is wrong")]
        result.pullRequestURL = pullRequest(176)
        result.decisions = [
            decision("Should the cookie last 30 days or 7?", "30 days, as the old login did.", atMs: nowMs - 40 * minute),
            decision("May I delete the old session table?", "No. Keep it until the next release.", atMs: nowMs - 25 * minute),
        ]
        result.cost = "14 turns in 1 h 12 min"
        result.createdMs = nowMs - 3 * minute

        var test = BNChiefItem()
        test.itemID = testItemID
        test.threadID = planThreadID
        test.kind = .test
        test.workspaceID = "ws-plan-ideas"
        test.title = "Test Ideas start a workspace"
        test.body = "Start a workspace\nBadge of an idea"
        test.choices = [choice("works", "Works"), choice("does_not_work", "Does not work")]
        test.planID = planID
        test.laneID = ideasLaneID
        test.createdMs = nowMs - 90 * second
        return [question, result, test]
    }

    // MARK: All of it

    /// What an app holds once it folded the sample: the home when `opened`,
    /// the held action and the draft, the failed action, the three items
    /// and the three plans.
    public static func state(nowMs: UInt64 = nowMs, opened: Bool = true) -> ChiefState {
        ChiefSampleHost(nowMs: nowMs, opened: opened).state
    }

    /// The PR of a sample workspace.
    public static func pullRequest(_ number: Int) -> String {
        "https://github.com/bern-builds/bastion/pull/\(number)"
    }

    // MARK: - Private

    private static let second: UInt64 = 1000
    private static let minute: UInt64 = 60_000
    private static let day: UInt64 = 86_400_000

    private static func thread(_ id: String, _ title: String, _ state: BNSessionState, createdMs: UInt64, activeMs: UInt64) -> BNChat {
        var chat = BNChat()
        chat.chatID = id
        chat.workspaceID = workspaceID
        chat.agent = "claude"
        chat.account = "a"
        chat.title = title
        chat.model = "opus"
        chat.effort = "high"
        chat.state = state
        chat.createdMs = createdMs
        chat.activeMs = activeMs
        return chat
    }

    private static func item(_ number: UInt32, _ said: String, _ kind: BNPlanItemKind, note: String = "", ideaID: String = "") -> BNPlanItem {
        var item = BNPlanItem()
        item.number = number
        item.said = said
        item.kind = kind
        item.note = note
        item.ideaID = ideaID
        return item
    }

    private static func lane(_ id: String, _ title: String, model: String, state: BNPlanLaneState, workspace: String) -> BNPlanLane {
        var lane = BNPlanLane()
        lane.laneID = id
        lane.title = title
        lane.projectID = workProjectID
        lane.agent = "claude"
        lane.model = model
        lane.state = state
        lane.workspaceID = workspace
        // A lane has its chat once its workspace is made.
        if !workspace.isEmpty { lane.chatID = "chat-" + workspace.dropFirst("ws-".count) }
        return lane
    }

    private static func task(
        _ number: UInt32, _ title: String, _ kind: String, _ size: String, _ state: BNPlanTaskState, files: [String], waitsFor: UInt32 = 0,
        prefix: String = "task"
    ) -> BNPlanTask {
        var task = BNPlanTask()
        task.taskID = "\(prefix)-\(number)"
        task.items = [number]
        task.title = title
        task.kind = kind
        task.size = size
        task.prompt = "\(title). Change only what this needs, and run the project's own check."
        task.files = files
        task.waitsForItem = waitsFor
        task.state = state
        return task
    }

    private static func step(_ kind: BNPlanStepKind, _ state: BNPlanStepState) -> BNPlanStep {
        var step = BNPlanStep()
        step.kind = kind
        step.state = state
        return step
    }

    private static func action(
        _ id: String, _ kind: BNChiefActionKind, _ state: BNChiefActionState, _ project: String, _ workspace: String, _ chat: String,
        createdMs: UInt64
    ) -> BNChiefAction {
        var action = BNChiefAction()
        action.actionID = id
        action.threadID = threadID
        action.kind = kind
        action.state = state
        action.projectName = project
        action.workspaceName = workspace
        action.chatTitle = chat
        action.createdMs = createdMs
        return action
    }

    private static func choice(_ id: String, _ label: String) -> BNChiefChoice {
        var choice = BNChiefChoice()
        choice.choiceID = id
        choice.label = label
        return choice
    }

    private static func decision(_ question: String, _ answer: String, atMs: UInt64) -> BNChiefDecision {
        var decision = BNChiefDecision()
        decision.question = question
        decision.answer = answer
        decision.atMs = atMs
        return decision
    }
}
