import Foundation
import SwiftUI
import Testing

@testable import PitwallKit
@testable import PitwallPhoneUI

// Tests of card A721 for what the acceptance tests do not reach: each way
// that a trip to the background ends, the rows that change nothing, the
// presence, and the folder. No test sleeps a fixed time: the keep runs on
// `A721Clock`, which a test ends by hand, and a check that something did not
// happen waits for a later sign that the app went past the point where it
// would have happened.

/// The clock of the keep, given to `AppLife`: a wait ends when the test says
/// so (`fire`), or when it is cancelled.
@MainActor
final class A721Clock {
    private var waiters: [Int: CheckedContinuation<Void, any Error>] = [:]
    private var next = 0

    /// The waits that are open now.
    var waiting: Int { waiters.count }

    func wait(_ seconds: TimeInterval) async throws {
        let id = next
        next += 1
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else {
                    waiters[id] = continuation
                }
            }
        } onCancel: {
            Task { @MainActor in self.waiters.removeValue(forKey: id)?.resume(throwing: CancellationError()) }
        }
    }

    /// The time ran out for every wait that is open.
    func fire() {
        let open = waiters
        waiters = [:]
        for continuation in open.values { continuation.resume() }
    }

    /// Waits until the keep of a trip waits on this clock, then ends it.
    func endKeep() async {
        await phoneEventually("the keep waits") { self.waiting > 0 }
        fire()
    }
}

/// A life whose system gives no background time: the end handler is called
/// at once, as `SystemPhoneLife` does when iOS returns an invalid task.
@MainActor
final class A721NoTimeLife: PhoneLife {
    let phases: AsyncStream<PhoneScenePhase>
    private let emit: AsyncStream<PhoneScenePhase>.Continuation
    private(set) var begun = 0
    private(set) var ended = 0

    init() { (phases, emit) = AsyncStream.makeStream(of: PhoneScenePhase.self) }

    func send(_ phase: PhoneScenePhase) { emit.yield(phase) }
    func finish() { emit.finish() }

    func beginBackground(_ expired: @escaping @MainActor @Sendable () -> Void) -> @MainActor @Sendable () -> Void {
        begun += 1
        expired()
        return { [weak self] in self?.ended += 1 }
    }
}

private typealias Running = (PhoneModel, FakeLife, PhoneTestHost, PhoneTempFolder, Task<Void, Never>, A721Clock)

@MainActor
private func running() async throws -> Running {
    let host = PhoneTestHost()
    let folder = try PhoneTempFolder().make()
    let keys = MemoryDeviceKeys()
    try folder.records.save([try await pairedRecord(host: host, keys: keys)])
    let life = FakeLife()
    let model = phoneModel(folder, host: host, keys: keys, life: life)
    let clock = A721Clock()
    let runner = Task { await AppLife(model: model, keep: 60, wait: clock.wait).run() }
    return (model, life, host, folder, runner, clock)
}

/// Waits until the model answered a round trip on its connection, so that
/// what was asked before it has reached the host.
@MainActor
private func roundTrip(_ model: PhoneModel, _ host: PhoneTestHost, record: String? = nil) async {
    let pings = await host.pings
    model.probe(recordID: record ?? model.hosts.first?.id ?? "")
    await phoneEventually("a round trip") { await host.pings > pings }
}

@MainActor @Test func a721_inactiveChangesNothing() async throws {
    let (model, life, host, folder, runner, _) = try await running()
    defer { folder.remove() }
    life.send(.active)
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    life.send(.inactive)
    life.send(.inactive)
    life.send(.background)
    life.send(.inactive)
    await phoneEventually("one task") { life.begun == 1 }
    life.send(.active)
    await phoneEventually("ended") { life.ended == 1 }
    #expect(life.begun == 1, "an inactive phase begins no task")
    #expect(model.hosts.first?.state == .ready)
    #expect(await host.dials == 1)
    life.finish()
    await runner.value
    await model.stop()
}

@MainActor @Test func a721_inactiveBeginsNoTask() async throws {
    let (model, life, host, folder, runner, _) = try await running()
    defer { folder.remove() }
    life.send(.active)
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    let pings = await host.pings
    life.send(.inactive)
    life.send(.inactive)
    life.send(.active)
    await phoneEventually("probed at the return") { await host.pings > pings }
    #expect(life.begun == 0 && life.ended == 0)
    life.finish()
    await runner.value
    #expect(life.begun == 0 && life.ended == 0)
    #expect(model.hosts.first?.state == .ready)
    await model.stop()
}

