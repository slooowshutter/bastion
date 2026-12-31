import CryptoKit
import Foundation
import SwiftUI

/// Checked plan and history payloads have the same meaning on both devices.
public enum ChiefWork {
    static func supported(_ plan: BNPlan) -> Bool {
        guard plan.requiresWorkerReports, !plan.workRevision.isEmpty, BastionID.isValid(plan.planID),
              BastionID.isValid(plan.threadID), plan.unknownFields.data.isEmpty,
              BNPlanState.allCases.contains(plan.state), plan.state != .unspecified,
              Set(plan.lanes.map(\.laneID)).count == plan.lanes.count,
              plan.items.allSatisfy({ $0.unknownFields.data.isEmpty && BNPlanItemKind.allCases.contains($0.kind) && $0.kind != .unspecified })
        else { return false }
        return plan.lanes.allSatisfy { lane in
            BastionID.isValid(lane.laneID) && lane.unknownFields.data.isEmpty
                && BNPlanLaneState.allCases.contains(lane.state) && lane.state != .unspecified
                && Set(lane.tasks.map(\.taskID)).count == lane.tasks.count
                && lane.tasks.allSatisfy {
                    BastionID.isValid($0.taskID) && $0.unknownFields.data.isEmpty
                        && BNPlanTaskState.allCases.contains($0.state) && $0.state != .unspecified
                        && (!$0.hasAttempt || valid($0.attempt))
                }
                && lane.steps.allSatisfy {
                    $0.unknownFields.data.isEmpty && ($0.kind == .review || $0.kind == .ownerTest)
                        && BNPlanStepState.allCases.contains($0.state) && $0.state != .unspecified
                }
        }
    }

    static func start(_ plan: BNPlan) -> BNStartReportedPlan? {
        guard PlanWords.yes(plan) != nil, supported(plan),
              plan.lanes.isEmpty || plan.lanes.contains(where: { $0.state != .dropped && $0.tasks.contains { $0.state != .dropped } })
        else { return nil }
        return .with {
            $0.planID = plan.planID
            $0.workRevision = plan.workRevision
        }
    }

    /// The host revalidates the route, including sign-in and any choices unavailable in the app.
    static func routeIssue(_ lane: BNPlanLane, agents: [BNAgent], list: BNModelList?) -> String? {
        guard lane.state == .waiting else { return nil }
        guard !lane.agent.isEmpty, let agent = agents.first(where: { $0.agentID == lane.agent }),
              AgentKinds.of(agent) != nil else { return "The selected agent is unavailable." }
        guard let list, !list.cut else { return nil }
        if !lane.model.isEmpty, !list.models.contains(where: { $0.id == lane.model }) {
            return "The selected model is no longer listed."
        }
        // Codex lists efforts for the default model here. The host checks the proposed account and model.
        if agent.kind != .codex, !lane.effort.isEmpty, !list.efforts.isEmpty, !list.efforts.contains(lane.effort) {
            return "The selected effort is no longer listed."
        }
        return nil
    }

    static func planEdit(_ change: BNChangePlan.OneOf_Change, on plan: BNPlan) -> BNChangeReportedPlan? {
        guard supported(plan), ChiefState.isOpen(plan) else { return nil }
        switch change {
        case .dropTaskID(let id):
            guard plan.state == .proposed, plan.lanes.contains(where: {
                $0.tasks.contains { $0.taskID == id && $0.state == .waiting }
            }) else { return nil }
        case .step(let step):
            guard step.unknownFields.data.isEmpty, let lane = plan.lanes.first(where: { $0.laneID == step.laneID }),
                  lane.steps.contains(where: { $0.kind == step.kind && $0.state == (step.on ? .off : .waiting) })
            else { return nil }
        case .answer(let answer):
            guard answer.unknownFields.data.isEmpty, !answer.answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  answer.answer.utf8.count <= Limits.chiefTextMaxBytes,
                  plan.items.contains(where: {
                      $0.number == answer.number && $0.kind == .questionForOwner && $0.answer.isEmpty
                  }) else { return nil }
        }
        return .with {
            $0.change.planID = plan.planID
            $0.change.change = change
            $0.workRevision = plan.workRevision
        }
    }

