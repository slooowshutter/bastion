import Foundation

// The look of the app as values: the themes of the testing UI (Graphite Dock,
// v11), ported from `testing-ui/app/variants/theme-explorer.tsx`. Plain
// values, with no AppKit, so the Mac app and the iPhone app read the same
// ones (docs/SWIFT-PORT.md step 1). Each app turns them into its own colors.

/// A color with no alpha, as the web writes it: `#rrggbb`. Coded as that one
/// string, so a settings file reads like the web's.
public struct RGB: Sendable, Hashable, Codable {
    public var red: UInt8
    public var green: UInt8
    public var blue: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// Reads `#rgb`, `#rrggbb` or `#rrggbbaa`, with or without the `#`, in any
    /// case. The alpha of eight digits is dropped, as `toHex6` of the web
    /// does. Nil for anything else (the web's `#rgba` is read as `#rgb`).
    public init?(hex: String) {
        var digits = Substring(hex.trimmingCharacters(in: .whitespacesAndNewlines))
        if digits.hasPrefix("#") { digits = digits.dropFirst() }
        let isHex = digits.unicodeScalars.allSatisfy { $0.isASCII && Character($0).isHexDigit }
        guard isHex else { return nil }
        let six: String
        switch digits.count {
        case 3, 4: six = digits.prefix(3).map { "\($0)\($0)" }.joined()
        case 6, 8: six = String(digits.prefix(6))
        default: return nil
        }
        guard let value = UInt32(six, radix: 16) else { return nil }
        self.init(red: UInt8((value >> 16) & 0xff), green: UInt8((value >> 8) & 0xff), blue: UInt8(value & 0xff))
    }

    /// `#rrggbb` in lower case.
    public var hex: String {
        String(format: "#%02x%02x%02x", red, green, blue)
    }

    /// Throws `DecodingError.dataCorrupted` for a string that `init?(hex:)` refuses.
    public init(from decoder: any Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let color = RGB(hex: text) else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Not a color: \(text)"))
        }
        self = color
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(hex)
    }

    /// `top` over `under` at `amount` (0 to 1): each channel is
    /// `top * amount + under * (1 - amount)`, rounded as JavaScript's
    /// `Math.round` (a half goes up). The web's `mix`.
    public static func mix(_ top: RGB, _ under: RGB, _ amount: Double) -> RGB {
        // The channels are never negative, so `rounded()` (a half away from
        // zero) is the same as JavaScript's `Math.round` (a half up) here.
        func channel(_ a: UInt8, _ b: UInt8) -> UInt8 {
            let value = (Double(a) * amount + Double(b) * (1 - amount)).rounded()
            return UInt8(min(255, max(0, value)))
        }
        return RGB(red: channel(top.red, under.red), green: channel(top.green, under.green), blue: channel(top.blue, under.blue))
    }
}

/// How the tabs of a theme look, and the corners of its panels.
public enum TabShape: String, CaseIterable, Codable, Sendable {
    case cursor, framed, soft, capsule, underline, affect, notion
}

/// Panels apart on the window color, or flush with one line between them.
public enum PanelSplit: String, CaseIterable, Codable, Sendable {
    case gap, line
}

/// The six colors of a theme, in the order of the web's `colors`.
public enum ColorKey: String, CaseIterable, Codable, CodingKeyRepresentable, Sendable {
    case window, sheet, raised, text, soft, accent
}

/// A typeface of a theme. The raw value is the web's key of `faces`.
public enum Face: String, CaseIterable, Codable, Sendable {
    case system, rounded
    case newYork = "new-york"
    case inter, geist, jetbrains, newsreader
    case sourceSerif = "source-serif"
    case instrumentSerif = "instrument-serif"
    case fraunces
    case dmSans = "dm-sans"
    case manrope, jakarta, bricolage, figtree
    case instrumentSans = "instrument-sans"
}

/// The line that marks the tab in front: the web's `shadow` of a shape.
public enum TabEdge: Sendable, Hashable {
    /// `cursor`: the accent, 2 points, on top, and a line on each side.
    case flush
    /// `framed`: an outline in the line color, and the accent, 2 points, on top.
    case framed
    /// `soft`: nothing.
    case none
    /// `capsule` and `affect`: an outline in the line color.
    case outline
    /// `underline`: the accent, 1 point, under the tab, on the line of the bar.
    case underline
    /// `notion`: a line of 2 points with round ends, under the tab and on the line of the bar, a little in from
    /// each side (theme-explorer.css): the text color in the group in front, the quiet text in another.
    case notion
}

