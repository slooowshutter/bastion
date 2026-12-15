import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

private let a3581Group = BNWorkspaceGroup.with {
    $0.groupID = "group"
    $0.name = "Design"
    $0.glyph = "unsupported.symbol"
    $0.color = "#A57BD9"
    $0.position = 2
    $0.createdMs = 100
}

@MainActor private func a3581Owner(_ groups: [BNWorkspaceGroup], created: UInt64 = 10) -> SidebarOwnerGroups {
    var state = WorkState()
    state.workspaceGroups = groups
    state.projects = [.with { $0.projectID = "p"; $0.createdMs = created }]
    state.workspaces = [.with { $0.workspaceID = "row"; $0.projectID = "p"; $0.groupID = "group"; $0.state = .ready }]
    return SidebarOwnerGroups(hostID: "mac", work: state)
}

@MainActor private func a3581Sidebar() -> SidebarView {
    _ = NSApplication.shared
    let sidebar = SidebarView()
    sidebar.frame = NSRect(x: 0, y: 0, width: 280, height: 640)
    sidebar.hostID = "mac"
    sidebar.byOwner = true
    let row = WorkspaceRow(id: "row", name: "Row", branch: "main", status: .ready, detail: "", portBase: 0)
    sidebar.sections = [OrganizationSection(id: "org", name: "Org", projects: [
        ProjectSection(id: "p", name: "App", isGit: true, rows: [row]),
    ])]
    sidebar.owner = a3581Owner([a3581Group])
    return sidebar
}

@MainActor private func a3581Menu(_ sidebar: SidebarView) throws -> NSMenu {
    sidebar.layoutSubtreeIfNeeded()
    return try #require(sidebar.block("owner:group")?.contextMenu?())
}

@MainActor private func a3581Open(_ sidebar: SidebarView) throws -> SidebarGroupLook {
    let menu = try a3581Menu(sidebar)
    #expect(menu.item(withTitle: "Icon")?.submenu != nil && menu.item(withTitle: "Color")?.submenu != nil)
    let index = try #require(menu.items.firstIndex { $0.title == "Icon and color…" })
    try #require(menu.items[index].isEnabled)
    menu.performActionForItem(at: index)
    return try #require(sidebar.groupLook)
}

@MainActor @Test func a3581_onlyTheHostAdvancesThePaletteAndEachEditPreservesTheOtherChoice() throws {
    let sidebar = a3581Sidebar()
    var sent: [BNWorkspaceGroup] = []
    sidebar.onOwnerChange = { [weak sidebar] _, command in
        if case .upsertWorkspaceGroup(let request) = command { sent.append(request.group) }
        sidebar?.ownerBusy = true
    }
    let look = try a3581Open(sidebar)
    let root = look.content
    let window = host(root, size: root.frame.size)
    defer { window.orderOut(nil) }
    let colors = findAll(root, prefix: "sidebar.look.color.").compactMap { $0 as? NSButton }
    let icons = findAll(root, prefix: "sidebar.look.icon.").compactMap { $0 as? NSButton }
    #expect(colors.count == 9 && icons.count == 30)
    #expect(Set(icons.map { $0.frame.minX }).count == 6)
    #expect(Set(icons.map { $0.frame.minY }).count == 5)
    #expect(icons.allSatisfy { $0.state == .off })
    #expect(icons.allSatisfy { $0.accessibilityLabel()?.hasPrefix("Icon ") == true && root.bounds.contains($0.frame) })
    let purple = try #require(find(root, "sidebar.look.color.#A57BD9") as? NSButton)
    let orange = try #require(find(root, "sidebar.look.color.#E99A5C") as? NSButton)
    let book = try #require(find(root, "sidebar.look.icon.book") as? NSButton)
    #expect(purple.state == .on && orange.state == .off)
    #expect(orange.accessibilityLabel() == "Color Orange")
    purple.performClick(nil)
    #expect(sent.isEmpty)
    orange.performClick(nil)
    var selected = a3581Group
    selected.color = "#E99A5C"
    #expect(sent == [selected])
    #expect(sidebar.ownerBusy && !book.isEnabled && purple.state == .on && orange.state == .off)
    #expect(try a3581Menu(sidebar).item(withTitle: "Icon and color…")?.isEnabled == false)
    // The reply comes before the stream. An older copy must not overwrite the new color.
    sidebar.ownerBusy = false
    book.performClick(nil)
    #expect(sent.count == 1 && !book.isEnabled)
    sidebar.owner = a3581Owner([selected])
    sidebar.layoutSubtreeIfNeeded()
    #expect(sidebar.groupLook === look && orange.state == .on && book.isEnabled)
    #expect(close(book.contentTintColor, SidebarMetrics.iconColor(0xE99A5C)))
    let colored = selected
    book.performClick(nil)
    selected.glyph = "book"
    #expect(sent == [colored, selected])
    // Here the stream arrives first. No additional write until the reply.
    sidebar.owner = a3581Owner([selected])
    #expect(book.state == .on && !purple.isEnabled)
    sidebar.ownerBusy = false
    #expect(sidebar.groupLook === look && purple.isEnabled)
    Attachment.record(try Snapshotter.png(of: root, size: root.frame.size), named: "a3581-group-picker.png")
}

