import Foundation
import Testing

@testable import PitwallKit
@testable import PitwallPhoneUI

// Test support of card A710: a notification center that records, and a model
// with one record of the scripted host, its notifier begun, the app holding
// its connections in the background.

/// The notification center, told by the test. No test touches the real one.
@MainActor
final class A710Center: PhoneNotificationCenter {
    var state: PhoneNotificationPermission = .allowed
    /// What the owner answers to the dialog.
    var grant = true
    private(set) var asks = 0
    private(set) var begun = 0
    private(set) var posted: [PhoneLocalNotification] = []
    private(set) var respond: (@MainActor @Sendable (PhoneNotificationResponse) async -> Void)?

    func begin(respond: @escaping @MainActor @Sendable (PhoneNotificationResponse) async -> Void) {
        begun += 1
        self.respond = respond
    }

    func permission() async -> PhoneNotificationPermission { state }

    func askPermission() async -> Bool {
        asks += 1
        state = grant ? .allowed : .denied
        return grant
    }

    func post(_ notification: PhoneLocalNotification) async throws {
        posted.append(notification)
    }

    var identifiers: [String] { posted.map(\.identifier) }
}

/// The clock of the gap, moved by the test.
@MainActor
final class A710Clock {
    var date = Date(timeIntervalSince1970: 1_800_000_000)
    func advance(_ seconds: TimeInterval) { date = date.addingTimeInterval(seconds) }
}

/// One setup of the notifications on the scripted host.
@MainActor
struct A710Setup {
    let model: PhoneModel
    let host: PhoneTestHost
    let record: HostRecord
    let folder: PhoneTempFolder
    let notifier: LocalNotifier
    let center: A710Center
    let clock: A710Clock

    /// The chat "chat-1" of "ws-1" is `running` with `lastSeq` 0; its stream
    /// gives `session`. The app holds its connections (`setActive(true)`)
    /// and is in the background unless `inFront`.
    /// `gate`: the transports of the model go through it. `start` false:
    /// the app was started for an action, with no scene: the model only
    /// reads its records, nothing is active.
    static func make(
        session: PWSessionReset = phoneSession(), bundle: String? = "com.marclamy.bastion", center: A710Center = A710Center(),
        actionWait: TimeInterval = 5, inFront: Bool = false, gate: A710Gate = A710Gate(), start: Bool = true
    ) async throws -> A710Setup {
        let folder = try PhoneTempFolder().make()
        let host = PhoneTestHost()
        await host.set(snapshot: phoneSnapshot(chatState: .running))
        await host.set(session: session, for: "chat-1")
        let keys = MemoryDeviceKeys()
        let record = try await pairedRecord(host: host, keys: keys)
        try folder.records.save([record])
        let model = PhoneModel(
            records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
            build: "test", makeDialer: { A710Dialer(inner: PhoneTestDialer(host: host, url: $0), gate: gate) }, hasTailnet: { true },
            timing: phoneTestTiming)
        let clock = A710Clock()
        // The end of a gap is waited for in short steps of the wall clock; the test moves `clock`.
        let notifier = LocalNotifier(
            model: model, bundleIdentifier: bundle, makeCenter: { center }, approvalWait: 3, actionWait: actionWait, now: { clock.date },
            sleep: { _ in try await Task.sleep(for: .milliseconds(10)) })
        notifier.begin()
        guard start else {
            model.loadRecords()
            return A710Setup(model: model, host: host, record: record, folder: folder, notifier: notifier, center: center, clock: clock)
        }
        model.start()
        model.setActive(true, chatID: nil)
        notifier.sceneChanged(active: inFront)
        await phoneEventually("ready and current") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
        return A710Setup(model: model, host: host, record: record, folder: folder, notifier: notifier, center: center, clock: clock)
    }

    /// `chat_upserted` of "chat-1" with this state.
    func upsert(_ state: PWSessionState, pending: UInt32 = 0, lastSeq: UInt64 = 0, workspace: String = "ws-1") async throws {
        var chat = phoneSnapshot(chat: "chat-1", chatState: state, lastSeq: lastSeq).chats[0]
        chat.pendingApprovals = pending
        chat.workspaceID = workspace
        var event = PWHostEvent()
        event.chatUpserted = chat
        try await host.pushHostEvent(event)
    }

    /// The `answer_approval` commands that the host got.
    func answers() async -> [PWAnswerApproval] {
        await host.commands.compactMap { if case .answerApproval(let answer) = $0 { answer } else { nil } }
    }

    func end() async {
        await model.stop()
        folder.remove()
    }
}

/// The reset of "chat-1" with one approval that waits, `request`.
func a710_session(_ request: PWApprovalRequested = a710_request(), state: PWSessionState = .requiresAction) -> PWSessionReset {
    var reset = phoneSession(seq: 1)
    reset.chat.state = state
    reset.chat.pendingApprovals = 1
    reset.chat.lastSeq = 1
    var event = PWAgentEvent()
    event.seq = 1
    event.approvalRequested = request
    reset.pendingApprovals = [event]
    return reset
}

/// The payload of a local notification of "chat-1" of the scripted host.
func a710_payload(_ requestID: String? = "req-1", push: Bool = false) -> PushPayload {
    PushPayload(hostID: phoneTestHostID, chatID: "chat-1", kind: push ? .needsYou : nil, requestID: requestID, isPush: push)
}

/// What the transports of a setup let through: with `swallow`, an
/// `answer_approval` never reaches the host (a host that does not answer).
actor A710Gate {
    private(set) var swallow = false
    private(set) var swallowed = 0

    func set(swallow: Bool) { self.swallow = swallow }
    func took() { swallowed += 1 }
}

/// `PhoneTestDialer` through an `A710Gate`.
struct A710Dialer: TransportDialer {
    let inner: PhoneTestDialer
    let gate: A710Gate
    var endpoint: URL? { inner.endpoint }

    func dial() async throws -> any Transport {
        A710Transport(inner: try await inner.dial(), gate: gate)
    }
}

struct A710Transport: Transport {
    let inner: any Transport
    let gate: A710Gate

    func send(_ frame: Data) async throws {
        if await gate.swallow, case .message(let message) = try FrameCodec.decodeFromClient(frame), case .command(let command)? = message.body,
            case .answerApproval? = command.body
        {
            await gate.took()
            return
        }
        try await inner.send(frame)
    }

    func receive() async throws -> Data? { try await inner.receive() }
    func close() async { await inner.close() }
}
