import Foundation
import BastionKit

// Card A906. The rows of the Theme page, with the web's words, in its order
// (testing-ui/app/variants/v11-settings.ts, the section "theme"). Part 22, card
// A2208: the last group, "Code colors" (308-309): the preset, then one color for
// each role of code (`tokenRoles` of shared/highlight.ts).

/// What one row of the Theme page changes: a value of `ThemeCustom`, or the theme in front; card A2208, the preset
/// of the code colors, or the owner's color of one role of code.
enum ThemeField: Hashable, Sendable {
    case preset, split, depth, gap, radius, line, tabs, tabBar, tabLine
    case color(ColorKey)
    case codePreset
    case code(CodeRole)

    /// A row of the group "Code colors": it goes with every theme.
    var isCode: Bool {
        switch self {
        case .codePreset, .code: true
        default: false
        }
    }
}

/// Card A2208. The web's sizes of a row of code colors (`SettingRow`, v11-palette.tsx 1240): its example in the code
/// face, `text-[12px] leading-[1.5]`.
enum CodeColorsMetrics {
    static let exampleFont: CGFloat = 12
    static let exampleLeading: CGFloat = 1.5
}

/// One choice of a row: its value as the web writes it, and what the row shows.
struct ThemeChoice: Hashable, Sendable {
    let value: String
    let label: String
    var note: String?
}

/// One row of the Theme page: the web's `Setting`.
struct ThemeRow: Identifiable, Hashable, Sendable {
    enum Control: Hashable, Sendable {
        /// The grid of themes.
        case themes
        case segmented, slider, menu, toggle, color
    }

    /// The web's id, as `theme.depth`.
    let id: String
    let field: ThemeField
    /// The heading the row sits under.
    let group: String?
    let label: String
    let description: String?
    /// More words that find it in a search.
    let keywords: String
    let control: Control
    var choices: [ThemeChoice] = []
    /// The row shows only while the panels meet this way (the web's `showIf`).
    var onlyWhen: PanelSplit?

    /// What the search reads: the label, the description, the keywords and the section, in lower case.
    var searchText: String {
        "\(label) \(description ?? "") \(keywords) Theme".lowercased()
    }

    /// The label of the choice with this value, or the value with the row's unit when it sits between two steps.
    func label(of value: String) -> String {
        if let choice = choices.first(where: { $0.value == value }) { return choice.label }
        return field == .depth ? "\(value)%" : "\(value) px"
    }

    /// Every row of the page, in the web's order: the theme's, then the code colors (`code`).
    static let all: [ThemeRow] = theme + code

    /// Card A2208. The group "Code colors": the preset (the web's `appearance.syntax`, its sixteen presets only),
    /// then one color for each role (`code.<role>`).
    static let code: [ThemeRow] = {
        let preset = ThemeRow(
            id: "appearance.syntax", field: .codePreset, group: "Code colors", label: "Code colors",
            description: "The colors of code in the editor and the diff. The colors below change it.",
            keywords: "color theme syntax highlighting scheme", control: .menu,
            choices: CodePresets.all.map { ThemeChoice(value: $0.id, label: $0.name, note: $0.note) })
        return [preset]
            + CodeRole.allCases.map { role in
                ThemeRow(
                    id: "code.\(role.rawValue)", field: .code(role), group: "Code colors", label: role.label, description: role.example,
                    keywords: "code syntax token color", control: .color)
            }
    }()

    /// The rows of the theme in front, in the web's order (card A906).
    static let theme: [ThemeRow] = {
        func points(_ values: [Int]) -> [ThemeChoice] {
            values.map { ThemeChoice(value: "\($0)", label: "\($0) px") }
        }
        func color(_ key: ColorKey, _ label: String, _ description: String, _ keywords: String) -> ThemeRow {
            ThemeRow(id: "theme.color.\(key.rawValue)", field: .color(key), group: "Colors", label: label, description: description, keywords: keywords, control: .color)
        }
        return [
            ThemeRow(
                id: "theme.preset", field: .preset, group: nil, label: "Color theme", description: nil, keywords: "color scheme palette look",
                control: .themes, choices: Themes.all.map { ThemeChoice(value: $0.id, label: $0.name, note: $0.note) }),
            ThemeRow(
                id: "theme.split", field: .split, group: "Panels", label: "Between panels",
                description: "A gap shows the window between the panels. A line keeps them flush, as in VS Code and Cursor.",
                keywords: "gap line border divider separator spacing flush", control: .segmented,
                choices: [ThemeChoice(value: "gap", label: "Gap"), ThemeChoice(value: "line", label: "Line")]),
            ThemeRow(
                id: "theme.depth", field: .depth, group: "Panels", label: "Depth",
                description: "How far tab bars and side panels step back from chats and files, and how much cards lift. Flat is one color.",
                keywords: "depth shadow layers contrast elevation flat 3d", control: .slider,
                choices: stride(from: 0, through: 100, by: 10).map { ThemeChoice(value: "\($0)", label: $0 == 0 ? "Flat" : "\($0)%") }),
            ThemeRow(
                id: "theme.gap", field: .gap, group: "Panels", label: "Gap", description: "The space between panels, and around them.",
                keywords: "spacing margin padding", control: .slider, choices: points([0, 2, 4, 6, 8, 10, 12, 14, 16, 20, 24]), onlyWhen: .gap),
            ThemeRow(
                id: "theme.radius", field: .radius, group: "Panels", label: "Corners", description: "How round the corners of a panel are.",
                keywords: "radius rounded square", control: .slider, choices: points([0, 2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 24]), onlyWhen: .gap),
            ThemeRow(
                id: "theme.line", field: .line, group: "Panels", label: "Lines", description: "Between flush panels, around panels apart, and under headers.",
                keywords: "border divider separator color", control: .color),
            ThemeRow(
                id: "theme.tabs", field: .tabs, group: "Panels", label: "Tabs", description: "How the tab in front stands out.", keywords: "tab shape style",
                control: .menu,
                choices: TabShape.allCases.map { shape in
                    let spec = ShapeSpec.of(shape)
                    return ThemeChoice(value: shape.rawValue, label: spec.label, note: spec.note)
                }),
            ThemeRow(
                id: "theme.tabBar", field: .tabBar, group: "Panels", label: "Tab bar height",
                description: "Tabs that fill their bar sit in a compact one; floating tabs keep room around them.", keywords: "tab size compact tall header",
                control: .slider, choices: points([28, 30, 32, 35, 38, 40, 44, 48])),
            ThemeRow(
                id: "theme.tabLine", field: .tabLine, group: "Panels", label: "Line under tabs", description: "A full line between the tabs and what they show.",
                keywords: "border separator divider header tab bar", control: .toggle),
            color(.window, "Window", "The title bar, and the gaps between panels.", "background"),
            color(.sheet, "Panels", "Chats and files. The frame around them is made from this and the window (Depth).", "background surface"),
            color(.raised, "Raised", "Menus, the tab in front and fields.", "background surface menu"),
            color(.text, "Text", "Names, messages and headings.", "foreground font"),
            color(.soft, "Quiet text", "Details, counts and the tabs behind.", "foreground secondary muted"),
            color(.accent, "Accent", "The edge of the tab in front, and the agent's face.", "highlight brand"),
        ]
    }()
}