    static func canResolve(_ plan: BNPlan, lane: BNPlanLane, task: BNPlanTask) -> Bool {
        guard plan.state == .running, !PlanWords.waitsForYes(plan), lane.state == .needsYou,
              task.state == .running, task.hasAttempt, [.blocked, .partial, .unconfirmed].contains(task.attempt.outcome),
              plan.lanes.contains(lane), lane.tasks.contains(task) else { return false }
        return supported(plan)
    }

    static func resolve(_ plan: BNPlan, lane: BNPlanLane, task: BNPlanTask, text: String) -> BNResolveWorkerAttempt? {
        let reply = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reply.isEmpty, reply.utf8.count <= Limits.chiefTextMaxBytes, canResolve(plan, lane: lane, task: task)
        else { return nil }
        return .with {
            $0.planID = plan.planID
            $0.workRevision = plan.workRevision
            $0.laneID = lane.laneID
            $0.taskID = task.taskID
            $0.promptID = task.attempt.originalPromptID.isEmpty ? task.attempt.promptID : task.attempt.originalPromptID
            $0.resolution = reply
        }
    }

    public static func state(_ attempt: BNWorkerAttempt) -> String {
        switch attempt.outcome {
        case .completed: return valid(attempt) ? "Completed" : "Completion unconfirmed"
        case .blocked: return "Blocked · needs input"
        case .partial: return "Partial · needs input"
        case .failed: return "Failed"
        case .interrupted: return "Interrupted"
        case .unconfirmed: return "Completion unconfirmed"
        case .UNRECOGNIZED: return "Unknown outcome"
        case .unspecified:
            if attempt.hasReport { return "Report received · waiting for the turn to finish" }
            return attempt.reportOnly ? "Waiting for a missing report" : "Working"
        }
    }

    static func claim(_ report: BNWorkerReport) -> String {
        switch report.outcome {
        case .completed: "Worker reported completion"
        case .blocked: "Worker reported a blocker"
        case .partial: "Worker reported partial progress"
        case .failed: "Worker reported a failure"
        default: "Unknown worker report"
        }
    }

    static func valid(_ attempt: BNWorkerAttempt) -> Bool {
        guard attempt.unknownFields.data.isEmpty, BNWorkerOutcome.allCases.contains(attempt.outcome),
              BastionID.isValid(attempt.promptID), attempt.originalPromptID.isEmpty || BastionID.isValid(attempt.originalPromptID)
        else { return false }
        if [.completed, .blocked, .partial].contains(attempt.outcome) {
            guard attempt.hasReport, attempt.report.outcome == attempt.outcome else { return false }
        }
        guard attempt.hasReport else { return true }
        return attempt.report.unknownFields.data.isEmpty
            && [.completed, .blocked, .partial, .failed].contains(attempt.report.outcome)
    }

    static func valid(_ target: BNReadChiefWork) -> Bool {
        guard target.unknownFields.data.isEmpty, BastionID.isValid(target.threadID) else { return false }
        if !target.requestID.isEmpty {
            return BastionID.isValid(target.requestID) && target.chatID.isEmpty && target.promptID.isEmpty
        }
        return (target.chatID.isEmpty && target.promptID.isEmpty)
            || (BastionID.isValid(target.chatID) && BastionID.isValid(target.promptID))
    }

