import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Card A713: `AppModel` feeds `TerminalSizeRule` and obeys it, with the
// surface of card A714 (CONTRACTS-7.md 11.4 and its four changes). A host in
// memory plays the engine and a phone that sizes the terminal.

private let a713Start = TerminalSizeRule.Size(cols: 80, rows: 24)
private let a713Phone = TerminalSizeRule.Size(cols: 40, rows: 12)

/// The SwiftTerm view under a surface: the view of the keyboard.
@MainActor
private func terminalView(_ surface: SwiftTermSurface) throws -> NSView {
    try #require(surface.subviews.first { !($0 is TerminalYieldBanner) })
}

@MainActor
private func banner(_ surface: SwiftTermSurface) throws -> TerminalYieldBanner {
    try #require(surface.subviews.compactMap { $0 as? TerminalYieldBanner }.first)
}

/// A key typed into the terminal of `surface`, through the surface's key monitor.
@MainActor
private func type(into surface: SwiftTermSurface, in window: NSWindow) throws {
    window.makeFirstResponder(try terminalView(surface))
    let event = try #require(
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0))
    #expect(surface.handleKeyDown(event) == false)
}

@MainActor
private func click(_ view: NSView, in window: NSWindow) throws {
    let point = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
    let event = try #require(
        NSEvent.mouseEvent(
            with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 1))
    view.mouseDown(with: event)
}

