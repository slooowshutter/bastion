import AppKit
import BastionKit

/// Part 22, card A2202. The sizes of the Notion shape's edge, theme-explorer.css 20-29: `height: 2px`, `border-radius: 2px`,
/// and `inset: auto 6px …`, in from each side of the tab.
enum NotionTabMetrics {
    static let edge: CGFloat = 2
    static let edgeRadius: CGFloat = 2
    static let edgeInset: CGFloat = 6
}

/// Draws one tab, in its group's bar or following the pointer, in the shape
/// of the theme (`ShapeSpec`): its fill (`ActiveTabFill`) and the line that
/// marks it in front (`TabEdge`).
@MainActor
struct DockTabArt {
    let tokens: StyleTokens

    private func title(_ panel: DockPanel, lit: Bool) -> NSAttributedString {
        let font = panel.monospaced ? tokens.monoFont(DockMetrics.monoTabFont) : tokens.font(DockMetrics.tabFont)
        return NSAttributedString(string: panel.title, attributes: [.font: font, .foregroundColor: (lit ? tokens.text : tokens.soft).color()])
    }

    /// Card A941. The tabs whose aside is a count, which "Counts on tabs" (Settings, Appearance) shows or not: the
    /// changed files and the passed checks. A terminal keeps its machine's name.
    static let counted: Set<String> = [DockReviewHost.panelID(.changes), DockReviewHost.panelID(.checks)]

    private func aside(_ panel: DockPanel) -> NSAttributedString? {
        guard let aside = panel.aside, AppearanceSettings.current.tabCounts || !Self.counted.contains(panel.id) else { return nil }
        // `tabular-nums`: a count that changes keeps its width.
        let font = NSFont.monospacedDigitSystemFont(ofSize: DockMetrics.asideFont, weight: .regular)
        return NSAttributedString(string: aside, attributes: [.font: font, .foregroundColor: tokens.soft.color()])
    }

    /// Only the tab in front keeps room for its close button, as the web
    /// does: a hovered tab shows it over the end of its title, and over the
    /// mark of its chat's state.
    func width(of panel: DockPanel, front: Bool) -> CGFloat {
        if panel.isProjectTab { return DockMetrics.tabPadding * 2 + DockMetrics.plusGlyph }
        if Quiet.on { return quietWidth(of: panel) }
        var width = DockMetrics.tabPadding * 2 + ceil(title(panel, lit: true).size().width)
        if panel.glyph != nil { width += DockMetrics.fileGlyph + DockMetrics.tabSpacing }
        if let aside = aside(panel) { width += DockMetrics.tabSpacing - DockMetrics.asideTuck + ceil(aside.size().width) }
        if let side = markSide(panel) { width += DockMetrics.tabSpacing + side }
        return front ? width + DockMetrics.tabSpacing + DockMetrics.closeButton - DockMetrics.closeOverlap : width
    }

    /// Card A925. The side of the mark of a chat's state, the web's
    /// `StateMark` (297): the arc of an agent at work, else a dot. `nil`:
    /// no mark.
    private func markSide(_ panel: DockPanel) -> CGFloat? {
        switch panel.mark {
        case nil, .idle?: nil
        case .working?: Theme.List.arc
        case .needsYou?, .error?, .unread?: Quiet.on ? Quiet.dot : Theme.List.dot
        }
    }

    // MARK: The quiet design

    /// A tab is never wider than this: a longer title dissolves at its end.
    private static let quietMaxWidth: CGFloat = 220

    /// The quiet design. The state's mark comes first, then the glyph, the title and its count. No room is
    /// kept for the close button: it shows over the end of the title, under the pointer only.
    private func quietWidth(of panel: DockPanel) -> CGFloat {
        var width = DockMetrics.tabPadding * 2 + ceil(title(panel, lit: true).size().width)
        if let side = markSide(panel) { width += side + DockMetrics.tabSpacing }
        if panel.glyph != nil { width += DockMetrics.fileGlyph + DockMetrics.branchSpacing }
        if let aside = aside(panel) { width += DockMetrics.branchSpacing + ceil(aside.size().width) }
        return min(width, Self.quietMaxWidth)
    }

