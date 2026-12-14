import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private let menu17 = "account.forNewChats"
private let confirm17 = "account.forNewChats.confirm"

private func snapshot17() -> BNHostSnapshot {
    .with { snapshot in
        snapshot.organizations = [
            .with {
                $0.organizationID = BastionID.make()
                $0.name = "Studio"
                $0.accountChange = "manual"
                $0.accounts = [
                    a949Account(BastionID.make(), "claude", "Early"),
                    a949Account(BastionID.make(), "codex", "Early"),
                    a949Account(BastionID.make(), "claude", "Later")
                ]
            },
            .with {
                $0.organizationID = BastionID.make()
                $0.name = "Field"
                $0.accounts = [a949Account(BastionID.make(), "claude", "Field account")]
            }
        ]
    }
}

@MainActor private func upsert17(_ owner: BNOrganization, in app: AppModel) throws {
    var host = try #require(app.hosts["rec-box"])
    try #require(host.work.organizations.contains { $0.organizationID == owner.organizationID })
    let update = BNHostMessage.with { $0.hostEvent.organizationUpserted = owner }
    let changed = WorkStore.reduce(&host.work, update)
    try #require(changed)
    app.hosts["rec-box"] = host
    app.render()
}

@MainActor private func open17(_ app: AppModel, owner: BNOrganization) async throws -> A949Window {
    try await a35Until("both organizations on Box") {
        guard let host = app.hosts["rec-box"], host.state.epoch != nil,
              host.work.organizations.count == 2, host.work.organizations.contains(owner) else { return false }
        return LiveMachineTarget.resolve("rec-box", in: app) != nil
    }
    let ref = OrganizationRef(hostID: "rec-box", organizationID: owner.organizationID)
    app.work.send(OrganizationSettingsAction.choose(ref))
    let window = try A949Window(source: nil, app: app)
    do {
        let root = try window.root
        try #require(AccountClaudeChoices(ref, source: .of(app), model: window.model) != nil)
        try await a35Until("the live Claude menu") {
            root.layoutSubtreeIfNeeded()
            return find(root, menu17) != nil
        }
        return window
    } catch {
        window.finish()
        throw error
    }
}

@MainActor private func choose17(_ root: NSView) async throws {
    try #require(try a949Choose(root, menu17, "Later"))
    try await a35Until("the inline preference confirmation") {
        root.layoutSubtreeIfNeeded()
        return find(root, confirm17) != nil
    }
}

@MainActor @Test func a4117_menuConfirmsTheExactOrganizationAndFollowsItsStream() async throws {
    let snapshot = snapshot17()
    let owner = try #require(snapshot.organizations.first { $0.name == "Studio" })
    let first = try #require(owner.accounts.first { $0.agent == "claude" })
    let choice = try #require(ClaudePreference("Later", in: snapshot.organizations))
    let updated = try #require(ClaudePreference.preferred(choice.request, in: owner))
    let writes = Shared<[BNCommand.OneOf_Body]>([])
    try await withFixApp(snapshot: snapshot, answer: { command in
        switch command.body {
        case .preferClaudeAccount(let request):
            writes.change { $0.append(.preferClaudeAccount(request)) }
            return .organization(updated)
        case .updateOrganization(let request):
            writes.change { $0.append(.updateOrganization(request)) }
            return .done(BNDone())
        default: return nil
        }
    }) { app, _ in
        let window = try await open17(app, owner: owner)
        defer { window.finish() }
        let root = try window.root
        #expect(try a949Titles(root, menu17) == ["Early", "Later"])
        #expect(try a949Ticked(root, menu17) == "Early")
        #expect(try a949Choose(root, menu17, "Early"))
        window.layout()
        #expect(find(root, confirm17) == nil)
        try await choose17(root)
        let confirm = try #require(find(root, confirm17) as? NSButton)
        #expect(confirm.accessibilityLabel() == "Confirm Later for new Claude chats in Studio on Box")
        #expect(!press(root, OrganizationSettingsID.accountDown(first.accountID)))
        #expect(press(root, "account.forNewChats.cancel"))
        window.layout()
        #expect(find(root, confirm17) == nil && writes.value.isEmpty)
        try await choose17(root)
        #expect(press(root, confirm17))
        try await a35Until("one checked command") { !writes.value.isEmpty }
        #expect(writes.value == [.preferClaudeAccount(choice.request)])
        #expect(try a949Ticked(root, menu17) == "Early")
        #expect(updated.accounts.firstIndex { $0.agent == "codex" } == owner.accounts.firstIndex { $0.agent == "codex" })
        #expect(updated.accounts.first { $0.agent == "codex" } == owner.accounts.first { $0.agent == "codex" })
        #expect(updated.accountChange == "manual")
        try upsert17(updated, in: app)
        try await a35Until("the new first account") {
            root.layoutSubtreeIfNeeded()
            let menu = (find(root, menu17) as? ProjectsMenuAnchor)?.popUpMenu
            return menu?.items.first(where: { $0.state == .on })?.title == "Later"
        }
        #expect(try a949Titles(root, menu17) == ["Later", "Early"])
        #expect(writes.value == [.preferClaudeAccount(choice.request)])
    }
}

