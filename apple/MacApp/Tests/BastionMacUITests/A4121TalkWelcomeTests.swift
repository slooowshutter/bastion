import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a4121_verifiedMacStaysSelectedWhileTheFirstSnapshotArrives() async throws {
    try await withFixApp { app, dock in
        let record = try #require(app.hosts["rec-box"]?.record)
        let wire = WaitingForSnapshotHost()
        app.dialer = { _ in wire }
        try await app.addHost(record)
        try await a35Until("a verified welcome without a snapshot") {
            guard await wire.waiting else { return false }
            return LiveMachineTarget.resolve(record.id, in: app) != nil
        }
        let board = try #require(dock.controller.dashboard)
        let model = board.model
        model.registeredApp = { [weak app] in app }
        dock.controller.home.show(page: .overview)
        board.view.layoutSubtreeIfNeeded()
        let destination = try #require(model.talkDestination)
        try #require(destination.target != nil && destination.epoch == nil)
        model.openOverviewTalk(destination, visit: model.overviewVisit)
        try #require(model.takeOverviewTalk())
        let room = model.talkRoom
        room.show(model)
        defer { room.close() }
        #expect(room.ready && room.selected == record.id)
        #expect(!room.hasSnapshot)
        let session = room.session
        room.start(session, held: true)
        #expect(!session.holding && session.phase == .idle)
        try await wire.deliverSnapshot()
        try await a35Until("the first epoch") { app.hosts[record.id]?.state.epoch != nil }
        #expect(room.ready && room.selected == record.id && room.session === session)
        #expect(room.hasSnapshot)
        #expect(session.phase == .idle && !model.takeOverviewTalk())
        app.hosts[record.id]?.toolSnapshotGeneration = nil
        room.refresh()
        #expect(!room.hasSnapshot && room.session !== session)
        room.start(session, held: false)
        #expect(session.phase == .idle && room.session.phase == .idle)
        #expect(await !wire.requestedAudio)
    }
}
