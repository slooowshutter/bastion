import AppKit
import BastionKit

// Card A3004 (CONTRACTS-30.md 10.5). What the Dashboard's page "Plans" knows:
// the plans of every connected host, newest first, each keyed by its host and
// its ID. Three sources, the last to arrive wins: `list_plans` (every plan,
// also those that ended), the host's own state (`WorkState.chief.plans`, the
// proposed and running plans that the `host` stream keeps current), and the
// answer of a command of the page (`change_plan`, `start_plan`, `stop_plan`,
// `read_plan`). A plan that leaves the open set is read once more, so the page
// shows how it ended. The plan in front is pinned once it shows: a new plan
// that comes to the top of the list does not take its place.

/// One plan of the list.
struct DashboardPlanRow: Equatable, Identifiable {
    let id: DashboardRowKey
    let plan: BNPlan
}

/// What a click on a box opens (10.5 rule 4).
enum PlanOpen: Equatable {
    /// The lane's workspace, at a chat of it (the lane's, or its reviewer's); an empty chat: the workspace alone.
    case workspace(workspaceID: String, chatID: String)
    /// The lane's PR.
    case pullRequest(URL)
    /// The owner's test of the lane on "Needs you".
    case item(String)
    /// The field of the answer to the question `number`, under the graph.
    case answer(UInt32)

    /// What a click on `box` of `lane` opens; `nil`: nothing yet (a plan not started, a lane with no workspace).
    static func of(_ box: PlanLayout.Box, lane: BNPlanLane, plan: BNPlan) -> PlanOpen? {
        guard plan.state != .proposed, plan.state != .unspecified else { return nil }
        // Card A3012: the host's address opens only when `ChiefLinks` takes it.
        let pullRequest = ChiefLinks.pullRequest(lane.pullRequestURL)?.url
        let shipped = lane.state == .inReview || lane.state == .merged
        let workspace: PlanOpen? = lane.workspaceID.isEmpty ? nil : .workspace(workspaceID: lane.workspaceID, chatID: lane.chatID)
        switch box.kind {
        case .task(let line):
            return task([line], lane: lane, workspace: workspace, pullRequest: shipped ? pullRequest : nil)
        case .queue(let lines):
            return task(lines, lane: lane, workspace: workspace, pullRequest: shipped ? pullRequest : nil)
        case .step(let step):
            if step.kind == .ownerTest, step.state == .running, !step.itemID.isEmpty { return .item(step.itemID) }
            if step.kind == .review, !step.chatID.isEmpty, !lane.workspaceID.isEmpty {
                return .workspace(workspaceID: lane.workspaceID, chatID: step.chatID)
            }
            if shipped, let pullRequest { return .pullRequest(pullRequest) }
            guard step.state != .waiting, step.state != .off, step.state != .unspecified else { return nil }
            return workspace
        }
    }

    /// A task, or a queue: the answer it waits for while its lane stands at it, else the PR once it is open, else
    /// the workspace.
    private static func task(_ lines: [PlanLayout.TaskLine], lane: BNPlanLane, workspace: PlanOpen?, pullRequest: URL?) -> PlanOpen? {
        if lane.state == .needsYou, let waiting = lines.first(where: { !$0.waits.isEmpty }) { return .answer(waiting.task.waitsForItem) }
        if let pullRequest { return .pullRequest(pullRequest) }
        return workspace
    }
}

/// A command of the page that the host did not take: its plan and the host's words.
struct DashboardPlanFailure: Equatable {
    let key: DashboardRowKey
    let text: String
}

/// The Plans page's data, its reads and its commands, kept with the Dashboard's model while it lives.
@MainActor
final class DashboardPlans: ObservableObject {
    /// The last answer of `list_plans` of each host.
    @Published private(set) var lists = DashboardHostLists<BNPlan>()
    /// Every plan the page knows, as its newest source gave it.
    @Published private(set) var known: [DashboardRowKey: BNPlan] = [:]
    /// The plan in front: the one picked, or the first one that showed there.
    @Published private(set) var picked: DashboardRowKey?
    /// A plan asked by its ID (`ChiefActions.showPlan`) before the page held it: it comes in front once it is read.
    @Published private(set) var wanted: String?
    /// The commands on their way, each once: a second click on the same button sends nothing.
    @Published private(set) var sending: Set<String> = []
    /// The last command that the host refused, in its words.
    @Published private(set) var failure: DashboardPlanFailure?
    /// The answers the owner types, by plan and question.
    @Published var drafts: [String: String] = [:]
    /// The question whose field a click on a box asked for.
    @Published var focusAnswer: UInt32?
    /// The plan that a link opened: the list shows its row.
    @Published var reveal: DashboardRowKey?