@MainActor @Test func a4117_refusalAndDirtyFieldsKeepTheOriginalOrder() async throws {
    let snapshot = snapshot17()
    let writes = Shared(0)
    try await withFixApp(snapshot: snapshot, answer: { command in
        switch command.body {
        case .preferClaudeAccount, .updateOrganization:
            writes.change { $0 += 1 }
            return .error(.with { $0.code = .failedPrecondition })
        default: return nil
        }
    }) { app, _ in
        let owner = try #require(snapshot.organizations.first { $0.name == "Studio" })
        let window = try await open17(app, owner: owner)
        defer { window.finish() }
        let root = try window.root
        try await choose17(root)
        #expect(press(root, confirm17))
        try await a35Until("an unchanged, editable organization after the refusal") {
            root.layoutSubtreeIfNeeded()
            return writes.value == 1 && find(root, confirm17) == nil
                && (find(root, OrganizationSettingsID.gitName) as? NSTextField)?.isEnabled == true
        }
        #expect(try a949Ticked(root, menu17) == "Early")
        let retained = try a949Menu(root, menu17)
        try a949Typing(window, OrganizationSettingsID.gitName, "Draft identity")
        window.layout()
        retained.performActionForItem(at: try #require(retained.items.firstIndex { $0.title == "Later" }))
        window.layout()
        #expect(find(root, confirm17) == nil)
        #expect(text(root, OrganizationSettingsID.gitName) == "Draft identity")
        #expect(writes.value == 1)
    }
}

@MainActor @Test func a4117_retainedActionsDoNotFollowChangesOfHostAccountsOrPage() async throws {
    let snapshot = snapshot17()
    let writes = Shared(0)
    try await withFixApp(snapshot: snapshot, answer: { command in
        switch command.body {
        case .preferClaudeAccount, .updateOrganization: writes.change { $0 += 1 }
        default: break
        }
        return nil
    }) { app, _ in
        let owner = try #require(snapshot.organizations.first { $0.name == "Studio" })
        let field = try #require(snapshot.organizations.first { $0.name == "Field" })
        let window = try await open17(app, owner: owner)
        defer { window.finish() }
        let root = try window.root
        let ref = try #require(app.work.settingsOrganization)
        let source = AccountSource.of(app)
        let original = try #require(AccountClaudeChoices(ref, source: source, model: window.model))
        let host = try #require(app.hosts[ref.hostID])
        var ambiguous = field
        ambiguous.accounts = [a949Account(BastionID.make(), "claude", "later")]
        try upsert17(ambiguous, in: app)
        #expect(AccountClaudeChoices(ref, source: source, model: window.model) == nil)
        try upsert17(field, in: app)
        var reordered = owner
        reordered.accounts.reverse()
        try upsert17(reordered, in: app)
        #expect(AccountClaudeChoices(ref, source: source, model: window.model) != original)
        try upsert17(owner, in: app)
        let hosts = app.work.hosts
        app.work.hosts = { hosts() + hosts() }
        #expect(AccountClaudeChoices(ref, source: source, model: window.model) == nil)
        app.work.hosts = hosts
        try await a35Until("menu on the restored organization") {
            root.layoutSubtreeIfNeeded()
            return find(root, menu17) != nil
        }
        try await choose17(root)
        app.hosts[ref.hostID]?.welcomeHostID = "a different Mac"
        #expect(press(root, confirm17))
        try await a35Until("invalidated confirmation") {
            root.layoutSubtreeIfNeeded()
            return find(root, confirm17) == nil
        }
        app.hosts[ref.hostID]?.welcomeHostID = host.welcomeHostID
        app.render()
        try await a35Until("menu on the restored host") {
            root.layoutSubtreeIfNeeded()
            return find(root, menu17) != nil
        }
        let retained = try a949Menu(root, menu17)
        let other = OrganizationRef(hostID: ref.hostID, organizationID: field.organizationID)
        app.work.send(OrganizationSettingsAction.choose(other))
        retained.performActionForItem(at: try #require(retained.items.firstIndex { $0.title == "Later" }))
        window.layout()
        #expect(find(root, confirm17) == nil && writes.value == 0)
        window.model.page = .appearance
        #expect(AccountClaudeChoices(other, source: source, model: window.model) == nil)
    }
}
