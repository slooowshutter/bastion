import AppKit
import PitwallKit
import SwiftUI

// Card A906. The controls of a row of the Settings window, drawn as the web's
// (v11-palette.tsx: `Segmented`, `Slider`, `Select`, `Switch`, `ColorField`),
// in the tokens of the theme in front.

extension Color {
    /// The color in sRGB, with this alpha.
    init(_ rgb: RGB, alpha: Double = 1) {
        self.init(.sRGB, red: Double(rgb.red) / 255, green: Double(rgb.green) / 255, blue: Double(rgb.blue) / 255, opacity: alpha)
    }
}

extension StyleTokens {
    /// The face of the interface as a SwiftUI font.
    func ui(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> Font {
        Font(font(size, weight) as CTFont)
    }

    func mono(_ size: CGFloat) -> Font {
        Font(monoFont(size) as CTFont)
    }

    /// Lines: the owner's color, or the text at 9 percent.
    var lineShade: Color { Color(line, alpha: lineAlpha) }
    /// A field and a hover wash: the text at 5 percent (the web's `--theme-tint`).
    var tintShade: Color { Color(text, alpha: tintAlpha) }
    /// A pressed or selected wash: the text at 9 percent (`--theme-press`).
    var pressShade: Color { Color(text, alpha: pressAlpha) }
}

extension View {
    /// Lines `height` points apart in `font`, as CSS draws a `line-height`: the extra room goes half above and
    /// half below each line.
    func leading(_ height: CGFloat, font: NSFont) -> some View {
        let natural = NSLayoutManager().defaultLineHeight(for: font)
        let extra = max(0, height - natural)
        return lineSpacing(extra).padding(.vertical, extra / 2)
    }

    /// Text in the face of the interface at `size`, with the web's line height unless another is given.
    func text(_ tokens: StyleTokens, _ size: CGFloat, _ weight: NSFont.Weight = .regular, leading: CGFloat? = nil) -> some View {
        font(tokens.ui(size, weight)).leading(leading ?? size * SettingsMetrics.bodyLeading, font: tokens.font(size, weight))
    }

    /// A ring of `width` just outside a rounded rectangle, as a CSS `box-shadow: 0 0 0 width`.
    func ring(_ color: Color, width: CGFloat, radius: CGFloat) -> some View {
        overlay(RoundedRectangle(cornerRadius: radius + width / 2).stroke(color, lineWidth: width).padding(-width / 2))
    }

    /// A ring of `width` just inside a rounded rectangle, as a CSS `box-shadow: inset 0 0 0 width`.
    func innerRing(_ color: Color, width: CGFloat = SettingsMetrics.line, radius: CGFloat) -> some View {
        overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(color, lineWidth: width))
    }
}

/// Card A960. A row of a page as the web's `SettingRow` (`-mx-3 rounded-[10px] px-3 transition-colors
/// duration-700`): its id, which the window scrolls to, and the wash while the window flashes it (`bg-white/[0.06]`,
/// here the theme's text at 6%), coming and going over 0.7 s; with no motion (`Motion`), on, then off.
struct SettingsRowFlash: ViewModifier {
    let id: String
    @ObservedObject var model: SettingsModel
    /// False: the row is washed but another view carries the id (one id per page).
    var identifies = true
    /// False: the wash keeps to the row's own width (a button), with no `-mx-3`.
    var outset = true

    /// The alpha of the wash of `row` now: 0.06 while flashed, else 0.
    static func washAlpha(of row: String, flash: String?) -> Double {
        flash == row ? SettingsMetrics.flashAlpha : 0
    }

    func body(content: Content) -> some View {
        let alpha = Self.washAlpha(of: id, flash: model.flash)
        let washed = content.background {
            RoundedRectangle(cornerRadius: SettingsMetrics.flashRadius)
                .fill(Color(model.tokens.text, alpha: alpha))
                .padding(.horizontal, outset ? -SettingsMetrics.flashOutset : 0)
                .animation(Motion.moves ? .easeInOut(duration: SettingsMetrics.flashFade) : nil, value: alpha)
        }
        if identifies {
            washed.id(id)
        } else {
            washed
        }
    }
}

