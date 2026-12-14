import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

private func a3923Group(_ glyph: String, _ color: String, id: String = "group") -> BNWorkspaceGroup {
    var group = BNWorkspaceGroup()
    group.groupID = id
    group.name = "Design"
    group.glyph = glyph
    group.color = color
    return group
}

@MainActor private func a3923Host(_ record: String, _ groups: [BNWorkspaceGroup]) -> PhoneDrawerGroups {
    var host = NeedsYouChiefSample.host
    host.record.id = record
    host.work.workspaceGroups = groups
    return PhoneDrawerGroups(host, machine: record, connection: nil)
}

@MainActor @Test func a3923_deviceSymbolsAndHexColorsFallBackIndependently() {
    func look(_ glyph: String, _ color: String) -> PhoneDrawerGroupLook {
        PhoneDrawerGroupLook(recordID: "Mac", groupID: "group", in: [a3923Host("Mac", [a3923Group(glyph, color)])])
    }
    let short = look("star.fill", "#F8B")
    #expect(short.symbol == "star.fill" && short.color?.hex == "#ff88bb")
    for glyph in ["", "not.a.real.symbol", "star.fill\u{0}", "star\u{202e}.fill",
                  String(repeating: "x", count: Limits.workspaceGroupNameMax + 1)] {
        let fallback = look(glyph, "abc123ff")
        #expect(fallback.symbol == "folder" && fallback.color?.hex == "#abc123")
    }
    for color in ["", "red", "#nothex", "00ff00\n", "\u{202e}ff0000"] {
        let fallback = look("hammer", color)
        #expect(fallback.symbol == "hammer" && fallback.color == nil)
    }
    let none = PhoneDrawerGroupLook(recordID: "Mac", groupID: "", in: [])
    #expect(none.symbol == "circle.dashed" && none.color == nil)
}

@MainActor @Test func a3923_twoMacsMayReuseGroupNamesAndIDsButNeverBorrowEachOthersIcons() throws {
    let home = a3923Host("Home", [a3923Group("star.fill", "#f00")])
    let office = a3923Host("Office", [a3923Group("hammer", "#0f0")])
    func row(_ record: String, _ group: String) -> PhoneDrawerRow {
        PhoneDrawerRow(recordID: record, workspace: PhoneSample.chatWorkspace, projectID: "p", stage: .building,
                       chats: [], groupID: group)
    }
    var unknown = row("Office", "deleted")
    unknown.workspace.id = "unknown"
    unknown.workspace.name = "Testing"
    let rows = [row("Office", "group"), row("Home", "group"), unknown]
    var values = PhoneDrawerValues(rows: rows, groupHosts: [home, office])
    let groups = values.grouped(rows)
    #expect(groups.map(\.title) == ["Design · 1 · Home", "Design · 1 · Office", "No group · 1 · Office"])
    let icons = groups.compactMap { section -> PhoneDrawerGroupLook? in
        guard case .group(let record, let id) = section.id else { return nil }
        return PhoneDrawerGroupLook(recordID: record, groupID: id, in: values.groupHosts)
    }
    #expect(icons.map(\.symbol) == ["star.fill", "hammer", "circle.dashed"])
    #expect(icons.map { $0.color?.hex } == ["#ff0000", "#00ff00", nil])
    #expect(office.selection(rows[0]) == "group" && home.selection(rows[0]).isEmpty)
    #expect(office.selection(unknown).isEmpty)
    let query = PhoneDrawerSearchResults(query: "Testing", values: values, actions: PhoneDrawerActions(), grouping: .groups)
    #expect(query.groups.map(\.title) == ["No group · 1 · Office"])
    values.pinned = [rows[1].id]
    #expect(values.grouped(rows).map(\.title) == ["Design · 1 · Office", "No group · 1 · Office"])

    let duplicate = a3923Host("Home", home.groups + office.groups)
    let accented = a3923Host("Café", [a3923Group("star.fill", "#0f0", id: "Thème")])
    for (record, group, hosts) in [
        ("Home", "group", [home, home]), ("Home", "group", [duplicate]),
        ("Cafe\u{301}", "Thème", [accented]), ("Café", "The\u{300}me", [accented]),
    ] {
        let look = PhoneDrawerGroupLook(recordID: record, groupID: group, in: hosts)
        #expect(look.symbol == "folder" && look.color == nil)
    }
    #expect(accented.selection(row("Café", "The\u{300}me")).isEmpty)
    #expect(PhoneDrawerGroupMove(row("Home", ""), on: duplicate, to: "group") == nil)
}

@MainActor @Test func a3923_groupStreamChangesItsAppearanceAndInvalidatesThePreviousMenu() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    var snapshot = phoneSnapshot()
    snapshot.workspaceGroups = [a3923Group("hammer", "#f00")]
    await setup.host.set(snapshot: snapshot)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("current group") {
        model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false
            && PhoneDrawerGroups.live(model).first?.groups.first?.glyph == "hammer"
    }
    let source = try #require(PhoneDrawerGroups.live(model).first)
    let row = try #require(PhoneRoot.drawerRows(hosts: model.hosts, facts: [:], now: Date()).first)
    let stale = try #require(PhoneDrawerGroupMove(row, on: source, to: "group"))
    var update = BNHostEvent()
    update.workspaceGroupUpserted = a3923Group("star.fill", "#0f0")
    try await setup.host.pushHostEvent(update)
    await phoneEventually("updated glyph and tint") {
        let look = PhoneDrawerGroupLook(recordID: source.recordID, groupID: "group", in: PhoneDrawerGroups.live(model))
        return look.symbol == "star.fill" && look.color?.hex == "#00ff00"
    }
    await #expect(throws: PhoneCreateError.self) { try await stale.perform(on: model) }
    #expect(await setup.host.commands.allSatisfy { if case .setWorkspaceGroup = $0 { false } else { true } })
}

#if os(macOS)
import AppKit

@MainActor @Test func a3923_theHeadingPaintsTheSelectedSymbolTintAtLargestText() throws {
    let host = a3923Host("Home", [a3923Group("star.fill", "#ff0000")])
    let look = PhoneDrawerGroupLook(recordID: "Home", groupID: "group", in: [host])
    let none = PhoneDrawerGroupLook(recordID: "Home", groupID: "", in: [host])
    let drawer = VStack(alignment: .leading, spacing: PhoneTheme.Drawer.sectionTop) {
        look.heading("Design for larger displays · 1 · Home")
        none.heading("No group · 2 · Home")
        look.menuLabel("Design for larger displays")
        none.menuLabel("No group")
    }
    .phoneFont(PhoneTheme.Drawer.sectionSize, .medium)
    .foregroundStyle(PhoneTheme.Color.soft)
    .frame(width: PhoneTheme.Drawer.width)
    .background(PhoneTheme.Color.drawer)
    // Use the same deviceRGB bitmap as drawnColor, including on wide-gamut screens.
    let png = try PhoneSnapshot.png(drawing: drawer, dynamicTypeSize: PhoneTheme.largestTextSize)
    Attachment.record(png, named: "a3923-group-heading.png")
    let rendered = try #require(NSBitmapImageRep(data: png))
    let expected = drawnColor(PhoneTheme.color(hex: "#ff0000"))
    for y in 0..<(rendered.pixelsHigh / 2) {
        for x in 0..<rendered.pixelsWide {
            guard let color = rendered.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
            let pixel = (Int(color.redComponent * 255), Int(color.greenComponent * 255), Int(color.blueComponent * 255))
            if phoneNear(pixel, expected) { return }
        }
    }
    Issue.record("The selected red group icon did not reach the rendered drawer")
}
#endif
