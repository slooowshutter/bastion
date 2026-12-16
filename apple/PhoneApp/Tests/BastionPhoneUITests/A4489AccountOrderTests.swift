import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

private actor A4489Request {
    private(set) var command: BNCommand?
    func hold(_ command: BNCommand) { self.command = command }
}

private struct A4489Dialer: TransportDialer {
    let inner: PhoneTestDialer
    let request: A4489Request
    var endpoint: URL? { inner.endpoint }

    func dial() async throws -> any Transport { Link(inner: try await inner.dial(), request: request) }

    struct Link: Transport {
        let inner: any Transport
        let request: A4489Request
        func receive() async throws -> Data? { try await inner.receive() }
        func close() async { await inner.close() }
        func send(_ frame: Data) async throws {
            if case .message(let message) = try FrameCodec.decodeFromClient(frame),
               case .command(let command) = message.body, case .preferClaudeAccount = command.body {
                await request.hold(command)
            } else {
                try await inner.send(frame)
            }
        }
    }
}

@MainActor @Test(arguments: ["event first", "reply first", "hidden", "revision", "wrong spelling", "refused"])
func a4489_phoneUsageOnlyConfirmsTheExactOrderOnTheSameMac(_ scenario: String) async throws {
    let host = PhoneTestHost()
    let request = A4489Request()
    let folder = try PhoneTempFolder().make()
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: host, keys: keys)
    try folder.records.save([record])
    let owner = BNOrganization.with {
        $0.organizationID = BastionID.make()
        $0.name = "Studio"
        $0.accounts = ["Café", "Backup"].map { name in
            .with { $0.accountID = BastionID.make(); $0.agent = "claude"; $0.name = name }
        }
    }
    var snapshot = phoneSnapshot()
    snapshot.organizations = [owner]
    snapshot.projects[0].organizationID = owner.organizationID
    await host.set(snapshot: snapshot)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test",
        makeDialer: { A4489Dialer(inner: PhoneTestDialer(host: host, url: $0), request: request) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    defer { Task { await model.stop(); folder.remove() } }
    let picker = PhoneAccountPicker(model)
    await phoneEventually("account choice is available") { picker.option("Backup", on: record.id) != nil }
    let order = try #require(picker.option("Backup", on: record.id))
    let expected = try #require(PhoneAccountOrder.preferred(order.request, in: owner))
    let decision = try #require(await picker.prepare(order))
    let sending = Task { await picker.confirm(decision) }
    await phoneEventually("preference sent") { await request.command != nil }
    let command = try #require(await request.command)
    #expect(command.body == .preferClaudeAccount(order.request))
    var reply = BNHostMessage()
    reply.commandResult.commandID = command.commandID
    if scenario == "refused" {
        reply.commandResult.error.code = .invalidArgument
    } else {
        reply.commandResult.organization = expected
        if scenario == "wrong spelling" { reply.commandResult.organization.accounts[1].name = "Cafe\u{301}" }
    }
    let early = scenario == "event first" || scenario == "hidden"
    if !early {
        try await host.push(reply)
        await sending.value
        #expect(picker.message(on: record.id) != nil && picker.success(for: order) == nil)
        #expect(picker.busy == (scenario == "reply first" || scenario == "revision"))
        if scenario == "refused" { #expect(picker.message(on: record.id)?.contains("refused") == true) }
        if scenario == "revision" { model.modelListsConnection[record.id, default: 0] += 1 }
    }
    try await host.pushHostEvent(.with { $0.organizationUpserted = expected })
    await phoneEventually("live order changed") { picker.live?.first == true }
    let current = try #require(picker.live)
    picker.updated()
    if early {
        #expect(picker.busy && picker.success(for: current) == nil)
        if scenario == "hidden" { picker.cancel() }
        try await host.push(reply)
        await sending.value
    }
    #expect(!picker.busy && picker.message(on: record.id) == nil)
    guard scenario == "event first" || scenario == "reply first" else {
        #expect(picker.success(for: current) == nil)
        return
    }
    await phoneEventually("verified success on this Mac") {
        picker.success(for: current) == current.preference.success(on: record.name)
    }
    #if os(macOS)
    let source = try #require(PhoneUsageSource.live(recordID: record.id, model: model, home: true))
    let cards = PhoneAccountWindows(
        accounts: PhoneHomeUsageAccount.claudeRows(.init(), organizations: source.organizations),
        host: source, scope: "usage.accounts", choice: .constant(.five), priority: (picker, record.id))
    let (window, view) = PhoneSnapshot.laidOutView(
        of: cards.frame(width: PhoneTheme.Drawer.width), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    #expect(a3012Nodes(view).contains { $0.id == "usage.accounts.confirmed" })
    #endif
    let next = try #require(picker.option("Café", on: record.id))
    _ = try #require(await picker.prepare(next))
    #expect(picker.success(for: current) == nil)
    picker.cancel()
    #expect(picker.success(for: current) == nil)
}
