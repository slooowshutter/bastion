import AppKit
import BastionKit
import SwiftUI

// Card A948. The controls of the Agents page that the Settings window does
// not have yet, drawn as the web's (v11-palette.tsx): `TextField` (a mono
// one for a command), a text box of several lines, `Button` (and a smaller
// one for the buttons inside a row), and a form that opens in the page as
// the web's flashed row does (`-mx-3 rounded-[10px] px-3`, a wash of white).

/// The lengths and colors of the Agents page, each with the web's value.
enum AgentsMetrics {
    /// `TextField`: `h-8 w-[264px] rounded-[8px] px-3`, on `field` (the text at the tint's alpha) with a ring of
    /// `line`, white at 0.22 while it has the keyboard; `text-[13px]`, a mono one `text-[12.5px]`.
    static let fieldWidth: CGFloat = 264
    static let fieldHeight: CGFloat = 32
    static let fieldRadius: CGFloat = 8
    static let fieldPadding: CGFloat = 12
    static let fieldFont: CGFloat = 13
    static let monoFont: CGFloat = 12.5
    /// A text of several lines: four lines of the field's text, `py-2`.
    static let areaLines: CGFloat = 4
    static let areaPadding: CGFloat = 8
    /// `Button`: `h-[30px] rounded-[8px] px-3 text-[13px]`, white at 0.08, at 0.12 under the pointer.
    static let buttonFont: CGFloat = 13
    static let buttonAlpha = 0.08
    static let buttonHoverAlpha = 0.12
    /// A button held down (card A1206).
    static let pressedAlpha = 0.7
    /// A button inside a row: `h-[26px] rounded-[7px] px-2.5 text-[12.5px]`.
    static let smallButtonHeight: CGFloat = 26
    static let smallButtonRadius: CGFloat = 7
    static let smallButtonPadding: CGFloat = 10
    static let smallButtonFont: CGFloat = 12.5
    /// The space between two buttons (`gap-2`), and above the buttons of a row (`mt-2`).
    static let buttonSpacing: CGFloat = 8
    static let rowButtonsTop: CGFloat = 8
    /// The buttons under a list (`pt-3`).
    static let listButtonsTop: CGFloat = 12
    /// The form of an entry, open in the page: `-mx-3 rounded-[10px] px-3 py-3` on white at 0.04, its title
    /// `text-[13.5px] font-medium`, its rows `py-2.5`, its buttons `pt-3`.
    static let formInset: CGFloat = 12
    static let formRadius: CGFloat = 10
    static let formAlpha = 0.04
    static let formRowPadding: CGFloat = 10
    static let formTop: CGFloat = 4
    static let formBottom: CGFloat = 8
    /// The "…" of a row (`size-7 rounded-[7px]`, its glyph 16), after the control by `gap-2`, tucked into the
    /// page's margin by the room around its glyph.
    static let more: CGFloat = 28
    static let moreRadius: CGFloat = 7
    static let moreGlyph: CGFloat = 16
    static let moreTuck: CGFloat = 6
    /// The dot of a server's state (`size-[7px]`), before its name by `gap-2.5`.
    static let dot: CGFloat = 7
    static let dotSpacing: CGFloat = 10
    /// The model and family of a sub-agent at the right of its row, and a version after a name (`ml-2`).
    static let asideFont: CGFloat = 12.5
    static let nameSpacing: CGFloat = 8
    /// A problem, an error: the web's red of a removed line.
    static let red = SettingsMetrics.removed
    /// A status that blocks an agent: the status bar's amber.
    static let amber = RGB(red: 0xf2, green: 0xa6, blue: 0x5a)
    /// Card A1206. The red and the amber of a theme made light: the web's are pale on a light page, so an error, the
    /// title of a button that destroys and a status that waits ("Needs sign-in") take full ones, as dark as a text
    /// needs to be read there.
    static let redOnLight = RGB(red: 0xc0, green: 0x36, blue: 0x2c)
    static let amberOnLight = RGB(red: 0x9a, green: 0x5a, blue: 0x0a)

    /// The red of an error and of a button that destroys, in the theme's light.
    static func red(_ tokens: StyleTokens) -> Color {
        Color(isLight(tokens) ? redOnLight : red)
    }

