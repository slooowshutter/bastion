import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

/// The regular keyed test host handles pairing and streams. Intercept only
/// the two alert commands to control their ordering and confirmation.
private actor AlertHost23 {
    enum Mode { case normal, unsupported, corrupt, stale, mismatch, holdWrite, holdRead, reset, reuse }
    var mode: Mode = .normal
    var value = BNPhoneAlerts()
    var reads = 0
    var changes: [BNChangePhoneAlerts] = []
    func set(_ mode: Mode) { self.mode = mode }

    func handle(_ command: BNCommand, on wire: PhoneTestWire) async throws -> Bool {
        var message = BNHostMessage()
        message.commandResult.commandID = command.commandID
        switch command.body {
        case .readPhoneAlerts?:
            reads += 1
            if mode == .holdRead { return true }
            if mode == .unsupported { message.commandResult.error.code = .invalidArgument }
            else if mode == .corrupt { message.commandResult.phoneAlerts.muteNeedsYou = true }
            else { message.commandResult.phoneAlerts = value }
        case .changePhoneAlerts(let change)?:
            changes.append(change)
            if mode == .holdWrite { return true }
            if mode == .stale || change.expectedRevision != value.revision {
                message.commandResult.error.code = .failedPrecondition
            } else {
                if mode == .reset {
                    value = BNPhoneAlerts()
                } else if mode != .mismatch {
                    if mode != .reuse { value.revision = BastionID.make() }
                    value.muteNeedsYou = change.muteNeedsYou
                    value.muteFinished = change.muteFinished
                    value.muteFailed = change.muteFailed
                }
                message.commandResult.done = BNDone()
            }
        default: return false
        }
        await wire.push(try FrameCodec.encode(message))
        return true
    }
}

private struct AlertDialer23: TransportDialer {
    let host: PhoneTestHost
    let commands: AlertHost23
    var endpoint: URL? { phoneTestURL }

    func dial() async throws -> any Transport {
        let wire = PhoneTestWire()
        let dial = await host.accept(wire)
        return Link(inner: PhoneTestTransport(host: host, dial: dial, wire: wire), commands: commands)
    }

    struct Link: Transport {
        let inner: PhoneTestTransport
        let commands: AlertHost23

        func send(_ frame: Data) async throws {
            if case .message(let request) = try FrameCodec.decodeFromClient(frame),
               case .command(let command)? = request.body, try await commands.handle(command, on: inner.wire) { return }
            try await inner.send(frame)
        }
        func receive() async throws -> Data? { try await inner.receive() }
        func close() async { await inner.close() }
    }
}

@MainActor private final class AlertCenter23: PhoneNotificationCenter {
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

@MainActor private struct Alerts23 {
    let folder: PhoneTempFolder
    let host: PhoneTestHost
    let commands: AlertHost23
    let record: HostRecord
    let pair: PhoneAlertPreferences.Pair
    let model: PhoneModel
    let notifier: LocalNotifier
    let center: AlertCenter23
    let suite: String
    let defaults: UserDefaults

    var prefs: PhoneAlertPreferences { notifier.alerts }
    var link: PhoneMachineLink.ID? { prefs.target(record.id) }

    static func start(corrupt: Bool = false) async throws -> Self {
        let folder = try PhoneTempFolder().make()
        let host = PhoneTestHost()
        let commands = AlertHost23()
        let keys = MemoryDeviceKeys()
        let record = try await pairedRecord(host: host, keys: keys)
        let pair = try #require(PhoneAlertPreferences.Pair(record))
        let suite = "A3723." + BastionID.make()
        let defaults = try #require(UserDefaults(suiteName: suite))
        if corrupt { defaults.set(Data([0]), forKey: pair.key) }
        try folder.records.save([record])
        await host.set(snapshot: phoneSnapshot(chatState: .running))
        await host.set(session: a710_session(), for: "chat-1")
        let dialer = AlertDialer23(host: host, commands: commands)
        let model = PhoneModel(
            records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
            colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in dialer },
            hasTailnet: { true }, timing: phoneTestTiming, defaults: defaults)
        model.loadModelPreferences(defaults)
        let center = AlertCenter23()
        let notifier = LocalNotifier(model: model, bundleIdentifier: "test", makeCenter: { center })
        notifier.begin()
        model.start()
        model.setActive(true, chatID: nil)
        notifier.sceneChanged(active: false)
        await phoneEventually("current pairing") { notifier.alerts.target(record.id) != nil }
        return Self(folder: folder, host: host, commands: commands, record: record, pair: pair, model: model,
                    notifier: notifier, center: center, suite: suite, defaults: defaults)
    }

