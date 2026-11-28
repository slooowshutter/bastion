import AppKit
import PitwallKit
import SwiftUI
import Testing

@testable import PitwallMacUI

// Tests of card A2208: the group "Code colors" of the Theme page (the web's `v11-settings.ts` 308-309), and the editor
// and the diff taking the code colors at once. Every window here is a private one that never comes on the screen; the
// pictures go to `shotsDir`.

/// A Settings window on a style of its own.
@MainActor
private final class A2208Settings {
    let suite = "a2208-settings-\(UUID().uuidString)"
    let defaults: UserDefaults
    let style: StyleModel
    let controller: SettingsWindowController
    var model: SettingsModel { controller.model }

    init(theme: String = "graphite") throws {
        _ = NSApplication.shared
        defaults = try #require(UserDefaults(suiteName: suite))
        style = StyleModel(defaults: defaults)
        style.select(theme)
        controller = SettingsWindowController(style: style, drawsLights: true)
        controller.model.appMenu = { NSMenu() }
        controller.model.flashTime = .milliseconds(1)
    }

    func finish() {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    /// The window at `size` once SwiftUI drew the model's changes and the scroll came to rest, kept as `name`.
    @discardableResult
    func shot(_ name: String, size: NSSize? = nil) async throws -> Data {
        let content = try #require(controller.window?.contentView)
        if let size { controller.window?.setContentSize(size) }
        for _ in 0..<4 {
            try await Task.sleep(for: .milliseconds(250))
            content.layoutSubtreeIfNeeded()
        }
        let png = try controller.picture(size: size)
        try png.write(to: shotsDir.appendingPathComponent(name))
        return png
    }
}

/// The color of the character at `offset` of a text, or nil.
private func color(in text: NSAttributedString, at offset: Int) -> NSColor? {
    guard offset >= 0, offset < text.length else { return nil }
    return text.attribute(.foregroundColor, at: offset, effectiveRange: nil) as? NSColor
}

/// True when `color` is `rgb` to a step of 255 in each channel.
private func same(_ color: NSColor?, _ rgb: RGB) -> Bool {
    close(color, rgb.color(), tolerance: 1)
}

// MARK: - The rows

@MainActor @Test func a2208_theGroupComesAfterTheColorsWithTheWebsRowsAndWords() throws {
    let window = try A2208Settings()
    defer { window.finish() }
    let model = window.model
    let rows = model.codeRows
    #expect(rows.map(\.id) == ["appearance.syntax"] + CodeRole.allCases.map { "code.\($0.rawValue)" })
    #expect(rows.map(\.label) == [
        "Code colors", "Plain text", "Variables", "Properties and keys", "Functions", "Keywords", "Operators and brackets", "Types",
        "Strings", "Numbers and constants", "Comments",
    ])
    #expect(rows.allSatisfy { $0.group == "Code colors" && $0.field.isCode })
    let preset = try #require(rows.first)
    #expect(preset.description == "The colors of code in the editor and the diff. The colors below change it.")
    #expect(preset.keywords == "color theme syntax highlighting scheme" && preset.control == .menu)
    #expect(preset.choices.map(\.value) == CodePresets.all.map(\.id) && preset.choices.map(\.label) == CodePresets.all.map(\.name))
    #expect(preset.choices.first?.label == "Names sky" && preset.choices.last?.label == "const grey")
    #expect(rows.dropFirst().map(\.description) == CodeRole.allCases.map(\.example))
    #expect(rows.dropFirst().allSatisfy { $0.control == .color && $0.keywords == "code syntax token color" })
    // After the theme's rows, which stay as they were (card A906).
    #expect(ThemeRow.all == ThemeRow.theme + ThemeRow.code)
    #expect(!model.rows.contains { $0.field.isCode } && model.rows.last?.id == "theme.color.accent")

    // The window's search and the command bar find them, as every row of the page.
    model.query = "variables"
    #expect(model.found?.map(\.label) == ["Variables"])
    #expect(model.results?.first { $0.page.id == .theme }?.rows.map(\.label) == ["Variables"])
    model.query = "syntax"
    #expect(model.found?.map(\.id) == rows.map(\.id))
    model.query = ""
    #expect(PaletteController.aside(of: preset, value: model.value(of: preset.field)) == .text("Names sky"))
    let variables = rows[2]
    #expect(PaletteController.aside(of: variables, value: model.value(of: variables.field)) == .color(RGB(hex: "#6aa8c4"), "#6AA8C4"))
}

