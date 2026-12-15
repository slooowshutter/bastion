import AppKit
import BastionKit
import Combine
import Testing
@testable import BastionMacUI

@MainActor private final class A3721Overlay: NSView {
    var hits = 0

    override func hitTest(_ point: NSPoint) -> NSView? {
        hits += 1
        return super.hitTest(point)
    }
}

@MainActor @Test func a3721_detailUsesTheWatcherButActionsCheckTheCoverImmediately() async throws {
    let box = A959States()
    let (dock, dashboard) = try a959Window(box)
    let model = dashboard.model
    let link = AgentsLink.of(model)
    let wire = A923Host()
    let connection = try await a923Connect(wire)
    do {
        dock.chat.connection = { _ in connection }
        model.page = .agents
        model.refresh()
        link.pin("c-ask")
        try await a923Until("active uncovered agent") {
            dock.root.layoutSubtreeIfNeeded()
            guard let agent = AgentsData.agent("c-ask", in: model.state),
                  let target = AgentsAccessTarget(agent, in: model, link: link) else { return false }
            return target.current(in: model, link: link) === connection &&
                target.displayedConnection(in: model, link: link) === connection
        }
        let agent = try #require(AgentsData.agent("c-ask", in: model.state))
        let target = try #require(AgentsAccessTarget(agent, in: model, link: link))
        let cover = try #require(link.accessCover)

        let overlay = A3721Overlay(frame: .zero)
        dock.root.addSubview(overlay)
        overlay.frame = dock.root.bounds
        overlay.hits = 0
        #expect(target.displayedConnection(in: model, link: link) === connection)
        #expect(overlay.hits == 0)
        #expect(target.current(in: model, link: link) == nil)
        #expect(overlay.hits > 0)

        // The watcher sees the overlay after layout. A redraw must not hit test again.
        cover.look()
        let hits = overlay.hits
        #expect(cover.covered && target.displayedConnection(in: model, link: link) == nil)
        #expect(overlay.hits == hits)
        overlay.removeFromSuperview()
        cover.look()
        #expect(target.current(in: model, link: link) === connection)
        #expect(target.displayedConnection(in: model, link: link) === connection)

        box.states["c-ask"]?.chat.nativeSessionID = "replacement"
        #expect(target.current(in: model, link: link) == nil)
        #expect(target.displayedConnection(in: model, link: link) == nil)
        #expect(await wire.commands.isEmpty)
    } catch {
        await connection.stop()
        throw error
    }
    await connection.stop()
}

@MainActor @Test func a3721_aRetainedWatcherCannotPublishOverItsReplacement() async throws {
    let (dock, dashboard) = try a959Window(A959States())
    let link = AgentsLink.of(dashboard.model)
    dashboard.model.page = .agents
    try await a923Until("the Agents watcher") {
        dock.root.layoutSubtreeIfNeeded()
        return link.accessCover != nil && link.arming.onScreen
    }
    let previous = try #require(link.accessCover)
    let overlay = NSView(frame: dock.root.bounds)
    dock.root.addSubview(overlay)
    defer { overlay.removeFromSuperview() }
    var changes = 0
    let observer = link.objectWillChange.sink { changes += 1 }
    defer { observer.cancel() }
    previous.look()
    try #require(previous.covered && changes > 0)

    let replacement = PageCover()
    link.accessCover = replacement
    changes = 0
    previous.restart()
    #expect(changes == 0 && link.accessCover === replacement && !replacement.covered)
}
