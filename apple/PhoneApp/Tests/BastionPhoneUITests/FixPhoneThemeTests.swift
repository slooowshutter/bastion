import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

// The phone uses the Drawer palette (1 Dec 2026) with dynamic Light and Dark
// colors via `PhoneTheme.pair`. Verify both modes resolve cleanly and that
// BastionKit keeps its Graphite theme intact.

#if os(macOS)
import AppKit

private func resolvedRGB(_ color: Color, dark: Bool) -> (r: Int, g: Int, b: Int) {
    let name: NSAppearance.Name = dark ? .darkAqua : .aqua
    var result = (-1, -1, -1)
    if let appearance = NSAppearance(named: name) {
        appearance.performAsCurrentDrawingAppearance {
            if let srgb = NSColor(color).usingColorSpace(.sRGB) {
                result = (
                    Int(round(srgb.redComponent * 255)),
                    Int(round(srgb.greenComponent * 255)),
                    Int(round(srgb.blueComponent * 255))
                )
            }
        }
    }
    return result
}

private func hexRGB(_ value: UInt32) -> (r: Int, g: Int, b: Int) {
    (Int((value >> 16) & 0xff), Int((value >> 8) & 0xff), Int(value & 0xff))
}

@Test func fix_thePhoneTakesTheGraphiteColorsOfTheTheme() {
    typealias C = PhoneTheme.Color
    // Dark mode Drawer palette
    #expect(resolvedRGB(C.bg, dark: true) == hexRGB(0x262624))
    #expect(resolvedRGB(C.drawer, dark: true) == hexRGB(0x1C1B19))
    #expect(resolvedRGB(C.surface, dark: true) == hexRGB(0x30302E))
    #expect(resolvedRGB(C.raised, dark: true) == hexRGB(0x141413))
    #expect(resolvedRGB(C.text, dark: true) == hexRGB(0xF5F3EE))
    #expect(resolvedRGB(C.soft, dark: true) == hexRGB(0xA29E96))
    #expect(resolvedRGB(C.accent, dark: true) == hexRGB(0xD97757))
    // Light mode Drawer palette
    #expect(resolvedRGB(C.bg, dark: false) == hexRGB(0xFAF9F5))
    #expect(resolvedRGB(C.drawer, dark: false) == hexRGB(0xF1EEE6))
    #expect(resolvedRGB(C.surface, dark: false) == hexRGB(0xFFFFFF))
    #expect(resolvedRGB(C.raised, dark: false) == hexRGB(0xECE7DD))
    #expect(resolvedRGB(C.text, dark: false) == hexRGB(0x1F1E1B))
    #expect(resolvedRGB(C.soft, dark: false) == hexRGB(0x74706A))
    #expect(resolvedRGB(C.accent, dark: false) == hexRGB(0xC96442))
    // BastionKit Graphite theme remains intact
    let graphite = Themes.named("graphite")?.colors
    #expect(graphite?.window.hex == "#161615")
    #expect(graphite?.text.hex == "#edecea")
}
#endif
