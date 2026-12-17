import AppKit
import BastionKit
import SwiftUI

@MainActor
struct ProjectRunSetting: Equatable {
    let scope: ProjectPreferenceScope
    private let origin: String
    let check: Bool
    var key: String { (check ? Self.checkPrefix(scope.ref) : "settings.projects.run.") + scope.key }
    // When the live pairing cannot be verified we must still distinguish a configured project.
    static func checkPrefix(_ ref: ProjectSettingsRef) -> String {
        let id = WorkspaceRunRequest.originDigest(ref.hostID + "\0" + ref.projectID)
        return "settings.projects.check." + id.base64EncodedString() + "."
    }
    var identity: String { key + "." + origin }

    init?(_ scope: ProjectPreferenceScope, app: AppModel, check: Bool = false) {
        guard let project = app.hosts[scope.ref.hostID]?.work.projects.first(where: { $0.projectID == scope.ref.projectID }),
              project.kind == .git else { return nil }
        self.scope = scope
        self.check = check
        origin = WorkspaceRunRequest.originDigest(project.originURL).base64EncodedString()
    }

    func saved(in defaults: UserDefaults) -> (command: String, revision: UUID)? {
        guard let entry = defaults.dictionary(forKey: key) as? [String: String], entry["origin"] == origin,
              let text = entry["command"], WorkspaceRunRequest.validCommand(text),
              let id = entry["revision"], let revision = UUID(uuidString: id) else { return nil }
        return (text, revision)
    }

    // Replace the whole entry, including when a project changes its origin.
    func save(_ command: String?, in defaults: UserDefaults) {
        guard let command else { return defaults.removeObject(forKey: key) }
        guard WorkspaceRunRequest.validCommand(command) else { return }
        defaults.set(["origin": origin, "command": command, "revision": UUID().uuidString], forKey: key)
    }
}

struct ProjectRunSection: View {
    @ObservedObject var model: SettingsModel
    let setting: ProjectRunSetting
    let defaults: UserDefaults
    @State private var draft: String?
    @State private var visible = false

    private func save(_ command: String?, replacing revision: UUID?) {
        let ref = setting.scope.ref
        guard visible, model.page == .projects, model.query.isEmpty, !model.confirmingRestore,
              let app = model.app, app.chat.defaults === defaults, app.work.settingsProject == ref,
              let scope = ProjectPreferenceScope(ref, app: app), ProjectRunSetting(scope, app: app, check: setting.check) == setting,
              setting.saved(in: defaults)?.revision == revision else { return }
        setting.save(command, in: defaults)
        draft = command == nil ? "" : nil
    }

    var body: some View {
        let tokens = model.tokens
        let saved = setting.saved(in: defaults)
        let title = setting.check ? "Check" : "Run"
        let row = setting.check ? "project.check" : "project.run"
        let invalid = setting.check && saved == nil && defaults.object(forKey: setting.key) != nil
        let hint = setting.check
            ? "Create PR asks before checking a clean workspace in a shell. A check can change files. Leave secrets out."
            : "Right-click the selected workspace and choose Review run… The new shell gets BASTION_PORT and may save command history. Leave secrets out."
        let text = draft ?? saved?.command ?? ""
        let valid = WorkspaceRunRequest.validCommand(text)
        let changed = saved?.command.utf8.elementsEqual(text.utf8) != true
        VStack(alignment: .leading, spacing: SettingsMetrics.rowPadding) {
            SettingsHeading(title: title, tokens: tokens) {
                Text("Saved on this Mac only.").foregroundStyle(Color(tokens.soft)).text(tokens, SettingsMetrics.noteFont)
            }
            HStack(spacing: SettingsMetrics.rowSpacing) {
                Text(title + " command").foregroundStyle(Color(tokens.text)).text(tokens, SettingsMetrics.labelFont)
                Spacer()
                AccountDraftField(id: row + ".command", text: Binding(get: { text }, set: { draft = $0 }),
                                  placeholder: "Shell command", label: title + " command", tokens: tokens) {}
                AccountButton(id: row + ".save", title: "Save", enabled: valid && changed, tokens: tokens) {
                    save(text, replacing: saved?.revision)
                }
                AccountButton(id: row + ".clear", title: "Clear", enabled: saved != nil || invalid, tokens: tokens) {
                    save(nil, replacing: saved?.revision)
                }
            }
            Text(!text.isEmpty && !valid
                 ? "Enter one line without secrets, leading or trailing spaces, up to \(Limits.deviceCommandMaxBytes) bytes."
                 : invalid ? "The saved Check could not be verified. Clear it or save a new command before creating a PR." : hint)
                .foregroundStyle(Color(tokens.soft)).text(tokens, SettingsMetrics.descriptionFont)
                .fixedSize(horizontal: false, vertical: true)
        }
        .projectDraft(in: model.app?.work, dirty: draft != nil && !text.utf8.elementsEqual((saved?.command ?? "").utf8))
        .onAppear { visible = true }
        .onDisappear { visible = false }
    }
}

