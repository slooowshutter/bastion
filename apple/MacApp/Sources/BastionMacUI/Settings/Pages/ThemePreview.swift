import AppKit
import BastionKit
import SwiftUI

// Card A906. The window in small at the top of the Theme page, and the
// drawing of each theme on its card, as the web draws them (v11-palette.tsx:
// `ThemePreview`, `ThemeSwatch`). Pictures from the tokens, not the real dock.

/// Part 22, card A2202. The Notion shape's `shadow` (theme-explorer.tsx 82), `inset 0 -2px` in the text color, which the
/// web's window in small draws as it is, in the corners of the tab.
private enum NotionPreviewMetrics {
    static let edge: CGFloat = 2
}

/// The band of an inset shadow with no blur: the shape less itself moved by `offset` and shrunk by `inset`.
private struct InsetBand: Shape {
    let radius: CGFloat
    let offset: CGSize
    let inset: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path(roundedRect: rect, cornerRadius: radius)
        let inner = rect.offsetBy(dx: offset.width, dy: offset.height).insetBy(dx: inset, dy: inset)
        path.addPath(Path(roundedRect: inner, cornerRadius: max(0, radius - inset)))
        return path
    }
}

extension View {
    /// The shadows of the tokens on a rounded rectangle filled with `fill`, as CSS `box-shadow` draws them:
    /// the outer ones cast by the shape (a spread grows or shrinks it), the inset ones as bands inside it.
    func depth(_ shadows: [Shadow], radius: CGFloat, fill: Color) -> some View {
        background {
            ZStack {
                ForEach(Array(shadows.enumerated()), id: \.offset) { _, shadow in
                    if !shadow.inset {
                        RoundedRectangle(cornerRadius: max(0, radius + shadow.spread))
                            .fill(fill)
                            .padding(-shadow.spread)
                            .shadow(color: Color(shadow.color, alpha: shadow.alpha), radius: shadow.blur / 2, x: shadow.x, y: shadow.y)
                    }
                }
            }
        }
        .overlay {
            ZStack {
                ForEach(Array(shadows.enumerated()), id: \.offset) { _, shadow in
                    if shadow.inset {
                        InsetBand(radius: radius, offset: CGSize(width: shadow.x, height: shadow.y), inset: shadow.spread)
                            .fill(Color(shadow.color, alpha: shadow.alpha), style: FillStyle(eoFill: true))
                            .clipShape(RoundedRectangle(cornerRadius: radius))
                    }
                }
            }
            .allowsHitTesting(false)
        }
    }
}

/// The sample of the preview's code file: the web's `tokenSample`, each run with its kind as the web's Vitesse Dark
/// colors it, drawn in the code colors in front (card A2208), so a preset or a color of a role shows here at once.
private enum CodeSample {
    /// What colors a run: plain text, a function's name, or a kind of code.
    enum Ink {
        case plain, function, addition
        case kind(CodeKind)
    }

    static let lines: [[(String, Ink)]] = {
        let (t, f) = (Ink.plain, Ink.function)
        let (k, s, n, p) = (Ink.kind(.keyword), Ink.kind(.storage), Ink.kind(.variable), Ink.kind(.punctuation))
        let (y, r, d, c, q) = (Ink.kind(.type), Ink.kind(.property), Ink.kind(.number), Ink.kind(.constant), Ink.kind(.string))
        // `+` is Vitesse's operator color, which is the color of `const`.
        return [
            [("// Ties share a place: 1, 1, 3.", Ink.kind(.comment))],
            [
                ("export", k), (" ", t), ("function", s), (" ", t), ("competitionRank", f), ("(", p), ("value", n), (":", p), (" ", t), ("number", y),
                (",", p), (" ", t), ("values", n), (":", p), (" ", t), ("number", y), ("[])", p), (" ", t), ("{", p),
            ],
            [
                ("    ", t), ("const", s), (" ", t), ("above", n), (" ", t), ("=", p), (" ", t), ("values", n), (".", p), ("filter", f), ("((", p),
                ("other", n), (")", p), (" ", t), ("=>", p), (" ", t), ("other", n), (" ", t), (">", p), (" ", t), ("value", n), (");", p),
            ],
            [
                ("    ", t), ("return", k), (" ", t), ("{", p), (" ", t), ("rank", r), (":", p), (" ", t), ("above", n), (".", p), ("length", r),
                (" ", t), ("+", .addition), (" ", t), ("1", d), (",", p), (" ", t), ("tied", r), (":", p), (" ", t), ("true", c), (",", p), (" ", t),
                ("label", r), (":", p), (" ", t), ("\"tie\"", q), (" ", t), ("};", p),
            ],
            [("}", p)],
        ]
    }()