    /// The amber of a status text, in the theme's light. A dot keeps `amber`: it is seen, not read.
    static func amber(_ tokens: StyleTokens) -> Color {
        Color(isLight(tokens) ? amberOnLight : amber)
    }

    /// A theme whose window is brighter than its text.
    static func isLight(_ tokens: StyleTokens) -> Bool {
        let window = tokens.window
        let text = tokens.text
        return Int(window.red) + Int(window.green) + Int(window.blue) > Int(text.red) + Int(text.green) + Int(text.blue)
    }

    /// The first two lines of a row: its name (`leading-5`) and its note (`mt-0.5`, `leading-[1.5]`).
    static let firstLines = SettingsMetrics.labelLeading + SettingsMetrics.descriptionGap + SettingsMetrics.descriptionFont * SettingsMetrics.bodyLeading

    /// How far down a control of `height` goes to stand in the middle of the first two lines of its row.
    static func centered(_ height: CGFloat) -> CGFloat {
        max(0, (firstLines - height) / 2)
    }

    /// The web's `mute` (`#908F89` in Graphite): `soft` over `window` at 0.83, as the list's quiet text.
    static func mute(_ tokens: StyleTokens) -> Color {
        Color(RGB.mix(tokens.soft, tokens.window, 0.83))
    }
}

/// The web's `TextField`. With `commit`, the text is saved when editing ends (Return, or the field loses the
/// keyboard), and a text the owner did not change saves nothing; else every change goes to `text` at once.
struct AgentsTextField: View {
    @Binding var text: String
    let label: String
    var placeholder = ""
    var mono = false
    var width: CGFloat? = AgentsMetrics.fieldWidth
    var isEnabled = true
    let tokens: StyleTokens
    var commit: ((String) -> Void)?

    @FocusState private var focused: Bool

    var body: some View {
        let size = mono ? AgentsMetrics.monoFont : AgentsMetrics.fieldFont
        let font = mono ? tokens.mono(size) : tokens.ui(size)
        TextField("", text: $text)
            .textFieldStyle(.plain)
            .font(font)
            .foregroundStyle(Color(tokens.text))
            .focused($focused)
            .disabled(!isEnabled)
            .onSubmit { commit?(text) }
            .onChange(of: focused) { _, now in
                if !now { commit?(text) }
            }
            .background(alignment: .leading) {
                if text.isEmpty, !placeholder.isEmpty {
                    Text(placeholder).font(font).foregroundStyle(AgentsMetrics.mute(tokens)).lineLimit(1).allowsHitTesting(false)
                }
            }
            .padding(.horizontal, AgentsMetrics.fieldPadding)
            .frame(width: width, height: AgentsMetrics.fieldHeight)
            .frame(maxWidth: width == nil ? .infinity : nil)
            .background(RoundedRectangle(cornerRadius: AgentsMetrics.fieldRadius).fill(tokens.tintShade))
            .innerRing(focused ? Color(SettingsMetrics.white, alpha: SettingsMetrics.focusAlpha) : tokens.lineShade, radius: AgentsMetrics.fieldRadius)
            .opacity(isEnabled ? 1 : SettingsMetrics.offAlpha)
            .accessibilityLabel(label)
    }
}

/// A field of the web's look that shows no text it holds: a secret. Its value lives in the form that owns it
/// until "Save" sends it.
struct AgentsSecureField: View {
    @Binding var text: String
    let label: String
    let tokens: StyleTokens

    @FocusState private var focused: Bool

    var body: some View {
        SecureField("", text: $text)
            .textFieldStyle(.plain)
            .font(tokens.ui(AgentsMetrics.fieldFont))
            .foregroundStyle(Color(tokens.text))
            .focused($focused)
            .background(alignment: .leading) {
                if text.isEmpty {
                    Text("Value").font(tokens.ui(AgentsMetrics.fieldFont)).foregroundStyle(AgentsMetrics.mute(tokens)).allowsHitTesting(false)
                }
            }
            .padding(.horizontal, AgentsMetrics.fieldPadding)
            .frame(width: AgentsMetrics.fieldWidth, height: AgentsMetrics.fieldHeight)
            .background(RoundedRectangle(cornerRadius: AgentsMetrics.fieldRadius).fill(tokens.tintShade))
            .innerRing(focused ? Color(SettingsMetrics.white, alpha: SettingsMetrics.focusAlpha) : tokens.lineShade, radius: AgentsMetrics.fieldRadius)
            .accessibilityLabel(label)
    }
}

