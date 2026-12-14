import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a4042_summaryOpensOnlyTheCurrentProjectsExactSetting() async throws {
    let owner = BastionID.make()
    let project = BastionID.make()
    let workspace = BastionID.make()
    let other = BastionID.make()
    let source = BNHostSnapshot.with { state in
        state.organizations = [.with { $0.organizationID = owner; $0.name = "Studio"; $0.createdMs = 1 }]
        state.projects = [other, project].map { id in
            .with {
                $0.projectID = id; $0.organizationID = owner; $0.name = "Calendar"; $0.kind = .git
                $0.createdMs = 3; $0.folderName = "calendar-client"; $0.settings.setupCommand = "local setup"
                $0.settings.baseBranch = "develop"; $0.branchPrefix = "team"
            }
        }
        state.workspaces = [.with {
            $0.workspaceID = workspace; $0.projectID = project; $0.createdMs = 7; $0.state = .ready
            $0.name = "January"
        }]
    }
    let writes = Shared(0)
    try await withFixApp(snapshot: source, answer: { command in
        if case .updateProject = command.body { writes.change { $0 += 1 } }
        return nil
    }) { app, dock in
        let hostID = "rec-box"
        try await a35Until("the test workspace") { app.hosts[hostID]?.work.workspaces.first?.workspaceID == workspace }
        app.work.show(workspaceID: workspace, onHost: hostID)
        dock.controller.home.leave()
        let panel = DockProjectSettings()
        let style = StyleModel(defaults: MemoryDefaults())
        let before = ProjectSettingsRef(hostID: hostID, projectID: other)
        let expected = ProjectSettingsRef(hostID: hostID, projectID: project)
        app.work.send(ProjectSettingsAction.choose(hostID: hostID, projectID: other))
        panel.registeredApp = { [weak app] in app }
        var opened = [String]()
        panel.openField = { [weak app] row in
            #expect(app?.work.settingsProject == expected)
            opened.append(row)
        }
        let application: NSObject = NSApplication.shared
        let field = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let prior = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: field)?.takeUnretainedValue() as? Bool ?? false
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        _ = application.perform(set, with: NSNumber(value: true), with: field)
        defer { _ = application.perform(set, with: NSNumber(value: prior), with: field) }
        let size = NSSize(width: 336, height: 610)
        let window = host(panel.view, size: size)
        defer { window.close() }

        @MainActor func element(_ id: String) -> AnyObject? {
            panel.view.layoutSubtreeIfNeeded()
            var nodes = [panel.view as AnyObject]
            var seen = Set<ObjectIdentifier>()
            while let node = nodes.popLast() {
                guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
                if node.accessibilityIdentifier?() == id { return node }
                nodes += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }

        panel.refresh(work: app.work, chat: app.chat, style: style)
        try await a35Until("the project folder in the heading") { element("dock.project.folder") != nil }
        #expect(app.work.settingsProject == before && opened.isEmpty)
        let folder = try #require(element("dock.project.folder"))
        let value: (() -> Any?)? = folder.accessibilityValue
        let text = (value?() as? String) ?? folder.accessibilityLabel?()
        #expect(text?.contains("calendar-client") == true)
        Attachment.record(try Snapshotter.png(of: panel.view, size: size, scale: 1), named: "a4042-project.png")
        let rows: [ProjectsRow] = [.baseBranch, .branchPrefix, .copyList, .sharedFolders, .setupCommand, .approveSetup, .rebuildable]
        for (index, row) in rows.enumerated() {
            if row == .setupCommand {
                panel.choose(.scripts)
                window.setContentSize(NSSize(width: 720, height: 610))
            }
            let target = "dock.project.field." + row.id
            let action = try #require(element(target))
            #expect(action.accessibilityPerformPress?() == true)
            #expect(opened == rows.prefix(index + 1).map(\.id))
        }
        let last = try #require(element("dock.project.field." + ProjectsRow.setupCommand.id))
        app.work.send(ProjectSettingsAction.choose(hostID: hostID, projectID: other))
        panel.registeredApp = { nil }
        _ = last.accessibilityPerformPress?()
        #expect(app.work.settingsProject == before && opened.count == rows.count)
        panel.registeredApp = { [weak app] in app }
        let original = try #require(app.hosts[hostID])
        app.hosts[hostID]?.connectionState = .disconnected
        _ = last.accessibilityPerformPress?()
        #expect(app.work.settingsProject == before && opened.count == rows.count)
        app.hosts[hostID] = original
        let index = try #require(app.hosts[hostID]?.work.projects.firstIndex { $0.projectID == project })
        app.hosts[hostID]?.work.projects[index].settingsSource = .fileBroken
        #expect(app.work.selected?.project?.settingsSource == .fileBroken)
        _ = last.accessibilityPerformPress?()
        panel.refresh(work: app.work, chat: app.chat, style: style)
        #expect(element("dock.project.field." + ProjectsRow.setupCommand.id) == nil)
        #expect(app.work.settingsProject == before && opened.count == rows.count)
        #expect(writes.value == 0)
    }
}
