import Foundation
import Testing

@testable import PitwallKit
@testable import PitwallPhoneUI

// Acceptance tests of card A719 (CONTRACTS-7.md 7.3, 8.1, 13): the phone gives
// its push token to each paired host and takes it back, and only when the
// build allows push, the owner allowed notifications, and a host is connected.

private let token = Data([0xAB, 0x01, 0xFF, 0x10])
private let tokenHex = "ab01ff10"

// MARK: When the token is registered

@MainActor @Test func a719_registerOnlyWhenEnabled() async throws {
    // Everything holds: the flag, the permission, a connected host.
    let on = try await A719Setup.make()
    defer { Task { await on.end() } }
    await on.ready()
    on.handler.tokenArrived(token)
    await phoneEventually("registered") { await on.registers().count == 1 }
    let register = try #require(await on.registers().first)
    #expect(register.token == tokenHex)
    #expect(register.environment == .sandbox)
    #expect(register.topic == "com.marclamy.bastion")
    // iOS was asked for the token (the permission was allowed already).
    #expect(on.remote.asks == 1)
}

@MainActor @Test func a719_noFlagNoCall() async throws {
    // The flag of the build is off: nothing at all, whatever else holds.
    for permission in [PhoneNotificationPermission.allowed, .denied, .notAsked] {
        let off = try await A719Setup.make(enabled: false, permission: permission)
        await off.ready()
        off.handler.tokenArrived(token)
        off.handler.permissionChanged()
        await a719_settle()
        #expect(await off.registers().isEmpty, "\(permission)")
        #expect(await off.removes() == 0, "\(permission)")
        #expect(off.remote.asks == 0, "\(permission)")
        await off.end()
    }
}

@MainActor @Test func a719_noPermissionNoToken() async throws {
    // Not asked yet: nothing is sent, nothing is removed, and iOS is not asked.
    let setup = try await A719Setup.make(permission: .notAsked)
    defer { Task { await setup.end() } }
    await setup.ready()
    setup.handler.tokenArrived(token)
    await a719_settle()
    #expect(await setup.registers().isEmpty)
    #expect(await setup.removes() == 0)
    #expect(setup.remote.asks == 0)
    // The owner allows it (card A710 asked): the token goes.
    setup.permission.value = .allowed
    setup.handler.permissionChanged()
    await phoneEventually("registered") { await setup.registers().count == 1 }
}

@MainActor @Test func a719_noConnectedHostNoToken() async throws {
    // A paired host that is not connected is told nothing; when it connects, it is.
    let setup = try await A719Setup.make(start: false)
    defer { Task { await setup.end() } }
    setup.handler.tokenArrived(token)
    await a719_settle()
    #expect(await setup.registers().isEmpty)
    setup.model.start()
    await phoneEventually("registered") { await setup.registers().count == 1 }
}

@MainActor @Test func a719_noTokenNothingToRegister() async throws {
    // Empty data from iOS is no token.
    let setup = try await A719Setup.make()
    defer { Task { await setup.end() } }
    await setup.ready()
    setup.handler.tokenArrived(Data())
    await a719_settle()
    #expect(await setup.registers().isEmpty)
}

// MARK: Again

@MainActor @Test func a719_registeredAgainOnEachConnectionAndNewToken() async throws {
    let setup = try await A719Setup.make()
    defer { Task { await setup.end() } }
    await setup.ready()
    setup.handler.tokenArrived(token)
    await phoneEventually("first") { await setup.registers().count == 1 }
    // The same token again, and a change of the hosts that is no new connection: nothing more.
    setup.handler.tokenArrived(token)
    setup.handler.permissionChanged()
    await a719_settle()
    #expect(await setup.registers().count == 1)
    // A new connection: told again.
    await setup.hosts[0].dropAll()
    await phoneEventually("second") { await setup.registers().count == 2 }
    // A new token: told again, with the new token.
    setup.handler.tokenArrived(Data([0x01, 0x02]))
    await phoneEventually("third") { await setup.registers().count == 3 }
    #expect(await setup.registers().map(\.token) == [tokenHex, tokenHex, "0102"])
}

// MARK: Off

