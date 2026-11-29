import Foundation
import Testing
import os

@testable import BastionKit
@testable import BastionPhoneUI

// Acceptance tests of card A721: the life of the app (CONTRACTS-7.md section
// 10), the presence (7.4) and the folder (9.2), with `FakeLife` in place of
// UIKit. They run bodies of A707 and A709 (built before) and of A721 only.
// Each test first runs `AppLife` or `PhoneFolder.prepare`, so before the card
// it stops at `notBuilt("A721")`.

private let keep: TimeInterval = 0.3

/// The answer of the tailnet check, changed by the test.
final class A721Tailnet: Sendable {
    private let value: OSAllocatedUnfairLock<Bool>
    init(_ on: Bool) { value = OSAllocatedUnfairLock(initialState: on) }
    func set(_ on: Bool) { value.withLock { $0 = on } }
    var on: Bool { value.withLock { $0 } }
}

/// A model of `records` on `host`, and its life running.
@MainActor
private func living(
    _ host: PhoneTestHost, records: (MemoryDeviceKeys) async throws -> [HostRecord], hasTailnet: @escaping @Sendable () -> Bool = { true }
) async throws -> (PhoneModel, FakeLife, PhoneTempFolder, Task<Void, Never>, A721Clock) {
    let folder = try PhoneTempFolder().make()
    let keys = MemoryDeviceKeys()
    try folder.records.save(try await records(keys))
    let life = FakeLife()
    let model = phoneModel(folder, host: host, keys: keys, life: life, hasTailnet: hasTailnet)
    let clock = A721Clock()
    let runner = Task { await AppLife(model: model, keep: keep, wait: clock.wait).run() }
    return (model, life, folder, runner, clock)
}

@MainActor
private func livingModel(_ host: PhoneTestHost) async throws -> (PhoneModel, FakeLife, PhoneTempFolder, Task<Void, Never>, A721Clock) {
    try await living(host) { [try await pairedRecord(host: host, keys: $0)] }
}

@MainActor @Test func a721_backgroundStopsAfterKeep() async throws {
    let host = PhoneTestHost()
    let (model, life, folder, runner, clock) = try await livingModel(host)
    defer { folder.remove() }
    life.send(.active)
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    life.send(.background)
    await phoneEventually("a background task holds it") { life.begun == 1 }
    #expect(model.hosts.first?.state == .ready, "the connection lives on for the keep")
    await clock.endKeep()
    await phoneEventually("stopped after the keep") { model.hosts.first?.state == .disconnected }
    await phoneEventually("the socket closed") { await host.openConnections() == 0 }
    await phoneEventually("the task ended after the stop") { life.ended == 1 }
    life.send(.active)
    await phoneEventually("started again") { await host.dials == 2 && model.hosts.first?.state == .ready }
    life.finish()
    await runner.value
    await model.stop()
}

@MainActor @Test func a721_backBeforeKeepCancelsTheStop() async throws {
    let host = PhoneTestHost()
    let (model, life, folder, runner, clock) = try await livingModel(host)
    defer { folder.remove() }
    life.send(.active)
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    life.send(.background)
    await phoneEventually("a background task") { life.begun == 1 }
    life.send(.active)
    await phoneEventually("the task ended at the return") { life.ended == 1 }
    clock.fire()
    let pings = await host.pings
    life.send(.inactive)
    life.send(.active)
    await phoneEventually("a probe, after the clock ran out") { await host.pings > pings }
    #expect(model.hosts.first?.state == .ready, "no stop after a return within the keep")
    #expect(await host.dials == 1)
    life.finish()
    await runner.value
    await model.stop()
}

