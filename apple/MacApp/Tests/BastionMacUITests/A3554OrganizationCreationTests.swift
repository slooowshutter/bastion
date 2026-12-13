import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

@MainActor private func a3554Open(_ app: AppModel, _ dock: DockAppHost) async throws -> (DashboardModel, HomeOrganizationTarget, Int) {
    try await a35Until("the host and its two organizations") { app.work.hosts().first?.work.organizations.count == 2 }
    let owner = dock.controller
    owner.attachDashboard()
    let model = try #require(owner.dashboard?.model)
    model.registeredApp = { [weak app] in app }
    model.layout = { .notion }
    owner.showHome(nil)
    model.titleProject = .init(hostID: "rec-box", projectID: "p-o1")
    owner.root.layoutSubtreeIfNeeded()
    let target = try #require(app.work.homeOrganizationTargets(in: model).first)
    let generation = await app.work.connection(target.id)?.chatActionGeneration
    return (model, target, try #require(generation))
}

private func a3554Answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
    guard case .createOrganization(let create) = command.body else { return nil }
    return .organization(.with { $0.organizationID = create.organizationID; $0.name = create.name })
}

@MainActor @Test func a3554_onlyTrimmedValidUniqueNamesCanCreateOnTheChosenMacOnce() async throws {
    let calls = Shared<[BNCreateOrganization]>([])
    try await withFixApp(snapshot: A949AppBench.snapshot(), answer: { command in
        if case .createOrganization(let request) = command.body { calls.change { $0.append(request) } }
        return a3554Answer(command)
    }) { app, dock in
        let (model, target, generation) = try await a3554Open(app, dock)
        let controller = app.work
        let selection = controller.selectedWorkspaceID
        let before = controller.hosts()
        var receipts: [HomeOrganizationReceipt] = []
        @MainActor func create(_ name: String) -> CommandFailure? {
            controller.createHomeOrganization(name, on: target, generation: generation, in: model,
                                              current: { true }, confirmed: { receipts.append($0) })
        }
        for invalid in ["  ", "bad/name", "a\nb"] {
            let error = create(invalid)
            #expect(error?.message == OrganizationForm.Problem.name.message)
        }
        let duplicate = create("  pErSoNaL  ")
        #expect(duplicate?.message.contains("already") == true && calls.value.isEmpty)
        let first = create("  Studio  ")
        let second = create("Studio")
        #expect(first == nil && second != nil)
        try await a35Until("one reply") { controller.creatingHomeOrganization == nil }
        let sent = try #require(calls.value.first)
        #expect(calls.value.count == 1 && sent.name == "Studio" && BastionID.isValid(sent.organizationID))
        let receipt = try #require(receipts.first)
        #expect(receipt.id == OrganizationRef(hostID: target.id, organizationID: sent.organizationID))
        #expect(!receipt.matches(HomeOrganization.make(hosts: before, machines: [])))
        var updated = before
        updated[0].work.organizations.append(.with { $0.organizationID = sent.organizationID; $0.name = "Other" })
        #expect(!receipt.matches(HomeOrganization.make(hosts: updated, machines: [])))
        updated[0].work.organizations[2].name = "Studio"
        #expect(receipt.matches(HomeOrganization.make(hosts: updated, machines: [])))
        #expect(controller.hosts() == before && controller.selectedWorkspaceID == selection && dock.controller.home.isOn)
    }
}

@MainActor @Test func a3554_offlineAmbiguousBusyAndChangedConnectionsCannotSend() async throws {
    let sent = Shared(0)
    try await withFixApp(snapshot: A949AppBench.snapshot(), answer: { command in
        if case .createOrganization = command.body { sent.change { $0 += 1 } }
        return a3554Answer(command)
    }) { app, dock in
        let (model, target, generation) = try await a3554Open(app, dock)
        let work = app.work
        @MainActor func send(_ version: Int) -> CommandFailure? {
            work.createHomeOrganization("Studio", on: target, generation: version, in: model,
                                        current: { true }, confirmed: { _ in Issue.record("Unexpected redirect") })
        }
        let connected = work.isConnected
        work.isConnected = { _ in false }
        let offline = send(generation)
        #expect(work.homeOrganizationTargets(in: model).isEmpty && offline != nil)
        work.isConnected = connected
        let hosts = work.hosts
        work.hosts = { hosts() + hosts() }
        let ambiguous = send(generation)
        #expect(work.homeOrganizationTargets(in: model).isEmpty && ambiguous != nil)
        var copied = try #require(hosts().first)
        copied.chip.id = "second"
        let second = copied
        work.hosts = { hosts() + [second] }
        let connection = work.connection
        work.connection = { _ in connection(target.id) }
        work.isConnected = { _ in true }
        let targets = work.homeOrganizationTargets(in: model)
        #expect(targets.count == 2 && Set(targets.map(\.machine)).count == 2)
        work.hosts = hosts
        work.isConnected = connected
        work.connection = connection
        var notices: [String] = []
        work.notice = { notices.append($0) }
        let stale = send(generation + 1)
        #expect(stale == nil)
        try await a35Until("the stale generation is refused before send") { work.creatingHomeOrganization == nil }
        #expect(notices.count == 1 && sent.value == 0)
        model.titleProject = .init(hostID: target.id, projectID: "p-o2")
        let moved = send(generation)
        #expect(moved != nil && sent.value == 0)
    }
}

