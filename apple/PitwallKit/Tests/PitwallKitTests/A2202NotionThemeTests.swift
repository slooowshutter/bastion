import Foundation
import Testing

@testable import PitwallKit

// Tests of part 22, card A2202 (CONTRACTS-22.md 2.2): the Notion theme of the web (theme-explorer.tsx 67) and its
// shape (82), checked against the golden values that the web's own code makes (`A901StyleGolden.swift`).

private struct Golden: Decodable {
    struct Entry: Decodable {
        let id, name, note, shape, display: String
        let colors: [String]
        let ui: String?
    }

    struct Custom: Decodable {
        let split: String?
        let gap, radius, tabBar, depth: Double?
        let shape, line: String?
        let tabLine: Bool?
        let colors: [String: String]?
    }

    struct Tokens: Decodable {
        let window, sheet, frame, work, raised, text, soft, faint, accent: String
        let line: String?
        let lineAlpha, panelRadius, gap, tabBar, depth: Double
        let fillsTab, tabLine: Bool
        let panelShadow, cardShadow, shape, split, display: String
        let ui: String?
    }

    struct Row: Decodable {
        let theme, change: String
        let custom: Custom
        let tokens: Tokens
    }

    let catalog: [Entry]
    let rows: [Row]
}

private func golden() throws -> Golden {
    try JSONDecoder().decode(Golden.self, from: Data(a901Golden.utf8))
}

/// A shadow as the web's `surfacesOf` writes it.
private func css(_ shadow: Shadow) -> String {
    func length(_ value: Double) -> String { value == 0 ? "0" : "\(Int(value))px" }
    var parts: [String] = shadow.inset ? ["inset"] : []
    parts += [length(shadow.x), length(shadow.y), length(shadow.blur)]
    if shadow.spread != 0 { parts.append(length(shadow.spread)) }
    let color = shadow.color
    parts.append("rgba(\(color.red),\(color.green),\(color.blue),\(String(format: "%.3f", shadow.alpha)))")
    return parts.joined(separator: " ")
}

@Test func a2202_theNotionThemeIsTheWebsBetweenTerminalAndAffect() throws {
    let ids = Themes.all.map(\.id)
    #expect(ids.count == 22)
    #expect(Array(ids.suffix(3)) == ["terminal", "notion", "affect"])
    let entry = try #require(try golden().catalog.first { $0.id == "notion" })
    let notion = try #require(Themes.named("notion"))
    #expect(notion.name == "Notion" && notion.name == entry.name)
    #expect(notion.note == entry.note)
    #expect(notion.shape == .notion && entry.shape == "notion")
    #expect(ColorKey.allCases.map { notion.colors[$0].hex } == ["#252525", "#191919", "#262626", "#d4d4d4", "#9b9b9b", "#2383e2"])
    #expect(ColorKey.allCases.map { notion.colors[$0].hex } == entry.colors)
    #expect(notion.display == .system && notion.ui == nil && entry.ui == nil)
}

