import Foundation
import Testing

@testable import BastionKit

// Tests of card A901: the themes of the testing UI as Swift values. The
// expected values come from the web's own code (`A901StyleGolden.swift`,
// made by `scripts/gen-style-golden.mjs`), for every theme, as made and with
// three changes of the owner.

private struct Golden: Decodable {
    struct Entry: Decodable {
        let id: String
        let name: String
        let note: String
        let shape: String
        let colors: [String]
        let display: String
        let ui: String?
    }

    struct Custom: Decodable {
        let split: String?
        let gap: Double?
        let radius: Double?
        let shape: String?
        let line: String?
        let tabLine: Bool?
        let tabBar: Double?
        let depth: Double?
        let colors: [String: String]?
    }

    struct Tokens: Decodable {
        let window, sheet, frame, work, raised, text, soft, faint, accent: String
        let line: String?
        let lineAlpha: Double
        let panelRadius, gap: Double
        let fillsTab: Bool
        let panelShadow, cardShadow: String
        let tabLine: Bool
        let tabBar, depth: Double
        let shape, split, display: String
        let ui: String?
    }

    struct Row: Decodable {
        let theme: String
        let change: String
        let custom: Custom
        let tokens: Tokens
    }

    let catalog: [Entry]
    let rows: [Row]
}

private func golden() throws -> Golden {
    try JSONDecoder().decode(Golden.self, from: Data(a901Golden.utf8))
}

