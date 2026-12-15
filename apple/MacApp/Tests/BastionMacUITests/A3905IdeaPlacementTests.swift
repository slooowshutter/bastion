import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a3905_returningFromAnotherWindowDoesNotSubmitAnOldInlineIdea() throws {
    let (window, board) = try a959Window(A959States())
    defer { board.returnToDock(); window.dock.window?.close() }
    let model = board.model
    let source = A1802Hosts()
    DashboardCommands.register(source.commands, for: model)
    board.open(page: .ideas)
    window.root.layoutSubtreeIfNeeded()
    let ideas = DashboardIdeas.of(model)
    let draft = ideas.quickIdea
    draft.edit("Keep the draft")
    draft.choose(try #require(ideas.newIdeaHosts.first))
    let previous = DashboardQuickIdea(ideas: ideas, draft: draft, visit: model.forward, placement: ideas.placement, look: model.look)
    board.openWindow()
    try #require(board.isDetached)
    board.returnToDock()
    try #require(previous.placement != ideas.placement)
    previous.save()
    #expect(ideas.quickIdea === draft && !draft.sending && draft.text == "Keep the draft")
    let saves = source.commands { if case .saveIdea(let request) = $0 { request } else { nil } }
    #expect(saves.isEmpty)
}
