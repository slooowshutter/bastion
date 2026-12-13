import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a3543_startBindsToTheSelectedMacAndExpiresAcrossReconnection() async throws {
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
    func contents() -> PhoneDrawerValues {
        PhoneDrawerValues(
            rows: PhoneRoot.drawerRows(hosts: model.hosts, facts: model.chatFacts, now: Date()),
            place: .workspace(recordID: "home", workspaceID: "ws-1", chatID: "chat-1"), groupHosts: PhoneDrawerGroups.live(model))
    }
    func project(_ record: String) -> PhoneRailProject? {
        PhoneRailProject.list(contents(), hosts: model.hosts).first { $0.id.record == record }
    }
    let local = try #require(project("home"))
    let remote = try #require(project("office"))
    #expect(local.selected && !remote.selected)
    #expect(remote.startTarget(in: model, busy: true) == nil)
    let target = try #require(remote.startTarget(in: model, busy: false))
    #expect(target.id.recordID == "office" && target.id.projectID == local.id.project)
    var duplicate = contents()
    duplicate.groupHosts.append(remote.source)
    #expect(PhoneRailProject.list(duplicate, hosts: model.hosts).map(\.id) == [local.id])

    let setup = PhoneWorkspaceStart(model: model)
    setup.select(target)
    setup.draft = "Review workspace setup"
    #expect(setup.canReview && !setup.canCreate)
    await office.hold("host")
    await office.dropAll()
    await phoneEventually("reconnecting") { await office.subscribes.filter { $0 == "host" }.count > 1 }
    #expect(!setup.canReview && !setup.canCreate)
    #expect(remote.startTarget(in: model, busy: false) == nil)
    try await office.release("host")
    await phoneEventually("the selected project is available again") { project("office")?.startTarget(in: model, busy: false) != nil }
    #expect(target.current(model) == nil)
    #expect(!setup.canReview && !setup.canCreate)
    #expect(setup.draft == "Review workspace setup")
    let replacement = try #require(project("office")?.startTarget(in: model, busy: false))
    #expect(replacement != target && replacement.id == target.id)
    var restricted = snapshot.projects[0]
    restricted.kind = .folder
    try await office.pushHostEvent(.with { $0.projectUpserted = restricted })
    await phoneEventually("only the original Mac supports workspace creation") {
        project("office")?.startTarget(in: model, busy: false) == nil && local.startTarget(in: model, busy: false) != nil
    }
    for host in [office, home] {
        let writes = await host.commands.filter {
            switch $0 {
            case .createWorkspace, .createChat, .sendPrompt: true
            default: false
            }
        }
        #expect(writes.isEmpty)
    }
    await model.stop()
}

#if os(macOS)
import AppKit

@MainActor @Test func a3543_unknownOwnerShowsNoUsageAndMacStatesStayDistinctOnCompactRail() throws {
    let machines = [
        PhoneMachineRow(recordID: "home", machine: .home, address: "", link: .connecting),
        PhoneMachineRow(recordID: "work", machine: .work, address: "", link: .problem(.updateHost))
    ]
    var choices: [String] = []
    let rail = PhoneRail(
        shown: true, place: .workspace(recordID: "home", workspaceID: "workspace", chatID: "chat"),
        projects: [], needs: 0, pick: { choice in
            switch choice {
            case .machines: choices.append("machines")
            case .settings: choices.append("settings")
            default: Issue.record("Unexpected route")
            }
        }, close: {}, owner: PhoneDrawerValues(usage: 0.9, machines: machines))
    let (window, view) = PhoneSnapshot.laidOutView(
        of: rail.frame(width: PhoneTheme.Rail.width, height: 320), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let nodes = a3012Nodes(view)
    let settings = try #require(nodes.first { $0.id == "rail.settings" })
    let macs = try #require(nodes.first { $0.id == "rail.machines" })
    let start = try #require(nodes.first { $0.id == "rail.new" })
    #expect((settings.object.accessibilityLabel?() ?? nil) == "Settings")
    let label = (macs.object.accessibilityLabel?() ?? nil) ?? ""
    #expect(label.contains("Home Mac, Connecting") && label.contains("Work Mac, Needs an update"))
    #expect((start.object.accessibilityLabel?() ?? nil) == "New workspace unavailable")
    _ = start.press()
    #expect(choices.isEmpty)
    #expect(macs.press() && settings.press())
    #expect(choices == ["machines", "settings"])
}
#endif