@MainActor @Test func a721_twoBackgroundsAreOneTrip() async throws {
    let (model, life, host, folder, runner, clock) = try await running()
    defer { folder.remove() }
    life.send(.active)
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    life.send(.background)
    life.send(.background)
    await clock.endKeep()
    await phoneEventually("stopped") { model.hosts.first?.state == .disconnected }
    await phoneEventually("the task ended") { life.ended == 1 }
    #expect(life.begun == 1)
    #expect(await host.openConnections() == 0)
    life.finish()
    await runner.value
    await model.stop()
}

@MainActor @Test func a721_expiredThenTimeStopsOnce() async throws {
    let (model, life, host, folder, runner, clock) = try await running()
    defer { folder.remove() }
    life.send(.active)
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    life.send(.background)
    await phoneEventually("a task") { life.begun == 1 }
    life.expireNow()
    life.expireNow()
    await phoneEventually("ended") { life.ended == 1 }
    clock.fire()
    life.send(.active)
    await phoneEventually("started again") { await host.dials == 2 && model.hosts.first?.state == .ready }
    // The handler of the old trip comes late: it stops nothing.
    life.expireNow()
    clock.fire()
    await roundTrip(model, host)
    #expect(model.hosts.first?.state == .ready)
    #expect(await host.openConnections() == 1, "one close for the trip: the first socket")
    #expect(life.ended == 1 && life.begun == 1)
    life.finish()
    await runner.value
    await model.stop()
}

@MainActor @Test func a721_oneTripStopsOnlyOnce() async throws {
    let (model, life, host, folder, runner, clock) = try await running()
    defer { folder.remove() }
    life.send(.active)
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    life.send(.background)
    await phoneEventually("a task") { life.begun == 1 }
    life.expireNow()
    await phoneEventually("stopped, task ended") { life.ended == 1 && model.hosts.first?.state == .disconnected }
    // Still in the background: a connection starts (a notification action), then the handler and the clock come again.
    model.start(recordID: model.hosts[0].id)
    await phoneEventually("connected in the background") { await host.dials == 2 && model.hosts.first?.state == .ready }
    life.expireNow()
    clock.fire()
    await roundTrip(model, host)
    #expect(model.hosts.first?.state == .ready, "the trip stopped once")
    #expect(await host.openConnections() == 1)
    life.finish()
    await runner.value
    await model.stop()
}

@MainActor @Test func a721_timeThenExpiredStopsOnce() async throws {
    let (model, life, host, folder, runner, clock) = try await running()
    defer { folder.remove() }
    life.send(.active)
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    life.send(.background)
    await clock.endKeep()
    await phoneEventually("stopped by the time") { life.ended == 1 }
    life.send(.active)
    await phoneEventually("started again") { await host.dials == 2 && model.hosts.first?.state == .ready }
    life.expireNow()
    await roundTrip(model, host)
    #expect(model.hosts.first?.state == .ready, "an end handler that comes after the end stops nothing")
    #expect(await host.openConnections() == 1)
    #expect(life.ended == 1)
    life.finish()
    await runner.value
    await model.stop()
}

@MainActor @Test func a721_eachTripGetsItsOwnTaskAndEnd() async throws {
    let (model, life, host, folder, runner, clock) = try await running()
    defer { folder.remove() }
    life.send(.active)
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    for trip in 1...3 {
        life.send(.background)
        await phoneEventually("task \(trip)") { life.begun == trip }
        life.send(.active)
        await phoneEventually("end \(trip)") { life.ended == trip }
    }
    #expect(model.hosts.first?.state == .ready)
    #expect(await host.dials == 1, "each return came before the keep: nothing stopped")
    #expect(clock.waiting == 0, "the timer of each trip is gone")
    life.finish()
    await runner.value
    await model.stop()
}

@MainActor @Test func a721_streamEndInBackgroundEndsTheTask() async throws {
    let (model, life, host, folder, runner, _) = try await running()
    defer { folder.remove() }
    life.send(.active)
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    life.send(.background)
    await phoneEventually("a task") { life.begun == 1 }
    life.finish()
    await runner.value
    #expect(life.ended == 1, "the task ends when the life ends")
    #expect(model.hosts.first?.state == .ready, "no stop for a life that ended")
    #expect(await host.dials == 1)
    await model.stop()
}

