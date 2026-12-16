import AppKit
import BastionKit
import Combine
import SwiftUI

struct ProjectPromptSource: Equatable {
    let scope: ProjectPreferenceScope
    let target: ProjectPromptTarget
    let title: String
    let originNote: String?
    private let names: [Data]
    private let kind: BNProjectKind

    @MainActor init?(_ ref: ProjectSettingsRef, in model: SettingsModel) {
        guard model.page == .projects, model.query.isEmpty, !model.confirmingRestore,
              let app = model.app, app.work.settingsProject == ref else { return nil }
        self.init(ref, app: app)
    }

    /// The dock can check for this section without changing the Settings picker.
    @MainActor init?(_ ref: ProjectSettingsRef, app: AppModel) {
        guard app.pairing.protocolVersion(ofHost: ref.hostID) == Limits.protocolVersion,
              let scope = ProjectPreferenceScope(ref, app: app), scope.machine.record.deviceID != "cli",
              BastionID.isValid(scope.machine.welcome),
              app.hosts.values.count(where: { $0.welcomeHostID == scope.machine.welcome }) == 1,
              let project = app.work.settingsHost(of: ref)?.project,
              let target = ProjectPromptTarget(project: project, organization: scope.organization) else { return nil }
        let labels = [project.name, scope.organization.name, scope.machine.record.name]
        guard labels.allSatisfy({ name in
            !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !ToolCallText.sensitive(name)
                && !name.unicodeScalars.contains {
                    $0.properties.isBidiControl || [.control, .lineSeparator, .paragraphSeparator].contains($0.properties.generalCategory)
                }
        }) else { return nil }
        self.scope = scope
        self.target = target
        kind = project.kind
        originNote = project.kind == .git && project.originURL.isEmpty
            ? "If this project has a local Git remote, the Mac hides its path. Bastion can’t verify that remote to load or save a prompt."
            : nil
        names = labels.map { Data($0.utf8) }
        var display = labels
        if app.hosts[ref.hostID]?.work.projects.contains(where: {
            $0.projectID != ref.projectID && $0.name == project.name
        }) == true { display[0] += " (\(project.projectID))" }
        if app.hosts.contains(where: { $0.key != ref.hostID && $0.value.record.name == scope.machine.record.name }) {
            display[2] += " (\(scope.machine.welcome))"
        }
        title = display.joined(separator: " · ")
    }
}

/// The revision and connection that supplied the editor must also accept the write and its readback.
@MainActor
final class ProjectPromptEditor: ObservableObject {
    enum Phase: Equatable {
        case idle, loading, editing, review(clear: Bool), saving
    }

    @Published private(set) var phase = Phase.idle
    @Published private(set) var draft = ""
    @Published private(set) var unverified: String?
    @Published private(set) var message: String?
    private(set) var source: ProjectPromptSource?
    private(set) var visit = UUID()
    private(set) var saved: BNProjectPrompt?
    private var generation: Int?
    private var pending: Task<Void, Never>?
    private weak var model: SettingsModel?
    private let visible: @MainActor (SettingsModel) -> Bool

    init(visible: @escaping @MainActor (SettingsModel) -> Bool = { model in
        guard let window = NSApp?.windows.first(where: { ($0.windowController as? SettingsWindowController)?.model === model })
        else { return false }
        return window.isVisible && !window.isMiniaturized && NSApp?.isHidden != true
    }) {
        self.visible = visible
    }

    func show(_ source: ProjectPromptSource, in model: SettingsModel) {
        self.model = model
        self.source = source
        reset()
    }

    func reset(_ notice: String? = nil) {
        unverified = nil
        generation = nil
        retireRevision(notice)
    }

    // A rejected revision can no longer authorize an edit. Keep the owner's
    // text apart from the next read so it never replaces someone else's work.
    private func retireRevision(_ notice: String? = nil) {
        pending?.cancel()
        pending = nil
        saved = nil
        visit = UUID()
        draft = ""
        phase = .idle
        message = notice
    }

    func revalidate() {
        guard let model, let source else { return }
        if !visible(model) || ProjectPromptSource(source.scope.ref, in: model) != source { reset() }
    }

    private func current(_ id: UUID) -> Bool {
        guard visit == id, source != nil, model != nil else { return false }
        revalidate()
        return id == visit
    }

    var canLoad: Bool {
        phase == .idle || (phase == .editing && saved?.text.utf8.elementsEqual(draft.utf8) == true)
    }

