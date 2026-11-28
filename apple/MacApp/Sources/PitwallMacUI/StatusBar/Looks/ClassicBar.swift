import AppKit
import PitwallKit

// Part 22, card A2203 (CONTRACTS-22.md section 2.3). The look "Classic"
// (testing-ui/app/variants/statusbar/v01-classic.tsx), as card A932 drew it:
// the bar of VS Code, the accent end to end, dark words on it, the Mac on a
// darker block at the left edge, a warning on its own darker plate. Its
// values are card A932's, in `StatusBarLook`.

struct ClassicBar: StatusBarDrawing {
    let style = StatusBarCatalog.styles[0]

    func height(_ context: StatusBarContext) -> CGFloat { StatusBarLook.height }

    func edge(left: [StatusBarItem], right: [StatusBarItem]) -> StatusBarItem.ID? {
        left.first?.id == .host ? .host : nil
    }

    func drawBar(in bounds: CGRect, items: [StatusBarItem], _ context: StatusBarContext) {
        StatusBarLook.background.setFill()
        bounds.fill()
    }

    func cell(_ item: StatusBarItem, _ place: StatusBarPlace, _ context: StatusBarContext) -> StatusBarCell {
        let ink = StatusBarLook.ink
        let text = NSAttributedString(string: item.text, attributes: [.font: StatusBarLook.font(loud: item.isLoud), .foregroundColor: ink])
        var words = StatusBarPart.text(text)
        words.isValue = true
        let padding = place.isEdge ? StatusBarLook.edgePaddingX : StatusBarLook.paddingX
        return StatusBarCell(
            parts: [.icon(item.id, box: StatusBarLook.icon, stroke: Metrics.stroke, color: ink), words], gap: StatusBarLook.gap, leading: padding,
            trailing: padding,
            under: { bounds in
                let shade = StatusBarLook.shade
                if place.isEdge {
                    shade.color(StatusBarLook.edgeAlpha).setFill()
                    bounds.fill(using: .sourceOver)
                } else if item.isLoud {
                    shade.color(StatusBarLook.plateAlpha).setFill()
                    bounds.fill(using: .sourceOver)
                }
                if place.active || place.lit {
                    shade.color(place.active ? StatusBarLook.pressedAlpha : StatusBarLook.hoverAlpha).setFill()
                    bounds.fill(using: .sourceOver)
                }
            })
    }

    enum Metrics {
        /// `strokeWidth={1.9}`: `StatusBarLook.symbolWeight`.
        static let stroke: CGFloat = 1.9
    }
}