/// A text of several lines in the field's look: the variables of an agent, the prompt of a sub-agent.
struct AgentsTextArea: View {
    @Binding var text: String
    let label: String
    var mono = true
    var lines: CGFloat = AgentsMetrics.areaLines
    var isEnabled = true
    var placeholder = ""
    let tokens: StyleTokens

    @FocusState private var focused: Bool

    var body: some View {
        let size = mono ? AgentsMetrics.monoFont : AgentsMetrics.fieldFont
        let font = mono ? tokens.mono(size) : tokens.ui(size)
        let lineHeight = NSLayoutManager().defaultLineHeight(for: mono ? tokens.monoFont(size) : tokens.font(size))
        TextEditor(text: $text)
            .font(font)
            .foregroundStyle(Color(tokens.text))
            .scrollContentBackground(.hidden)
            .autocorrectionDisabled()
            .focused($focused)
            .disabled(!isEnabled)
            .background(alignment: .topLeading) {
                if text.isEmpty, !placeholder.isEmpty {
                    Text(placeholder).font(font).foregroundStyle(AgentsMetrics.mute(tokens)).padding(.leading, 5).allowsHitTesting(false)
                }
            }
            .padding(.horizontal, AgentsMetrics.fieldPadding - 5)
            .padding(.vertical, AgentsMetrics.areaPadding)
            .frame(width: AgentsMetrics.fieldWidth, height: lineHeight * lines + 2 * AgentsMetrics.areaPadding)
            .background(RoundedRectangle(cornerRadius: AgentsMetrics.fieldRadius).fill(tokens.tintShade))
            .innerRing(focused ? Color(SettingsMetrics.white, alpha: SettingsMetrics.focusAlpha) : tokens.lineShade, radius: AgentsMetrics.fieldRadius)
            .opacity(isEnabled ? 1 : SettingsMetrics.offAlpha)
            .accessibilityLabel(label)
    }
}

/// The web's `Button`, and a smaller one for the buttons inside a row. A main one is in the blue of the
/// window's switches; one that destroys has its title in the theme's red (`AgentsMetrics.red`). One that cannot be
/// clicked keeps its wash with its title in `soft`: never faded as a whole, so it reads on a light page too.
struct AgentsButton: View {
    enum Kind {
        case normal, main, destructive
    }

    let title: String
    var kind = Kind.normal
    var small = false
    var isEnabled = true
    let tokens: StyleTokens
    let action: () -> Void

    @State private var hovered = false

    var body: some View {
        let height = small ? AgentsMetrics.smallButtonHeight : SettingsMetrics.buttonHeight
        let radius = small ? AgentsMetrics.smallButtonRadius : SettingsMetrics.buttonRadius
        let fill: Color =
            kind == .main && isEnabled
            ? Color(SettingsMetrics.blue)
            // The text color, not white: a light theme then gets a dark wash, as
            // a dark one gets a light one (white vanished on a light page).
            : Color(tokens.text, alpha: hovered && isEnabled ? AgentsMetrics.buttonHoverAlpha : AgentsMetrics.buttonAlpha)
        let color: Color =
            switch (isEnabled, kind) {
            case (false, _): Color(tokens.soft)
            case (true, .main): Color(SettingsMetrics.white)
            case (true, .destructive): AgentsMetrics.red(tokens)
            case (true, .normal): Color(tokens.text)
            }
        Button(action: action) {
            Text(title)
                .font(tokens.ui(small ? AgentsMetrics.smallButtonFont : AgentsMetrics.buttonFont, kind == .main ? .medium : .regular))
                .foregroundStyle(color)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, small ? AgentsMetrics.smallButtonPadding : SettingsMetrics.buttonPadding)
                .frame(height: height)
                .background(RoundedRectangle(cornerRadius: radius).fill(fill))
                .contentShape(Rectangle())
        }
        .buttonStyle(AgentsAsDrawn())
        .disabled(!isEnabled)
        .onHover { hovered = $0 }
    }
}

