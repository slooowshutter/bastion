import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

private struct A3942Mac: Sendable {
    let source = BastionID.make()
    let other = BastionID.make()
    let chat = BastionID.make()
    let path = ".context/artifacts/Project map.html"
    let page = Data("<html><body><h1>Project map</h1></body></html>".utf8)
    let lists = Shared<[String]>([])
    let reads = Shared<[BNReadWorkspaceArtifact]>([])
    let unwanted = Shared(0)
    let refused = Shared(false)
    let revoked = Shared(false)

    var snapshot: BNHostSnapshot {
        .with { state in
            let organization = BastionID.make()
            state.organizations = [.with { $0.organizationID = organization; $0.name = "Studio" }]
            for id in [source, other] {
                let project = BastionID.make()
                state.projects.append(.with {
                    $0.projectID = project; $0.organizationID = organization
                    $0.name = "Maps"; $0.kind = .folder; $0.createdMs = 10
                })
                state.workspaces.append(.with {
                    $0.projectID = project; $0.workspaceID = id
                    $0.name = "Review"; $0.createdMs = 20; $0.state = .ready
                })
            }
            state.chats = [.with {
                $0.workspaceID = source; $0.chatID = chat; $0.title = "Station map"
                $0.createdMs = 30; $0.agent = "claude"; $0.state = .idle
            }]
        }
    }

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        switch command.body {
        case .listFiles(let request):
            lists.change { $0.append(request.workspaceID) }
            return .files(.with { list in
                list.cut = !revoked.value
                if !revoked.value {
                    list.entries = [.with {
                        $0.path = path; $0.kind = .file; $0.git = .ignored; $0.bytes = UInt64(page.count)
                    }]
                }
            })
        case .readWorkspaceArtifact(let request):
            reads.change { $0.append(request) }
            if refused.value { return a35Error(.failedPrecondition, "Internal host detail") }
            return .file(.with {
                $0.path = request.path; $0.bytes = UInt64(page.count); $0.text = true
                $0.data = page; $0.revision = KeyProofs.fingerprint(page)
            })
        case .readFile, .writeFile, .sendPrompt, .createChat, .openTerminal:
            unwanted.change { $0 += 1 }
            return nil
        default: return nil
        }
    }
}

@MainActor private struct A3942Scene {
    let app: AppModel
    let owner: DockWindowController
    let mac: A3942Mac
    var bar: PaletteController { owner.palette }

    func node(_ id: String) -> AnyObject? {
        guard let overlay = app.host.shownSheet as? SheetOverlay else { return nil }
        overlay.layoutSubtreeIfNeeded()
        var pending: [AnyObject] = [overlay.content]
        var seen = Set<ObjectIdentifier>()
        while let node = pending.popLast() {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            if node.accessibilityIdentifier?() == id { return node }
            pending += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }

    func press(_ id: String) throws {
        try #require(node(id)?.accessibilityPerformPress?() == true)
    }

    func command() throws -> PaletteItem {
        bar.open(">Workspace: Artifacts", animated: false)
        let item = try #require(bar.items.first)
        try #require(item.key == "workspace.artifacts" && item.label == "Workspace: Artifacts")
        return item
    }

    func open() async throws -> SheetOverlay {
        let lists = mac.lists.value
        let reads = mac.reads.value
        _ = try command()
        #expect(mac.lists.value == lists && mac.reads.value == reads)
        let card = try #require(bar.card)
        #expect(!card.scroll.visibleRect.isEmpty && !PageCover.isCovered(card.scroll))
        #expect((owner.window?.firstResponder as? NSTextView)?.delegate === card.field)
        bar.runSelected()
        let overlay = try #require(app.host.shownSheet as? SheetOverlay)
        #expect(!bar.isOpen && app.anySheetOpen() && owner.root.hasSheet)
        try await a35Until("the explicit list of workspace artifacts") { node("artifacts.page.0") != nil }
        #expect(node("artifacts.close") != nil && node("artifacts.incomplete") != nil)
        #expect(mac.lists.value == lists + [mac.source] && mac.reads.value == reads)
        return overlay
    }
}

@MainActor private func a3942Scene(_ test: @MainActor (A3942Scene) async throws -> Void) async throws {
    let appKit: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = appKit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = appKit.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = appKit.perform(set, with: NSNumber(value: before), with: key) }

    let mac = A3942Mac()
    try await withFixApp(snapshot: mac.snapshot, answer: { mac.answer($0) }) { app, host in
        let owner = host.controller
        owner.feed.attach(app)
        try await a35Until("both synthetic workspaces") { app.hosts["rec-box"]?.work.workspaces.count == 2 }
        app.work.show(workspaceID: mac.source, onHost: "rec-box")
        owner.home.leave()
        app.showChat(mac.chat, inWorkspace: mac.source)
        host.rootView.layoutSubtreeIfNeeded()
        try await a35Until("the selected chat") { app.chat.slots[mac.chat] != nil }
        try await test(A3942Scene(app: app, owner: owner, mac: mac))
        #expect(mac.unwanted.value == 0)
    }
}