extension View {
    /// Card A960. The row `id` of a page: the window scrolls to it and washes it while it is flashed.
    func settingsRow(_ id: String, model: SettingsModel, identifies: Bool = true, outset: Bool = true) -> some View {
        modifier(SettingsRowFlash(id: id, model: model, identifies: identifies, outset: outset))
    }
}

/// One row of a page (the web's `SettingRow`): its name and what it does on the left, the page's control on the
/// right. The name and the description read as one element to a screen reader; the control stays its own.
struct SettingsLabeledRow<Control: View>: View {
    let label: String
    let description: String?
    let tokens: StyleTokens
    @ViewBuilder let control: Control

    var body: some View {
        HStack(spacing: SettingsMetrics.rowSpacing) {
            VStack(alignment: .leading, spacing: 0) {
                Text(label)
                    .foregroundStyle(Color(tokens.text))
                    .text(tokens, SettingsMetrics.labelFont, leading: SettingsMetrics.labelLeading)
                if let description {
                    Text(description)
                        .foregroundStyle(Color(tokens.soft))
                        .fixedSize(horizontal: false, vertical: true)
                        .text(tokens, SettingsMetrics.descriptionFont)
                        .frame(maxWidth: SettingsMetrics.descriptionWidth, alignment: .leading)
                        .padding(.top, SettingsMetrics.descriptionGap)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            control
        }
        .padding(.vertical, SettingsMetrics.rowPadding)
    }
}

/// Two or three choices side by side (the web's `Segmented`): "Between panels".
struct SegmentedControl: View {
    let choices: [ThemeChoice]
    let value: String
    let label: String
    let tokens: StyleTokens
    let onChange: (String) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(choices, id: \.value) { choice in
                let on = choice.value == value
                Button {
                    onChange(choice.value)
                } label: {
                    Text(choice.label)
                        .font(tokens.ui(SettingsMetrics.controlFont))
                        .foregroundStyle(Color(on ? tokens.text : tokens.soft))
                        .padding(.horizontal, SettingsMetrics.segmentItemPadding)
                        .frame(height: SettingsMetrics.segmentHeight)
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: SettingsMetrics.segmentItemRadius)
                                    .fill(Color(tokens.text, alpha: SettingsMetrics.segmentOnAlpha))
                                    .shadow(
                                        color: Color(SettingsMetrics.black, alpha: SettingsMetrics.segmentShadowAlpha), radius: SettingsMetrics.knobShadowBlur / 2,
                                        y: SettingsMetrics.shadowY)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(SettingsMetrics.segmentPadding)
        .background(RoundedRectangle(cornerRadius: SettingsMetrics.segmentRadius).fill(tokens.tintShade))
        .innerRing(tokens.lineShade, radius: SettingsMetrics.segmentRadius)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

/// A slider over the steps of a row, with the value beside it (the web's `Slider`). The thumb sits on the
/// step nearest the value; the text says the value itself.
struct StepSlider: View {
    let choices: [ThemeChoice]
    let value: String
    let label: String
    let valueLabel: String
    let tokens: StyleTokens
    let onChange: (String) -> Void

    /// The step nearest the value; the first of two that are as near.
    private var index: Int {
        let target = Double(value) ?? 0
        var best = 0
        for (at, choice) in choices.enumerated() where abs((Double(choice.value) ?? 0) - target) < abs((Double(choices[best].value) ?? 0) - target) {
            best = at
        }
        return best
    }

    private var last: Int { max(1, choices.count - 1) }

    private func step(at x: CGFloat) -> Int {
        let travel = SettingsMetrics.sliderWidth - SettingsMetrics.sliderThumb
        let share = (x - SettingsMetrics.sliderThumb / 2) / travel
        return min(choices.count - 1, max(0, Int((share * CGFloat(last)).rounded())))
    }

    private func choose(_ at: Int) {
        guard choices.indices.contains(at), choices[at].value != value else { return }
        onChange(choices[at].value)
    }

    var body: some View {
        let share = CGFloat(index) / CGFloat(last)
        let width = SettingsMetrics.sliderWidth
        let thumb = SettingsMetrics.sliderThumb
        HStack(spacing: SettingsMetrics.sliderSpacing) {
            ZStack(alignment: .leading) {
                Capsule().fill(Color(tokens.text, alpha: SettingsMetrics.sliderRestAlpha))
                    .frame(width: width, height: SettingsMetrics.sliderTrack)
                Capsule().fill(Color(SettingsMetrics.blue))
                    .frame(width: share * width, height: SettingsMetrics.sliderTrack)
                Circle().fill(Color(SettingsMetrics.white))
                    .frame(width: thumb, height: thumb)
                    .shadow(
                        color: Color(SettingsMetrics.black, alpha: SettingsMetrics.sliderShadowAlpha), radius: SettingsMetrics.sliderShadowBlur / 2,
                        y: SettingsMetrics.shadowY)
                    .offset(x: share * (width - thumb))
            }
            .frame(width: width, height: SettingsMetrics.sliderHeight)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in choose(step(at: drag.location.x)) })
            .accessibilityRepresentation {
                Slider(
                    value: Binding(get: { Double(index) }, set: { choose(Int($0.rounded())) }), in: 0...Double(last), step: 1
                ) {
                    Text(label)
                }
                .accessibilityValue(valueLabel)
            }
            Text(valueLabel)
                .font(tokens.ui(SettingsMetrics.controlFont))
                .monospacedDigit()
                .foregroundStyle(Color(tokens.soft))
                .lineLimit(1)
                .fixedSize()
                .frame(width: SettingsMetrics.sliderValueWidth, alignment: .trailing)
        }
    }
}

/// A switch (the web's `Switch`): blue when on.
struct SettingsSwitch: View {
    let on: Bool
    let label: String
    let onChange: (Bool) -> Void

    var body: some View {
        let knob = SettingsMetrics.switchKnob
        Button {
            onChange(!on)
        } label: {
            Capsule()
                .fill(on ? Color(SettingsMetrics.blue) : Color(SettingsMetrics.white, alpha: SettingsMetrics.switchOffAlpha))
                .frame(width: SettingsMetrics.switchWidth, height: SettingsMetrics.switchHeight)
                .overlay(alignment: .leading) {
                    Circle().fill(Color(SettingsMetrics.white))
                        .frame(width: knob, height: knob)
                        .shadow(
                            color: Color(SettingsMetrics.black, alpha: SettingsMetrics.switchShadowAlpha), radius: SettingsMetrics.knobShadowBlur / 2,
                            y: SettingsMetrics.shadowY)
                        .offset(x: on ? SettingsMetrics.switchWidth - knob - SettingsMetrics.switchInset : SettingsMetrics.switchInset)
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(label, isOn: Binding(get: { on }, set: { onChange($0) }))
        }
    }
}

/// A choice from a menu (the web's `Select`): the choice in front and the arrows; a click opens the menu.
struct MenuField: View {
    let choices: [ThemeChoice]
    let value: String
    let label: String
    let tokens: StyleTokens
    let onChange: (String) -> Void

    var body: some View {
        let chosen = choices.first { $0.value == value }?.label ?? value
        Menu {
            Picker(label, selection: Binding(get: { value }, set: { onChange($0) })) {
                ForEach(choices, id: \.value) { choice in
                    Text(choice.label).tag(choice.value)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: SettingsMetrics.menuSpacing) {
                Text(chosen)
                    .font(tokens.ui(SettingsMetrics.menuFont))
                    .foregroundStyle(Color(tokens.text))
                    .lineLimit(1)
                Spacer(minLength: 0)
                SettingsGlyph.chevronsUpDown.view(size: SettingsMetrics.menuGlyph, color: Color(tokens.soft))
            }
            .padding(.leading, SettingsMetrics.menuLeading)
            .padding(.trailing, SettingsMetrics.menuTrailing)
            .frame(minWidth: SettingsMetrics.menuWidth, minHeight: SettingsMetrics.menuHeight, maxHeight: SettingsMetrics.menuHeight)
            .background(RoundedRectangle(cornerRadius: SettingsMetrics.menuRadius).fill(Color(tokens.text, alpha: SettingsMetrics.menuAlpha)))
            .contentShape(RoundedRectangle(cornerRadius: SettingsMetrics.menuRadius))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("\(label): \(chosen)")
    }
}

/// A color (the web's `ColorField`): a well that opens the color panel, and its code to type into. The code
/// is saved on Return and when the field loses the keyboard; one that the row does not take goes back.
struct ColorField: View {
    let value: String
    let label: String
    let tokens: StyleTokens
    let onPick: () -> Void
    let onCommit: (String) -> Bool

    @State private var draft: String
    @FocusState private var focused: Bool

    init(value: String, label: String, tokens: StyleTokens, onPick: @escaping () -> Void, onCommit: @escaping (String) -> Bool) {
        self.value = value
        self.label = label
        self.tokens = tokens
        self.onPick = onPick
        self.onCommit = onCommit
        _draft = State(initialValue: value.uppercased())
    }

    private func commit() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.lowercased() != value.lowercased() else {
            draft = value.uppercased()
            return
        }
        if !onCommit(text) { draft = value.uppercased() }
    }

    var body: some View {
        let shown = RGB(hex: value) ?? tokens.text
        HStack(spacing: SettingsMetrics.colorSpacing) {
            Button(action: onPick) {
                RoundedRectangle(cornerRadius: SettingsMetrics.colorWellRadius)
                    .fill(Color(shown))
                    .innerRing(Color(SettingsMetrics.white, alpha: SettingsMetrics.colorWellRingAlpha), radius: SettingsMetrics.colorWellRadius)
                    .frame(width: SettingsMetrics.colorWell, height: SettingsMetrics.colorWell)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(label): open the color picker")
            // While the field is not being edited, SwiftUI draws the code, in the same place: the field's own
            // drawing is heavier in a picture of the window.
            TextField("", text: $draft)
                .textFieldStyle(.plain)
                .font(tokens.mono(SettingsMetrics.colorFont))
                .tracking(SettingsMetrics.colorTracking * SettingsMetrics.colorFont)
                .foregroundStyle(focused ? Color(tokens.text) : .clear)
                .focused($focused)
                .onSubmit(commit)
                .accessibilityLabel("\(label), as a color code")
                .overlay(alignment: .leading) {
                    if !focused {
                        Text(draft)
                            .font(tokens.mono(SettingsMetrics.colorFont))
                            .tracking(SettingsMetrics.colorTracking * SettingsMetrics.colorFont)
                            .foregroundStyle(Color(tokens.text))
                            .lineLimit(1)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
        }
        .padding(.leading, SettingsMetrics.colorLeading)
        .padding(.trailing, SettingsMetrics.colorTrailing)
        .frame(width: SettingsMetrics.colorWidth, height: SettingsMetrics.colorHeight)
        .background(RoundedRectangle(cornerRadius: SettingsMetrics.colorRadius).fill(tokens.tintShade))
        .innerRing(focused ? Color(SettingsMetrics.white, alpha: SettingsMetrics.focusAlpha) : tokens.lineShade, radius: SettingsMetrics.colorRadius)
        .onChange(of: focused) { _, now in
            if !now { commit() }
        }
        .onChange(of: value) { _, now in
            draft = now.uppercased()
        }
    }
}

/// The line icons of the web (Lucide's, on a grid of 24 with a stroke of `DockMetrics.iconStroke`), drawn
/// from their paths.
enum SettingsGlyph {
    case search, swatchBook, rotateCcw, chevronsUpDown
    /// The glyphs of the other sections (card A931), drawn in `SettingsGlyphs.swift`.
    case user, gauge, palette, panelBottom, messageSquare, code, squareTerminal, bell, shieldCheck, folderGit, bot, laptop, keyboard
    /// Card A1204. The page "Files and logs".
    case fileText
    /// Card A1801. The page "Vault" (CONTRACTS-18.md 6.1).
    case key
    /// Part 20. The page "Network" (CONTRACTS-8.md 20.4).
    case wifi

    /// The glyph in a square of `size`, stroked in `color`.
    func view(size: CGFloat, color: Color) -> some View {
        Outline(glyph: self)
            .stroke(color, style: StrokeStyle(lineWidth: DockMetrics.iconStroke * size / 24, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
    }

    private struct Outline: Shape {
        let glyph: SettingsGlyph

        func path(in rect: CGRect) -> Path {
            let scale = min(rect.width, rect.height) / 24
            func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * scale, y: rect.minY + y * scale) }
            var path = Path()
            switch glyph {
            case .search:
                path.addEllipse(in: CGRect(origin: at(3, 3), size: CGSize(width: 16 * scale, height: 16 * scale)))
                path.move(to: at(21, 21))
                path.addLine(to: at(16.7, 16.7))
            case .chevronsUpDown:
                path.move(to: at(7, 15))
                path.addLine(to: at(12, 20))
                path.addLine(to: at(17, 15))
                path.move(to: at(7, 9))
                path.addLine(to: at(12, 4))
                path.addLine(to: at(17, 9))
            case .rotateCcw:
                // `M3 12a9 9 0 1 0 9-9 9.75 9.75 0 0 0-6.74 2.74L3 8`, then `M3 3v5h5`. The second, flatter arc
                // follows the first circle.
                path.move(to: at(3, 12))
                path.addRelativeArc(center: at(12, 12), radius: 9 * scale, startAngle: .degrees(180), delta: .degrees(-315))
                path.addLine(to: at(3, 8))
                path.move(to: at(3, 3))
                path.addLine(to: at(3, 8))
                path.addLine(to: at(8, 8))
            case .user, .gauge, .palette, .panelBottom, .messageSquare, .code, .squareTerminal, .bell, .shieldCheck, .folderGit, .bot,
                .laptop, .keyboard, .fileText, .key, .wifi:
                var pen = SettingsPen(rect: rect)
                glyph.drawSection(&pen)
                path = pen.path
            case .swatchBook:
                // The tall swatch, round at its foot, with its dot.
                path.move(to: at(11, 17))
                path.addArc(tangent1End: at(11, 21), tangent2End: at(7, 21), radius: 4 * scale)
                path.addArc(tangent1End: at(3, 21), tangent2End: at(3, 17), radius: 4 * scale)
                path.addLine(to: at(3, 5))
                path.addArc(tangent1End: at(3, 3), tangent2End: at(5, 3), radius: 2 * scale)
                path.addLine(to: at(9, 3))
                path.addArc(tangent1End: at(11, 3), tangent2End: at(11, 5), radius: 2 * scale)
                path.closeSubpath()
                path.move(to: at(7, 17))
                path.addLine(to: at(7.01, 17))
                // The square one at the foot.
                path.move(to: at(16.7, 13))
                path.addLine(to: at(19, 13))
                path.addArc(tangent1End: at(21, 13), tangent2End: at(21, 15), radius: 2 * scale)
                path.addLine(to: at(21, 19))
                path.addArc(tangent1End: at(21, 21), tangent2End: at(19, 21), radius: 2 * scale)
                path.addLine(to: at(7, 21))
                // The one that fans out.
                path.move(to: at(11, 8))
                path.addArc(tangent1End: at(15, 4), tangent2End: at(18.6, 7.6), radius: 2.4 * scale)
                path.addArc(tangent1End: at(20.33, 9.33), tangent2End: at(9.9, 19.8), radius: 2.4 * scale)
                path.addLine(to: at(9.9, 19.8))
            }
            return path
        }
    }
}
