import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a3773_eachSymbolRendersDistinctPixelsAndEveryColorSurvivesAsASquarePNG() throws {
    #expect(SidebarMetrics.iconColors == ProjectFace.colors)
    #expect(groupSymbols.count == 30)
    let color = try #require(ProjectFace.colors.first)
    @MainActor func picture(_ name: String, _ ink: UInt32) throws -> Data {
        let data = try #require(ProjectSymbol(name: name, color: ink).image())
        let image = try #require(NSBitmapImageRep(data: data))
        #expect(image.pixelsWide == image.pixelsHigh)
        #expect(Limits.projectIconSides.contains(image.pixelsWide))
        #expect(data.count <= Limits.projectIconMaxBytes)
        #expect(data.prefix(8) == Data([137, 80, 78, 71, 13, 10, 26, 10]))
        return data
    }
    let pictures = try groupSymbols.map { try picture($0, color) }
    #expect(Set(pictures).count == groupSymbols.count)
    let colors = try ProjectFace.colors.map { try picture("heart", $0) }
    #expect(Set(colors).count == ProjectFace.colors.count)
    #expect(ProjectSymbol(name: "not-an-option", color: color).image() == nil)
    #expect(ProjectSymbol(name: "heart", color: 0).image() == nil)
}

private struct A3773Host: Sendable {
    let writes = Shared<[BNSetProjectIcon]>([])
    let refusing = Shared(false)
    let ref = ProjectSettingsRef(hostID: "rec-box", projectID: BastionID.make())
    let other = BastionID.make()
    let owner = BastionID.make()

    var project: BNProject {
        .with {
            $0.projectID = ref.projectID
            $0.organizationID = owner
            $0.name = "Journal"
            $0.kind = .git
            $0.createdMs = 100
            $0.icon.pick = "letter"
        }
    }

    var snapshot: BNHostSnapshot {
        var next = project
        next.projectID = other
        next.name = "Scores"
        return .with {
            $0.projects = [project, next]
            $0.organizations = [.with { $0.organizationID = owner; $0.name = "Studio" }]
        }
    }

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        switch command.body {
        case .listProjectIcons(let query):
            return .projectIcons(.with { $0.projectID = query.projectID })
        case .setProjectIcon(let value):
            writes.change { $0.append(value) }
            if refusing.value { return a35Error(.limitExceeded, "Icon storage is full") }
            var saved = project
            saved.icon.pick = value.pick
            saved.icon.source = value.source
            saved.icon.image = value.image
            return .project(saved)
        default: return nil
        }
    }
}

@MainActor private func a3773Settings(
    _ run: @MainActor (A3773Host, AppModel, SettingsWindowController) async throws -> Void
) async throws {
    let source = A3773Host()
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let kit: NSObject = NSApplication.shared
    let previous = kit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = kit.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = kit.perform(set, with: NSNumber(value: previous), with: key) }

    try await withFixApp(snapshot: source.snapshot, answer: { source.answer($0) }) { app, _ in
        try await a923Until("the live project") { app.work.settingsProject == source.ref }
        let controller = SettingsWindowController(style: StyleModel(defaults: MemoryDefaults()), drawsLights: true)
        defer { controller.window?.close() }
        controller.model.app = app
        controller.model.show(page: .projects, row: nil)
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        try await run(source, app, controller)
    }
}

