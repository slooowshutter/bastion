import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

#if os(macOS) && DEBUG
import AppKit

@MainActor private final class A3724Sheet {
    var open = true
}

@MainActor @Test func a3724_switchesFromTheSelectedMacWaitForReadbackAndIgnoreStaleTaps() async throws {
    let folder = try PhoneTempFolder().make()
    let fixture = FixturePhoneAlerts()
    let world = FixtureWorld(phoneAlerts: fixture)
    let record = FixtureHost.record
    try folder.records.save([record])
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in FixtureDialer(world: world) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    defer { Task { await fixture.hold(false); await model.stop(); folder.remove() } }
    let preferences = PhoneAlertPreferences(model: model)
    await phoneEventually("Keyed fixture is live") { preferences.target(record.id) != nil }
    let machines = PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date()).machines
    let mac = try #require(machines.first)
    let target = PhoneAlertSettings.Target(mac, preferences: preferences)
    let link = try #require(target.link)
    #expect(link.device == record.deviceID && link.source.hostID == record.firstHostID)
    var other = mac
    other.recordID = "another"
    #expect(PhoneAlertSettings.Target(other, preferences: preferences).link == nil)
    other = mac
    other.link = .problem(.updateHost)
    let old = PhoneAlertSettings.Target(other, preferences: preferences)
    #expect(old.link == nil)
    let (oldWindow, oldView) = PhoneSnapshot.laidOutView(
        of: PhoneAlertSettings(target: old, preferences: preferences, visible: { true }), dynamicTypeSize: .large)
    defer { oldWindow.orderOut(nil) }
    #expect(a3012Nodes(oldView).contains { $0.id == "alerts.disconnected" })
    #expect(await fixture.reads == 0)

    await fixture.hold(true)
    let sheet = A3724Sheet()
    let view = PhoneAlertSettings(target: target, preferences: preferences, visible: { sheet.open })
    let (window, root) = PhoneSnapshot.laidOutView(of: view.frame(width: 320), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    func node(_ id: String) -> A3012Node? {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).first { $0.id == "alerts.\(id)" }
    }
    func press(_ id: String) throws {
        let action = try #require(node(id))
        let before = preferences.state(link)
        // AppKit's switch can send the action but return false. Check its effect.
        let pressed = action.press()
        if id == "refresh" { #expect(pressed) }
        #expect(preferences.state(link) != before)
    }
    await phoneEventually("Checking without speculative controls") { node("checking") != nil }
    #expect(node("needsYou") == nil && node("machine") != nil)
    await fixture.hold(false)
    await phoneEventually("Three switches after first read") { node("needsYou") != nil }
    for (id, label) in [("needsYou", "Needs you"), ("failed", "Stopped"), ("finished", "Finished")] {
        let item = try #require(node(id))
        let spoken = item.object.accessibilityLabel?() ?? item.object.accessibilityTitle?()
        #expect(spoken == label)
        #expect(item.object.isAccessibilityEnabled?() == true)
    }
    #expect(await fixture.changes == 0)
    await fixture.hold(true)
    try press("failed")
    await phoneEventually("Wait for the Mac to report the new choices") { await fixture.reads == 2 && node("saving") != nil }
    for id in ["needsYou", "failed", "finished"] {
        let item = try #require(node(id))
        #expect(item.object.isAccessibilityEnabled?() == false)
    }
    await fixture.hold(false)
    await phoneEventually("Confirmed again") { node("refresh") != nil }
    guard case .confirmed(let selection) = preferences.state(link) else {
        Issue.record("Missing updated selection")
        return
    }
    #expect(selection.enabled(.needsYou) && !selection.enabled(.failed) && selection.enabled(.finished))
    #expect(await fixture.changes == 1)

    // The Mac changes while the sheet still displays the old revision.
    var external = BNChangePhoneAlerts()
    external.expectedRevision = selection.settings.revision
    external.muteNeedsYou = false
    external.muteFailed = true
    external.muteFinished = true
    #expect(await fixture.change(external))
    try press("needsYou")
    await phoneEventually("Stale writes need a manual check") { node("uncertain") != nil }
    #expect(node("finished") == nil)
    await fixture.setSupported(false)
    try press("refresh")
    await phoneEventually("Older Mac needs an update") { node("unsupported") != nil }
    #expect(node("failed") == nil)
    await fixture.setSupported(true)
    try press("refresh")
    await phoneEventually("Fresh choices") { node("finished") != nil }
    let now = await fixture.settings
    #expect(now.muteFailed && now.muteFinished && !now.muteNeedsYou)
    #expect(await fixture.changes == 3)
    let stale = try #require(node("finished"))
    let staleRead = try #require(node("refresh"))
    sheet.open = false
    _ = stale.press()
    _ = staleRead.press()
    #expect(preferences.state(link) != .loading)
    sheet.open = true
    model.modelListsConnection[record.id, default: 0] += 1
    #expect(preferences.target(record.id) != link)
    _ = stale.press()
    _ = staleRead.press()
    let (replaced, replacedView) = PhoneSnapshot.laidOutView(of: view, dynamicTypeSize: .large)
    defer { replaced.orderOut(nil) }
    let after = a3012Nodes(replacedView)
    #expect(after.contains { $0.id == "alerts.disconnected" })
    #expect(!after.contains { $0.id == "alerts.failed" })
    #expect(await fixture.changes == 3)
    #expect(await fixture.reads == 5)
}
#endif
