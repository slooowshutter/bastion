import AppKit
import PitwallKit

// Part 22, card A2203 (CONTRACTS-22.md section 2.3). The look "Instrument"
// (testing-ui/app/variants/statusbar/v10-instrument.tsx): a cluster of
// gauges read in a glance. Two lines: the name small above, the value
// below. A state shows as a short colored bar before the name, a share as a
// thin bar after the value.

struct InstrumentBar: StatusBarDrawing {
    let style = StatusBarStyle(id: "instrument", name: "Instrument", note: "Two lines: a name above each value")

    func height(_ context: StatusBarContext) -> CGFloat { Metrics.height }

    /// `px-1.5 py-[3px]`.
    func content(of bounds: CGRect, _ context: StatusBarContext) -> CGRect {
        bounds.insetBy(dx: Metrics.paddingX, dy: Metrics.paddingY)
    }

    func drawBar(in bounds: CGRect, items: [StatusBarItem], _ context: StatusBarContext) {
        context.tokens.window.color().setFill()
        bounds.fill()
        StatusBarParts.topLine(bounds, context.tokens)
    }

    func cell(_ item: StatusBarItem, _ place: StatusBarPlace, _ context: StatusBarContext) -> StatusBarCell {
        let tokens = context.tokens
        let tone = StatusBarLook.tone(item.tone, tokens)
        let plain = item.tone == .plain
        var name: [StatusBarPart] = []
        if !plain {
            name.append(
                .drawn(CGSize(width: Metrics.markWidth, height: Metrics.markHeight)) { rect in
                    StatusBarParts.fill(rect, radius: rect.width / 2, tone.color())
                })
        }
        name.append(.text(item.short, font: StatusBarParts.font(tokens, Metrics.nameSize), color: tokens.soft.color(), lineHeight: Metrics.nameSize))
        let color = plain ? tokens.text : RGB.mix(tone, tokens.text, Metrics.valueShare)
        var value: [StatusBarPart] = [
            .value(
                item, font: StatusBarParts.font(tokens, Metrics.valueSize, .medium), color: color.color(), quiet: false, tokens: tokens,
                lineHeight: Metrics.valueSize)
        ]
        if let meter = item.meter {
            value.append(
                .meter(
                    meter, width: Metrics.meterWidth, height: Metrics.meterHeight, color: (plain ? tokens.text : tone).color(),
                    track: tokens.text.color(Metrics.trackAlpha)))
        }
        return StatusBarCell(
            parts: [.column([.row(name, gap: Metrics.nameGap), .row(value, gap: Metrics.valueGap)], gap: Metrics.lineGap)],
            leading: Metrics.itemPaddingX, trailing: Metrics.itemPaddingX,
            under: { bounds in StatusBarParts.wash(place, tokens, in: bounds, radius: Metrics.radius) })
    }

    enum Metrics {
        /// `h-[40px] px-1.5 py-[3px]`, the gauges the whole height left.
        static let height: CGFloat = 40
        static let paddingX: CGFloat = 6
        static let paddingY: CGFloat = 3
        /// A gauge: `gap-[3px] rounded-[8px] px-3`.
        static let lineGap: CGFloat = 3
        static let radius: CGFloat = 8
        static let itemPaddingX: CGFloat = 12
        /// The name: `gap-1.5 text-[10.5px] leading-none`, after a state's mark `h-[7px] w-[2px]`.
        static let nameSize: CGFloat = 10.5
        static let nameGap: CGFloat = 6
        static let markWidth: CGFloat = 2
        static let markHeight: CGFloat = 7
        /// The value: `gap-2 text-[12.5px] font-medium leading-none`, a state's at 70 percent over the text;
        /// a share's `MeterBar` 28 by 3 on the text at 12 percent.
        static let valueSize: CGFloat = 12.5
        static let valueGap: CGFloat = 8
        static let valueShare = 0.7
        static let meterWidth: CGFloat = 28
        static let meterHeight: CGFloat = 3
        static let trackAlpha = 0.12
    }
}