    private func drawQuiet(_ panel: DockPanel, in rect: CGRect, front: Bool, hover: Bool, close: Bool, closeHover: Bool, surface: NSColor, turning: Bool) {
        let alpha: Double? = front ? QuietWash.selected : hover ? QuietWash.hover : nil
        if let alpha { QuietPaint.wash(rect, alpha: alpha) }
        let ground = alpha.map { QuietPaint.ground(surface, wash: $0) } ?? surface
        var x = rect.minX + DockMetrics.tabPadding
        if let mark = panel.mark, let box = markRect(of: panel, in: rect) {
            if mark == .working {
                if !turning { DockTabSpinner.drawStill(in: box, color: Quiet.run) }
            } else if let color = Quiet.color(of: mark) {
                QuietPaint.dot(color, in: box)
            }
            x = box.maxX + DockMetrics.tabSpacing
        }
        if let glyph = panel.glyph {
            let box = CGRect(x: x, y: (rect.midY - DockMetrics.fileGlyph / 2).rounded(), width: DockMetrics.fileGlyph, height: DockMetrics.fileGlyph)
            if let path = panel.filePath {
                ReviewGlyph.file(path).draw(in: box, size: DockMetrics.fileGlyph, stroke: DockMetrics.fileGlyphStroke, color: tokens.soft.color())
            } else {
                glyph.draw(in: box, size: DockMetrics.fileGlyph, color: tokens.soft.color())
            }
            x = box.maxX + DockMetrics.branchSpacing
        }
        let button = closeRect(in: rect)
        let end = close ? button.minX - 2 : rect.maxX - DockMetrics.tabPadding
        let line = NSMutableAttributedString(attributedString: title(panel, lit: front || hover))
        if let aside = aside(panel) {
            line.append(NSAttributedString(string: " ", attributes: [.font: tokens.font(DockMetrics.asideFont), .kern: DockMetrics.branchSpacing - 3]))
            line.append(aside)
        }
        QuietPaint.line(line, in: CGRect(x: x, y: rect.minY, width: max(0, end - x), height: rect.height), ground: ground)
        guard close else { return }
        if closeHover { QuietPaint.wash(button, alpha: QuietWash.pressed, radius: 5) }
        DockGlyph.close.draw(in: button, size: DockMetrics.closeGlyph, color: (closeHover ? tokens.text : tokens.soft).color())
    }

    /// Card A925. Where the mark of a chat's state goes in the tab `rect`:
    /// `tabSpacing` after the title and its count, in the middle of the
    /// tab's height. `nil`: the tab has no mark.
    func markRect(of panel: DockPanel, in rect: CGRect) -> CGRect? {
        guard let side = markSide(panel) else { return nil }
        if Quiet.on { return CGRect(x: rect.minX + DockMetrics.tabPadding, y: rect.midY - side / 2, width: side, height: side) }
        var x = rect.minX + DockMetrics.tabPadding + ceil(title(panel, lit: true).size().width)
        if panel.glyph != nil { x += DockMetrics.fileGlyph + DockMetrics.tabSpacing }
        if let aside = aside(panel) { x += DockMetrics.tabSpacing - DockMetrics.asideTuck + ceil(aside.size().width) }
        return CGRect(x: x + DockMetrics.tabSpacing, y: rect.midY - side / 2, width: side, height: side)
    }