@MainActor @Test func a2208_aRowSetsTheCodeColorsAndTheirWayBackAndTheyAreSaved() throws {
    let window = try A2208Settings()
    defer { window.finish() }
    let model = window.model
    let style = window.style
    // The first preset, as made.
    #expect(model.value(of: .codePreset) == "cc-names-sky" && model.value(of: .code(.variables)) == "#6aa8c4")
    #expect(model.value(of: .code(.keywords)) == "#4d9375" && model.value(of: .code(.text)) == "#dbd7ca")
    #expect(model.headerNote == "Graphite, as made" && !model.isChanged && !model.hasChanges)

    // A preset: only the sixteen.
    #expect(model.set(.codePreset, to: "cc-const-green"))
    #expect(style.settings.codePreset == "cc-const-green" && style.tokens.code.preset.id == "cc-const-green")
    #expect(model.value(of: .code(.variables)) == "#bd976a" && !model.isChanged(.codePreset))
    #expect(model.headerNote == "Graphite, changed" && model.hasChanges)
    #expect(!model.set(.codePreset, to: "vitesse-dark") && !model.set(.codePreset, to: nil))
    #expect(style.settings.codePreset == "cc-const-green")

    // A role's color, over the preset; its own color, or nothing, gives it back.
    #expect(model.set(.code(.strings), to: "#E06C75"))
    #expect(model.value(of: .code(.strings)) == "#e06c75" && model.isChanged(.code(.strings)))
    #expect(style.tokens.code[CodeKind.string].hex == "#e06c75")
    #expect(model.set(.code(.strings), to: "c98a7d") && !model.isChanged(.code(.strings)))
    #expect(!model.set(.code(.comments), to: "nope") && !model.isChanged(.code(.comments)))
    #expect(model.set(.code(.comments), to: "#abc") && model.value(of: .code(.comments)) == "#aabbcc")
    // Saved with the style: a new model reads them.
    let again = StyleModel(defaults: window.defaults)
    #expect(again.settings.codePreset == "cc-const-green" && again.settings.codeColors[.comments]?.hex == "#aabbcc")
    #expect(again.tokens.code == style.tokens.code)
    #expect(model.set(.code(.comments), to: nil) && !model.isChanged(.code(.comments)))

    // "Reset to defaults" puts back the theme as made and the first preset, as the web's page does.
    #expect(model.set(.depth, to: "40") && model.set(.code(.types), to: "#ff8800"))
    model.resetTheme()
    #expect(style.settings.customs.isEmpty && style.settings.codePreset == "cc-names-sky" && style.settings.codeColors.isEmpty)
    #expect(model.headerNote == "Graphite, as made")
    // "Restore the defaults" too, and the theme in front stays.
    #expect(model.set(.codePreset, to: "cc-names-violet") && model.set(.code(.numbers), to: "#ffffff"))
    model.restoreDefaults()
    #expect(style.settings.code == CodeColors() && style.settings.themeID == "graphite" && !model.hasChanges)
}

// MARK: - The editor and the diff

