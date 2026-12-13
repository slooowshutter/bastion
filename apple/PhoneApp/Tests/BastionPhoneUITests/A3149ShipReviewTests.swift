import BastionKit
import Foundation
import SwiftUI
import Testing

@testable import BastionPhoneUI

private func a3149Row(_ id: String, _ stage: BNWorkspaceStage?, host: String = "home") -> PhoneDrawerRow {
    var workspace = PhoneSample.chatWorkspace
    workspace.id = id
    workspace.name = "Standings tie-break"
    workspace.machine = host == "home" ? .home : .work
    workspace.state = .idle
    return PhoneDrawerRow(recordID: host, workspace: workspace, projectID: "league", stage: stage, chats: [])
}

private let a3149Home = PhoneMachineRow(recordID: "home", machine: .home, address: "", link: .connected)
private let a3149Office = PhoneMachineRow(recordID: "office", machine: .work, address: "", link: .connected)

@Test func a3149_reviewOnlyHasNoReadyCountAndTracksStageChanges() {
    var row = a3149Row("one", .inReview)
    func home() -> PhoneHomeValues { .of(rows: [row, row], needsYou: 0, machines: [a3149Home]) }
    #expect(home().shipping == [row])
    #expect(home().ship.isEmpty && !home().summary.contains("ready to ship"))
    for stage: BNWorkspaceStage in [.readyForPr, .readyToMerge] {
        row.stage = stage
        #expect(home().shipping == [row] && home().ship == [row])
        #expect(home().summary.contains("1 is ready to ship"))
    }
    for stage: BNWorkspaceStage? in [.idea, .building, .merged, .closed, .unspecified, .UNRECOGNIZED(99), nil] {
        row.stage = stage
        #expect(home().shipping.isEmpty && home().ship.isEmpty)
    }
}

@Test func a3149_sameIDOnOtherHostNeverEnablesAnUnavailableAction() {
    let rows = [a3149Row("ws", .readyToMerge), a3149Row("ws", .inReview, host: "office")]
    var home = PhoneHomeValues.of(rows: rows, needsYou: 0, machines: [a3149Office])
    #expect(home.shipping == rows && home.ship.isEmpty)
    var machine = a3149Home
    machine.link = .connecting
    home.machines.append(machine)
    #expect(home.ship.isEmpty)
    home.machines = [a3149Office, a3149Home]
    #expect(home.ship == [rows[0]])
    let stale = NeedsYouValues(host: .home, stale: true)
    home = .of(rows: rows, needsYou: stale, machines: [a3149Home, a3149Office])
    #expect(home.shipping == rows && home.ship.isEmpty)
    #expect(home.summary.contains("last known"))
}

#if os(macOS)
import AppKit

@MainActor @Test func a3149_dashboardOpensTheExactWorkspaceAndOnlyReadyButtonsRouteToShip() throws {
    var review = a3149Row("ws", .inReview, host: "office")
    review.workspace.state = .working
    let create = a3149Row("ws", .readyForPr)
    let merge = a3149Row("merge", .readyToMerge)
    let home = PhoneHomeValues.of(rows: [review, review, create, merge], needsYou: 0, machines: [a3149Home, a3149Office])
    #expect(home.summary.contains("2 are ready to ship"))
    for size in [DynamicTypeSize.large, PhoneTheme.largestTextSize] {
        var opened: [String] = []
        var shipped: [String] = []
        let screen = PhoneHomeScreen(
            values: home, actions: PhoneHomeActions(open: { opened.append($0.id) }, ship: { shipped.append($0.id) }))
            .frame(width: 320)
        let (window, view) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: size)
        defer { withExtendedLifetime(window) {} }
        let nodes = a3012Nodes(view)
        func button(_ id: String) -> A3012Node? { nodes.first { $0.id == id } }
        #expect(opened.isEmpty && shipped.isEmpty)
        #expect(nodes.filter { $0.id == "home.row." + review.id }.count == 1)
        #expect(button("home.ship." + review.id) == nil)
        try #require(button("home.row." + review.id)?.press() == true)
        try #require(button("home.row." + create.id)?.press() == true)
        #expect(opened == [review.id, create.id] && shipped.isEmpty)
        try #require(button("home.ship." + create.id)?.press() == true)
        try #require(button("home.ship." + merge.id)?.press() == true)
        #expect(shipped == [create.id, merge.id])
        if let folder = ProcessInfo.processInfo.environment["A3149_SHOTS"], !folder.isEmpty {
            let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let png = try #require(bitmap.representation(using: .png, properties: [:]))
            let file = URL(fileURLWithPath: folder, isDirectory: true).appendingPathComponent(size == .large ? "normal.png" : "large.png")
            try png.write(to: file)
        }
    }
}
#endif
