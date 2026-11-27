import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

private struct NavigationTokens: TokenStore {
    func token(forHost hostID: String) throws -> String? { nil }
    func setToken(_ token: String?, forHost hostID: String) throws {}
}

@MainActor @Test func a955c_notificationAndNextUnreadOpenTheLiveCopyInEitherHostOrder() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let defaults = try #require(UserDefaults(suiteName: root.lastPathComponent))
    defer { defaults.removePersistentDomain(forName: root.lastPathComponent) }
    let config = AppConfig(enginePath: root, toolPath: root, hostsFile: root, localRoot: root)
    let app = AppModel(config: config, tokens: NavigationTokens(), defaults: defaults, dock: dockHost())
    app.bringAppForward = { _ in }
    app.work.changed = {}
    let project = PWProject.with { $0.projectID = "project" }
    func host(_ id: String, _ state: PWWorkspaceState) -> WorkHost {
        var work = WorkState()
        work.projects = [project]
        work.workspaces = [PWWorkspace.with {
            $0.projectID = project.projectID
            $0.workspaceID = "workspace"
            $0.state = state
        }]
        work.chats = [PWChat.with {
            $0.chatID = "chat"
            $0.workspaceID = "workspace"
            $0.state = .requiresAction
            $0.pendingApprovals = 1
        }]
        return WorkHost(chip: HostChip(id: id, name: id, shortName: id, colorHex: "#888888"), work: work)
    }
    let source = host("source", .moved)
    let target = host("target", .ready)
    for hosts in [[source, target], [target, source]] {
        app.chat.hosts = { hosts }
        app.work.hosts = { hosts }
        app.chat.selection = { nil }
        app.work.show(workspaceID: "workspace", onHost: source.chip.id)
        app.notifier.onOpen?("chat", "workspace")
        #expect(app.work.selected?.hostID == target.chip.id)
        app.work.show(workspaceID: "workspace", onHost: source.chip.id)
        #expect(app.hasNextUnread)
        app.showNextUnread()
        #expect(app.work.selected?.hostID == target.chip.id)
        #expect(DashboardController.read(work: app.work, chat: app.chat).all.map(\.hostID) == [target.chip.id])
    }
}
