import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a4331Projects(
    folder: Bool,
    _ test: @MainActor (WorkController, DashboardController, HomeOrganization, Shared<[String]>) async throws -> Void
) async throws {
    var snapshot = BNHostSnapshot()
    snapshot.organizations = [makeOrganization("one", "Personal", login: "first"), makeOrganization("two", "Studio", login: "second")]
    snapshot.organizations[0].createdMs = 1
    snapshot.organizations[1].createdMs = 2
    snapshot.gitLogins = [makeLogin("first", "Personal", account: "personal"), makeLogin("second", "Work", account: "studio")]
    if folder {
        snapshot.projects = [.with {
            $0.projectID = "notes"; $0.name = "Notes"; $0.organizationID = "two"; $0.kind = .folder; $0.createdMs = 3
        }]
    }
    let calls = Shared<[String]>([])
    try await withFixApp(snapshot: snapshot, answer: { request in
        switch request.body {
        case .listFolder:
            calls.change { $0.append("folder") }
            return .folder(.init())
        case .listRepos(let list):
            calls.change { $0.append(list.gitLoginID) }
            return .repos(.with { $0.repos = [.with { $0.nameWithOwner = "studio/calendar" }] })
        case .cloneProject(let clone):
            calls.change { $0.append("clone \(clone.repo) \(clone.gitLoginID) \(clone.organizationID)") }
            return .project(.with { $0.projectID = "calendar"; $0.name = "Calendar"; $0.organizationID = clone.organizationID })
        case .createOrganization, .createGitLogin, .createProject, .updateProject:
            Issue.record("Unexpected project, login or organization change")
            return nil
        default: return nil
        }
    }) { app, dock in
        try await a35Until("the in-memory Mac") { app.work.hosts().first?.work.organizations.count == 2 }
        let board = try #require(dock.controller.dashboard)
        let model = board.model
        model.registeredApp = { [weak app] in app }
        model.layout = { .classic }
        NeedsYouWork.register(NeedsYouWork(model: model, source: .app(app)), for: model)
        app.work.notice = { _ in }
        board.open(page: .overview)
        board.view.layoutSubtreeIfNeeded()
        try #require(board.isInFront && board.view.window?.isVisible == false)
        let owners = HomeOrganization.make(hosts: app.work.hosts(), machines: [])
        let studio = try #require(owners.first { $0.id.organizationID == "two" })
        #expect(app.work.firstRepository(studio, in: model) == nil)
        try await test(app.work, board, studio, calls)
        #expect(dock.controller.window?.isVisible == false)
    }
}

@MainActor @Test func a4331_emptyAndFolderOnlyClassicProjectsUseTheSelectedOrganizationLogin() async throws {
    let application: NSObject = NSApplication.shared
    let field = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let prior = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: field)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = application.perform(set, with: NSNumber(value: true), with: field)
    defer { _ = application.perform(set, with: NSNumber(value: prior), with: field) }

    for folder in [false, true] {
        try await a4331Projects(folder: folder) { work, board, owner, calls in
            let model = board.model
            @MainActor func node(_ word: String) -> AnyObject? {
                board.view.layoutSubtreeIfNeeded()
                var stack: [AnyObject] = [board.view]
                var seen = [ObjectIdentifier: AnyObject]()
                while let item = stack.popLast() {
                    guard seen.updateValue(item, forKey: ObjectIdentifier(item)) == nil else { continue }
                    if item.accessibilityIdentifier?() == word || item.accessibilityLabel?() == word { return item }
                    stack += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
                }
                return nil
            }
            let add = "home.organization.addRepository"
            let label = "Add repository. Clone from GitHub for \(owner.name) on \(owner.machine)"
            @MainActor func firstRepositoryButton() -> AnyObject? { node(label) ?? node(add) }
            @MainActor func projectButton() -> AnyObject? { node("home.projects.add") ?? node("Add repository…") }
            #expect(node(owner.title) == nil && node(add) == nil)
            model.showProjects()
            try await a35Until("Classic organization choices") {
                node(owner.title) != nil && DashboardPageKeys(model).canPress
            }
            #expect(node("New organization") == nil && work.homeOrganizationTargets(in: model).isEmpty)
            #expect(node(add) == nil && model.titleProject == nil)
            if folder {
                try await a35Until("the folder's Add repository button") { projectButton() != nil }
            }
            try #require(node(owner.title)?.accessibilityPerformPress?() == true)
            try await a35Until("the requested organization") { firstRepositoryButton() != nil }
            try #require(work.firstRepository(owner, in: model) != nil)
            let button = try #require(firstRepositoryButton())
            try #require(button.isAccessibilityEnabled?() == true)
            #expect(projectButton() == nil && calls.value.isEmpty)
            try #require(button.accessibilityPerformPress?() == true)
            try await a35Until("the organization's repositories") {
                guard case .addProject(let adding) = work.sheet else { return false }
                return !adding.picker.loading && !adding.repos.isEmpty
            }
            guard case .addProject(let adding) = work.sheet else { Issue.record("Missing clone form"); return }
            #expect(adding.mode == .clone && adding.machineID == "rec-box" && adding.organizationID == "two")
            #expect(adding.loginID == "second" && !adding.loginPicked)
            #expect(calls.value.sorted() == ["folder", "second"])
            work.send(AddProjectAction.selectRepo("studio/calendar"))
            guard case .addProject(let selected) = work.sheet else { Issue.record("Missing selection"); return }
            let request = try #require(selected.request)
            if folder {
                model.leaveProjects()
                model.showProjects()
                work.send(AddProjectAction.confirm(request))
                #expect(work.sheet == nil && calls.value.count == 2)
            } else {
                work.send(AddProjectAction.confirm(request))
                try await a35Until("the confirmed repository") {
                    guard case .addProject(let result) = work.sheet else { return false }
                    return result.added?.projectID == "calendar"
                }
                #expect(calls.value.last == "clone studio/calendar second two")
                work.send(AddProjectAction.cancel)
            }
        }
    }
}

@MainActor @Test func a4331_retiredDirectAndTitleVisitsCannotOpenOrRead() async throws {
    try await a4331Projects(folder: true) { work, board, owner, calls in
        let model = board.model
        model.showProjects()
        try await a35Until("the Classic visit") { DashboardPageKeys(model).canPress }
        let original = try #require(work.firstRepository(owner, in: model))
        @MainActor func reject(_ choice: HomeFirstRepositoryChoice) {
            work.addFirstRepository(choice, for: owner, in: model) { true }
            #expect(work.sheet == nil)
        }
        model.needsYou.windowHidden = true
        reject(original)
        model.needsYou.windowHidden = false
        let sources = work.hosts
        work.hosts = { sources() + sources() }
        reject(original)
        work.hosts = sources
        model.leaveProjects()
        model.showProjects()
        reject(original)
        let title = AgentsProject.ID(hostID: "rec-box", projectID: "notes")
        model.titleProject = title
        let drawn = try #require(work.firstRepository(owner, in: model))
        model.leaveProjects()
        model.titleProject = title
        reject(drawn)
        let current = try #require(work.firstRepository(owner, in: model))
        work.addFirstRepository(current, for: owner, in: model) { true }
        try #require(work.sheet != nil)
        model.leaveProjects()
        model.titleProject = title
        try await a35Until("the retired form closed") { work.sheet == nil }
        #expect(calls.value.isEmpty)
    }
}