    func confirmed() async throws -> PhoneAlertPreferences.Selection {
        let target = try #require(link)
        if prefs.state(target) == .idle { prefs.refresh(target) }
        await phoneEventually("current confirmed choice") {
            if case .confirmed = prefs.state(target) { return true }
            return false
        }
        guard case .confirmed(let selection) = prefs.state(target) else { throw PhoneTestFailure("no alert choices") }
        return selection
    }

    func ask() async throws {
        var chat = phoneSnapshot(chat: "chat-1", chatState: .requiresAction, lastSeq: 1).chats[0]
        chat.pendingApprovals = 1
        try await host.pushHostEvent(.with { $0.chatUpserted = chat })
    }

    func end() async {
        center.grant()
        await model.stop()
        defaults.removePersistentDomain(forName: suite)
        folder.remove()
    }
}

@Test func a3723_mutedTransitionsAdvanceWithoutGapsOrDelayedReplay() {
    let now = Date()
    for (dot, kind) in [(AgentDot.needsYou, ChatNotification.Kind.needsYou), (.unread, .finished), (.error, .failed)] {
        let chat = PhoneNotifyChat(
            info: ChatDotInfo(id: "c", workspaceID: "w", workspaceName: "", chatTitle: "", dot: dot, approvalTool: ""),
            followed: true)
        var memory = PhoneNotifyMemory(previous: ["c": .working])
        let notes = PhoneNotifyRule.step(&memory, chats: [chat], onScreenChatID: nil, appActive: false, now: now,
                                         allowing: { $0 != kind })
        #expect(notes.isEmpty && memory.previous?["c"] == dot && memory.lastShown.isEmpty)
        let resumed = PhoneNotifyRule.step(&memory, chats: [chat], onScreenChatID: nil, appActive: false, now: now)
        #expect(resumed.isEmpty)
        if dot == .needsYou {
            memory.previous = ["c": .working]
            memory.lastShown = ["c": now]
            _ = PhoneNotifyRule.step(&memory, chats: [chat], onScreenChatID: nil, appActive: false, now: now)
            #expect(memory.due["c"] != nil)
            _ = PhoneNotifyRule.step(&memory, chats: [chat], onScreenChatID: nil, appActive: false, now: now,
                                     allowing: { $0 != kind })
            #expect(memory.due.isEmpty)
            let after = now.addingTimeInterval(Limits.notifyMinGap)
            #expect(PhoneNotifyRule.step(&memory, chats: [chat], onScreenChatID: nil, appActive: false, now: after).isEmpty)
        }
    }
}