    func load(_ id: UUID) {
        guard current(id), let source, canLoad else { return }
        retireRevision()
        phase = .loading
        let mac = source.scope.machine
        pending = Task { [weak self, visit] in
            let generation = await mac.connection.chatActionGeneration
            guard let self, self.current(visit) else { return }
            guard let generation else { reset("Reconnect to the Mac and load the prompt again."); return }
            guard self.generation == nil || self.generation == generation else {
                reset("The connection changed. Load the prompt again.")
                return
            }
            do {
                let prompt = try await mac.connection.readProjectPrompt(source.target, generation: generation, expectedHostID: mac.welcome)
                guard current(visit) else { return }
                self.generation = generation
                apply(prompt, message: prompt.text.isEmpty ? "No project prompt." : nil)
            } catch {
                let live = await mac.connection.chatActionGeneration
                guard current(visit) else { return }
                if live == generation { retireRevision("Couldn’t load the prompt. Check the Mac and its version, then load again.") }
                else { reset("The connection changed. Load the prompt again.") }
            }
        }
    }

    private func apply(_ prompt: BNProjectPrompt, message: String?) {
        pending = nil
        saved = prompt
        visit = UUID()
        phase = .editing
        draft = prompt.text
        self.message = message
    }

    func edit(_ text: String, visit id: UUID) {
        guard current(id), phase == .editing else { return }
        draft = text
        message = nil
    }

    var canSave: Bool {
        !draft.isEmpty && ProjectPromptTarget.accepts(draft) && saved?.text.utf8.elementsEqual(draft.utf8) == false
    }

    func review(clear: Bool, visit id: UUID) {
        guard current(id), phase == .editing, clear ? saved?.text.isEmpty == false : canSave else { return }
        visit = UUID()
        phase = .review(clear: clear)
        message = nil
    }

    func cancel(_ id: UUID) {
        guard current(id), case .review = phase else { return }
        visit = UUID()
        phase = .editing
    }

    func confirm(_ id: UUID) {
        guard current(id), case .review(let clear) = phase, let saved, let source, let generation else { return }
        let text = clear ? "" : draft
        let mac = source.scope.machine
        visit = UUID()
        phase = .saving
        pending = Task { [weak self, visit] in
            guard let self, self.current(visit) else { return }
            do {
                try await mac.connection.setProjectPrompt(source.target, replacing: saved, text: text,
                                                          generation: generation, expectedHostID: mac.welcome)
                guard current(visit) else { return }
                let fresh = try await mac.connection.readProjectPrompt(source.target, generation: generation, expectedHostID: mac.welcome)
                guard current(visit) else { return }
                guard !fresh.revision.isEmpty, fresh.revision != saved.revision, fresh.text.utf8.elementsEqual(text.utf8)
                else { uncertain(); return }
                unverified = nil
                apply(fresh, message: clear ? "Project prompt cleared." : "Project prompt saved.")
            } catch {
                let live = await mac.connection.chatActionGeneration
                guard current(visit) else { return }
                if live == generation { uncertain() }
                else { reset("The connection changed. Load the prompt again.") }
            }
        }
    }

    private func uncertain() {
        if !draft.isEmpty, saved?.text.utf8.elementsEqual(draft.utf8) == false { unverified = draft }
        retireRevision("Couldn’t verify the change. Load the prompt again before editing.")
    }
}