/// The fixture's dock with score-fight.ts open in its tab, as a person opens it: a click on its row in Changes.
@MainActor
private func a2208Editor(_ scene: A905Scene) throws -> (code: CodeView, changes: ChangesDrawerView) {
    let changes = try #require((scene.dock.panel(DockReviewHost.panelID(.changes))?.view as? DockReviewView)?.body as? ChangesDrawerView)
    #expect(press(changes, ChangesID.file(Fixture.reviewFile)))
    scene.root.layoutSubtreeIfNeeded()
    let editor = try #require(scene.dock.panel(DockReviewHost.filePanelID(Fixture.reviewFile))?.view as? EditorView)
    return (try #require(find(editor, EditorID.code) as? CodeView), changes)
}

@MainActor @Test func a2208_theEditorTakesTheCodeColorsAtOnce() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let (code, _) = try a2208Editor(scene)
    let text = code.text as NSString
    let members = text.range(of: "members: Member[]").location
    let const = text.range(of: "const values").location
    let export = text.range(of: "export type").location
    let score = text.range(of: "ScoreMemberResult").location
    let equals = text.range(of: " = members").location + 1
    let comment = text.range(of: "// Members").location
    #expect([members, const, export, score, equals, comment].allSatisfy { $0 != NSNotFound && $0 > 0 })

    // The first preset: names in sky blue, const in Vitesse's orange, the rest Vitesse Dark's.
    #expect(same(code.textColor(at: members), RGB(red: 0x6a, green: 0xa8, blue: 0xc4)))
    #expect(same(code.textColor(at: const), RGB(red: 0xcb, green: 0x76, blue: 0x76)))
    #expect(same(code.textColor(at: export), RGB(red: 0x4d, green: 0x93, blue: 0x75)))
    #expect(same(code.textColor(at: score), RGB(red: 0x5d, green: 0xa9, blue: 0x94)))
    #expect(same(code.textColor(at: equals), RGB(red: 0xdb, green: 0xd7, blue: 0xca)) && code.textColor(at: equals) == Theme.Code.fg)
    #expect(same(code.textColor(at: comment), RGB(red: 0x75, green: 0x85, blue: 0x75)) && code.textColor(at: comment) == Theme.Code.comment)

    // Another preset: the names change, at once, and nothing else.
    scene.style.selectCode("cc-names-violet")
    #expect(same(code.textColor(at: members), RGB(red: 0x9e, green: 0x97, blue: 0xcb)))
    #expect(same(code.textColor(at: const), RGB(red: 0xcb, green: 0x76, blue: 0x76)))
    scene.style.selectCode("cc-const-green")
    #expect(same(code.textColor(at: members), RGB(red: 0xbd, green: 0x97, blue: 0x6a)))
    #expect(same(code.textColor(at: const), RGB(red: 0x4d, green: 0x93, blue: 0x75)))
    // The owner's plain text and types, over the preset.
    let red = RGB(red: 0xe0, green: 0x6c, blue: 0x75)
    scene.style.setCodeColor(red, for: .text)
    scene.style.setCodeColor(red, for: .types)
    #expect(same(code.textColor(at: equals), red) && code.textColor(at: equals) == Theme.Code.fg)
    #expect(same(code.textColor(at: score), red))
    // A change of the theme alone leaves the code's colors.
    scene.style.select("cursor")
    #expect(same(code.textColor(at: equals), red) && same(code.textColor(at: members), RGB(red: 0xbd, green: 0x97, blue: 0x6a)))
}

@MainActor @Test func a2208_theDiffTakesTheCodeColorsAtOnceInTwoPresets() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let changes = try #require((scene.dock.panel(DockReviewHost.panelID(.changes))?.view as? DockReviewView)?.body as? ChangesDrawerView)
    let rows = changes.model.diffRows
    let index = try #require(rows.firstIndex {
        if case .line(let line, _) = $0 { return line.kind == .added && line.text.contains("tiedWith,") }
        return false
    })
    let sorted = try #require(rows.firstIndex {
        if case .line(let line, _) = $0 { return line.kind == .added && line.text.contains(".sort(") }
        return false
    })
    let declared = try #require(rows.firstIndex {
        if case .line(let line, _) = $0 { return line.kind == .added && line.text.contains("const tiedWith") }
        return false
    })
    /// The code of a row of the diff, as it is drawn now.
    func shown(_ row: Int) throws -> NSAttributedString {
        let view = try #require(find(changes, ChangesID.diffRow(row)))
        let fields = view.subviews.compactMap { $0 as? NSTextField }
        return try #require(fields.map(\.attributedStringValue).max { $0.length < $1.length })
    }
    func check(_ names: RGB, _ storage: RGB) throws {
        let line = try shown(sorted)
        let text = line.string as NSString
        #expect(same(color(in: line, at: text.range(of: "a,").location), names), "a name")
        #expect(same(color(in: line, at: text.range(of: "rank").location), RGB(red: 0xb8, green: 0xa9, blue: 0x65)), "a property")
        #expect(same(color(in: line, at: text.range(of: "(").location), RGB(red: 0x66, green: 0x66, blue: 0x66)), "a bracket")
        #expect(same(color(in: line, at: text.range(of: "=>").location), RGB(red: 0xdb, green: 0xd7, blue: 0xca)), "plain")
        let added = try shown(index)
        #expect(same(color(in: added, at: (added.string as NSString).range(of: "tiedWith").location), names))
        let const = try shown(declared)
        #expect(same(color(in: const, at: (const.string as NSString).range(of: "const").location), storage), "a declaration")
    }
    try check(RGB(red: 0x6a, green: 0xa8, blue: 0xc4), RGB(red: 0xcb, green: 0x76, blue: 0x76))
    let first = try changesPicture(scene, changes, "a2208-diff-names-sky.png")

    scene.style.selectCode("cc-names-orchid")
    scene.root.layoutSubtreeIfNeeded()
    try check(RGB(red: 0xb5, green: 0x8f, blue: 0xbb), RGB(red: 0xcb, green: 0x76, blue: 0x76))
    scene.style.selectCode("cc-const-green")
    scene.root.layoutSubtreeIfNeeded()
    try check(RGB(red: 0xbd, green: 0x97, blue: 0x6a), RGB(red: 0x4d, green: 0x93, blue: 0x75))
    let second = try changesPicture(scene, changes, "a2208-diff-const-green.png")
    #expect(first != second, "the two presets draw the diff in other colors")
}