/// What fills the tab in front: the web's `active` of a shape.
public enum ActiveTabFill: Sendable, Hashable {
    /// The color of its own panel (`work`), so the tab opens into what it shows.
    case surface
    /// The theme's `raised` color.
    case raised
    /// Nothing.
    case clear
}

/// The tab bar and the panels of one `TabShape`: one row of the web's table
/// `shapes`, with the CSS lengths as points. A pill (`999px`) is `.infinity`.
public struct ShapeSpec: Sendable, Hashable {
    public let label: String
    public let note: String
    public let panelRadius: Double
    public let tabRadius: Double
    public let tabMarginBlock: Double
    public let tabMarginInline: Double
    public let buttonRadius: Double
    public let edge: TabEdge
    public let activeFill: ActiveTabFill
    public let split: PanelSplit
    public let gap: Double
    /// The height of the tab bar.
    public let bar: Double

    public static func of(_ shape: TabShape) -> ShapeSpec {
        switch shape {
        case .cursor:
            return ShapeSpec(label: "Flush", note: "Square tabs with a colored top edge", panelRadius: 2, tabRadius: 0, tabMarginBlock: 0, tabMarginInline: 0, buttonRadius: 3, edge: .flush, activeFill: .surface, split: .line, gap: 8, bar: 35)
        case .framed:
            return ShapeSpec(label: "Framed", note: "Outlined tabs with a colored top edge", panelRadius: 5, tabRadius: 0, tabMarginBlock: 5, tabMarginInline: 2, buttonRadius: 4, edge: .framed, activeFill: .raised, split: .gap, gap: 8, bar: 44)
        case .soft:
            return ShapeSpec(label: "Soft", note: "Rounded tabs on a lighter fill", panelRadius: 14, tabRadius: 8, tabMarginBlock: 8, tabMarginInline: 1, buttonRadius: 8, edge: .none, activeFill: .raised, split: .gap, gap: 8, bar: 44)
        case .capsule:
            return ShapeSpec(label: "Pill", note: "Round outlined tabs", panelRadius: 18, tabRadius: .infinity, tabMarginBlock: 7, tabMarginInline: 3, buttonRadius: .infinity, edge: .outline, activeFill: .raised, split: .gap, gap: 8, bar: 44)
        case .affect:
            return ShapeSpec(label: "Card", note: "Outlined tabs with soft corners", panelRadius: 16, tabRadius: 9, tabMarginBlock: 8, tabMarginInline: 2, buttonRadius: 9, edge: .outline, activeFill: .raised, split: .gap, gap: 8, bar: 44)
        case .underline:
            return ShapeSpec(label: "Underline", note: "A colored line under the tab in front", panelRadius: 6, tabRadius: 0, tabMarginBlock: 0, tabMarginInline: 2, buttonRadius: 5, edge: .underline, activeFill: .clear, split: .line, gap: 8, bar: 35)
        case .notion:
            return ShapeSpec(label: "Notion", note: "Quiet tabs with a line in the text color under the one in front", panelRadius: 0, tabRadius: 6, tabMarginBlock: 6, tabMarginInline: 1, buttonRadius: 6, edge: .notion, activeFill: .clear, split: .line, gap: 8, bar: 40)
        }
    }
}

/// The six colors of a theme.
public struct ThemeColors: Sendable, Hashable, Codable {
    public var window: RGB
    public var sheet: RGB
    public var raised: RGB
    public var text: RGB
    public var soft: RGB
    public var accent: RGB

    public init(window: RGB, sheet: RGB, raised: RGB, text: RGB, soft: RGB, accent: RGB) {
        self.window = window
        self.sheet = sheet
        self.raised = raised
        self.text = text
        self.soft = soft
        self.accent = accent
    }

