import BastionKit
import SwiftUI
import Testing

@testable import BastionPhoneUI

@MainActor
private func a3149Dashboard(_ hosts: [PhoneHost]) -> PhoneHomeValues {
    let rows = hosts.map { host in
        var space = PhoneSample.chatWorkspace
        space.id = "shared"
        space.name = "Police Nationale glossary"
        space.machine = host.id == "home" ? .home : .work
        return PhoneDrawerRow(
            recordID: host.id, workspace: space, projectID: "league",
            stage: host.id == "home" ? .readyToMerge : .readyForPr, chats: [])
    }
    let machines = hosts.map {
        PhoneMachineRow(recordID: $0.id, machine: $0.id == "home" ? .home : .work, address: "", link: PhoneMachineRow.link(of: $0))
    }
    let needs = NeedsYouValues.of(hosts: hosts, facts: [:], answers: NeedsYouAnswerState(), now: NeedsYouChiefSample.now)
    return PhoneHomeValues.of(rows: rows, needsYou: needs, machines: machines, hosts: hosts)
}

@MainActor
@Test func a3149_shipAvailabilityFollowsTheMatchingMacThroughReconnect() {
    var home = NeedsYouChiefSample.host
    home.record.id = "home"
    var work = home
    work.record.id = "work"
    work.state = .disconnected
    work.row = .unreachable
    var dashboard = a3149Dashboard([work, home])
    #expect(dashboard.waiting?.stale == true)
    #expect(dashboard.ship.map(\.recordID) == ["home"])
    work.state = .ready
    work.row = nil
    work.catchingUp = true
    dashboard = a3149Dashboard([home, work])
    #expect(dashboard.ship.map(\.recordID) == ["home"])
    home.catchingUp = true
    #expect(a3149Dashboard([home, work]).ship.isEmpty)
    work.catchingUp = false
    #expect(a3149Dashboard([home, work]).ship.map(\.recordID) == ["work"])
    home.catchingUp = false
    #expect(a3149Dashboard([home, work]).ship.count == 2)
}

#if os(macOS)
import AppKit

@MainActor
@Test func a3149_singleMacKeepsItsActionLabelAndSeveralMacsNameTheTarget() throws {
    var home = NeedsYouChiefSample.host
    home.record.id = "home"
    var work = home
    work.record.id = "work"
    for hosts in [[home], [work, home]] {
        let dashboard = a3149Dashboard(hosts)
        var opened: [String] = []
        let screen = PhoneHomeScreen(values: dashboard, actions: PhoneHomeActions(ship: { opened.append($0.recordID) }))
        let (window, view) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: .large)
        defer { withExtendedLifetime(window) {} }
        let button = try #require(a3012Nodes(view).first { $0.id == "home.ship.home/shared" })
        let label = button.object.accessibilityLabel?() ?? nil
        let suffix = hosts.count == 1 ? "" : ", Home Mac"
        #expect(label == "Merge, Police Nationale glossary" + suffix)
        #expect(button.press() && opened == ["home"])
    }
}
#endif
