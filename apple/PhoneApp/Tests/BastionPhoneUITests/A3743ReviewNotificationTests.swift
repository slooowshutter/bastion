import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

private func progress43(_ id: String, _ stage: BNWorkspaceStage, _ time: UInt64, number: Int = 7) -> BNWorkspaceProgress {
    var value = BNWorkspaceProgress()
    value.workspaceID = id
    value.stage = stage
    value.updatedMs = time
    value.left = ["agent_done", "committed", "questions", "pr_open", "merge"].map { name in
        var item = BNLeftRow()
        item.id = name
        item.state = name == "merge" && stage != .merged ? .notDone : .done
        if name == "pr_open" || name == "merge" { item.url = "https://github.com/team/board/pull/\(number)" }
        return item
    }
    return value
}

private func snapshot43(_ id: String) -> BNHostSnapshot {
    var snap = phoneSnapshot(workspace: id, chatState: .running)
    snap.projects[0].kind = .git
    snap.projects[0].projectID = BastionID.make()
    snap.projects[0].originURL = "git@github.com:Team/Board.git"
    snap.projects[0].createdMs = 1
    snap.workspaces[0].projectID = snap.projects[0].projectID
    snap.workspaces[0].createdMs = 2
    snap.workspaceProgress = [progress43(id, .inReview, 3)]
    return snap
}

@Test func a3743_requiresOneVerifiedReviewAndEveryApplicableStep() throws {
    let id = BastionID.make()
    let snap = snapshot43(id)
    var work = WorkState()
    work.workspaces = snap.workspaces
    work.projects = snap.projects
    work.progress[id] = snap.workspaceProgress[0]
    let before = try #require(PhoneReviewNotification.read(work)[id])
    var settings = BNReviewAlerts()
    settings.readyToMerge = true
    settings.merged = true
    let ready = progress43(id, .readyToMerge, 4)
    work.progress[id] = ready
    let after = try #require(PhoneReviewNotification.read(work)[id])
    #expect(after.follows(before, settings: settings))
    let badPlacements: [(inout WorkState) -> Void] = [
        { $0.projects += snap.projects }, { $0.workspaces += snap.workspaces },
        { $0.projects[0].kind = .folder }, { $0.projects[0].chief = true },
        { $0.projects[0].originURL = "https://github.com/someone/board" },
        { $0.workspaces[0].level = .chiefSteers }, { $0.workspaces[0].branch = "" },
        { $0.workspaces[0].archivedMs = 5 }, { $0.workspaces[0].moveID = "moving" },
        { $0.workspaces[0].movedToHostID = BastionID.make() }
    ]
    for mutate in badPlacements {
        var changed = work
        mutate(&changed)
        #expect(PhoneReviewNotification.read(changed).isEmpty)
    }
    let invalid: [(inout BNWorkspaceProgress) -> Void] = [
        { $0.left.removeFirst() }, { $0.left[1].state = .unknown },
        { $0.left[4].state = .done }, { $0.left[3].state = .notDone },
        { $0.left[3].url += "?ref=main" }, { $0.updatedMs = 0 },
        { $0.left[3].url += "/"; $0.left[4].url += "/" },
        { $0.left.append(.with { $0.id = "checks"; $0.state = .unknown }) }
    ]
    for mutate in invalid {
        var row = ready
        mutate(&row)
        work.progress[id] = row
        #expect(PhoneReviewNotification.read(work).isEmpty)
    }
    for duplicate in ready.left {
        var row = ready
        row.left.append(duplicate)
        work.progress[id] = row
        #expect(PhoneReviewNotification.read(work).isEmpty)
    }
    for row in [progress43(id, .merged, 3), progress43(id, .merged, 2), progress43(id, .merged, 4, number: 8)] {
        work.progress[id] = row
        let changed = try #require(PhoneReviewNotification.read(work)[id])
        #expect(!changed.follows(before, settings: settings))
    }
    work.progress[id] = ready
    work.workspaces[0].branch += "-other"
    let changed = try #require(PhoneReviewNotification.read(work)[id])
    #expect(!changed.follows(before, settings: settings))
}