    static func text(_ line: [(String, Ink)], _ code: CodeColors) -> Text {
        line.reduce(Text("")) { sum, part in
            let color: RGB
            switch part.1 {
            case .plain: color = code[CodeRole.text]
            case .function: color = code[CodeRole.functions]
            case .addition: color = code.custom[.operators] ?? code[CodeKind.storage]
            case .kind(let kind): color = code[kind]
            }
            return sum + Text(part.0).foregroundStyle(Color(color))
        }
    }
}

/// The window as the theme in front draws it, small: the title bar with the three lights, then Workspaces,
/// a code file and Changes, in the current split, gap or line, corners, depth and colors.
struct ThemePreview: View {
    let tokens: StyleTokens

    private var flush: Bool { tokens.split == .line }
    private var radius: CGFloat { tokens.panelRadius }
    /// Line numbers and quiet dots: the quiet text over the panels' color.
    private var faint: Color { Color(RGB.mix(tokens.soft, tokens.sheet, SettingsMetrics.previewFaintShare)) }

    var body: some View {
        VStack(spacing: 0) {
            titleBar
            HStack(spacing: flush ? 0 : tokens.gap) {
                panel(first: true, work: false) {
                    tabs(["Workspaces"], work: false)
                    list(["Standings tie-break", "Conductor IDE", "Strava TOS"]) { name, on in
                        Circle().fill(on ? Color(tokens.accent) : faint)
                            .frame(width: SettingsMetrics.previewDot, height: SettingsMetrics.previewDot)
                        // Cut by the panel, as the web's, rather than shortened.
                        Text(name).lineLimit(1).fixedSize()
                    }
                }
                .frame(width: SettingsMetrics.previewSide)
                panel(first: false, work: true) {
                    tabs(["rank.ts", "Review before merge"], work: true)
                    code
                }
                .frame(minWidth: 0, maxWidth: .infinity)
                panel(first: false, work: false) {
                    tabs(["Changes", "Files"], work: false)
                    list(["rank.ts", "rank.test.ts", "route.ts"]) { name, _ in
                        let counts = ["rank.ts": ("+7", "−2"), "rank.test.ts": ("+18", "−0"), "route.ts": ("+1", "−0")][name] ?? ("", "")
                        Text(name).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        Text(counts.0).monospacedDigit().foregroundStyle(Color(SettingsMetrics.added))
                        Text(counts.1).monospacedDigit().foregroundStyle(Color(SettingsMetrics.removed))
                    }
                }
                .frame(width: SettingsMetrics.previewTools)
            }
            .padding(.horizontal, flush ? 0 : tokens.gap)
            .padding(.bottom, flush ? 0 : tokens.gap)
            .padding(.top, flush ? SettingsMetrics.line : 0)
            .overlay(alignment: .top) {
                if flush { Rectangle().fill(tokens.lineShade).frame(height: SettingsMetrics.line) }
            }
            .frame(height: SettingsMetrics.previewBody)
        }
        .background(Color(tokens.window))
        .clipShape(RoundedRectangle(cornerRadius: SettingsMetrics.previewRadius))
        .ring(Color(SettingsMetrics.white, alpha: SettingsMetrics.previewRingAlpha), width: SettingsMetrics.line, radius: SettingsMetrics.previewRadius)
        .background {
            RoundedRectangle(cornerRadius: SettingsMetrics.previewRadius + SettingsMetrics.previewShadowSpread)
                .fill(Color(tokens.window))
                .padding(-SettingsMetrics.previewShadowSpread)
                .shadow(
                    color: Color(SettingsMetrics.black, alpha: SettingsMetrics.previewShadowAlpha), radius: SettingsMetrics.previewShadowBlur / 2,
                    y: SettingsMetrics.previewShadowY)
        }
        .accessibilityHidden(true)
    }

