import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

private struct LibraryMac54: Sendable {
    let source = BastionID.make()
    let archive = BastionID.make()
    let chat = BastionID.make()
    let path = ".context/artifacts/Project map.html"
    let page = Data("<h1>Live page</h1>".utf8)
    let oldPage = Data("<h1>Earlier copy</h1>".utf8)
    let copyID = BastionID.make()
    let status = Shared(BNSavedArtifacts())
    let calls = Shared<[String]>([])

    var state: BNHostSnapshot {
        .with { state in
            let organization = BastionID.make()
            let project = BastionID.make()
            state.organizations = [.with { $0.organizationID = organization; $0.name = "Studio" }]
            state.projects = [.with {
                $0.projectID = project; $0.organizationID = organization
                $0.name = "Maps"; $0.kind = .git; $0.createdMs = 10
            }]
            for id in [source, archive] {
                state.workspaces.append(.with {
                    $0.projectID = project; $0.workspaceID = id
                    $0.name = id == source ? "Review" : "First draft"
                    $0.createdMs = 20
                    $0.state = id == source ? .ready : .archived
                    if id == archive { $0.archivedMs = 1_767_225_600_000 }
                })
            }
            state.chats = [.with {
                $0.workspaceID = source; $0.chatID = chat; $0.title = "Station map"
                $0.createdMs = 30; $0.agent = "claude"; $0.state = .idle
            }]
        }
    }

    func entry(_ id: String, data: Data) -> BNSavedArtifact {
        .with {
            $0.savedID = id == archive ? copyID : BastionID.make()
            $0.source.workspaceID = id
            $0.source.workspaceCreatedMs = 20
            $0.source.path = path
            $0.savedMs = id == archive ? 1_767_200_000_000 : 1_767_240_000_000
            $0.bytes = UInt64(data.count)
            $0.revision = KeyProofs.fingerprint(data)
        }
    }

    private func file(_ data: Data) -> BNCommandResult.OneOf_Result {
        .file(.with {
            $0.path = path; $0.bytes = UInt64(data.count); $0.text = true
            $0.data = data; $0.revision = KeyProofs.fingerprint(data)
        })
    }

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        switch command.body {
        case .listFiles(let request) where request.workspaceID == source:
            return .files(.with { list in
                list.entries = [.with { $0.path = path; $0.kind = .file; $0.git = .ignored; $0.bytes = UInt64(page.count) }]
            })
        case .readWorkspaceArtifact(let request) where request.workspaceID == source:
            calls.change { $0.append("live") }
            return file(page)
        case .listSavedArtifacts:
            calls.change { $0.append("list") }
            return .savedArtifacts(status.value)
        case .readSavedArtifact(let read) where read.saved.savedID == copyID:
            calls.change { $0.append("archived") }
            return file(oldPage)
        case .changeSavedArtifact(let change) where change.expectedRevision == status.value.revision:
            switch change.action {
            case .save(let add) where add.source.workspaceID == source && add.revision == KeyProofs.fingerprint(page):
                calls.change { $0.append("save") }
                status.change { list in
                    list.revision = BastionID.make()
                    list.entries.insert(entry(source, data: page), at: 0)
                }
            case .remove(let item) where item.savedID == copyID && item.source.workspaceID == archive:
                calls.change { $0.append("remove") }
                status.change { list in
                    list.revision = BastionID.make()
                    list.entries.removeAll { $0.savedID == copyID }
                }
            default: return a35Error(.failedPrecondition, "Unexpected change")
            }
            return .savedArtifacts(status.value)
        case .sendPrompt, .answerApproval, .readFile, .writeFile:
            calls.change { $0.append("unwanted") }
            return nil
        default: return nil
        }
    }
}

@MainActor @Test func a3954_archiveAndLiveSourcesWithIdenticalFilenamesHaveSeparateSaveAndRemoveActions() async throws {
    let process: NSObject = NSApplication.shared
    let attribute = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let original = process.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: attribute)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = process.perform(set, with: NSNumber(value: true), with: attribute)
    defer { _ = process.perform(set, with: NSNumber(value: original), with: attribute) }

    let mac = LibraryMac54()
    mac.status.change {
        $0.revision = BastionID.make()
        $0.entries = [mac.entry(mac.archive, data: mac.oldPage)]
    }
    try await withFixApp(snapshot: mac.state, answer: { mac.answer($0) }) { app, host in
        let owner = host.controller
        owner.feed.attach(app)
        try await a35Until("active and archived workspaces") { app.hosts["rec-box"]?.work.workspaces.count == 2 }
        app.work.show(workspaceID: mac.source, onHost: "rec-box")
        owner.home.leave()
        app.showChat(mac.chat, inWorkspace: mac.source)
        host.rootView.layoutSubtreeIfNeeded()
        try await a35Until("selected chat") { app.chat.slots[mac.chat] != nil }
        app.chat.send(ComposerAction.draftChanged("Keep this draft"))
        owner.palette.open(">Workspace: Artifacts", animated: false)
        try #require(owner.palette.items.first?.key == "workspace.artifacts")
        owner.palette.runSelected()
        let overlay = try #require(app.host.shownSheet as? SheetOverlay)
        @MainActor func node(_ id: String) -> AnyObject? {
            overlay.layoutSubtreeIfNeeded()
            var pending: [AnyObject] = [overlay.content]
            var seen = Set<ObjectIdentifier>()
            while let next = pending.popLast() {
                guard seen.insert(ObjectIdentifier(next)).inserted else { continue }
                if next.accessibilityIdentifier?() == id { return next }
                pending += ((next.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        @MainActor func press(_ id: String) async throws {
            try await a35Until(id) { node(id) != nil }
            try #require(node(id)?.accessibilityPerformPress?() == true)
        }
        try await press("artifacts.page.0")
        try await a35Until("available save") { node("artifacts.save") != nil }
        #expect(mac.calls.value == ["live"])
        try await press("artifacts.save")
        try await a35Until("saved") { node("artifacts.saved") != nil }
        #expect(mac.calls.value == ["live", "list", "save"])
        try await press("artifacts.back")
        try await press("artifacts.library")
        let archived = "artifacts.saved.page." + mac.copyID
        try await a35Until("saved pages list") { node(archived) != nil }
        Attachment.record(try Snapshotter.png(of: overlay, size: overlay.bounds.size, scale: 1), named: "a3954-saved.png")
        try await press(archived)
        try await press("artifacts.saved")
        try await press("artifacts.remove.cancel")
        #expect(mac.calls.value == ["live", "list", "save", "list", "archived"])
        try await press("artifacts.saved")
        try await press("artifacts.remove.confirm")
        try await a35Until("only the current page stays saved") {
            node(archived) == nil && node("artifacts.saved.notice") != nil && node("artifacts.workspace") != nil
        }
        #expect(mac.status.value.entries.map(\.source.workspaceID) == [mac.source])
        #expect(mac.calls.value == ["live", "list", "save", "list", "archived", "remove"])
        let stale = try #require(node("artifacts.saved.refresh"))
        try await press("artifacts.close")
        #expect(app.artifactSheet == nil && !app.anySheetOpen() && app.chat.draft(of: mac.chat) == "Keep this draft")
        _ = stale.accessibilityPerformPress?()
        await Task.yield()
        #expect(mac.calls.value == ["live", "list", "save", "list", "archived", "remove"])
    }
}
