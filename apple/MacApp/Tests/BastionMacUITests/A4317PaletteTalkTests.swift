import AppKit
import Testing
@testable import BastionMacUI

@MainActor private func a4317Board(_ test: @MainActor (DockWindowController, DashboardModel) throws -> Void) async throws {
    try await withFixApp { app, dock in
        let owner = dock.controller
        let board = try #require(owner.dashboard)
        let model = board.model
        model.registeredApp = { [weak app] in app }
        defer {
            owner.palette.close()
            _ = model.takeOverviewTalk()
        }
        owner.home.show(page: .overview)
        owner.root.layoutSubtreeIfNeeded()
        try await a35Until("the in-memory Mac") { app.hosts["rec-box"]?.state.epoch != nil }
        try #require(owner.window?.isVisible == false && owner.window?.attachedSheet == nil)
        try test(owner, model)
        #expect(!model.talkRoom.ready && model.talkRoom.session.phase == .idle)
        #expect(owner.window?.isVisible == false && owner.window?.attachedSheet == nil)
    }
}

@MainActor @Test func a4317_explicitPickHandsOffOnceFromEitherPalettePath() async throws {
    for suggested in [false, true] {
        try await a4317Board { owner, model in
            let bar = owner.palette
            bar.open(suggested ? ">suggested and recent" : ">Talk", animated: false)
            if suggested {
                try #require(bar.items.first?.key == "palette.suggested")
                bar.runSelected()
                try #require(!bar.step.isRoot)
            }
            let index = try #require(bar.items.firstIndex { $0.key == "overview.talk" })
            if suggested { #expect(bar.items[index].group == "Suggested") }
            bar.move(index - bar.selected)
            let item = bar.items[index]
            #expect(model.page == .overview && !model.talkRoom.ready)
            bar.runSelected()
            // Consume synchronously before the view could present a native sheet.
            let requested = model.takeOverviewTalk()
            #expect(requested && !bar.isOpen && model.page == .talks)
            item.run()
            #expect(!model.takeOverviewTalk())
        }
    }
}

@MainActor @Test func a4317_anOldOfferCannotCrossAnOverviewVisitOrAnAppReplacement() async throws {
    try await a4317Board { owner, model in
        let bar = owner.palette
        bar.open(">Talk", animated: false)
        let index = try #require(bar.items.firstIndex { $0.key == "overview.talk" })
        bar.move(index - bar.selected)
        let old = bar.items[index]
        model.page = .usage
        model.page = .overview
        old.run()
        #expect(!model.takeOverviewTalk() && model.page == .overview && bar.isOpen)
        bar.close()
        bar.open(">Talk", animated: false)
        let next = try #require(bar.items.firstIndex { $0.key == "overview.talk" })
        bar.move(next - bar.selected)
        let action = bar.items[next]
        let registered = model.registeredApp
        defer { model.registeredApp = registered }
        model.registeredApp = { nil }
        action.run()
        #expect(!model.takeOverviewTalk() && model.page == .overview && bar.isOpen)
    }
}
