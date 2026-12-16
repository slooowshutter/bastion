import SwiftUI

/// Fill a strip on the short side while adding the next prefix improves the worst tile aspect ratio.
struct RedisMemoryMap {
    struct Tile {
        let group: RedisMemorySummary.Prefix
        // Share the actual boundary between neighbors, even when origin + width would round differently.
        let x: Range<CGFloat>
        let y: Range<CGFloat>

        var rect: CGRect {
            CGRect(x: x.lowerBound, y: y.lowerBound, width: x.upperBound - x.lowerBound, height: y.upperBound - y.lowerBound)
        }
    }

    private(set) var tiles: [Tile] = []

    init(_ summary: RedisMemorySummary, size: CGSize) {
        let area = size.width * size.height
        guard size.width > 0, size.height > 0, area.isFinite, area > 0, summary.total > 0 else { return }
        let groups = summary.prefixes.prefix { $0.bytes > 0 }
        let scale = area / CGFloat(NSDecimalNumber(decimal: summary.total).doubleValue)
        guard scale.isFinite, scale > 0 else { return }
        let areas = groups.map { CGFloat(NSDecimalNumber(decimal: $0.bytes).doubleValue) * scale }
        var x: CGFloat = 0, y: CGFloat = 0
        var first = 0
        while first < areas.count, x < size.width, y < size.height {
            let width = size.width - x, height = size.height - y
            let side = min(width, height)
            func worst(_ sum: CGFloat, _ last: Int) -> CGFloat {
                let depth = sum / side
                return max(areas[first] / (depth * depth), depth * depth / areas[last])
            }
            var end = first + 1
            var sum = areas[first]
            while end < areas.count, worst(sum + areas[end], end) <= worst(sum, end - 1) {
                sum += areas[end]
                end += 1
            }
            let column = width >= height
            let start = column ? x : y
            let limit = column ? size.width : size.height
            let edge = end == areas.count ? limit : min(start + sum / side, limit)
            var cursor = column ? y : x
            let bottom = column ? size.height : size.width
            // Subpixel groups can round to the same edge. Their exact amounts remain in the list.
            if edge > start {
                for index in first..<end {
                    let next = index + 1 == end ? bottom : min(cursor + side * (areas[index] / sum), bottom)
                    if next > cursor {
                        tiles.append(Tile(group: groups[index], x: column ? start..<edge : cursor..<next,
                                          y: column ? cursor..<next : start..<edge))
                    }
                    cursor = next
                }
            }
            if column { x = edge } else { y = edge }
            first = end
        }
    }

    func prefix(at point: CGPoint) -> RedisMemorySummary.Prefix? {
        tiles.first { $0.x.contains(point.x) && $0.y.contains(point.y) }?.group
    }
}

struct RedisMemoryMapView: View {
    let summary: RedisMemorySummary
    let palette: [Color]
    let select: (Data) -> Void

    var body: some View {
        GeometryReader { proxy in
            RedisMemoryTiles(map: RedisMemoryMap(summary, size: proxy.size), palette: palette, select: select)
        }
        .frame(height: DataLook.header * 3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Measured bytes by prefix")
        .accessibilityValue(Text(verbatim: summary.coverage))
        .accessibilityHint("Choose a numbered prefix below to show its ranked keys.")
        .accessibilityIdentifier("data.redis.memory.tiles")
    }
}

private struct RedisMemoryTiles: View {
    let map: RedisMemoryMap
    let palette: [Color]
    let select: (Data) -> Void
    @State private var hover: Data?

    var body: some View {
        let picked = map.tiles.first { $0.group.id == hover }?.group
        let caption = picked.map { "#\($0.index + 1) · \($0.label) · \($0.bytes.formatted()) B" }
        let ink = DataLook.text, font = DataLook.mono(), line = DataLook.row
        Canvas { context, _ in
            for tile in map.tiles {
                let rect = tile.rect
                let color = tile.group.color(in: palette)
                let active = picked?.index == tile.group.index
                let path = Path(rect.width > 2 && rect.height > 2 ? rect.insetBy(dx: 0.5, dy: 0.5) : rect)
                context.fill(path, with: .color(color.opacity(active ? 0.55 : 0.28)))
                guard rect.width >= line, rect.height >= line else { continue }
                let index = "#\(tile.group.index + 1)"
                let labels = [index + " · \(tile.group.bytes.formatted()) B", index]
                for label in labels {
                    let text = context.resolve(Text(verbatim: label).font(font).foregroundColor(ink))
                    let bounds = text.measure(in: CGSize(width: CGFloat.greatestFiniteMagnitude, height: line))
                    if bounds.width < rect.width && bounds.height < rect.height {
                        context.draw(text, at: CGPoint(x: rect.midX, y: rect.midY))
                        break
                    }
                }
            }
        }
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            switch phase {
            case .active(let point):
                let prefix = map.prefix(at: point)?.id
                if hover != prefix { hover = prefix }
            case .ended: hover = nil
            }
        }
        .onTapGesture { point in
            if let group = map.prefix(at: point) { select(group.id) }
        }
        .help(Text(verbatim: caption ?? "Measured bytes by prefix. Choose a tile or a numbered row."))
    }
}
