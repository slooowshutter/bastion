import AppKit
import BastionKit

// Part 22, card A2204 (CONTRACTS-22.md section 2.3). The look "Menu bar"
// (testing-ui/app/variants/statusbar/v18-menubar.tsx): the bar at the top of
// the Mac, brought to the bottom. The Mac's name in bold like an app's name,
// words in the text color at the left like menus, and at the right the
// extras: monochrome icons, the 5-hour window as a battery. The web draws it
// in the Mac's own face; every theme's interface face is that face here.

struct MenuBarBar: StatusBarDrawing {
    let style = StatusBarStyle(id: "menubar", name: "Menu bar", note: "As the menu bar of the Mac")

    func height(_ context: StatusBarContext) -> CGFloat { Metrics.height }

    func content(of bounds: CGRect, _ context: StatusBarContext) -> CGRect {
        bounds.insetBy(dx: Metrics.paddingX, dy: 0)
    }

    /// The raised color at 70 percent over the window, light along its top
    /// (`inset 0 1px 0 rgba(255,255,255,0.06)`).
    func drawBar(in bounds: CGRect, items: [StatusBarItem], _ context: StatusBarContext) {
        let tokens = context.tokens
        RGB.mix(tokens.raised, tokens.window, Metrics.raisedShare).color().setFill()
        bounds.fill()
        Metrics.white.color(Metrics.lightAlpha).setFill()
        CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: Metrics.line).fill(using: .sourceOver)
    }

    /// The share left of a window as the battery of the menu bar, 24 by 12:
    /// its case and its tip in the words' color at 0.45, the charge in that
    /// color, red under 15 percent.
    static func battery(used: Int, color: NSColor, tokens: StyleTokens) -> StatusBarPart {
        let left = CGFloat(max(0, 100 - used))
        let charge = left < Metrics.low ? StatusBarLook.tone(.error, tokens).color() : color
        return .drawn(CGSize(width: Metrics.batteryWidth, height: Metrics.batteryHeight)) { rect in
            let origin = CGPoint(x: rect.minX, y: rect.midY - Metrics.batteryHeight / 2)
            let shell = NSBezierPath(
                roundedRect: CGRect(x: origin.x + 0.5, y: origin.y + 0.5, width: Metrics.caseWidth, height: Metrics.batteryHeight - 1),
                xRadius: Metrics.caseRadius, yRadius: Metrics.caseRadius)
            shell.lineWidth = 1
            color.withAlphaComponent(Metrics.caseAlpha).setStroke()
            shell.stroke()
            let full = Metrics.chargeWidth * left / 100
            if full > 0 {
                charge.setFill()
                NSBezierPath(
                    roundedRect: CGRect(x: origin.x + Metrics.chargeInset, y: origin.y + Metrics.chargeInset, width: full, height: Metrics.chargeHeight),
                    xRadius: Metrics.chargeRadius, yRadius: Metrics.chargeRadius
                ).fill()
            }
            // `M22 4.2v3.6c.8-.3 1.3-1 1.3-1.8s-.5-1.5-1.3-1.8z`: the tip.
            let tip = NSBezierPath()
            tip.move(to: CGPoint(x: origin.x + 22, y: origin.y + 4.2))
            tip.line(to: CGPoint(x: origin.x + 22, y: origin.y + 7.8))
            tip.curve(to: CGPoint(x: origin.x + 23.3, y: origin.y + 6), controlPoint1: CGPoint(x: origin.x + 22.8, y: origin.y + 7.5), controlPoint2: CGPoint(x: origin.x + 23.3, y: origin.y + 6.8))
            tip.curve(to: CGPoint(x: origin.x + 22, y: origin.y + 4.2), controlPoint1: CGPoint(x: origin.x + 23.3, y: origin.y + 5.2), controlPoint2: CGPoint(x: origin.x + 22.8, y: origin.y + 4.5))
            tip.close()
            color.withAlphaComponent(Metrics.caseAlpha).setFill()
            tip.fill()
        }
    }

    func cell(_ item: StatusBarItem, _ place: StatusBarPlace, _ context: StatusBarContext) -> StatusBarCell {
        let tokens = context.tokens
        let ink = tokens.text.color()
        var parts: [StatusBarPart] = []
        if place.side == .left {
            // A menu: the first in bold as an app's name, the others with a state's dot.
            let first = place.index == 0
            if item.speaks, !first { parts.append(.dot(Metrics.dot, StatusBarLook.tone(item.tone, tokens).color())) }
            let font = StatusBarParts.font(tokens, Metrics.menuSize, first ? .bold : .regular)
            parts.append(.value(item, font: font, color: ink, quiet: !first, tokens: tokens))
        } else {
            // An extra: its icon, or the battery of the 5-hour window, then its quiet value.
            if item.id == .usage, let meter = item.meter {
                parts.append(Self.battery(used: meter, color: ink, tokens: tokens))
            } else {
                parts.append(.icon(item.id, box: Metrics.icon, stroke: Metrics.stroke, color: ink))
            }
            parts.append(.value(item, font: StatusBarParts.font(tokens, Metrics.extraSize), color: ink, quiet: true, tokens: tokens))
        }
        return StatusBarCell(
            parts: parts, gap: Metrics.gap, leading: Metrics.itemPaddingX, trailing: Metrics.itemPaddingX, height: Metrics.itemHeight,
            under: { bounds in
                // `hover:bg-white/[0.1] data-[active]:bg-white/[0.14]`.
                guard place.active || place.lit else { return }
                StatusBarParts.fill(bounds, radius: Metrics.radius, Metrics.white.color(place.active ? Metrics.activeAlpha : Metrics.hoverAlpha))
            })
    }

    enum Metrics {
        /// `h-[28px] px-2`.
        static let height: CGFloat = 28
        static let paddingX: CGFloat = 8
        /// `color-mix(in srgb, var(--theme-raised) 70%, var(--theme-window))`, white at 0.06 along the top.
        static let raisedShare = 0.7
        static let white = RGB(red: 0xff, green: 0xff, blue: 0xff)
        static let lightAlpha = 0.06
        static let line: CGFloat = 1
        /// An item: `h-[22px] gap-1.5 rounded-[5px] px-2`; white at 0.1 under the pointer, 0.14 while pressed or open.
        static let itemHeight: CGFloat = 22
        static let gap: CGFloat = 6
        static let radius: CGFloat = 5
        static let itemPaddingX: CGFloat = 8
        static let hoverAlpha = 0.1
        static let activeAlpha = 0.14
        /// A menu: `text-[13px]`, the first at weight 700, a state's dot 5.
        static let menuSize: CGFloat = 13
        static let dot: CGFloat = 5
        /// An extra: `text-[12.5px]`, its icon 14.5 with a line of 1.75.
        static let extraSize: CGFloat = 12.5
        static let icon: CGFloat = 14.5
        static let stroke: CGFloat = 1.75
        /// The battery: 24 by 12; its case 20 by 11 at 0.5, corners 3, at 0.45; the charge 17 by 8 at 2, corners 1.6,
        /// red under 15 percent left.
        static let batteryWidth: CGFloat = 24
        static let batteryHeight: CGFloat = 12
        static let caseWidth: CGFloat = 20
        static let caseRadius: CGFloat = 3
        static let caseAlpha: CGFloat = 0.45
        static let chargeInset: CGFloat = 2
        static let chargeWidth: CGFloat = 17
        static let chargeHeight: CGFloat = 8
        static let chargeRadius: CGFloat = 1.6
        static let low: CGFloat = 15
    }
}
