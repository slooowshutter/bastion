import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Card A713, second round: with one viewer no banner ever shows. The sizes
// that this Mac sent stay on their way across a stream reset and across a
// reconnect while their commands wait; an engine that started again counts
// as a first watch. And a terminal that ends while yielded loses its banner.

private let a713Start = TerminalSizeRule.Size(cols: 80, rows: 24)

/// One terminal, live, at the size of its view on the host.
@MainActor
private func a713Live() async throws -> (A713Bench, SwiftTermSurface, TerminalSizeRule.Size) {
    let bench = try await A713Bench(terminals: [("t-1", a713Start)])
    try await bench.untilLive(1)
    let fitted = try bench.grid("t-1")
    try await a35Until("the host has the size of the view") { await bench.host.size(of: "t-1") == fitted }
    try await bench.settle()
    return (bench, try #require(bench.app.surface(of: "t-1")), fitted)
}

/// A quick drag: the window grows, then goes back.
@MainActor
private func a713Drag(_ bench: A713Bench) throws -> TerminalSizeRule.Size {
    let before = bench.window.contentRect(forFrameRect: bench.window.frame).size
    bench.resizeWindow(NSSize(width: before.width + 200, height: before.height + 100))
    let larger = try bench.grid("t-1")
    bench.resizeWindow(before)
    return larger
}

/// A quick drag, then a reset of the stream before the sizes come back: the
/// sizes stay on their way, and no banner shows.
@MainActor @Test func a713_dragThenResetShowsNoBanner() async throws {
    let (bench, surface, fitted) = try await a713Live()
    await bench.host.holdResizes()
    let larger = try a713Drag(bench)
    try await a35Until("two sizes on their way") { await bench.host.heldResizeCount == 2 }
    await bench.host.resetStream("t-1")
    try await bench.settle()
    #expect(!surface.isYielded)
    await bench.host.applyOldestResize()
    try await a35Until("the host took the larger size") { await bench.host.size(of: "t-1") == larger }
    try await bench.settle()
    #expect(!surface.isYielded, "the Mac's own size is never another device's")
    await bench.host.applyOldestResize()
    try await a35Until("the host has the size of the view") { await bench.host.size(of: "t-1") == fitted }
    try await bench.settle()
    #expect(!surface.isYielded)
    #expect(try bench.grid("t-1") == fitted)
    await bench.stop()
}

/// A quick drag whose commands still wait, then a reconnect: the connection
/// sends them again, they stay on their way, and no banner shows.
@MainActor @Test func a713_dragThenReconnectShowsNoBanner() async throws {
    let (bench, surface, fitted) = try await a713Live()
    await bench.host.holdAnswers()
    let larger = try a713Drag(bench)
    try await a35Until("two commands wait") { await bench.host.heldAnswerCount == 2 }
    await bench.host.cutNewest()
    try await a35Until("a second connection") { await bench.host.dials == 2 }
    try await bench.untilLive(1)
    try await a35Until("the two commands came again") { await bench.host.heldAnswerCount == 4 }
    #expect(await bench.host.resizes(of: "t-1").suffix(4) == [larger, fitted, larger, fitted])
    #expect(!surface.isYielded)
    await bench.host.releaseOldestAnswer()
    try await a35Until("the host took the larger size") { await bench.host.size(of: "t-1") == larger }
    try await bench.settle()
    #expect(!surface.isYielded, "the Mac's own size is never another device's")
    await bench.host.releaseAnswers()
    try await a35Until("the host has the size of the view") { await bench.host.size(of: "t-1") == fitted }
    try await bench.settle()
    #expect(!surface.isYielded, "the Mac's own sizes never show the banner")
    #expect(try bench.grid("t-1") == fitted)
    await bench.stop()
}

/// The engine starts again at an older size (it did not write the last
/// one): the Mac counts that size as known and sends its own, as before
/// these cards. No banner.
@MainActor @Test func a713_engineBackAtAnOlderSize() async throws {
    let (bench, surface, fitted) = try await a713Live()
    let older = TerminalSizeRule.Size(cols: 100, rows: 30)
    #expect(older != fitted)
    let sent = await bench.host.resizes(of: "t-1").count
    await bench.host.restartEngine(sizes: ["t-1": older])
    try await a35Until("a second connection") { await bench.host.dials == 2 }
    try await bench.untilLive(1)
    try await a35Until("the host has the size of the view again") { await bench.host.size(of: "t-1") == fitted }
    try await bench.settle()
    #expect(await Array(bench.host.resizes(of: "t-1").dropFirst(sent)) == [fitted])
    #expect(!surface.isYielded)
    #expect(try bench.grid("t-1") == fitted)
    await bench.stop()
}

/// A terminal that ends while it keeps a phone's size loses its banner.
@MainActor @Test func a713_endedTerminalLosesTheBanner() async throws {
    let (bench, surface, _) = try await a713Live()
    await bench.host.resizeByOtherDevice("t-1", to: TerminalSizeRule.Size(cols: 40, rows: 12))
    try await a35Until("the view yields") { surface.isYielded }
    await bench.host.endTerminal("t-1")
    try await a35Until("the tab ended") { bench.app.shell.model.tabs.first?.status == .ended }
    #expect(!surface.isYielded)
    await bench.stop()
}