@MainActor @Test func a3581_arrowsMoveFocusAndOnlyReturnWritesWhileEscapeDismisses() throws {
    let sidebar = a3581Sidebar()
    var edits: [BNWorkspaceGroup] = []
    sidebar.onOwnerChange = { _, command in
        if case .upsertWorkspaceGroup(let change) = command { edits.append(change.group) }
    }
    let look = try a3581Open(sidebar)
    let root = look.content
    let window = host(root, size: root.frame.size)
    defer { window.orderOut(nil) }
    let grey = try #require(find(root, "sidebar.look.color.#9B9B9B") as? NSButton)
    try #require(window.makeFirstResponder(grey))
    func key(_ value: String, _ code: UInt16) throws {
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: value, charactersIgnoringModifiers: value,
            isARepeat: false, keyCode: code))
        window.firstResponder?.keyDown(with: event)
    }
    try key("\u{F701}", 125)
    #expect(window.firstResponder === find(root, "sidebar.look.icon.trophy"))
    try key("\u{F703}", 124)
    #expect(window.firstResponder === find(root, "sidebar.look.icon.building.columns"))
    try key("\u{F702}", 123)
    try key("\u{F700}", 126)
    #expect(window.firstResponder === grey && edits.isEmpty)
    try key("\r", 36)
    #expect(edits.count == 1 && edits.first?.color == "#9B9B9B")
    try key("\u{1B}", 53)
    #expect(sidebar.groupLook == nil && edits.count == 1)
}

@MainActor @Test func a3581_removedReplacedRetargetedAndRenamedGroupsCannotBeWrittenFromOldButtons() throws {
    for change in ["removed", "renamed", "identity", "host", "project", "replaced", "status"] {
        let sidebar = a3581Sidebar()
        sidebar.filterProject("p", on: "mac")
        var commands: [BNCommand.OneOf_Body] = []
        sidebar.onOwnerChange = { _, command in commands.append(command) }
        let picker = try a3581Open(sidebar)
        let button = try #require(find(picker.content, "sidebar.look.icon.book") as? NSButton)
        var group = a3581Group
        switch change {
        case "removed": sidebar.owner = a3581Owner([])
        case "renamed":
            group.name = "External"
            sidebar.owner = a3581Owner([group])
        case "identity":
            group.createdMs += 1
            sidebar.owner = a3581Owner([group])
        case "host": sidebar.hostID = "other"
        case "project": sidebar.filterProject(nil, on: "mac")
        case "replaced": sidebar.owner = a3581Owner([group], created: 11)
        default: sidebar.byOwner = false
        }
        button.performClick(nil)
        #expect(sidebar.groupLook == nil && commands.isEmpty, "changed \(change)")
    }
}

@MainActor @Test func a3581_menuAndDispatchRecheckTheFocusedProjectBeforeWriting() throws {
    let sidebar = a3581Sidebar()
    let old = try a3581Menu(sidebar)
    sidebar.filterProject("p", on: "mac")
    old.performActionForItem(at: try #require(old.items.firstIndex { $0.title == "Icon and color…" }))
    #expect(sidebar.groupLook == nil)
    var sent: (SidebarOwnerGroups, BNCommand.OneOf_Body)?
    sidebar.onOwnerChange = { source, command in sent = (source, command) }
    let picker = try a3581Open(sidebar)
    #expect(press(picker.content, "sidebar.look.icon.book"))
    let (source, command) = try #require(sent)
    #expect(source.permits(command, now: sidebar.owner, projectID: "p"))
    #expect(!source.permits(command, now: sidebar.owner, projectID: nil))
    #expect(!source.permits(command, now: a3581Owner([a3581Group], created: 11), projectID: "p"))
    #expect(!source.permits(command, now: a3581Owner([]), projectID: "p"))
}

@MainActor @Test func a3581_realHostRejectionLeavesThePreviousChoiceAndAllowsRetry() async throws {
    var snapshot = try A949AppBench.snapshot()
    snapshot.workspaceGroups = [a3581Group]
    snapshot.workspaces[0].groupID = a3581Group.groupID
    let requests = Shared<[BNWorkspaceGroup]>([])
    let answer: @Sendable (BNCommand) -> BNCommandResult.OneOf_Result? = { command in
        guard case .upsertWorkspaceGroup(let edit)? = command.body else { return nil }
        requests.change { $0.append(edit.group) }
        if requests.value.count == 1 { return a35Error(.notFound, "Picker rejected.") }
        return .workspaceGroup(edit.group)
    }
    try await withFixApp(snapshot: snapshot, answer: answer) { app, dock in
        try await a35Until("the host sent the group") { app.work.hosts().first?.work.workspaceGroups == [a3581Group] }
        if !app.work.isListOpen { app.work.toggleList() }
        let sidebar = try #require((dock.workShell.view.list as? WorkPanelView)?.sidebar)
        sidebar.isHidden = false
        sidebar.frame = NSRect(x: 0, y: 0, width: 280, height: 700)
        sidebar.byOwner = true
        let picker = try a3581Open(sidebar)
        let book = try #require(find(picker.content, "sidebar.look.icon.book") as? NSButton)
        book.performClick(nil)
        #expect(sidebar.ownerBusy && !book.isEnabled)
        try await a35Until("the host rejected the icon") { !sidebar.ownerBusy && sidebar.ownerError != nil }
        var expected = a3581Group
        expected.glyph = "book"
        #expect(requests.value == [expected] && book.state == .off && book.isEnabled)
        #expect(shownText(picker.content).contains("Picker rejected."))
        book.performClick(nil)
        try await a35Until("retry reached the host") { requests.value.count == 2 && !sidebar.ownerBusy }
        #expect(sidebar.ownerError == nil && requests.value == [expected, expected])
        #expect(sidebar.groupLook === picker && !book.isEnabled && book.state == .off)
    }
}
