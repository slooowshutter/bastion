import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor private func a3871EndCard(_ bench: A962bApp) async throws -> TourCardView {
    bench.commands.startTour(handOff: false)
    let tour = try #require(TourPresenter.current?.tour)
    tour.moves = { false }
    tour.skip()
    try await a35Until("the real tour's end card") { tour.at == .layout && tour.status == .done }
    return tour.layer.card
}

@MainActor private func a3871Select(_ bench: A962bApp) async throws {
    try await bench.connect()
    try await bench.addWorkspace(chats: ["c1"])
    bench.app.work.show(workspaceID: "w1", onHost: A962bApp.hostID)
    try await a35Until("the owner's chat") { bench.app.chat.shown?.chatID == "c1" }
}

@MainActor private func a3871Cover(_ bench: A962bApp) throws {
    let dock = bench.dock.dockView
    let group = try #require(dock.model.group(holding: DockChatHost.panelID("c1")))
    dock.register(DockPanel(id: "probe", title: "Probe", isWork: true, view: NSView()))
    dock.change { $0.add("probe", to: group.id) }
    bench.dock.rootView.layoutSubtreeIfNeeded()
    bench.app.host.window?.makeFirstResponder(nil)
    #expect(dock.model.group(holding: "probe")?.active == "probe")
}

extension A962TourTests {
    @Test func a3871_startNamesTheOwnersMacAndFocusesItsComposer() async throws {
        try await withA962bApp { bench in
            try await a3871Select(bench)
            bench.app.hosts[A962bApp.hostID]?.record.name = "Studio Mac"
            try a3871Cover(bench)
            let card = try await a3871EndCard(bench)
            #expect(card.destination == "It starts in fitfight, on Studio Mac.")
            let start = try #require(a962Find(card, TourCardView.startID) as? GSButton)
            // The chat's initial reads run independently. Measure the handoff from the visible end card.
            let before = await bench.sent()
            start.press()
            #expect(TourPresenter.current == nil && bench.hidden == 1)
            bench.dock.rootView.layoutSubtreeIfNeeded()
            let chat = DockChatHost.panelID("c1")
            #expect(bench.dock.dockView.model.group(holding: chat)?.active == chat)
            let composer = try #require(bench.app.chat.slots["c1"]?.pane.composerText)
            #expect(bench.app.host.window?.firstResponder === composer)
            let after = await bench.sent()
            #expect(after == before)
        }
    }

    @Test(arguments: [false, true])
    func a3871_changedHostOrRecreatedWorkspaceReturnsWithoutSwitchingTabs(_ changedHost: Bool) async throws {
        try await withA962bApp { bench in
            try await a3871Select(bench)
            let card = try await a3871EndCard(bench)
            #expect(card.destination == "It starts in fitfight, on This Mac.")
            if changedHost {
                bench.app.hosts[A962bApp.hostID]?.welcomeHostID = "another-host"
            } else {
                var replacement = try #require(bench.app.work.selected?.workspace)
                replacement.createdMs += 1
                await bench.host.sendHost(.workspaceUpserted(replacement))
                try await a35Until("replaced workspace") { bench.app.work.selected?.workspace.createdMs == replacement.createdMs }
            }
            try a3871Cover(bench)
            let before = await bench.sent()
            let start = try #require(a962Find(card, TourCardView.startID) as? GSButton)
            start.press()
            #expect(TourPresenter.current == nil && bench.hidden == 1)
            #expect(bench.dock.dockView.model.group(holding: "probe")?.active == "probe")
            #expect(await bench.sent() == before)
        }
    }

    @Test func a3871_missingMachineUsesSetupAndAnAddressIsNeverTheMacLabel() async throws {
        try await withA962bApp { bench in
            let empty = try await a3871EndCard(bench)
            #expect(empty.destination == nil)
            let start = try #require(a962Find(empty, TourCardView.startID) as? GSButton)
            start.press()
            #expect(bench.app.getStarted.model.progress.current == .machine)
            try await a3871Select(bench)
            bench.app.hosts[A962bApp.hostID]?.record.name = "host.example.invalid"
            let card = try await a3871EndCard(bench)
            #expect(card.destination == "It starts in fitfight.")
        }
    }
}
