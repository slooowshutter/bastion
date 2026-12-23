import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Suite(.serialized)
struct A4456ProjectChatTests {
    private let home = "rec-box"
    private let project = BastionID.make()
    private let other = BastionID.make()
    private let workspace = BastionID.make()
    private let second = BastionID.make()
    private let existing = BastionID.make()
    private let reads = Shared(0)
    private let creates = Shared<[BNCreateChat]>([])

    private var ref: ProjectSettingsRef { .init(hostID: home, projectID: project) }

    private func withProject(_ test: @MainActor (AppModel, UserDefaults) async throws -> Void) async throws {
        let suite = "a4456." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let organization = BastionID.make()
        let snapshot = BNHostSnapshot.with { host in
            host.organizations = [.with { $0.organizationID = organization; $0.name = "Studio"; $0.createdMs = 1 }]
            host.projects = [project, other].map { id in
                .with { $0.projectID = id; $0.organizationID = organization; $0.name = "App"; $0.kind = .git; $0.createdMs = 2 }
            }
            host.workspaces = [.with { $0.workspaceID = workspace; $0.projectID = project; $0.state = .ready },
                               .with { $0.workspaceID = second; $0.projectID = other; $0.state = .ready }]
            host.agents = [.with { $0.agentID = "claude"; $0.name = "Claude"; $0.kind = .claude; $0.builtIn = true },
                           .with { $0.agentID = "codex"; $0.name = "Codex"; $0.kind = .codex; $0.builtIn = true }]
            host.chats = [.with {
                $0.chatID = existing; $0.workspaceID = workspace; $0.agent = "codex"; $0.account = "a"; $0.model = "one"; $0.createdMs = 3
            }]
        }
        try await withFixApp(snapshot: snapshot, answer: { [reads, creates] command in
            switch command.body {
            case .listModels(let request):
                reads.change { $0 += 1 }
                return .models(.with { result in
                    result.models = [.with { $0.id = "one"; $0.name = "One" }, .with { $0.id = "two"; $0.name = "Two" }]
                    result.efforts = request.agentID == "claude" ? ["low", "high"] : ["medium"]
                })
            case .createChat(let request):
                creates.change { $0.append(request) }
                return .chat(.with {
                    $0.chatID = BastionID.make(); $0.workspaceID = request.workspaceID; $0.agent = request.agent
                    $0.model = request.model; $0.effort = request.effort
                })
            case .updateChat, .updateProject, .updateOrganization, .openAgentLogin:
                Issue.record("A local project preference must not edit existing records")
                return nil
            default: return nil
            }
        }) { app, _ in
            app.chat.projectDefaultsApp = { [weak app] in app }
            app.chat.chatSettings = ChatSettings(defaults: defaults)
            try await a35Until("The verified project snapshot") { ProjectChatDefaults(ref, app: app) != nil }
            app.work.send(ProjectSettingsAction.choose(hostID: home, projectID: project))
            let current = try #require(ProjectChatDefaults(ref, app: app))
            current.refresh(in: app)
            try await a35Until("The project's Claude and Codex choices") {
                let ids = ProjectChatDefaults(ref, app: app)?.models.map(\.id) ?? []
                return ids.contains("claude/two") && ids.contains("codex/one")
            }
            try await test(app, defaults)
        }
    }

