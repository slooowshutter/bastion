import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A914: the tab Workspaces of the dock in the web's look
// (`testing-ui/app/variants/v11-graphite-dock.tsx`, `WorkspacesPanel`). The
// window is the fixture's (`A905Scene`), never on the screen; a click on a
// button is its `performClick`, the pointer over a view its `mouseEntered`.
// Design 15's list draws as before.

/// FNV-1a, 64 bits: the print of a picture, to compare it with one taken before.
private func print64(_ data: Data) -> UInt64 {
    data.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
}

/// The prints of design 15's window with its list open, taken before this
/// card: the chats' sample (`Fixture.chatWindow`, the picture of `PitwallApp
/// --fixture --screenshot --panel list`) and part 2's sample
/// (`Fixture.window`), whose list has a failed row, a row that sets up and
/// a plain folder.
private let design15Prints: [String: UInt64] = ["chats": 0xd4da_cab7_ec44_2d90, "part2": 0xb2be_4188_b277_af4c]

@MainActor @Test(arguments: ["chats", "part2"])
func a914_withNoStyleDesign15sListDrawsAsBefore(_ sample: String) throws {
    #expect(Theme.style == nil, "no dock window is alive: design 15's own look")
    let fixture = sample == "chats" ? try Fixture.chatWindow(panel: .list) : try Fixture.window(panel: .list)
    let size = Theme.Metric.referenceSize
    // As `PitwallApp --screenshot` draws it: in a window that never shows.
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: true)
    window.contentView = fixture.shell
    let png = try Snapshotter.png(of: fixture.shell, size: size)
    try png.write(to: shotsDir.appendingPathComponent("a914-design15-\(sample).png"))
    #expect(print64(png) == design15Prints[sample], "design 15's list of the \(sample) sample is not the picture of before")
    #expect(find(fixture.shell, WorkID.footer)?.isHiddenOrHasHiddenAncestor != false, "design 15 has no footer")
}

/// The tab Workspaces of the fixture's dock window.
@MainActor
private struct WorkspacesTab {
    let scene: A905Scene
    let work: WorkController
    let panel: WorkPanelView
    let tokens: StyleTokens

    init(theme: String = "graphite") throws {
        scene = try A905Scene(theme: theme)
        work = try #require(scene.controller.work)
        panel = try #require(scene.controller.workShell?.view.list as? WorkPanelView)
        tokens = StyleTokens.of(theme)
    }

    /// The ids of the rows that show, from the top of the list down.
    var shownRows: [String] {
        findAll(panel.list, prefix: "work.row.")
            .filter { !$0.isHiddenOrHasHiddenAncestor }
            .sorted { topFrame($0, in: panel.list).minY < topFrame($1, in: panel.list).minY }
            .compactMap { $0.identifier?.rawValue }
            .map { String($0.dropFirst("work.row.".count)) }
    }

    func row(_ id: String) throws -> NSView {
        try #require(find(panel.list, WorkID.row(id)))
    }

    func name(_ id: String) throws -> NSTextField {
        try #require(find(panel.list, WorkID.rowName(id)) as? NSTextField)
    }

    /// What the mark of a row says: nil when it has none.
    func mark(_ id: String) -> String? {
        find(panel.list, WorkID.mark(id))?.accessibilityLabel()
    }

    /// The color of the pixel at `point` of `view`, in a picture of the window.
    func color(in png: Data, of view: NSView, at point: CGPoint) throws -> NSColor {
        try #require(Snapshotter.color(in: png, at: view.convert(point, to: scene.root)))
    }

    /// The theme's `text` at `alpha` over the color of the list, `frame`.
    func wash(_ alpha: Double) -> NSColor {
        RGB.mix(tokens.text, tokens.frame, alpha).color()
    }

    /// The pointer comes over `view`.
    func hover(_ view: NSView) throws {
        let event = try #require(
            NSEvent.enterExitEvent(
                with: .mouseEntered, location: view.convert(CGPoint(x: 4, y: 4), to: nil), modifierFlags: [], timestamp: 0,
                windowNumber: scene.window.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil))
        view.mouseEntered(with: event)
        scene.root.layoutSubtreeIfNeeded()
    }
}

