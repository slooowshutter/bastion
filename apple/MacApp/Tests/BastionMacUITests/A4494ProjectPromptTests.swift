import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Suite(.serialized)
struct A4494ProjectPromptTests {
    private let mac = A3997Fixture(kind: "string")
    private let ref = ProjectSettingsRef(hostID: "studio", projectID: BastionID.make())
    private let stored = Shared(BNProjectPrompt())
    private let visible = Shared(true)

    private func commands() async -> [String] {
        await mac.wire.commands.compactMap {
            switch $0.command.body {
            case .readProjectPrompt: "load"
            case .setProjectPrompt: "save"
            case .updateProject: "ordinary project change"
            default: nil
            }
        }
    }

    private func withProject(
        _ test: @MainActor (AppModel, A927Window, ProjectPromptEditor) async throws -> Void
    ) async throws {
        let mac = mac, stored = stored, ref = ref, visible = visible
        await mac.wire.set { command in
            switch command.body {
            case .readProjectPrompt(let read):
                var current = stored.value
                current.target = read
                return .projectPrompt(current)
            case .setProjectPrompt(let change):
                guard change.expectedRevision == stored.value.revision else {
                    return .error(.with { $0.code = .failedPrecondition; $0.message = "fixture refusal" })
                }
                stored.value = .with {
                    $0.target = change.target
                    $0.text = change.text
                    $0.revision = BastionID.make()
                }
                return .done(BNDone())
            default: return nil
            }
        }
        try await withFixApp { app, _ in
            app.dialer = { _ in mac }
            var record = try #require(app.hosts["rec-box"]?.record)
            record.id = ref.hostID
            record.name = "Studio Mac"
            record.firstHostID = mac.hostID
            try await app.addHost(record)
            try await a35Until("current transport") {
                app.hosts[ref.hostID]?.state.epoch != nil && LiveMachineTarget.resolve(ref.hostID, in: app)?.welcome == mac.hostID
            }
            var host = try #require(app.hosts[ref.hostID])
            let org = BastionID.make()
            host.work.organizations = [.with { $0.organizationID = org; $0.name = "Studio"; $0.createdMs = 1 }]
            host.work.projects = [ref.projectID, BastionID.make()].map { id in
                BNProject.with {
                    $0.projectID = id; $0.organizationID = org; $0.name = "Alpine"; $0.createdMs = 2
                    $0.kind = id == ref.projectID ? .git : .folder
                    if $0.kind == .git { $0.originURL = "https://github.com/studio/alpine.git" }
                }
            }
            app.hosts[ref.hostID] = host
            app.work.send(ProjectSettingsAction.choose(hostID: ref.hostID, projectID: ref.projectID))
            let window = try A927Window(source: nil, app: app)
            defer { window.finish() }
            let source = try #require(ProjectPromptSource(ref, in: window.model))
            #expect(source.title == "Alpine (\(ref.projectID)) · Studio · Studio Mac")
            let editor = ProjectPromptEditor { _ in visible.value }
            editor.show(source, in: window.model)
            defer { editor.reset() }
            try await test(app, window, editor)
        }
    }

    private func load(_ editor: ProjectPromptEditor) async throws {
        editor.load(editor.visit)
        try await a35Until("explicit checked prompt") { editor.phase == .editing }
    }

    @Test func a4494_explicitLoadReviewAndReadbackForSaveAndClear() async throws {
        try await withProject { _, window, editor in
            window.controller.window?.setContentSize(NSSize(width: 710, height: 530))
            window.layout()
            let root = try window.root
            let loadButton = try #require(find(root, "project.prompt.load") as? NSButton)
            #expect(loadButton.frame.width > 0 && loadButton.window?.isVisible == false)
            loadButton.performClick(nil)
            window.layout()
            #expect(find(root, "project.prompt.save") == nil)
            #expect(await commands().isEmpty)

            try await load(editor)
            #expect(editor.saved?.text == "")
            let text = "  Use pnpm.\n\tAsk before migrations.  "
            editor.edit(text, visit: editor.visit)
            editor.review(clear: false, visit: editor.visit)
            let first = editor.visit
            editor.cancel(first)
            editor.confirm(first)
            #expect(editor.phase == .editing && editor.draft == text)
            #expect(await commands() == ["load"])
            editor.review(clear: false, visit: editor.visit)
            let review = editor.visit
            editor.edit("ignored during review", visit: review)
            editor.confirm(review)
            editor.confirm(review)
            try await a35Until("exact readback") { editor.message == "Project prompt saved." }
            #expect(editor.saved?.text.utf8.elementsEqual(text.utf8) == true)
            #expect(stored.value.text.utf8.elementsEqual(text.utf8))
            #expect(!editor.canSave)
            let revision = stored.value.revision
            editor.review(clear: true, visit: editor.visit)
            editor.confirm(editor.visit)
            try await a35Until("verified empty prompt") { editor.message == "Project prompt cleared." }
            #expect(stored.value.revision != revision && editor.draft.isEmpty)
            #expect(await commands() == ["load", "save", "load", "save", "load"])
        }
    }