@MainActor @Test func a719_removeWhenOff() async throws {
    let setup = try await A719Setup.make(hosts: 2)
    defer { Task { await setup.end() } }
    await setup.ready()
    setup.handler.tokenArrived(token)
    await phoneEventually("both registered") { await setup.registerCounts() == [1, 1] }
    // The owner turns notifications off: every paired host gets `remove_push`, once.
    setup.permission.value = .denied
    setup.handler.permissionChanged()
    await phoneEventually("both removed") { await setup.removeCounts() == [1, 1] }
    setup.handler.permissionChanged()
    await a719_settle()
    #expect(await setup.removeCounts() == [1, 1])
    // Allowed again: iOS is asked again, and the token that comes is registered again.
    setup.permission.value = .allowed
    setup.handler.permissionChanged()
    await phoneEventually("asked again") { setup.remote.asks >= 2 }
    setup.handler.tokenArrived(token)
    await phoneEventually("registered again") { await setup.registerCounts() == [2, 2] }
}

@MainActor @Test func a719_removeAtTheNextConnectionWhenAlreadyOff() async throws {
    // The owner turned it off while the app was not running: no token was
    // ever given in this run, and the next connection takes it back (7.3).
    let setup = try await A719Setup.make(permission: .denied)
    defer { Task { await setup.end() } }
    await setup.ready()
    await phoneEventually("removed") { await setup.removes() == 1 }
    await setup.hosts[0].dropAll()
    await phoneEventually("removed on the new connection") { await setup.removes() == 2 }
    #expect(await setup.registers().isEmpty)
    #expect(setup.remote.asks == 0)
}

// MARK: A host that refuses

@MainActor @Test func a719_refusingHostChangesNothingForTheOthers() async throws {
    let setup = try await A719Setup.make(hosts: 3, refusing: [0])
    defer { Task { await setup.end() } }
    await setup.ready()
    setup.handler.tokenArrived(token)
    await phoneEventually("the others registered") { await setup.registerCounts() == [0, 1, 1] }
    #expect(await setup.refusals() == 1)
    // The hosts change and the permission is read again: still no retry on that connection.
    setup.handler.permissionChanged()
    setup.handler.permissionChanged()
    await a719_settle()
    // No retry on that connection, and the others were told once.
    #expect(await setup.refusals() == 1)
    #expect(await setup.registerCounts() == [0, 1, 1])
    // The refused host stays connected, and a new token still reaches every host.
    #expect(setup.model.hosts.allSatisfy { $0.state == .ready })
    setup.handler.tokenArrived(Data([0x07]))
    await phoneEventually("new token") { (await setup.registerCounts(), await setup.refusals()) == ([0, 2, 2], 2) }
    // And the same when the owner turns it off.
    setup.permission.value = .denied
    setup.handler.permissionChanged()
    await phoneEventually("removed on the others") { (await setup.removeCounts(), await setup.refusals()) == ([0, 1, 1], 3) }
}

// MARK: The environment, the topic, the flag, the token in a log

/// A made-up provisioning profile: bytes around an XML plist, as the signed container holds it.
private func a719_profile(_ entitlements: String) -> Data {
    let plist = """
        <?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" \
        "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict><key>Name</key><string>made up</string>\
        <key>Entitlements</key><dict>\(entitlements)</dict></dict></plist>
        """
    return Data([0x30, 0x82, 0xFF, 0x00]) + Data(plist.utf8) + Data([0x00, 0xA1, 0xFE])
}

@Test func a719_environmentComesFromTheSigning() {
    let development = a719_profile("<key>aps-environment</key><string>development</string>")
    let production = a719_profile("<key>aps-environment</key><string>production</string>")
    let none = a719_profile("<key>get-task-allow</key><true/>")
    // The Simulator, and a profile for development: SANDBOX.
    #expect(PushHandler.environment(profile: nil, simulator: true) == .sandbox)
    #expect(PushHandler.environment(profile: production, simulator: true) == .sandbox)
    #expect(PushHandler.environment(profile: development, simulator: false) == .sandbox)
    // Anything else: PRODUCTION (TestFlight and the App Store have no such profile).
    #expect(PushHandler.environment(profile: production, simulator: false) == .production)
    #expect(PushHandler.environment(profile: none, simulator: false) == .production)
    #expect(PushHandler.environment(profile: nil, simulator: false) == .production)
    #expect(PushHandler.environment(profile: Data([1, 2, 3]), simulator: false) == .production)
    #expect(PushHandler.environment(profile: Data("<?xml broken</plist>".utf8), simulator: false) == .production)
}

@MainActor @Test func a719_topicIsTheBundleOfTheRunningApp() async throws {
    // The test program has no bundle of the app: with no topic the flag stays off.
    let setup = try await A710Setup.make(bundle: nil)
    defer { Task { await setup.end() } }
    let handler = PhoneRoot.pushHandler(model: setup.model, notifier: setup.notifier)
    #expect(handler.topic == (Bundle.main.bundleIdentifier ?? ""))
    #expect(!handler.enabled)
}