    func closeRect(in tab: CGRect) -> CGRect {
        let size = DockMetrics.closeButton
        return CGRect(x: tab.maxX - DockMetrics.tabPadding + DockMetrics.closeOverlap - size, y: (tab.midY - size / 2).rounded(), width: size, height: size)
    }
    /// `surface` is the color of the group's content, which a tab in front
    /// takes when its shape fills it so. `close` says if the close button
    /// shows, and `closeHover` if the pointer is on it. `turning`: the arc
    /// of an agent at work is a view over the tab (`DockTabSpinner`), so it
    /// is not drawn here. Part 22, card A2202: `groupInFront` false draws the Notion
    /// edge in the quiet text, as the web's group that is not active.
    func draw(
        _ panel: DockPanel, in rect: CGRect, front: Bool, hover: Bool, close: Bool, closeHover: Bool, surface: NSColor, turning: Bool = false,
        groupInFront: Bool = true, fixed: Bool = false
    ) {
        if (Quiet.on || fixed), !panel.isProjectTab {
            drawQuiet(panel, in: rect, front: front, hover: hover, close: close, closeHover: closeHover, surface: surface, turning: turning)
            return
        }
        let spec = tokens.spec
        let radius = tokens.corner(spec.tabRadius, height: rect.height)
        let shape = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        if front {
            switch spec.activeFill {
            case .raised:
                tokens.raised.color().setFill()
                shape.fill()
            case .surface:
                surface.setFill()
                shape.fill()
            case .clear:
                break
            }
            drawEdge(spec.edge, of: rect, radius: radius, groupInFront: groupInFront)
        } else if hover {
            // Notion's view tabs show a soft pill, the pressed wash, under the pointer (CONTRACTS-22.md 2.2).
            tokens.text.color(spec.edge == .notion ? tokens.pressAlpha : tokens.tintAlpha).setFill()
            shape.fill()
        }
        if panel.isProjectTab {
            let color = (front || hover ? tokens.text : tokens.soft).color()
            if let image = StatusBarParts.symbol("gearshape", size: DockMetrics.plusGlyph, weight: .regular) {
                StatusBarParts.tint(image, centredIn: rect, color: color)
            } else {
                PaletteGlyph.settings.draw(in: rect, size: DockMetrics.plusGlyph, color: color)
            }
            return
        }
        let button = closeRect(in: rect)
        NSGraphicsContext.saveGraphicsState()
        // The close button of a hovered tab covers the end of its title.
        if close, !front { CGRect(x: rect.minX, y: rect.minY, width: button.minX - rect.minX, height: rect.height).clip() }
        let text = title(panel, lit: front || hover)
        let textSize = text.size()
        var x = rect.minX + DockMetrics.tabPadding
        if let glyph = panel.glyph {
            // The web's `p.mute` for the glyph, as for the count.
            let box = CGRect(x: x, y: (rect.midY - DockMetrics.fileGlyph / 2).rounded(), width: DockMetrics.fileGlyph, height: DockMetrics.fileGlyph)
            if let path = panel.filePath {
                ReviewGlyph.file(path).draw(in: box, size: DockMetrics.fileGlyph, stroke: DockMetrics.fileGlyphStroke, color: tokens.soft.color())
            } else {
                glyph.draw(in: box, size: DockMetrics.fileGlyph, color: tokens.soft.color())
            }
            x += DockMetrics.fileGlyph + DockMetrics.tabSpacing
        }
        text.draw(at: CGPoint(x: x, y: (rect.midY - textSize.height / 2).rounded()))
        x += ceil(textSize.width)
        if let aside = aside(panel) {
            x += DockMetrics.tabSpacing - DockMetrics.asideTuck
            aside.draw(at: CGPoint(x: x, y: (rect.midY - aside.size().height / 2).rounded()))
        }
        if let mark = panel.mark, let box = markRect(of: panel, in: rect) {
            drawMark(mark, in: box, turning: turning)
        }
        NSGraphicsContext.restoreGraphicsState()
        guard close else { return }
        if closeHover {
            let corner = tokens.corner(spec.buttonRadius, height: button.height)
            tokens.text.color(tokens.pressAlpha).setFill()
            NSBezierPath(roundedRect: button, xRadius: corner, yRadius: corner).fill()
        }
        DockGlyph.close.draw(in: button, size: DockMetrics.closeGlyph, color: (closeHover ? tokens.text : tokens.soft).color())
    }