/// A button drawn as its label says, never faded by the system when it cannot be clicked: the plain style fades a
/// disabled one to a grey that vanishes on a light page. The button says itself that it cannot be clicked. Pressed,
/// it dims a little, as the plain style does.
struct AgentsAsDrawn: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? AgentsMetrics.pressedAlpha : 1)
    }
}

/// The "…" of a row: a quiet square that opens its menu.
struct AgentsMoreMenu<Items: View>: View {
    let label: String
    let tokens: StyleTokens
    @ViewBuilder var items: () -> Items

    @State private var hovered = false

    var body: some View {
        Menu {
            items()
        } label: {
            MachineGlyph.more.view(size: AgentsMetrics.moreGlyph, color: Color(hovered ? tokens.text : tokens.soft))
                .frame(width: AgentsMetrics.more, height: AgentsMetrics.more)
                .background(RoundedRectangle(cornerRadius: AgentsMetrics.moreRadius).fill(hovered ? tokens.tintShade : .clear))
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hovered = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

/// A row of a form, as the web's `SettingRow`: its label and what it is for at the left, its control at the right.
struct AgentsFormRow<Control: View>: View {
    let label: String
    var note: String?
    /// The note says what must never go there: it is in amber.
    var warns = false
    let tokens: StyleTokens
    @ViewBuilder var control: () -> Control

    var body: some View {
        HStack(alignment: .top, spacing: SettingsMetrics.rowSpacing) {
            VStack(alignment: .leading, spacing: 0) {
                Text(label)
                    .foregroundStyle(Color(tokens.text))
                    .text(tokens, SettingsMetrics.labelFont, leading: SettingsMetrics.labelLeading)
                if let note {
                    Text(note)
                        .foregroundStyle(warns ? AgentsMetrics.amber(tokens) : AgentsMetrics.mute(tokens))
                        .fixedSize(horizontal: false, vertical: true)
                        .text(tokens, SettingsMetrics.descriptionFont)
                        .padding(.top, SettingsMetrics.descriptionGap)
                }
            }
            .padding(.top, (AgentsMetrics.fieldHeight - SettingsMetrics.labelLeading) / 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            control()
        }
        .padding(.vertical, AgentsMetrics.formRowPadding)
    }
}

/// A form open in the page: its title, its rows, its problem, then its buttons at the right (and one that
/// destroys at the left), on a wash that reaches into the page's margin as the web's flashed row does.
struct AgentsFormFrame<Rows: View, Leading: View, Trailing: View>: View {
    let title: String
    var problem = ""
    let tokens: StyleTokens
    @ViewBuilder var rows: () -> Rows
    @ViewBuilder var leading: () -> Leading
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .foregroundStyle(Color(tokens.text))
                .text(tokens, SettingsMetrics.labelFont, .medium, leading: SettingsMetrics.labelLeading)
                .padding(.top, AgentsMetrics.formTop)
                .padding(.bottom, AgentsMetrics.formTop)
            rows()
            if !problem.isEmpty {
                Text(problem)
                    .foregroundStyle(AgentsMetrics.red(tokens))
                    .fixedSize(horizontal: false, vertical: true)
                    .text(tokens, SettingsMetrics.descriptionFont)
                    .padding(.top, AgentsMetrics.formTop)
            }
            HStack(spacing: AgentsMetrics.buttonSpacing) {
                leading()
                Spacer(minLength: 0)
                trailing()
            }
            .padding(.top, AgentsMetrics.listButtonsTop)
            .padding(.bottom, AgentsMetrics.formBottom)
        }
        .padding(.horizontal, AgentsMetrics.formInset)
        .padding(.vertical, AgentsMetrics.formInset - AgentsMetrics.formTop)
        .background(RoundedRectangle(cornerRadius: AgentsMetrics.formRadius).fill(Color(tokens.text, alpha: AgentsMetrics.formAlpha)))
        .padding(.horizontal, -AgentsMetrics.formInset)
        .padding(.vertical, AgentsMetrics.formTop)
    }
}

/// A line that says why the host refused, in the web's red.
struct AgentsErrorLine: View {
    let text: String
    let tokens: StyleTokens

    var body: some View {
        Text(text)
            .foregroundStyle(AgentsMetrics.red(tokens))
            .fixedSize(horizontal: false, vertical: true)
            .text(tokens, SettingsMetrics.descriptionFont)
            .padding(.top, SettingsMetrics.descriptionGap)
    }
}