@MainActor @Test func a3942_anExplicitSelectionReadsOneVerifiedPageWithoutChangingTheDraftOrTabs() async throws {
    try await a3942Scene { scene in
        let app = scene.app, mac = scene.mac
        app.chat.send(ComposerAction.draftChanged("Keep this draft"))
        let tabs = scene.owner.dock.model
        let overlay = try await scene.open()
        Attachment.record(try Snapshotter.png(of: overlay, size: overlay.bounds.size, scale: 1), named: "a3942-artifacts.png")
        try scene.press("artifacts.page.0")
        try await a35Until("the verified static page") { scene.node("artifacts.source") != nil }
        let request = try #require(mac.reads.value.first)
        #expect(request.workspaceID == mac.source && request.workspaceCreatedMs == 20 && request.path == mac.path)
        try scene.press("artifacts.source")
        try await a35Until("the plain source") { scene.node("artifacts.html") != nil }
        try scene.press("artifacts.back")
        try await a35Until("return to the same list") { scene.node("artifacts.page.0") != nil }
        try scene.press("artifacts.close")
        #expect(app.artifactSheet == nil && !app.anySheetOpen() && app.host.shownSheet == nil)
        #expect(scene.owner.dock.model == tabs && app.review.fileInFront == nil)
        #expect(app.chat.shown?.chatID == mac.chat && app.chat.draft(of: mac.chat) == "Keep this draft")
        #expect(mac.reads.value.count == 1)
    }
}

@MainActor @Test func a3942_staleCommandCannotCrossVisitsLoseFocusOrReplaceASheet() async throws {
    try await a3942Scene { scene in
        let app = scene.app, mac = scene.mac
        let lists = mac.lists.value
        let stale = try scene.command()
        scene.owner.window?.makeFirstResponder(nil)
        stale.run()
        #expect(app.artifactSheet == nil)
        let old = try scene.command()
        app.work.show(workspaceID: mac.other, onHost: "rec-box")
        app.work.show(workspaceID: mac.source, onHost: "rec-box")
        old.run()
        #expect(app.artifactSheet == nil)
        let covered = try scene.command()
        let blocker = SheetOverlay(content: NSView(), size: scene.owner.root.bounds.size)
        app.host.setSheet(blocker)
        covered.run()
        #expect(app.host.shownSheet === blocker && app.artifactSheet == nil)
        #expect(mac.lists.value == lists && mac.reads.value.isEmpty)
        app.host.setSheet(nil)
        scene.bar.close()
    }
}

@MainActor @Test func a3942_unsupportedAmbiguousAndReplacedHostsCannotKeepAViewer() async throws {
    try await a3942Scene { scene in
        let app = scene.app, mac = scene.mac, id = "rec-box"
        let host = try #require(app.hosts[id])
        app.pairing.receive(.welcome(.with { $0.protocol = Limits.protocolVersionMin }), fromHost: id)
        scene.bar.open(">Workspace: Artifacts", animated: false)
        #expect(!scene.bar.items.contains { $0.key == "workspace.artifacts" })
        app.pairing.receive(.welcome(.with { $0.protocol = Limits.protocolVersion }), fromHost: id)
        scene.bar.close()
        _ = try await scene.open()
        app.hosts["copy"] = host
        app.artifactSheet?.checkPresentation()
        #expect(app.artifactSheet == nil && app.host.shownSheet == nil)
        app.hosts["copy"] = nil
        _ = try await scene.open()
        let replacement = try await a923Connect(A923Host())
        app.hosts[id]?.connection = replacement
        app.artifactSheet?.checkPresentation()
        #expect(app.artifactSheet == nil && app.host.shownSheet == nil)
        app.hosts[id] = host
        await replacement.stop()
        _ = try await scene.open()
        app.hosts[id]?.connectionState = .disconnected
        app.render()
        #expect(app.artifactSheet == nil && app.host.shownSheet == nil && mac.reads.value.isEmpty)
        app.hosts[id] = host
    }
}

@MainActor @Test func a3942_failedReadHasNoFallbackAndRevokedListDropsTheOldPage() async throws {
    try await a3942Scene { scene in
        let mac = scene.mac
        mac.refused.value = true
        let overlay = try await scene.open()
        try scene.press("artifacts.page.0")
        try await a35Until("an explicit retry after refusal") { scene.node("artifacts.retry") != nil && scene.node("artifacts.page.0") == nil }
        #expect(scene.node("artifacts.source") == nil && mac.reads.value.count == 1)
        try scene.press("artifacts.back")
        try await a35Until("back to the incomplete list") { scene.node("artifacts.page.0") != nil }
        mac.revoked.value = true
        try scene.press("artifacts.retry")
        try await a35Until("the refreshed empty list") { scene.node("artifacts.empty") != nil }
        #expect(scene.node("artifacts.page.0") == nil && mac.reads.value.count == 1)
        overlay.cancelOperation(nil)
        #expect(!scene.app.anySheetOpen() && scene.app.host.shownSheet == nil)
    }
}