@MainActor @Test func a3723_changesAreConfirmedIndividuallyAndOnlyForThisMacAndPhone() async throws {
    let test = try await Alerts23.start()
    defer { Task { await test.end() } }
    #expect(await test.commands.reads == 0)
    var choice = try await test.confirmed()
    for kind in [ChatNotification.Kind.needsYou, .finished, .failed] {
        let was = test.defaults.data(forKey: test.pair.key)
        test.prefs.change(kind, enabled: false, from: choice)
        test.prefs.change(kind, enabled: false, from: choice)
        #expect(test.prefs.state(choice.link) == .updating(choice))
        #expect(test.defaults.data(forKey: test.pair.key) == was)
        let next = try await test.confirmed()
        #expect(!next.enabled(kind) && !test.prefs.allows(kind, for: test.pair))
        #expect(next.settings.revision != choice.settings.revision)
        test.prefs.change(.needsYou, enabled: true, from: choice)
        #expect(test.prefs.state(next.link) == .confirmed(next))
        choice = next
    }
    #expect(await test.commands.reads == 4)
    let changes = await test.commands.changes
    #expect(changes.count == 3)
    #expect(changes.allSatisfy { $0.hasMuteNeedsYou && $0.hasMuteFinished && $0.hasMuteFailed })
    var second = test.record
    second.deviceID = BastionID.make()
    let phone = try #require(PhoneAlertPreferences.Pair(second))
    second = test.record
    second.firstHostID = BastionID.make()
    let mac = try #require(PhoneAlertPreferences.Pair(second))
    #expect(test.prefs.allows(.needsYou, for: phone) && test.prefs.allows(.needsYou, for: mac))
    #expect(test.defaults.data(forKey: phone.key) == nil && test.defaults.data(forKey: mac.key) == nil)
    #expect(test.defaults.data(forKey: test.pair.key) != nil)
    try await test.ask()
    await phoneEventually("muted change still tracked") { test.notifier.memories[test.record.id]?.previous?["chat-1"] == .needsYou }
    #expect(await !test.host.subscribes.contains("session:chat-1"))
    #expect(test.center.posted.isEmpty && test.notifier.memories[test.record.id]?.lastShown.isEmpty == true)
}

@MainActor @Test func a3723_noReplayAfterDelayedApprovalOrPermission() async throws {
    for permission in [false, true] {
        let test = try await Alerts23.start()
        defer { Task { await test.end() } }
        let choice = try await test.confirmed()
        if permission { test.center.status = .notAsked }
        else { await test.host.hold("session:chat-1") }
        try await test.ask()
        if permission { await phoneEventually("waiting for permission") { test.center.waiting != nil } }
        else { await phoneEventually("waiting for approval") { await test.host.subscribes.contains("session:chat-1") } }
        test.prefs.change(.needsYou, enabled: false, from: choice)
        let muted = try await test.confirmed()
        #expect(test.notifier.memories[test.record.id]?.lastShown.isEmpty == true)
        test.prefs.change(.needsYou, enabled: true, from: muted)
        _ = try await test.confirmed()
        test.center.grant()
        try await test.host.release("session:chat-1")
        await phoneEventually("no lingering watch") { await test.host.activeStreams() == ["host"] }
        #expect(test.center.posted.isEmpty && test.notifier.allowable.isEmpty)
    }
}

@MainActor @Test func a3723_failedReadsAndMismatchedChangesNeverShowASavedSwitch() async throws {
    let test = try await Alerts23.start()
    defer { Task { await test.end() } }
    let link = try #require(test.link)
    for mode in [AlertHost23.Mode.unsupported, .corrupt] {
        await test.commands.set(mode)
        test.prefs.refresh(link)
        await phoneEventually("failed refresh") { test.prefs.state(link) != .loading }
        #expect(test.prefs.state(link) == (mode == .unsupported ? .unavailable : .uncertain))
        #expect(test.defaults.data(forKey: test.pair.key) == nil)
        #expect(test.prefs.allows(.failed, for: test.pair))
    }
    for mode in [AlertHost23.Mode.stale, .mismatch] {
        await test.commands.set(mode)
        test.prefs.refresh(link)
        let current = try await test.confirmed()
        test.prefs.change(.failed, enabled: false, from: current)
        await phoneEventually("change unconfirmed") { test.prefs.state(link) == .uncertain }
        #expect(test.prefs.allows(.failed, for: test.pair))
    }
    #expect(await test.commands.changes.count == 2)
    #expect(await test.commands.reads == 6)
}

