import AppKit
import PitwallKit
import SwiftUI
import Testing

@testable import PitwallMacUI

// Tests of card A970: the Projects page's rows carry A960's flash, so the
// command bar's "Project: Base branch" opens the page at that row, brings it
// into view and washes it; the dock's sheets lie on the theme's scrim; the
// project picker's notes are in the theme's muted text. Every window here is
// a private one that never comes on the screen.

/// The rows (in points from the top) where the picture holds the wash of a flashed row: in the page's margin left
/// of its content, where the wash reaches (`-mx-3`) and nothing else of the page is drawn.
@MainActor
private func a970WashRows(_ png: Data, wash: RGB) throws -> ClosedRange<CGFloat>? {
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

/// The wash's rows once the window has scrolled to the flashed row and its fade has ended, or nil.
@MainActor
private func a970Washed(_ window: A927Window, _ name: String, wash: RGB, until: @escaping (ClosedRange<CGFloat>) -> Bool) async throws
    -> ClosedRange<CGFloat>?
{
    var rows: ClosedRange<CGFloat>?
    try? await waitUntil("the row washed in view", seconds: 30, every: .milliseconds(100)) {
        guard let png = try? window.shot(name), let found = try? a970WashRows(png, wash: wash) else { return false }
        rows = found
        return until(found)
    }
    return rows
}

@MainActor @Test func a970_theCommandBarsBaseBranchOpensProjectsAtItsRowAndWashesIt() async throws {
    let rig = A927Rig.web()
    let window = try A927Window(source: rig.source)
    defer { window.finish() }
    let model = window.model
    model.flashTime = .seconds(30)
    model.page = .chat
    window.layout()
    let tokens = window.style.tokens
    let wash = RGB.mix(tokens.text, tokens.sheet, SettingsMetrics.flashAlpha)

    // The command bar of a dock window lists the page's rows; its opener is recorded and given to the private
    // window's model, as `open(page:row:style:)` does with the app's.
    let scene = try A905Scene(theme: "graphite")
    defer {
        if scene.controller.palette.isOpen { scene.controller.palette.close() }
        scene.finish()
    }
    let palette = scene.controller.palette
    palette.settingsGroups = SettingsPage.groups.map { $0.map { $0.id == .projects ? SettingsPage.projectsPage(source: rig.source) : $0 } }
    var opened: [String] = []
    palette.openSettingsPage = { page, row in
        opened.append("\(page.rawValue) \(row)")
        model.show(page: page, row: row)
    }
    palette.open(">base branch", animated: false)
    let base = try #require(palette.items.first { $0.label == "Project: Base branch" }, "\(palette.items.map(\.label))")
    base.run()
    #expect(!palette.isOpen && opened == ["projects \(ProjectsRow.baseBranch.id)"])
    #expect(model.page == .projects && model.current.id == .projects && model.flash == ProjectsRow.baseBranch.id)

    // Its row washed, one row high, where the page draws it: under the picker, the first of the rows.
    let rows = try #require(
        try await a970Washed(window, "a970-base-branch-flashed-graphite.png", wash: wash) { $0.upperBound - $0.lowerBound > 30 },
        "the row of Base branch is washed")
    #expect(rows.upperBound - rows.lowerBound < 120, "one row: \(rows)")
    let field = try a927Field(try window.root, .baseBranch)
    let fieldFrame = try #require(field.superview).convert(field.frame, to: nil)
    let windowHeight = try #require(window.controller.window?.contentView?.bounds.height)
    let fieldMiddle = windowHeight - fieldFrame.midY
    #expect(rows.contains(fieldMiddle), "the wash is the row of the field: \(rows) around \(fieldMiddle)")

    // A row low on the page, "Organization", is brought into view and washed too.
    model.show(page: .projects, row: ProjectsRow.organization.id)
    let low = try #require(
        try await a970Washed(window, "a970-organization-flashed-graphite.png", wash: wash) { $0.upperBound < SettingsMetrics.height && $0.lowerBound > rows.upperBound },
        "the row of Organization is washed in view")
    #expect(low.upperBound - low.lowerBound > 30 && low.upperBound - low.lowerBound < 120, "one row: \(low)")
    // Its wash ends with the flash.
    model.flashTime = .milliseconds(100)
    model.show(page: .projects, row: ProjectsRow.name.id)
    try await waitUntil("the flash ends", seconds: 10) { model.flash == nil }
    #expect(window.controller.window?.isVisible == false)
}

@MainActor @Test func a970_eachRowOfThePageIsARowTheCommandBarCanFlash() throws {
    // The rows the command bar lists are the rows the page washes: the same ids, every one of them.
    let rig = A927Rig.web()
    let window = try A927Window(source: rig.source)
    defer { window.finish() }
    let listed = window.model.current.rows(window.model).map(\.id)
    #expect(listed == ProjectsRow.allCases.map(\.id))
    for row in ProjectsRow.allCases {
        #expect(SettingsRowFlash.washAlpha(of: row.id, flash: row.id) == SettingsMetrics.flashAlpha)
    }
    #expect(window.controller.window?.isVisible == false)
}

@MainActor @Test func a970_theDocksSheetsLieOnTheThemesScrimAndThePickersNotesInItsMutedText() throws {
    // The scrim of a sheet of the dock window: the theme's (A958), as the pairing sheet's.
    let overlay = SheetOverlay(content: NSView(), size: NSSize(width: 200, height: 100))
    let scrim = try #require(overlay.layer?.backgroundColor.flatMap(NSColor.init(cgColor:))?.usingColorSpace(.sRGB))
    let theme = try #require(Theme.Dialog.scrim.usingColorSpace(.sRGB))
    #expect(
        [scrim.redComponent, scrim.greenComponent, scrim.blueComponent, scrim.alphaComponent]
            == [theme.redComponent, theme.greenComponent, theme.blueComponent, theme.alphaComponent])
    #expect(scrim.alphaComponent == Theme.Dialog.scrimAlpha)
    // The picker's notes ("Home Mac" beside a project of another machine): the theme's soft, as the pages' words.
    for theme in ["graphite", "clay"] {
        let suite = "a970-\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let style = StyleModel(defaults: try #require(UserDefaults(suiteName: suite)))
        style.select(theme)
        let menu = ProjectMenuField.menu(
            choices: [ProjectsMenuChoice(value: "a", label: "fitfight", note: "Home Mac"), ProjectsMenuChoice(value: "b", label: "pitlane", note: nil)],
            value: "a", tokens: style.tokens
        ) { _ in }
        let title = try #require(menu.items.first?.attributedTitle)
        let at = (title.string as NSString).range(of: "Home Mac").location
        let color = try #require(title.attribute(.foregroundColor, at: at, effectiveRange: nil) as? NSColor)
        #expect(color == style.tokens.soft.color(), "\(theme)")
        #expect(menu.items.first?.state == .on && menu.items.last?.attributedTitle?.string == "pitlane")
    }
}