@Test func a2202_theNotionTokensAreTheGoldensAsMadeAndWithEachChange() throws {
    let rows = try golden().rows.filter { $0.theme == "notion" }
    #expect(rows.map(\.change) == ["own", "flat", "lined", "recolored"])
    let notion = try #require(Themes.named("notion"))
    for row in rows {
        var colors: [ColorKey: RGB] = [:]
        for (key, hex) in row.custom.colors ?? [:] { colors[try #require(ColorKey(rawValue: key))] = try #require(RGB(hex: hex)) }
        let custom = ThemeCustom(
            split: try row.custom.split.map { try #require(PanelSplit(rawValue: $0)) }, gap: row.custom.gap, radius: row.custom.radius,
            shape: try row.custom.shape.map { try #require(TabShape(rawValue: $0)) }, line: try row.custom.line.map { try #require(RGB(hex: $0)) },
            tabLine: row.custom.tabLine, tabBar: row.custom.tabBar, depth: row.custom.depth, colors: colors)
        let tokens = StyleTokens(ThemeLook(notion, custom: custom))
        let want = row.tokens
        let change = row.change
        #expect([tokens.window, tokens.sheet, tokens.frame, tokens.work, tokens.raised].map(\.hex) == [want.window, want.sheet, want.frame, want.work, want.raised], "\(change)")
        #expect([tokens.text, tokens.soft, tokens.faint, tokens.accent].map(\.hex) == [want.text, want.soft, want.faint, want.accent], "\(change)")
        #expect(tokens.line.hex == (want.line ?? want.text) && tokens.lineAlpha == want.lineAlpha, "\(change)")
        #expect(tokens.panelRadius == want.panelRadius && tokens.gap == want.gap && tokens.fillsTab == want.fillsTab, "\(change)")
        #expect(tokens.tabLine == want.tabLine && tokens.tabBar == want.tabBar && tokens.depth == want.depth, "\(change)")
        #expect(tokens.shape.rawValue == want.shape && tokens.split.rawValue == want.split, "\(change)")
        #expect(tokens.display.rawValue == want.display && tokens.body.rawValue == (want.ui ?? "system"), "\(change)")
        let outline = "inset 0 0 0 1px var(--theme-line), "
        #expect(tokens.panelShadow.map(css).joined(separator: ", ") == String(want.panelShadow.dropFirst(outline.count)), "\(change)")
        #expect(tokens.cardShadow.map(css).joined(separator: ", ") == want.cardShadow, "\(change)")
    }
    // As made: flush, square, no fill in front, a bar of 40.
    let own = StyleTokens(ThemeLook(notion))
    #expect(own.split == .line && own.panelRadius == 0 && !own.fillsTab && own.tabBar == 40 && own.spec.edge == .notion)
}

@Test func a2202_theNotionShapeIsTheWebsRow() throws {
    #expect(TabShape(rawValue: "notion") == .notion)
    let spec = ShapeSpec.of(.notion)
    #expect(spec.label == "Notion" && spec.note == "Quiet tabs with a line in the text color under the one in front")
    #expect(spec.panelRadius == 0 && spec.tabRadius == 6 && spec.buttonRadius == 6)
    #expect(spec.tabMarginBlock == 6 && spec.tabMarginInline == 1)
    #expect(spec.edge == .notion && spec.activeFill == .clear)
    #expect(spec.split == .line && spec.gap == 8 && spec.bar == 40)
    // Its own edge: no other shape draws it, and every shape keeps a label of its own.
    #expect(TabShape.allCases.filter { ShapeSpec.of($0).edge == .notion } == [.notion])
    #expect(Set(TabShape.allCases.map { ShapeSpec.of($0).label }).count == TabShape.allCases.count)
    // Another theme takes the shape as a change of the owner.
    let graphite = try #require(Themes.named("graphite"))
    let look = ThemeLook(graphite, custom: ThemeCustom(shape: .notion))
    #expect(look.shape == .notion && look.split == .line && look.tabBar == 40 && look.radius == 0)
}

@Test func a2202_aStyleSavedBeforeThisCardStillLoads() throws {
    // As the app of card A901 saved it: the theme in front and the changes of two themes.
    let before = ##"{"customs":{"clay":{"colors":{"accent":"#ff8800"},"depth":0,"shape":"underline"},"affect":{"colors":{},"split":"gap","tabLine":false}},"themeID":"affect"}"##
    let old = try JSONDecoder().decode(StyleSettings.self, from: Data(before.utf8))
    #expect(old.themeID == "affect" && old.look.theme.id == "affect")
    #expect(old.look.split == .gap && !old.look.tabLine && old.look.shape == .affect)
    #expect(old.customs["clay"] == ThemeCustom(shape: .underline, depth: 0, colors: [.accent: RGB(red: 255, green: 136, blue: 0)]))
    #expect(try JSONDecoder().decode(StyleSettings.self, from: try JSONEncoder().encode(old)) == old)

    // The Notion theme and its shape, as another theme's change, keep through a save.
    var settings = old
    settings.themeID = "notion"
    settings.setCustom(ThemeCustom(shape: .notion), for: "graphite")
    let data = try JSONEncoder().encode(settings)
    #expect(String(decoding: data, as: UTF8.self).contains(#""shape":"notion""#))
    let again = try JSONDecoder().decode(StyleSettings.self, from: data)
    #expect(again == settings && again.look.theme.id == "notion" && again.look.shape == .notion)
}
