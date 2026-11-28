import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Tests of card A904: the style model, the AppKit helpers and the Dev menu.

@MainActor
private final class Counter: NSObject {
    var count = 0
    init(_ model: StyleModel) {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(posted), name: StyleModel.didChange, object: model)
    }
    @objc private func posted() { count += 1 }
}

@MainActor
private func withDefaults<T>(_ body: (UserDefaults, String) throws -> T) rethrows -> T {
    let name = "a904-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defer { defaults.removePersistentDomain(forName: name) }
    return try body(defaults, name)
}

@MainActor
@Suite struct A904StyleTests {
    @Test func a904_newModelHasFirstTheme() {
        withDefaults { defaults, _ in
            let model = StyleModel(defaults: defaults)
            #expect(model.settings == StyleSettings())
            #expect(model.settings.themeID == Themes.all[0].id)
            #expect(model.tokens == StyleTokens.of(Themes.all[0].id))
            #expect(defaults.object(forKey: StyleModel.defaultsKey) == nil)
        }
    }

    @Test func a904_selectSavesAndReloads() {
        withDefaults { defaults, _ in
            let model = StyleModel(defaults: defaults)
            model.select("clay")
            #expect(model.settings.themeID == "clay")
            #expect(model.tokens == StyleTokens.of("clay"))
            #expect(StyleModel(defaults: defaults).settings.themeID == "clay")
        }
    }

    @Test func a904_selectUnknownOrSamePostsAndSavesNothing() {
        withDefaults { defaults, _ in
            let model = StyleModel(defaults: defaults)
            let counter = Counter(model)
            model.select("no-such-theme")
            model.select(Themes.all[0].id)
            #expect(counter.count == 0)
            #expect(defaults.object(forKey: StyleModel.defaultsKey) == nil)
            model.select("clay")
            let saved = defaults.data(forKey: StyleModel.defaultsKey)
            #expect(counter.count == 1)
            model.select("clay")
            model.select("no-such-theme")
            #expect(counter.count == 1)
            #expect(defaults.data(forKey: StyleModel.defaultsKey) == saved)
        }
    }

    @Test func a904_stepWrapsRoundTheEnds() {
        withDefaults { defaults, _ in
            let model = StyleModel(defaults: defaults)
            model.step(by: -1)
            #expect(model.settings.themeID == Themes.all[Themes.all.count - 1].id)
            model.step(by: 1)
            #expect(model.settings.themeID == Themes.all[0].id)
            model.step(by: 1)
            #expect(model.settings.themeID == Themes.all[1].id)
        }
    }

    @Test func a904_customDepthZeroIsOneFlatColor() {
        withDefaults { defaults, _ in
            let model = StyleModel(defaults: defaults)
            let counter = Counter(model)
            let id = model.settings.themeID
            model.setCustom(ThemeCustom(depth: 0), for: id)
            #expect(model.tokens.frame == model.tokens.sheet)
            #expect(model.tokens.work == model.tokens.sheet)
            #expect(counter.count == 1)
            #expect(StyleModel(defaults: defaults).tokens.work == model.tokens.sheet)
            model.setCustom(ThemeCustom(depth: 0), for: id)
            #expect(counter.count == 1)
        }
    }

    @Test func a904_badDataGivesDefaultsAndStaysUntilNextChange() {
        withDefaults { defaults, _ in
            let bad = Data("{not json".utf8)
            defaults.set(bad, forKey: StyleModel.defaultsKey)
            let model = StyleModel(defaults: defaults)
            #expect(model.settings == StyleSettings())
            #expect(defaults.data(forKey: StyleModel.defaultsKey) == bad)
            model.select("clay")
            #expect(defaults.data(forKey: StyleModel.defaultsKey) != bad)
            #expect(StyleModel(defaults: defaults).settings.themeID == "clay")
        }
    }

    @Test func a904_notDataUnderKeyGivesDefaults() {
        withDefaults { defaults, _ in
            defaults.set("text", forKey: StyleModel.defaultsKey)
            #expect(StyleModel(defaults: defaults).settings == StyleSettings())
        }
    }

    @Test func a904_didChangePostedOncePerChange() {
        withDefaults { defaults, _ in
            let model = StyleModel(defaults: defaults)
            let counter = Counter(model)
            model.select("clay")
            model.step(by: 1)
            model.setCustom(ThemeCustom(gap: 3), for: "clay")
            #expect(counter.count == 3)
        }
    }