    static func valid(_ link: BNChiefWorkLink) -> Bool {
        let versioned = link.kind == .item || link.kind == .question
        guard link.unknownFields.data.isEmpty,
              versioned ? link.sourceRevision.count == SHA256.Digest.byteCount : link.sourceRevision.isEmpty
        else { return false }
        var expected = BNChiefWorkLink()
        expected.kind = link.kind
        expected.sourceRevision = link.sourceRevision
        expected.unavailable = link.unavailable
        let ids: [String]
        switch link.kind {
        case .message:
            ids = [link.chatID, link.promptID]
            expected.chatID = link.chatID
            expected.promptID = link.promptID
        case .task:
            ids = [link.planID, link.laneID, link.taskID]
            expected.planID = link.planID
            expected.laneID = link.laneID
            expected.taskID = link.taskID
        case .action:
            ids = [link.actionID]
            expected.actionID = link.actionID
        case .item:
            ids = [link.itemID]
            expected.itemID = link.itemID
        case .question:
            guard link.number > 0 else { return false }
            ids = [link.planID]
            expected.planID = link.planID
            expected.number = link.number
        default: return false
        }
        return ids.allSatisfy(BastionID.isValid) && expected == link
    }

    static func accepts(_ response: BNChiefWork, for target: BNReadChiefWork) throws -> Bool {
        guard valid(target), response.unknownFields.data.isEmpty, response.hasTarget, response.target == target,
              !response.selectionRevision.isEmpty, response.checkedMs > 0, Int64(exactly: response.checkedMs) != nil,
              response.requests.count <= Limits.chiefReadTurnsMax, response.work.count <= Limits.chiefReadTurnsMax,
              try response.serializedData().count <= Limits.chiefReadMaxBytes,
              Set(response.requests.map(\.requestID)).count == response.requests.count else { return false }
        for request in response.requests {
            guard request.unknownFields.data.isEmpty, BastionID.isValid(request.requestID), BastionID.isValid(request.threadID),
                  !request.revision.isEmpty, !request.title.isEmpty,
                  request.links.count <= Limits.chiefReadTurnsMax, request.links.allSatisfy(valid),
                  request.links.contains(where: { $0.kind == .message }),
                  Set(request.links).count == request.links.count else { return false }
            if !target.requestID.isEmpty {
                guard request.requestID == target.requestID else { return false }
            } else if !target.promptID.isEmpty {
                guard request.links.contains(where: {
                    $0.kind == .message && $0.chatID == target.chatID && $0.promptID == target.promptID
                }) else { return false }
            } else if request.threadID != target.threadID { return false }
        }
        let sources = Set(response.requests.flatMap(\.links))
        guard Set(response.work.map(\.link)).count == response.work.count else { return false }
        for work in response.work {
            if !sources.contains(work.link) {
                guard target.requestID.isEmpty, target.promptID.isEmpty, work.link.kind == .action,
                      !work.link.unavailable, work.requestIds.isEmpty, work.hasAttempt, work.attempt.startedMs > 0,
                      (work.attempt.reportOnly ? work.attempt.originalPromptID : work.attempt.promptID) == work.link.actionID
                else { return false }
            }
            guard work.unknownFields.data.isEmpty, work.hasLink, valid(work.link),
                  work.previous.count <= Limits.chiefReadTurnsMax,
                  work.requestIds.count <= Limits.chiefReadTurnsMax, work.requestIds.allSatisfy(BastionID.isValid),
                  Set(work.requestIds).count == work.requestIds.count,
                  work.workspaceID.isEmpty || BastionID.isValid(work.workspaceID),
                  work.chatID.isEmpty || BastionID.isValid(work.chatID),
                  !work.hasAttempt || valid(work.attempt), work.previous.allSatisfy(valid),
                  work.evidence.allSatisfy({ $0.unknownFields.data.isEmpty && Int64(exactly: $0.observedMs) != nil })
            else { return false }
        }
        return true
    }

