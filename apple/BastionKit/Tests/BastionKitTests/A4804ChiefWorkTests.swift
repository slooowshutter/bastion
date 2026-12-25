import Foundation
import Testing
@testable import BastionKit

private func reportedPlan() -> BNPlan {
    let task = BNPlanTask.with {
        $0.taskID = BastionID.make()
        $0.title = "Repair CSV export"
        $0.state = .waiting
    }
    let lane = BNPlanLane.with {
        $0.laneID = BastionID.make()
        $0.tasks = [task]
        $0.state = .waiting
        $0.routeReason = "Explicit choice"
        $0.agent = "codex"
    }
    return .with {
        $0.threadID = BastionID.make()
        $0.planID = BastionID.make()
        $0.state = .proposed
        $0.lanes = [lane]
        $0.requiresWorkerReports = true
        $0.workRevision = Data(BastionID.make().utf8)
    }
}

@Test func a4804_workCapabilityDoesNotSurviveReplacement() {
    var work = WorkState()
    for flag in [true, false] {
        var reset = BNHostMessage()
        reset.resumeReset.host.snapshot.supportsChiefWork = flag
        #expect(WorkStore.reduce(&work, reset))
        #expect(work.supportsChiefWork == flag)
    }
}

@Test func a4804_approvalPinsTheDisplayedRevisionAndKnowsNoLegacyFallback() throws {
    var plan = reportedPlan()
    let start = try #require(ChiefWork.start(plan))
    #expect(start.planID == plan.planID)
    #expect(start.workRevision == plan.workRevision)
    plan.lanes[0].model = "new-model"
    plan.workRevision = Data(BastionID.make().utf8)
    #expect(ChiefWork.start(plan) != start)
    plan.state = .running
    #expect(ChiefWork.start(plan) == nil)
    plan.changedMs = plan.startedMs + 1
    #expect(ChiefWork.start(plan) != nil)
    plan.lanes[0].state = .UNRECOGNIZED(1234)
    #expect(ChiefWork.start(plan) == nil)
    plan = reportedPlan()
    plan.workRevision = Data()
    #expect(ChiefWork.start(plan) == nil)
    plan = reportedPlan()
    plan.requiresWorkerReports = false
    #expect(ChiefWork.start(plan) == nil)
}

@Test func a4804_aClaimDoesNotConfirmCompletionOrAuthorizeResolution() throws {
    var plan = reportedPlan()
    plan.state = .running
    plan.lanes[0].state = .needsYou
    plan.lanes[0].tasks[0].state = .running
    var attempt = BNWorkerAttempt()
    attempt.promptID = BastionID.make()
    attempt.originalPromptID = BastionID.make()
    attempt.reportOnly = true
    attempt.report.outcome = .completed
    attempt.report.summary = "Worker said done"
    plan.lanes[0].tasks[0].attempt = attempt
    #expect(ChiefWork.state(attempt).contains("waiting"))
    #expect(!ChiefWork.canResolve(plan, lane: plan.lanes[0], task: plan.lanes[0].tasks[0]))
    attempt.outcome = .failed
    #expect(ChiefWork.state(attempt) == "Failed")
    attempt.outcome = .blocked
    attempt.report.outcome = .blocked
    attempt.report.question = "Which fixture?"
    plan.lanes[0].tasks[0].attempt = attempt
    let lane = plan.lanes[0], task = lane.tasks[0]
    #expect(ChiefWork.resolve(plan, lane: lane, task: task, text: "  ") == nil)
    let reply = try #require(ChiefWork.resolve(plan, lane: lane, task: task, text: "  Use B.  "))
    #expect(reply.promptID == attempt.originalPromptID)
    #expect(reply.workRevision == plan.workRevision)
    #expect(reply.resolution == "Use B.")
    plan.lanes[0].tasks[0].attempt.promptID = BastionID.make()
    #expect(ChiefWork.resolve(plan, lane: lane, task: task, text: "Use A.") == nil)
    plan.state = .stopped
    #expect(ChiefWork.resolve(plan, lane: plan.lanes[0], task: plan.lanes[0].tasks[0], text: "Use B.") == nil)
}