    @Test func a4494_competingEditOrWrongReadbackNeedsExplicitReload() async throws {
        try await withProject { _, _, editor in
            try await load(editor)
            editor.edit("New text", visit: editor.visit)
            let editing = editor.visit
            editor.load(editing)
            #expect(editor.visit == editing && editor.draft == "New text" && !editor.canLoad)
            editor.review(clear: false, visit: editor.visit)
            stored.value = .with { $0.revision = BastionID.make(); $0.text = "Competing edit" }
            editor.confirm(editor.visit)
            try await a35Until("conflict") { editor.phase == .idle }
            #expect(editor.saved == nil && editor.draft.isEmpty)
            #expect(editor.unverified == "New text" && editor.canLoad && !editor.canSave)
            #expect(stored.value.text == "Competing edit")
            #expect(await commands() == ["load", "save"])

            try await load(editor)
            #expect(editor.draft == "Competing edit" && editor.unverified == "New text")
            editor.edit("caf\u{e9}", visit: editor.visit)
            editor.review(clear: false, visit: editor.visit)
            await mac.wire.hold { if case .readProjectPrompt = $0.body { true } else { false } }
            editor.confirm(editor.visit)
            try await a35Until("verification read") { await commands().count == 5 }
            #expect(editor.phase == .saving && editor.message == nil)
            stored.change { $0.text = "cafe\u{301}" }
            await mac.wire.release()
            try await a35Until("mismatched bytes") { editor.phase == .idle }
            #expect(editor.message?.contains("Load") == true)
            #expect(editor.saved == nil && editor.draft.isEmpty)
            #expect(await commands().count == 5)
            #expect(editor.unverified?.utf8.elementsEqual("caf\u{e9}".utf8) == true)
            visible.value = false
            editor.revalidate()
            #expect(editor.unverified == nil)
        }
    }

    @Test func a4494_onlyEmptyGitOriginsExplainHiddenLocalRemotes() async throws {
        try await withProject { app, window, editor in
            #expect(editor.source?.originNote == nil)
            var host = try #require(app.hosts[ref.hostID])
            host.work.projects[0].originURL = ""
            app.hosts[ref.hostID] = host
            let empty = try #require(ProjectPromptSource(ref, in: window.model))
            #expect(empty.originNote?.contains("local Git remote") == true)
            let folder = ProjectSettingsRef(hostID: ref.hostID, projectID: host.work.projects[1].projectID)
            app.work.send(ProjectSettingsAction.choose(hostID: folder.hostID, projectID: folder.projectID))
            let local = try #require(ProjectPromptSource(folder, in: window.model))
            #expect(local.originNote == nil)
            #expect(await commands().isEmpty)
        }
    }

    @Test func a4494_hiddenStaleReplacedAndDisconnectedSourcesRetireTheDraft() async throws {
        try await withProject { app, window, editor in
            let original = try #require(app.hosts[ref.hostID])
            let other = ProjectSettingsRef(hostID: ref.hostID, projectID: original.work.projects[1].projectID)
            try await load(editor)
            editor.edit("Scoped", visit: editor.visit)
            editor.review(clear: false, visit: editor.visit)
            let old = editor.visit
            app.work.send(ProjectSettingsAction.choose(hostID: other.hostID, projectID: other.projectID))
            editor.revalidate()
            #expect(ProjectPromptSource(other, in: window.model) != nil)
            app.work.send(ProjectSettingsAction.choose(hostID: ref.hostID, projectID: ref.projectID))
            editor.confirm(old)
            #expect(editor.draft.isEmpty && editor.saved == nil)
            for change: (inout AppModel.Host) -> Void in [
                { $0.record.deviceID = BastionID.make() }, { $0.work.projects[0].createdMs += 1 },
                { $0.work.projects[0].originURL += "/" }, { $0.work.organizations[0].createdMs += 1 },
                { $0.record.name = "Replacement" }, { $0.connectionState = .disconnected }
            ] {
                try await load(editor)
                editor.edit("Scoped", visit: editor.visit)
                editor.review(clear: false, visit: editor.visit)
                var changed = original
                change(&changed)
                app.hosts[ref.hostID] = changed
                editor.confirm(editor.visit)
                #expect(editor.phase == .idle && editor.saved == nil && editor.draft.isEmpty)
                app.hosts[ref.hostID] = original
            }
            await mac.wire.hold { if case .readProjectPrompt = $0.body { true } else { false } }
            editor.load(editor.visit)
            try await a35Until("held load") { await commands().count == 8 }
            visible.value = false
            editor.revalidate()
            visible.value = true
            await mac.wire.release()
            try await load(editor)
            #expect(editor.draft.isEmpty && editor.phase == .editing)
            let sent = await commands()
            #expect(sent.allSatisfy { $0 == "load" })
        }
    }
}
