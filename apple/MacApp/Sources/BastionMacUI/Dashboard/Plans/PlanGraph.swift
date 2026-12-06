import BastionKit
import SwiftUI

// Card A3004 (CONTRACTS-30.md 10.5 rule 2, docs/TODO.md 93.5). The graph of a
// plan as one drawn view, as GitHub Actions draws a run: the lanes of
// `PlanLayout` side by side, each under its head, read from top to bottom;
// boxes and arrows in one coordinate space, all of it vector, so it is sharp
// at every scale of the window.
//
// The rows of the graph: a lane starts on the row after the last box of the
// lane it is after, so time runs down the page and an arrow never climbs.
// Boxes of one row share their top; a box is as wide as its lane and as tall
// as its words. An arrow runs straight down to the next box of its lane, or
// from the side of the last box of a lane across to the lane that is after it,
// then down into its first box: one elbow, and never under a box, since every
// lane between the two starts lower than that box.

/// The lengths of the graph.
enum PlanGraphMetrics {
    /// A lane is this wide at least (narrower, the graph scrolls sideways) and at most.
    static let laneMin: CGFloat = 228
    static let laneMax: CGFloat = 320
    static let laneGap: CGFloat = 24
    /// Between two rows: the room of an arrow.
    static let rowGap: CGFloat = 30
    /// Between the heads and the first row.
    static let headGap: CGFloat = 16
    /// Around the graph, the room of a lane's band.
    static let inset: CGFloat = 10
    static let elbow: CGFloat = 8
    static let arrowLength: CGFloat = 6
    static let arrowWidth: CGFloat = 8
    static let line: CGFloat = 1.25

    /// The width of each lane of `lanes` in `width`: they share it, within the two bounds.
    static func laneWidth(in width: CGFloat, lanes: Int) -> CGFloat {
        guard lanes > 0 else { return laneMin }
        let free = width - 2 * inset - CGFloat(lanes - 1) * laneGap
        return min(laneMax, max(laneMin, (free / CGFloat(lanes)).rounded(.down)))
    }
}

/// Where every part of the graph goes, from the heights of the heads and the boxes. A pure value: the layout places
/// the views with it, and a test checks it.
struct PlanGraphGeometry: Equatable {
    /// One arrow: its two boxes, and the points of its line (two for a straight one, three with its elbow).
    struct Line: Equatable {
        let from: String
        let to: String
        let betweenLanes: Bool
        let points: [CGPoint]
    }

    /// By column.
    var heads: [CGRect] = []
    /// By column: the head and every box of the lane, with room around them.
    var bands: [CGRect] = []
    var boxes: [String: CGRect] = [:]
    /// In the order of `PlanLayout.arrows`.
    var lines: [Line] = []
    var size: CGSize = .zero

    /// The row of the graph where each lane starts: 0, or the row after the last box of the lane it is after.
    /// A lane in a circle (refused by the engine) starts at 0.
    static func startRows(_ layout: PlanLayout) -> [Int] {
        let columns = layout.columns
        var index: [String: Int] = [:]
        for (column, item) in columns.enumerated() where index[item.lane.laneID] == nil { index[item.lane.laneID] = column }
        var memo: [Int: Int] = [:]
        var visiting: Set<Int> = []
        func start(_ column: Int) -> Int {
            if let known = memo[column] { return known }
            let lane = columns[column].lane
            guard !lane.afterLaneID.isEmpty, lane.afterLaneID != lane.laneID, let before = index[lane.afterLaneID], visiting.insert(column).inserted
            else { return 0 }
            let row = start(before) + columns[before].boxes.count
            visiting.remove(column)
            memo[column] = row
            return row
        }
        return columns.indices.map(start)
    }

    /// The row of the graph of each box.
    static func rows(_ layout: PlanLayout) -> [String: Int] {
        let starts = startRows(layout)
        var rows: [String: Int] = [:]
        for (column, item) in layout.columns.enumerated() {
            for box in item.boxes { rows[box.id] = starts[column] + box.row }
        }
        return rows
    }

