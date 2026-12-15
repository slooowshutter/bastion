import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private func a4112List() -> BNMcpHeaderList {
    .with {
        $0.revision = BastionID.make()
        $0.target.serverID = BastionID.make()
        $0.target.createdMs = 1
        $0.target.url = "https://example.invalid/tools"
        $0.target.headerName = "Authorization"
        $0.keys = [
            .with { $0.keyID = "primary"; $0.name = "Original" },
            .with { $0.keyID = BastionID.make(); $0.name = "Studio" },
            .with { $0.keyID = BastionID.make(); $0.name = "Weekend" },
        ]
    }
}

@MainActor @Test func a4112_movesOnlyOnePriorityInTheDisplayedOrder() {
    let list = a4112List()
    let draft = McpHeaderKeyDraft()
    let ids = list.keys.map(\.keyID)
    var orders: [[String]] = []
    let submit: McpHeaderKeyDraft.Submit = { revision, action in
        #expect(revision == list.revision)
        if case .order(let order) = action { orders.append(order.keyIds) }
        else { Issue.record("Expected only a priority change") }
    }
    draft.present(list)
    let visit = draft.visit
    draft.move(ids[0], up: true, visit: visit, submit: submit)
    draft.move(ids[2], up: false, visit: visit, submit: submit)
    draft.move("absent", up: true, visit: visit, submit: submit)
    #expect(orders.isEmpty)
    draft.move(ids[1], up: true, visit: visit, submit: submit)
    draft.move(ids[1], up: true, visit: visit, submit: submit)
    #expect(orders == [[ids[1], ids[0], ids[2]]])
    draft.present(list)
    draft.move(ids[1], up: true, visit: visit, submit: submit)
    draft.move(ids[1], up: false, visit: draft.visit, submit: submit)
    #expect(orders == [[ids[1], ids[0], ids[2]], [ids[0], ids[2], ids[1]]])
}

@MainActor @Test func a4112_rejectsInvalidOrDuplicateDraftsAndClearsBothFieldsBeforeSaving() throws {
    let list = a4112List()
    let draft = McpHeaderKeyDraft()
    draft.present(list)
    draft.begin(.add, visit: draft.visit)
    let edit = try #require(draft.form)
    let name = draft.field(edit, secure: false)
    let value = draft.field(edit, secure: true)
    var sent = 0
    let sample = BastionID.make()
    let submit: McpHeaderKeyDraft.Submit = { revision, action in
        sent += 1
        #expect(name.wrappedValue.isEmpty && value.wrappedValue.isEmpty && draft.form == nil)
        #expect(revision == list.revision)
        guard case .add(let added) = action else { Issue.record("Expected an addition"); return }
        let matches = added.keyID.isEmpty && added.name == "Work" && added.value == sample
        #expect(matches)
    }
    value.wrappedValue = sample
    for invalid in ["", " Studio", "New ", "Work\nHome", "sTUDio", String(repeating: "a", count: Limits.vaultNameMaxBytes + 1)] {
        name.wrappedValue = invalid
        draft.save(edit, submit: submit)
    }
    name.wrappedValue = "Work"
    for invalid in ["", " ", sample + "\n", sample + "\r", "\t" + sample, "Work", String(repeating: "a", count: Limits.secretMaxBytes + 1)] {
        value.wrappedValue = invalid
        draft.save(edit, submit: submit)
    }
    #expect(sent == 0)
    value.wrappedValue = sample
    draft.save(edit, submit: submit)
    draft.save(edit, submit: submit)
    #expect(sent == 1)
}

@MainActor @Test func a4112_onlyCurrentConfirmedEditsMayActOnTheSelectedEntry() throws {
    var list = a4112List()
    let draft = McpHeaderKeyDraft()
    let id = list.keys[1].keyID
    let sample = BastionID.make()
    var sent: [String] = []
    let submit: McpHeaderKeyDraft.Submit = { revision, action in
        #expect(revision == list.revision)
        switch action {
        case .rename(let key) where key.keyID == id && key.name == "Away": sent.append("rename")
        case .replace(let key) where key.keyID == id && key.name.isEmpty && key.value == sample: sent.append("replace")
        case .removeID(let key) where key == id: sent.append("remove")
        default: Issue.record("Unexpected edit or selection")
        }
    }
    draft.present(list)
    draft.begin(.rename, keyID: "absent", visit: draft.visit)
    #expect(draft.form == nil)
    draft.begin(.rename, keyID: id, visit: draft.visit)
    let rename = try #require(draft.form)
    let name = draft.field(rename, secure: false)
    #expect(name.wrappedValue == "Studio")
    name.wrappedValue = "ORIGINAL"
    draft.save(rename, submit: submit)
    name.wrappedValue = "Away"
    draft.save(rename, submit: submit)
    #expect(sent == ["rename"])

    draft.present(list)
    draft.begin(.replace, keyID: id, visit: draft.visit)
    let old = try #require(draft.form)
    let secret = draft.field(old, secure: true)
    secret.wrappedValue = sample
    list.revision = BastionID.make()
    draft.present(list)
    draft.save(old, submit: submit)
    #expect(secret.wrappedValue.isEmpty)
    draft.begin(.replace, keyID: id, visit: draft.visit)
    let replacement = try #require(draft.form)
    secret.wrappedValue = sample
    #expect(draft.field(replacement, secure: true).wrappedValue.isEmpty)
    draft.field(replacement, secure: true).wrappedValue = sample
    draft.save(replacement, submit: submit)
    #expect(sent == ["rename", "replace"])

    draft.present(list)
    draft.begin(.remove, keyID: id, visit: draft.visit)
    let pending = try #require(draft.form)
    draft.cancel(pending)
    draft.begin(.remove, keyID: id, visit: draft.visit)
    let confirmed = try #require(draft.form)
    draft.save(pending, submit: submit)
    #expect(sent == ["rename", "replace"])
    draft.save(confirmed, submit: submit)
    #expect(sent == ["rename", "replace", "remove"])
    draft.present(list)
    draft.begin(.add, visit: draft.visit)
    let last = try #require(draft.form)
    draft.field(last, secure: false).wrappedValue = "Other"
    draft.field(last, secure: true).wrappedValue = sample
    draft.present(nil)
    draft.save(last, submit: submit)
    #expect(draft.visit == nil && draft.form == nil && sent.count == 3)
}

@MainActor @Test func a4112_mountedCompactEditorFitsLongPublicNames() throws {
    var list = a4112List()
    list.keys[1].name = String(repeating: "W", count: Limits.vaultNameMaxBytes)
    let narrow = VaultMetrics.fieldWidth + VaultMetrics.tile
    let editor = McpHeaderKeyEditor(list: list, busy: false) { _, _ in Issue.record("Presentation sent a command") }
    let root = NSHostingView(rootView: editor.frame(width: narrow).fixedSize(horizontal: false, vertical: true))
    let size = root.fittingSize
    let window = host(root, size: size)
    defer { window.close() }
    root.layoutSubtreeIfNeeded()
    #expect(size.width <= narrow && size.height > VaultMetrics.rowHeight)
    let png = try Snapshotter.png(of: root, size: size)
    Attachment.record(png, named: "a4112-compact.png")
}
