import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

@MainActor @Test func a4227_resetThemeAndCodeOverridesSeparately() throws {
    _ = NSApplication.shared
    let suite = "a4227.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let style = StyleModel(defaults: defaults)
    let controller = SettingsWindowController(style: style)
    let model = controller.model
    style.select("clay")
    #expect(model.set(.color(.text), to: "#ffeedd"))
    let clay = try #require(style.settings.customs["clay"])
    style.select("graphite")
    #expect(model.themeSummary == "Graphite, as made")
    #expect(model.set(.gap, to: "12"))
    #expect(model.themeSummary == "Graphite, 1 change")
    #expect(model.set(.split, to: "line"))
    #expect(!model.rows.contains { $0.field == .gap })
    #expect(model.set(.color(.accent), to: "#abc"))
    #expect(model.set(.codePreset, to: "cc-const-green"))
    #expect(model.set(.code(.comments), to: "#123"))
    #expect(model.set(.code(.strings), to: "#abc"))
    #expect(model.themeSummary == "Graphite, 6 changes")
    let size = NSSize(width: 520, height: 800)
    let root = NSHostingView(rootView: SettingsPage.theme.view(model))
    let window = host(root, size: size)
    defer { window.close() }
    root.layoutSubtreeIfNeeded()
    #expect(!window.isVisible)
    Attachment.record(try Snapshotter.png(of: root, size: size, scale: 1), named: "a4227-theme.png")

    let preview = style.beginPreview()
    style.preview(.preset, value: "clay", id: preview)
    model.resetAppearance(of: "clay")
    style.resetCodeOverrides()
    style.endPreview(preview)
    model.resetAppearance(of: "clay")
    #expect(model.themeChangeCount == 6)
    #expect(style.settings.customs["clay"] == clay)
    style.resetCodeOverrides()
    #expect(model.themeChangeCount == 4)
    #expect(style.settings.codeColors.isEmpty && style.settings.codePreset == "cc-const-green")
    #expect(model.set(.code(.comments), to: "#123"))
    model.resetAppearance(of: "graphite")
    #expect(model.themeSummary == "Graphite, 2 changes")
    let again = StyleModel(defaults: defaults)
    #expect(again.settings.customs == ["clay": clay])
    #expect(again.settings.codeColors[.comments]?.hex == "#112233")
    #expect(again.settings.codePreset == "cc-const-green")
    model.resetTheme()
    #expect(model.themeSummary == "Graphite, as made")
    #expect(!style.settings.codeIsChanged && style.settings.customs == ["clay": clay])
}
