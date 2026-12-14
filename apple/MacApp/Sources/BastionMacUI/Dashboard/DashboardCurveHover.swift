import BastionKit
import Observation
import SwiftUI

/// The samples and event positions of the same three-hour curve, in local points.
/// Pointer movement should never resample the curve.
struct DashboardCurvePlot {
    struct Dot: Equatable {
        let event: DashboardEvent
        let center: CGPoint
        let target: DashboardAgentTarget?
        let name: String?
    }

    let size: CGSize
    let points: [CGPoint]
    let dots: [Dot]

    @MainActor init(model: DashboardModel, size: CGSize) {
        self.size = size
        let events = model.events
        let agents = Dictionary(grouping: model.state.all, by: \.id)
        let start = Double(model.spanStartMs)
        let total = max(60_000, Double(model.nowMs) - start)
        let sigma = total * 0.028
        func level(_ t: Double) -> Double {
            events.reduce(0) { sum, event in
                let d = t - Double(event.atMs)
                return sum + exp(-(d * d) / (2 * sigma * sigma))
            }
        }
        let samples = 160
        let values = (0...samples).map { level(start + total * Double($0) / Double(samples)) }
        let peak = max(1.6, values.max() ?? 0)
        func y(_ value: Double) -> Double { size.height - 4 - (value / peak) * (size.height - 16) }
        points = values.enumerated().map { CGPoint(x: size.width * Double($0.offset) / Double(samples), y: y($0.element)) }
        dots = events.map { event in
            let x = (Double(event.atMs) - start) / total * size.width
            let center = CGPoint(x: min(size.width, max(0, x)), y: y(level(Double(event.atMs))))
            let rows = agents[event.id]
            let agent = rows?.count == 1 ? rows?.first : nil
            let target = agent.flatMap { model.destination(for: $0) }
            return Dot(event: event, center: center, target: target, name: target == nil ? nil : agent?.name)
        }
    }

    /// The reference chart tracks the horizontal position, even high above a dot.
    /// Two agents at the same distance must not share a tooltip.
    func nearest(to x: CGFloat) -> Dot? {
        var distance: CGFloat = 14
        var best: Dot?
        for dot in dots {
            let d = abs(dot.center.x - x)
            if d < distance {
                best = dot
                distance = d
            } else if d == distance {
                best = nil
            }
        }
        return best
    }
}

@MainActor @Observable
final class DashboardCurveHover {
    struct Match: Equatable {
        let event: DashboardEvent
        let center: CGPoint
        let title: String
    }

    private(set) var x: CGFloat?
    private(set) var match: Match?

    func clear() {
        if x != nil { x = nil }
        if match != nil { match = nil }
    }

    static func allowed(_ model: DashboardModel) -> Bool {
        model.page == .overview && model.layout() == .classic && model.titleProject == nil
            && !model.needsYou.windowHidden && !model.needsYou.cover.covered && model.activeAtWorkMenu == nil
    }

    func inspect(_ point: CGPoint, on plot: DashboardCurvePlot, in model: DashboardModel) {
        guard Self.allowed(model), plot.size.width > 0, plot.size.height > 0,
              point.x >= 0, point.x <= plot.size.width, point.y >= 0, point.y <= plot.size.height else { return clear() }
        guard let dot = plot.nearest(to: point.x), let target = dot.target,
              target == model.agentTargets[dot.event.id], let name = dot.name,
              let agent = AgentsData.agent(dot.event.id, in: model.state),
              agent.name == name, model.destination(for: agent) == target,
              model.events.contains(dot.event), !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              !ToolCallText.sensitive(name) else {
            x = point.x
            if match != nil { match = nil }
            return
        }
        x = dot.center.x
        let time = model.clock(of: Date(timeIntervalSince1970: Double(dot.event.atMs) / 1000))
        let next = Match(event: dot.event, center: dot.center, title: "\(time) · \(name)")
        if next != match { match = next }
    }

    func highlights(_ agent: DashboardAgent) -> Bool {
        guard let id = match?.event.id else { return false }
        return agent.id == id || agent.children.contains { $0.id == id }
    }

    nonisolated static func tipCenter(x: CGFloat, width: CGFloat, plotWidth: CGFloat) -> CGFloat {
        min(max(x, width / 2), plotWidth - width / 2)
    }
}

/// A stroke leaves every button and approval at its existing contrast and position.
struct DashboardCurveAccent: View {
    @Environment(DashboardCurveHover.self) private var hover
    let agent: DashboardAgent
    let look: DashboardLook

    var body: some View {
        if hover.highlights(agent) {
            RoundedRectangle(cornerRadius: look.innerRadius, style: .continuous)
                .strokeBorder(look.mark, lineWidth: DashboardMetrics.pageMarkHeight)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}
