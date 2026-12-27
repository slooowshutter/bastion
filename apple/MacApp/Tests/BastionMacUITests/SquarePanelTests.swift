import BastionKit
import Testing

@testable import BastionMacUI

@Test func a904_quietPanelsStayFlushAcrossThemesAndColorChanges() {
    for theme in Themes.all {
        for custom in [ThemeCustom(), ThemeCustom(shape: .soft, colors: [.accent: theme.colors.text])] {
            let tokens = StyleTokens(Quiet.look(for: theme, custom: custom, enabled: true))
            #expect(tokens.split == .line)
            #expect(tokens.groupGap == DockMetrics.line)
            #expect(tokens.gap == 0)
            #expect(tokens.panelRadius == 0)
            if let accent = custom.colors[.accent] {
                #expect(tokens.accent == accent)
            }
        }
        let classic = Quiet.look(for: theme, custom: ThemeCustom(), enabled: false)
        #expect(classic == ThemeLook(theme))
    }
}

@Test func a904_quietPanelsHonorExplicitGapsAndReturnToSquareOnReset() throws {
    let graphite = try #require(Themes.named("graphite"))
    var custom = ThemeCustom(split: .gap, gap: 12, radius: 6)
    let apart = StyleTokens(Quiet.look(for: graphite, custom: custom, enabled: true))
    #expect(apart.groupGap == 12)
    #expect(apart.panelRadius == 6)

    custom.split = nil
    let flush = StyleTokens(Quiet.look(for: graphite, custom: custom, enabled: true))
    #expect(flush.groupGap == DockMetrics.line)
    #expect(flush.panelRadius == 0)
}