@MainActor @Test func a721_backgroundBeforeAnyActiveStillEnds() async throws {
    let (model, life, host, folder, runner, clock) = try await running()
    defer { folder.remove() }
    life.send(.background)
    await clock.endKeep()
    await phoneEventually("ended") { life.ended == 1 }
    #expect(await host.dials == 0, "nothing was started")
    life.send(.active)
    await phoneEventually("started at the first active") { model.hosts.first?.state == .ready }
    #expect(await host.dials == 1)
    life.finish()
    await runner.value
    await model.stop()
}

@MainActor @Test func a721_activeTwiceStartsOnce() async throws {
    let (model, life, host, folder, runner, _) = try await running()
    defer { folder.remove() }
    life.send(.active)
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    life.send(.active)
    life.send(.active)
    await phoneEventually("probed") { await host.pings >= 2 }
    #expect(await host.dials == 1)
    #expect(model.hosts.count == 1)
    life.finish()
    await runner.value
    await model.stop()
}

// MARK: When iOS gives no time, and a return while a stop runs

@MainActor @Test func a721_noBackgroundTimeStopsAtOnce() async throws {
    let host = PhoneTestHost()
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let keys = MemoryDeviceKeys()
    try folder.records.save([try await pairedRecord(host: host, keys: keys)])
    let life = A721NoTimeLife()
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: life, names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { PhoneTestDialer(host: host, url: $0) }, hasTailnet: { true }, timing: phoneTestTiming)
    let clock = A721Clock()
    let runner = Task { await AppLife(model: model, keep: 60, wait: clock.wait).run() }
    life.send(.active)
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    life.send(.background)
    await phoneEventually("stopped, with the clock never ended") { model.hosts.first?.state == .disconnected }
    await phoneEventually("the socket closed") { await host.openConnections() == 0 }
    await phoneEventually("the task ended") { life.ended == 1 }
    #expect(life.begun == 1)
    await phoneEventually("no timer left") { clock.waiting == 0 }
    life.send(.active)
    await phoneEventually("started again") { await host.dials == 2 && model.hosts.first?.state == .ready }
    life.finish()
    await runner.value
    await model.stop()
}

@MainActor @Test func a721_returnWhileTheStopRuns() async throws {
    let (model, life, host, folder, runner, _) = try await running()
    defer { folder.remove() }
    life.send(.active)
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    life.send(.background)
    await phoneEventually("a task") { life.begun == 1 }
    life.expireNow()
    life.send(.active)
    await phoneEventually("connected again") { await host.dials == 2 && model.hosts.first?.state == .ready }
    await roundTrip(model, host)
    #expect(model.hosts.first?.state == .ready, "the stop of the trip came before the start of the return")
    #expect(await host.openConnections() == 1)
    life.finish()
    await runner.value
    await model.stop()
}

// MARK: Presence

@MainActor @Test func a721_presenceNamesTheChatOnScreen() async throws {
    let (model, life, host, folder, runner, _) = try await running()
    defer { folder.remove() }
    await host.set(snapshot: phoneSnapshot())
    life.send(.active)
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    await phoneEventually("presence") { await host.presences.count >= 1 }
    model.setActive(true, chatID: "chat-7")
    await phoneEventually("with the chat") { await host.presences.last?.chatID == "chat-7" }
    model.setActive(true, chatID: nil)
    await phoneEventually("with no chat") { await host.presences.last?.chatID == "" }
    #expect(await host.presences.allSatisfy(\.active), "the phone never sends active false")
    life.finish()
    await runner.value
    await model.stop()
}

@MainActor @Test func a721_inactivePresenceIsNeverSent() async throws {
    let (model, life, host, folder, runner, _) = try await running()
    defer { folder.remove() }
    life.send(.active)
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    await phoneEventually("presence") { await host.presences.count >= 1 }
    model.setActive(false, chatID: "chat-1")
    #expect(model.presence == PhonePresence(active: false, chatID: "chat-1"), "kept for the next connection")
    model.setActive(true, chatID: "after")
    await phoneEventually("the next one") { await host.presences.last?.chatID == "after" }
    #expect(await host.presences.contains { $0.chatID == "chat-1" } == false, "nothing was sent for the inactive one")
    life.finish()
    await runner.value
    await model.stop()
}

@MainActor @Test func a721_presenceWaitsForAConnectionThatIsNotReady() async throws {
    let host = PhoneTestHost()
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let keys = MemoryDeviceKeys()
    try folder.records.save([try await pairedRecord(host: host, keys: keys)])
    let model = phoneModel(folder, host: host, keys: keys)
    model.start()
    model.setActive(true, chatID: "chat-2")
    #expect(model.presence == PhonePresence(active: true, chatID: "chat-2"))
    await phoneEventually("sent when it became ready") { await host.presences.contains { $0.chatID == "chat-2" } }
    await model.stop()
}