@MainActor @Test func a914_theRowsAreTheWebsRowsWithTheMarksOfTheirAgents() throws {
    let tab = try WorkspacesTab()
    defer { tab.scene.finish() }
    let ids = tab.shownRows
    #expect(ids.count == 11)
    for id in ids {
        #expect(try tab.row(id).frame.height == 32, "\(id)")
    }
    // The mark of each row is the state of its agent, as design 15's rail
    // has it: needs you, working, unread, error, and none when idle.
    #expect(tab.mark(Fixture.chatWorkspaceID) == "Needs you")
    #expect(tab.mark("ws-ide-rebuild") == "Working")
    #expect(tab.mark("ws-voice-calls") == "Unread")
    #expect(tab.mark("ws-scaleway") == "Error")
    #expect(tab.mark("ws-f1") == nil)

    // The selected row is on `press`, its name in `text` and 500.
    var png = try tab.scene.png()
    try png.write(to: shotsDir.appendingPathComponent("a914-dock-graphite.png"))
    let standings = try tab.row(Fixture.chatWorkspaceID)
    #expect(close(try tab.color(in: png, of: standings, at: CGPoint(x: 8, y: standings.bounds.midY)), tab.wash(tab.tokens.pressAlpha)))
    #expect(close(try tab.name(Fixture.chatWorkspaceID).textColor, tab.tokens.text.color()))
    #expect(try tab.name(Fixture.chatWorkspaceID).font == Theme.Font.ui(13, .medium))
    // A row that is idle: on the list's color, its name in `soft`.
    let f1 = try tab.row("ws-f1")
    #expect(close(try tab.color(in: png, of: f1, at: CGPoint(x: 8, y: f1.bounds.midY)), tab.tokens.frame.color()))
    #expect(close(try tab.name("ws-f1").textColor, tab.tokens.soft.color()))
    #expect(close(try tab.name("ws-ide-rebuild").textColor, tab.tokens.soft.color()), "an agent at work does not speak")

    // Another row selected: the one whose agent needs the owner keeps its
    // name in `text`, in the regular weight; so do the unread and the error.
    #expect(press(tab.panel, WorkID.row("ws-admin")))
    tab.scene.root.layoutSubtreeIfNeeded()
    png = try tab.scene.png()
    let left = try tab.row(Fixture.chatWorkspaceID)
    #expect(close(try tab.color(in: png, of: left, at: CGPoint(x: 8, y: left.bounds.midY)), tab.tokens.frame.color()))
    #expect(close(try tab.name(Fixture.chatWorkspaceID).textColor, tab.tokens.text.color()))
    #expect(try tab.name(Fixture.chatWorkspaceID).font == Theme.Font.ui(13))
    #expect(close(try tab.name("ws-voice-calls").textColor, tab.tokens.text.color()))
    #expect(close(try tab.name("ws-scaleway").textColor, tab.tokens.text.color()))
    let admin = try tab.row("ws-admin")
    #expect(close(try tab.color(in: png, of: admin, at: CGPoint(x: 8, y: admin.bounds.midY)), tab.wash(tab.tokens.pressAlpha)))
    #expect(close(try tab.name("ws-admin").textColor, tab.tokens.text.color()))

    // Under the pointer an idle row is on `tint`.
    try tab.hover(try tab.row("ws-f1"))
    png = try tab.scene.png()
    try png.write(to: shotsDir.appendingPathComponent("a914-dock-hover-graphite.png"))
    let hovered = try tab.row("ws-f1")
    #expect(close(try tab.color(in: png, of: hovered, at: CGPoint(x: 8, y: hovered.bounds.midY)), tab.wash(tab.tokens.tintAlpha)))
}