@MainActor @Test func a719_productionEnvironmentIsSent() async throws {
    let setup = try await A719Setup.make(environment: .production)
    defer { Task { await setup.end() } }
    await setup.ready()
    setup.handler.tokenArrived(token)
    await phoneEventually("registered") { await setup.registers().count == 1 }
    #expect(await setup.registers().first?.environment == .production)
}

@Test func a719_theFlagIsYesAndNothingElse() {
    #expect(PushHandler.isEnabled("YES"))
    #expect(PushHandler.isEnabled(true))
    #expect(!PushHandler.isEnabled("NO"))
    #expect(!PushHandler.isEnabled(false))
    #expect(!PushHandler.isEnabled("yes"))
    #expect(!PushHandler.isEnabled(1))
    #expect(!PushHandler.isEnabled(nil))
}

@Test func a719_tokenIsHexAndLogsOnlyItsHead() {
    #expect(PushHandler.hex(Data([0x00, 0x0A, 0xFF])) == "000aff")
    let long = String(repeating: "0123456789abcdef", count: 4)
    #expect(PushHandler.inLog(long) == "01234567…")
    #expect(PushHandler.inLog(String(long.prefix(31))) == "(31 characters)")
    #expect(PushHandler.inLog("ab") == "(2 characters)")
    #expect(!PushHandler.inLog(long).contains(String(long.prefix(9))))
}

// MARK: The wiring

@MainActor @Test func a719_rootMakesAHandlerThatDoesNothingWhileTheFlagIsOff() async throws {
    // The test program has no `PitwallPush` key: the build's flag is off.
    let setup = try await A710Setup.make()
    defer { Task { await setup.end() } }
    let handler = PhoneRoot.pushHandler(model: setup.model, notifier: setup.notifier)
    setup.notifier.push = handler
    handler.begin()
    handler.tokenArrived(token)
    setup.notifier.sceneChanged(active: true)
    await a719_settle()
    #expect(await setup.host.commands.allSatisfy { if case .registerPush = $0 { false } else if case .removePush = $0 { false } else { true } })
}

@MainActor @Test func a719_notifierGivesThePermissionWithoutAsking() async throws {
    let center = A710Center()
    center.state = .denied
    let setup = try await A710Setup.make(center: center)
    defer { Task { await setup.end() } }
    #expect(await setup.notifier.permission() == .denied)
    center.state = .notAsked
    #expect(await setup.notifier.permission() == .notAsked)
    #expect(center.asks == 0, "the permission is never asked here")
    // No bundle identifier: no center, so nothing is registered.
    let bare = try await A710Setup.make(bundle: nil)
    defer { Task { await bare.end() } }
    #expect(await bare.notifier.permission() == .notAsked)
}

// MARK: Each connection is told by its own event

@MainActor @Test func a719_newConnectionIsToldWhileThePermissionIsRead() async throws {
    let setup = try await A719Setup.make()
    defer { Task { await setup.end() } }
    await setup.ready()
    setup.handler.tokenArrived(token)
    await phoneEventually("first") { await setup.registers().count == 1 }
    // The read of the permission waits; the host drops and the phone connects again meanwhile.
    setup.gate.close()
    await setup.hosts[0].dropAll()
    await phoneEventually("connected again") { await setup.hosts[0].dials >= 2 && setup.model.hosts.first?.state == .ready }
    setup.gate.open()
    await phoneEventually("told again") { await setup.registers().count == 2 }
}

@MainActor @Test func a719_newConnectionIsToldToRemoveWhileThePermissionIsRead() async throws {
    let setup = try await A719Setup.make(permission: .denied)
    defer { Task { await setup.end() } }
    await setup.ready()
    await phoneEventually("removed") { await setup.removes() == 1 }
    setup.gate.close()
    await setup.hosts[0].dropAll()
    await phoneEventually("connected again") { await setup.hosts[0].dials >= 2 && setup.model.hosts.first?.state == .ready }
    setup.gate.open()
    await phoneEventually("removed again") { await setup.removes() == 2 }
}