/// The group of the Changes tab, cut from a picture of the whole window (its list sits on the panel's ground), kept
/// as `name`.
@MainActor
private func changesPicture(_ scene: A905Scene, _ changes: ChangesDrawerView, _ name: String) throws -> Data {
    scene.root.layoutSubtreeIfNeeded()
    let whole = try #require(NSBitmapImageRep(data: try scene.png()))
    let group = try scene.group(holding: DockReviewHost.panelID(.changes))
    let frame = topFrame(scene.dock, in: scene.root)
    let scale = CGFloat(whole.pixelsWide) / scene.root.bounds.width
    let cut = CGRect(x: (frame.minX + group.minX) * scale, y: (frame.minY + group.minY) * scale, width: group.width * scale, height: group.height * scale)
    let image = try #require(whole.cgImage?.cropping(to: cut.integral))
    let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
    try png.write(to: shotsDir.appendingPathComponent(name))
    return png
}

// MARK: - The pictures of the page

@MainActor @Test func a2208_theThemePageShowsTheGroupWithEachExampleInItsColor() async throws {
    let window = try A2208Settings()
    defer { window.finish() }
    let model = window.model
    let tall = NSSize(width: SettingsMetrics.width, height: 1180)
    window.controller.window?.setContentSize(tall)
    model.show(page: .theme, row: "code.comments")
    let first = try await window.shot("a2208-theme-code-colors.png", size: tall)
    // The example of a role is drawn in its color, in the code's face: the variables' in sky blue.
    #expect(try a2208Count(first, RGB(red: 0x6a, green: 0xa8, blue: 0xc4)) > 30, "the example and the well of Variables")

    // Another preset and a color of the owner: the rows, their examples and the window in small take them at once.
    #expect(model.set(.codePreset, to: "cc-names-orchid"))
    #expect(model.set(.code(.strings), to: "#E5C07B"))
    model.show(page: .theme, row: "code.comments")
    let second = try await window.shot("a2208-theme-code-colors-orchid.png", size: tall)
    #expect(try a2208Count(second, RGB(red: 0xb5, green: 0x8f, blue: 0xbb)) > 30, "Variables in orchid")
    #expect(try a2208Count(second, RGB(red: 0xe5, green: 0xc0, blue: 0x7b)) > 30, "Strings in the owner's color")
    #expect(try a2208Count(second, RGB(red: 0x6a, green: 0xa8, blue: 0xc4)) < 40, "no sky blue left")
}

/// How many pixels of a picture, one in four (every second row and column), are `rgb`, to a step of 3 in each channel. The bytes are read in the picture's own
/// color space, as `Snapshotter.color` reads them (`colorAt` would tag them Generic RGB).
@MainActor
private func a2208Count(_ png: Data, _ rgb: RGB) throws -> Int {
    let bitmap = try #require(NSBitmapImageRep(data: png))
    let target = try #require(rgb.color().usingColorSpace(bitmap.colorSpace))
    let want = (0..<3).map { Int((target.cgColor.components?[$0] ?? 0) * 255) }
    let alphaFirst = bitmap.bitmapFormat.contains(.alphaFirst) ? 1 : 0
    var raw = [Int](repeating: 0, count: bitmap.samplesPerPixel)
    var count = 0
    for y in stride(from: 0, to: bitmap.pixelsHigh, by: 2) {
        for x in stride(from: 0, to: bitmap.pixelsWide, by: 2) {
            bitmap.getPixel(&raw, atX: x, y: y)
            if (0..<3).allSatisfy({ abs(raw[$0 + alphaFirst] - want[$0]) <= 3 }) { count += 1 }
        }
    }
    return count
}
