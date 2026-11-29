import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

// Tests of card A955d, A955c's follow-ups from train 8's review: the Needs you
// page counts what waits as the page list does and names the failed apart; the
// command bar's rows of an opening are known by its card itself; a Dashboard
// closed anywhere stays closed in every workspace until opened again; a card
// keeps its state's word while the name and the word fit. On the fixture's
// window, never on the screen.

/// The fixture's dock window with its Dashboard on `page`, at `size`, never shown.
@MainActor
private func a955dFixture(_ page: String, size: NSSize = NSSize(width: 1512, height: 945)) throws -> (dock: DockWindowController, model: DashboardModel) {
    let suite = "bastion.test.a955d.\(UUID().uuidString)"
    let style = StyleModel(defaults: try #require(UserDefaults(suiteName: suite)))
    UserDefaults.standard.removePersistentDomain(forName: suite)
    style.select("graphite")
    let dock = try Fixture.dockWindow(style: style)
    dock.window?.setContentSize(size)
    dock.showDashboardSample(page)
    dock.window?.contentView?.layoutSubtreeIfNeeded()
    return (dock, try #require(dock.dashboard?.model))
}

/// How wide the state's red is in a card's head drawn `width` points wide, in pixels: a word ("⚠ Failed") spans
/// tens of points, a dot seven.
@MainActor
private func a955dRedSpan(_ agent: DashboardAgent, width: CGFloat, name: String) throws -> Int {
    let look = DashboardLook(StyleTokens.of("graphite"))
    let view = NSHostingView(rootView: DashboardAgentBody(agent: agent, look: look).frame(width: width).background(look.card))
    view.frame = NSRect(x: 0, y: 0, width: width, height: 80)
    view.layoutSubtreeIfNeeded()
    let png = try Snapshotter.png(of: view, size: view.frame.size)
    try FileManager.default.createDirectory(at: URL(fileURLWithPath: "/tmp/a955d-shots"), withIntermediateDirectories: true)
    try png.write(to: URL(fileURLWithPath: "/tmp/a955d-shots/\(name).png"))
    let bitmap = try #require(NSBitmapImageRep(data: png))
    let red = DashboardLook.red
    var xs: [Int] = []
    for y in 0..<bitmap.pixelsHigh {
        for x in 0..<bitmap.pixelsWide {
            guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
            let r = Int(color.redComponent * 255), g = Int(color.greenComponent * 255), b = Int(color.blueComponent * 255)
            if abs(r - Int(red.red)) < 24, abs(g - Int(red.green)) < 24, abs(b - Int(red.blue)) < 24 { xs.append(x) }
        }
    }
    guard let low = xs.min(), let high = xs.max() else { return 0 }
    return high - low
}

@MainActor @Test func a955d_theNeedsYouPageCountsWhatWaitsAndNamesTheFailedApart() throws {
    let (dock, model) = try a955dFixture("needs-you")
    // The fixture: one agent waits (Tie-break rule), one failed (Scaleway).
    let items = model.needsYouItems
    let waiting = items.filter(\.waits).count
    let failed = items.count - waiting
    #expect(waiting == 1 && failed == 1)
    // The page list's word and the page's head count the same: what waits.
    #expect(model.waitingCount == waiting)
    #expect(NeedsYouWords.head(waiting: waiting, failed: failed) == ("One agent needs you.", "One agent failed."))
    #expect(NeedsYouWords.head(waiting: 2, failed: 0) == ("Two agents need you.", "Nothing else waits."))
    #expect(NeedsYouWords.head(waiting: 0, failed: 3) == ("No agent needs you.", "Three agents failed."))
    #expect(NeedsYouWords.head(waiting: 0, failed: 0) == ("Nothing waits on you.", "What comes up shows here."))
    let png = try Snapshotter.png(of: try #require(dock.window?.contentView), size: NSSize(width: 1512, height: 945))
    try FileManager.default.createDirectory(at: URL(fileURLWithPath: "/tmp/a955d-shots"), withIntermediateDirectories: true)
    try png.write(to: URL(fileURLWithPath: "/tmp/a955d-shots/needs-you.png"))
}

@MainActor @Test func a955d_theBarsRowsAreKnownByTheirCardItselfAndGoWithIt() throws {
    let scene = try A905Scene(theme: "graphite")
    defer {
        if scene.controller.palette.isOpen { scene.controller.palette.close() }
        scene.finish()
    }
    let palette = scene.controller.palette
    palette.open(">", animated: false)
    let first = try #require(palette.card)
    #expect(PaletteController.openedRows.contains { $0.controller === palette && $0.card === first })
    palette.close()
    // A new opening has a new card: its rows are made again, and the entry of the old card is gone.
    palette.open(">", animated: false)
    let second = try #require(palette.card)
    #expect(second !== first)
    let mine = PaletteController.openedRows.filter { $0.controller === palette }
    #expect(mine.count == 1 && mine.first?.card === second)
    #expect(!PaletteController.openedRows.contains { $0.card == nil })
    palette.close()
}

@MainActor @Test func a955d_aDashboardClosedAnywhereStaysClosedUntilOpenedAgain() throws {
    let (dock, model) = try a955dFixture("overview")
    let dashboard = try #require(dock.dashboard)
    let tab = DashboardController.panelID
    let open = dock.dock.model
    #expect(open.panels.contains(tab) && !dashboard.isClosed)
    // The person closes the tab.
    dock.dock.change { $0.close(tab) }
    dock.window?.contentView?.layoutSubtreeIfNeeded()
    #expect(!dashboard.isOpen && dashboard.isClosed)
    // Another workspace's saved layout still holds it (it followed there while open): it does not come back.
    dashboard.keep(for: open)
    dock.dock.use(open)
    #expect(!dock.dock.model.panels.contains(tab), "closed everywhere")
    // Opened again: it is there, and a saved layout that holds it shows it again.
    dock.openDashboard(page: .overview)
    #expect(dashboard.isOpen && !dashboard.isClosed)
    _ = model
}

@MainActor @Test func a955d_aCardKeepsItsStatesWordUnlessItIsTrulyNarrow() throws {
    let failed = DashboardAgent(
        id: "c-fail", hostID: "home", workspaceID: "w", name: "Scaleway auto scaling database", model: "Opus 5.5", task: "bern/scaleway-autoscale",
        status: .failed)
    // A card of the Overview's two columns at 1512 (312 points inside): the word, the long name truncating for it.
    #expect(try a955dRedSpan(failed, width: 312, name: "card-312") > 60, "the word")
    // Truly narrow: a dot, which says the word as its tooltip and its label.
    let span = try a955dRedSpan(failed, width: 190, name: "card-190")
    #expect(span > 0 && span < 24, "a dot: \(span)")
    // The fixture's Overview at 1512, for the eye.
    let (wide, _) = try a955dFixture("overview")
    let png = try Snapshotter.png(of: try #require(wide.window?.contentView), size: NSSize(width: 1512, height: 945))
    try png.write(to: URL(fileURLWithPath: "/tmp/a955d-shots/overview-1512.png"))
}