@MainActor @Test func a719_hostsThatAreNotReadyOrNotVersion2AreToldNothing() async throws {
    // 0: protocol 1, 1: rejects the device, 2: no host key, 3: the one that is told.
    let setup = try await A719Setup.make(hosts: 4, old: [0], rejecting: [1], keyless: [2])
    defer { Task { await setup.end() } }
    await phoneEventually("states") {
        let states = setup.model.hosts.map(\.state)
        return states.count == 4 && states[3] == .ready && states[2] == .keyMissing
    }
    // A host that says protocol 1 never becomes ready for a keyed phone, and is told nothing either way.
    #expect(setup.model.hosts[0].state != .ready)
    setup.handler.tokenArrived(token)
    await phoneEventually("the host of protocol 2") { await setup.registerCounts()[3] == 1 }
    await a719_settle()
    #expect(await setup.registerCounts() == [0, 0, 0, 1])
    setup.permission.value = .denied
    setup.handler.permissionChanged()
    await phoneEventually("removed on the one") { await setup.removeCounts()[3] == 1 }
    await a719_settle()
    #expect(await setup.removeCounts() == [0, 0, 0, 1])
}

// MARK: The token reaches the handler that asked

@MainActor @Test func a719_tokenOfIOSReachesTheHandlerThatBegan() async throws {
    // No launch of the process is kept (a retried start): the token goes to the handler that began.
    let setup = try await A719Setup.make(begin: false)
    defer { Task { await setup.end() } }
    await setup.ready()
    setup.handler.begin()
    PhoneRoot.pushTokenArrived(token)
    await phoneEventually("registered") { await setup.registers().count == 1 }
    #expect(await setup.registers().first?.token == tokenHex)
}

// MARK: Nothing of iOS with the flag off, no token in a log, a failed registration

@MainActor @Test func a719_flagOffNeverMakesOrCallsIOS() async throws {
    let setup = try await A710Setup.make()
    defer { Task { await setup.end() } }
    var made = 0
    let remote = A719Remote()
    let handler = PhoneRoot.pushHandler(model: setup.model, notifier: setup.notifier, remote: { made += 1; return remote })
    setup.notifier.push = handler
    handler.begin()
    setup.notifier.sceneChanged(active: true)
    setup.notifier.sceneChanged(active: false)
    await a719_settle()
    #expect(made == 0 && remote.asks == 0)
}

@MainActor @Test func a719_noLogLineHoldsMoreThanTheHeadOfAToken() async throws {
    let setup = try await A719Setup.make(hosts: 2, refusing: [0])
    defer { Task { await setup.end() } }
    await setup.ready()
    let long = Data((0..<32).map { UInt8(0xA0 + $0 % 16) })
    let hex = PushHandler.hex(long)
    setup.handler.tokenArrived(long)
    await phoneEventually("both told") { (await setup.refusals(), await setup.registerCounts()) == (1, [0, 1]) }
    struct Failure: Error { var token: String }
    setup.handler.registrationFailed(Failure(token: hex))
    await a719_settle()
    #expect(setup.lines.all.count >= 3)
    for line in setup.lines.all { #expect(!line.contains(String(hex.prefix(9))), "\(line)") }
    #expect(setup.lines.all.contains { $0.contains(String(hex.prefix(8))) })
    #expect(setup.lines.all.contains { $0.contains("refused") && $0.contains("failedPrecondition") })
}

@MainActor @Test func a719_aStoppedCommandIsNotARefusal() async throws {
    let setup = try await A719Setup.make(mute: true)
    defer { setup.folder.remove() }
    await setup.ready()
    setup.handler.tokenArrived(token)
    await a719_settle()
    await setup.model.stop()
    await phoneEventually("stopped") { setup.lines.all.contains { $0.contains("stopped") } }
    #expect(!setup.lines.all.contains { $0.contains("refused") })
}

@MainActor @Test func a719_aFailedRegistrationIsAskedAgainWhenTheAppBecomesActive() async throws {
    let setup = try await A719Setup.make()
    defer { Task { await setup.end() } }
    await phoneEventually("asked") { setup.remote.asks == 1 }
    setup.handler.permissionChanged()
    await a719_settle()
    #expect(setup.remote.asks == 1, "not asked twice while nothing failed")
    struct Failure: Error {}
    setup.handler.registrationFailed(Failure())
    setup.handler.permissionChanged()
    await phoneEventually("asked again") { setup.remote.asks >= 2 }
}

@MainActor @Test func a719_theAppBecomingActiveReadsThePermissionAndAsksAgain() async throws {
    let setup = try await A710Setup.make()
    defer { Task { await setup.end() } }
    let remote = A719Remote()
    let notifier = setup.notifier
    let handler = PushHandler(
        model: setup.model, enabled: true, environment: .sandbox, topic: "com.marclamy.bastion", permission: { await notifier.permission() },
        remote: remote)
    notifier.push = handler
    handler.begin()
    await phoneEventually("asked") { remote.asks == 1 }
    struct Failure: Error {}
    handler.registrationFailed(Failure())
    notifier.sceneChanged(active: true)
    await phoneEventually("asked again") { remote.asks >= 2 }
}