@MainActor
final class ProjectRun {
    struct Target: Equatable {
        let scope: ProjectPreferenceScope
        let request: WorkspaceRunRequest
        let revision: UUID
        let projectName: String
        let visit: UUID
        let sidebar: Int
        let terminal: String?
        let chat: ShownChat?

        @MainActor init?(_ app: AppModel, check: Bool = false) {
            guard let owner = (app.host as? DockAppHost)?.controller, check || app.canUseWorkspaceMenu(in: owner),
                  let panel = owner.workShell?.view.list as? WorkPanelView, let selected = app.work.selected,
                  let defaults = app.chat.defaults, let project = selected.project else { return nil }
            let id = selected.hostID
            let space = selected.workspace
            let key = ReviewController.Key(hostID: id, workspaceID: space.workspaceID)
            let ref = ProjectSettingsRef(hostID: id, projectID: space.projectID)
            guard app.work.currentHostID == id, app.review.key == key, app.review.movedReason(key) == nil,
                  let host = app.hosts[id], check || host.features.contains("terminals"),
                  app.pairing.protocolVersion(ofHost: id) == Limits.protocolVersion,
                  let scope = ProjectPreferenceScope(ref, app: app), BastionID.isValid(scope.machine.welcome),
                  app.review.connection(id) === scope.machine.connection,
                  host.work.workspaces.filter({ $0.workspaceID == space.workspaceID }) == [space],
                  !app.hosts.contains(where: { $0.key != id && $0.value.work.workspaces.contains { $0.workspaceID == space.workspaceID } }),
                  let setting = ProjectRunSetting(scope, app: app, check: check), let saved = setting.saved(in: defaults),
                  let request = WorkspaceRunRequest(workspace: space, project: project, organization: scope.organization, command: saved.command),
                  ([project.name, scope.machine.record.name, space.branch] + (check ? [space.name, project.settings.baseBranch] : [])).allSatisfy({ name in
                      !name.isEmpty && !ToolCallText.sensitive(name) && !name.unicodeScalars.contains {
                          $0.properties.isBidiControl || [.control, .lineSeparator, .paragraphSeparator].contains($0.properties.generalCategory)
                      }
                  }) else { return nil }
            self.scope = scope
            self.request = request
            revision = saved.revision
            projectName = project.name
            visit = app.review.artifactVisit
            sidebar = panel.sidebar.workspaceVisit
            terminal = app.selectedTerminalID
            chat = app.chat.shown
        }

        @MainActor func alert() -> NSAlert? {
            let command = request.target
            guard let alert = Self.review(command.command, label: "Run command", action: "Run") else { return nil }
            alert.messageText = "Run this command in a new shell?"
            alert.informativeText = """
                Project   \(projectName)
                Mac   \(scope.machine.record.name)
                Branch   \(command.target.branch)
                BASTION_PORT   \(command.port)

                Review the entire command. Your shell may keep it in its history.
                """
            return alert
        }

        @MainActor static func review(_ content: String, label: String, action: String) -> NSAlert? {
            let alert = NSAlert()
            let scroll = NSTextView.scrollableTextView()
            scroll.frame.size = NSSize(width: SettingsMetrics.descriptionWidth, height: SettingsMetrics.side)
            guard let text = scroll.documentView as? NSTextView else { return nil }
            text.isEditable = false
            text.isRichText = false
            text.isHorizontallyResizable = false
            text.textContainer?.widthTracksTextView = true
            text.font = .monospacedSystemFont(ofSize: SettingsMetrics.labelFont, weight: .regular)
            text.string = content
            text.setAccessibilityLabel(label)
            alert.accessoryView = scroll
            alert.addButton(withTitle: "Cancel").keyEquivalent = "\r"
            alert.addButton(withTitle: action).keyEquivalent = ""
            return alert
        }
    }

    private final class Opening {
        let target: Target
        let generation: Int
        var known: Set<String>
        var reply: BNTerminalInfo?
        var left = false
        var resolving = false

        init(_ target: Target, generation: Int, known: Set<String>) {
            self.target = target
            self.generation = generation
            self.known = known
        }
    }