    init(_ layout: PlanLayout, laneWidth: CGFloat, heads headHeights: [CGFloat], boxes heights: [String: CGFloat]) {
        let metrics = PlanGraphMetrics.self
        let columns = layout.columns
        guard !columns.isEmpty else { return }
        let rows = Self.rows(layout)
        let rowCount = (rows.values.max() ?? -1) + 1
        var rowHeights = Array(repeating: CGFloat(0), count: rowCount)
        for (id, row) in rows { rowHeights[row] = max(rowHeights[row], heights[id] ?? 0) }
        let headHeight = headHeights.max() ?? 0
        var rowTops: [CGFloat] = []
        var y = metrics.inset + headHeight + metrics.headGap
        for height in rowHeights {
            rowTops.append(y)
            y += height + metrics.rowGap
        }
        let foot = rowCount > 0 ? y - metrics.rowGap : metrics.inset + headHeight
        func left(_ column: Int) -> CGFloat { metrics.inset + CGFloat(column) * (laneWidth + metrics.laneGap) }

        for (column, item) in columns.enumerated() {
            heads.append(CGRect(x: left(column), y: metrics.inset, width: laneWidth, height: headHeight))
            var bottom = metrics.inset + headHeight
            for box in item.boxes {
                guard let row = rows[box.id] else { continue }
                let frame = CGRect(x: left(column), y: rowTops[row], width: laneWidth, height: heights[box.id] ?? 0)
                boxes[box.id] = frame
                bottom = frame.maxY
            }
            bands.append(CGRect(x: left(column) - metrics.inset, y: 0, width: laneWidth + 2 * metrics.inset, height: max(bottom, foot) + metrics.inset))
        }
        lines = layout.arrows.compactMap { arrow in
            guard let from = boxes[arrow.from], let to = boxes[arrow.to] else { return nil }
            return Line(from: arrow.from, to: arrow.to, betweenLanes: arrow.betweenLanes, points: Self.points(from: from, to: to, betweenLanes: arrow.betweenLanes))
        }
        size = CGSize(width: left(columns.count - 1) + laneWidth + metrics.inset, height: foot + metrics.inset)
    }

    /// A head brought down by `stick`, at most to where its foot meets the foot of the graph.
    func stuck(_ head: CGRect, by stick: CGFloat) -> CGRect {
        let last = max(head.minY, size.height - PlanGraphMetrics.inset - head.height)
        return head.offsetBy(dx: 0, dy: min(max(0, stick), last - head.minY))
    }

    /// The points of an arrow from the box `from` to the box `to`: straight down within a lane; between lanes from
    /// the side of `from`, at its middle, across to the middle of `to`'s lane, then down to its top.
    static func points(from: CGRect, to: CGRect, betweenLanes: Bool) -> [CGPoint] {
        guard betweenLanes, to.midX > from.maxX || to.midX < from.minX else {
            return [CGPoint(x: from.midX, y: from.maxY), CGPoint(x: to.midX, y: to.minY)]
        }
        let side = to.midX > from.maxX ? from.maxX : from.minX
        return [CGPoint(x: side, y: from.midY), CGPoint(x: to.midX, y: from.midY), CGPoint(x: to.midX, y: to.minY)]
    }
}

/// What a view of the graph is: the head of a column, the band behind it, or a box.
enum PlanGraphPart: Hashable, Sendable {
    case head(Int)
    case band(Int)
    case box(String)
}

struct PlanGraphPartKey: LayoutValueKey {
    static let defaultValue: PlanGraphPart? = nil
}

/// Places the heads, the bands and the boxes of a graph by `PlanGraphGeometry`, each part measured at the lane's
/// width.
struct PlanGraphLayout: Layout {
    let plan: PlanLayout
    let laneWidth: CGFloat
    /// How far the pane scrolled past the top of the graph: the heads come down as far, to stay in sight, until the
    /// foot of the graph.
    var stick: CGFloat = 0

