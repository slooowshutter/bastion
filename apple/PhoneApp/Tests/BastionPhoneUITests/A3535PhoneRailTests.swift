import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@Test func a3535_threeStopsUseTheActualDrawerWidthAndIgnoreVerticalMovement() {
    func landing(_ x: CGFloat, _ y: CGFloat = 0, from start: CGFloat = 0, speed: CGFloat = 0, width: CGFloat = 354) -> PhoneRailPosition? {
        PhoneRailPosition.landing(from: start, delta: CGSize(width: x, height: y), velocity: speed, full: width)
    }
    #expect(landing(37) == .closed)
    #expect(landing(38) == .rail)
    #expect(landing(211) == .rail)
    #expect(landing(212) == .drawer)
    #expect(landing(100, speed: 1000) == .drawer)
    #expect(landing(-50, from: 68) == .closed)
    #expect(landing(160, from: 68) == .drawer)
    #expect(landing(-200, from: 354) == .rail)
    #expect(landing(-320, from: 354) == .closed)
    #expect(landing(180, width: 276) == .drawer)
    #expect(landing(68, 68) == nil)
    #expect(landing(68, -120) == nil)
}

@MainActor @Test func a3535_sameProjectOnTwoMacsShowsOnlyItsOwnRowsAndTheOldConnectionExpires() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let keys = MemoryDeviceKeys()
    let home = PhoneTestHost()
    let office = PhoneTestHost()
    var snapshot = phoneSnapshot()
    snapshot.projects[0].kind = .git
    await home.set(snapshot: snapshot)
    await office.set(snapshot: snapshot)
    let url = try #require(URL(string: "ws://127.0.0.1:7434/v1/socket"))
    let first = try await pairedRecord(id: "home", host: home, keys: keys)
    let second = try await pairedRecord(id: "office", name: "Office", url: url, host: office, keys: keys)
    try folder.records.save([first, second])
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test",
        makeDialer: { PhoneTestDialer(host: $0 == url ? office : home, url: $0) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    await phoneEventually("two connected Macs") { model.hosts.count == 2 && model.hosts.allSatisfy { $0.state == .ready && !$0.catchingUp } }
    let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: model.chatFacts, now: Date())
    var values = PhoneDrawerValues(rows: rows, groupHosts: PhoneDrawerGroups.live(model))
    for route: PhoneDrawerPlace in [.dashboard, .chief, .needsYou, .ideas, .workspace(recordID: "home", workspaceID: "ws-1", chatID: "other")] {
        values.place = route
        #expect(PhoneRailProject.list(values, hosts: model.hosts).isEmpty)
    }
    values.place = .workspace(recordID: "home", workspaceID: "ws-1", chatID: "chat-1")
    let list = PhoneRailProject.list(values, hosts: model.hosts)
    #expect(Set(list.map(\.id)).count == 2)
    #expect(list.filter(\.selected).map(\.id.record) == ["home"])
    let remote = try #require(list.first { $0.id.record == "office" })
    #expect(remote.current(model))
    #expect(remote.scoped(values).rows.map(\.recordID) == ["office"])
    values.groupHosts = values.groupHosts.filter { $0.recordID != "home" }
    #expect(PhoneRailProject.list(values, hosts: model.hosts).isEmpty)
    await model.stop()
    #expect(!remote.current(model))
}

#if os(macOS)
@MainActor @Test func a3535_compactRailExposesPlacesAndDismissalWithoutAnExtraAction() throws {
    var choices: [String] = []
    let rail = PhoneRail(
        shown: true, place: .workspace(recordID: "mac", workspaceID: "workspace", chatID: "chat"),
        projects: [], needs: 12, pick: { if case .needs = $0 { choices.append("needs") } }, close: { choices.append("close") })
    let (window, view) = PhoneSnapshot.laidOutView(of: rail.frame(width: 68, height: 320), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let nodes = a3012Nodes(view)
    #expect(choices.isEmpty)
    for id in ["rail.home", "rail.ideas", "rail.settings"] { #expect(nodes.contains { $0.id == id }) }
    let needs = try #require(nodes.first { $0.id == "rail.needs" })
    #expect(needs.press())
    #expect(choices == ["needs"])
}
#endif
