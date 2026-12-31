import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func studioPhone_reopensSharedPairingAndReceivesWorkspaces() async throws {
    let local = try PhoneTempFolder().make()
    defer { local.remove() }
    let group = try PhoneTempFolder().make()
    defer { group.remove() }
    let shared = SharedFolder(url: group.url)
    let host = PhoneTestHost()
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(name: "14", url: URL(string: "ws://100.64.0.1:7433/v1/socket"), host: host, keys: keys)
    await host.set(snapshot: phoneSnapshot())
    try shared.hosts.write([record])
    let model = phoneModel(local, host: host, keys: keys)
    _ = PhoneRoot.ideasParts(model: model, folder: local.folder, shared: shared)
    model.start()
    #expect(PhoneRoot.screen(hosts: model.hosts, pairingState: model.pairingState, flowOpen: false) == .workspaces)
    #expect(try shared.hosts.read() == [record])
    #expect(try local.records.load() == [record])
    if !model.hosts.isEmpty {
        await phoneEventually("workspace from the paired Mac") { model.hosts.first?.work.workspaces.first?.name == "Standings tie-break" }
    }
    await model.stop()
}

@MainActor @Test func studioPhone_noImplicitPairingOrRevivingForgottenMachines() async throws {
    let local = try PhoneTempFolder().make()
    defer { local.remove() }
    let group = try PhoneTempFolder().make()
    defer { group.remove() }
    let shared = SharedFolder(url: group.url)
    let host = PhoneTestHost()
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(name: "14", url: URL(string: "ws://100.64.0.1:7433/v1/socket"), host: host, keys: keys)
    try shared.hosts.write([record])
    let fresh = phoneModel(local, host: host, keys: MemoryDeviceKeys())
    _ = PhoneRoot.ideasParts(model: fresh, folder: local.folder, shared: shared)
    fresh.start()
    #expect(fresh.hosts.isEmpty)
    #expect(try shared.hosts.read() == [record])
    await fresh.stop()
    try shared.hosts.write([record, record])
    try local.folder.recoverHosts(from: shared.hosts, keys: keys)
    #expect(try local.records.load().isEmpty)
    try shared.hosts.write([record])
    try local.records.save([])
    try local.folder.recoverHosts(from: shared.hosts, keys: keys)
    #expect(try local.records.load().isEmpty)
    #expect(await host.dials == 0)
}

@Test func studioPhone_stepSymbolsMatchTheirAction() {
    #expect(PhoneStep(id: "agent", kind: .tool, label: "Asked an agent", preview: "Review").symbol == "person.2")
    #expect(PhoneStep(id: "image", kind: .read, label: "Read", preview: "home.png").symbol == "photo")
    #expect(PhoneStep(id: "redacted", kind: .read, label: "Read", preview: "home.png", redacted: true).symbol == "doc.text")
}

@MainActor @Test func studioPhone_reconnectsWhenTailscaleComesUpInForeground() async throws {
    let local = try PhoneTempFolder().make()
    defer { local.remove() }
    let host = PhoneTestHost()
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(name: "14", url: URL(string: "ws://100.64.0.1:7433/v1/socket"), host: host, keys: keys)
    try local.records.save([record])
    await host.set(snapshot: phoneSnapshot())
    let phases = FakeLife()
    let tailnet = A721Tailnet(false)
    let model = phoneModel(local, host: host, keys: keys, life: phases, hasTailnet: { tailnet.on })
    let life = AppLife(model: model)
    let task = Task { await life.run() }
    phases.send(.active)
    await phoneEventually("Tailscale is offline") { model.hosts.first?.row == .noTailnet && model.hosts.first?.state == .disconnected }
    life.networkChanged()
    #expect(await host.dials == 0)
    tailnet.set(true)
    life.networkChanged()
    await phoneEventually("the workspace arrived without a second pairing") {
        model.hosts.first?.work.workspaces.first?.name == "Standings tie-break"
    }
    life.networkChanged()
    #expect(await host.dials == 1)
    phases.finish()
    await task.value
    await model.stop()
}

@MainActor @Test func studioPhone_preservesPendingPairingAndUnreadableHostFile() async throws {
    let local = try PhoneTempFolder().make()
    defer { local.remove() }
    let group = try PhoneTempFolder().make()
    defer { group.remove() }
    let shared = SharedFolder(url: group.url)
    let host = PhoneTestHost()
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(name: "14", url: URL(string: "ws://100.64.0.1:7433/v1/socket"), host: host, keys: keys)
    try shared.hosts.write([record])
    let pending = local.url.appendingPathComponent("pairing.json")
    let unreadable = Data("{".utf8)
    try unreadable.write(to: pending)
    try local.folder.recoverHosts(from: shared.hosts, keys: keys)
    #expect(try local.records.load().isEmpty)
    #expect(try Data(contentsOf: pending) == unreadable)
    try FileManager.default.removeItem(at: pending)
    let primary = local.url.appendingPathComponent("hosts.json")
    try unreadable.write(to: primary)
    try local.folder.recoverHosts(from: shared.hosts, keys: keys)
    #expect(try Data(contentsOf: primary) == unreadable)
    #expect(try shared.hosts.read() == [record])
}
