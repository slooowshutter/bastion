import AppKit
import BastionKit
import SwiftUI

/// A sheet belongs to the exact workspace visit that supplied its command.
@MainActor
final class WorkspaceArtifactsSheet {
    struct Target: Equatable {
        let machine: LiveMachineTarget
        let owner: ReviewFileHistory.Owner
        let workspace: BNWorkspace
        let visit: UUID
        let window: ObjectIdentifier

        @MainActor init?(_ app: AppModel) {
            guard let dock = app.host as? DockAppHost, let window = dock.window,
                  dock.controller.review === app.review, dock.controller.work === app.work,
                  dock.controller.chat === app.chat, app.review.feedApp === app, app.review.sample == nil,
                  window.windowController === dock.controller, window.contentView === dock.controller.root,
                  !window.isMiniaturized, !dock.controller.home.isOn, !dock.controller.chief.isOn,
                  dock.controller.dock.renaming == nil, dock.controller.dock.draggedPanel == nil,
                  window.attachedSheet == nil, NSApp.modalWindow == nil, !app.anySheetOpen(except: .artifacts),
                  let key = app.review.key, let selected = app.work.selected, app.review.selection() == selected,
                  app.review.movedReason(key) == nil, selected.workspace.movedMs == 0,
                  selected.workspace.moveID.isEmpty, selected.workspace.movedToHostID.isEmpty,
                  let owner = ReviewFileHistory.Owner(key, review: app.review), owner.matches(selected),
                  BastionID.isValid(key.workspaceID), owner.workspaceCreated > 0, owner.projectCreated > 0,
                  !owner.project.isEmpty, app.pairing.protocolVersion(ofHost: key.hostID) == Limits.protocolVersion,
                  let machine = LiveMachineTarget.resolve(key.hostID, in: app), !machine.welcome.isEmpty,
                  !machine.welcome.contains(where: \.isWhitespace),
                  app.hosts.values.count(where: { $0.welcomeHostID == machine.welcome }) == 1
            else { return nil }
            self.owner = owner
            self.machine = machine
            self.window = ObjectIdentifier(window)
            workspace = selected.workspace
            visit = app.review.artifactVisit
        }
    }

    struct ChatSource {
        let path: String
        let current: @MainActor () -> Bool
    }

    private let chat: ChatSource?
    private let id = UUID()
    private let target: Target
    private let generation: Task<Int?, Never>
    private weak var app: AppModel?
    private weak var previous: NSView?
    private weak var overlay: SheetOverlay?
    private let cover = PageCover()
    private var listing = UUID()
    private var allowed = Set<Data>()

    private init(_ target: Target, app: AppModel, chat: ChatSource?) {
        self.chat = chat
        self.app = app
        self.target = target
        generation = Task { await target.machine.connection.chatActionGeneration }
        previous = app.host.window?.firstResponder as? NSView
    }

    static func present(_ target: Target, in app: AppModel, chat: ChatSource? = nil) {
        guard let dock = app.host as? DockAppHost, let window = dock.window,
              !dock.controller.palette.isOpen, !dock.controller.root.hasSheet,
              !app.anySheetOpen(), app.host.shownSheet == nil, Target(app) == target,
              chat?.current() != false else { return }
        let sheet = WorkspaceArtifactsSheet(target, app: app, chat: chat)
        // The shared viewer asks whether it is current from its first body.
        // Give it a mounted overlay with a verified owner before that first call.
        let content = NSHostingView<Viewer?>(rootView: nil)
        content.sizingOptions = []
        let overlay = SheetOverlay(content: content, size: dock.controller.root.bounds.size)
        overlay.setAccessibilityLabel("Workspace artifacts")
        overlay.onCancel = { [weak sheet] in sheet?.dismiss(restoreFocus: true) }
        sheet.overlay = overlay
        app.artifactSheet = sheet
        app.host.setSheet(overlay)
        window.makeFirstResponder(overlay)
        sheet.cover.restart = { [weak sheet] in sheet?.checkPresentation() }
        sheet.cover.watch(overlay)
        content.rootView = Viewer(sheet: sheet, style: dock.controller.palette.style)
    }

    private var current: Bool {
        guard let app, app.artifactSheet === self, let overlay, app.host.shownSheet === overlay,
              let window = app.host.window, overlay.window === window, !overlay.isHiddenOrHasHiddenAncestor,
              !overlay.visibleRect.isEmpty, Target(app) == target, !cover.covered, chat?.current() != false
        else { return false }
        return true
    }

