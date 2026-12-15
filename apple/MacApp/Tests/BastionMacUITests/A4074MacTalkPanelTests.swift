import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a4074_historyAndAnUnshownPanelNeverStartCapture() async throws {
    try await withFixApp { app, dock in
        let board = try #require(dock.controller.dashboard)
        let model = board.model
        model.registeredApp = { [weak app] in app }
        dock.controller.home.show(page: .talks)
        board.view.frame = NSRect(x: 0, y: 0, width: 1100, height: 780)
        board.view.layoutSubtreeIfNeeded()
        let room = model.talkRoom
        #expect(room.session.phase == .idle)
        #expect(!room.ready && room.choices.isEmpty)
        let view = NSHostingView(rootView: MacTalkPanel(model: model, room: room))
        view.frame = NSRect(origin: .zero, size: view.fittingSize)
        view.layoutSubtreeIfNeeded()
        room.show(model)
        try await a35Until("the live Mac in the Talk sheet") { room.ready && room.selected == "rec-box" }
        let first = room.session
        #expect(room.choices.map(\.name) == ["Box"])
        room.start(first, held: false)
        room.start(first, held: true)
        #expect(first.phase == .idle && !first.holding && first.lines.isEmpty)
        let original = try #require(app.hosts["rec-box"])
        app.hosts["rec-box"]?.connectionState = .disconnected
        room.refresh()
        #expect(!room.ready && room.session !== first)
        app.hosts["rec-box"] = original
        room.refresh()
        #expect(room.ready && room.session !== first)
        room.start(first, held: true)
        #expect(room.session.phase == .idle && first.phase == .idle)
        model.noteNeedsYouWindow(visible: false)
        room.refresh()
        #expect(!room.ready)
        model.noteNeedsYouWindow(visible: true)
        room.refresh()
        #expect(room.ready)
        model.page = .overview
        room.refresh()
        #expect(!room.ready && room.choices.isEmpty && room.session.phase == .idle)
        room.close()
    }
}