#if DEBUG || targetEnvironment(simulator)
/// Retain the paired test host's handshake and streams, supplying just the review read.
private struct Dialer43: TransportDialer {
    let host: PhoneTestHost
    let fixture: FixturePhoneAlerts
    var endpoint: URL? { phoneTestURL }

    func dial() async throws -> any Transport {
        let wire = PhoneTestWire()
        let dial = await host.accept(wire)
        return Link(inner: PhoneTestTransport(host: host, dial: dial, wire: wire), fixture: fixture)
    }

    struct Link: Transport {
        let inner: PhoneTestTransport
        let fixture: FixturePhoneAlerts

        func send(_ frame: Data) async throws {
            if case .message(let request) = try FrameCodec.decodeFromClient(frame),
               case .command(let command)? = request.body, case .readReviewAlerts? = command.body {
                var response = BNHostMessage()
                response.commandResult.commandID = command.commandID
                if let value = await fixture.readReview() { response.commandResult.reviewAlerts = value }
                else { response.commandResult.error.code = .invalidArgument }
                await inner.wire.push(try FrameCodec.encode(response))
                return
            }
            try await inner.send(frame)
        }
        func receive() async throws -> Data? { try await inner.receive() }
        func close() async { await inner.close() }
    }
}

@MainActor private final class Center43: PhoneNotificationCenter {
    var status = PhoneNotificationPermission.allowed
    var waiting: CheckedContinuation<Bool, Never>?
    var posted: [PhoneLocalNotification] = []

    func begin(respond: @escaping @MainActor @Sendable (PhoneNotificationResponse) async -> Void) {}
    func permission() async -> PhoneNotificationPermission { status }
    func askPermission() async -> Bool { await withCheckedContinuation { waiting = $0 } }
    func grant() {
        status = .allowed
        waiting?.resume(returning: true)
        waiting = nil
    }
    func post(_ notification: PhoneLocalNotification) async throws { posted.append(notification) }
}

@MainActor private struct Test43 {
    let id: String
    let folder: PhoneTempFolder
    let model: PhoneModel
    let record: HostRecord
    let keys: MemoryDeviceKeys
    let host: PhoneTestHost
    let fixture: FixturePhoneAlerts
    let notifier: LocalNotifier
    let center: Center43
    let clock: A710Clock
    let defaults: UserDefaults
    let suite: String

    var prefs: PhoneReviewAlertPreferences { notifier.alerts.reviews }
    var link: PhoneMachineLink.ID? { notifier.alerts.target(record.id) }

    static func start() async throws -> Self {
        let folder = try PhoneTempFolder().make()
        let host = PhoneTestHost()
        let keys = MemoryDeviceKeys()
        let record = try await pairedRecord(host: host, keys: keys)
        let suite = "A3743." + BastionID.make()
        let defaults = try #require(UserDefaults(suiteName: suite))
        try folder.records.save([record])
        let id = BastionID.make()
        await host.set(snapshot: snapshot43(id))
        await host.set(session: a710_session(), for: "chat-1")
        let fixture = FixturePhoneAlerts()
        let dialer = Dialer43(host: host, fixture: fixture)
        let model = PhoneModel(
            records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
            colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in dialer },
            hasTailnet: { true }, timing: phoneTestTiming, defaults: defaults)
        model.loadModelPreferences(defaults)
        let center = Center43()
        let clock = A710Clock()
        let notifier = LocalNotifier(model: model, bundleIdentifier: "test", makeCenter: { center }, now: { clock.date })
        notifier.begin()
        model.start()
        model.setActive(true, chatID: nil)
        notifier.sceneChanged(active: false)
        await phoneEventually("paired host") { notifier.alerts.target(record.id) != nil }
        return Self(id: id, folder: folder, model: model, record: record, keys: keys, host: host, fixture: fixture,
                    notifier: notifier, center: center, clock: clock, defaults: defaults, suite: suite)
    }

    func confirm(ready: Bool = true, merged: Bool = true) async throws {
        let current = try #require(link)
        var update = BNChangeReviewAlerts()
        update.expectedRevision = await fixture.reviewSettings.revision
        update.readyToMerge = ready
        update.merged = merged
        let accepted = await fixture.changeReview(update)
        try #require(accepted)
        let expected = await fixture.reviewSettings
        prefs.refresh(current)
        await phoneEventually("confirmed") { prefs.confirmed(current) == expected }
    }

    func publish(_ stage: BNWorkspaceStage, _ time: UInt64) async throws {
        let row = progress43(id, stage, time)
        try await host.pushHostEvent(.with { $0.workspaceProgressUpserted = row })
        let seq = await host.hostSeq
        await phoneEventually("progress observed") { model.hosts.first?.host.seq == seq }
    }

    func end() async {
        center.grant()
        await fixture.setReviewMode(.normal)
        await model.stop()
        defaults.removePersistentDomain(forName: suite)
        folder.remove()
    }
}

