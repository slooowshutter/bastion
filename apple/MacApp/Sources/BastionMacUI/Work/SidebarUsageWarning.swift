import AppKit
import BastionKit

extension WorkPanelView {
    /// Both layouts share the same line below the host picker. A hidden line keeps no old text.
    func refreshUsageWarning() {
        let note = currentUsageNote()
        guard usageNote.stringValue != (note ?? "") || usageNote.isHidden != (note == nil) else { return }
        usageNote.stringValue = note ?? ""
        usageNote.setAccessibilityLabel(note)
        usageNote.toolTip = note
        usageNote.isHidden = note == nil
        needsLayout = true
    }

    private func currentUsageNote() -> String? {
        guard let dock = window?.windowController as? DockWindowController, dock.workShell?.view.list === self,
              let board = dock.dashboard, board.belongs(to: dock), !board.model.isFixture,
              let app = board.model.registeredApp(), dock.work === app.work, app.work.isListOpen,
              app.usage.summarySource?.limitsComplete == true,
              let warning = UsageWarning.of(app), let threshold = Int(warning.value),
              let id = sidebar.hostID, id == app.work.currentHostID, app.work.isConnected(id),
              let machine = LiveMachineTarget.resolve(id, in: app), sidebar.workspaceConnection == ObjectIdentifier(machine.connection),
              let host = app.hosts[id], host.state.epoch != nil,
              let source = app.usage.verifiedSummary(for: id, on: machine.connection),
              source.generation == app.dashboardGeneration(id), host.toolSnapshotGeneration == source.generation,
              let selection = app.work.selected, selection.hostID == id,
              let shown = app.chat.shown, shown.hostID == id, !shown.chatID.isEmpty,
              shown.workspaceID == sidebar.selectedWorkspaceID, shown.workspaceID == selection.workspace.workspaceID,
              selection.workspace.state == .ready, selection.workspace.moveID.isEmpty, let project = selection.project, !project.chief,
              layoutShown == .classic || sidebar.projectID == nil || sidebar.projectID == project.projectID else { return nil }

        let work = host.work
        let displayed = app.work.hosts().filter { $0.chip.id == id }
        guard displayed.count == 1, displayed.first?.work == work, !work.isChiefWorkspace(shown.workspaceID),
              work.workspaces.filter({ $0.workspaceID == shown.workspaceID }) == [selection.workspace],
              work.chats.count(where: { $0.chatID == shown.chatID }) == 1,
              let chat = work.chats.first(where: { $0.chatID == shown.chatID }), chat.workspaceID == shown.workspaceID,
              StatusFable.canRead(chat, workspace: selection.workspace, in: work),
              let owner = OrganizationAccounts.claudeOwner(of: chat.account, in: work.organizations),
              owner.organizationID == project.organizationID, owner.createdMs > 0,
              app.usage.summary.names[owner.organizationID]?.utf8.elementsEqual(owner.name.utf8) == true else { return nil }

        let held = app.chat.heldState(ofChat: shown.chatID, onHost: id)
        if let held {
            guard held.chat.chatID == shown.chatID, held.chat.workspaceID == shown.workspaceID, held.chat.createdMs == chat.createdMs,
                  held.chat.nativeSessionID == chat.nativeSessionID, held.chat.agent == chat.agent,
                  held.chat.account.utf8.elementsEqual(chat.account.utf8), held.lastSeq >= chat.lastSeq else { return nil }
        }
        return Self.usageNoteText(points: app.usage.summary.points, interval: source.interval, now: app.usage.now(),
                                  account: chat.account, since: owner.createdMs, threshold: threshold, held: held)
    }

    static func usageNoteText(points: [LimitPoint], interval: Range<UInt64>, now: Date,
                              account: String, since: UInt64, threshold: Int, held: ChatState? = nil) -> String? {
        // Compare the actual share before formatting. A model-specific window can contain arbitrary host text.
        let windows = Dictionary(grouping: points.filter { $0.account == account }, by: \.window)
        var highest: LimitPoint?
        for (window, samples) in windows where window == UsageSummary.session || window.hasPrefix("weekly_") {
            guard let point = AppStatusState.Usage.latest(window, account: account, points: samples, interval: interval, now: now, held: held),
                  point.tsMs >= since, point.resetsAtMs > 0, let used = point.usedPercent, used >= Double(threshold) else { continue }
            if let best = highest, let previous = best.usedPercent,
               previous > used || (previous == used && best.window <= window) { continue }
            highest = point
        }
        guard let highest, let used = highest.usedPercent else { return nil }
        let label = [UsageSummary.session, UsageSummary.week, UsageSummary.fable].contains(highest.window)
            ? UsageSummary.label(of: highest.window) : "Weekly model limit"
        return "\(label) · \(Int(used.rounded()))% used"
    }
}