@MainActor @Test func a721_presenceIsSentAgainOnReturnBeforeTheKeep() async throws {
    let (model, life, host, folder, runner, _) = try await running()
    defer { folder.remove() }
    await host.set(snapshot: phoneSnapshot())
    await host.set(session: phoneSession(), for: "chat-1")
    life.send(.active)
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    await phoneEventually("presence") { await host.presences.count >= 1 }
    model.watchChat("chat-1", on: model.hosts[0].id)
    let sent = await host.presences.count
    life.send(.background)
    await phoneEventually("a task") { life.begun == 1 }
    life.send(.active)
    await phoneEventually("again, with the chat on screen") {
        let all = await host.presences
        return all.count > sent && all.last?.chatID == "chat-1"
    }
    life.finish()
    await runner.value
    await model.stop()
}

@MainActor @Test func a721_presenceIsSentAgainOnReturnAfterAStop() async throws {
    let (model, life, host, folder, runner, clock) = try await running()
    defer { folder.remove() }
    await host.set(snapshot: phoneSnapshot())
    await host.set(session: phoneSession(), for: "chat-1")
    life.send(.active)
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    await phoneEventually("presence") { await host.presences.count >= 1 }
    model.watchChat("chat-1", on: model.hosts[0].id)
    let sent = await host.presences.count
    life.send(.background)
    await clock.endKeep()
    await phoneEventually("stopped") { life.ended == 1 }
    life.send(.active)
    await phoneEventually("again on the new socket, with the chat") {
        let all = await host.presences
        return all.count > sent && all.last?.chatID == "chat-1"
    }
    #expect(await host.dials == 2)
    life.finish()
    await runner.value
    await model.stop()
}

@MainActor @Test func a721_backgroundKeepsThePresenceForAReconnectInTheKeep() async throws {
    let (model, life, host, folder, runner, _) = try await running()
    defer { folder.remove() }
    life.send(.active)
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    await phoneEventually("presence") { await host.presences.count >= 1 }
    let sent = await host.presences.count
    life.send(.background)
    await phoneEventually("a task") { life.begun == 1 }
    #expect(model.presence.active, "going to the background does not clear the presence")
    model.start(recordID: model.hosts[0].id)
    await phoneEventually("a new socket in the keep gets the presence") {
        let all = await host.presences
        return await host.dials == 2 && all.count > sent
    }
    life.finish()
    await runner.value
    await model.stop()
}

@MainActor @Test func a721_stopClearsThePresenceWithoutSendingIt() async throws {
    let (model, life, host, folder, runner, clock) = try await running()
    defer { folder.remove() }
    await host.set(snapshot: phoneSnapshot())
    await host.set(session: phoneSession(), for: "chat-1")
    life.send(.active)
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    await phoneEventually("presence") { await host.presences.count >= 1 }
    model.watchChat("chat-1", on: model.hosts[0].id)
    let sent = await host.presences.count
    life.send(.background)
    await clock.endKeep()
    await phoneEventually("the task ended after the stop") { life.ended == 1 }
    #expect(model.presence == PhonePresence(active: false, chatID: nil))
    // A connection that starts in the background (a notification action, A710).
    model.start(recordID: model.hosts[0].id)
    await phoneEventually("connected in the background") { await host.dials == 2 && model.hosts.first?.state == .ready }
    await roundTrip(model, host)
    #expect(await host.presences.count == sent, "no presence from a connection that starts after the stop")
    life.send(.active)
    await phoneEventually("sent when the app is active again") { await host.presences.count > sent }
    #expect(model.presence.active)
    life.finish()
    await runner.value
    await model.stop()
}

// MARK: Which records start again

@MainActor @Test func a721_unverifiedIsNotRestarted() async throws {
    let (host, other) = (PhoneTestHost(), PhoneTestHost())
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let keys = MemoryDeviceKeys()
    var strange = try await pairedRecord(name: "Studio", url: URL(string: "ws://127.0.0.1:7436/v1/socket"), host: host, keys: keys)
    strange.hostKey = KeyProofs.hex(await other.publicKey)
    let fine = try await pairedRecord(name: "Home Mac", host: host, keys: keys)
    try folder.records.save([strange, fine])
    let life = FakeLife()
    let timing = ConnectionTiming(pingInterval: 30, handshakeTimeout: 2, probeTimeout: 0.2, reconnectDelays: [0, 3600])
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: life, names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { PhoneTestDialer(host: host, url: $0) }, hasTailnet: { true }, timing: timing)
    let runner = Task { await AppLife(model: model, keep: 60, wait: A721Clock().wait).run() }
    life.send(.active)
    await phoneEventually("one unverified, one ready") { model.hosts.map(\.state) == [.unverified, .ready] }
    let dials = await host.dials
    life.send(.inactive)
    life.send(.active)
    await roundTrip(model, host, record: fine.id)
    #expect(await host.dials == dials, "an unverified host keeps dialing by itself, and is not restarted")
    #expect(model.hosts.first?.state == .unverified)
    life.finish()
    await runner.value
    await model.stop()
}