    private var titleBar: some View {
        HStack(spacing: SettingsMetrics.previewLightsSpacing) {
            ForEach(Array(DockMetrics.lights.enumerated()), id: \.offset) { _, light in
                Circle().fill(Color(light)).frame(width: SettingsMetrics.previewLights, height: SettingsMetrics.previewLights)
            }
            Text("Standings tie-break")
                .font(tokens.ui(SettingsMetrics.previewTitleFont, .semibold))
                .foregroundStyle(Color(tokens.text))
                .padding(.leading, SettingsMetrics.previewTitleLead)
            Text("bern/standings-tie-break")
                .font(tokens.ui(SettingsMetrics.previewBranchFont))
                .foregroundStyle(Color(tokens.soft))
            Spacer(minLength: 0)
        }
        .lineLimit(1)
        .padding(.horizontal, SettingsMetrics.previewLightsLead)
        .frame(height: SettingsMetrics.previewTitleBar)
    }

    /// A group: the frame's color, or the work's for the code. Apart, it floats on the window with its outline
    /// and its depth; flush, a line parts it from the one on its left.
    private func panel<Content: View>(first: Bool, work: Bool, @ViewBuilder content: () -> Content) -> some View {
        let fill = Color(work ? tokens.work : tokens.frame)
        let shape = RoundedRectangle(cornerRadius: radius)
        return VStack(alignment: .leading, spacing: 0, content: content)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(fill)
            .clipShape(shape)
            .overlay(alignment: .leading) {
                if flush && !first { Rectangle().fill(tokens.lineShade).frame(width: SettingsMetrics.line) }
            }
            .overlay {
                if !flush { shape.strokeBorder(tokens.lineShade, lineWidth: SettingsMetrics.line) }
            }
            .depth(flush ? [] : tokens.panelShadow, radius: radius, fill: fill)
    }

    /// A tab bar at `previewBarShare` of the theme's, with the first tab in front as the shape draws it.
    private func tabs(_ names: [String], work: Bool) -> some View {
        let bar = tokens.tabBar * SettingsMetrics.previewBarShare
        let block = max(0, min(tokens.spec.tabMarginBlock * SettingsMetrics.previewMarginShare, (bar - SettingsMetrics.previewTabMinimum) / 2))
        let fill: Color =
            tokens.fillsTab
            ? Color(work ? tokens.work : tokens.frame)
            : (tokens.spec.activeFill == .clear ? .clear : Color(tokens.raised))
        return HStack(spacing: 0) {
            ForEach(Array(names.enumerated()), id: \.offset) { index, name in
                let front = index == 0
                let height = bar - SettingsMetrics.line - 2 * block
                Text(name)
                    .font(tokens.ui(SettingsMetrics.previewTabFont))
                    .foregroundStyle(Color(front ? tokens.text : tokens.soft))
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, SettingsMetrics.previewTabPadding)
                    .frame(height: height)
                    .background {
                        if front { tabShape(height: height).fill(fill) }
                    }
                    .overlay {
                        if front { edge(height: height) }
                    }
                    .padding(.vertical, block)
                    .padding(.horizontal, tokens.spec.tabMarginInline)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, radius / 2)
        .padding(.bottom, SettingsMetrics.line)
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: bar, maxHeight: bar, alignment: .topLeading)
        // The line under the tabs is under the tab in front too: an underline sits on it.
        .background(alignment: .bottom) {
            ZStack(alignment: .bottom) {
                Color(tokens.frame)
                Rectangle().fill(tokens.tabLine ? tokens.lineShade : .clear).frame(height: SettingsMetrics.line)
            }
        }
    }

    private func tabShape(height: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: tokens.corner(tokens.spec.tabRadius, height: height))
    }

    /// The line that marks the tab in front: the shape's `edge`.
    @ViewBuilder private func edge(height: CGFloat) -> some View {
        let accent = Color(tokens.accent)
        switch tokens.spec.edge {
        case .flush:
            ZStack {
                VStack { Rectangle().fill(accent).frame(height: DockMetrics.accentEdge); Spacer(minLength: 0) }
                HStack {
                    Rectangle().fill(tokens.lineShade).frame(width: SettingsMetrics.line)
                    Spacer(minLength: 0)
                    Rectangle().fill(tokens.lineShade).frame(width: SettingsMetrics.line)
                }
            }
        case .framed:
            ZStack {
                tabShape(height: height).strokeBorder(tokens.lineShade, lineWidth: SettingsMetrics.line)
                VStack { Rectangle().fill(accent).frame(height: DockMetrics.accentEdge); Spacer(minLength: 0) }
            }
        case .outline:
            tabShape(height: height).strokeBorder(tokens.lineShade, lineWidth: SettingsMetrics.line)
        case .underline:
            // One point inside the tab and one under it, on the line of the bar.
            VStack {
                Spacer(minLength: 0)
                Rectangle().fill(accent).frame(height: 2 * SettingsMetrics.line).offset(y: SettingsMetrics.line)
            }
        case .notion:
            // The band of `inset 0 -2px text` in the tab's round corners, as the web's preview draws it.
            InsetBand(radius: tokens.corner(tokens.spec.tabRadius, height: height), offset: CGSize(width: 0, height: -NotionPreviewMetrics.edge), inset: 0)
                .fill(Color(tokens.text), style: FillStyle(eoFill: true))
                .clipShape(tabShape(height: height))
        case .none:
            EmptyView()
        }
    }

    /// Three rows, the first one selected.
    private func list<Row: View>(_ names: [String], @ViewBuilder row: @escaping (String, Bool) -> Row) -> some View {
        VStack(alignment: .leading, spacing: SettingsMetrics.previewListSpacing) {
            ForEach(Array(names.enumerated()), id: \.offset) { index, name in
                HStack(spacing: SettingsMetrics.previewRowSpacing) { row(name, index == 0) }
                    .font(tokens.ui(SettingsMetrics.previewListFont))
                    .foregroundStyle(Color(index == 0 ? tokens.text : tokens.soft))
                    .padding(.horizontal, SettingsMetrics.previewRowPadding)
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: SettingsMetrics.previewRow, maxHeight: SettingsMetrics.previewRow, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: SettingsMetrics.previewRowRadius).fill(index == 0 ? tokens.pressShade : .clear))
            }
        }
        .padding(.horizontal, SettingsMetrics.previewListInset)
        .padding(.top, SettingsMetrics.previewListTop)
    }

    private var code: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(CodeSample.lines.enumerated()), id: \.offset) { index, line in
                HStack(spacing: 0) {
                    Text("\(index + 1)")
                        .foregroundStyle(faint)
                        .padding(.trailing, SettingsMetrics.previewGutterPadding)
                        .frame(width: SettingsMetrics.previewGutter, alignment: .trailing)
                    CodeSample.text(line, tokens.code).fixedSize()
                }
                .frame(height: SettingsMetrics.previewCodeLeading)
            }
        }
        .font(tokens.mono(SettingsMetrics.previewCodeFont))
        .lineLimit(1)
        .padding(.top, SettingsMetrics.previewCodeTop)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .clipped()
    }
}

