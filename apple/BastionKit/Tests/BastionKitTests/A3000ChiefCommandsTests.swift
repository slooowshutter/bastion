import Foundation
import Testing

@testable import BastionKit

// Tests of card A3000: the nine commands of part 30 as calls of a
// `Connection` (CONTRACTS-30.md 2.3), against a host in memory that answers
// them with `ChiefSampleHost` and publishes its events on the `host` stream,
// as the fixture host of each app does. So one test goes the whole way: the
// call, the frame, the answer, the event, and the fold of the stores.

private let fast = ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0])
private let now = ChiefSamples.nowMs + 1_000

/// A host of protocol 2 in memory, with the sample of Chief.
private actor ChiefHost {
    private var queue: [Data?] = []
    private var waiter: CheckedContinuation<Data?, Never>?
    private var sample: ChiefSampleHost
    private var handle: UInt32 = 0
    private var seq: UInt64 = 0
    /// The arms of the commands that came, in order.
    private(set) var commands: [BNCommand.OneOf_Body] = []

    init(_ sample: ChiefSampleHost) {
        self.sample = sample
    }

    func next() async -> Data? {
        if !queue.isEmpty { return queue.removeFirst() }
        return await withCheckedContinuation { waiter = $0 }
    }

    func send(_ message: BNHostMessage) {
        guard let frame = try? FrameCodec.encode(message) else { return }
        if let waiter {
            self.waiter = nil
            waiter.resume(returning: frame)
        } else {
            queue.append(frame)
        }
    }

    private func publish(_ events: [BNHostEvent.OneOf_Event]) {
        for event in events {
            seq += 1
            var message = BNHostMessage()
            message.hostEvent.handle = handle
            message.hostEvent.seq = seq
            message.hostEvent.event = event
            send(message)
        }
    }

    func received(_ frame: Data) {
        guard case .message(let message)? = try? FrameCodec.decodeFromClient(frame) else { return }
        var reply = BNHostMessage()
        switch message.body {
        case .hello:
            reply.welcome.protocol = 2
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
        case .subscribe(let subscribe) where subscribe.stream == "host":
            handle = subscribe.handle
            reply.resumeReset.handle = subscribe.handle
            reply.resumeReset.reason = .snapshotOnly
            reply.resumeReset.epoch = 1
            reply.resumeReset.host.seq = seq
            var snapshot = BNHostSnapshot()
            snapshot.workspaces = sample.workspaces
            sample.fill(&snapshot)
            reply.resumeReset.host.snapshot = snapshot
            send(reply)
            // A failed action is in no snapshot: its event follows.
            publish(sample.afterSnapshot)
            return
        case .command(let command):
            guard let body = command.body else { return }
            commands.append(body)
            reply.commandResult.commandID = command.commandID
            if let answer = sample.answer(body, nowMs: now) {
                reply.commandResult.result = answer.result
                send(reply)
                publish(answer.events)
            } else {
                reply.commandResult.error.code = .invalidArgument
                reply.commandResult.error.message = "not a command of part 30"
                send(reply)
            }
            return
        default:
            return
        }
        send(reply)
    }
}

private struct ChiefDialer: TransportDialer {
    let host: ChiefHost
    func dial() async throws -> any Transport { ChiefTransport(host: host) }
}

private struct ChiefTransport: Transport {
    let host: ChiefHost
    func send(_ frame: Data) async throws { await host.received(frame) }
    func receive() async throws -> Data? { await host.next() }
    func close() async { await host.send(BNHostMessage()) }
}

/// What an app folds from the events of a connection.
private actor Folded {
    private(set) var work = WorkState()
    private(set) var host = HostState()

    func take(_ message: BNHostMessage) {
        _ = HostStore.reduce(&host, message)
        WorkStore.reduce(&work, message)
    }
}

/// Waits until the app folded what `holds` asks for.
private func wait(_ folded: Folded, _ what: Comment, until holds: @Sendable (WorkState) -> Bool) async throws -> WorkState {
    let deadline = ContinuousClock.now + .seconds(10)
    while true {
        let work = await folded.work
        if holds(work) { return work }
        guard ContinuousClock.now < deadline else {
            Issue.record(what)
            return work
        }
        try await Task.sleep(for: .milliseconds(5))
    }
}

private func workspace(_ id: String) -> BNWorkspace {
    var workspace = BNWorkspace()
    workspace.workspaceID = id
    workspace.projectID = "p"
    workspace.state = .ready
    return workspace
}

