import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a4321_voiceOverPicksTalkFromCommandsAndSuggestedOnlyOnce() async throws {
    for suggested in [false, true] {
        try await withFixApp { app, dock in
            let owner = dock.controller
            let model = try #require(owner.dashboard?.model)
            model.registeredApp = { [weak app] in app }
            let bar = owner.palette
            defer {
                bar.close()
                _ = model.takeOverviewTalk()
            }
            owner.home.show(page: .overview)
            owner.root.layoutSubtreeIfNeeded()
            try await a35Until("the in-memory Mac") { app.hosts["rec-box"]?.state.epoch != nil }
            try #require(owner.window?.isVisible == false && owner.window?.attachedSheet == nil)
            if suggested {
                owner.feed.attach(app)
                model.clock = { a959Now }
                var space = a959Workspace(BastionID.make(), "Alpine")
                space.projectID = BastionID.make()
                var state = WorkState()
                state.projects = [.with {
                    $0.projectID = space.projectID
                    $0.createdMs = 1
                    $0.name = "Mountain"
                    $0.kind = .git
                    $0.icon.lookedMs = a959NowMs
                }]
                state.workspaces = [space]
                state.chats = [a959Chat(BastionID.make(), space.workspaceID, state: .idle, minutesAgo: 1)]
                app.hosts["rec-box"]?.work = state
                app.hosts["rec-box"]?.clockOffset = 0
            }
            bar.open(suggested ? ">suggested and recent" : ">Talk", animated: false)
            if suggested {
                try #require(bar.items.first?.key == "palette.suggested")
                bar.runSelected()
                let other = try #require(bar.items.firstIndex { $0.group == "Recent" })
                bar.move(other - bar.selected)
            }
            let index = try #require(bar.items.firstIndex { $0.key == "overview.talk" })
            if suggested { try #require(bar.selected != index) }
            let rows = try #require(bar.card?.list.accessibilityRows() as? [NSAccessibilityElement])
            let row = try #require(rows.first { $0.accessibilityIndex() == index })
            let pressed = row.accessibilityPerformPress()
            let requested = model.takeOverviewTalk()
            #expect(pressed && requested && !bar.isOpen && model.page == .talks)
            #expect(!row.accessibilityPerformPress() && !model.takeOverviewTalk())
            #expect(!model.talkRoom.ready && model.talkRoom.session.phase == .idle)
            #expect(owner.window?.isVisible == false && owner.window?.attachedSheet == nil)
        }
    }
}

@MainActor @Test func a4321_voiceOverRevalidatesTypedLocalLinksAcrossQueriesAndOwners() throws {
    let scene = try A905Scene(theme: "graphite")
    let owner = scene.controller
    let bar = owner.palette
    defer {
        owner.palette = bar
        bar.close()
        scene.finish()
    }
    let input = "> /?show=chat:command-center"
    let button = owner.root.commandCenter
    bar.open(input, animated: false)
    let old = try #require(bar.card?.list.accessibilitySelectedRows()?.first as? NSAccessibilityElement)
    bar.setText("> /?show=chat:missing")
    bar.setText(input)
    #expect(!old.accessibilityPerformPress() && bar.isOpen && button.linkHighlight == nil)
    let next = try #require(bar.card?.list.accessibilitySelectedRows()?.first as? NSAccessibilityElement)
    owner.palette = PaletteController(owner: owner, style: bar.style, defaults: nil)
    #expect(!next.accessibilityPerformPress() && bar.isOpen && button.linkHighlight == nil)
    owner.palette = bar
    #expect(next.accessibilityPerformPress() && !bar.isOpen && button.linkHighlight != nil)
    #expect(!next.accessibilityPerformPress() && !scene.window.isVisible)
}