@Test func a4804_twoRequestsShareOneTaskAndOneMessageWithIndependentRevisions() throws {
    let plan = reportedPlan()
    let message = BNChiefWorkLink.with { $0.kind = .message; $0.chatID = plan.threadID; $0.promptID = BastionID.make() }
    let task = BNChiefWorkLink.with {
        $0.kind = .task
        $0.planID = plan.planID
        $0.laneID = plan.lanes[0].laneID
        $0.taskID = plan.lanes[0].tasks[0].taskID
    }
    let target = BNReadChiefWork.with { $0.threadID = plan.threadID }
    var page = BNChiefWork()
    page.checkedMs = 1
    page.target = target
    page.selectionRevision = Data(BastionID.make().utf8)
    #expect(try ChiefWork.accepts(page, for: target))
    #expect(ChiefWork.change(.create, in: page, link: message, title: "   ") == nil)
    let creation = try #require(ChiefWork.change(.create, in: page, link: message, title: "CSV"))
    #expect(creation.selectionRevision == page.selectionRevision)
    #expect(creation.requestID.isEmpty)
    page.requests = ["CSV", "Dashboard speed"].map { title in
        .with {
            $0.title = title
            $0.requestID = BastionID.make()
            $0.revision = Data(BastionID.make().utf8)
            $0.threadID = plan.threadID
            $0.links = [message, task]
        }
    }
    var row = BNChiefWorkEntry()
    row.link = task
    row.requestIds = page.requests.map(\.requestID)
    row.inputTokens = 55
    page.work = [row]
    #expect(try ChiefWork.accepts(page, for: target))
    let owner = page.requests[0]
    #expect(ChiefWork.change(.attach, in: page, request: owner, link: task) == nil)
    let detach = try #require(ChiefWork.change(.detach, in: page, request: owner, link: task))
    #expect(detach.link == task)
    #expect(detach.revision == owner.revision)
    #expect(detach.requestID == owner.requestID)
    page.requests[0].revision = Data(BastionID.make().utf8)
    #expect(ChiefWork.change(.detach, in: page, request: owner, link: task) == nil)
    page.cut = true
    #expect(ChiefWork.change(.create, in: page, link: message, title: "CSV") == nil)
    var other = target
    other.threadID = BastionID.make()
    #expect(try !ChiefWork.accepts(page, for: other))
    page.requests[0].title = String(repeating: "A", count: Limits.chiefReadMaxBytes)
    #expect(try !ChiefWork.accepts(page, for: target))
}

@Test func a4804_messageLinksUsePromptIdentityEvenWithinASingleTurn() {
    let turn = BastionID.make()
    var state = ChatState()
    state.chat.chatID = BastionID.make()
    let prompts = [BastionID.make(), BastionID.make(), BastionID.make()]
    for id in prompts {
        let item = BNItem.with { $0.itemID = "prompt-" + id; $0.kind = .userMessage }
        state.entries.append(ChatEntry(id: item.itemID, turnID: turn, tsMs: 1, body: .item(item)))
    }
    state.entries[2].author = .bastion
    let sources = ChiefLinkChoice.messages(state, thread: state.chat.chatID)
    #expect(sources.map(\.source.promptID) == [prompts[1], prompts[0]])
    #expect(ChiefLinkChoice.messages(state, thread: BastionID.make()).isEmpty)
}

@Test func a4804_crossConversationAssignmentPreservesTheResponsibleThread() throws {
    let owner = BastionID.make()
    let other = BastionID.make()
    let message = BNChiefWorkLink.with { $0.kind = .message; $0.chatID = owner; $0.promptID = BastionID.make() }
    let followup = BNChiefWorkLink.with { $0.kind = .message; $0.chatID = other; $0.promptID = BastionID.make() }
    let target = BNReadChiefWork.with { $0.threadID = owner }
    var page = BNChiefWork()
    page.checkedMs = 1
    page.target = target
    page.selectionRevision = Data(BastionID.make().utf8)
    let request = BNChiefRequest.with {
        $0.title = "Investigate the dashboard"
        $0.threadID = owner
        $0.requestID = BastionID.make()
        $0.links = [message]
        $0.revision = Data(BastionID.make().utf8)
    }
    page.requests = [request]
    #expect(ChiefWork.change(.create, in: page, link: followup, title: "Wrong conversation") == nil)
    #expect(ChiefWork.change(.detach, in: page, request: request, link: message) == nil)
    let change = try #require(ChiefWork.change(.attach, in: page, request: request, link: followup))
    #expect(change.target.threadID == owner)
    #expect(change.link.chatID == other)
    page.requests[0].links.append(followup)
    page.requests[0].revision = Data(BastionID.make().utf8)
    let filtered = BNReadChiefWork.with { $0.threadID = other; $0.chatID = other; $0.promptID = followup.promptID }
    page.target = filtered
    #expect(try ChiefWork.accepts(page, for: filtered))
    #expect(ChiefWork.change(.detach, in: page, request: request, link: followup) == nil)
    let correction = try #require(ChiefWork.change(.detach, in: page, request: page.requests[0], link: followup))
    #expect(correction.target == filtered)
    #expect(correction.requestID == request.requestID)
    #expect(correction.link == followup)
    page.requests[0].links.removeLast()
    #expect(try !ChiefWork.accepts(page, for: filtered))
}