@MainActor @Test func a914_aRowOnAnotherMachineHasItsChip() throws {
    let tab = try WorkspacesTab()
    defer { tab.scene.finish() }
    // The fixture's workspaces are on the usual machine, the first host: no chip.
    #expect(findAll(tab.panel.list, prefix: "work.rowMachine.").isEmpty)

    // This Mac gets part 2's sample; its machine in the quiet line shows it.
    let hosts = tab.work.hosts().map { host in
        host.chip.id == "this" ? WorkHost(chip: host.chip, work: Fixture.workState()) : host
    }
    tab.work.hosts = { hosts }
    #expect(press(tab.panel, WorkShellID.host("this")))
    tab.scene.root.layoutSubtreeIfNeeded()
    #expect(tab.work.currentHostID == "this")
    let rows = tab.shownRows
    #expect(Set(rows) == ["w-caracas", "w-lisbon", "w-osaka", "w-nairobi", "w-notes"])
    for id in rows {
        #expect(isShown(tab.panel.list, WorkID.rowMachine(id)), "\(id)")
        #expect(text(tab.panel.list, WorkID.rowMachine(id)) == "This")
        #expect(try tab.row(id).toolTip?.hasSuffix(", on This Mac") == true)
    }
    // A failed row keeps its step, and its two buttons show under the
    // pointer; a row that sets up has its step.
    #expect(text(tab.panel.list, WorkID.rowDetail("w-osaka")) == "Linking shared folders: git tracks data/cache")
    #expect(isShown(tab.panel.list, WorkID.retry("w-osaka")) && isShown(tab.panel.list, WorkID.discard("w-osaka")))
    #expect(try #require(find(tab.panel.list, WorkID.retry("w-osaka"))).alphaValue == 0)
    try tab.hover(try tab.row("w-osaka"))
    #expect(try #require(find(tab.panel.list, WorkID.retry("w-osaka"))).alphaValue == 1)
    #expect(try #require(find(tab.panel.list, WorkID.discard("w-osaka"))).alphaValue == 1)
    try tab.scene.png().write(to: shotsDir.appendingPathComponent("a914-dock-failed-hover-graphite.png"))
    #expect(text(tab.panel.list, WorkID.rowDetail("w-lisbon")) == "Copying files")
    #expect(tab.mark("w-osaka") == "Error" && tab.mark("w-lisbon") == "Working" && tab.mark("w-caracas") == nil)

    // The failed workspace selected: its bar under the list, on a quiet card.
    tab.work.show(workspaceID: "w-osaka", onHost: "this")
    tab.scene.root.layoutSubtreeIfNeeded()
    let view = try #require(tab.scene.controller.workShell?.view)
    let bar = try #require(view.bar)
    #expect(bar.frame == CGRect(x: 0, y: view.bounds.height - WorkspaceBarView.height, width: view.bounds.width, height: WorkspaceBarView.height))
    let png = try tab.scene.png()
    try png.write(to: shotsDir.appendingPathComponent("a914-dock-this-mac-graphite.png"))
    #expect(close(try tab.color(in: png, of: bar, at: CGPoint(x: 10, y: bar.bounds.midY)), tab.wash(tab.tokens.tintAlpha)))
    #expect(text(tab.panel, WorkID.footerName) == "Fitfight")

    // Back on the usual machine: no chip again.
    #expect(press(tab.panel, WorkShellID.host(Fixture.workHostID)))
    tab.scene.root.layoutSubtreeIfNeeded()
    #expect(tab.work.currentHostID == Fixture.workHostID)
    #expect(tab.shownRows.count == 11)
    #expect(findAll(tab.panel.list, prefix: "work.rowMachine.").isEmpty)
}