/// A theme as a small window on its card: its colors, how its panels meet, and the tab in front.
struct ThemeSwatch: View {
    let look: ThemeLook

    var body: some View {
        let tokens = StyleTokens(look)
        let colors = look.colors
        let flush = look.split == .line
        let line = look.line.map { Color($0) } ?? Color(colors.text, alpha: SettingsMetrics.swatchLineAlpha)
        let radius = flush ? 0 : min(look.radius * SettingsMetrics.swatchCornerShare, SettingsMetrics.swatchCornerMost)
        let gap = SettingsMetrics.swatchGap
        GeometryReader { box in
            let inner = box.size.width - (flush ? 0 : 2 * gap)
            let side = inner * SettingsMetrics.swatchSideShare
            let work = inner - side - (flush ? SettingsMetrics.line : gap)
            HStack(alignment: .top, spacing: flush ? SettingsMetrics.line : gap) {
                // The frame on the left steps back.
                VStack(alignment: .leading, spacing: SettingsMetrics.swatchBarSpacing) {
                    let room = side - 2 * SettingsMetrics.swatchSidePadding
                    bar(room * SettingsMetrics.swatchSideBars[0], Color(colors.text))
                    bar(room * SettingsMetrics.swatchSideBars[1], Color(colors.soft))
                    bar(room * SettingsMetrics.swatchSideBars[2], Color(colors.soft))
                }
                .padding(.horizontal, SettingsMetrics.swatchSidePadding)
                .padding(.top, SettingsMetrics.swatchSideTop)
                .frame(width: side, alignment: .topLeading)
                .frame(maxHeight: .infinity, alignment: .top)
                .background(RoundedRectangle(cornerRadius: radius).fill(Color(tokens.frame)))
                .overlay {
                    if !flush { RoundedRectangle(cornerRadius: radius).strokeBorder(line, lineWidth: SettingsMetrics.line) }
                }
                .overlay(alignment: .trailing) {
                    if flush { Rectangle().fill(line).frame(width: SettingsMetrics.line).offset(x: SettingsMetrics.line) }
                }
                // The work on the right is lit, under a tab bar in the frame's color.
                VStack(alignment: .leading, spacing: 0) {
                    tabBar(width: work, look: look, tokens: tokens, line: line)
                    VStack(alignment: .leading, spacing: SettingsMetrics.swatchBarSpacing) {
                        let room = work - 2 * SettingsMetrics.swatchWorkPadding
                        bar(room * SettingsMetrics.swatchWorkBars[0], Color(colors.accent))
                        bar(room * SettingsMetrics.swatchWorkBars[1], Color(colors.soft))
                    }
                    .padding(.horizontal, SettingsMetrics.swatchWorkPadding)
                    .padding(.top, SettingsMetrics.swatchWorkPadding)
                }
                .frame(width: work, alignment: .topLeading)
                .frame(maxHeight: .infinity, alignment: .top)
                .background(Color(tokens.work))
                .clipShape(RoundedRectangle(cornerRadius: radius))
                .overlay {
                    if !flush { RoundedRectangle(cornerRadius: radius).strokeBorder(line, lineWidth: SettingsMetrics.line) }
                }
            }
            .padding(.horizontal, flush ? 0 : gap)
            .padding(.vertical, flush ? 0 : gap)
            .padding(.top, flush ? SettingsMetrics.line : 0)
        }
        .frame(height: SettingsMetrics.swatchHeight)
        .background(Color(colors.window))
        .overlay(alignment: .top) {
            if flush { Rectangle().fill(line).frame(height: SettingsMetrics.line) }
        }
        .clipShape(RoundedRectangle(cornerRadius: SettingsMetrics.swatchRadius))
    }