    /// Card A925. The web's `StateMark`: a dot of `Theme.List.dot`, apricot
    /// with its soft ring for a chat that needs the owner, red for an error,
    /// `text` for news; the arc of `Working` for an agent at work, standing
    /// still here (the tab that follows the pointer, a tab cut by the bar).
    private func drawMark(_ mark: AgentDot, in box: CGRect, turning: Bool) {
        let color: NSColor
        switch mark {
        case .idle:
            return
        case .working:
            if !turning { DockTabSpinner.drawStill(in: box, color: tokens.soft.color()) }
            return
        case .needsYou:
            color = Theme.Chat.approvalWarm
            color.withAlphaComponent(Theme.List.dotRingAlpha).setFill()
            NSBezierPath(ovalIn: box.insetBy(dx: -Theme.List.dotRing, dy: -Theme.List.dotRing)).fill()
        case .error:
            color = Theme.Color.del
        case .unread:
            color = tokens.text.color()
        }
        color.setFill()
        NSBezierPath(ovalIn: box).fill()
    }

    /// The line that marks the tab in front: the web's `shadow` of a shape,
    /// whose first item lies on top.
    private func drawEdge(_ edge: TabEdge, of rect: CGRect, radius: CGFloat, groupInFront: Bool) {
        let accent = tokens.accent.color()
        let line = tokens.lineColor
        let width = DockMetrics.line
        switch edge {
        case .none:
            return
        case .flush:
            // `inset 0 2px accent, inset 1px 0 line, inset -1px 0 line`.
            line.setFill()
            CGRect(x: rect.minX, y: rect.minY, width: width, height: rect.height).fill(using: .sourceOver)
            CGRect(x: rect.maxX - width, y: rect.minY, width: width, height: rect.height).fill(using: .sourceOver)
            accent.setFill()
            CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: DockMetrics.accentEdge).fill()
        case .framed:
            // `inset 0 0 0 1px line, inset 0 2px accent`: the outline over the accent.
            accent.setFill()
            CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: DockMetrics.accentEdge).fill()
            Depth.band(of: rect, radius: radius, inset: width, color: line)
        case .outline:
            Depth.band(of: rect, radius: radius, inset: width, color: line)
        case .underline:
            // `inset 0 -1px accent, 0 1px accent`: one line inside the tab's
            // foot and one under it, on the line of the bar.
            accent.setFill()
            CGRect(x: rect.minX, y: rect.maxY - width, width: rect.width, height: width * 2).fill()
        case .notion:
            // theme-explorer.css 20-32: `bottom: calc(-1 * margin-block)` puts the line under the tab's margin,
            // right on the line of the bar; the quiet text in a group that is not in front.
            let inset = NotionTabMetrics.edgeInset
            let line = CGRect(
                x: rect.minX + inset, y: rect.maxY + tokens.tabBlock - NotionTabMetrics.edge, width: max(0, rect.width - 2 * inset),
                height: NotionTabMetrics.edge)
            let corner = min(NotionTabMetrics.edgeRadius, line.height / 2)
            (groupInFront ? tokens.text : tokens.soft).color().setFill()
            NSBezierPath(roundedRect: line, xRadius: corner, yRadius: corner).fill()
        }
    }
}

/// The line icons of the dock, as Lucide draws them on a 24-point grid.
enum DockGlyph {
    case close, plus, branch
    /// Card A908. Lucide's `file-code`, before the title of a file's tab.
    case file
    /// Card A916. Lucide's `git-pull-request`, before "Create PR" and the
    /// number of a pull request in the title bar.
    case pullRequest
    /// Card A28c. Before the other steps of the action button of the title
    /// bar: Lucide's `git-commit-horizontal` ("Commit and push"),
    /// `arrow-up` ("Push"), `git-merge` ("Resolve conflicts", "Merge"),
    /// `circle-x` ("Fix checks") and `archive` ("Archive").
    case commit, push, merge, failed, archive
    /// Card A955. Lucide's `layout-dashboard`, before the title of the Dashboard's tab and in the "+".
    case dashboard, database, history