struct ProjectPromptSection: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var work: WorkController
    let source: ProjectPromptSource
    @StateObject private var editor = ProjectPromptEditor()

    var body: some View {
        let tokens = model.tokens
        let id = editor.visit
        VStack(alignment: .leading, spacing: SettingsMetrics.rowPadding) {
            SettingsHeading(title: "Project prompt", tokens: tokens) {
                if editor.phase == .idle || editor.phase == .editing {
                    AccountButton(id: "project.prompt.load", title: editor.saved == nil ? "Load" : "Reload",
                                  enabled: editor.canLoad,
                                  tokens: tokens) { editor.load(id) }
                }
            }
            Text(verbatim: source.title).text(tokens, SettingsMetrics.labelFont).foregroundStyle(Color(tokens.text))
                .fixedSize(horizontal: false, vertical: true)
            Text("Agents get these instructions when they start a session for this project. Running sessions keep their current instructions. Leave secrets out.")
                .text(tokens, SettingsMetrics.descriptionFont).foregroundStyle(Color(tokens.soft))
                .fixedSize(horizontal: false, vertical: true)
            if let note = source.originNote {
                Text(verbatim: note).text(tokens, SettingsMetrics.descriptionFont).foregroundStyle(Color(tokens.soft))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if editor.source == source {
                if let text = editor.unverified {
                    Text("Unverified draft · Copy any text you need before leaving this project.")
                        .text(tokens, SettingsMetrics.noteFont).foregroundStyle(Color(tokens.soft))
                        .fixedSize(horizontal: false, vertical: true)
                    ScrollView {
                        Text(verbatim: text).textSelection(.enabled)
                            .font(tokens.mono(SettingsMetrics.labelFont))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxHeight: SettingsMetrics.side)
                    .accessibilityIdentifier("project.prompt.unverified")
                }
                switch editor.phase {
                case .idle: EmptyView()
                case .loading: Text("Loading project prompt…")
                case .saving: Text("Checking the saved prompt…")
                case .editing: edit(id, tokens)
                case .review(let clear): review(id, tokens, clear: clear)
                }
                if let message = editor.message {
                    Text(verbatim: message).text(tokens, SettingsMetrics.noteFont).foregroundStyle(Color(tokens.soft))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .projectDraft(in: work, dirty: !editor.canLoad || editor.unverified != nil)
        .onAppear { editor.show(source, in: model) }
        .onChange(of: source) { _, next in editor.show(next, in: model) }
        .onDisappear { editor.reset() }
        .onReceive(work.objectWillChange) { editor.revalidate() }
        .onReceive(model.$page.dropFirst()) { _ in editor.reset() }
        .onReceive(model.$query) { if !$0.isEmpty { editor.reset() } }
        .onReceive(model.$confirmingRestore) { if $0 { editor.reset() } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willHideNotification)) { _ in editor.reset() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)) { _ in editor.revalidate() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didMiniaturizeNotification)) { _ in editor.revalidate() }
        .background(AccountWindowWatcher { editor.reset() })
    }

    @ViewBuilder private func edit(_ id: UUID, _ tokens: StyleTokens) -> some View {
        TextEditor(text: Binding(get: { editor.draft }, set: { editor.edit($0, visit: id) }))
            .font(tokens.mono(SettingsMetrics.labelFont))
            .foregroundStyle(Color(tokens.text))
            .scrollContentBackground(.hidden)
            .autocorrectionDisabled()
            .padding(SettingsMetrics.descriptionGap)
            .frame(height: SettingsMetrics.side)
            .background(RoundedRectangle(cornerRadius: SettingsMetrics.menuRadius).fill(tokens.tintShade))
            .accessibilityLabel("Project instructions")
            .accessibilityIdentifier("project.prompt.editor")
            .id(id)
        if !editor.draft.isEmpty && !ProjectPromptTarget.accepts(editor.draft) {
            Text("Enter plain text up to \(Limits.subagentPromptMaxBytes) UTF-8 bytes, without hidden controls.")
                .text(tokens, SettingsMetrics.descriptionFont).foregroundStyle(Color(tokens.soft))
        }
        HStack(spacing: SettingsMetrics.buttonSpacing) {
            AccountButton(id: "project.prompt.save", title: "Save…", enabled: editor.canSave, tokens: tokens) {
                editor.review(clear: false, visit: id)
            }
            AccountButton(id: "project.prompt.clear", title: "Clear…", look: .destructive,
                          enabled: editor.saved?.text.isEmpty == false, tokens: tokens) {
                editor.review(clear: true, visit: id)
            }
        }
    }

    @ViewBuilder private func review(_ id: UUID, _ tokens: StyleTokens, clear: Bool) -> some View {
        Text(clear ? "Clear these saved instructions?" : "Save these instructions?")
            .text(tokens, SettingsMetrics.labelFont, .medium)
        ScrollView {
            Text(verbatim: clear ? editor.saved?.text ?? "" : editor.draft)
                .font(tokens.mono(SettingsMetrics.labelFont))
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxHeight: SettingsMetrics.side)
        .accessibilityIdentifier("project.prompt.review")
        HStack(spacing: SettingsMetrics.buttonSpacing) {
            AccountButton(id: "project.prompt.cancel", title: "Cancel", tokens: tokens) { editor.cancel(id) }
            AccountButton(id: "project.prompt.confirm", title: clear ? "Clear" : "Save",
                          look: clear ? .destructive : .normal, tokens: tokens) { editor.confirm(id) }
        }
    }
}