    public subscript(key: ColorKey) -> RGB {
        get {
            switch key {
            case .window: window
            case .sheet: sheet
            case .raised: raised
            case .text: text
            case .soft: soft
            case .accent: accent
            }
        }
        set {
            switch key {
            case .window: window = newValue
            case .sheet: sheet = newValue
            case .raised: raised = newValue
            case .text: text = newValue
            case .soft: soft = newValue
            case .accent: accent = newValue
            }
        }
    }
}

/// One theme as it was made: one entry of the web's `themes`.
public struct ThemeDef: Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    /// One line that says how it looks, for the picker.
    public let note: String
    public let shape: TabShape
    public let colors: ThemeColors
    /// The face of headlines.
    public let display: Face
    /// Set when the theme also changes the face of the interface.
    public let ui: Face?

    public init(id: String, name: String, note: String, shape: TabShape, colors: ThemeColors, display: Face, ui: Face?) {
        self.id = id
        self.name = name
        self.note = note
        self.shape = shape
        self.colors = colors
        self.display = display
        self.ui = ui
    }
}

/// What the owner changed of one theme. Nil, or a missing color, is the
/// theme's own value. The web's `Custom`.
public struct ThemeCustom: Sendable, Hashable, Codable {
    public var split: PanelSplit?
    public var gap: Double?
    public var radius: Double?
    public var shape: TabShape?
    /// The color of lines. Nil: the text at 9 percent.
    public var line: RGB?
    /// False hides the line under the tabs.
    public var tabLine: Bool?
    public var tabBar: Double?
    /// 0 to 100: how far the frame steps back from the work, and how much
    /// cards lift. 0 is one flat color.
    public var depth: Double?
    public var colors: [ColorKey: RGB]

    public init(split: PanelSplit? = nil, gap: Double? = nil, radius: Double? = nil, shape: TabShape? = nil, line: RGB? = nil, tabLine: Bool? = nil, tabBar: Double? = nil, depth: Double? = nil, colors: [ColorKey: RGB] = [:]) {
        self.split = split
        self.gap = gap
        self.radius = radius
        self.shape = shape
        self.line = line
        self.tabLine = tabLine
        self.tabBar = tabBar
        self.depth = depth
        self.colors = colors
    }

    /// True when it changes nothing.
    public var isEmpty: Bool {
        split == nil && gap == nil && radius == nil && shape == nil && line == nil && tabLine == nil
            && tabBar == nil && depth == nil && colors.isEmpty
    }
}

/// A theme with the owner's changes on top: the web's `lookOf`.
public struct ThemeLook: Sendable, Hashable {
    public let theme: ThemeDef
    public let shape: TabShape
    public let split: PanelSplit
    public let gap: Double
    /// The corner of panels, before a flush split makes it 0.
    public let radius: Double
    public let colors: ThemeColors
    /// The owner's line color, if any.
    public let line: RGB?
    public let tabLine: Bool
    public let tabBar: Double
    public let depth: Double

    /// Each value is the custom one when set, else the theme's own, else the
    /// one of the shape (`split`, `gap`, `radius` from `panelRadius`, `tabBar`
    /// from `bar`); `tabLine` is true and `depth` is `Themes.defaultDepth`
    /// unless changed.
    public init(_ theme: ThemeDef, custom: ThemeCustom = ThemeCustom()) {
        let shape = custom.shape ?? theme.shape
        let base = ShapeSpec.of(shape)
        var colors = theme.colors
        for (key, value) in custom.colors { colors[key] = value }
        self.theme = theme
        self.shape = shape
        self.split = custom.split ?? base.split
        self.gap = custom.gap ?? base.gap
        self.radius = custom.radius ?? base.panelRadius
        self.colors = colors
        self.line = custom.line
        self.tabLine = custom.tabLine ?? true
        self.tabBar = custom.tabBar ?? base.bar
        self.depth = custom.depth ?? Themes.defaultDepth
    }
}

/// One shadow, as one item of a CSS `box-shadow`.
public struct Shadow: Sendable, Hashable {
    public let inset: Bool
    public let x: Double
    public let y: Double
    public let blur: Double
    public let spread: Double
    public let color: RGB
    /// 0 to 1, not rounded. The web writes it with three decimals.
    public let alpha: Double