    /// What a click opens: the app's ways; a test sets its own.
    var openWorkspace: @MainActor (_ hostID: String, _ workspaceID: String, _ chatID: String) -> Void
    var openURL: @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) }
    var openItem: @MainActor (_ hostID: String, _ itemID: String) -> Void

    struct StopReview: Identifiable {
        let id = UUID()
        let key: DashboardRowKey
        let plan: BNPlan
        let laneID: String?
        let session: ChiefWorkSession
    }
    @Published var stopReview: StopReview?

    /// The plans of the hosts' own state at the last `sync`.
    private var live: [DashboardRowKey: BNPlan] = [:]
    /// The fixture's pictures (`PlansFixture`): the commands of its host in memory, in place of the window's.
    var source: DashboardCommands?
    private var following = false
    private weak var dashboard: DashboardModel?
    private static let kept = NSMapTable<DashboardModel, DashboardPlans>.weakToStrongObjects()

    /// The plans of the page of `dashboard`, made once.
    static func of(_ dashboard: DashboardModel) -> DashboardPlans {
        if let plans = kept.object(forKey: dashboard) { return plans }
        let plans = DashboardPlans(dashboard: dashboard)
        kept.setObject(plans, forKey: dashboard)
        if dashboard.isFixture { PlansFixture.attach(plans, to: dashboard) }
        return plans
    }

    private init(dashboard: DashboardModel) {
        self.dashboard = dashboard
        openWorkspace = { [weak dashboard] hostID, workspaceID, chatID in
            guard let dashboard else { return }
            Self.open(workspaceID: workspaceID, chatID: chatID, onHost: hostID, in: dashboard)
        }
        openItem = { [weak dashboard] hostID, itemID in
            // The test of a lane is an item of "Needs you": select it there before switching pages.
            dashboard?.pickNeedsYou(NeedsYouKey.chief(hostID, itemID))
            dashboard?.page = .needsYou
        }
    }

    var commands: DashboardCommands? { source ?? dashboard.flatMap(DashboardCommands.of) }

    // MARK: What the page shows

    /// Every plan of a host the window knows, newest first, then by ID and host.
    var rows: [DashboardPlanRow] {
        let hosts = Set((commands?.hosts() ?? []).map(\.chip.id))
        return known.filter { hosts.contains($0.key.hostID) }
            .map { DashboardPlanRow(id: $0.key, plan: $0.value) }
            .sorted { ($0.plan.createdMs, $1.id.id, $1.id.hostID) > ($1.plan.createdMs, $0.id.id, $0.id.hostID) }
    }

    /// The plan in front: the one picked while the page holds it, else the newest.
    var front: DashboardPlanRow? {
        let rows = rows
        return rows.first { $0.id == picked } ?? rows.first
    }

    /// What the window holds of the host of a plan: its name, its projects, its agents.
    func host(_ hostID: String) -> WorkHost? {
        commands?.hosts().first { $0.chip.id == hostID }
    }

    /// True while the window's connection to the host is ready.
    func isReady(_ hostID: String) -> Bool {
        commands?.isReady(hostID) ?? false
    }

    /// The model's name as the host's lists give it ("Opus 5.5"), else as the id says it.
    func modelName(_ modelID: String, agent: String, host hostID: String) -> String {
        let name = (commands?.modelLists() ?? ModelLists()).name(of: modelID, agent: agent, host: hostID)
        // A bare id with no list ("opus") reads as a name.
        guard name == modelID, let first = name.first, name.allSatisfy(\.isLetter) else { return name }
        return first.uppercased() + name.dropFirst()
    }

    // MARK: Reading

    /// Takes the plans of the hosts' own state: each one that changed since the last look (an event of the host)
    /// replaces the page's; one that left the open set is read once more, for how it ended.
    func sync() {
        guard let commands else { return }
        follow()
        var now: [DashboardRowKey: BNPlan] = [:]
        for host in commands.hosts() {
            for plan in host.work.chief.plans { now[DashboardRowKey(hostID: host.chip.id, id: plan.planID)] = plan }
        }
        for (key, plan) in now where live[key] != plan { known[key] = plan }
        let left = live.keys.filter { now[$0] == nil }
        live = now
        for key in left { read(key) }
    }

    /// Reads the list of every connected host again (a visit does nothing while a read is on its way; Refresh,
    /// `again`, starts a new one), and the hosts' own state.
    func refresh(again: Bool = false) {
        sync()
        guard let commands else { return }
        if lists.isLoading && !again { return }
        let hosts = commands.hosts().map(\.chip)
        let (number, ask) = lists.start(hosts: hosts, ready: Set(hosts.map(\.id).filter { commands.isReady($0) }))
        for hostID in ask {
            commands.send(hostID, .listPlans(BNListPlans())) { [weak self] answer in
                guard let self else { return }
                let plans = answer.flatMap { result -> Result<[BNPlan], DashboardCommandFailure> in
                    if case .plans(let list) = result { return .success(list.plans) }
                    return .failure(.unexpected)
                }
                guard self.lists.take(hostID, read: number, plans), case .success(let list) = plans else { return }
                for plan in list {
                    let key = DashboardRowKey(hostID: hostID, id: plan.planID)
                    // An open plan is the host's state's: its events keep it newer than a list.
                    if self.live[key] == nil { self.known[key] = plan }
                    if self.wanted == plan.planID { self.found(key) }
                }
            }
        }
    }

    /// Reads one plan (`read_plan`): one that ended, or one asked by its ID. A host that does not have it says so,
    /// and the page keeps what it showed.
    func read(_ key: DashboardRowKey) {
        guard let commands, commands.isReady(key.hostID) else { return }
        var request = BNReadPlan()
        request.planID = key.id
        commands.send(key.hostID, .readPlan(request)) { [weak self] answer in
            guard let self, case .success(.plan(let plan)) = answer, plan.planID == key.id else { return }
            self.known[key] = plan
            if self.wanted == key.id { self.found(key) }
        }
    }

    // MARK: The plan in front

    /// The owner picks a plan: it comes in front, and the line of a command of another plan goes.
    func pick(_ key: DashboardRowKey) {
        if picked != key { picked = key }
        wanted = nil
        if failure?.key != key { failure = nil }
    }

    /// The plan in front showed: it stays in front while the page holds it, also when a newer plan comes.
    func frontShown(_ key: DashboardRowKey) {
        if picked == nil { picked = key }
    }

    /// `ChiefActions.showPlan`: the plan `planID` in front, from whichever host has it; read first when the page
    /// does not hold it yet.
    func show(planID: String) {
        sync()
        if let row = rows.first(where: { $0.id.id == planID }) {
            pick(row.id)
            reveal = row.id
            return
        }
        wanted = planID
        guard let commands else { return }
        for host in commands.hosts() where commands.isReady(host.chip.id) { read(DashboardRowKey(hostID: host.chip.id, id: planID)) }
    }

    private func found(_ key: DashboardRowKey) {
        wanted = nil
        picked = key
        reveal = key
    }

    // MARK: The commands (10.5 rule 4)

    /// `start_plan`: Start, or "Yes, go on".
    func start(_ key: DashboardRowKey) {
        guard known[key]?.requiresWorkerReports != true else { return }
        var start = BNStartPlan()
        start.planID = key.id
        let word = known[key].flatMap(PlanWords.yes) == PlanWords.yesGoOn ? PlanPageWords.notGoneOn : PlanPageWords.notStarted
        send(key, PlanAction.start, .startPlan(start), failed: word)
    }

    /// `change_plan` with `drop_task_id`: the cross of a task.
    func drop(_ key: DashboardRowKey, taskID: String, context: PlanContext? = nil) {
        var change = BNChangePlan()
        change.planID = key.id
        change.dropTaskID = taskID
        send(key, PlanAction.drop(taskID), .changePlan(change), failed: PlanPageWords.notDropped, context: context)
    }

    /// `change_plan` with a step: the switch of a step.
    func switchStep(_ key: DashboardRowKey, laneID: String, kind: BNPlanStepKind, on: Bool, context: PlanContext? = nil) {
        var step = BNPlanStepSwitch()
        step.laneID = laneID
        step.kind = kind
        step.on = on
        var change = BNChangePlan()
        change.planID = key.id
        change.step = step
        send(key, PlanAction.step(laneID, kind), .changePlan(change), failed: PlanPageWords.notSwitched, context: context)
    }

    /// `change_plan` with an answer: the field of a question for the owner. An empty answer sends nothing.
    func answer(_ key: DashboardRowKey, number: UInt32, context: PlanContext? = nil) {
        let draft = PlanAction.draft(key, number, plan: context?.plan)
        let text = (drafts[draft] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        var answer = BNPlanAnswer()
        answer.number = number
        answer.answer = text
        var change = BNChangePlan()
        change.planID = key.id
        change.answer = answer
        send(key, PlanAction.answer(number), .changePlan(change), failed: PlanPageWords.notAnswered, context: context) { [weak self] in
            self?.drafts[draft] = nil
        }
    }

    /// `stop_plan`: one lane, or with `nil` the whole plan.
    func stop(_ key: DashboardRowKey, laneID: String? = nil) {
        if let plan = known[key], let session = MacChiefWork.session(key.hostID, thread: plan.threadID, app: dashboard?.registeredApp(),
                                                                   visible: { [weak self] in self?.front?.id == key }) {
            stopReview = StopReview(key: key, plan: plan, laneID: laneID, session: session)
            return
        }
        stopConfirmed(key, laneID: laneID)
    }

    func stopConfirmed(_ key: DashboardRowKey, laneID: String?) {
        var stop = BNStopPlan()
        stop.planID = key.id
        stop.laneID = laneID ?? ""
        send(key, PlanAction.stop(laneID), .stopPlan(stop), failed: laneID == nil ? PlanPageWords.planNotStopped : PlanPageWords.laneNotStopped)
    }

    /// True while that command of that plan is on its way.
    func isSending(_ key: DashboardRowKey, _ action: String) -> Bool {
        sending.contains(Self.sendKey(key, action))
    }

    /// Sends one command of a plan, once: while it is on its way, the same click sends nothing. The plan the host
    /// answers takes the page's place; a refusal shows under the head of the page, in the host's words.
    private func send(
        _ key: DashboardRowKey, _ action: String, _ command: BNCommand.OneOf_Body, failed: String, context: PlanContext? = nil,
        sent: (@MainActor () -> Void)? = nil
    ) {
        let id = Self.sendKey(key, action)
        guard let commands, !sending.contains(id) else { return }
        sending.insert(id)
        if failure?.key == key { failure = nil }
        let done: @MainActor (DashboardCommands.Answer) -> Void = { [weak self] answer in
            guard let self else { return }
            self.sending.remove(id)
            switch answer {
            case .success(.plan(let plan)) where plan.planID == key.id:
                self.known[key] = plan
                sent?()
            case .success:
                self.failure = DashboardPlanFailure(key: key, text: "\(failed): \(DashboardCommandFailure.unexpected.text).")
            case .failure(let refused):
                self.failure = DashboardPlanFailure(key: key, text: "\(failed): \(PlanPageWords.sentence(PairSheetModel.shown(refused.text)))")
            }
        }
        if case .changePlan(let change) = command, known[key]?.requiresWorkerReports == true || context?.plan.requiresWorkerReports == true {
            guard let context, context.key == key, known[key] == context.plan,
                  let edit = change.change, let session = context.session else {
                done(.failure(DashboardCommandFailure("The plan or its Mac changed. Review the current plan.")))
                return
            }
            Task {
                do {
                    let updated = try await session.changePlan(edit, on: context.plan)
                    done(.success(.plan(updated)))
                } catch let refusal as CommandError {
                    done(.failure(DashboardCommandFailure(refusal.message)))
                } catch {
                    done(.failure(DashboardCommandFailure("The Mac did not confirm the change. Review the latest plan.")))
                }
            }
        } else {
            commands.send(key.hostID, command, done)
        }
    }

    private static func sendKey(_ key: DashboardRowKey, _ action: String) -> String {
        "\(key.hostID)\u{1F}\(key.id)\u{1F}\(action)"
    }

    // MARK: Opening

    /// What a click on a box asked for.
    func open(_ target: PlanOpen, on key: DashboardRowKey) {
        switch target {
        case .workspace(let workspaceID, let chatID): openWorkspace(key.hostID, workspaceID, chatID)
        case .pullRequest(let url): openURL(url)
        case .item(let itemID): openItem(key.hostID, itemID)
        case .answer(let number): focusAnswer = number
        }
    }

    /// The app's way to a workspace: at its chat as a click on the chat does, else the workspace alone.
    private static func open(workspaceID: String, chatID: String, onHost hostID: String, in dashboard: DashboardModel) {
        guard chatID.isEmpty else {
            dashboard.openChat(DashboardAgent(id: chatID, hostID: hostID, workspaceID: workspaceID, name: "", model: "", task: "", status: .idle))
            return
        }
        guard let owner = dashboard.owner else { return }
        owner.home.leave(restoringKeyboard: false)
        owner.work?.show(workspaceID: workspaceID, onHost: hostID)
    }

    /// In the app: each change of the app (an event of a host among them) reads the hosts' state again.
    private func follow() {
        guard !following, source == nil, let dashboard, let app = dashboard.registeredApp(), let owner = dashboard.owner, app.work === owner.work
        else { return }
        following = true
        app.followChanges { [weak self] in self?.sync() }
    }
}

/// The names of the commands of a plan, for "on its way".
enum PlanAction {
    static let start = "start"
    static func drop(_ taskID: String) -> String { "drop.\(taskID)" }
    static func step(_ laneID: String, _ kind: BNPlanStepKind) -> String { "step.\(laneID).\(kind.rawValue)" }
    static func answer(_ number: UInt32) -> String { "answer.\(number)" }
    static func stop(_ laneID: String?) -> String { laneID.map { "stop.\($0)" } ?? "stop" }
    /// Where the answer typed to a question is kept.
    static func draft(_ key: DashboardRowKey, _ number: UInt32, plan: BNPlan? = nil) -> String {
        let id = "\(key.hostID).\(key.id).\(number)"
        guard let plan, plan.requiresWorkerReports else { return id }
        return id + "." + plan.workRevision.base64EncodedString()
    }
}