    func geometry(_ subviews: Subviews) -> PlanGraphGeometry {
        var heads = Array(repeating: CGFloat(0), count: plan.columns.count)
        var boxes: [String: CGFloat] = [:]
        let proposal = ProposedViewSize(width: laneWidth, height: nil)
        for subview in subviews {
            switch subview[PlanGraphPartKey.self] {
            case .head(let column)? where heads.indices.contains(column): heads[column] = subview.sizeThatFits(proposal).height
            case .box(let id)?: boxes[id] = subview.sizeThatFits(proposal).height
            default: break
            }
        }
        return PlanGraphGeometry(plan, laneWidth: laneWidth, heads: heads, boxes: boxes)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        geometry(subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let geometry = geometry(subviews)
        for subview in subviews {
            let frame: CGRect? =
                switch subview[PlanGraphPartKey.self] {
                case .head(let column)?: geometry.heads.indices.contains(column) ? geometry.stuck(geometry.heads[column], by: stick) : nil
                case .band(let column)?: geometry.bands.indices.contains(column) ? geometry.bands[column] : nil
                case .box(let id)?: geometry.boxes[id]
                case nil: nil
                }
            guard let frame else {
                subview.place(at: bounds.origin, proposal: .zero)
                continue
            }
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }
}

/// Where each box is drawn, for the arrows: they are drawn from the frames the boxes took.
struct PlanBoxAnchors: PreferenceKey {
    static let defaultValue: [String: Anchor<CGRect>] = [:]
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue()) { $1 }
    }
}

/// The arrows of a graph: a line with a rounded elbow, and its head at the top of the box it runs into.
struct PlanArrows: View {
    let arrows: [PlanLayout.Arrow]
    let anchors: [String: Anchor<CGRect>]
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            let lines = arrows.compactMap { arrow -> [CGPoint]? in
                guard let from = anchors[arrow.from], let to = anchors[arrow.to] else { return nil }
                return PlanGraphGeometry.points(from: proxy[from], to: proxy[to], betweenLanes: arrow.betweenLanes)
            }
            ZStack {
                PlanArrowLines(lines: lines)
                    .stroke(color, style: StrokeStyle(lineWidth: PlanGraphMetrics.line, lineCap: .round, lineJoin: .round))
                PlanArrowHeads(lines: lines).fill(color)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The lines of the arrows, each stopping where its head starts.
private struct PlanArrowLines: Shape {
    let lines: [[CGPoint]]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for points in lines where points.count >= 2 {
            guard let first = points.first, let last = points.last else { continue }
            path.move(to: first)
            if points.count == 3 {
                let elbow = points[1]
                let across = elbow.x - first.x
                let down = last.y - elbow.y
                let radius = min(PlanGraphMetrics.elbow, abs(across), max(0, down - PlanGraphMetrics.arrowLength))
                path.addLine(to: CGPoint(x: elbow.x - (across >= 0 ? radius : -radius), y: elbow.y))
                path.addQuadCurve(to: CGPoint(x: elbow.x, y: elbow.y + radius), control: elbow)
            }
            path.addLine(to: CGPoint(x: last.x, y: max(points[points.count - 2].y, last.y - PlanGraphMetrics.arrowLength + 0.5)))
        }
        return path
    }
}

/// The heads of the arrows: small triangles pointing down into the boxes.
private struct PlanArrowHeads: Shape {
    let lines: [[CGPoint]]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for points in lines {
            guard let tip = points.last, points.count >= 2, tip.y - points[points.count - 2].y >= PlanGraphMetrics.arrowLength else { continue }
            let half = PlanGraphMetrics.arrowWidth / 2
            path.move(to: tip)
            path.addLine(to: CGPoint(x: tip.x - half, y: tip.y - PlanGraphMetrics.arrowLength))
            path.addLine(to: CGPoint(x: tip.x + half, y: tip.y - PlanGraphMetrics.arrowLength))
            path.closeSubpath()
        }
        return path
    }
}
