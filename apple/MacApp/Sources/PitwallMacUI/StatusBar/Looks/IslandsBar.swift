import AppKit
import PitwallKit

// Part 22, card A2203 (CONTRACTS-22.md section 2.3). The look "Islands"
// (testing-ui/app/variants/statusbar/v04-islands.tsx): each kind of item
// (this workspace, agents, the file, usage, Bastion) in its own raised
// capsule, floating on the window with the gap of the panels around them.
// Inside a capsule the items sit close, apart by their own room only. As on
// the web, a side lists its capsules in the order of the kinds.

struct IslandsBar: StatusBarDrawing {
    let style = StatusBarStyle(id: "islands", name: "Islands", note: "Each kind of item in its own raised capsule")

    func height(_ context: StatusBarContext) -> CGFloat { Metrics.height }

    /// `px-[var(--theme-gap)] pb-[7px] pt-[5px]`: a capsule's height.
    func content(of bounds: CGRect, _ context: StatusBarContext) -> CGRect {
        let gap = CGFloat(context.tokens.gap)
        return CGRect(x: bounds.minX + gap, y: bounds.minY + Metrics.top, width: max(0, bounds.width - 2 * gap), height: Metrics.island)
    }

    /// The web's `byGroup`: the kinds in their order, each item in its kind.
    func order(_ items: [StatusBarItem]) -> [StatusBarItem] {
        StatusBarGroup.allCases.flatMap { group in items.filter { $0.group == group } }
    }

    /// In a capsule nothing; between two capsules their paddings and the
    /// gap; at the ends of a side, the padding of its first and last capsule.
    func gap(_ side: StatusBarItem.Side, between first: StatusBarItem?, and second: StatusBarItem?) -> CGFloat {
        guard let first, let second else { return Metrics.islandPadding }
        return first.group == second.group ? 0 : 2 * Metrics.islandPadding + Metrics.between
    }

    func drawBar(in bounds: CGRect, items: [StatusBarItem], _ context: StatusBarContext) {
        context.tokens.window.color().setFill()
        bounds.fill()
    }

    /// Each capsule under its items. The side cuts what passes its height,
    /// as the web's side (`overflow-hidden`) does.
    func drawSide(_ side: StatusBarItem.Side, _ placed: [(item: StatusBarItem, frame: CGRect)], in bounds: CGRect, _ context: StatusBarContext) {
        let tokens = context.tokens
        var runs: [(group: StatusBarGroup, frame: CGRect)] = []
        for (item, frame) in placed {
            if let last = runs.last, last.group == item.group {
                runs[runs.count - 1].frame = last.frame.union(frame)
            } else {
                runs.append((item.group, frame))
            }
        }
        for run in runs {
            let capsule = CGRect(
                x: run.frame.minX - Metrics.islandPadding, y: bounds.minY, width: run.frame.width + 2 * Metrics.islandPadding, height: bounds.height)
            let radius = capsule.height / 2
            // `0 4px 10px -6px rgba(0,0,0,0.6)`, then the fill, `0 0 0 1px var(--theme-line)` round it and the lit top edge.
            Depth.outer(Metrics.shadow, of: capsule, radius: radius, fill: tokens.raised.color())
            StatusBarParts.fill(capsule, radius: radius, tokens.raised.color())
            let ring = NSBezierPath(roundedRect: capsule.insetBy(dx: -Metrics.ring / 2, dy: -Metrics.ring / 2), xRadius: radius + Metrics.ring / 2, yRadius: radius + Metrics.ring / 2)
            ring.lineWidth = Metrics.ring
            tokens.lineColor.setStroke()
            ring.stroke()
            Depth.band(of: capsule, radius: radius, offset: CGSize(width: 0, height: Metrics.ring), inset: 0, color: tokens.text.color(Metrics.lightAlpha))
        }
    }

    func cell(_ item: StatusBarItem, _ place: StatusBarPlace, _ context: StatusBarContext) -> StatusBarCell {
        let tokens = context.tokens
        let lead: StatusBarPart =
            item.speaks
            ? .dot(Metrics.dot, StatusBarLook.tone(item.tone, tokens).color())
            : .icon(item.id, box: Metrics.icon, stroke: Metrics.stroke, color: tokens.soft.color())
        return StatusBarCell(
            parts: [lead, .value(item, font: StatusBarParts.font(tokens, Metrics.textSize), color: tokens.text.color(), quiet: false, tokens: tokens)],
            gap: Metrics.gap, leading: Metrics.itemPaddingX, trailing: Metrics.itemPaddingX, height: Metrics.itemHeight,
            under: { bounds in
                // `hover:bg-[var(--theme-press)] data-[active]:bg-[var(--theme-press)]`, a pill.
                guard place.lit || place.active else { return }
                StatusBarParts.fill(bounds, radius: bounds.height / 2, StatusBarParts.press(tokens))
            })
    }

    enum Metrics {
        /// `h-[38px] pt-[5px] pb-[7px]`, the capsules `gap-2` apart.
        static let height: CGFloat = 38
        static let top: CGFloat = 5
        static let between: CGFloat = 8
        /// A capsule: `h-[26px] rounded-full px-1`, its ring of 1 and its lit top edge at 0.05.
        static let island: CGFloat = 26
        static let islandPadding: CGFloat = 4
        static let ring: CGFloat = 1
        static let lightAlpha = 0.05
        @MainActor static let shadow = [Shadow(inset: false, x: 0, y: 4, blur: 10, spread: -6, color: StatusBarLook.shade, alpha: 0.6)]
        /// An item: `h-5 gap-1.5 rounded-full px-2 text-[12px]`; a state's dot 6, else the icon 12.5 with a line of 1.7.
        static let itemHeight: CGFloat = 20
        static let gap: CGFloat = 6
        static let itemPaddingX: CGFloat = 8
        static let textSize: CGFloat = 12
        static let dot: CGFloat = 6
        static let icon: CGFloat = 12.5
        static let stroke: CGFloat = 1.7
    }
}