@Test func a4804_decisionAndStopShareLinkedFactsWithoutDuplicatingTheTask() {
    let plan = reportedPlan()
    let item = BNChiefWorkLink.with { $0.kind = .item; $0.itemID = BastionID.make() }
    let task = BNChiefWorkLink.with {
        $0.kind = .task
        $0.planID = plan.planID
        $0.laneID = plan.lanes[0].laneID
        $0.taskID = plan.lanes[0].tasks[0].taskID
    }
    var page = BNChiefWork()
    page.requests = ["CSV", "Dashboard speed"].map { title in
        .with {
            $0.title = title
            $0.requestID = BastionID.make()
            $0.links = [item, task]
        }
    }
    page.work = [.with { $0.link = task; $0.title = "Prepare the sample"; $0.requestIds = page.requests.map(\.requestID) }]
    let decision = ChiefImpact(page, itemID: item.itemID, revision: item.sourceRevision)
    #expect(decision.requests == ["CSV", "Dashboard speed"])
    #expect(decision.tasks == ["Prepare the sample"])
    #expect(ChiefImpact(page, planID: plan.planID, laneID: task.laneID) == decision)
    #expect(ChiefImpact(page, planID: plan.planID, laneID: BastionID.make()).requests.isEmpty)
    page.requests.removeLast()
    #expect(ChiefImpact(page, planID: plan.planID, laneID: "").incomplete)
    page.cut = true
    #expect(ChiefImpact(page, itemID: item.itemID, revision: item.sourceRevision).incomplete)
}

@Test func a4804_routeRemovalWaitsForANewProposalWithoutChangingTheSelection() {
    var plan = reportedPlan()
    plan.lanes[0].model = "chosen"
    plan.lanes[0].effort = "high"
    let lane = plan.lanes[0]
    let agent = BNAgent.with { $0.kind = .codex; $0.agentID = lane.agent }
    var list = BNModelList()
    list.models = [.with { $0.id = lane.model }]
    list.efforts = [lane.effort]
    #expect(ChiefWork.routeIssue(lane, agents: [agent], list: list) == nil)
    #expect(ChiefWork.routeIssue(lane, agents: [], list: list) != nil)
    list.models.removeAll()
    #expect(ChiefWork.routeIssue(lane, agents: [agent], list: list) != nil)
    #expect(plan.lanes[0] == lane)
    plan.lanes[0].tasks[0].state = .dropped
    #expect(ChiefWork.start(plan) == nil)
}

@Test func a4804_checkedWorkCannotBeReplayedOnADifferentConnectionOrSentUnchecked() async throws {
    let host = BastionID.make()
    let plan = reportedPlan()
    let start = try #require(ChiefWork.start(plan))
    let body = BNCommand.OneOf_Body.startReportedPlan(start)
    func send(_ body: BNClientMessage.OneOf_Body) throws -> ReplayLine {
        .init(n: 1, conn: 1, direction: .client, frame: try FrameCodec.encode(BNClientMessage.with { $0.body = body }))
    }
    func receive(_ body: BNHostMessage.OneOf_Body) throws -> ReplayLine {
        .init(n: 2, conn: 1, direction: .host, frame: try FrameCodec.encode(BNHostMessage.with { $0.body = body }))
    }
    let handshake = try [
        send(.hello(.with { $0.protocol = Limits.protocolVersion })),
        receive(.welcome(.with { $0.protocol = Limits.protocolVersion; $0.hostID = host })),
        send(.subscribe(.with { $0.handle = 1; $0.stream = StreamName.host.name }))
    ]
    let id = BastionID.make()
    let checked = try send(.command(.with { $0.commandID = id; $0.body = body }))
    let success = try receive(.commandResult(.with { $0.commandID = id; $0.plan = plan }))
    let wire = ReplayDialer(connections: [handshake + [checked], handshake + [checked, success, checked]])
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    for command in [body, .changeReportedPlan(.init()), .resolveWorkerAttempt(.init()), .readChiefWork(.init()), .changeChiefRequest(.init())] {
        await #expect(throws: CommandError.self) { try await client.run(command) }
    }
    await #expect(throws: ConnectionError.stopped) {
        try await client.chiefWorkReply(body, generation: generation, host: BastionID.make())
    }
    await #expect(throws: ConnectionError.stopped) {
        try await client.chiefWorkReply(body, generation: generation, host: host)
    }
    let next = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) {
        try await client.chiefWorkReply(body, generation: generation, host: host)
    }
    let result = try await client.chiefWorkReply(body, generation: next, host: host)
    #expect(result == .plan(plan))
    let commands = try await wire.clientFramesByConnection().joined().compactMap { frame -> BNCommand? in
        guard case .message(let packet) = try FrameCodec.decodeFromClient(frame),
              case .command(let command) = packet.body else { return nil }
        return command
    }
    #expect(commands.count == 2 && Set(commands.map(\.commandID)).count == 2)
    #expect(commands.allSatisfy { $0.body == body })
    #expect(await wire.allMismatches().isEmpty)
}