@MainActor @Test func a721_pairAgainRecordIsNotStartedAtALaterActivation() async throws {
    let host = PhoneTestHost()
    await host.openOffer(code: "K7QDM2XR9FTP")
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: host, keys: keys)
    try folder.records.save([record])
    _ = try PairingSession.makeRequest(
        code: "K7QDM2XR9FTP", phoneName: "Marc's iPhone", shownName: "home-mac", host: "127.0.0.1", port: 7433,
        pairAgainRecordID: record.id, keys: keys, file: folder.pairing, now: Date())
    let life = FakeLife()
    let model = phoneModel(folder, host: host, keys: keys, life: life)
    let clock = A721Clock()
    let runner = Task { await AppLife(model: model, keep: 60, wait: clock.wait).run() }
    life.send(.active)
    await phoneEventually("the request waits on an open socket") { await host.hasAsker() }
    life.send(.background)
    await clock.endKeep()
    await phoneEventually("its socket closes") { await host.openConnections() == 0 }
    life.send(.active)
    await phoneEventually("taken up again") { await host.hasAsker() }
    #expect(await host.dials == 2, "only the request dialed: the record waits for its pairing")
    #expect(model.hosts.first?.state == .disconnected)
    life.finish()
    await runner.value
    await model.stop()
}

// MARK: The system life

@MainActor @Test func a721_systemLifePassesThePhases() async throws {
    let life = SystemPhoneLife()
    life.send(.active)
    life.send(.inactive)
    life.send(.background)
    var seen: [PhoneScenePhase] = []
    for await phase in life.phases {
        seen.append(phase)
        if seen.count == 3 { break }
    }
    #expect(seen == [.active, .inactive, .background])
}

@MainActor @Test func a721_systemTaskEndsAnyNumberOfTimes() async throws {
    let life = SystemPhoneLife()
    let expired = A721Count()
    let end = life.beginBackground { expired.add() }
    end()
    end()
    #expect(expired.value == 0, "the app ended it: the end handler does not run")
}

@MainActor
private final class A721Count {
    private(set) var value = 0
    func add() { value += 1 }
}

// MARK: The folder

@Test func a721_folderPrepareMakesMissingParents() throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let folder = PhoneFolder(url: temp.url.appendingPathComponent("a/b/Pitwall"))
    try folder.prepare()
    var isFolder: ObjCBool = false
    #expect(FileManager.default.fileExists(atPath: folder.url.path, isDirectory: &isFolder) && isFolder.boolValue)
    #expect(try folder.url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
}

@Test func a721_folderPrepareKeepsItsFiles() throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let folder = PhoneFolder(url: temp.url.appendingPathComponent("Pitwall"))
    try folder.prepare()
    try folder.records.save([])
    let before = try Data(contentsOf: folder.url.appendingPathComponent("hosts.json"))
    try folder.prepare()
    #expect(try Data(contentsOf: folder.url.appendingPathComponent("hosts.json")) == before)
}

@Test func a721_folderPrepareThrowsWhenAFileIsInTheWay() throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let path = temp.url.appendingPathComponent("Pitwall")
    try Data("x".utf8).write(to: path)
    #expect(throws: (any Error).self) { try PhoneFolder(url: path).prepare() }
}

@Test func a721_folderFilesLiveInsideIt() throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let folder = PhoneFolder(url: temp.url)
    try folder.records.save([])
    #expect(FileManager.default.fileExists(atPath: temp.url.appendingPathComponent("hosts.json").path))
    #expect(try folder.pairing.load() == nil)
}

@Test func a721_standardFolderIsPitwallInApplicationSupport() throws {
    let folder = try PhoneFolder.standard()
    #expect(folder.url.lastPathComponent == "Pitwall")
    let support = try #require(FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first)
    #expect(folder.url.deletingLastPathComponent().standardizedFileURL == support.standardizedFileURL)
}