@MainActor @Test func a3743_liveTransitionsAreInformationalAndDoNotSpendEachOthersOrChatGaps() async throws {
    let test = try await Test43.start()
    defer { Task { await test.end() } }
    try await test.confirm()
    try await test.publish(.readyToMerge, 4)
    await phoneEventually("ready") { test.center.posted.count == 1 }
    try await test.publish(.readyToMerge, 4)
    try await test.publish(.readyToMerge, 5)
    try await test.publish(.inReview, 6)
    try await test.publish(.readyToMerge, 7)
    try await test.publish(.merged, 8)
    await phoneEventually("merged") { test.center.posted.count == 2 }
    let ready = "review:ready:\(test.id)"
    let merged = "review:merged:\(test.id)"
    let expected = [
        PhoneLocalNotification(identifier: ready, threadID: ready, title: "Bastion", body: "A pull request is ready to merge.",
                               category: nil, userInfo: [:]),
        PhoneLocalNotification(identifier: merged, threadID: merged, title: "Bastion", body: "A pull request was merged.",
                               category: nil, userInfo: [:])
    ]
    #expect(test.center.posted == expected)
    var chat = phoneSnapshot(workspace: test.id, chatState: .requiresAction, lastSeq: 1).chats[0]
    chat.pendingApprovals = 1
    try await test.host.pushHostEvent(.with { $0.chatUpserted = chat })
    await phoneEventually("chat gap is independent") { test.center.posted.last?.identifier == "chat-1:needsYou" }
    test.clock.advance(Limits.notifyMinGap)
    try await test.publish(.inReview, 9)
    try await test.publish(.merged, 10)
    await phoneEventually("next merge") { test.center.posted.count == 4 }
    #expect(test.center.posted.last == expected[1])
}

@MainActor @Test func a3743_noInitialReplayDisabledUnconfirmedOrDeniedDelivery() async throws {
    let test = try await Test43.start()
    defer { Task { await test.end() } }
    try await test.publish(.readyToMerge, 4)
    try await test.confirm(merged: false)
    try await test.publish(.merged, 5)
    let link = try #require(test.link)
    await test.fixture.setReviewMode(.unsupported)
    test.prefs.refresh(link)
    await phoneEventually("unconfirmed") { test.prefs.state(link) == .unavailable }
    try await test.publish(.inReview, 6)
    try await test.publish(.readyToMerge, 7)
    await test.fixture.setReviewMode(.normal)
    try await test.confirm()
    #expect(test.center.posted.isEmpty)
    test.center.status = .denied
    try await test.publish(.merged, 8)
    await phoneEventually("denial") { test.notifier.notificationsOff }
    test.center.grant()
    try await test.publish(.inReview, 9)
    try await test.publish(.merged, 10)
    await phoneEventually("only fresh alert") { test.center.posted.count == 1 }
    #expect(test.center.posted.first?.identifier == "review:merged:\(test.id)")
}

@MainActor @Test func a3743_whilePermissionWaitsNewConsentOrNewProgressInvalidatesThePendingPost() async throws {
    for changedPreference in [false, true] {
        let test = try await Test43.start()
        defer { Task { await test.end() } }
        try await test.confirm()
        test.center.status = .notAsked
        try await test.publish(.readyToMerge, 4)
        await phoneEventually("permission") { test.center.waiting != nil }
        if changedPreference {
            try await test.confirm(ready: false)
            try await test.confirm()
        } else {
            try await test.publish(.readyToMerge, 5)
        }
        test.center.grant()
        try await test.publish(.inReview, 6)
        #expect(test.center.posted.isEmpty)
        try await test.publish(.readyToMerge, 7)
        await phoneEventually("only the new post") { test.center.posted.count == 1 }
    }
}