/// One terminal, live, at the size of its view on the host.
@MainActor
private func liveBench() async throws -> (A713Bench, SwiftTermSurface, TerminalSizeRule.Size) {
    let bench = try await A713Bench(terminals: [("t-1", a713Start)])
    try await bench.untilLive(1)
    let fitted = try bench.grid("t-1")
    try await a35Until("the host has the size of the view") { await bench.host.size(of: "t-1") == fitted }
    try await bench.settle()
    return (bench, try #require(bench.app.surface(of: "t-1")), fitted)
}

/// A phone sizes the terminal: the view yields.
@MainActor
private func phoneSizes(_ bench: A713Bench, _ surface: SwiftTermSurface) async throws {
    await bench.host.resizeByOtherDevice("t-1", to: a713Phone)
    try await a35Until("the view yields to the phone") { surface.isYielded }
    try await bench.settle()
}

/// 15.1: an upsert from another device, then a reconnect: no
/// `resize_terminal`; then a key: one.
@MainActor @Test func a713_yieldedViewKeepsTheHostSize() async throws {
    let (bench, surface, fitted) = try await liveBench()
    let sent = await bench.host.resizes(of: "t-1").count
    try await phoneSizes(bench, surface)
    #expect(try bench.grid("t-1") == a713Phone)

    await bench.host.cutNewest()
    try await a35Until("a second connection") { await bench.host.dials == 2 }
    try await bench.untilLive(1)
    try await bench.settle()
    #expect(await bench.host.resizes(of: "t-1").count == sent, "a reconnect sends no size while the view yields")
    #expect(surface.isYielded)
    #expect(try bench.grid("t-1") == a713Phone)
    #expect(await bench.host.size(of: "t-1") == a713Phone)

    try type(into: surface, in: bench.window)
    try await a35Until("the host has the Mac's size again") { await bench.host.size(of: "t-1") == fitted }
    try await bench.settle()
    #expect(await Array(bench.host.resizes(of: "t-1").dropFirst(sent)) == [fitted])
    #expect(!surface.isYielded)
    #expect(try bench.grid("t-1") == fitted)
    // The next key changes nothing.
    try type(into: surface, in: bench.window)
    try await bench.settle()
    #expect(await bench.host.resizes(of: "t-1").count == sent + 1)
    await bench.stop()
}

/// How the owner takes the size back: a click into the terminal, a key, a
/// click on the banner.
enum A713OwnerAct: CaseIterable, Sendable {
    case click, key, banner
}

/// A size that the Mac did not send: the view takes it, shows the banner,
/// and sends nothing (no loop of sizes). The owner's act sends the Mac's size
/// once, ends the yield, and the view takes its own grid again (11.4, the
/// fourth change).
@MainActor @Test(arguments: A713OwnerAct.allCases) func a713_ownerActEndsTheYield(_ act: A713OwnerAct) async throws {
    let (bench, surface, fitted) = try await liveBench()
    let sent = await bench.host.resizes(of: "t-1").count
    try await phoneSizes(bench, surface)
    #expect(try bench.grid("t-1") == a713Phone, "the view keeps the host's size")
    #expect(try !banner(surface).isHidden)
    #expect(await bench.host.resizes(of: "t-1").count == sent, "a size of the host is never answered by itself")

    switch act {
    case .click: try click(try terminalView(surface), in: bench.window)
    case .key: try type(into: surface, in: bench.window)
    case .banner: try click(try banner(surface), in: bench.window)
    }
    try await a35Until("the host has the Mac's size again") { await bench.host.size(of: "t-1") == fitted }
    try await bench.settle()
    #expect(await Array(bench.host.resizes(of: "t-1").dropFirst(sent)) == [fitted], "one size, once")
    #expect(!surface.isYielded)
    #expect(try banner(surface).isHidden)
    #expect(try bench.grid("t-1") == fitted, "the view has the grid of its frame again")
    await bench.stop()
}

/// The first change of 11.4: a size is compared with the size that the host
/// will have once the sizes on their way are applied. The window grows, then
/// goes back to the size that the host still has: that size is sent too, and
/// the terminal ends at the size of the view.
@MainActor @Test func a713_sizesOnTheirWayCount() async throws {
    let (bench, surface, fitted) = try await liveBench()
    let sent = await bench.host.resizes(of: "t-1").count
    await bench.host.holdResizes()
    let before = bench.window.contentRect(forFrameRect: bench.window.frame).size
    bench.resizeWindow(NSSize(width: before.width + 200, height: before.height + 100))
    let larger = try bench.grid("t-1")
    #expect(larger != fitted)
    bench.resizeWindow(before)
    #expect(try bench.grid("t-1") == fitted)
    try await a35Until("two sizes on their way") { await bench.host.heldResizeCount == 2 }
    #expect(await Array(bench.host.resizes(of: "t-1").dropFirst(sent)) == [larger, fitted])
    await bench.host.applyOldestResize()
    await bench.host.applyOldestResize()
    try await a35Until("the host has the size of the view") { await bench.host.size(of: "t-1") == fitted }
    try await bench.settle()
    #expect(!surface.isYielded, "the Mac's own sizes coming back never yield")
    #expect(try bench.grid("t-1") == fitted)
    await bench.stop()
}

/// The second change of 11.4: a size of the Mac that comes back after the
/// size of a phone, while the view still yields, is the size of the
/// terminal: the view takes it. The last one ends the yield.
@MainActor @Test func a713_ownSizeWhileYieldedIsTaken() async throws {
    let (bench, surface, _) = try await liveBench()
    await bench.host.holdResizes()
    let before = bench.window.contentRect(forFrameRect: bench.window.frame).size
    bench.resizeWindow(NSSize(width: before.width + 200, height: before.height + 100))
    let first = try bench.grid("t-1")
    bench.resizeWindow(NSSize(width: before.width + 300, height: before.height + 160))
    let second = try bench.grid("t-1")
    try await a35Until("two sizes on their way") { await bench.host.heldResizeCount == 2 }
    // The phone's size reaches the host before the Mac's two.
    try await phoneSizes(bench, surface)
    #expect(try bench.grid("t-1") == a713Phone)
    await bench.host.applyOldestResize()
    try await a35Until("the view takes the first size of the Mac") { (try? bench.grid("t-1")) == first }
    #expect(surface.isYielded, "the view still yields: its frame fits another size")
    await bench.host.applyOldestResize()
    try await a35Until("the yield ends") { !surface.isYielded }
    try await bench.settle()
    #expect(try bench.grid("t-1") == second)
    #expect(await bench.host.size(of: "t-1") == second)
    await bench.stop()
}

/// The third change of 11.4: a grid smaller than the smallest terminal
/// counts as the smallest size, and the host gets that size. SwiftTerm does
/// not report a frame of a few points in a window that is never shown, so
/// the test gives the model the report that the surface makes for such a
/// frame: a grid of 1 by 1.
@MainActor @Test func a713_tinyFrameSendsTheSmallestSize() async throws {
    let (bench, surface, _) = try await liveBench()
    let sent = await bench.host.resizes(of: "t-1").count
    let report = try #require(surface.onResize)
    report(1, 1)
    let smallest = TerminalSizeRule.Size(cols: Limits.minTerminalSize, rows: Limits.minTerminalSize)
    try await a35Until("the host has the smallest size") { await bench.host.size(of: "t-1") == smallest }
    try await bench.settle()
    #expect(await Array(bench.host.resizes(of: "t-1").dropFirst(sent)) == [smallest])
    #expect(!surface.isYielded, "its own size coming back does not yield")
    await bench.stop()
}