@MainActor @Test func a3723_stalePairingAndReconnectCannotReplayAnInterruptedChange() async throws {
    let test = try await Alerts23.start(corrupt: true)
    defer { Task { await test.end() } }
    let old = try await test.confirmed()
    #expect(await test.commands.reads == 1)
    await test.commands.set(.holdWrite)
    test.prefs.change(.finished, enabled: false, from: old)
    await phoneEventually("one pending change") { await test.commands.changes.count == 1 }
    await test.commands.set(.normal)
    await test.host.dropAll()
    await phoneEventually("fresh connection") { test.link != nil && test.link != old.link }
    _ = try await test.confirmed()
    test.prefs.change(.finished, enabled: false, from: old)
    #expect(await test.commands.changes.count == 1)
    let newer = try await test.confirmed()
    test.prefs.change(.needsYou, enabled: false, from: newer)
    test.model.modelListsConnection[test.record.id, default: 0] += 1
    test.notifier.update()
    #expect(test.prefs.state(newer.link) == .uncertain)
    await test.model.stop()
    #expect(await test.commands.changes.count == 1)
}

@MainActor @Test func a3723_onlyVerifiedPreferencesSurviveRestartAndNeverEnableAnUnverifiedSwitch() async throws {
    let test = try await Alerts23.start()
    defer { Task { await test.end() } }
    let original = try await test.confirmed()
    test.prefs.change(.failed, enabled: false, from: original)
    let muted = try await test.confirmed()
    await test.commands.set(.corrupt)
    let fresh = PhoneAlertPreferences(model: test.model)
    fresh.follow()
    fresh.follow()
    #expect(fresh.state(muted.link) == .loading)
    await phoneEventually("automatic check does not mark a cached choice saved") { fresh.state(muted.link) == .uncertain }
    #expect(!fresh.allows(.failed, for: test.pair) && fresh.allows(.finished, for: test.pair))
    fresh.change(.failed, enabled: true, from: muted)
    #expect(await test.commands.changes.count == 1)
    #expect(await test.commands.reads == 3)
}

@MainActor @Test func a3723_duplicateBeforeDispatchAndReplacementDuringReadbackDiscardTheOldVisit() async throws {
    let test = try await Alerts23.start()
    defer { Task { await test.end() } }
    let original = try await test.confirmed()
    await test.commands.set(.holdRead)
    test.prefs.change(.failed, enabled: false, from: original)
    await phoneEventually("waiting for readback on the old connection") { await test.commands.reads == 2 }
    await test.commands.set(.normal)
    test.model.add(test.record)
    await phoneEventually("new active pairing") { test.link != nil && test.link != original.link }
    let newest = try await test.confirmed()
    #expect(!newest.enabled(.failed))
    #expect(newest.link.source.connection != original.link.source.connection)
    test.prefs.change(.failed, enabled: true, from: newest)
    let restored = try await test.confirmed()
    #expect(restored.enabled(.failed))
    test.prefs.change(.needsYou, enabled: false, from: restored)
    var duplicate = test.record
    duplicate.id = BastionID.make()
    test.model.add(duplicate)
    test.notifier.update()
    #expect(test.link == nil && test.prefs.target(duplicate.id) == nil)
    #expect(test.prefs.allows(.needsYou, for: test.pair))
    await test.model.stop()
    #expect(await test.commands.changes.count == 2)
    #expect(await test.commands.reads == 4)
}

@MainActor @Test func a3723_doneWithResetOrReusedRevisionCannotOverwriteTheConfirmedChoices() async throws {
    for mode in [AlertHost23.Mode.reset, .reuse] {
        let test = try await Alerts23.start()
        defer { Task { await test.end() } }
        let original = try await test.confirmed()
        test.prefs.change(.failed, enabled: false, from: original)
        let muted = try await test.confirmed()
        let before = try #require(test.defaults.data(forKey: test.pair.key))
        await test.commands.set(mode)
        test.prefs.change(.failed, enabled: true, from: muted)
        await phoneEventually("invalid readback") { test.prefs.state(muted.link) == .uncertain }
        #expect(!test.prefs.allows(.failed, for: test.pair))
        #expect(test.defaults.data(forKey: test.pair.key) == before)
        #expect(await test.commands.changes.count == 2)
    }
}