    var confirm: @MainActor (NSAlert) -> Bool = { $0.runModal() == .alertSecondButtonReturn }
    private var opening: Opening?
    private var background: [String: ObjectIdentifier] = [:]
    private let uncertain = "Run could not be confirmed. Check Terminals before trying again."

    func item(in app: AppModel) -> NSMenuItem? {
        guard let target = Target(app) else { return nil }
        if let action = opening {
            guard action.target == target, action.reply != nil, !action.resolving else { return nil }
            return DockMenuAction.item("Stop waiting for Run terminal") { [weak app] in
                guard let app, self.opening === action, Target(app) == target else { return }
                self.finish(action, in: app)
            }
        }
        let link = target.scope.machine.connection
        let ready = Task { await link.chatActionGeneration }
        var used = false
        return DockMenuAction.item("Review run…") { [weak app] in
            guard let app, !used else { return }
            used = true
            Task {
                guard let generation = await ready.value, await link.chatActionGeneration == generation else {
                    return app.notice(self.uncertain)
                }
                guard self.opening == nil, Target(app) == target else {
                    return app.notice("The workspace or command changed. Review Run again.")
                }
                guard let alert = target.alert() else { return app.notice("Could not display the Run command.") }
                let action = Opening(target, generation: generation, known: Set(app.hosts.values.flatMap(\.state.terminals).map(\.id)))
                self.opening = action
                guard self.confirm(alert) else {
                    self.opening = nil
                    return
                }
                guard !action.left, Target(app) == target else {
                    self.opening = nil
                    return app.notice("The workspace or command changed. Review Run again.")
                }
                do {
                    action.reply = try await link.runWorkspaceCommand(target.request, generation: generation, expectedHostID: target.scope.machine.welcome)
                    self.refresh(in: app)
                } catch {
                    self.finish(action, in: app)
                }
            }
        }
    }

    func removed(_ id: String, on connection: Connection) {
        if background[id] == ObjectIdentifier(connection) { background[id] = nil }
        if let opening, opening.target.scope.machine.connection === connection { opening.known.insert(id) }
    }

    // The host can list a terminal before acknowledging the command. Do not let
    // the normal first-tab choice preempt either the receipt or the user's visit.
    func awaiting(_ tab: TerminalTab, on host: AppModel.Host?) -> Bool {
        guard let host else { return false }
        if background[tab.id] == ObjectIdentifier(host.connection) { return true }
        guard let opening, opening.target.scope.machine.connection === host.connection, !opening.known.contains(tab.id),
              let row = host.state.terminals.first(where: { $0.id == tab.id }) else { return false }
        return row.name == "Run" && row.workspaceID == opening.target.request.target.target.workspaceID
    }

    func refresh(in app: AppModel) {
        if !background.isEmpty {
            background = background.filter { id, connection in
                app.selectedTerminalID != id && app.hosts.values.contains { ObjectIdentifier($0.connection) == connection }
            }
        }
        guard let action = opening else { return }
        if Target(app) != action.target { action.left = true }
        guard let reply = action.reply, !action.resolving else { return }
        guard !action.left, !action.known.contains(reply.terminalID) else { return finish(action, in: app) }
        guard app.hosts.values.contains(where: { $0.state.terminals.contains { $0.id == reply.terminalID } }) else { return }
        action.resolving = true
        Task {
            let ready = await action.target.scope.machine.connection.chatActionGeneration
            guard opening === action else { return }
            let rows = app.hosts.values.flatMap(\.state.terminals).filter { $0.id == reply.terminalID }
            guard ready == action.generation, !action.left, Target(app) == action.target, !action.known.contains(reply.terminalID),
                  rows.count == 1, let row = rows.first, app.hosts[action.target.scope.ref.hostID]?.state.terminals.contains(row) == true,
                  row.workspaceID == reply.workspaceID, row.name == reply.name, row.createdMs == reply.createdMs,
                  row.epoch == reply.epoch, row.restarts == 0, row.folder.isEmpty, row.state == .running
            else { return finish(action, in: app) }
            opening = nil
            app.work.showTerminal(reply.terminalID)
        }
    }

    private func finish(_ action: Opening, in app: AppModel) {
        let connection = ObjectIdentifier(action.target.scope.machine.connection)
        if let reply = action.reply, !action.known.contains(reply.terminalID) {
            background[reply.terminalID] = connection
        } else if let host = app.hosts[action.target.scope.ref.hostID], ObjectIdentifier(host.connection) == connection {
            for row in host.state.terminals where row.name == "Run" && !action.known.contains(row.id)
                && row.workspaceID == action.target.request.target.target.workspaceID {
                background[row.id] = connection
            }
        }
        opening = nil
        app.notice(uncertain)
    }
}