@MainActor @Test func a3554_malformedRepliesALateSelectionAndLostDeliveryNeverRetryOrRedirect() async throws {
    try await withA35(answer: a3554Answer) { transport in
        try await withFixApp(snapshot: A949AppBench.snapshot()) { app, dock in
            let work = app.work
            work.connection = { _ in transport.connection }
            let (model, target, generation) = try await a3554Open(app, dock)
            var notices: [String] = []
            work.notice = { notices.append($0) }
            @MainActor func submit(_ name: String) throws {
                let error = work.createHomeOrganization(name, on: target, generation: generation, in: model,
                                                        current: { true }, confirmed: { _ in Issue.record("Unexpected redirect") })
                try #require(error == nil)
            }
            @MainActor func sent() async -> Int {
                await transport.commands { if case .createOrganization(let create) = $0 { create } else { nil } }.count
            }
            await transport.host.set { command in
                guard case .createOrganization(let request) = command.body else { return nil }
                return .organization(.with { $0.name = request.name; $0.organizationID = BastionID.make() })
            }
            try submit("First")
            try await a35Until("a mismatched receipt") { work.creatingHomeOrganization == nil }
            #expect(notices.last?.contains("not confirmed") == true)
            await transport.host.set(answer: a3554Answer)
            await transport.host.hold { if case .createOrganization = $0.body { true } else { false } }
            try submit("Second")
            try await a35Until("the second request is waiting") { await sent() == 2 }
            let before = work.hosts
            let fixed = before()
            var changed = fixed
            changed[0].chip.id = "another-host"
            work.hosts = { [changed] in changed }
            await transport.host.release()
            try await a35Until("the result for the former host") { work.creatingHomeOrganization == nil }
            #expect(notices.last?.contains("created on") == true)
            work.hosts = before
            await transport.host.hold { if case .createOrganization = $0.body { true } else { false } }
            try submit("Third")
            try await a35Until("the third request is waiting") { await sent() == 3 }
            await transport.connection.stop()
            try await a35Until("the unconfirmed result") { work.creatingHomeOrganization == nil }
            let total = await sent()
            #expect(total == 3 && notices.last?.contains("not confirmed") == true)
        }
    }
}

private struct A3554Inline: View {
    @ObservedObject var work: WorkController
    let model: DashboardModel
    let select: @MainActor (OrganizationRef) -> Void

    var body: some View {
        HomeOrganizationCreate(controller: work, model: model,
                               organizations: HomeOrganization.make(hosts: work.hosts(), machines: []), select: select)
            .notionTokens(model.look.tokens)
            .frame(width: HomeOverviewMetrics.wordsMin, alignment: .leading)
            .padding()
            .background(Color(model.look.tokens.work.color()))
    }
}

@MainActor private func a3554Button(_ root: NSView, _ label: String) -> AnyObject? {
    root.layoutSubtreeIfNeeded()
    var pending: [AnyObject] = [root]
    while let node = pending.popLast() {
        if node.accessibilityLabel?() == label { return node }
        pending += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor private func a3554Field(_ root: NSView) -> NSTextField? {
    if let field = root as? NSTextField, field.isEditable { return field }
    for child in root.subviews {
        if let field = a3554Field(child) { return field }
    }
    return nil
}

@MainActor @Test func a3554_inlineFieldCancelsOnEscapeNeverCommitsOnBlurAndSelectsOnlyAfterTheLiveRecord() async throws {
    let calls = Shared<[BNCreateOrganization]>([])
    try await withFixApp(snapshot: A949AppBench.snapshot(), answer: { command in
        if case .createOrganization(let request) = command.body { calls.change { $0.append(request) } }
        return a3554Answer(command)
    }) { app, dock in
        let (model, target, _) = try await a3554Open(app, dock)
        var selected: [OrganizationRef] = []
        let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let application: NSObject = NSApplication.shared
        let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
        _ = application.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
        defer { _ = application.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
        let root = NSHostingView(rootView: A3554Inline(work: app.work, model: model, select: { selected.append($0) }))
        let size = NSSize(width: 300, height: 190)
        let window = host(root, size: size)
        defer { window.close() }

        @MainActor func type(_ word: String) async throws -> NSTextView {
            try await a35Until("the New organization button") { a3554Button(root, "New organization") != nil }
            try #require(a3554Button(root, "New organization")?.accessibilityPerformPress?() == true)
            try await a35Until("the connected target and inline name field") {
                a3554Button(root, "Create")?.isAccessibilityEnabled?() == true && a3554Field(root) != nil
            }
            let field = try #require(a3554Field(root))
            window.makeFirstResponder(field)
            let editor = try #require(field.currentEditor() as? NSTextView)
            editor.insertText(word, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
            return editor
        }

        let empty = try await type("  ")
        empty.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        let escape = try await type("Abandon")
        escape.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        _ = try await type("Studio")
        window.makeFirstResponder(nil)
        root.layoutSubtreeIfNeeded()
        #expect(calls.value.isEmpty && selected.isEmpty)
        Attachment.record(try Snapshotter.png(of: root, size: size, scale: 1), named: "a3554-inline.png")
        try #require(a3554Button(root, "Create")?.accessibilityPerformPress?() == true)
        try await a35Until("the response without the host event") { a3554Button(root, "Close") != nil }
        #expect(selected.isEmpty && calls.value.count == 1)
        let request = try #require(calls.value.first)
        var hosts = app.work.hosts()
        hosts[0].work.organizations.append(.with { $0.name = request.name; $0.organizationID = request.organizationID })
        app.work.hosts = { [hosts] in hosts }
        app.work.objectWillChange.send()
        try await a35Until("the matching host event") { !selected.isEmpty }
        #expect(selected == [OrganizationRef(hostID: target.id, organizationID: request.organizationID)])
        let enter = try await type("Return test")
        enter.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try await a35Until("the Return action") { calls.value.count == 2 && app.work.creatingHomeOrganization == nil }
        #expect(calls.value.last?.name == "Return test" && selected.count == 1)
    }
}