    @Test func a4456_menusSaveForOnlyThisProjectAndOrdinaryChatCreation() async throws {
        try await withProject { app, defaults in
            let window = try A927Window(source: nil, app: app)
            defer { window.finish() }
            let root = try window.root
            let model = try a927Menu(root, "project.model")
            #expect(model.items.first?.title == "Use Chat settings")
            #expect(model.items.contains { $0.title == "Two · Codex" })
            model.performActionForItem(at: try #require(model.items.firstIndex { $0.title == "Two · Claude" }))
            window.layout()
            let effort = try a927Menu(root, "project.effort")
            #expect(effort.items.map(\.title) == ["Default", "Low", "High"])
            effort.performActionForItem(at: try #require(effort.items.firstIndex { $0.title == "High" }))
            window.layout()
            let picks = try a927Menu(root, "project.model")
            picks.performActionForItem(at: try #require(picks.items.firstIndex { $0.title == "One · Claude" }))
            window.layout()
            #expect(app.chat.projectChatChoice(workspace, on: home)?.effort == "")
            let updated = try a927Menu(root, "project.effort")
            updated.performActionForItem(at: try #require(updated.items.firstIndex { $0.title == "High" }))
            window.layout()
            let old = try a927Menu(root, "project.model")
            app.work.send(ProjectSettingsAction.choose(hostID: home, projectID: other))
            window.layout()
            old.performActionForItem(at: 0)
            #expect(app.chat.projectChatChoice(second, on: home) == nil)
            app.chat.chatSettings = ChatSettings(defaults: defaults)
            let before = reads.value
            _ = await app.chat.newChat(inWorkspace: workspace, onHost: home)
            _ = await app.chat.newChat(inWorkspace: second, onHost: home)
            _ = await app.chat.newChat(inWorkspace: workspace, onHost: home, agent: "codex")
            _ = await app.chat.newChat(inWorkspace: workspace, onHost: home, agent: "claude", model: "two")
            let sent = creates.value
            try #require(sent.count == 4)
            #expect(sent[0].agent == "claude" && sent[0].model == "one" && sent[0].effort == "high")
            #expect(sent[1].model.isEmpty && sent[1].effort.isEmpty)
            #expect(sent[2].agent == "codex" && sent[2].model.isEmpty && sent[2].effort.isEmpty)
            #expect(sent[3].model == "two" && sent[3].effort.isEmpty)
            #expect(reads.value == before)
            #expect(app.hosts[home]?.work.chats.first?.model == "one")
            let current = try #require(ProjectChatDefaults(ref, app: app))
            current.save(model: "", in: app.chat.chatSettings)
            #expect(ChatSettings(defaults: defaults).projectChat(current.scope) == nil)
        }
    }

    @Test func a4456_codexNeedsTheExactModelAndAnUnambiguousLogin() async throws {
        try await withProject { app, _ in
            let store = app.chat.chatSettings
            let start = try #require(ProjectChatDefaults(ref, app: app))
            start.save(model: "codex/two", in: store)
            let unmatched = try #require(ProjectChatDefaults(ref, app: app))
            #expect(unmatched.efforts.map(\.id) == [""])
            unmatched.save(model: "codex/one", in: store)
            let matched = try #require(ProjectChatDefaults(ref, app: app))
            #expect(matched.efforts.map(\.id) == ["", "medium"])
            matched.save(effort: "medium", in: store)
            #expect(app.chat.projectChatChoice(workspace, on: home)?.effort == "medium")
            let original = try #require(app.hosts[home])
            defer { app.hosts[home] = original }
            app.hosts[home]?.work.organizations[0].accounts = ["a", "b"].map { name in
                .with { $0.agent = "codex"; $0.accountID = BastionID.make(); $0.name = name }
            }
            let changed = try #require(ProjectChatDefaults(ref, app: app))
            #expect(changed.choice == nil)
            changed.save(model: "codex/one", in: store)
            #expect(ProjectChatDefaults(ref, app: app)?.efforts.map(\.id) == [""])
            app.hosts[home]?.work.chats[0].model = "two"
            #expect(app.chat.projectChatChoice(workspace, on: home) == nil)
        }
    }

    @Test func a4456_replacementChiefAndStaleListsFallBackWithoutErasingThePreference() async throws {
        try await withProject { app, _ in
            let store = app.chat.chatSettings
            let start = try #require(ProjectChatDefaults(ref, app: app))
            start.save(model: "claude/two", in: store)
            let original = try #require(app.hosts[home])
            defer { app.hosts[home] = original }
            // WorkStore sorts the two same-named projects by UUID.
            let target = try #require(original.work.projects.firstIndex { $0.projectID == project })
            let claude = try #require(original.work.agents.firstIndex { $0.agentID == "claude" })
            for edit: (inout AppModel.Host) -> Void in [
                { $0.record.deviceID = BastionID.make() },
                { $0.work.projects[target].chief = true },
                { $0.work.projects[target].createdMs += 1 },
                { $0.work.organizations[0].createdMs += 1 },
                { $0.work.agents[claude].name = "Replaced" },
                { $0.connectionState = .disconnected }
            ] {
                var host = original
                edit(&host)
                app.hosts[home] = host
                #expect(app.chat.projectChatChoice(workspace, on: home) == nil)
                app.hosts[home] = original
            }
            #expect(app.chat.projectChatChoice(workspace, on: home)?.model == "two")
            let prior = try #require(app.chat.part5.projectLists[home]?["claude"])
            let list = try #require(app.chat.part5.agentLists.list(host: home, agent: "claude"))
            app.chat.reconnected(home)
            app.chat.rememberModels(list, host: home, agent: "claude", source: prior)
            #expect(app.chat.projectChatChoice(workspace, on: home) == nil)
            #expect(store.projectChat(start.scope)?["model"] == "two")
        }
    }
}