@MainActor @Test func a721_expiredTaskStopsAtOnce() async throws {
    let host = PhoneTestHost()
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let keys = MemoryDeviceKeys()
    try folder.records.save([try await pairedRecord(host: host, keys: keys)])
    let life = FakeLife()
    let model = phoneModel(folder, host: host, keys: keys, life: life)
    let clock = A721Clock()
    let runner = Task { await AppLife(model: model, keep: 60, wait: clock.wait).run() }
    life.send(.active)
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    life.send(.background)
    await phoneEventually("a background task") { life.begun == 1 }
    life.expireNow()
    await phoneEventually("stopped long before the keep") { model.hosts.first?.state == .disconnected }
    await phoneEventually("the task ended") { life.ended == 1 }
    life.finish()
    await runner.value
    await model.stop()
}

@MainActor @Test func a721_probeWhenActiveAgain() async throws {
    let host = PhoneTestHost()
    let (model, life, folder, runner, _) = try await livingModel(host)
    defer { folder.remove() }
    life.send(.active)
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    let pings = await host.pings
    life.send(.inactive)
    life.send(.active)
    await phoneEventually("a probe of the running connection") { await host.pings > pings }
    #expect(await host.dials == 1, "probed, not dialed again")
    life.finish()
    await runner.value
    await model.stop()
}

@MainActor @Test func a721_presenceWhenActive() async throws {
    let host = PhoneTestHost()
    await host.set(snapshot: phoneSnapshot())
    let (model, life, folder, runner, _) = try await livingModel(host)
    defer { folder.remove() }
    life.send(.active)
    await phoneEventually("set_presence active") { await host.presences.contains { $0.active } }
    #expect(await host.presences.first?.chatID == "", "no chat on screen")
    model.setActive(true, chatID: "chat-1")
    await phoneEventually("set_presence with the chat") { await host.presences.contains { $0.active && $0.chatID == "chat-1" } }
    life.finish()
    await runner.value
    await model.stop()
}

@MainActor @Test func a721_presenceKeptUntilStop() async throws {
    let host = PhoneTestHost()
    let (model, life, folder, runner, clock) = try await livingModel(host)
    defer { folder.remove() }
    life.send(.active)
    await phoneEventually("set_presence active") { await host.presences.contains { $0.active } }
    let sent = await host.presences.count
    life.send(.inactive)
    life.send(.background)
    await clock.endKeep()
    await phoneEventually("stopped after the keep") { model.hosts.first?.state == .disconnected }
    await phoneEventually("the socket closed") { await host.openConnections() == 0 }
    #expect(await host.presences.count == sent, "no set_presence when going to the background: the end of the socket ends it")
    life.finish()
    await runner.value
    await model.stop()
}

@Test func a721_folderNotInBackup() throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let folder = PhoneFolder(url: temp.url.appendingPathComponent("Bastion"))
    try folder.prepare()
    var isFolder: ObjCBool = false
    #expect(FileManager.default.fileExists(atPath: folder.url.path, isDirectory: &isFolder) && isFolder.boolValue)
    #expect(try folder.url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    var unmarked = folder.url
    var values = URLResourceValues()
    values.isExcludedFromBackup = false
    try unmarked.setResourceValues(values)
    try folder.prepare()
    #expect(try folder.url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true, "set again at each start")
    #expect(PhoneFolder.keychainService == "com.marclamy.bastion.keys")
}

@MainActor @Test func a721_noRestartWhenRejected() async throws {
    let (refusing, fine) = (PhoneTestHost(), PhoneTestHost())
    await refusing.set(rejectCode: .revoked)
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let keys = MemoryDeviceKeys()
    let revoked = try await pairedRecord(name: "Home Mac", host: refusing, keys: keys)
    let working = try await pairedRecord(name: "Work Mac", url: URL(string: "ws://127.0.0.1:7434/v1/socket"), host: fine, keys: keys)
    try folder.records.save([revoked, working])
    let life = FakeLife()
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: life, names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { url in PhoneTestDialer(host: url.port == 7434 ? fine : refusing, url: url) }, hasTailnet: { true },
        timing: phoneTestTiming)
    let clock = A721Clock()
    let runner = Task { await AppLife(model: model, keep: keep, wait: clock.wait).run() }
    life.send(.active)
    await phoneEventually("rejected and ready") { model.hosts.map(\.state) == [.rejected(.revoked), .ready] }
    life.send(.background)
    await clock.endKeep()
    await phoneEventually("stopped") { model.hosts.last?.state == .disconnected }
    let dials = await refusing.dials
    await refusing.set(rejectCode: nil)
    life.send(.active)
    await phoneEventually("the other record started again") { await fine.dials == 2 && model.hosts.last?.state == .ready }
    let pings = await fine.pings
    life.send(.active)
    await phoneEventually("a later activation went through the records") { await fine.pings > pings }
    #expect(await refusing.dials == dials, "a rejected record waits for the owner's button")
    #expect(model.hosts.first?.state == .rejected(.revoked))
    life.finish()
    await runner.value
    await model.stop()
}

