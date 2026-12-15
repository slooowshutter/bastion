import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

@MainActor private func a4023Snapshot(folder: Bool = false) throws -> BNHostSnapshot {
    var snapshot = try A949AppBench.snapshot()
    snapshot.organizations[0].gitLoginID = "l1"
    snapshot.organizations[1].gitLoginID = "l2"
    snapshot.gitLogins[1] = makeLogin("l2", "work", account: "studio")
    snapshot.chats = []
    if folder {
        snapshot.projects[1].kind = .folder
    } else {
        snapshot.projects.removeLast()
        snapshot.workspaces.removeLast()
    }
    return snapshot
}

@MainActor private func a4023Open(_ app: AppModel, _ dock: DockAppHost) async throws -> (DashboardModel, HomeOrganization) {
    try await a35Until("both organizations") { app.work.hosts().first?.work.organizations.count == 2 }
    let controller = dock.controller
    controller.attachDashboard()
    let model = try #require(controller.dashboard?.model)
    model.registeredApp = { [weak app] in app }
    model.layout = { .notion }
    controller.showHome(nil)
    model.titleProject = .init(hostID: "rec-box", projectID: "p-o1")
    controller.root.layoutSubtreeIfNeeded()
    let owners = HomeOrganization.make(hosts: app.work.hosts(), machines: [])
    return (model, try #require(owners.first { $0.id.organizationID == "o2" }))
}

@MainActor private func a4023Node(_ view: NSView, _ label: String) -> AnyObject? {
    view.layoutSubtreeIfNeeded()
    var stack: [AnyObject] = [view]
    var seen = [ObjectIdentifier: AnyObject]()
    while let node = stack.popLast() {
        // AppKit releases intermediate accessibility objects during traversal.
        guard seen.updateValue(node, forKey: ObjectIdentifier(node)) == nil else { continue }
        let value: (() -> Any?)? = node.accessibilityValue
        if node.accessibilityLabel?() == label || node.accessibilityIdentifier?() == label || value?() as? String == label { return node }
        stack += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

private func a4023Answer(_ command: BNCommand, calls: Shared<[String]>) -> BNCommandResult.OneOf_Result? {
    switch command.body {
    case .listFolder:
        calls.change { $0.append("folder") }
        return .folder(.init())
    case .listRepos(let request):
        calls.change { $0.append(request.gitLoginID) }
        return .repos(.with { $0.repos = [.with { $0.nameWithOwner = "studio/calendar" }] })
    case .cloneProject(let clone):
        calls.change { $0.append("clone \(clone.repo) \(clone.gitLoginID) \(clone.organizationID)") }
        return .project(.with { $0.name = "calendar"; $0.projectID = "calendar"; $0.organizationID = clone.organizationID })
    default:
        return nil
    }
}

@MainActor @Test func a4023_emptyAndFolderOnlyOrganizationsHaveOneExplicitActionOnTheirOwnMac() async throws {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let application: NSObject = NSApplication.shared
    let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = application.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = application.perform(set, with: NSNumber(value: before), with: key) }
    for folder in [false, true] {
        let calls = Shared<[String]>([])
        try await withFixApp(snapshot: a4023Snapshot(folder: folder), answer: { a4023Answer($0, calls: calls) }) { app, dock in
            let (model, owner) = try await a4023Open(app, dock)
            let work = try #require(NeedsYouWork.of(model))
            // Enter through the organizations picker, with no pending title-bar request.
            model.titleProject = nil
            let size = NSSize(width: folder ? 1080 : 420, height: 640)
            let content = HomeWorkspaceViews(model: model, work: work, presentation: .projects, width: size.width)
                .notionTokens(model.look.tokens)
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .background(Color(model.look.tokens.work.color()))
            let view = NSHostingView(rootView: content)
            let window = host(view, size: size)
            defer { window.close() }
            let add = "Add repository. Clone from GitHub for \(owner.name) on \(owner.machine)"
            try await a35Until("select the second organization") { a4023Node(view, owner.title) != nil }
            try #require(a4023Node(view, owner.title)?.accessibilityPerformPress?() == true)
            let counts = folder ? "1 folder · 1 active workspace" : "0 active workspaces"
            let summary = "\(owner.machine) · 0 repositories · \(counts)"
            try await a35Until("the requested organization") { a4023Node(view, summary) != nil }
            Attachment.record(try Snapshotter.png(of: view, size: size, scale: 1), named: "a4023-first-\(Int(size.width)).png")
            try #require(app.work.firstRepository(owner, in: model) != nil)
            let button = try #require(a4023Node(view, add) ?? a4023Node(view, "home.organization.addRepository"))
            try #require(button.isAccessibilityEnabled?() == true)
            #expect(a4023Node(view, "home.projects.add") == nil)
            #expect(calls.value.isEmpty)
            try #require(button.accessibilityPerformPress?() == true)
            try await a35Until("the requested login and its repositories") {
                guard case .addProject(let adding) = app.work.sheet else { return false }
                return !adding.repos.isEmpty && !adding.picker.loading
            }
            guard case .addProject(let sheet) = app.work.sheet else { Issue.record("Missing clone sheet"); return }
            #expect(sheet.mode == .clone && sheet.machineID == owner.id.hostID && sheet.organizationID == "o2")
            #expect(sheet.loginID == "l2" && !sheet.loginPicked)
            #expect(calls.value.sorted() == ["folder", "l2"])
            app.work.send(AddProjectAction.selectRepo("studio/calendar"))
            guard case .addProject(let chosen) = app.work.sheet else { Issue.record("Missing repository"); return }
            let request = try #require(chosen.request)
            if folder {
                model.cameForward()
                app.work.send(AddProjectAction.confirm(request))
                #expect(app.work.sheet == nil)
                #expect(calls.value.count == 2)
            } else {
                app.work.send(AddProjectAction.confirm(request))
                try await a35Until("first project confirmation") {
                    guard case .addProject(let added) = app.work.sheet else { return false }
                    return added.added?.projectID == "calendar"
                }
                #expect(calls.value.last == "clone studio/calendar l2 o2")
                app.work.send(AddProjectAction.cancel)
            }
        }
    }
}

@MainActor @Test func a4023_hiddenBusyAmbiguousOrReplacedOrganizationCannotOpenOrStartARead() async throws {
    let calls = Shared<[String]>([])
    try await withFixApp(snapshot: a4023Snapshot(), answer: { a4023Answer($0, calls: calls) }) { app, dock in
        let (model, owner) = try await a4023Open(app, dock)
        let work = app.work
        let target = try #require(work.firstRepository(owner, in: model))
        let id = owner.id.hostID
        let original = try #require(app.hosts[id])
        let index = try #require(original.work.organizations.firstIndex { $0.organizationID == owner.id.organizationID })
        defer { app.hosts[id] = original }
        @MainActor func attempt(_ visible: Bool = true) {
            work.addFirstRepository(target, for: owner, in: model) { visible }
            #expect(work.sheet == nil)
        }
        attempt(false)
        let busy = work.chatSheetIsOpen
        work.chatSheetIsOpen = { true }
        attempt()
        work.chatSheetIsOpen = busy
        app.hosts[id]?.connectionState = .disconnected
        attempt()
        app.hosts[id] = original
        app.hosts[id]?.work.organizations[index].createdMs += 1
        attempt()
        app.hosts[id] = original
        app.hosts[id]?.work.organizations.append(original.work.organizations[index])
        #expect(work.firstRepository(owner, in: model) == nil)
        attempt()
        app.hosts[id] = original
        app.hosts[id]?.work.projects.append(.with { $0.kind = .git; $0.projectID = "new"; $0.organizationID = "o2" })
        attempt()
        app.hosts[id] = original
        work.addFirstRepository(target, for: owner, in: model) { true }
        #expect(work.sheet != nil)
        app.hosts[id]?.work.organizations[index].gitLoginID = "l1"
        try await a35Until("stopped before the first read") { work.sheet == nil }
        #expect(calls.value.isEmpty)
        app.hosts[id] = original
        model.cameForward()
        attempt()
    }
}