@MainActor @Test func a3743_sameEpochCatchUpAndAmbiguousSnapshotsCannotTriggerOrPrimeAnAlert() async throws {
    let test = try await Test43.start()
    defer { Task { await test.end() } }
    try await test.confirm()
    let stream = await test.host.subscriber(of: "host")
    let subscriber = try #require(stream)
    let original = try #require(test.link)
    var snap = await test.host.snapshot
    var reset = BNHostMessage()
    reset.resumeReset.handle = subscriber.handle
    reset.resumeReset.epoch = try #require(original.epoch)
    reset.resumeReset.reason = .snapshotOnly
    reset.resumeReset.host.seq = await test.host.hostSeq + 1
    snap.workspaceProgress = [progress43(test.id, .readyToMerge, 4)]
    reset.resumeReset.host.snapshot = snap
    try await test.host.push(reset)
    await phoneEventually("same epoch catch-up") { test.model.hosts.first?.host.seq == reset.resumeReset.host.seq }
    snap.workspaceProgress = [progress43(test.id, .merged, 5), progress43(test.id, .inReview, 6)]
    reset.resumeReset.host.snapshot = snap
    try await test.host.push(reset)
    await phoneEventually("ambiguous baseline") { test.model.hosts.first?.work.progress[test.id]?.updatedMs == 6 }
    var event = BNHostMessage()
    event.hostEvent.handle = subscriber.handle
    event.hostEvent.seq = reset.resumeReset.host.seq + 1
    event.hostEvent.workspaceProgressUpserted = progress43(test.id, .merged, 7)
    try await test.host.push(event)
    await phoneEventually("fresh baseline") { test.model.hosts.first?.host.seq == event.hostEvent.seq }
    #expect(test.link == original)
    #expect(test.center.posted.isEmpty)
    event.hostEvent.seq += 1
    event.hostEvent.workspaceProgressUpserted = progress43(test.id, .inReview, 8)
    try await test.host.push(event)
    event.hostEvent.seq += 1
    event.hostEvent.workspaceProgressUpserted = progress43(test.id, .readyToMerge, 9)
    try await test.host.push(event)
    await phoneEventually("live transition") { test.center.posted.count == 1 }
    #expect(test.center.posted.first?.identifier == "review:ready:\(test.id)")
}

@MainActor @Test func a3743_reconnectEpochAndNewPairingStartFresh() async throws {
    let test = try await Test43.start()
    defer { Task { await test.end() } }
    try await test.confirm()
    let original = try #require(test.link)
    var snap = await test.host.snapshot
    snap.workspaceProgress = [progress43(test.id, .readyToMerge, 4)]
    await test.host.set(snapshot: snap)
    await test.host.dropAll()
    await phoneEventually("confirmed after reconnect") {
        guard let link = test.link, link != original else { return false }
        return test.prefs.confirmed(link) != nil
    }
    let stream = await test.host.subscriber(of: "host")
    let subscriber = try #require(stream)
    var reset = BNHostMessage()
    reset.resumeReset.handle = subscriber.handle
    reset.resumeReset.epoch = 2
    reset.resumeReset.reason = .snapshotOnly
    reset.resumeReset.host.seq = await test.host.hostSeq
    snap.workspaceProgress = [progress43(test.id, .merged, 5)]
    reset.resumeReset.host.snapshot = snap
    try await test.host.push(reset)
    await phoneEventually("confirmed new epoch") {
        guard let link = test.link, link.epoch == 2 else { return false }
        return test.prefs.confirmed(link) != nil
    }
    var replacement = test.record
    replacement.deviceID = BastionID.make()
    let key = try #require(try test.keys.publicKey(account: replacement.id))
    await test.host.register(deviceID: replacement.deviceID, key: key)
    test.model.add(replacement)
    await phoneEventually("new pairing") { test.link?.device == replacement.deviceID }
    let link = try #require(test.link)
    #expect(test.prefs.state(link) == .idle)
    try await test.publish(.merged, 6)
    try await test.confirm()
    try await test.publish(.inReview, 7)
    #expect(test.center.posted.isEmpty)
    try await test.publish(.merged, 8)
    await phoneEventually("newly authorized transition") { test.center.posted.count == 1 }
}
#endif
