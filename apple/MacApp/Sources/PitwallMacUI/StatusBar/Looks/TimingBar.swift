import AppKit
import PitwallKit

// Part 22, card A2204 (CONTRACTS-22.md section 2.3). The look "Timing"
// (testing-ui/app/variants/statusbar/v11-timing.tsx): the timing screen on a
// pit wall. Near black, cells apart by a hairline, a strip on the left of each
// cell in the color of its state (green: good, purple: running, yellow: wait,
// red: wrong), and bold numbers that never jump. As on the web, the screen
// keeps its own palette in every theme; only the accent's strip is the theme's.

struct TimingBar: StatusBarDrawing {
    let style = StatusBarStyle(id: "timing", name: "Timing", note: "The timing screen of a pit wall")

    func height(_ context: StatusBarContext) -> CGFloat { Metrics.height }

    /// The right side starts with a hairline of its own (`w-px`).
    func gap(_ side: StatusBarItem.Side, between first: StatusBarItem?, and second: StatusBarItem?) -> CGFloat {
        side == .right && first == nil && second != nil ? Metrics.line : 0
    }

    func drawBar(in bounds: CGRect, items: [StatusBarItem], _ context: StatusBarContext) {
        Metrics.ground.color().setFill()
        bounds.fill()
        // `inset 0 1px 0 #1E1E21`.
        Metrics.hairline.color().setFill()
        CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: Metrics.line).fill()
    }

    func drawSide(_ side: StatusBarItem.Side, _ placed: [(item: StatusBarItem, frame: CGRect)], in bounds: CGRect, _ context: StatusBarContext) {
        guard side == .right, let first = placed.first else { return }
        Metrics.hairline.color().setFill()
        CGRect(x: first.frame.minX - Metrics.line, y: bounds.minY, width: Metrics.line, height: bounds.height).fill()
    }

    /// The web's `timing`: the color of each state on the screen.
    static func color(_ tone: StatusBarItem.Tone, _ tokens: StyleTokens) -> RGB {
        switch tone {
        case .plain: Metrics.plain
        case .ok: Metrics.ok
        case .busy: Metrics.busy
        case .warn: Metrics.warn
        case .error: Metrics.error
        case .accent: tokens.accent
        }
    }

    func cell(_ item: StatusBarItem, _ place: StatusBarPlace, _ context: StatusBarContext) -> StatusBarCell {
        let tokens = context.tokens
        let color = Self.color(item.tone, tokens)
        let figure = item.tone == .plain || item.tone == .accent ? Metrics.figure : color
        var parts = [Self.chip(item.short, tokens), Self.value(item, color: figure, tokens)]
        if let meter = item.meter {
            let lit = item.tone == .plain ? Metrics.figure : color
            parts.append(
                .drawn(CGSize(width: 5 * Metrics.stepWidth + 4 * Metrics.stepGap, height: Metrics.stepHeight)) { rect in
                    for step in 0..<5 {
                        let x = rect.minX + CGFloat(step) * (Metrics.stepWidth + Metrics.stepGap)
                        let on = meter > step * 20
                        StatusBarParts.fill(
                            CGRect(x: x, y: rect.minY, width: Metrics.stepWidth, height: rect.height), radius: Metrics.stepRadius,
                            (on ? lit : Metrics.off).color())
                    }
                })
        }
        return StatusBarCell(
            parts: parts, gap: Metrics.gap, leading: Metrics.paddingX, trailing: Metrics.paddingX,
            under: { bounds in
                // `hover:bg-white/[0.05] data-[active]:bg-white/[0.08]`.
                if place.active || place.lit {
                    Metrics.white.color(place.active ? Metrics.activeAlpha : Metrics.hoverAlpha).setFill()
                    bounds.fill(using: .sourceOver)
                }
                // The strip, `inset-y-[5px] left-0 w-[3px] rounded-r-[2px]`: round on the right only.
                let strip = CGRect(x: bounds.minX, y: bounds.minY + Metrics.stripInset, width: Metrics.strip, height: bounds.height - 2 * Metrics.stripInset)
                NSGraphicsContext.saveGraphicsState()
                NSBezierPath(rect: strip).addClip()
                StatusBarParts.fill(
                    CGRect(x: strip.minX - Metrics.stripRadius, y: strip.minY, width: strip.width + Metrics.stripRadius, height: strip.height),
                    radius: Metrics.stripRadius, color.color())
                NSGraphicsContext.restoreGraphicsState()
                // `inset -1px 0 0 #1E1E21`: the hairline at its right.
                Metrics.hairline.color().setFill()
                CGRect(x: bounds.maxX - Metrics.line, y: bounds.minY, width: Metrics.line, height: bounds.height).fill()
            })
    }

    /// The item's one word on its dark label: `rounded-[3px] px-1 text-[10px] font-medium leading-[15px]`.
    static func chip(_ short: String, _ tokens: StyleTokens) -> StatusBarPart {
        let words = StatusBarPart.text(short, font: StatusBarParts.font(tokens, Metrics.chipSize, .medium), color: Metrics.chipText.color(), lineHeight: Metrics.chipHeight)
        return .drawn(CGSize(width: words.width + 2 * Metrics.chipPadding, height: Metrics.chipHeight)) { rect in
            StatusBarParts.fill(rect, radius: Metrics.chipRadius, Metrics.chip.color())
            words.draw(in: CGRect(x: rect.minX + Metrics.chipPadding, y: rect.minY, width: words.width, height: rect.height))
        }
    }

    /// `text-[12.5px] font-semibold tabular-nums tracking-[-0.01em]`; a diff in the screen's green and red.
    static func value(_ item: StatusBarItem, color: RGB, _ tokens: StyleTokens) -> StatusBarPart {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: StatusBarParts.font(tokens, Metrics.valueSize, .semibold), .kern: Metrics.valueSize * Metrics.tracking,
        ]
        func words(_ string: String, _ color: RGB) -> NSAttributedString {
            NSAttributedString(string: string, attributes: attributes.merging([.foregroundColor: color.color()]) { $1 })
        }
        let text: NSAttributedString
        if let diff = item.diff {
            let joined = NSMutableAttributedString(attributedString: words("+\(diff.added)", Metrics.ok))
            joined.append(words(" ", color))
            joined.append(words("\u{2212}\(diff.removed)", Metrics.error))
            text = joined
        } else {
            text = words(item.text, color)
        }
        var part = StatusBarPart.text(text)
        part.isValue = true
        return part
    }

    enum Metrics {
        /// `h-[30px]`, the cells the whole height.
        static let height: CGFloat = 30
        /// The screen's palette: the ground `#0B0B0C`, the hairlines `#1E1E21`.
        static let ground = RGB(red: 0x0b, green: 0x0b, blue: 0x0c)
        static let hairline = RGB(red: 0x1e, green: 0x1e, blue: 0x21)
        static let line: CGFloat = 1
        /// The states: plain `#4A4A4F`, good `#3DDC84`, running `#A970FF`, wait `#FFD43B`, wrong `#FF5A52`.
        static let plain = RGB(red: 0x4a, green: 0x4a, blue: 0x4f)
        static let ok = RGB(red: 0x3d, green: 0xdc, blue: 0x84)
        static let busy = RGB(red: 0xa9, green: 0x70, blue: 0xff)
        static let warn = RGB(red: 0xff, green: 0xd4, blue: 0x3b)
        static let error = RGB(red: 0xff, green: 0x5a, blue: 0x52)
        /// A plain value `#F4F4F6`.
        static let figure = RGB(red: 0xf4, green: 0xf4, blue: 0xf6)
        /// A cell: `gap-2 pl-3 pr-3`, white at 0.05 under the pointer and 0.08 while pressed or open.
        static let gap: CGFloat = 8
        static let paddingX: CGFloat = 12
        static let white = RGB(red: 0xff, green: 0xff, blue: 0xff)
        static let hoverAlpha = 0.05
        static let activeAlpha = 0.08
        /// The strip: 3 wide, 5 from the top and the bottom, its right corners 2.
        static let strip: CGFloat = 3
        static let stripInset: CGFloat = 5
        static let stripRadius: CGFloat = 2
        /// The label: 10 points, 15 high, 4 of room each side, corners 3, `#1C1C1F` under `#8E8E96`.
        static let chipSize: CGFloat = 10
        static let chipHeight: CGFloat = 15
        static let chipPadding: CGFloat = 4
        static let chipRadius: CGFloat = 3
        static let chip = RGB(red: 0x1c, green: 0x1c, blue: 0x1f)
        static let chipText = RGB(red: 0x8e, green: 0x8e, blue: 0x96)
        /// The value: 12.5 points, -0.01 em apart.
        static let valueSize: CGFloat = 12.5
        static let tracking: CGFloat = -0.01
        /// A share: five steps `h-[9px] w-[3px] rounded-[1px]`, `gap-[2px]`, each lit past its fifth; off `#2A2A2E`.
        static let stepWidth: CGFloat = 3
        static let stepHeight: CGFloat = 9
        static let stepGap: CGFloat = 2
        static let stepRadius: CGFloat = 1
        static let off = RGB(red: 0x2a, green: 0x2a, blue: 0x2e)
    }
}
