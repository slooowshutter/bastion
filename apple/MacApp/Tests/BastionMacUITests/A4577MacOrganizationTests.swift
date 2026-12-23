import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a4577_organizationButtonsMatchTheChosenMacsRepositoryHeader() async throws {
    let bench = try A2207Bench(A959States())
    bench.model.isFixture = true
    var hosts = Array(bench.hosts.hosts.prefix(2))
    try #require(hosts.count == 2)
    for index in hosts.indices {
        hosts[index].chip.name = index == 0 ? "East" : "West"
        var work = WorkState()
        work.organizations = [.with { $0.organizationID = "studio"; $0.name = "Studio" }]
        work.projects = [.with { $0.projectID = "p-app"; $0.organizationID = "studio"; $0.name = "App"; $0.kind = .git }]
        work.workspaces = [a959Workspace("live", "Active")]
        hosts[index].work = work
    }
    let repeated = BNProject.with { $0.projectID = "dup"; $0.organizationID = "studio"; $0.name = "Duplicate"; $0.kind = .git }
    hosts[0].work.organizations.append(.with { $0.organizationID = "empty"; $0.name = "Empty" })
    hosts[0].work.projects += [
        .with { $0.projectID = "folder"; $0.organizationID = "studio"; $0.name = "Files"; $0.kind = .folder },
        .with { $0.projectID = "other"; $0.organizationID = "studio"; $0.name = "Other"; $0.kind = .UNRECOGNIZED(99) },
        .with { $0.projectID = "chief"; $0.organizationID = "studio"; $0.chief = true; $0.kind = .git },
        repeated, repeated,
    ]
    bench.hosts.hosts = hosts
    let away = NeedsYouMachine(id: hosts[1].chip.id, name: "West", needsUpdate: false, reason: "Away")
    var source = bench.work.source
    source.machines = { [away] }
    let work = NeedsYouWork(model: bench.model, source: source)
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let app: NSObject = NSApplication.shared
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    for width: CGFloat in [420, 1080] {
        let size = NSSize(width: width, height: 680)
        let page = HomeWorkspaceViews(model: bench.model, work: work, presentation: .projects, width: width)
            .notionTokens(bench.model.look.tokens)
            .frame(width: width, height: size.height, alignment: .topLeading)
        let root = NSHostingView(rootView: page)
        let window = host(root, size: size)
        defer { window.close() }

        @MainActor func node(_ label: String) -> AnyObject? {
            root.layoutSubtreeIfNeeded()
            var stack: [AnyObject] = [root]
            while let item = stack.popLast() {
                let value: (() -> Any?)? = item.accessibilityValue
                if item.accessibilityLabel?() == label || value?() as? String == label { return item }
                stack += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }

        @MainActor func summary(_ name: String) throws -> String? {
            let button = try #require(node(name))
            let read: (() -> Any?)? = button.accessibilityValue
            return read?() as? String
        }

        try await a35Until("the organization choices") { node("Studio · West") != nil }
        let east = "1 repository · 1 folder · 1 active workspace"
        let west = "1 repository · 1 active workspace"
        #expect(try summary("Studio · East") == east)
        #expect(try summary("Studio · West") == "Last known · " + west + ", not connected")
        #expect(try summary("Empty · East") == "0 repositories · 0 active workspaces")
        try #require(node("Studio · East")?.accessibilityPerformPress?() == true)
        try await a35Until("the East header") { node("East · " + east) != nil }
        try #require(node("Studio · West")?.accessibilityPerformPress?() == true)
        try await a35Until("the West header") { node("West · " + west) != nil && node("East · " + east) == nil }
        try #require(node("All organizations")?.accessibilityPerformPress?() == true)
        try await a35Until("both Macs") { node("App · West") != nil && node("App · East") != nil }
    }
}
