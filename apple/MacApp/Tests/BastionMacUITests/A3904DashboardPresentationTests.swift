import AppKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a3904_paletteMovesOnlyTheCurrentDashboardAndRetiresEarlierPageKeys() throws {
    let (window, board) = try a959Window(A959States())
    defer { board.returnToDock(); window.dock.window?.close() }
    let controller = window.dock.controller
    let model = board.model
    model.layout = { .classic }
    board.open(page: .overview)
    board.view.window?.makeFirstResponder(nil)
    let command = try #require(controller.palette.commands().first { $0.id == "window.dashboard" })
    let menu = DashboardMenu.makeWindowItem()
    #expect(menu.title == command.title)
    #expect(menu.keyEquivalent.isEmpty && menu.target != nil)
    let page = DashboardPageKeys(model)
    let choices = model.filterKeys
    let visit = board.placement
    command.run()
    let moved = try #require(board.presentationWindow)
    #expect(board.isDetached && moved !== controller.window && !moved.isVisible)
    #expect(board.placement != visit)
    #expect(model.page == .overview)
    let detached = DashboardPageKeys(model)
    page.press(.page(.machines))
    #expect(model.page == .overview)
    #expect(choices.move(from: .all, key: .end, modifiers: [], rtl: false) == nil)
    #expect(model.filterKeys.move(from: .all, key: .end, modifiers: [], rtl: false) == nil)
    command.run()
    #expect(board.presentationWindow === moved)
    board.returnToDock()
    #expect(board.presentationWindow === controller.window)
    detached.press(.page(.machines))
    page.press(.page(.ideas))
    #expect(model.page == .overview)
    #expect(choices.move(from: .all, key: .end, modifiers: [], rtl: false) == nil)
    board.view.window?.makeFirstResponder(nil)
    #expect(model.filterKeys.move(from: .all, key: .end, modifiers: [], rtl: false) == .failed)
}
