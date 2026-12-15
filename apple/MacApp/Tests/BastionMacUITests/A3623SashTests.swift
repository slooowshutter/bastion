import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor private func a3623Enter(_ scene: A905Scene, sash: DockSash, exit: Bool = false) throws {
    let spot = exit ? NSPoint.zero : NSPoint(x: sash.rect.midX, y: sash.rect.midY)
    let event = try #require(NSEvent.enterExitEvent(
        with: exit ? .mouseExited : .mouseEntered, location: scene.dock.convert(spot, to: nil), modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: scene.window.windowNumber,
        context: nil, eventNumber: 0, trackingNumber: 0, userData: nil))
    if exit { scene.dock.mouseExited(with: event) } else { scene.dock.mouseEntered(with: event) }
}

@MainActor private func a3623Visible(_ scene: A905Scene, _ sash: DockSash) throws -> Bool {
    let point = NSPoint(x: floor(sash.rect.midX - DockMetrics.line / 2) + DockMetrics.line / 2,
                        y: floor(sash.rect.midY - DockMetrics.line / 2) + DockMetrics.line / 2)
    let png = try Snapshotter.png(of: scene.root, size: scene.root.bounds.size, scale: 1)
    let color = Snapshotter.color(in: png, at: scene.root.convert(point, from: scene.dock), scale: 1)
    return close(color, scene.dock.tokens.faint.color())
}

@MainActor @Test func a3623_hoverRevealsTheHandleWithoutChangingTheLayoutAndExitCancelsIt() async throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let dock = scene.dock
    let original = dock.model
    let sash = try #require(dock.placement.sashes.first)
    #expect(dock.trackingAreas.contains { $0.rect.contains(NSPoint(x: sash.rect.midX, y: sash.rect.midY)) })
    #expect(try !a3623Visible(scene, sash))
    try a3623Enter(scene, sash: sash)
    if Motion.moves { #expect(try !a3623Visible(scene, sash)) }
    try a3623Enter(scene, sash: sash, exit: true)
    try await Task.sleep(for: .seconds(2 * DockMetrics.revealDuration))
    #expect(try !a3623Visible(scene, sash))
    try a3623Enter(scene, sash: sash)
    try await Task.sleep(for: .seconds(2 * DockMetrics.revealDuration))
    #expect(try a3623Visible(scene, sash))
    try a3623Enter(scene, sash: sash, exit: true)
    #expect(try !a3623Visible(scene, sash))
    #expect(dock.model == original)
    try a3623Enter(scene, sash: sash)
    let group = try scene.groupID(holding: "workspaces")
    let tab = try scene.tabRect("workspaces")
    dock.beginDrag(panel: "workspaces", from: group, grab: .zero, size: tab.size, at: .zero)
    try await Task.sleep(for: .seconds(2 * DockMetrics.revealDuration))
    #expect(try !a3623Visible(scene, sash))
    dock.cancelDrag()
    #expect(try !a3623Visible(scene, sash))
    try a3623Enter(scene, sash: sash)
    dock.toggleMaximize(group)
    scene.root.layoutSubtreeIfNeeded()
    #expect(dock.placement.sashes.isEmpty)
    dock.toggleMaximize(group)
    scene.root.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .seconds(2 * DockMetrics.revealDuration))
    #expect(try !a3623Visible(scene, sash))
}

@MainActor @Test func a3623_dragShowsTheMovingDividerOnEitherAxisAndOnlyReleaseSaves() throws {
    for name in ["graphite", "cursor"] {
        let scene = try A905Scene(theme: name)
        defer { scene.finish() }
        let dock = scene.dock
        let pointer = A905Pointer(window: scene.window)
        for axis in [DockAxis.row, .column] {
            var saved = [DockLayout]()
            dock.onChange = { saved.append($0) }
            let sash = try #require(dock.placement.sashes.first { $0.axis == axis })
            let point = NSPoint(x: sash.rect.midX, y: sash.rect.midY)
            try pointer.press(at: point, in: dock)
            #expect(try a3623Visible(scene, sash))
            let to = NSPoint(x: point.x + 30, y: point.y + 30)
            try pointer.move(to: to, in: dock)
            let moved = try #require(dock.placement.sashes.first { $0.path == sash.path && $0.index == sash.index })
            #expect(moved.rect != sash.rect && saved.isEmpty)
            #expect(try a3623Visible(scene, moved))
            try pointer.release(at: to, in: dock)
            #expect(saved == [dock.model])
            #expect(try !a3623Visible(scene, moved))
        }
    }
}
