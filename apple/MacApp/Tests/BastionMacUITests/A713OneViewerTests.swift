import AppKit
import Foundation
import BastionKit
import Testing

@testable import BastionMacUI

// Card A713: with one viewer, the Mac sizes its terminals as it did before
// the size rule (CONTRACTS-7.md 11.1, CONTRACTS.md 12 "the size after a
// reconnect"). The same steps as the tests of the Mac terminal that exist
// (`A09ReconnectSizeTests`, against a real engine), here on a host in memory:
// after each step the host has the size of the view, and the last size that
// the Mac sent is the size of the view.

private let a713Start = TerminalSizeRule.Size(cols: 80, rows: 24)

/// The steps with one viewer: a first watch, a window resize, a reset of the
/// stream, a reconnect (with a resize while the connection was down), a tab
/// switch.
@MainActor @Test func a713_oneViewerSizesAsBefore() async throws {
    let bench = try await A713Bench(terminals: [("t-1", a713Start), ("t-2", a713Start)])
    try await bench.untilLive(2)
    // The window shows the last tab.
    #expect(bench.app.selectedTerminalID == "t-2")
    try await bench.settle()

    // A first watch: the Mac sends the size of the view that shows, and the
    // host takes it.
    let shown = try bench.grid("t-2")
    #expect(shown != a713Start, "the view of the window is not 80x24")
    try await a35Until("the host has the size of the view of t-2") { await bench.host.size(of: "t-2") == shown }
    #expect(await bench.host.resizes(of: "t-2").last == shown)
    // The view of the other tab is not in the window: its frame never
    // changes, and the host still gets its size. (Card A920: in the dock a
    // tab behind has no frame of its own, so its grid may be the host's.)
    let hidden = try bench.grid("t-1")
    try await a35Until("the host has the size of the view of t-1") { await bench.host.size(of: "t-1") == hidden }
    #expect(bench.app.surface(of: "t-1")?.isYielded == false)

    // A window resize: the new size goes out, and only it.
    var sent = await bench.host.resizes(of: "t-2").count
    bench.resizeWindow(NSSize(width: 1000, height: 640))
    let smaller = try bench.grid("t-2")
    #expect(smaller != shown)
    try await a35Until("the host has the new size") { await bench.host.size(of: "t-2") == smaller }
    try await bench.settle()
    #expect(await Array(bench.host.resizes(of: "t-2").dropFirst(sent)) == [smaller])

    // A reset of the stream on the same connection: the view keeps its size,
    // and the host keeps it too. Nothing else is sent.
    sent = await bench.host.resizes(of: "t-2").count
    await bench.host.resetStream("t-2")
    try await bench.settle()
    #expect(try bench.grid("t-2") == smaller)
    #expect(await bench.host.size(of: "t-2") == smaller)
    #expect(await Array(bench.host.resizes(of: "t-2").dropFirst(sent)).allSatisfy { $0 == smaller })

    // A reconnect, and the window changed while the connection was down: the
    // host gets the size of the view at the reconnect.
    await bench.host.holdHello()
    await bench.host.cutNewest()
    try await a35Until("the tab is not live") { bench.app.host.model.tabs.first { $0.id == "t-2" }?.status != .live }
    bench.resizeWindow(NSSize(width: 1100, height: 700))
    let resized = try bench.grid("t-2")
    #expect(resized != smaller)
    try await bench.host.releaseHello()
    try await bench.untilLive(2)
    try await a35Until("the host has the size of the view after the reconnect") { await bench.host.size(of: "t-2") == resized }
    #expect(try bench.grid("t-2") == resized)

    // A plain reconnect: the view keeps its size, the host keeps it too.
    await bench.host.cutNewest()
    try await a35Until("a third connection") { await bench.host.dials == 3 }
    try await bench.untilLive(2)
    try await bench.settle()
    #expect(try bench.grid("t-2") == resized)
    #expect(await bench.host.size(of: "t-2") == resized)
    #expect(await bench.host.resizes(of: "t-2").last == resized)

    // A tab switch: the other view takes the frame of the window, and the
    // host gets its size. Back again: nothing changes, nothing is sent.
    bench.app.select("t-1")
    bench.dock.rootView.layoutSubtreeIfNeeded()
    let other = try bench.grid("t-1")
    try await a35Until("the host has the size of the view of t-1") { await bench.host.size(of: "t-1") == other }
    try await bench.settle()
    sent = await bench.host.resizes(of: "t-1").count + bench.host.resizes(of: "t-2").count
    bench.app.select("t-2")
    bench.dock.rootView.layoutSubtreeIfNeeded()
    try await bench.settle()
    #expect(await bench.host.size(of: "t-2") == (try bench.grid("t-2")))
    #expect(await bench.host.size(of: "t-1") == other)
    #expect(await bench.host.resizes(of: "t-1").count + bench.host.resizes(of: "t-2").count == sent, "a switch back to a view of the same size sends nothing")
    await bench.stop()
}
