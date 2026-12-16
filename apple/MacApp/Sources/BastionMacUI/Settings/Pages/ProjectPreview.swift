import BastionKit
import SwiftUI

extension ProjectPreferenceScope {
    private var previewKey: String { "settings.projects.preview." + key }

    func previewPath(in defaults: UserDefaults) -> String? {
        guard let value = defaults.object(forKey: previewKey) else { return "/" }
        guard let path = value as? String, ProjectPreview.valid(path) else { return nil }
        return path
    }

    func savePreview(_ path: String, in defaults: UserDefaults) {
        if path.isEmpty || path == "/" {
            defaults.removeObject(forKey: previewKey)
        } else if ProjectPreview.valid(path) {
            defaults.set(path, forKey: previewKey)
        }
    }
}

@MainActor
struct ProjectPreview: Equatable {
    let scope: ProjectPreferenceScope
    let path: String
    let key: ReviewController.Key
    let port: UInt16
    private let workspace: BNWorkspace
    private let listener: BNListeningPort
    private let visit: UUID

    static func valid(_ path: String) -> Bool {
        guard path.hasPrefix("/"), !path.contains("//"), !ToolCallText.sensitive(path),
              path.unicodeScalars.allSatisfy({
                  !$0.properties.isBidiControl && !$0.properties.isDefaultIgnorableCodePoint
                      && (CharacterSet.alphanumerics.contains($0) || "/_.-~ ".unicodeScalars.contains($0))
              }) else { return false }
        return path.split(separator: "/").allSatisfy {
            $0 != "." && $0 != ".." && !$0.hasPrefix(" ") && !$0.hasSuffix(" ") && !ToolCallText.sensitive(String($0))
        }
    }

    func address(_ localPort: UInt16) -> URL? {
        guard localPort > 0, let url = NeedsYouWorkSource.address(port: localPort, path: path),
              url.scheme == "http", url.host == "localhost", url.port == Int(localPort),
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.path(percentEncoded: false).utf8.elementsEqual(path.utf8) else { return nil }
        return url
    }

    init?(_ scope: ProjectPreferenceScope, app: AppModel) {
        let ref = scope.ref
        guard app.work.settingsProject == ref, let defaults = app.chat.defaults,
              let path = scope.previewPath(in: defaults),
              let selection = app.work.selected, selection.hostID == ref.hostID,
              selection.workspace.projectID == ref.projectID, selection.project?.projectID == ref.projectID,
              let host = app.hosts[ref.hostID], app.review.connection(ref.hostID) === scope.machine.connection
        else { return nil }
        let space = selection.workspace
        let id = space.workspaceID
        let key = ReviewController.Key(hostID: ref.hostID, workspaceID: id)
        guard app.review.key == key, app.review.movedReason(key) == nil, BastionID.isValid(id),
              space.createdMs > 0, space.state == .ready, space.archivedMs == 0,
              space.moveID.isEmpty, space.movedToHostID.isEmpty, space.movedMs == 0,
              host.work.workspaces.count(where: { $0.workspaceID == id }) == 1,
              !app.hosts.contains(where: { $0.key != ref.hostID && $0.value.work.workspaces.contains { $0.workspaceID == id } }),
              let port = UInt16(exactly: space.portBase), port > 0,
              let ports = host.ports.byWorkspace[id], let listener = ports.first(where: { $0.port == space.portBase }),
              !host.ports.byWorkspace.contains(where: { $0.key != id && $0.value.contains { $0.port == space.portBase } }),
              // Reconnects and rejected snapshots retire the tree evidence but can leave an old port list.
              host.ports.treeLabel(workspaceID: id, listener: listener) != nil else { return nil }
        self.scope = scope
        self.path = path
        self.key = key
        self.port = port
        workspace = space
        self.listener = listener
        visit = app.review.artifactVisit
    }

    func open(in app: AppModel, whileVisible: @MainActor () -> Bool) async {
        await app.review.openPort(port, of: key, preview: self) {
            guard !Task.isCancelled, whileVisible(), let owner = ProjectPreferenceScope(scope.ref, app: app),
                  owner == scope, let live = ProjectPreview(owner, app: app), live == self else { return false }
            return live.path.utf8.elementsEqual(path.utf8) && live.workspace.branch.utf8.elementsEqual(workspace.branch.utf8)
        }
    }
}

struct ProjectPreviewSection: View {
    @ObservedObject var model: SettingsModel
    let scope: ProjectPreferenceScope
    let defaults: UserDefaults
    @State private var draft: String?
    @State private var visible = false
    @State private var opening = false

    private var current: AppModel? {
        guard visible, model.page == .projects, model.query.isEmpty, !model.confirmingRestore,
              let app = model.app, app.chat.defaults === defaults, app.work.settingsProject == scope.ref,
              ProjectPreferenceScope(scope.ref, app: app) == scope else { return nil }
        return app
    }

    var body: some View {
        let tokens = model.tokens
        let stored = scope.previewPath(in: defaults)
        let text = draft ?? stored ?? ""
        let value = text.isEmpty ? "/" : text
        let valid = ProjectPreview.valid(value)
        let saved = stored?.utf8.elementsEqual(value.utf8) == true
        let preview = model.app.flatMap { ProjectPreview(scope, app: $0) }
        VStack(alignment: .leading, spacing: SettingsMetrics.rowPadding) {
            SettingsHeading(title: "Preview", tokens: tokens) {
                Text("Saved on this Mac only.").foregroundStyle(Color(tokens.soft)).text(tokens, SettingsMetrics.noteFont)
            }
            HStack(spacing: SettingsMetrics.rowSpacing) {
                Text("Preview path").foregroundStyle(Color(tokens.text)).text(tokens, SettingsMetrics.labelFont)
                Spacer()
                AgentsTextField(text: Binding(get: { draft ?? stored ?? "" }, set: { draft = $0 }),
                                label: "Preview path", placeholder: "/", mono: true, tokens: tokens)
                    .accessibilityIdentifier("project.preview.path")
                Button("Save") {
                    guard current != nil, valid, scope.previewPath(in: defaults) == stored else { return }
                    scope.savePreview(value, in: defaults)
                    draft = nil
                }
                .disabled(!valid || saved || opening)
                .accessibilityIdentifier("project.preview.save")
            }
            if let preview, saved {
                HStack {
                    Text("Workspace port \(String(preview.port)) on \(scope.machine.record.name)")
                        .foregroundStyle(Color(tokens.soft)).text(tokens, SettingsMetrics.descriptionFont)
                    Spacer()
                    Button("Open preview") {
                        guard let app = current, !opening else { return }
                        opening = true
                        Task { @MainActor in
                            defer { opening = false }
                            await preview.open(in: app) {
                                current === app && (draft ?? preview.path).utf8.elementsEqual(preview.path.utf8)
                            }
                        }
                    }
                    .disabled(opening)
                    .accessibilityIdentifier("project.preview.open")
                }
            } else {
                Text(!valid ? "Use a path like /fights without private information, query or fragment."
                    : !saved ? "Save the path before previewing. Clear it to restore /."
                    : "Select a workspace with a server listening on its assigned port.")
                    .foregroundStyle(Color(tokens.soft)).text(tokens, SettingsMetrics.descriptionFont)
            }
        }
        .projectDraft(in: model.app?.work, dirty: draft != nil && !value.utf8.elementsEqual((stored ?? "/").utf8))
        .onAppear { visible = true }
        .onDisappear { visible = false }
    }
}