    @Test func a904_rgbColorHasExactSRGBComponents() throws {
        let color = try #require(RGB(red: 255, green: 51, blue: 0).color(0.5).usingColorSpace(.sRGB))
        #expect(abs(color.redComponent - 1) < 1e-9)
        #expect(abs(color.greenComponent - 0.2) < 1e-9)
        #expect(abs(color.blueComponent) < 1e-9)
        #expect(abs(color.alphaComponent - 0.5) < 1e-9)
    }

    @Test func a904_cornerPillIsHalfTheHeight() {
        let tokens = StyleTokens.of("graphite")
        #expect(tokens.corner(.infinity, height: 28) == 14)
        #expect(tokens.corner(6, height: 28) == 6)
        #expect(StyleTokens.of("no-such-theme") == StyleTokens.of(Themes.all[0].id))
    }

    @Test func a904_faceFonts() {
        let system = NSFont.systemFont(ofSize: 13)
        let rounded = Face.rounded.font(13, .regular)
        #expect(rounded.fontName != system.fontName)
        #expect(rounded.fontName.contains("Rounded"))
        let serif = Face.newYork.font(13, .regular)
        #expect(serif.fontName != system.fontName)
        #expect(serif.fontName.contains("NewYork"))
        #expect(Face.geist.font(13, .regular) == NSFont.systemFont(ofSize: 13, weight: .regular))
        #expect(Face.jetbrains.font(13, .regular).isFixedPitch)
    }

    @Test func a904_depthOuterShadesUnderTheCardOnly() throws {
        let tokens = StyleTokens.of("graphite")
        let size = 200
        let rep = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                isPlanar: false, colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let context = try #require(NSGraphicsContext(bitmapImageRep: rep))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let background = tokens.work.color()
        background.setFill()
        NSRect(x: 0, y: 0, width: size, height: size).fill()
        // The card is the top part (y up from 120 to 160, as the bitmap is not flipped).
        let card = CGRect(x: 40, y: 110, width: 120, height: 50)
        Depth.outer(tokens.cardShadow, of: card, radius: 10, fill: tokens.raised.color())
        NSGraphicsContext.restoreGraphicsState()
        func pixel(_ x: Int, fromTop y: Int) throws -> NSColor {
            try #require(rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
        }
        // Bitmap y counts from the top: the card spans rows 40 to 90.
        let under = try pixel(100, fromTop: 100)
        let far = try pixel(100, fromTop: 199)
        let reference = try #require(background.usingColorSpace(.sRGB))
        #expect(under.brightnessComponent < reference.brightnessComponent)
        #expect(abs(far.brightnessComponent - reference.brightnessComponent) < 0.005)
    }

    private func themeMenu(_ item: NSMenuItem) throws -> NSMenu {
        try #require(item.submenu?.items.first { $0.title == "Theme" }?.submenu)
    }

    private func checked(_ menu: NSMenu) -> [String] {
        menu.items.filter { $0.state == .on }.map(\.title)
    }

    @Test func a904_devMenuChecksTheThemeInFront() throws {
        try withDefaults { defaults, _ in
            let model = StyleModel(defaults: defaults)
            let item = DevMenu.make(style: model)
            let submenu = try #require(item.submenu)
            #expect(item.title == "Dev")
            #expect(submenu.items.map(\.title).prefix(3) == ["Next Theme", "Previous Theme", ""])
            #expect(submenu.items[0].keyEquivalent == "]")
            #expect(submenu.items[1].keyEquivalent == "[")
            let themes = try themeMenu(item)
            #expect(themes.items.count == 22)
            #expect(themes.items.map(\.title) == Themes.all.map(\.name))
            #expect(checked(themes) == [Themes.all[0].name])
            model.step(by: 1)
            #expect(checked(themes) == [Themes.all[1].name])
        }
    }

    @Test func a904_devMenuItemsPutThemeInFront() throws {
        try withDefaults { defaults, _ in
            let model = StyleModel(defaults: defaults)
            let item = DevMenu.make(style: model)
            let themes = try themeMenu(item)
            let clay = try #require(themes.items.first { $0.title == "Clay" })
            let target = try #require(clay.target as? NSObject)
            _ = target.perform(clay.action!, with: clay)
            #expect(model.settings.themeID == "clay")
            #expect(checked(themes) == ["Clay"])
            let submenu = try #require(item.submenu)
            let next = submenu.items[0]
            _ = try #require(next.target as? NSObject).perform(next.action!, with: next)
            let index = try #require(Themes.all.firstIndex { $0.id == "clay" })
            #expect(model.settings.themeID == Themes.all[(index + 1) % Themes.all.count].id)
        }
    }
}
