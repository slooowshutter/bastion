import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func studioMac_followsAppearanceAndPreservesCustomThemes() {
    let previous = Quiet.on
    Quiet.on = true
    defer { Quiet.on = previous }
    var settings = StyleSettings()
    let dark = Quiet.tokens(for: settings, light: false)
    let paper = Quiet.tokens(for: settings, light: true)
    #expect(dark.frame.hex == "#201e1c")
    #expect(dark.work.hex == "#181615")
    #expect(paper.frame.hex == "#eeefea")
    #expect(paper.work.hex == "#fffefa")
    #expect(paper.isLight && !dark.isLight)
    #expect(paper.code[.text].red < paper.work.red)
    settings.themeID = "clay"
    #expect(Quiet.tokens(for: settings, light: false) == Quiet.tokens(for: settings, light: true))
}