    public init(inset: Bool, x: Double, y: Double, blur: Double, spread: Double, color: RGB, alpha: Double) {
        self.inset = inset
        self.x = x
        self.y = y
        self.blur = blur
        self.spread = spread
        self.color = color
        self.alpha = alpha
    }
}

/// The values every view reads: the CSS variables that the web's
/// `ThemeExplorer` sets, and the layers of `surfacesOf`. A view never writes
/// a color, a corner or a length of its own (TODO 31.4).
public struct StyleTokens: Sendable, Hashable {
    /// The darkest, at the back.
    public let window: RGB
    public let sheet: RGB
    /// Tab bars and the panels around the work: `window` over `sheet` at 0.8 × depth.
    public let frame: RGB
    /// Chats, files, pages: `raised` over `sheet` at 0.22 × depth.
    public let work: RGB
    /// Menus, cards, the tab in front.
    public let raised: RGB
    public let text: RGB
    /// Secondary text.
    public let soft: RGB
    /// `soft` over `window` at 0.65.
    public let faint: RGB
    public let accent: RGB
    /// Lines: the owner's line color at alpha 1, or `text` at alpha 0.09.
    public let line: RGB
    public let lineAlpha: Double
    /// A hover wash: `text` at this alpha (the web's `--theme-tint`).
    public let tintAlpha: Double
    /// A pressed or selected wash: `text` at this alpha (`--theme-press`).
    public let pressAlpha: Double
    /// 0 when the split is `line`: flush panels have square corners.
    public let panelRadius: Double
    /// 0 when the split is `line`.
    public let gap: Double
    public let split: PanelSplit
    public let shape: TabShape
    public let spec: ShapeSpec
    /// The tab in front takes `work` (the shape's fill is `surface`).
    public let fillsTab: Bool
    /// A full line between the tabs and what they show.
    public let tabLine: Bool
    public let tabBar: Double
    public let depth: Double
    /// Panels apart float on the window. The outline in the line color is
    /// drawn as a border and is not in this list: the lit top edge
    /// (`text` at 0.06 × depth, inset, y 1), then two shadows under the panel
    /// (black at 0.45 × depth: y 1, blur 2; black at 0.9 × depth: y 18,
    /// blur 40, spread -22).
    public let panelShadow: [Shadow]
    /// A card on the work, the four items of the web's `card`, in order:
    /// an inset outline (`text` at 0.07 × depth, spread 1), the lit top edge
    /// (`text` at 0.06 × depth, inset, y 1), black at 0.3 × depth (y 1,
    /// blur 2), black at 0.75 × depth (y 12, blur 28, spread -16).
    public let cardShadow: [Shadow]
    public let display: Face
    /// The face of the interface: the theme's `ui`, else `system`.
    public let body: Face
    /// Part 22, card A2208. The colors of code, which go with every theme: the editor and the diff draw in them.
    public let code: CodeColors

    public init(_ look: ThemeLook, code: CodeColors = CodeColors()) {
        let d = look.depth / 100
        let colors = look.colors
        let spec = ShapeSpec.of(look.shape)
        let flush = look.split == .line
        // The web's `light` and `dark`: the alpha is `alpha * d`, not rounded.
        func light(_ alpha: Double, inset: Bool, x: Double = 0, y: Double, blur: Double, spread: Double = 0) -> Shadow {
            Shadow(inset: inset, x: x, y: y, blur: blur, spread: spread, color: colors.text, alpha: alpha * d)
        }
        func dark(_ alpha: Double, y: Double, blur: Double, spread: Double = 0) -> Shadow {
            Shadow(inset: false, x: 0, y: y, blur: blur, spread: spread, color: RGB(red: 0, green: 0, blue: 0), alpha: alpha * d)
        }
        self.window = colors.window
        self.sheet = colors.sheet
        self.frame = RGB.mix(colors.window, colors.sheet, 0.8 * d)
        self.work = RGB.mix(colors.raised, colors.sheet, 0.22 * d)
        self.raised = colors.raised
        self.text = colors.text
        self.soft = colors.soft
        self.faint = RGB.mix(colors.soft, colors.window, 0.65)
        self.accent = colors.accent
        self.line = look.line ?? colors.text
        self.lineAlpha = look.line == nil ? 0.09 : 1
        self.tintAlpha = Themes.tintAlpha
        self.pressAlpha = Themes.pressAlpha
        self.panelRadius = flush ? 0 : look.radius
        self.gap = flush ? 0 : look.gap
        self.split = look.split
        self.shape = look.shape
        self.spec = spec
        self.fillsTab = spec.activeFill == .surface
        self.tabLine = look.tabLine
        self.tabBar = look.tabBar
        self.depth = look.depth
        self.panelShadow = [
            light(0.06, inset: true, y: 1, blur: 0),
            dark(0.45, y: 1, blur: 2),
            dark(0.9, y: 18, blur: 40, spread: -22),
        ]
        self.cardShadow = [
            light(0.07, inset: true, y: 0, blur: 0, spread: 1),
            light(0.06, inset: true, y: 1, blur: 0),
            dark(0.3, y: 1, blur: 2),
            dark(0.75, y: 12, blur: 28, spread: -16),
        ]
        self.display = look.theme.display
        self.body = look.theme.ui ?? .system
        self.code = code
    }
}

