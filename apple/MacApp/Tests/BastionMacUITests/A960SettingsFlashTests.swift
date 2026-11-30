import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

// Tests of card A960: the Settings window opens at a row, brings it into view
// and washes it, as the web's palette does (v11-palette.tsx: `flash`,
// `bg-white/[0.06]` over `duration-700`, `scrollIntoView({ block: "center" })`).
// Every window here is a private one that never comes on the screen.

private let a960Shots = URL(fileURLWithPath: "/tmp/a960-shots")

/// A Settings window of the test's own, in `theme`, on defaults of its own.
@MainActor
private final class A960Window {
    let suite = "a960-\(UUID().uuidString)"
    let style: StyleModel
    let controller: SettingsWindowController
    var model: SettingsModel { controller.model }

    init(theme: String = "graphite") throws {
        _ = NSApplication.shared
        style = StyleModel(defaults: try #require(UserDefaults(suiteName: suite)))
        style.select(theme)
        controller = SettingsWindowController(style: style, drawsLights: true)
        controller.model.appMenu = { NSMenu() }
    }

    func finish() {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    /// The window as a PNG once SwiftUI has drawn the model's changes; kept in /tmp/a960-shots/ as `name`.
    func shot(_ name: String) async throws -> Data {
        try await Task.sleep(for: .milliseconds(50))
        try #require(controller.window?.contentView).layoutSubtreeIfNeeded()
        let png = try controller.picture()
        try FileManager.default.createDirectory(at: a960Shots, withIntermediateDirectories: true)
        try png.write(to: a960Shots.appending(path: name))
        return png
    }
}

/// The rows (in points from the top) where the picture holds the wash of a flashed row: in the page's margin left
/// of its content, where the wash reaches (`-mx-3`) and nothing else of the page is drawn.
@MainActor
private func a960WashRows(_ png: Data, wash: RGB) throws -> ClosedRange<CGFloat>? {
    let bitmap = try #require(NSBitmapImageRep(data: png))
    let data = try #require(bitmap.bitmapData)
    let first = bitmap.bitmapFormat.contains(.alphaFirst) ? 1 : 0
    let scale = CGFloat(bitmap.pixelsWide) / SettingsMetrics.width
    let edge = SettingsMetrics.side + SettingsMetrics.pageInset
    let from = Int((edge - SettingsMetrics.flashOutset + 3) * scale)
    let to = Int((edge - 3) * scale)
    var rows: [Int] = []
    for y in 0..<bitmap.pixelsHigh {
        let row = data + y * bitmap.bytesPerRow
        let washed = (from..<to).allSatisfy { x in
            let pixel = row + x * 4
            return abs(Int(pixel[first]) - Int(wash.red)) <= 1 && abs(Int(pixel[first + 1]) - Int(wash.green)) <= 1
                && abs(Int(pixel[first + 2]) - Int(wash.blue)) <= 1
        }
        if washed { rows.append(y) }
    }
    guard let top = rows.first, let bottom = rows.last else { return nil }
    return (CGFloat(top) / scale)...(CGFloat(bottom) / scale)
}

/// The wash's rows once the window has scrolled to the flashed row and its fade has ended: the window drawn again
/// until the wash shows whole (`until` holds for its rows), or nil.
@MainActor
private func a960Washed(
    _ window: A960Window, _ name: String, wash: RGB, until: @escaping (ClosedRange<CGFloat>) -> Bool = { _ in true }
) async throws -> ClosedRange<CGFloat>? {
    var rows: ClosedRange<CGFloat>?
    try? await waitUntil("the row washed in view", seconds: 30, every: .milliseconds(100)) {
        guard let png = try? await window.shot(name), let found = try? a960WashRows(png, wash: wash) else { return false }
        rows = found
        return until(found)
    }
    return rows
}

@MainActor @Test func a960_openingAtARowShowsItsPageAndFlashesTheRowForItsTime() async throws {
    let window = try A960Window()
    defer { window.finish() }
    let model = window.model
    model.query = "send"
    model.flashTime = .seconds(30)
    model.show(page: .chat, row: "chat.send")
    #expect(model.page == .chat && model.current.id == .chat && model.query.isEmpty && model.flash == "chat.send")
    // A second opening replaces it, and ends at its own time: the first's end changes nothing.
    model.flashTime = .milliseconds(200)
    model.show(page: .editor, row: EditorSetting.size.id)
    #expect(model.page == .editor && model.flash == "editor.size")
    try await waitUntil("the flash ends", seconds: 10) { model.flash == nil }
    // With no row, the page alone.
    model.show(page: .chat, row: nil)
    #expect(model.flash == nil && model.page == .chat)
    // The wash of a row: the text at 6% while it is the flashed one, none otherwise.
    #expect(SettingsRowFlash.washAlpha(of: "chat.send", flash: "chat.send") == 0.06)
    #expect(SettingsRowFlash.washAlpha(of: "chat.sendNot", flash: "chat.send") == 0 && SettingsRowFlash.washAlpha(of: "chat.send", flash: nil) == 0)
    #expect(window.controller.window?.isVisible == false)
}

@MainActor @Test func a960_aRowLowOnItsPageIsBroughtIntoTheMiddleAndWashed() async throws {
    let window = try A960Window()
    defer { window.finish() }
    let model = window.model
    let tokens = window.style.tokens
    let wash = RGB.mix(tokens.text, tokens.sheet, SettingsMetrics.flashAlpha)
    model.flashTime = .seconds(30)
    // The Status bar page is longer than the window: an item in its middle is below the fold.
    let items = StatusBarPageRows.all
    let inTheMiddle = items[items.count / 2].row.id
    model.show(page: .statusBar, row: nil)
    let before = try await window.shot("statusbar-graphite.png")
    #expect(try a960WashRows(before, wash: wash) == nil, "no row washed")
    model.show(page: .statusBar, row: inTheMiddle)
    // The scroll comes at the next turn; the wash fades in over 0.7 s. Centered in the page under the header: its
    // middle near the page's.
    let middle = (SettingsMetrics.header + SettingsMetrics.height) / 2
    let centered: (ClosedRange<CGFloat>) -> Bool = { abs(($0.lowerBound + $0.upperBound) / 2 - middle) < 40 }
    let rows = try #require(try await a960Washed(window, "statusbar-flashed-graphite.png", wash: wash, until: centered), "the row is washed and on the screen")
    #expect(centered(rows), "\(rows) around \(middle)")
    #expect(rows.upperBound - rows.lowerBound > 30 && rows.upperBound - rows.lowerBound < 120, "one row: \(rows)")
    // The last item cannot be centered: the page ends; it is brought into view at the bottom, washed.
    let last = try #require(items.last?.row.id)
    model.show(page: .statusBar, row: last)
    let low: (ClosedRange<CGFloat>) -> Bool = { $0.upperBound < SettingsMetrics.height && $0.lowerBound > middle }
    let bottom = try #require(try await a960Washed(window, "statusbar-last-graphite.png", wash: wash, until: low))
    #expect(low(bottom), "\(bottom)")
    // The Theme page has its own scroll under the preview: its last row comes into view too.
    let color = try #require(ThemeRow.all.last?.id)
    model.show(page: .theme, row: color)
    #expect(try await a960Washed(window, "theme-flashed-graphite.png", wash: wash) != nil, "the Theme page's last row")
    // A flashed row of the Chat page, for the eye.
    model.show(page: .chat, row: "chat.send")
    #expect(try await a960Washed(window, "chat-flashed-graphite.png", wash: wash) != nil)
    #expect(window.controller.window?.isVisible == false)
}

@MainActor @Test func a960_theCommandBarsChoiceOfARowOpensSettingsAtThatRow() throws {
    let scene = try A905Scene(theme: "graphite")
    defer {
        if scene.controller.palette.isOpen { scene.controller.palette.close() }
        scene.finish()
    }
    let window = try A960Window()
    defer { window.finish() }
    window.model.flashTime = .seconds(30)
    // The opener is recorded and given to a private window's model, as `open(page:row:style:)` does with the app's.
    var opened: [String] = []
    let palette = scene.controller.palette
    palette.openSettingsPage = { page, row in
        opened.append("\(page.rawValue) \(row)")
        window.model.show(page: page, row: row)
    }
    palette.open(">send with", animated: false)
    let send = try #require(palette.items.first { $0.label == "Chat: Send with" })
    send.run()
    #expect(!palette.isOpen && opened == ["chat chat.send"])
    #expect(window.model.page == .chat && window.model.flash == "chat.send")
    #expect(window.controller.window?.isVisible == false)
}
