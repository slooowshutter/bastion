import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Extra tests of card A25b: the small rules that the acceptance tests do
// not reach. The rules are in the doc comments of `Review/PeekView.swift`.

@MainActor
private func peekBench(_ model: PeekModel, size: NSSize = NSSize(width: 900, height: 600)) -> (view: PeekView, seen: Seen<PeekAction>) {
    let view = PeekView(model: model)
    let seen = Seen<PeekAction>()
    view.onAction = { seen.actions.append($0) }
    _ = host(view, size: size)
    return (view, seen)
}

@MainActor @Test func a25b_aClickInsideThePanelSendsNoClose() throws {
    var model = PeekModel()
    model.path = "web/a.ts"
    model.openPaths = ["web/a.ts"]
    let (view, seen) = peekBench(model)

    let panel = try #require(find(view, PeekID.panel))
    let openFull = topFrame(try #require(find(view, PeekID.openFull)), in: view)
    // The gap of the head, between the path and "Open full": not on a button.
    let point = NSPoint(x: openFull.minX - Theme.Review.peekHeadGap / 2, y: openFull.midY)
    let hit = try #require(view.hitTest(point))
    #expect(hit === panel || hit.isDescendant(of: panel))

    let event = try #require(
        NSEvent.mouseEvent(
            with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0,
            clickCount: 1, pressure: 1))
    hit.mouseDown(with: event)
    #expect(seen.actions.isEmpty)
}

@MainActor @Test func a25b_theTabCloseSendsOnlyCloseTab() throws {
    var model = PeekModel()
    model.path = "a.ts"
    model.openPaths = ["a.ts", "b.ts"]
    let (view, seen) = peekBench(model)

    #expect(press(view, PeekID.tabClose("a.ts")))
    #expect(seen.actions == [.closeTab("a.ts")])
}

@MainActor @Test func a25b_aPathWithNoFolderShowsOnlyItsName() throws {
    var model = PeekModel()
    model.path = "LICENSE"
    model.openPaths = ["LICENSE"]
    let (view, _) = peekBench(model)

    let path = try #require(find(view, PeekID.path) as? NSTextField)
    #expect(path.stringValue == "LICENSE")
    let colors = path.attributedStringValue
    #expect(colors.string == "LICENSE")
    #expect(close(colors.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, Theme.Color.text, tolerance: 1))
    #expect(close(colors.attribute(.foregroundColor, at: 6, effectiveRange: nil) as? NSColor, Theme.Color.text, tolerance: 1))
}

@MainActor @Test func a25b_anInvalidHostColorGivesAMuteDot() throws {
    var model = PeekModel()
    model.path = "a.ts"
    model.openPaths = ["a.ts"]
    model.hostName = "Home Mac"
    model.hostColorHex = "not-a-color"
    let (view, _) = peekBench(model)

    let panel = try #require(find(view, PeekID.panel))
    let dot = Theme.Review.peekFootDot
    let dotView = try #require(
        panel.subviews.first { abs($0.frame.width - dot) < 0.5 && abs($0.frame.height - dot) < 0.5 })
    let color = dotView.layer?.backgroundColor.flatMap { NSColor(cgColor: $0) }
    #expect(close(color, Theme.Color.mute, tolerance: 1))
}
