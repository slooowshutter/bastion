import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

private struct ArchiveMac62: Sendable {
    let source = BastionID.make()
    let archive = BastionID.make()
    let chat = BastionID.make()
    let archivedMs: UInt64 = 1_767_225_600_000
    let path = ".context/artifacts/Trail map.html"
    let page = Data("<h1>Earlier route</h1>".utf8)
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
                    $0.name = id == source ? "Review" : "First route"
                    $0.createdMs = 20
                    $0.state = id == source ? .ready : .archived
                    if id == archive { $0.archivedMs = archivedMs }
                })
            }
            state.chats = [.with {
                $0.workspaceID = source; $0.chatID = chat; $0.title = "Station map"
                $0.createdMs = 30; $0.agent = "claude"; $0.state = .requiresAction; $0.pendingApprovals = 1
            }]
        }
    }

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        let target = BNReadWorkspaceArtifact.with {
            $0.workspaceID = archive; $0.workspaceCreatedMs = 20; $0.path = path
        }
        switch command.body {
        case .listFiles(let request) where request.workspaceID == source:
            return .files(.init())
        case .listArchivedArtifacts(let request):
            calls.change { $0.append("archive") }
            guard request.workspaceID == archive, request.workspaceCreatedMs == 20,
                  request.archivedMs == archivedMs else { return a35Error(.failedPrecondition, "Wrong archive") }
            return .archivedArtifacts(.with { $0.archive = request; $0.paths = [path] })
        case .readArchivedArtifact(let read):
            calls.change { $0.append("read") }
            guard read.source == target, read.archivedMs == archivedMs else { return a35Error(.failedPrecondition, "Wrong page") }
            return .file(.with {
                $0.path = path; $0.bytes = UInt64(page.count); $0.text = true
                $0.data = page; $0.revision = KeyProofs.fingerprint(page)
            })
        case .listSavedArtifacts:
            calls.change { $0.append("saved") }
            return .savedArtifacts(.init())
        case .saveArchivedArtifact(let save):
            calls.change { $0.append("save") }
            guard save.page.source == target, save.archivedMs == archivedMs, save.expectedRevision.isEmpty,
                  save.page.revision == KeyProofs.fingerprint(page) else { return a35Error(.failedPrecondition, "Wrong source") }
            return .savedArtifacts(.with { list in
                list.revision = BastionID.make()
                list.entries = [.with {
                    $0.savedID = BastionID.make(); $0.source = target; $0.savedMs = archivedMs + 1
                    $0.bytes = UInt64(page.count); $0.revision = save.page.revision
                }]
            })
        case .readWorkspaceArtifact, .readSavedArtifact, .changeSavedArtifact, .restoreWorkspace, .deleteWorkspace,
             .readFile, .writeFile, .sendPrompt, .answerApproval:
            calls.change { $0.append("unwanted") }
            return nil
        default: return nil
        }
    }
}

@MainActor @Test func a3962_openAndSaveOneArchivedPageThenReturnToAnEmptyLiveListWithoutRestoring() async throws {
    let process: NSObject = NSApplication.shared
    let attribute = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let original = process.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: attribute)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = process.perform(set, with: NSNumber(value: true), with: attribute)
    defer { _ = process.perform(set, with: NSNumber(value: original), with: attribute) }

    let mac = ArchiveMac62()
    try await withFixApp(snapshot: mac.state, answer: { mac.answer($0) }) { app, host in
        let owner = host.controller
        owner.feed.attach(app)
        let id = "rec-box"
        try await a35Until("Live and archived workspaces") { app.hosts[id]?.work.workspaces.count == 2 }
        app.work.show(workspaceID: mac.source, onHost: id)
        owner.home.leave()
        app.showChat(mac.chat, inWorkspace: mac.source)
        host.rootView.layoutSubtreeIfNeeded()
        try await a35Until("Selected chat") { app.chat.slots[mac.chat] != nil }
        app.chat.send(ComposerAction.draftChanged("Keep this draft"))
        let tabs = owner.dock.model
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

        let row = "artifacts.archive." + mac.archive
        try await a35Until("Empty workspace list") { node("artifacts.empty") != nil }
        #expect(mac.calls.value.isEmpty)
        try await press("artifacts.archived")
        try await a35Until("Archive names without a file request") { node(row) != nil }
        #expect(node("artifacts.archive." + mac.source) == nil && mac.calls.value.isEmpty)
        Attachment.record(try Snapshotter.png(of: overlay, size: overlay.bounds.size, scale: 1), named: "a3962-archives.png")
        try await press(row)
        try await a35Until("Archive pages without reading HTML") { node("artifacts.page.0") != nil }
        #expect(mac.calls.value == ["archive"])
        try await press("artifacts.page.0")
        try await press("artifacts.source")
        try await a35Until("Verified source of the archived page") { node("artifacts.html") != nil }
        #expect(mac.calls.value == ["archive", "read"])
        try await press("artifacts.save")
        try await a35Until("Confirmed saved copy") { node("artifacts.saved") != nil }
        let expected = ["archive", "read", "saved", "save"]
        #expect(mac.calls.value == expected)
        try await press("artifacts.back")
        try await press("artifacts.archives")
        try await press("artifacts.workspace")
        try await a35Until("Original live list") { node("artifacts.empty") != nil && node("artifacts.html") == nil }
        #expect(owner.dock.model == tabs && app.chat.shown?.chatID == mac.chat)
        #expect(app.chat.draft(of: mac.chat) == "Keep this draft")
        #expect(app.hosts[id]?.work.chats.first?.pendingApprovals == 1)

        try await press("artifacts.archived")
        try await a35Until("Archive row available again") { node(row) != nil }
        let stale = try #require(node(row))
        let index = try #require(app.hosts[id]?.work.workspaces.firstIndex { $0.workspaceID == mac.archive })
        app.hosts[id]?.work.workspaces[index].state = .ready
        app.hosts[id]?.work.workspaces[index].archivedMs = 0
        _ = stale.accessibilityPerformPress?()
        try await press("artifacts.workspace")
        try await a35Until("A restored archive cannot be opened") { node("artifacts.empty") != nil }
        let archived = try #require(node("artifacts.archived"))
        app.hosts[id]?.connectionState = .disconnected
        app.render()
        _ = archived.accessibilityPerformPress?()
        await Task.yield()
        #expect(app.artifactSheet == nil && app.host.shownSheet == nil)
        #expect(mac.calls.value == expected)
    }
}