@MainActor @Test func a3773_aGlyphUsesTheRealIconCommandAndColorFollowsOnlyTheConfirmedPicture() async throws {
    try await a3773Settings { host, app, controller in
        let view = try #require(controller.window?.contentView)
        @MainActor func node(_ word: String) -> AnyObject? {
            view.layoutSubtreeIfNeeded()
            var nodes: [AnyObject] = [view]
            var seen = Set<ObjectIdentifier>()
            while let element = nodes.popLast() {
                guard seen.insert(ObjectIdentifier(element)).inserted else { continue }
                if element.accessibilityIdentifier?() == "project.icon." + word ||
                    element.accessibilityLabel?() == word { return element }
                nodes += ((element.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        @MainActor func press(_ name: String) async throws {
            try await a923Until("enabled " + name) { node(name)?.isAccessibilityEnabled?() == true }
            try #require(node(name)?.accessibilityPerformPress?() == true)
        }
        @MainActor func selected(_ name: String) -> Bool {
            let value: (() -> Any?)? = node(name)?.accessibilityValue
            return value?() as? String == "Selected" || node(name)?.isAccessibilitySelected?() == true
        }
        @MainActor func publish(_ image: Data) {
            var icon = BNProjectIcon()
            icon.pick = "upload"
            icon.source = "upload"
            icon.image = image
            app.hosts[host.ref.hostID]?.work.projects[0].icon = icon
            app.work.render()
        }
        try await press("color.Blue")
        try await a923Until("the selected color") { selected("color.Blue") }
        #expect(host.writes.value.isEmpty)
        for option in SidebarGroupLook.icons { #expect(node("symbol." + option.1) != nil) }
        for entry in SidebarMetrics.namedColors { #expect(node("color." + entry.name) != nil) }
        try await press("symbol.heart")
        try await a923Until("one upload") { host.writes.value.count == 1 }
        let first = try #require(host.writes.value.first)
        #expect(first.projectID == host.ref.projectID && first.pick == "upload" && first.source == "upload" && !first.looked)
        #expect(!selected("symbol.heart"))
        publish(first.image)
        // At once: the pictures are one table for the whole process, and another test can replace it during a wait.
        #expect(ProjectFaces.face(of: host.ref.projectID) == .image(first.image))
        try await a923Until("the confirmed symbol") { selected("symbol.heart") && selected("color.Blue") }
        try await press("color.Green")
        try await a923Until("a recolored heart") { host.writes.value.count == 2 }
        let second = try #require(host.writes.value.last)
        #expect(second.image != first.image && second.projectID == first.projectID)
        publish(second.image)
        try await a923Until("a confirmed new color") { selected("symbol.heart") && selected("color.Green") }
        for width in [SettingsMetrics.width, 720] {
            let data = try controller.picture(size: NSSize(width: width, height: 1100))
            Attachment.record(data, named: "a3773-project-\(Int(width)).png")
        }
        publish(first.image)
        try await a923Until("no inference from the previous picture") { !selected("symbol.heart") }
        try await press("color.Red")
        try await a923Until("a new tentative color") { selected("color.Red") }
        #expect(host.writes.value.count == 2)
        try await press("Reset")
        try await a923Until("the existing reset") { host.writes.value.count == 3 }
        let reset = try #require(host.writes.value.last)
        #expect(reset.pick.isEmpty && reset.source.isEmpty && reset.image.isEmpty && !reset.looked)
    }
}

@MainActor @Test func a3773_staleDetachedBusyOrRefusedPicksDoNotAdvanceTheSelection() async throws {
    try await a3773Settings { host, app, controller in
        let ref = host.ref
        let model = ProjectIconBlockModel(ref: ref, run: app.work.runIcon(_:onHost:))
        let target = try #require(ProjectSymbolTarget(ref, in: controller.model))
        let current = await target.mac.connection.chatActionGeneration
        let generation = try #require(current)
        let symbol = ProjectSymbol(name: "book", color: try #require(ProjectFace.colors.first))
        let visit = model.symbolVisit
        @MainActor func press() {
            model.pickSymbol(symbol, in: host.project, target: target, generation: generation, visit: visit)
        }
        press()
        #expect(!model.saving)
        model.ground = controller.window?.contentView
        let original = try #require(app.hosts[ref.hostID])
        app.hosts[ref.hostID]?.connectionState = .disconnected
        press()
        #expect(!model.saving)
        app.hosts[ref.hostID] = original
        app.hosts[ref.hostID]?.work.projects[0].createdMs += 1
        press()
        #expect(!model.saving)
        app.hosts[ref.hostID] = original
        app.work.send(ProjectSettingsAction.choose(hostID: ref.hostID, projectID: host.other))
        press()
        #expect(!model.saving && host.writes.value.isEmpty)
        app.work.send(ProjectSettingsAction.choose(hostID: ref.hostID, projectID: ref.projectID))
        host.refusing.value = true
        press()
        try #require(model.saving)
        press()
        try await a923Until("the host refusal") { !model.saving }
        #expect(host.writes.value.count == 1 && model.problem == "Icon storage is full" && model.receipt == nil)
        model.endSymbolVisit()
        press()
        #expect(host.writes.value.count == 1 && !model.saving)
    }
}

@MainActor @Test func a3773_aFileBeingReadKeepsPriorityOverAGlyphClick() async throws {
    try await a3773Settings { host, app, controller in
        let target = try #require(ProjectSymbolTarget(host.ref, in: controller.model))
        let current = await target.mac.connection.chatActionGeneration
        let generation = try #require(current)
        let icon = foundIcon("logo.svg", .logo, "svg")
        let files = IconHost()
        files.files[icon.path] = iconSVG()
        var resume: CheckedContinuation<Void, Never>?
        let model = ProjectIconBlockModel(ref: host.ref) { body, id in
            if case .readProjectIconFile = body {
                await withCheckedContinuation { resume = $0 }
            }
            return await files.run(body, id)
        }
        model.ground = controller.window?.contentView
        let task = Task { await model.pick(icon) }
        try await a923Until("a file being prepared") { resume != nil }
        let symbol = ProjectSymbol(name: "heart", color: try #require(ProjectFace.colors.first))
        model.pickSymbol(symbol, in: host.project, target: target, generation: generation, visit: model.symbolVisit)
        #expect(!model.saving && !model.pickerAvailable)
        resume?.resume()
        await task.value
        #expect(model.pickerAvailable && files.sets.map(\.pick) == [icon.path])
        #expect(app.work.settingsProject == host.ref)
    }
}
