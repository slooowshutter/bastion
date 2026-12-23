import BastionKit
import Foundation

extension PaletteController {
    private var allowedApp: AppModel? {
        guard let owner, let dashboard = owner.dashboard?.model, !dashboard.isFixture,
              let app = dashboard.registeredApp(), !app.stopping, app.work === owner.work,
              (app.host as? DockAppHost)?.controller === owner else { return nil }
        return app
    }

    var forgetAllowedCommand: PaletteCommand? {
        guard let app = allowedApp, let card else { return nil }
        let title = "Approvals: Forget an always-allowed command"
        return PaletteCommand(id: "approvals.forget", title: title, keepOpen: true) {
            [weak self, weak app, weak card, rowGeneration] in
            guard let self, let app, let card, self.card === card, self.rowGeneration == rowGeneration,
                  self.step.isRoot, self.allowedApp === app else { return }
            let pick = PalettePick(
                title: title, placeholder: "Find a command, machine or folder",
                items: { [weak self, weak app] query in
                    guard let self, let app, self.allowedApp === app else { return [] }
                    return self.allowedItems(in: app, query: query)
                }, onLeave: nil)
            self.enter(.pick(pick), text: "")
        }
    }

    private func allowedItems(in app: AppModel, query: String) -> [PaletteItem] {
        func note(_ text: String) -> PaletteItem {
            PaletteItem(key: "approvals.note", label: text, run: {}, contentAvailable: { false })
        }
        guard let commands = LocalCommand.read(app) else {
            return [note("The allow list couldn’t be read on this Mac.")]
        }
        guard !commands.isEmpty else { return [note("No command is always allowed")] }
        var rows: [PaletteItem] = []
        var hidden = false
        let counts = Dictionary(grouping: commands, by: \.display)
        for (index, command) in commands.enumerated() {
            guard let display = command.display, counts[display]?.count == 1 else {
                hidden = true
                continue
            }
            guard let match = PaletteMatch.fuzzy(query, display) else { continue }
            let label = command.label
            let offset = label.count + 1
            rows.append(PaletteItem(
                key: "approvals.row.\(index)", label: label, hits: match.hits.filter { $0 < label.count },
                detail: command.detail, detailHits: match.hits.filter { $0 >= offset }.map { $0 - offset },
                run: { [weak self, weak card, weak app, rowGeneration] in
                    guard let self, let card, self.card === card, self.rowGeneration == rowGeneration,
                          case .pick = self.step, let app, self.allowedApp === app else { return }
                    self.forget(command, in: app)
                }))
        }
        if hidden { rows.append(note("Review hidden or similar commands in Settings → Approvals.")) }
        return rows
    }

    private func forget(_ command: LocalCommand, in app: AppModel) {
        guard let current = LocalCommand.read(app)?.filter({ $0.display == command.display }),
              current.count == 1, let found = current.first, found.matches(command) else {
            update()
            say("The list changed. Check the command again.", isProblem: true)
            return
        }
        guard app.removeAllowed(found.entry) == nil,
              let remaining = LocalCommand.read(app), !remaining.contains(where: { $0.matches(found) }) else {
            say("The command couldn’t be removed. Check Settings → Approvals.", isProblem: true)
            return
        }
        close()
        confirm("It asks again before \(command.label)")
    }
}

/// Keep the exact grant separate from what the command bar and Machines may show.
@MainActor struct LocalCommand {
    let record: HostRecord
    let entry: DeviceAllowList.Entry
    let label: String
    let detail: String
    let display: String?

    static func read(_ app: AppModel) -> [LocalCommand]? {
        guard let facts = app.alwaysAllow else { return nil }
        var result: [LocalCommand] = []
        for host in facts {
            guard let record = app.hosts[host.hostID]?.record, !record.isLocal,
                  record.id.utf8.elementsEqual(host.hostID.utf8) else { return nil }
            for entry in host.entries {
                let allowed = !entry.command.isEmpty && [entry.command, host.name, entry.cwd].allSatisfy {
                    ToolCallText.safe($0).utf8.elementsEqual($0.utf8)
                }
                let label = allowed ? DeviceRequests.escaped(entry.command).replacingOccurrences(of: "\n", with: "") : ""
                let detail = allowed ? "\(DeviceRequests.escaped(host.name)) · \(ApprovalsPageRows.folder(entry.cwd))" : ""
                result.append(LocalCommand(record: record, entry: entry, label: label, detail: detail,
                                           display: allowed ? "\(label) \(detail)" : nil))
            }
        }
        return result
    }

    func matches(_ other: LocalCommand) -> Bool {
        record == other.record && entry.addedMs == other.entry.addedMs && sameRequest(other)
    }

    func sameRequest(_ other: LocalCommand) -> Bool {
        entry.hostRecord.utf8.elementsEqual(other.entry.hostRecord.utf8)
            && entry.command.utf8.elementsEqual(other.entry.command.utf8)
            && entry.cwd.utf8.elementsEqual(other.entry.cwd.utf8)
    }
}
