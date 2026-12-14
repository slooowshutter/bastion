import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor
private final class A3807Scene {
    let dock: FixtureDock
    let model: DashboardModel
    let hover = DashboardCurveHover()
    let size = CGSize(width: 256, height: DashboardMetrics.sincePlot)
    var state = DashboardState()
    var reads = 0
    var clicks = 0

    init() throws {
        let (window, board) = try a959Window(A959States())
        dock = window
        model = board.model
        model.layout = { .classic }
        model.isFixture = true
        board.open(page: .overview)
        var agent = try #require(board.model.state.all.first { $0.id == "c-ask" })
        agent.changedMs = model.spanStartMs + (model.nowMs - model.spanStartMs) / 2
        agent.name = "Review design"
        agent.task = "Private task"
        agent.ask = "Private question"
        state.leads = [agent]
        model.read = { [weak self] in
            self?.reads += 1
            return self?.state ?? DashboardState()
        }
        model.openChat = { [weak self] _ in self?.clicks += 1 }
        model.refresh()
        dock.root.layoutSubtreeIfNeeded()
        try #require(model.destination(for: agent) != nil)
    }

    var plot: DashboardCurvePlot { DashboardCurvePlot(model: model, size: size) }
}

@MainActor @Test func a3807_drawnPointAndTimeResolveOnlyTheVerifiedAgentWithoutAnAction() throws {
    let scene = try A3807Scene()
    defer { scene.dock.dock.window?.close() }
    let plot = scene.plot
    let model = scene.model
    let dot = try #require(plot.dots.first)
    let view = NSHostingView(rootView: DashboardCurve(model: model).environment(scene.hover).background(model.look.card))
    view.sizingOptions = []
    let window = host(view, size: scene.size)
    defer { window.close() }
    let w = Int(scene.size.width), h = Int(scene.size.height)
    let bitmap = try #require(NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    bitmap.size = scene.size
    view.cacheDisplay(in: view.bounds, to: bitmap)
    #expect(dot.center.x == scene.size.width / 2)
    #expect(close(bitmap.colorAt(x: Int(dot.center.x), y: Int(dot.center.y)), NSColor(model.look.amber)))
    let focus = window.firstResponder
    let sends = a959CountSends(model)
    let reads = scene.reads
    let selection = model.chosenLead
    let agent = try #require(model.state.leads.first)
    let hover = scene.hover
    hover.inspect(CGPoint(x: dot.center.x + 1, y: 0), on: plot, in: model)
    let expected = model.clock(of: Date(timeIntervalSince1970: Double(dot.event.atMs) / 1000))
    #expect(hover.x == dot.center.x)
    #expect(hover.match?.title == "\(expected) · Review design")
    #expect(hover.highlights(agent))
    var parent = DashboardAgent(id: "lead", hostID: agent.hostID, workspaceID: agent.workspaceID, name: "Lead",
                                model: "Agent", task: "", status: .running)
    #expect(!hover.highlights(parent))
    parent.children = [agent]
    #expect(hover.highlights(parent))
    view.layoutSubtreeIfNeeded()
    Attachment.record(try Snapshotter.png(of: view, size: scene.size), named: "a3807-curve.png")
    #expect(window.firstResponder === focus)
    #expect(sends.count == 0 && scene.reads == reads && scene.clicks == 0)
    #expect(model.chosenLead == selection && model.filter == .all && model.page == .overview)
    hover.inspect(.zero, on: plot, in: model)
    #expect(hover.match == nil && hover.x == 0)
    hover.clear()
    #expect(hover.x == nil && !hover.highlights(agent))
}

@MainActor @Test func a3807_collisionsAndReplacedOrAmbiguousRecordsDoNotNameAnAgent() throws {
    let scene = try A3807Scene()
    defer { scene.dock.dock.window?.close() }
    let model = scene.model, hover = scene.hover
    let original = scene.plot
    let dot = try #require(original.dots.first)
    let other = DashboardAgent(id: "other", hostID: "mac", workspaceID: "workspace", name: "Other", model: "Agent",
                               task: "", status: .failed, changedMs: dot.event.atMs)
    scene.state.leads.append(other)
    model.refresh()
    #expect(scene.plot.dots.count == 2)
    #expect(scene.plot.nearest(to: dot.center.x) == nil)
    hover.inspect(dot.center, on: scene.plot, in: model)
    #expect(hover.match == nil)
    scene.state.leads.removeLast()
    scene.state.leads[0].name = "Paths\nare private"
    model.refresh()
    hover.inspect(dot.center, on: scene.plot, in: model)
    #expect(hover.match == nil)
    scene.state.leads[0].name = "Review design"
    var hosts = scene.dock.work.hosts()
    let i = try #require(hosts[0].work.chats.firstIndex { $0.chatID == dot.event.id })
    hosts[0].work.chats[i].createdMs += 1
    scene.dock.work.hosts = { hosts }
    model.refresh()
    hover.inspect(dot.center, on: original, in: model)
    #expect(hover.match == nil)
    let replacement = scene.plot
    hover.inspect(dot.center, on: replacement, in: model)
    #expect(hover.match?.event == dot.event)
    let duplicate = hosts[0].work.chats[i]
    hosts[1].work.chats.append(duplicate)
    model.refresh()
    hover.inspect(dot.center, on: scene.plot, in: model)
    #expect(hover.match == nil && model.agentTargets[dot.event.id] == nil)
}

@MainActor @Test func a3807_narrowTipsStayInThePlotAndLeaveWithTheFilterOrVisit() async throws {
    let scene = try A3807Scene()
    defer { scene.dock.dock.window?.close() }
    let model = scene.model, hover = scene.hover
    let view = NSHostingView(rootView: DashboardCurve(model: model).environment(hover).background(model.look.card))
    view.sizingOptions = []
    let window = host(view, size: scene.size)
    defer { window.close() }
    let width = scene.size.width
    for at in [model.spanStartMs, model.nowMs] {
        scene.state.leads[0].changedMs = at
        model.refresh()
        view.layoutSubtreeIfNeeded()
        let dot = try #require(scene.plot.dots.first)
        let center = DashboardCurveHover.tipCenter(x: dot.center.x, width: width / 2, plotWidth: width)
        #expect(center >= width / 4 && center <= width * 3 / 4)
        hover.inspect(dot.center, on: scene.plot, in: model)
        #expect(hover.match?.event == dot.event)
        view.layoutSubtreeIfNeeded()
        let edge = at == model.nowMs ? "end" : "start"
        Attachment.record(try Snapshotter.png(of: view, size: scene.size), named: "a3807-\(edge).png")
    }
    model.filter = .needsYou
    try await a923Until("changing filters clears the same event") {
        view.layoutSubtreeIfNeeded()
        return hover.match == nil && hover.x == nil
    }
    let plot = scene.plot
    let dot = try #require(plot.dots.first)
    hover.inspect(dot.center, on: plot, in: model)
    #expect(hover.match != nil)
    model.cameForward()
    try await a923Until("a later visit has no cursor") {
        view.layoutSubtreeIfNeeded()
        return hover.x == nil
    }
    model.page = .agents
    hover.inspect(dot.center, on: plot, in: model)
    #expect(hover.x == nil)
}