@Test func a4804_decisionsUseTheExactOpenBodyAndRejectReplacements() throws {
    var plan = reportedPlan()
    plan.items = [.with { $0.number = 1; $0.kind = .questionForOwner; $0.note = "Café" }]
    var state = WorkState()
    state.chief.plans = [plan]
    state.chief.items = [.with {
        $0.itemID = BastionID.make()
        $0.threadID = plan.threadID
        $0.title = "Approve?"
        $0.body = "Café"
        $0.kind = .question
        $0.createdMs = 1
        $0.choices = [.with { $0.choiceID = "one" }, .with { $0.choiceID = "two" }]
    }]
    let choices = try ChiefLinkChoice.sources(state, thread: plan.threadID)
    let item = try #require(choices.first { $0.source.kind == .item }?.source)
    let question = try #require(choices.first { $0.source.kind == .question }?.source)
    #expect(try ChiefLinkChoice.isCurrent(item, in: state))
    #expect(try ChiefLinkChoice.isCurrent(question, in: state))
    state.chief.items[0].choices.reverse()
    #expect(try !ChiefLinkChoice.isCurrent(item, in: state))
    state.chief.items[0].choices.reverse()
    state.chief.items[0].answeredMs = 2
    state.chief.items[0].choiceID = "one"
    state.chief.items[0].note = "Yes"
    #expect(try ChiefLinkChoice.revision(state.chief.items[0]) == item.sourceRevision)
    #expect(try !ChiefLinkChoice.isCurrent(item, in: state))
    state.chief.plans[0].items[0].answer = "Yes"
    #expect(try ChiefLinkChoice.isCurrent(question, in: state))
    state.chief.plans[0].items[0].note = "Cafe\u{301}"
    #expect(try !ChiefLinkChoice.isCurrent(question, in: state))
}

@Test func a4804_planAnswersDropsAndSwitchesCarryTheDisplayedRevision() throws {
    var plan = reportedPlan()
    plan.items = [.with { $0.number = 1; $0.kind = .questionForOwner; $0.note = "Use sample B?" }]
    plan.lanes[0].steps = [.with { $0.kind = .review; $0.state = .waiting }]
    let answer = BNChangePlan.OneOf_Change.answer(.with { $0.number = 1; $0.answer = "Use A." })
    let step = BNChangePlan.OneOf_Change.step(.with {
        $0.laneID = plan.lanes[0].laneID
        $0.kind = .review
        $0.on = false
    })
    for edit in [answer, step, .dropTaskID(plan.lanes[0].tasks[0].taskID)] {
        let checked = try #require(ChiefWork.planEdit(edit, on: plan))
        #expect(checked.change.planID == plan.planID)
        #expect(checked.change.change == edit)
        #expect(checked.workRevision == plan.workRevision)
    }
    #expect(ChiefWork.planEdit(.dropTaskID(BastionID.make()), on: plan) == nil)
    #expect(ChiefWork.planEdit(.answer(.with { $0.number = 1; $0.answer = "  " }), on: plan) == nil)
    plan.items[0].answer = "Already answered"
    #expect(ChiefWork.planEdit(answer, on: plan) == nil)
    plan.requiresWorkerReports = false
    #expect(ChiefWork.planEdit(step, on: plan) == nil)
}

@Test func a4804_completionNeedsMatchingHostAndReportOutcomes() {
    var worker = BNWorkerAttempt()
    worker.promptID = BastionID.make()
    worker.outcome = .completed
    #expect(ChiefWork.state(worker) == "Completion unconfirmed")
    #expect(!ChiefWork.valid(worker))
    worker.report.outcome = .completed
    #expect(ChiefWork.state(worker) == "Completed")
    worker.outcome = .interrupted
    #expect(ChiefWork.state(worker) == "Interrupted")
    #expect(ChiefWork.claim(worker.report) == "Worker reported completion")
    worker.outcome = .partial
    #expect(!ChiefWork.valid(worker))
    worker.report.outcome = .partial
    #expect(ChiefWork.valid(worker))
    worker.clearReport()
    worker.reportOnly = true
    worker.outcome = .unspecified
    #expect(ChiefWork.state(worker) == "Waiting for a missing report")
}