    private func bar(_ width: CGFloat, _ color: Color) -> some View {
        Capsule().fill(color).frame(width: max(0, width), height: SettingsMetrics.swatchBar)
    }

    private func tabBar(width: CGFloat, look: ThemeLook, tokens: StyleTokens, line: Color) -> some View {
        let room = width - 2 * SettingsMetrics.swatchTabInset
        let front = room * SettingsMetrics.swatchTabShare
        let behind = room * SettingsMetrics.swatchOtherTabShare
        let colors = look.colors
        let height = SettingsMetrics.swatchTabBar - SettingsMetrics.swatchTabInset - SettingsMetrics.swatchTabBottom
        let edge = SettingsMetrics.swatchTabEdge
        return HStack(spacing: SettingsMetrics.swatchTabSpacing) {
            bar(front - 2 * SettingsMetrics.swatchTabPadding, Color(colors.text))
                .frame(width: front, height: height)
                .background {
                    switch look.shape {
                    case .underline, .notion:
                        // `inset 0 -2px`: the accent under Underline's tab, the text under Notion's.
                        VStack { Spacer(minLength: 0); Rectangle().fill(Color(look.shape == .notion ? colors.text : colors.accent)).frame(height: edge) }
                    case .cursor, .framed:
                        Color(look.shape == .cursor ? tokens.work : colors.raised)
                            .overlay(alignment: .top) { Rectangle().fill(Color(colors.accent)).frame(height: edge) }
                    case .capsule:
                        Capsule().fill(Color(colors.raised))
                    case .soft, .affect:
                        RoundedRectangle(cornerRadius: SettingsMetrics.swatchTabRadius).fill(Color(colors.raised))
                    }
                }
            bar(behind - 2 * SettingsMetrics.swatchTabPadding, Color(colors.soft, alpha: SettingsMetrics.swatchOtherTabAlpha))
                .frame(width: behind, height: height)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, SettingsMetrics.swatchTabInset)
        .padding(.top, SettingsMetrics.swatchTabInset)
        .padding(.bottom, SettingsMetrics.swatchTabBottom)
        .frame(height: SettingsMetrics.swatchTabBar, alignment: .top)
        .background(alignment: .bottom) {
            ZStack(alignment: .bottom) {
                Color(tokens.frame)
                Rectangle().fill(look.tabLine ? line : .clear).frame(height: SettingsMetrics.line)
            }
        }
    }
}
