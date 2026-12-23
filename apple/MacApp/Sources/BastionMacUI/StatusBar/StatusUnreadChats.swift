import BastionKit
import Foundation

/// The identity and dot behind a row. An open menu can outlive the machine's
/// connection, or the same chat can have a newer unread event by click time.
struct StatusUnreadChat: Equatable {
    private let machine: LiveMachineTarget
    private let generation: Int
    private let epoch: UInt32
    private let target: DashboardAgentTarget
    private let listedSequence: UInt64
    private let heldSequence: UInt64?
    private let dot: AgentDot
    private let title: String
    private let workspace: String
    private let selected: Bool

    @MainActor static func list(_ dots: [ChatDotInfo], in app: AppModel) -> [Self] {
        let hosts = app.chat.currentHosts()
        guard hosts == app.work.hosts() else { return [] }
        let targets = DashboardAgentTarget.targets(hosts, chat: app.chat, fixture: false)
        let unread = dots.filter { $0.dot == .needsYou || $0.dot == .unread || $0.dot == .error }
        let byID = Dictionary(grouping: unread, by: \.id)
        var rows: [String: Self] = [:]
        for host in hosts {
            let id = host.chip.id
            guard let machine = LiveMachineTarget.resolve(id, in: app),
                  let live = app.hosts[id], live.work == host.work, app.chat.hasHostSnapshot(id),
                  let generation = app.dashboardGeneration(id), let epoch = live.state.epoch else { continue }
            let spaces = Dictionary(grouping: host.work.workspaces, by: \.workspaceID)
            for chat in host.work.chats {
                let key = chat.chatID
                guard let matches = byID[key], matches.count == 1, let info = matches.first,
                      let target = targets[key], target.shown.hostID == id, target.matches(chat),
                      target.workspaceCreated > 0, target.chatCreated > 0,
                      BastionID.isValid(key), BastionID.isValid(chat.workspaceID),
                      info.workspaceID == chat.workspaceID, info.chatTitle.utf8.elementsEqual(chat.title.utf8),
                      let space = spaces[chat.workspaceID]?.first, space.moveID.isEmpty,
                      space.movedMs == 0, space.movedToHostID.isEmpty,
                      !app.chat.isBehind(ofChat: key, onHost: id) else { continue }
                let held = app.chat.heldState(ofChat: key, onHost: id)
                if let held, !target.matches(held.chat) { continue }
                rows[key] = Self(machine: machine, generation: generation, epoch: epoch, target: target,
                                 listedSequence: chat.lastSeq, heldSequence: held?.lastSeq, dot: info.dot,
                                 title: label(chat.title, fallback: "Chat"), workspace: label(info.workspaceName, fallback: "Workspace"),
                                 selected: app.chat.shown == target.shown)
            }
        }
        // A partial list might send Next unread to a chat we could not verify.
        guard rows.count == unread.count else { return [] }
        return unread.compactMap { rows[$0.id] }
    }

    private static func label(_ value: String, fallback: String) -> String {
        guard value.utf8.count <= Limits.titleMaxBytes, UUID(uuidString: value) == nil,
              !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !value.contains(where: { "/\\@".contains($0) }),
              !value.unicodeScalars.contains(where: { $0.properties.generalCategory == .control || $0.properties.isBidiControl }),
              !ToolCallText.sensitive(value) else { return fallback }
        return value
    }

    @MainActor static func menu(_ chats: [Self], in app: AppModel?) -> StatusBarMenu? {
        guard let app else { return nil }
        let rows = chats.enumerated().map { index, chat in
            let machine = label(chat.machine.record.name, fallback: "Mac")
            return StatusBarMenu.Row(
                id: "unread-\(index)", text: chat.title,
                detail: "\(chat.dot.label) · \(chat.workspace) · \(machine)",
                tone: chat.dot == .needsYou ? .warn : chat.dot == .error ? .error : .ok,
                selected: chat.selected,
                run: { [weak app] in
                    guard let app, list(app.chat.railDots(), in: app).contains(chat) else { return }
                    let shown = chat.target.shown
                    app.showChat(shown.chatID, inWorkspace: shown.workspaceID)
                })
        }
        let footer = StatusBarMenu.Footer(text: "Next unread") { [weak app] in
            guard let app, list(app.chat.railDots(), in: app) == chats,
                  let next = app.chat.nextUnread(), chats.contains(where: { $0.target.shown == next }) else { return }
            app.showNextUnread()
        }
        return StatusBarMenu(title: "Chats to read", rows: rows, footer: footer)
    }
}