    func checkPresentation() {
        if !current { dismiss() }
    }

    func dismiss(restoreFocus: Bool = false) {
        guard let app, app.artifactSheet === self else { return }
        let restore = restoreFocus && current
        app.artifactSheet = nil
        allowed.removeAll()
        generation.cancel()
        cover.stop()
        guard let overlay, app.host.shownSheet === overlay else { return }
        app.host.setSheet(nil)
        if restore, let window = app.host.window, let previous, previous.window === window,
           !previous.isHiddenOrHasHiddenAncestor, !previous.visibleRect.isEmpty {
            window.makeFirstResponder(previous)
        }
    }

    private func ready() async throws -> Int {
        guard current, let value = await generation.value, !Task.isCancelled,
              await target.machine.connection.chatActionGeneration == value, current,
              let overlay, !PageCover.isCovered(overlay) else { throw CancellationError() }
        return value
    }

    private func list() async throws -> WorkspaceArtifact.Listing {
        let request = UUID()
        listing = request
        allowed.removeAll()
        let generation = try await ready()
        guard listing == request else { throw CancellationError() }
        let pages = try await target.machine.connection.workspaceArtifacts(
            target.workspace, generation: generation, expectedHostID: target.machine.welcome)
        guard try await ready() == generation, listing == request else { throw CancellationError() }
        allowed = Set(pages.paths.map { Data($0.utf8) })
        return pages
    }

    private func read(_ path: String) async throws -> WorkspaceArtifact {
        let request = listing
        let generation = try await ready()
        guard listing == request, allowed.contains(Data(path.utf8)) else { throw CancellationError() }
        let page = try await target.machine.connection.workspaceArtifact(
            target.workspace, path: path, generation: generation, expectedHostID: target.machine.welcome)
        guard try await ready() == generation, listing == request else { throw CancellationError() }
        return page
    }

    private func resolve(_ id: String) -> BNWorkspace? {
        guard current, let work = app?.hosts[target.machine.record.id]?.work else { return nil }
        return Self.resolve(id, in: work)
    }

    static func resolve(_ id: String, in work: WorkState) -> BNWorkspace? {
        guard BastionID.isValid(id), id != work.chief.home?.workspaceID else { return nil }
        let matches = work.workspaces.filter { $0.workspaceID == id }
        guard matches.count == 1, let space = matches.first, space.createdMs > 0,
              BastionID.isValid(space.projectID) else { return nil }
        let projects = work.projects.filter { $0.projectID == space.projectID }
        guard projects.count == 1, let project = projects.first, project.createdMs > 0,
              !project.chief else { return nil }
        return space
    }

    private var library: SavedArtifactAccess {
        SavedArtifactAccess(
            workspace: target.workspace, connection: target.machine.connection, host: target.machine.welcome,
            archives: { [weak self] in
                guard let self, self.current, let work = self.app?.hosts[self.target.machine.record.id]?.work else { return [] }
                return ArchivedArtifactWorkspace.eligible(in: work)
            },
            resolve: { [weak self] in self?.resolve($0) },
            ready: { [weak self] in
                guard let self else { throw ConnectionError.stopped }
                return try await self.ready()
            }
        )
    }

    private struct Viewer: View {
        let sheet: WorkspaceArtifactsSheet
        let style: StyleModel
        @State private var window: RGB?

        var body: some View {
            WorkspaceArtifactsView(
                workspaceName: PairSheetModel.shown(sheet.target.workspace.name),
                window: window ?? style.tokens.window,
                saved: sheet.library,
                list: { try await sheet.list() },
                read: { try await sheet.read($0) },
                current: { sheet.current },
                close: { sheet.dismiss(restoreFocus: true) }
            )
            .openFromChat(sheet.chat?.path)
            .id(sheet.id)
            .onReceive(NotificationCenter.default.publisher(for: StyleModel.didChange, object: style)) { _ in
                window = style.tokens.window
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.willBeginSheetNotification, object: sheet.app?.host.window)) { _ in
                sheet.dismiss()
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification, object: sheet.app?.host.window)) { _ in
                sheet.dismiss()
            }
            .onDisappear { sheet.dismiss() }
        }
    }
}
