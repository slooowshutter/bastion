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
        notBuilt("A901")
    }

    /// `#rrggbb` in lower case.
    public var hex: String {
        notBuilt("A901")
    }

    /// Throws `DecodingError.dataCorrupted` for a string that `init?(hex:)` refuses.
    public init(from decoder: any Decoder) throws {
        notBuilt("A901")
    }

    public func encode(to encoder: any Encoder) throws {
        notBuilt("A901")
    }

    /// `top` over `under` at `amount` (0 to 1): each channel is
    /// `top * amount + under * (1 - amount)`, rounded as JavaScript's
    /// `Math.round` (a half goes up). The web's `mix`.
    public static func mix(_ top: RGB, _ under: RGB, _ amount: Double) -> RGB {
        notBuilt("A901")
    }
}

/// How the tabs of a theme look, and the corners of its panels.
public enum TabShape: String, CaseIterable, Codable, Sendable {
    case cursor, framed, soft, capsule, underline, affect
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
        notBuilt("A901")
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
        get { notBuilt("A901") }
        set { notBuilt("A901") }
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
        notBuilt("A901")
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
        notBuilt("A901")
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

    public init(_ look: ThemeLook) {
        notBuilt("A901")
    }
}

/// The catalog of themes.
public enum Themes {
    /// How much depth a theme has until the owner changes it, out of 100.
    public static let defaultDepth: Double = 70
    /// Hover and pressed washes: the web's `--theme-tint` and `--theme-press`.
    public static let tintAlpha: Double = 0.05
    public static let pressAlpha: Double = 0.09

    /// The 21 themes of the web, in its order, with its exact ids, names,
    /// notes, shapes, colors and faces. The first is the default.
    public static var all: [ThemeDef] {
        notBuilt("A901")
    }

    /// The theme with this id, or nil.
    public static func named(_ id: String) -> ThemeDef? {
        notBuilt("A901")
    }
}

/// What the owner picked and changed, saved with the settings of the app and
/// sent to the phone with them (TODO 31.4).
public struct StyleSettings: Sendable, Hashable, Codable {
    /// The theme in front.
    public var themeID: String
    /// The owner's changes of each theme, by id. A theme with no change has no entry.
    public var customs: [String: ThemeCustom]

    /// The first theme, with no change.
    public init() {
        notBuilt("A901")
    }

    /// The theme in front with its changes. An id that no theme has gives
    /// the first theme, so an old setting never breaks the app.
    public var look: ThemeLook {
        notBuilt("A901")
    }

    /// Sets the changes of one theme. An empty change removes its entry.
    public mutating func setCustom(_ custom: ThemeCustom, for themeID: String) {
        notBuilt("A901")
    }
}