    static func change(_ edit: BNChiefRequestEdit, in page: BNChiefWork, request: BNChiefRequest? = nil,
                       link: BNChiefWorkLink, title: String = "") -> BNChangeChiefRequest? {
        guard !page.cut, !page.selectionRevision.isEmpty, valid(page.target), valid(link) else { return nil }
        var change = BNChangeChiefRequest()
        change.target = page.target
        change.selectionRevision = page.selectionRevision
        change.edit = edit
        change.link = link
        switch edit {
        case .create:
            change.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard request == nil, !change.title.isEmpty, change.title.utf8.count <= Limits.chiefTextMaxBytes,
                  link.kind == .message, !link.unavailable, page.target.requestID.isEmpty,
                  page.target.chatID.isEmpty ? link.chatID == page.target.threadID :
                    (link.chatID == page.target.chatID && link.promptID == page.target.promptID) else { return nil }
        case .attach, .detach:
            guard let request, page.requests.contains(request), !request.revision.isEmpty,
                  request.links.contains(link) == (edit == .detach), edit != .attach || !link.unavailable else { return nil }
            if edit == .detach, link.kind == .message, !request.links.contains(where: { $0.kind == .message && $0 != link }) {
                return nil
            }
            change.requestID = request.requestID
            change.revision = request.revision
        default: return nil
        }
        return change
    }
}

/// Captures a single pairing and host snapshot. The caller also checks that the original screen is still current.
@MainActor
public struct ChiefWorkSession {
    public struct ID: Hashable {
        let connection: ObjectIdentifier
        let host: String
        let generation: Int
        let epoch: UInt32
        let thread: String
    }

    public let id: ID
    let connection: Connection
    private let expectedGeneration: Int?
    private let models: (String) -> BNModelList?
    private let liveWork: () -> WorkState?

    public init?(connection: Connection, host: String, generation: Int, epoch: UInt32, thread: String,
                 expectedGeneration: Int? = nil, models: @escaping @MainActor (String) -> BNModelList?,
                 liveWork: @escaping @MainActor () -> WorkState?) {
        guard BastionID.isValid(host), BastionID.isValid(thread), let state = liveWork(),
              state.supportsChiefWork, state.isChiefThread(thread) else { return nil }
        self.id = ID(connection: ObjectIdentifier(connection), host: host, generation: generation, epoch: epoch, thread: thread)
        self.connection = connection
        self.liveWork = liveWork
        self.expectedGeneration = expectedGeneration
        self.models = models
    }

    var current: WorkState? {
        guard let work = liveWork(), work.supportsChiefWork, work.isChiefThread(id.thread) else { return nil }
        return work
    }

    func ready() async -> Int? {
        let generation = await connection.chatActionGeneration
        guard !Task.isCancelled, current != nil, expectedGeneration == nil || generation == expectedGeneration else { return nil }
        return generation
    }

    func routeIssue(_ lane: BNPlanLane) -> String? {
        guard let current else { return nil }
        return ChiefWork.routeIssue(lane, agents: current.agents, list: models(lane.agent))
    }

    func plan(_ plan: BNPlan, resolving: BNResolveWorkerAttempt?, generation: Int) async throws {
        guard plan.threadID == id.thread, let current,
              current.chief.plans.filter({ $0.planID == plan.planID }) == [plan] else { throw ConnectionError.stopped }
        let command: BNCommand.OneOf_Body
        if let resolving {
            guard let lane = plan.lanes.first(where: { $0.laneID == resolving.laneID }),
                  let task = lane.tasks.first(where: { $0.taskID == resolving.taskID }),
                  ChiefWork.resolve(plan, lane: lane, task: task, text: resolving.resolution) == resolving
            else { throw ConnectionError.stopped }
            command = .resolveWorkerAttempt(resolving)
        } else {
            guard let start = ChiefWork.start(plan), !plan.lanes.contains(where: { routeIssue($0) != nil })
            else { throw ConnectionError.stopped }
            command = .startReportedPlan(start)
        }
        let result = try await connection.chiefWorkReply(command, generation: generation, host: id.host)
        guard self.current != nil, case .plan(let updated) = result, updated.threadID == plan.threadID,
              updated.planID == plan.planID, updated.state == .running, updated.workRevision != plan.workRevision,
              ChiefWork.supported(updated), !PlanWords.waitsForYes(updated) else { throw ConnectionError.stopped }
    }

