import Foundation
import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a34b_screenFollowsOneActivePairing() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let host = PhoneTestHost()
    let keys = MemoryDeviceKeys()
    let endpoint = try #require(URL(string: "ws://100.64.0.1:7433/v1/socket"))
    let record = try await pairedRecord(url: endpoint, host: host, keys: keys)
    try folder.records.save([record])
    await host.set(snapshot: phoneSnapshot())
    let model = phoneModel(folder, host: host, keys: keys)
    let health = PhoneMachineHealth.live(model)
    model.start()
    model.setActive(true, chatID: nil)
    defer { Task { await model.stop() } }
    await phoneEventually("Active Mac") {
        model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false
    }
    let rows = PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date()).machines
    let row = try #require(rows.first)
    let selection = try #require(PhoneMachineDetails.Selection(row, store: health))
    func visit(_ mac: PhoneMachineRow) -> PhoneScreenButton.Visit? {
        PhoneScreenButton.Visit(selection, mac: mac, health: health, model: model)
    }
    #expect(visit(row)?.address == "100.64.0.1")
    var changed = row
    changed.address = "100.64.0.6"
    #expect(visit(changed) == nil)
    changed = row
    changed.link = .connecting
    #expect(visit(changed) == nil)
    model.setActive(false, chatID: nil)
    #expect(visit(row) == nil)
}
