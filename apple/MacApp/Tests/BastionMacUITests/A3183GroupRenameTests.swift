import AppKit
import BastionKit
@testable import BastionMacUI
import Testing

@MainActor @Test func a3183_renameInPlaceAndCancelOnStaleContext() throws {
    _ = NSApplication.shared
    let view = SidebarView()
    view.frame = CGRect(x: 0, y: 0, width: 280, height: 640)
    var state = WorkState()
    let original = BNWorkspaceGroup.with {
        $0.groupID = "ui"; $0.name = "Design"; $0.color = "#A57BD9"; $0.glyph = "paintpalette"; $0.position = 2
    }
    state.workspaceGroups = [original]
    view.hostID = "h"
    view.owner = SidebarOwnerGroups(hostID: "h", work: state)
    view.byOwner = true
    var sent: [BNCommand.OneOf_Body] = []
    view.onOwnerChange = { _, cmd in sent.append(cmd) }
    func begin(_ name: String) throws -> DockRenameField {
        view.layoutSubtreeIfNeeded()
        let heading = try #require(view.block("owner:ui"))
        let menu = try #require(heading.contextMenu?())
        let index = try #require(menu.items.firstIndex { $0.title == "Rename…" })
        menu.performActionForItem(at: index)
        view.layoutSubtreeIfNeeded()
        let form = try #require(view.ownerForm)
        #expect(heading.isHidden && form.frame == heading.frame && form.superview === heading.superview)
        #expect(form.name.stringValue == original.name)
        form.name.stringValue = name
        return try #require(form.rename)
    }
    let end = Notification(name: NSControl.textDidEndEditingNotification)
    let field = try begin("  UI  ")
    field.controlTextDidEndEditing(end)
    field.controlTextDidEndEditing(end)
    var updated = original
    updated.name = "UI"
    #expect(sent == [.upsertWorkspaceGroup(.with { $0.group = updated })])
    #expect(view.ownerForm == nil)
    sent.removeAll()
    for name in [" ", "Design"] {
        try begin(name).onEnd?(true)
        #expect(view.ownerForm == nil)
    }
    let escape = try begin("Change")
    #expect(escape.control(escape.field, textView: NSTextView(), doCommandBy: #selector(NSResponder.cancelOperation(_:))))
    escape.controlTextDidEndEditing(end)
    #expect(view.ownerForm == nil)
    let invalid = try begin("bad\nname")
    invalid.onEnd?(true)
    #expect(view.ownerError != nil)
    invalid.onEnd?(false)
    let busy = try begin("Busy")
    view.ownerBusy = true
    busy.controlTextDidEndEditing(end)
    view.ownerBusy = false
    let stale = try begin("Stale")
    state.workspaceGroups.removeAll()
    view.owner = SidebarOwnerGroups(hostID: "h", work: state)
    stale.controlTextDidEndEditing(end)
    #expect(view.ownerForm == nil && view.ownerError != nil)
    state.workspaceGroups = [original]
    view.owner = SidebarOwnerGroups(hostID: "h", work: state)
    let last = try begin("Other")
    view.hostID = "other"
    last.controlTextDidEndEditing(end)
    #expect(view.ownerForm == nil && sent.isEmpty)
}