private func custom(_ value: Golden.Custom) throws -> ThemeCustom {
    var colors: [ColorKey: RGB] = [:]
    for (key, hex) in value.colors ?? [:] {
        colors[try #require(ColorKey(rawValue: key))] = try #require(RGB(hex: hex))
    }
    return ThemeCustom(
        split: try value.split.map { try #require(PanelSplit(rawValue: $0)) },
        gap: value.gap,
        radius: value.radius,
        shape: try value.shape.map { try #require(TabShape(rawValue: $0)) },
        line: try value.line.map { try #require(RGB(hex: $0)) },
        tabLine: value.tabLine,
        tabBar: value.tabBar,
        depth: value.depth,
        colors: colors
    )
}

/// One shadow as the web writes it in `surfacesOf`.
private func css(_ shadow: Shadow) -> String {
    func length(_ value: Double) -> String { value == 0 ? "0" : "\(Int(value))px" }
    var parts: [String] = shadow.inset ? ["inset"] : []
    parts += [length(shadow.x), length(shadow.y), length(shadow.blur)]
    if shadow.spread != 0 { parts.append(length(shadow.spread)) }
    let color = shadow.color
    parts.append("rgba(\(color.red),\(color.green),\(color.blue),\(String(format: "%.3f", shadow.alpha)))")
    return parts.joined(separator: " ")
}

@Test func a901_catalogIsTheWebsList() throws {
    let expected = try golden().catalog
    let themes = Themes.all
    #expect(themes.map(\.id) == expected.map(\.id))
    for (theme, entry) in zip(themes, expected) {
        #expect(theme.name == entry.name)
        #expect(theme.note == entry.note)
        #expect(theme.shape.rawValue == entry.shape)
        #expect(ColorKey.allCases.map { theme.colors[$0].hex } == entry.colors.map { $0.lowercased() })
        #expect(theme.display.rawValue == entry.display)
        #expect(theme.ui?.rawValue == entry.ui)
        #expect(Themes.named(entry.id) == theme)
    }
    #expect(Themes.named("no-such-theme") == nil)
}

@Test func a901_tokensAreTheWebsForEveryThemeAndChange() throws {
    let rows = try golden().rows
    #expect(rows.count == 84)
    for row in rows {
        let theme = try #require(Themes.named(row.theme))
        let tokens = StyleTokens(ThemeLook(theme, custom: try custom(row.custom)))
        let want = row.tokens
        let where_ = "\(row.theme), \(row.change)"
        #expect(tokens.window.hex == want.window, "\(where_)")
        #expect(tokens.sheet.hex == want.sheet, "\(where_)")
        #expect(tokens.frame.hex == want.frame, "\(where_)")
        #expect(tokens.work.hex == want.work, "\(where_)")
        #expect(tokens.raised.hex == want.raised, "\(where_)")
        #expect(tokens.text.hex == want.text, "\(where_)")
        #expect(tokens.soft.hex == want.soft, "\(where_)")
        #expect(tokens.faint.hex == want.faint, "\(where_)")
        #expect(tokens.accent.hex == want.accent, "\(where_)")
        #expect(tokens.line.hex == (want.line ?? want.text), "\(where_)")
        #expect(tokens.lineAlpha == want.lineAlpha, "\(where_)")
        #expect(tokens.tintAlpha == Themes.tintAlpha)
        #expect(tokens.pressAlpha == Themes.pressAlpha)
        #expect(tokens.panelRadius == want.panelRadius, "\(where_)")
        #expect(tokens.gap == want.gap, "\(where_)")
        #expect(tokens.fillsTab == want.fillsTab, "\(where_)")
        #expect(tokens.tabLine == want.tabLine, "\(where_)")
        #expect(tokens.tabBar == want.tabBar, "\(where_)")
        #expect(tokens.depth == want.depth, "\(where_)")
        #expect(tokens.shape.rawValue == want.shape, "\(where_)")
        #expect(tokens.spec == ShapeSpec.of(tokens.shape), "\(where_)")
        #expect(tokens.split.rawValue == want.split, "\(where_)")
        #expect(tokens.display.rawValue == want.display, "\(where_)")
        #expect(tokens.body.rawValue == (want.ui ?? "system"), "\(where_)")
        let outline = "inset 0 0 0 1px var(--theme-line), "
        #expect(want.panelShadow.hasPrefix(outline))
        #expect(tokens.panelShadow.map(css).joined(separator: ", ") == String(want.panelShadow.dropFirst(outline.count)), "\(where_)")
        #expect(tokens.cardShadow.map(css).joined(separator: ", ") == want.cardShadow, "\(where_)")
    }
}

@Test func a901_shapesAreTheWebsTable() {
    let cursor = ShapeSpec.of(.cursor)
    #expect(cursor.panelRadius == 2 && cursor.tabRadius == 0 && cursor.buttonRadius == 3)
    #expect(cursor.edge == .flush && cursor.activeFill == .surface && cursor.split == .line && cursor.bar == 35)
    let capsule = ShapeSpec.of(.capsule)
    #expect(capsule.tabRadius == .infinity && capsule.buttonRadius == .infinity)
    #expect(capsule.tabMarginBlock == 7 && capsule.tabMarginInline == 3 && capsule.edge == .outline)
    let underline = ShapeSpec.of(.underline)
    #expect(underline.edge == .underline && underline.activeFill == .clear && underline.split == .line)
    let soft = ShapeSpec.of(.soft)
    #expect(soft.edge == TabEdge.none && soft.activeFill == .raised && soft.panelRadius == 14 && soft.bar == 44)
    #expect(ShapeSpec.of(.framed).edge == .framed)
    #expect(ShapeSpec.of(.affect).panelRadius == 16)
    #expect(Set(TabShape.allCases.map { ShapeSpec.of($0).label }).count == TabShape.allCases.count)
}

@Test func a901_hexReadsWhatTheWebReads() {
    #expect(RGB(hex: "#abc")?.hex == "#aabbcc")
    #expect(RGB(hex: "ABCDEF")?.hex == "#abcdef")
    #expect(RGB(hex: " #11223344 ")?.hex == "#112233")
    #expect(RGB(hex: "#1234")?.hex == "#112233")
    #expect(RGB(hex: "#12345") == nil)
    #expect(RGB(hex: "") == nil)
    #expect(RGB(hex: "blue") == nil)
    #expect(RGB(hex: "#gggggg") == nil)
    #expect(RGB(red: 1, green: 2, blue: 255).hex == "#0102ff")
}

@Test func a901_mixRoundsAHalfUp() {
    let one = RGB(red: 1, green: 3, blue: 255)
    let zero = RGB(red: 0, green: 0, blue: 0)
    #expect(RGB.mix(one, zero, 0.5) == RGB(red: 1, green: 2, blue: 128))
    #expect(RGB.mix(one, zero, 1) == one)
    #expect(RGB.mix(one, zero, 0) == zero)
}

@Test func a901_settingsKeepAndCodeTheChanges() throws {
    var settings = StyleSettings()
    #expect(settings.themeID == Themes.all.first?.id)
    #expect(settings.customs.isEmpty)
    #expect(settings.look.theme == Themes.all.first)

    settings.themeID = "clay"
    let change = ThemeCustom(depth: 0, colors: [.accent: RGB(red: 255, green: 136, blue: 0)])
    settings.setCustom(change, for: "clay")
    #expect(settings.look.colors.accent.hex == "#ff8800")
    #expect(settings.look.depth == 0)

    let data = try JSONEncoder().encode(settings)
    let text = String(decoding: data, as: UTF8.self)
    #expect(text.contains("\"accent\":\"#ff8800\""), "a color is one string, keyed by its name: \(text)")
    #expect(try JSONDecoder().decode(StyleSettings.self, from: data) == settings)
    #expect(throws: DecodingError.self) { try JSONDecoder().decode(RGB.self, from: Data("\"nope\"".utf8)) }

    settings.setCustom(ThemeCustom(), for: "clay")
    #expect(settings.customs["clay"] == nil)
    #expect(ThemeCustom().isEmpty && !change.isEmpty)

    settings.themeID = "gone"
    #expect(settings.look.theme == Themes.all.first)
}