    @MainActor
    func draw(in box: CGRect, size: CGFloat, color: NSColor) {
        let scale = size / 24
        let origin = CGPoint(x: box.midX - size / 2, y: box.midY - size / 2)
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: origin.x + x * scale, y: origin.y + y * scale) }
        let path = NSBezierPath()
        switch self {
        case .close:
            path.move(to: at(18, 6))
            path.line(to: at(6, 18))
            path.move(to: at(6, 6))
            path.line(to: at(18, 18))
        case .plus:
            path.move(to: at(5, 12))
            path.line(to: at(19, 12))
            path.move(to: at(12, 5))
            path.line(to: at(12, 19))
        case .branch:
            // Lucide's `git-branch`, in a flipped view: `M15 6a9 9 0 0 0-9 9V3`
            // (a quarter circle from the side ring into the main line, then the
            // line up), and two rings of radius 3.
            let kappa: CGFloat = 0.5523
            path.move(to: at(15, 6))
            path.curve(to: at(6, 15), controlPoint1: at(15 - 9 * kappa, 6), controlPoint2: at(6, 15 - 9 * kappa))
            path.line(to: at(6, 3))
            path.appendOval(in: CGRect(origin: at(15, 3), size: CGSize(width: 6 * scale, height: 6 * scale)))
            path.appendOval(in: CGRect(origin: at(3, 15), size: CGSize(width: 6 * scale, height: 6 * scale)))
        case .file:
            // `M6 22a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h8 … l3.588 3.588A2.4 2.4 0 0 1 20 8v12a2 2 0 0 1-2 2z`:
            // the page with a folded corner, its corners of radius 2 as
            // quarter circles; the small rounds of the fold are left out.
            let round: CGFloat = 2 * 0.5523
            path.move(to: at(6, 22))
            path.curve(to: at(4, 20), controlPoint1: at(6 - round, 22), controlPoint2: at(4, 20 + round))
            path.line(to: at(4, 4))
            path.curve(to: at(6, 2), controlPoint1: at(4, 4 - round), controlPoint2: at(6 - round, 2))
            path.line(to: at(14, 2))
            path.line(to: at(20, 8))
            path.line(to: at(20, 20))
            path.curve(to: at(18, 22), controlPoint1: at(20, 20 + round), controlPoint2: at(18 + round, 22))
            path.close()
            // The fold, `M14 2v5a1 1 0 0 0 1 1h5`, and the two brackets.
            path.move(to: at(14, 2))
            path.line(to: at(14, 7))
            path.curve(to: at(15, 8), controlPoint1: at(14, 7 + round / 2), controlPoint2: at(15 - round / 2, 8))
            path.line(to: at(20, 8))
            path.move(to: at(10, 12.5))
            path.line(to: at(8, 15))
            path.line(to: at(10, 17.5))
            path.move(to: at(14, 12.5))
            path.line(to: at(16, 15))
            path.line(to: at(14, 17.5))
        case .pullRequest:
            // Two rings of radius 3 at (18, 18) and (6, 6), `M13 6h3a2 2 0 0
            // 1 2 2v7` from the top ring down to the bottom one, and the
            // line `M6 9v12` under the other.
            let ring = CGSize(width: 6 * scale, height: 6 * scale)
            path.appendOval(in: CGRect(origin: at(15, 15), size: ring))
            path.appendOval(in: CGRect(origin: at(3, 3), size: ring))
            let round: CGFloat = 2 * 0.5523
            path.move(to: at(13, 6))
            path.line(to: at(16, 6))
            path.curve(to: at(18, 8), controlPoint1: at(16 + round, 6), controlPoint2: at(18, 8 - round))
            path.line(to: at(18, 15))
            path.move(to: at(6, 9))
            path.line(to: at(6, 21))
        case .commit:
            // A ring of radius 3 at the middle, a line at each side.
            path.appendOval(in: CGRect(origin: at(9, 9), size: CGSize(width: 6 * scale, height: 6 * scale)))
            path.move(to: at(3, 12))
            path.line(to: at(9, 12))
            path.move(to: at(15, 12))
            path.line(to: at(21, 12))
        case .push:
            // `m5 12 7-7 7 7` and `M12 19V5`.
            path.move(to: at(5, 12))
            path.line(to: at(12, 5))
            path.line(to: at(19, 12))
            path.move(to: at(12, 19))
            path.line(to: at(12, 5))
        case .merge:
            // Rings of radius 3 at (18, 18) and (6, 6), and `M6 21V9a9 9 0 0 0 9 9`:
            // the line up, then a quarter circle around (15, 9) into the other ring.
            let ring = CGSize(width: 6 * scale, height: 6 * scale)
            path.appendOval(in: CGRect(origin: at(15, 15), size: ring))
            path.appendOval(in: CGRect(origin: at(3, 3), size: ring))
            let kappa: CGFloat = 0.5523
            path.move(to: at(6, 21))
            path.line(to: at(6, 9))
            path.curve(to: at(15, 18), controlPoint1: at(6, 9 + 9 * kappa), controlPoint2: at(15 - 9 * kappa, 18))
        case .failed:
            // A circle of radius 10 and a cross in it.
            path.appendOval(in: CGRect(origin: at(2, 2), size: CGSize(width: 20 * scale, height: 20 * scale)))
            path.move(to: at(15, 9))
            path.line(to: at(9, 15))
            path.move(to: at(9, 9))
            path.line(to: at(15, 15))
        case .archive:
            // The lid (20 by 5, `rx` 1), the box under it with corners of 2, and its handle.
            path.appendRoundedRect(CGRect(origin: at(2, 3), size: CGSize(width: 20 * scale, height: 5 * scale)), xRadius: scale, yRadius: scale)
            let round: CGFloat = 2 * 0.5523
            path.move(to: at(4, 8))
            path.line(to: at(4, 19))
            path.curve(to: at(6, 21), controlPoint1: at(4, 19 + round), controlPoint2: at(6 - round, 21))
            path.line(to: at(18, 21))
            path.curve(to: at(20, 19), controlPoint1: at(18 + round, 21), controlPoint2: at(20, 19 + round))
            path.line(to: at(20, 8))
            path.move(to: at(10, 12))
            path.line(to: at(14, 12))
        case .history:
            path.appendArc(withCenter: at(12, 12), radius: 9 * scale, startAngle: 160, endAngle: -168, clockwise: true)
            path.move(to: at(3, 4))
            path.line(to: at(3, 10))
            path.line(to: at(9, 10))
            path.move(to: at(12, 7))
            path.line(to: at(12, 12))
            path.line(to: at(16, 14))
        case .database:
            path.appendOval(in: CGRect(origin: at(3, 2), size: CGSize(width: 18 * scale, height: 6 * scale)))
            for y in [12.0, 19.0] {
                path.move(to: at(3, y))
                path.curve(to: at(21, y), controlPoint1: at(3, y + 4), controlPoint2: at(21, y + 4))
            }
            for x in [3.0, 21.0] {
                path.move(to: at(x, 5))
                path.line(to: at(x, 19))
            }
        case .dashboard:
            // Four rounded rectangles: 7 by 9 and 7 by 5 at the left, 7 by 5 and 7 by 9 at the right (`rx` 1).
            for (x, y, w, h) in [(3.0, 3.0, 7.0, 9.0), (14.0, 3.0, 7.0, 5.0), (14.0, 12.0, 7.0, 9.0), (3.0, 16.0, 7.0, 5.0)] {
                let rect = CGRect(origin: at(x, y), size: CGSize(width: w * scale, height: h * scale))
                path.appendRoundedRect(rect, xRadius: scale, yRadius: scale)
            }
        }
        path.lineWidth = (self == .file ? DockMetrics.fileGlyphStroke : DockMetrics.iconStroke) * scale
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        color.setStroke()
        path.stroke()
    }
}