    public func changePlan(_ change: BNChangePlan.OneOf_Change, on plan: BNPlan) async throws -> BNPlan {
        guard let generation = await ready(), plan.threadID == id.thread,
              current?.chief.plans.filter({ $0.planID == plan.planID }) == [plan],
              let request = ChiefWork.planEdit(change, on: plan) else { throw ConnectionError.stopped }
        let result = try await connection.chiefWorkReply(.changeReportedPlan(request), generation: generation, host: id.host)
        guard current != nil, case .plan(let updated) = result, updated.threadID == plan.threadID,
              updated.planID == plan.planID, updated.workRevision != plan.workRevision, ChiefWork.supported(updated)
        else { throw ConnectionError.stopped }
        return updated
    }

    func read(_ target: BNReadChiefWork, change: BNChangeChiefRequest? = nil, generation: Int) async throws -> BNChiefWork {
        guard let work = current, work.isChiefThread(target.threadID), ChiefWork.valid(target),
              change == nil || change?.target == target else { throw ConnectionError.stopped }
        let command: BNCommand.OneOf_Body = change.map { .changeChiefRequest($0) } ?? .readChiefWork(target)
        let result = try await connection.chiefWorkReply(command, generation: generation, host: id.host)
        guard current?.isChiefThread(target.threadID) == true, case .chiefWork(let page) = result, try ChiefWork.accepts(page, for: target)
        else { throw ConnectionError.stopped }
        return page
    }
}

struct ChiefAttemptDetails: View {
    let attempt: BNWorkerAttempt

