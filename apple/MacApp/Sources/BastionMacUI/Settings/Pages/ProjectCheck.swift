import AppKit
import BastionKit

/// A Check authorizes one prompt on the same branch visit. Nothing is cached for another click.
@MainActor
final class ProjectCheck {
    typealias Preflight = @MainActor () async -> Void
    var confirm: @MainActor (NSAlert) -> Bool = { $0.runModal() == .alertSecondButtonReturn }

    private struct Review: Equatable {
        let target: ProjectRun.Target
        let branch: BranchHistory.Request
        let revision: UUID
        let window: ObjectIdentifier
        let visible: Bool
        let chatID: String
        let chatCreated: UInt64
        let chatAgent: String
        let chatChoice: UUID?

        @MainActor init?(_ app: AppModel, _ selection: WorkSelection) {
            guard let dock = (app.host as? DockAppHost)?.controller, let window = dock.window,
                  window.windowController === dock, window.contentView === dock.root, !window.isMiniaturized,
                  dock.review === app.review, dock.work === app.work, dock.chat === app.chat,
                  !dock.home.isOn, !dock.chief.isOn, !dock.palette.isOpen,
                  !dock.root.hasSheet, window.attachedSheet == nil, !app.anySheetOpen(), TourPresenter.current == nil,
                  let revision = app.review.checkRevision(selection), let project = selection.project,
                  let branch = BranchHistory.Request(workspace: selection.workspace, project: project),
                  let target = ProjectRun.Target(app, check: true), target.scope.machine.record.deviceID != "cli",
                  let chat = target.chat, chat.hostID == selection.hostID, chat.workspaceID == selection.workspace.workspaceID,
                  BastionID.isValid(chat.chatID), app.chat.selection() == selection, app.chat.isReady(chat.hostID),
                  let matches = app.hosts[chat.hostID]?.work.chats.filter({ $0.chatID == chat.chatID }),
                  matches.count == 1, let record = matches.first, record.workspaceID == chat.workspaceID,
                  record.parentChatID.isEmpty, record.createdMs > 0,
                  app.hosts.values.count(where: { $0.welcomeHostID == target.scope.machine.welcome }) == 1
            else { return nil }
            self.target = target
            self.branch = branch
            self.revision = revision
            self.window = ObjectIdentifier(window)
            visible = window.isVisible
            chatID = chat.chatID
            chatCreated = record.createdMs
            chatAgent = record.agent
            chatChoice = app.chat.chatChoices[chat.workspaceID]
        }
    }

    /// Capture the saved command on the click, before scheduling asynchronous work.
    func prepare(in app: AppModel, selection: WorkSelection, prompt: String) -> Preflight? {
        let ref = ProjectSettingsRef(hostID: selection.hostID, projectID: selection.workspace.projectID)
        let refusal: Preflight = { [weak app] in
            app?.review.notice("Check could not be verified. Review the selected workspace and Check in Settings.")
        }
        guard let defaults = app.chat.defaults else { return refusal }
        guard let scope = ProjectPreferenceScope(ref, app: app), let setting = ProjectRunSetting(scope, app: app, check: true) else {
            let prefix = ProjectRunSetting.checkPrefix(ref)
            return defaults.dictionaryRepresentation().keys.contains(where: { $0.hasPrefix(prefix) }) ? refusal : nil
        }
        guard defaults.object(forKey: setting.key) != nil else { return nil }
        guard setting.saved(in: defaults) != nil else { return refusal }
        guard app.chat.shown != nil else {
            return { [weak app] in
                guard let app, app.work.selected == selection, app.chat.shown == nil else { return }
                let alert = NSAlert()
                alert.messageText = "Select a chat before running Check."
                alert.informativeText = "Open or create a chat in this workspace, then choose Create PR again."
                alert.addButton(withTitle: "OK")
                _ = self.confirm(alert)
            }
        }
        guard let review = Review(app, selection), review.target.scope == scope else { return refusal }
        return { [weak app] in
            guard let app else { return }
            await self.run(review, in: app, selection: selection, prompt: prompt)
        }
    }

    private func run(_ review: Review, in app: AppModel, selection: WorkSelection, prompt: String) async {
        let machine = review.target.scope.machine
        let link = machine.connection
        let request = review.target.request
        let changed = "The workspace or Check changed. Inspect the workspace before trying again."
        let uncertain = "Check completion could not be confirmed. Inspect the workspace before trying again."
        func refuse(_ message: String) { app.review.notice(message) }
        @MainActor func current() -> Bool { !Task.isCancelled && Review(app, selection) == review }
        guard let generation = await link.chatActionGeneration, current() else { return refuse(changed) }
        do {
            let history = try await link.branchHistory(review.branch, generation: generation, expectedHostID: machine.welcome)
            guard current(), history.remoteBase, !history.commits.isEmpty, history.head != history.base else { return refuse(changed) }
            let details = """
                Project   \(review.target.projectName)
                Mac   \(machine.record.name)
                Workspace   \(selection.workspace.name)
                Branch   \(selection.workspace.branch)
                Commit   \(history.head)
                """
            guard let check = ProjectRun.Target.review(request.target.command, label: "Check command", action: "Run Check")
            else { return refuse("Could not show the Check command.") }
            check.messageText = "Run Check before creating a PR?"
            check.informativeText = """
                \(details)

                This requires a clean workspace. The shell can change files and has \(Int(Limits.toolTimeout)) seconds to finish.
                """
            guard confirm(check) else { return }
            guard current() else { return refuse(changed) }
            try await link.checkWorkspaceCommand(request, against: history, generation: generation, expectedHostID: machine.welcome)
            guard current() else { return refuse(changed) }
            guard let send = ProjectRun.Target.review(prompt, label: "Create PR prompt", action: "Send prompt")
            else { return refuse("Could not show the Create PR prompt.") }
            send.messageText = "Check passed. Ask the agent to open a PR?"
            send.informativeText = """
                \(details)

                Only this local commit passed. The agent may make later changes that Check has not verified.
                """
            guard confirm(send) else { return }
            guard current() else { return refuse(changed) }
            let latest = try await link.branchHistory(review.branch, generation: generation, expectedHostID: machine.welcome)
            guard latest.head == history.head, latest.base == history.base, latest.remoteBase,
                  await link.chatActionGeneration == generation, current() else { return refuse(changed) }
        } catch let error as CommandError {
            // Both typed connection methods map host text to fixed user messages.
            return refuse(error.message)
        } catch {
            return refuse(uncertain)
        }
        let message = BNSendPrompt.with {
            $0.promptID = BastionID.make()
            $0.chatID = review.chatID
            $0.blocks = [.with { $0.text = prompt }]
        }
        // Recheck at the front of this Mac's chat queue. A reviewed prompt cannot cross a reconnect.
        let call = app.chat.enqueue(on: link, ofHost: selection.hostID, checking: { current() }) { connection in
            guard connection.chatActionGeneration == generation else { throw ChatController.Unsent() }
            return try await connection.sendReviewPrompt(message, generation: generation)
        }
        let unknown = "Could not confirm the Create PR prompt. Check the chat before trying again."
        do {
            let status = try await call.value
            guard status.state == .accepted || status.state == .delivered else { return refuse(unknown) }
        } catch is ChatController.Unsent {
            refuse(changed)
        } catch {
            refuse(unknown)
        }
    }
}
