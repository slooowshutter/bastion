import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

/// On a light theme the page, its sheet and its rows are one color: a button's wash must be darker than it, as a
/// white wash is lighter and so is not seen.
@MainActor @Test func bug_theButtonsOfTheNetworkPageShowOnALightTheme() throws {
    _ = NSApplication.shared
    let suite = "bastion.test.buglightbuttons.\(UUID().uuidString)"
    defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
    let style = StyleModel(defaults: try #require(UserDefaults(suiteName: suite)))
    style.select("graphite")
    let paper = RGB(red: 0xf3, green: 0xf2, blue: 0xef)
    style.setCustom(
        ThemeCustom(colors: [
            .window: paper, .sheet: paper, .raised: paper, .text: RGB(red: 0x1f, green: 0x1e, blue: 0x1c),
            .soft: RGB(red: 0x64, green: 0x62, blue: 0x5d), .accent: RGB(red: 0x9a, green: 0x6b, blue: 0x2c),
        ]), for: "graphite")
    let png = try #require(try SettingsWindowController.networkPicture(style: style, sample: "tested"))
    let bitmap = try #require(NSBitmapImageRep(data: png))
    var raw = [Int](repeating: 0, count: bitmap.samplesPerPixel)
    var sums: [Int] = []
    for y in 0..<bitmap.pixelsHigh {
        for x in 0..<bitmap.pixelsWide {
            bitmap.getPixel(&raw, atX: x, y: y)
            sums.append(raw[0] + raw[1] + raw[2])
        }
    }
    let page = Dictionary(grouping: sums, by: { $0 }).max { $0.value.count < $1.value.count }?.key ?? 0
    let lighter = sums.filter { $0 > page }.count
    #expect(lighter == 0, "\(lighter) pixels are lighter than the page: a white wash")
}