@Test func a3000_theNineCommandsGoThroughAConnectionAndTheirEventsAreFolded() async throws {
    let host = ChiefHost(ChiefSampleHost(workspaces: [workspace("ws-a")]))
    let connection = Connection(dialer: ChiefDialer(host: host), credentials: Credentials(deviceID: "d", token: "t", build: "b"), timing: fast)
    let folded = Folded()
    let events = connection.events
    let follow = Task {
        for await event in events {
            if case .host(let message) = event { await folded.take(message) }
        }
    }
    defer { follow.cancel() }
    await connection.start()

    // The snapshot: no home yet, the two open actions, the three items, the three plans; then the failed action.
    var work = try await wait(folded, "the snapshot and the failed action were not folded") { $0.chief.failed.count == 1 }
    #expect(work.chief.home == nil && work.chief.actions.count == 2 && work.chief.items.count == 3 && work.chief.plans.count == 3)

    // 240 open_chief.
    #expect(try await connection.openChief() == ChiefSamples.home)
    work = try await wait(folded, "the home was not folded") { $0.chief.home != nil && $0.chiefThreads.count == 2 }
    #expect(work.chiefProject?.chief == true && work.isChiefThread(ChiefSamples.threadID))

    // 241 set_workspace_level.
    let steered = try await connection.setWorkspaceLevel(.chiefSteers, of: "ws-a")
    #expect(steered.level == .chiefSteers && !steered.chiefThreadID.isEmpty)
    work = try await wait(folded, "the level was not folded") { $0.level(ofWorkspace: "ws-a") == .chiefSteers }

    // 242 decide_chief_action: an undo, and a draft sent with the owner's words.
    #expect(try await connection.decideChiefAction(ChiefSamples.heldActionID, .undo).state == .undone)
    let sent = try await connection.decideChiefAction(ChiefSamples.draftActionID, .send, text: "In euros.")
    #expect(sent.state == .done && sent.text == "In euros.")
    work = try await wait(folded, "the two actions did not leave") { $0.chief.actions.isEmpty }

    // 243 answer_chief_item.
    #expect(try await connection.answerChiefItem(ChiefSamples.questionItemID, choiceID: "eur").answeredMs == now)
    #expect(try await connection.answerChiefItem(ChiefSamples.resultItemID, choiceID: "wrong", note: "The cookie is lost.").note == "The cookie is lost.")
    work = try await wait(folded, "the two items did not leave") { $0.chief.items.count == 1 }

    // 244 read_plan and 245 list_plans.
    #expect(try await connection.readPlan(ChiefSamples.planID) == ChiefSamples.plan())
    #expect(try await connection.listPlans().map(\.planID) == [ChiefSamples.proposedPlanID, ChiefSamples.planID, ChiefSamples.changedPlanID])

    // 246 change_plan: each of its three changes.
    #expect(try await connection.changePlan(ChiefSamples.proposedPlanID, .dropTaskID("talks-task-3")).lanes[2].state == .dropped)
    var off = BNPlanStepSwitch()
    off.laneID = "lane-talk-button"
    off.kind = .ownerTest
    #expect(try await connection.changePlan(ChiefSamples.proposedPlanID, .step(off)).lanes[0].steps[0].state == .off)
    var said = BNPlanAnswer()
    said.number = 9
    said.answer = "The Run button"
    #expect(try await connection.changePlan(ChiefSamples.planID, .answer(said)).items[8].answer == "The Run button")
    work = try await wait(folded, "the answer was not folded") { $0.chief.plan(ChiefSamples.planID)?.items[8].answer == "The Run button" }

    // 247 start_plan, "Start" and "Yes, go on", and 248 stop_plan: one lane, then the whole plan.
    #expect(try await connection.startPlan(ChiefSamples.proposedPlanID).state == .running)
    #expect(try await connection.startPlan(ChiefSamples.changedPlanID).startedMs == now)
    work = try await wait(folded, "the yes to the change was not folded") { $0.chief.plan(ChiefSamples.changedPlanID).map(PlanWords.waitsForYes) == false }
    #expect(try await connection.stopPlan(ChiefSamples.planID, laneID: ChiefSamples.queueLaneID).lanes[0].state == .stopped)
    #expect(try await connection.stopPlan(ChiefSamples.planID).state == .stopped)
    work = try await wait(folded, "the stopped plan did not leave") { $0.chief.plan(ChiefSamples.planID) == nil }
    #expect(work.chief.plans.map(\.planID) == [ChiefSamples.proposedPlanID, ChiefSamples.changedPlanID])
    #expect(work.chief.plans.allSatisfy { $0.state == .running && !PlanWords.waitsForYes($0) })

    // A refusal of the host is thrown with its code.
    do {
        _ = try await connection.startPlan("gone")
        Issue.record("a plan that is not there started")
    } catch let error as CommandError {
        #expect(error.code == .notFound)
    }

    // Each call sent its own arm, once.
    let arms = await host.commands.map { command -> String in
        switch command {
        case .openChief: "open_chief"
        case .setWorkspaceLevel: "set_workspace_level"
        case .decideChiefAction: "decide_chief_action"
        case .answerChiefItem: "answer_chief_item"
        case .readPlan: "read_plan"
        case .listPlans: "list_plans"
        case .changePlan: "change_plan"
        case .startPlan: "start_plan"
        case .stopPlan: "stop_plan"
        default: "another"
        }
    }
    #expect(arms == [
        "open_chief", "set_workspace_level", "decide_chief_action", "decide_chief_action", "answer_chief_item", "answer_chief_item", "read_plan",
        "list_plans", "change_plan", "change_plan", "change_plan", "start_plan", "start_plan", "stop_plan", "stop_plan", "start_plan",
    ])
    // The events of Chief kept their place in the `host` stream: none was a gap.
    #expect(await folded.host.epoch == 1)
    await connection.stop()
}
