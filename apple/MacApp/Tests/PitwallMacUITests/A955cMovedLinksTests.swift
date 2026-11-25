import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Card A955c's rule of the live copy after a move (CONTRACTS-8.md 7.11): both
// hosts list the workspace and its chats under the same IDs, and the source's
// copy is `MOVED`. The Dashboard, a click on a notification and "Next Unread"
// all open the ready target, whatever the order of the hosts. The real
// `AppModel` with no engine.

private final class A955cTokens: TokenStore, @unchecked Sendable {
    func token(forHost hostID: String) throws -> String? { nil }
    func setToken(_ token: String?, forHost hostID: String) throws {}
}

@MainActor
private final class A955cPoster: NotificationPoster {
    var onOpen: (@MainActor (_ chatID: String, _ workspaceID: String) -> Void)?
    func requestPermission() {}
    func post(id: String, notification: ChatNotification) {}
}

private let a955cSource = "host-source"
private let a955cTarget = "host-target"

/// The work of one host: the workspace "w-moved" and its chat that waits on the owner; on the source, moved to the
/// target.
private func a955cWork(movedAway: Bool) -> WorkState {
    var work = WorkState()
    var project = PWProject()
    project.projectID = "p-app"
    project.name = "App"
    project.kind = .git
    work.projects = [project]
    var workspace = a959Workspace("w-moved", "Moved")
    if movedAway {
        workspace.state = .moved
        workspace.movedToHostID = a955cTarget
    }
    work.workspaces = [workspace]
    work.chats = [a959Chat("c-moved", "w-moved", minutesAgo: 5)]
    return work
}

/// An app whose hosts are the source and the target of the move, in `order`, and its dock window.
@MainActor
private func a955cApp(_ order: [String]) -> (AppModel, DockAppHost) {
    let root = URL(fileURLWithPath: "/tmp/pw-a955c-\(UUID().uuidString.prefix(8))")
    let dock = dockHost()
    let app = AppModel(
        config: AppConfig(
            enginePath: root.appendingPathComponent("pitwalld"), toolPath: root.appendingPathComponent("pitwall"),
            hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root),
        tokens: A955cTokens(), dock: dock)
    app.notifier = Notifier(bundleIdentifier: "dev.pitwall.test", makePoster: { A955cPoster() })
    app.bringAppForward = { _ in }
    let hosts = order.map { id in
        WorkHost(chip: HostChip(id: id, name: id, shortName: id, colorHex: "#4ade80"), work: a955cWork(movedAway: id == a955cSource))
    }
    app.work.hosts = { hosts }
    app.chat.hosts = { hosts }
    app.review.hosts = { hosts }
    return (app, dock)
}

@MainActor @Test func a955c_theDashboardANotificationAndNextUnreadOpenTheReadyTargetOfAMove() throws {
    for order in [[a955cSource, a955cTarget], [a955cTarget, a955cSource]] {
        // The Dashboard: one agent, on the target; a click on it opens it there.
        let (dashboardApp, dock) = a955cApp(order)
        let state = DashboardController.read(work: dashboardApp.work, chat: dashboardApp.chat)
        let agent = try #require(state.all.first { $0.id == "c-moved" })
        #expect(state.all.count == 1 && agent.hostID == a955cTarget, "\(order)")
        DashboardController.openChat(agent, in: dock.controller)
        #expect(dashboardApp.work.selected?.hostID == a955cTarget, "dashboard, \(order)")

        // A click on a notification names the chat and its workspace only.
        let (notified, _) = a955cApp(order)
        notified.notifier.onOpen?("c-moved", "w-moved")
        #expect(notified.work.selected?.hostID == a955cTarget, "notification, \(order)")
        #expect(notified.work.selected?.workspace.state == .ready)

        // "Next Unread": the rail lists the chat on both hosts.
        let (next, _) = a955cApp(order)
        #expect(next.chat.railDots().filter { $0.id == "c-moved" }.count == 2)
        #expect(next.hasNextUnread)
        next.showNextUnread()
        #expect(next.work.selected?.hostID == a955cTarget, "next unread, \(order)")
    }
}