/// The catalog of themes.
public enum Themes {
    /// How much depth a theme has until the owner changes it, out of 100.
    public static let defaultDepth: Double = 70
    /// Hover and pressed washes: the web's `--theme-tint` and `--theme-press`.
    public static let tintAlpha: Double = 0.05
    public static let pressAlpha: Double = 0.09

    /// The 22 themes of the web, in its order, with its exact ids, names,
    /// notes, shapes, colors and faces. The first is the default.
    public static let all: [ThemeDef] = catalog

    /// The theme with this id, or nil.
    public static func named(_ id: String) -> ThemeDef? {
        all.first { $0.id == id }
    }
}

/// What the owner picked and changed, saved with the settings of the app and
/// sent to the phone with them (TODO 31.4).
public struct StyleSettings: Sendable, Hashable, Codable {
    /// The theme in front.
    public var themeID: String
    /// The owner's changes of each theme, by id. A theme with no change has no entry.
    public var customs: [String: ThemeCustom]
    /// Part 22, card A2208. The preset of the code colors, an id of `CodePresets.all`.
    public var codePreset: String
    /// The owner's color of each role of code, over the preset. A role with none takes the preset's.
    public var codeColors: [CodeRole: RGB]

    /// The first theme, with no change, and the first preset of the code colors.
    public init() {
        themeID = Themes.all[0].id
        customs = [:]
        codePreset = CodePresets.all[0].id
        codeColors = [:]
    }

    /// Settings saved before card A2208 have no code colors: they load with the first preset.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        themeID = try container.decode(String.self, forKey: .themeID)
        customs = try container.decode([String: ThemeCustom].self, forKey: .customs)
        codePreset = try container.decodeIfPresent(String.self, forKey: .codePreset) ?? CodePresets.all[0].id
        codeColors = try container.decodeIfPresent([CodeRole: RGB].self, forKey: .codeColors) ?? [:]
    }

    /// The theme in front with its changes. An id that no theme has gives
    /// the first theme, so an old setting never breaks the app.
    public var look: ThemeLook {
        let theme = Themes.named(themeID) ?? Themes.all[0]
        return ThemeLook(theme, custom: customs[theme.id] ?? ThemeCustom())
    }

    /// The code colors in front. An id that no preset has gives the first preset.
    public var code: CodeColors {
        CodeColors(preset: CodePresets.named(codePreset) ?? CodePresets.all[0], custom: codeColors)
    }

    /// True when the code colors are not the first preset with no color of the owner.
    public var codeIsChanged: Bool {
        code.preset.id != CodePresets.all[0].id || !codeColors.isEmpty
    }

    /// Sets the changes of one theme. An empty change removes its entry.
    public mutating func setCustom(_ custom: ThemeCustom, for themeID: String) {
        customs[themeID] = custom.isEmpty ? nil : custom
    }

    /// Sets the owner's color of one role. Nil, or the color the preset gives the role, removes it, as the web's
    /// `setCodeColor`: the row reads as unchanged again.
    public mutating func setCodeColor(_ color: RGB?, for role: CodeRole) {
        codeColors[role] = nil
        if let color, color != code[role] { codeColors[role] = color }
    }
}
