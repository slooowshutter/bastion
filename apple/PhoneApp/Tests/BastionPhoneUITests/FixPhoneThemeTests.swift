import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

// Fix wave, brief "kit", item 8: the phone reads the Graphite colors that
// `Themes.swift` holds, and shows the same colors as when it copied them.

@Test func fix_thePhoneTakesTheGraphiteColorsOfTheTheme() {
    typealias C = PhoneTheme.Color
    // The hex values that the phone wrote before.
    #expect(C.bg == Color(hex: 0x161615))
    #expect(C.raised == Color(hex: 0x30302e))
    #expect(C.text == Color(hex: 0xedecea))
    #expect(C.soft == Color(hex: 0xa9a8a4))
    #expect(C.accent == Color(hex: 0xd9c7a5))
    #expect(C.line == Color(hex: 0xedecea).opacity(0.09))
    #expect(C.lineStrong == Color(hex: 0xedecea).opacity(0.14))
    #expect(C.codeWash == Color(hex: 0xedecea).opacity(0.09))
    #expect(C.linkLine == Color(hex: 0xedecea).opacity(0.35))
    // And they are the theme's.
    let graphite = Themes.named("graphite")?.colors
    #expect(graphite?.window.hex == "#161615")
    #expect(graphite?.text.hex == "#edecea")
}