@MainActor @Test func a721_keyMissingWaits() async throws {
    let host = PhoneTestHost()
    let (model, life, folder, runner, clock) = try await living(host) { keys in
        var lost = try await pairedRecord(name: "Studio", url: URL(string: "ws://127.0.0.1:7436/v1/socket"), host: host, keys: keys)
        lost.hostKey = nil
        return [lost, try await pairedRecord(name: "Home Mac", host: host, keys: keys)]
    }
    defer { folder.remove() }
    life.send(.active)
    await phoneEventually("one ready, one keyMissing") { model.hosts.map(\.state) == [.keyMissing, .ready] }
    life.send(.background)
    await clock.endKeep()
    await phoneEventually("stopped") { model.hosts.last?.state == .disconnected }
    life.send(.active)
    await phoneEventually("the other record started again") { model.hosts.last?.state == .ready }
    #expect(model.hosts.first?.state == .keyMissing, "keyMissing waits for the owner's button")
    #expect(await host.dials == 2)
    life.finish()
    await runner.value
    await model.stop()
}

@MainActor @Test func a721_noTailnetDialsAgainWhenActive() async throws {
    let host = PhoneTestHost()
    let tailnet = A721Tailnet(false)
    let (model, life, folder, runner, clock) = try await living(host, records: { keys in
        [try await pairedRecord(url: URL(string: "ws://100.64.0.1:7433/v1/socket"), host: host, keys: keys)]
    }, hasTailnet: { tailnet.on })
    defer { folder.remove() }
    life.send(.active)
    await phoneEventually("row 2") { model.hosts.first?.row == .noTailnet }
    #expect(await host.dials == 0)
    tailnet.set(true)
    life.send(.background)
    await clock.endKeep()
    await phoneEventually("the background task ended") { life.ended == 1 }
    life.send(.active)
    await phoneEventually("the check runs again at becoming active, and connects") { model.hosts.first?.state == .ready }
    life.finish()
    await runner.value
    await model.stop()
}

@MainActor @Test func a721_pairingClosesInBackground() async throws {
    let host = PhoneTestHost()
    await host.openOffer(code: "K7QDM2XR9FTP")
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let keys = MemoryDeviceKeys()
    _ = try PairingSession.makeRequest(
        code: "K7QDM2XR9FTP", phoneName: "Marc's iPhone", shownName: "home-mac", host: "127.0.0.1", port: 7433, pairAgainRecordID: nil,
        keys: keys, file: folder.pairing, now: Date())
    let life = FakeLife()
    let model = phoneModel(folder, host: host, keys: keys, life: life)
    let clock = A721Clock()
    let runner = Task { await AppLife(model: model, keep: keep, wait: clock.wait).run() }
    life.send(.active)
    await phoneEventually("the request waits on an open socket") { await host.hasAsker() }
    life.send(.background)
    await clock.endKeep()
    await phoneEventually("its socket closes after the keep") { await host.openConnections() == 0 }
    #expect(try folder.pairing.load() != nil, "pairing.json stays")
    life.send(.active)
    await phoneEventually("taken up again") { await host.hasAsker() }
    #expect(await host.dials == 2)
    life.finish()
    await runner.value
    await model.stop()
}