@MainActor @Test func a914_aHeadingFoldsAndUnfoldsItsGroup() throws {
    let tab = try WorkspacesTab()
    defer { tab.scene.finish() }
    let all = tab.shownRows
    #expect(all.count == 11)
    let heading = try #require(find(tab.panel.list, WorkID.project("p-pitlane")))
    #expect(heading.frame.height == 28)
    #expect(labels(heading).prefix(2) == ["pitlane", "2"], "the name and the count")

    // A project folds its rows, and keeps its heading.
    #expect(press(tab.panel.list, WorkID.project("p-pitlane")))
    #expect(tab.shownRows == all.filter { $0 != "ws-f1" && $0 != "ws-scaleway" })
    #expect(isShown(tab.panel.list, WorkID.project("p-pitlane")))
    try tab.scene.png().write(to: shotsDir.appendingPathComponent("a914-dock-folded-graphite.png"))

    // An organization folds its projects and their rows.
    #expect(press(tab.panel.list, WorkID.organization("o2")))
    #expect(tab.shownRows == ["ws-admin", "ws-images", "ws-glossary", "ws-cap", "ws-blend"])
    #expect(find(tab.panel.list, WorkID.project("p-fitfight")) == nil)
    #expect(isShown(tab.panel.list, WorkID.organization("o2")))

    // Unfolded, it shows its projects as they were: pitlane still folded.
    #expect(press(tab.panel.list, WorkID.organization("o2")))
    #expect(tab.shownRows.count == 9)
    #expect(press(tab.panel.list, WorkID.project("p-pitlane")))
    #expect(tab.shownRows == all)

    // Under the pointer a heading shows its buttons; a click on one of them
    // does what design 15's does, and folds nothing.
    let settings = try #require(find(tab.panel.list, WorkID.projectSettings("p-fitfight")))
    #expect(settings.alphaValue == 0)
    try tab.hover(try #require(find(tab.panel.list, WorkID.project("p-fitfight"))))
    let shown = try #require(find(tab.panel.list, WorkID.projectSettings("p-fitfight")))
    #expect(shown.alphaValue == 1)
    #expect(try #require(find(tab.panel.list, WorkID.newWorkspace("p-fitfight"))).alphaValue == 1)
    try tab.scene.png().write(to: shotsDir.appendingPathComponent("a914-dock-heading-hover-graphite.png"))
    #expect(press(tab.panel.list, WorkID.projectSettings("p-fitfight")))
    #expect(tab.work.sheet != nil)
    #expect(tab.shownRows == all)
    tab.work.send(ProjectSettingsAction.cancel)
    #expect(tab.work.sheet == nil)
}

@MainActor @Test func a914_theFooterShowsTheOrganizationOfTheSelectedWorkspace() throws {
    let tab = try WorkspacesTab()
    defer { tab.scene.finish() }
    let footer = try #require(find(tab.panel, WorkID.footer))
    #expect(isShown(tab.panel, WorkID.footer))
    #expect(text(tab.panel, WorkID.footerName) == "Fitfight")
    #expect(labels(footer) == ["F", "Fitfight"], "the initial, then the name")
    // At the foot of the tab, under the list.
    let view = try #require(tab.scene.controller.workShell?.view)
    #expect(topFrame(footer, in: view).maxY == view.bounds.height - 8)
    #expect(topFrame(tab.panel.list, in: view).maxY <= topFrame(footer, in: view).minY)

    #expect(press(tab.panel, WorkID.row("ws-admin")))
    #expect(text(tab.panel, WorkID.footerName) == "Personal")
    #expect(labels(footer) == ["P", "Personal"])
    #expect(press(tab.panel, WorkID.row("ws-glossary")))
    #expect(text(tab.panel, WorkID.footerName) == "Amman")

    // No workspace selected: no footer, and the list takes its room.
    tab.work.railClick("ws-glossary")
    tab.scene.root.layoutSubtreeIfNeeded()
    #expect(tab.work.selectedWorkspaceID == nil)
    #expect(!isShown(tab.panel, WorkID.footer))
    #expect(tab.panel.list.frame.maxY == tab.panel.bounds.height)
}

@MainActor @Test(arguments: ["cursor", "clay"])
func a914_inEachThemeTheSelectedRowIsOnPressAndTheFooterOnTheThemesColors(_ theme: String) throws {
    let tab = try WorkspacesTab(theme: theme)
    defer { tab.scene.finish() }
    let png = try tab.scene.png()
    try png.write(to: shotsDir.appendingPathComponent("a914-dock-\(theme).png"))
    let standings = try tab.row(Fixture.chatWorkspaceID)
    #expect(close(try tab.color(in: png, of: standings, at: CGPoint(x: 8, y: standings.bounds.midY)), tab.wash(tab.tokens.pressAlpha)))
    #expect(close(try tab.name(Fixture.chatWorkspaceID).textColor, tab.tokens.text.color()))
    #expect(close(try tab.name("ws-f1").textColor, tab.tokens.soft.color()))
    // The square of the initial is on `press`.
    let footer = try #require(find(tab.panel, WorkID.footer))
    #expect(close(try tab.color(in: png, of: footer, at: CGPoint(x: 14, y: 14)), tab.wash(tab.tokens.pressAlpha)))
}
