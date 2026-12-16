import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a4564_twoHiddenWindowsFollowTheSameLookAndReloadItFromPrivateDefaults() throws {
    _ = NSApplication.shared
    let original = AppearanceSettings.current
    let previousStyle = Theme.style
    let defaults = MemoryDefaults()
    let appearance = AppearanceSettings(defaults: defaults)
    AppearanceSettings.current = appearance
    defer {
        AppearanceSettings.current = original
        Theme.style = previousStyle
    }

    let style = StyleModel(defaults: defaults)
    let bar = StatusBarSettings(defaults: defaults)
    let first = try Fixture.dockWindow(style: style)
    defer { first.close() }
    let second = try Fixture.dockWindow(style: style)
    defer { second.close() }
    let docks = [first, second]
    for dock in docks {
        let source = StatusBarSample(items: Fixture.statusBarItems { _ in }, settings: bar)
        StatusBarPresenter.present(source, on: dock)
        dock.root.layoutSubtreeIfNeeded()
        let view = try #require(dock.root.statusBar)
        #expect(view.shown.contains { $0.item.id == .branch })
        #expect(dock.window?.isVisible == false)
    }

    let ink = RGB(red: 31, green: 37, blue: 43)
    let clay = RGB(red: 51, green: 41, blue: 39)
    style.setCustom(ThemeCustom(colors: [.window: ink]), for: "notion")
    style.setCustom(ThemeCustom(colors: [.window: clay]), for: "clay")
    style.select("notion")
    #expect(appearance.layout == .notion)
    for dock in docks {
        #expect(dock.window?.backgroundColor == ink.color())
    }
    style.select("clay")
    style.selectCode("cc-const-green")
    style.setCodeColor(ink, for: .strings)
    bar.style = "meters"
    bar.set(.branch, on: false)
    for dock in docks {
        dock.root.layoutSubtreeIfNeeded()
        #expect(dock.window?.backgroundColor == clay.color())
        let view = try #require(dock.root.statusBar)
        #expect(view.look.style.id == "meters")
        #expect(!view.shown.contains { $0.item.id == .branch })
    }
    bar.show = false
    for dock in docks {
        #expect(dock.root.statusBar == nil)
        #expect(dock.window?.isVisible == false)
    }

    // Load the saved non-Notion theme independently of the layout the owner kept.
    let restored = StyleModel(defaults: defaults)
    let restoredBar = StatusBarSettings(defaults: defaults)
    #expect(restored.settings.themeID == "clay")
    #expect(restored.tokens.window == clay)
    #expect(restored.settings.customs["notion"]?.colors[.window] == ink)
    #expect(restored.settings.codePreset == "cc-const-green")
    #expect(restored.tokens.code[CodeKind.string] == ink)
    #expect(AppearanceSettings(defaults: defaults).layout == .notion)
    #expect(!restoredBar.show && restoredBar.style == "meters" && !restoredBar.isOn(.branch))
}