    var body: some View {
        VStack(alignment: .leading) {
            Text(ChiefWork.state(attempt)).font(.subheadline.weight(.semibold))
            if attempt.startedMs > 0 {
                let started = Date(timeIntervalSince1970: Double(attempt.startedMs) / 1_000).formatted()
                Text("Started \(started)").font(.caption).foregroundStyle(.secondary)
            }
            if attempt.endedMs > 0 {
                let ended = Date(timeIntervalSince1970: Double(attempt.endedMs) / 1_000).formatted()
                Text("Ended \(ended)").font(.caption).foregroundStyle(.secondary)
            }
            if !attempt.diagnostic.isEmpty { Text(verbatim: attempt.diagnostic).foregroundStyle(.orange) }
            if attempt.hasReport {
                let report = attempt.report
                Text(ChiefWork.claim(report) + " · " + report.summary)
                if !report.checks.isEmpty { Text("Reported checks · \(report.checks)") }
                if !report.remaining.isEmpty { Text("Remaining · \(report.remaining)") }
                if !report.question.isEmpty { Text(verbatim: report.question).bold() }
                if !report.evidence.isEmpty { Text("Worker evidence · \(report.evidence)") }
            }
            let route = [attempt.agent, attempt.model, attempt.effort].filter { !$0.isEmpty }.joined(separator: " · ")
            Text(route.isEmpty ? "Actual route unknown" : "Actual route · " + route)
                .font(.caption).foregroundStyle(.secondary)
            if !attempt.routeReason.isEmpty { Text(verbatim: attempt.routeReason).font(.caption) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
    }
}

/// Keeping both actions in one view prevents the legacy start path from accepting a newer plan.
public struct ReportedPlanControls: View {
    let plan: BNPlan
    let session: ChiefWorkSession?
    @State private var generation: Int?
    @State private var busy = false
    @State private var drafts: [String: String] = [:]
    @State private var sent: Data?
    @State private var failure: String?

    public init(plan: BNPlan, session: ChiefWorkSession?) {
        self.plan = plan
        self.session = session
    }

    private var ready: Bool {
        generation != nil && session?.current?.chief.plan(plan.planID) == plan && ChiefWork.supported(plan)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Worker reports required", systemImage: "checklist").font(.headline)
            Text("Each task needs a completion report and a successful turn. Approval covers planned pushes and opening reviews. You decide when to merge.")
                .font(.subheadline).foregroundStyle(.secondary)
            ForEach(plan.lanes, id: \.laneID) { lane in
                VStack(alignment: .leading, spacing: 5) {
                    let route = [lane.agent, lane.model, lane.effort].filter { !$0.isEmpty }.joined(separator: " · ")
                    Text(lane.title + " · " + (route.isEmpty ? "Host default" : route)).font(.subheadline.weight(.medium))
                    if !lane.routeReason.isEmpty { Text(verbatim: lane.routeReason).font(.caption).foregroundStyle(.secondary) }
                    if let issue = session?.routeIssue(lane) { Text(issue).font(.caption).foregroundStyle(.orange) }
                    if PlanWords.yes(plan) != nil, lane.state == .waiting {
                        let steps = lane.steps.filter { $0.state != .off }.map { step in
                            let name = step.agent.isEmpty ? "" : AgentKinds.name(ofAgent: step.agent, in: session?.current?.agents ?? [])
                            return PlanWords.title(of: step, agentName: name)
                        }
                        Text(steps.isEmpty ? "No review or owner test" : steps.joined(separator: " → ")).font(.caption)
                    }
                    ForEach(lane.tasks.filter(\.hasAttempt), id: \.taskID) { task in
                        attempt(lane, task)
                    }
                }
            }
            if ChiefState.isOpen(plan), !ready {
                Text("Open the current plan on a connected, compatible Mac to continue.").font(.caption)
            }
            if let error = failure { Text(error).font(.callout).foregroundStyle(.orange) }
            if let yes = PlanWords.yes(plan) {
                Text("To change a route, ask Chief for a revised proposal.").font(.caption).foregroundStyle(.secondary)
                Button(yes) { submit(nil) }
                    .buttonStyle(.borderedProminent)
                    .disabled(!ready || busy || sent == plan.workRevision || ChiefWork.start(plan) == nil
                              || plan.lanes.contains { session?.routeIssue($0) != nil })
                    .accessibilityIdentifier("plan.start")
            }
            if busy { ProgressView() }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: session?.id) { generation = await session?.ready() }
        .onChange(of: plan.workRevision) { failure = nil }
        .onDisappear { generation = nil }
    }

    @ViewBuilder private func attempt(_ lane: BNPlanLane, _ task: BNPlanTask) -> some View {
        let prompt = plan.workRevision.base64EncodedString() + "." + task.attempt.promptID
        if ChiefWork.canResolve(plan, lane: lane, task: task) {
            Text(verbatim: task.title).bold()
            ChiefAttemptDetails(attempt: task.attempt)
            TextField("How should the worker continue?", text: Binding(
                get: { drafts[prompt, default: ""] }, set: { drafts[prompt] = $0 }
            ), axis: .vertical)
            .textFieldStyle(.roundedBorder)
            .id(prompt)
            let request = ChiefWork.resolve(plan, lane: lane, task: task, text: drafts[prompt, default: ""])
            Button("Send resolution and start a fresh attempt") {
                if let request { submit(request) }
            }
            .disabled(!ready || request == nil || busy || sent == plan.workRevision)
        } else {
            DisclosureGroup(task.title + " · " + ChiefWork.state(task.attempt)) {
                ChiefAttemptDetails(attempt: task.attempt).frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.subheadline)
        }
    }

    private func submit(_ request: BNResolveWorkerAttempt?) {
        guard ready, let session, let generation, !busy, sent != plan.workRevision else { return }
        busy = true
        failure = nil
        sent = plan.workRevision
        Task {
            defer { busy = false }
            do {
                guard self.generation == generation else { throw ConnectionError.stopped }
                try await session.plan(plan, resolving: request, generation: generation)
            } catch let refusal as CommandError {
                guard session.current?.chief.plan(plan.planID) == plan else { return }
                sent = nil
                failure = refusal.message
            } catch {
                failure = "The Mac didn’t confirm the change. Check the latest plan before trying again."
            }
        }
    }
}
