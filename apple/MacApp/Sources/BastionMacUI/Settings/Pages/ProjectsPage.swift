import AppKit
import BastionKit
import SwiftUI

/// Opening a row starts a new Settings visit, even for the same project.
/// Mounted editors report only whether that would discard work.
@MainActor
private final class ProjectDraft: ObservableObject {
    static let pending = NSHashTable<ProjectDraft>.weakObjects()
    weak var work: WorkController?
}

private struct ProjectDraftGuard: ViewModifier {
    let work: WorkController?
    let dirty: Bool
    @StateObject private var draft = ProjectDraft()

    func body(content: Content) -> some View {
        content
            .onChange(of: dirty ? work.map(ObjectIdentifier.init) : nil, initial: true) { _, _ in
                ProjectDraft.pending.add(draft)
                draft.work = dirty ? work : nil
            }
            .onDisappear { ProjectDraft.pending.remove(draft) }
    }
}

extension View {
    func projectDraft(in work: WorkController?, dirty: Bool) -> some View {
        modifier(ProjectDraftGuard(work: work, dirty: dirty))
    }
}

// Card A931. The Projects page, the web's `ProjectsSection` (v11-palette.tsx).
// Card A927: built. It replaces the project's settings sheet: the picker
// "Project" (every project of every host, the selected workspace's first),
// then each setting of the chosen project as a row with the web's control,
// in the web's order (`v11-settings.ts`, the rows with `project: true`), then
// the sheet's two that the web lacks, its name and its organization. A row
// writes what the sheet wrote (`ProjectSettingsForm`, checked the same way),
// through `WorkController`, when its edit ends. The web's "Projects folder"
// has no part in the Mac: each machine's engine chooses where a clone goes.

extension SettingsPage {
    static let projects = projectsPage(source: nil)

    /// The Projects page on `source`; nil: the app's (`SettingsModel.app`). A test gives its own.
    static func projectsPage(source: ProjectsSource?) -> SettingsPage {
        SettingsPage(
            id: .projects, label: "Projects", glyph: .folderGit, category: "Project",
            rows: { model in
                // The rows of the project the page shows: none while no host has a project.
                guard let source = ProjectsSource.resolve(source, model), source.work.settingsProject != nil else { return [] }
                return ProjectsRow.allCases.map(\.searchRow)
            },
            view: { model in AnyView(ProjectsPageView(model: model, source: ProjectsSource.resolve(source, model))) },
            results: { model, found in
                guard let source = ProjectsSource.resolve(source, model) else { return AnyView(EmptyView()) }
                let ids = Set(found.map(\.id))
                return AnyView(ProjectsResults(model: model, source: source, work: source.work, rows: ProjectsRow.allCases.filter { ids.contains($0.id) }))
            })
    }
}

/// Where the Projects page reads the projects and sends their changes: the app's work, and whether a host is
/// connected. A test gives its own.
@MainActor
struct ProjectsSource: Sendable {
    let work: WorkController
    /// True when the host's connection is ready: a project of a host that is not has its rows off.
    let isConnected: @MainActor @Sendable (String) -> Bool
    /// Where the page's actions go, as the sheet's `onAction`: the controller's `send`. A test may keep them.
    let send: @MainActor @Sendable (ProjectSettingsAction) -> Void

    init(
        work: WorkController, isConnected: @escaping @MainActor @Sendable (String) -> Bool,
        send: (@MainActor @Sendable (ProjectSettingsAction) -> Void)? = nil
    ) {
        self.work = work
        self.isConnected = isConnected
        self.send = send ?? { [weak work] in work?.send($0) }
    }

    /// The app's: its work, and a host is connected when its connection is ready (`AppModel.moveHosts`).
    static func of(_ app: AppModel) -> ProjectsSource {
        ProjectsSource(work: app.work) { [weak app] hostID in
            app?.moveHosts.entries.contains { $0.record.id == hostID && $0.connected } ?? false
        }
    }

    /// `source`, else the app of the window's model.
    static func resolve(_ source: ProjectsSource?, _ model: SettingsModel) -> ProjectsSource? {
        source ?? model.app.map(of)
    }

    /// The picker: the page shows this project.
    func choose(_ ref: ProjectSettingsRef) {
        send(.choose(hostID: ref.hostID, projectID: ref.projectID))
    }

    var hasPendingEdits: Bool {
        ProjectDraft.pending.allObjects.contains { $0.work === work }
    }

    /// What a row's control does when its edit ends, for `project`, the project whose value it was editing
    /// (card A927b: a value typed for one project never goes to another; nil: the one shown). The form that the
    /// page's changes start from, with the row's new value, goes to the controller, which checks it and sends it.
    /// True when the row keeps the text it was given (it went to the host, or it was refused); false when it
    /// changed nothing or was not for the project shown, so the row shows the project's value again.
    /// `leaving`: the field left the page with this text (card A927c): it goes, quietly, to `project`, the one it
    /// was typed for, also when the page shows another one by then (its window closed, then another project).
    @discardableResult
    func set(_ row: ProjectsRow, to text: String, for project: ProjectSettingsRef? = nil, leaving: Bool = false) -> Bool {
        if leaving, let project {
            guard isConnected(project.hostID), let host = work.settingsHost(of: project)?.project, let base = work.settingsForm(of: project),
                !(row.inFile && host.settingsSource == .fileBroken)
            else { return false }
            send(.leave(base.setting(row.id, to: text), row: row.id, hostID: project.hostID))
            return false
        }
        let content = ProjectsPageContent(self)
        guard let ref = content.ref, project == nil || project == ref, content.isEnabled(row), let base = work.settingsForm(of: ref) else {
            return false
        }
        let form = base.setting(row.id, to: text)
        send(.change(form, row: row.id))
        if case .success = form.update(), form.sameValues(as: base) { return false }
        return true
    }
}

/// Additional destinations in the Projects page, separate from the repository form.
enum ProjectPageField: String {
    case run = "project.run", check = "project.check", preview = "project.preview"
    case model = "project.model", effort = "project.effort", prompt = "project.prompt"
}

/// One row of the Projects page: the web's settings with `project: true`, in its order and words, then the
/// sheet's two that the web lacks.
enum ProjectsRow: String, CaseIterable, Identifiable, Sendable {
    case baseBranch, branchPrefix, copyList, sharedFolders, setupCommand, approveSetup, rebuildable, name, organization

    enum Control: Equatable, Sendable {
        case text(mono: Bool)
        /// One item for each line, in the code font (card A927b: an item may hold a comma).
        case list
        case toggle
        case menu
    }

    /// Its `ProjectSettingsID`.
    var id: String {
        switch self {
        case .baseBranch: ProjectSettingsID.baseBranch
        case .branchPrefix: ProjectSettingsID.branchPrefix
        case .copyList: ProjectSettingsID.copyList
        case .sharedFolders: ProjectSettingsID.sharedFolders
        case .setupCommand: ProjectSettingsID.setupCommand
        case .approveSetup: ProjectSettingsID.approveSetup
        case .rebuildable: ProjectSettingsID.rebuildable
        case .name: ProjectSettingsID.name
        case .organization: ProjectSettingsID.organization
        }
    }

    var label: String {
        switch self {
        case .baseBranch: "Base branch"
        case .branchPrefix: "Branch prefix"
        case .copyList: "Files to copy"
        case .sharedFolders: "Shared folders"
        case .setupCommand: "Setup command"
        case .approveSetup: "Run it by itself"
        case .rebuildable: "Rebuildable folders"
        case .name: "Name"
        case .organization: "Organization"
        }
    }

    /// The heading it sits under: the web's "Setup"; the sheet's two under "In Bastion".
    var group: String? {
        switch self {
        case .setupCommand, .approveSetup, .rebuildable: ProjectsRow.setupGroup
        case .name, .organization: ProjectsRow.bastionGroup
        default: nil
        }
    }

    static let setupGroup = "Setup"
    static let bastionGroup = "In Bastion"

    var control: Control {
        switch self {
        case .approveSetup: .toggle
        case .organization: .menu
        case .name: .text(mono: false)
        case .copyList, .sharedFolders, .rebuildable: .list
        default: .text(mono: true)
        }
    }

    /// What an empty field shows, as the web's "None".
    var placeholder: String? {
        switch self {
        case .branchPrefix, .copyList, .sharedFolders, .setupCommand, .rebuildable: "None"
        default: nil
        }
    }

    /// True for a setting of `bastion.json`: off while the file cannot be read. The others stay in the engine.
    var inFile: Bool {
        switch self {
        case .branchPrefix, .name, .organization: false
        default: true
        }
    }

    /// What it does, the web's words; `machine` names the host that keeps a setting of the engine. A list says
    /// how it is written, since Return starts its next item there.
    func description(machine: String) -> String {
        control == .list ? "\(words(machine: machine)) One for each line." : words(machine: machine)
    }

    private func words(machine: String) -> String {
        switch self {
        case .baseBranch: "New workspaces start from it."
        case .branchPrefix: "Put before the name of each new branch. Kept on \(machine), not in bastion.json."
        case .copyList: "Copied from the main folder into each new workspace."
        case .sharedFolders: "Linked, not copied, so every workspace sees the same files."
        case .setupCommand: "Typed into a Setup terminal when a workspace is made."
        case .approveSetup: "Off: the command waits in the Setup tab for you to press Return."
        case .rebuildable: "Left out of copies and backups, since the setup command makes them again."
        case .name: "How the list of workspaces names it."
        case .organization: "Its workspaces use this organization’s git name, email, GitHub login and accounts."
        }
    }

    /// More words that find it.
    var keywords: String {
        switch self {
        case .baseBranch: "git main start"
        case .branchPrefix: "git name"
        case .copyList: "env secrets copy"
        case .sharedFolders: "link symlink"
        case .setupCommand: "install script"
        case .approveSetup: "automatic approve setup"
        case .rebuildable: "build cache node_modules"
        case .name: "rename project"
        case .organization: "group identity login"
        }
    }

    /// The row as the window's search reads it, and as the command bar lists it ("Project: Base branch").
    var searchRow: SettingsPage.Row {
        SettingsPage.Row(id: id, label: label, description: description(machine: "its machine"), keywords: keywords)
    }
}

/// What the Projects page shows, read from the app's work at one moment: a plain value, so that a test reads
/// what the page draws.
@MainActor
struct ProjectsPageContent {
    /// A project of the tab bar: its name, its live face, and "This workspace" for the selected workspace's, or
    /// its machine's name when projects of several machines are listed.
    struct Choice: Equatable {
        let ref: ProjectSettingsRef
        let label: String
        let note: String?
        let face: ProjectFace
    }

    static let thisWorkspace = "This workspace"

    let choices: [Choice]
    /// The project shown, as its host has it now; nil when no host has a project.
    let ref: ProjectSettingsRef?
    let project: BNProject?
    let machine: String
    let connected: Bool
    let organizations: [BNOrganization]
    /// A refused value or an error of the host, by row; `ProjectSettingsID.problem` for the line under the title.
    let notes: [String: String]
    /// Card A927b. A setup command on its way to the host: the switch waits for it, so that an approval always
    /// goes with the command that the host has.
    let setupInFlight: Bool

    init(_ source: ProjectsSource) {
        let work = source.work
        let refs = work.settingsProjects
        let own = work.selected.map { ProjectSettingsRef(hostID: $0.hostID, projectID: $0.workspace.projectID) }
        let several = Set(refs.map(\.hostID)).count > 1
        choices = refs.compactMap { ref in
            guard let found = work.settingsHost(of: ref) else { return nil }
            let face = ProjectFace.of(found.project) ?? ProjectFace.letter(of: found.project.name)
            return Choice(ref: ref, label: found.project.name, note: ref == own ? Self.thisWorkspace : several ? found.hostName : nil, face: face)
        }
        let ref = work.settingsProject
        let found = ref.flatMap { work.settingsHost(of: $0) }
        self.ref = found == nil ? nil : ref
        project = found?.project
        machine = found?.hostName ?? ""
        connected = ref.map { source.isConnected($0.hostID) } ?? false
        organizations = found?.organizations ?? []
        notes = work.settingsNotes
        let base = ref.flatMap { work.settingsForm(of: $0) }
        let trimmed = { (text: String) in text.trimmingCharacters(in: .whitespacesAndNewlines) }
        let saving = ref.map { work.isSaving($0) } ?? false
        setupInFlight = saving && base.map { trimmed($0.setupCommand) != trimmed(found?.project.settings.setupCommand ?? "") } == true
    }

    /// The line under "Saved in bastion.json…": why the rows are off, or where the settings come from when the
    /// file is not simply there (the sheet's line). Nil: nothing to add.
    var sourceNote: String? {
        guard let project else { return nil }
        guard connected else { return "\(machine) is not connected, so these settings cannot change now." }
        switch project.settingsSource {
        case .engine, .fileChanged, .fileBroken: return ProjectSettingsForm.sourceText(project.settingsSource, error: project.settingsError)
        default: return nil
        }
    }

    /// True when `sourceNote` says why rows are off: the machine is not connected, or the file cannot be read.
    var sourceIsProblem: Bool {
        !connected || project?.settingsSource == .fileBroken
    }

    /// The color of `sourceNote`: the problem's red for a file to fix; the text's for a machine that is away,
    /// which is no one's mistake; else the quiet color of the line above it.
    func sourceColor(_ tokens: StyleTokens) -> RGB {
        guard sourceIsProblem else { return tokens.soft }
        return connected ? ProjectsMetrics.problem : tokens.text
    }

    /// The text of a row's field, a list one item for each line; "true" or "false" for the tick; the
    /// organization's ID.
    func value(of row: ProjectsRow) -> String {
        guard let project else { return "" }
        switch row {
        case .baseBranch: return project.settings.baseBranch
        case .branchPrefix: return project.branchPrefix
        case .copyList: return ProjectSettingsForm.listText(project.settings.copyList)
        case .sharedFolders: return ProjectSettingsForm.listText(project.settings.sharedFolders)
        case .setupCommand: return project.settings.setupCommand
        case .approveSetup: return hasSetupCommand && project.setupApproved ? "true" : "false"
        case .rebuildable: return ProjectSettingsForm.listText(project.settings.rebuildable)
        case .name: return project.name
        case .organization: return project.organizationID
        }
    }

    private var hasSetupCommand: Bool {
        !(project?.settings.setupCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    /// False while the host is not connected; for a setting of the file while it cannot be read; and for the
    /// tick while there is no command to run, as the sheet had no tick then, while a new command is on its way,
    /// or while the command's row says it was refused (card A927c: the field shows another command then).
    func isEnabled(_ row: ProjectsRow) -> Bool {
        guard let project, connected else { return false }
        if row.inFile, project.settingsSource == .fileBroken { return false }
        if row == .approveSetup { return hasSetupCommand && !setupInFlight && note(of: .setupCommand) == nil }
        return true
    }

    func description(of row: ProjectsRow) -> String {
        if row == .approveSetup, !hasSetupCommand { return "There is no setup command to run." }
        return row.description(machine: machine)
    }

    /// The refused value or the host's error that shows on a row.
    func note(of row: ProjectsRow) -> String? {
        notes[row.id]
    }
}

/// The numbers of the page that `SettingsMetrics` does not have, each with the web's value.
enum ProjectsMetrics {
    /// The web's `TextField`: `h-8 w-[264px] rounded-[8px] px-3`, the code font at 12.5, else 13.
    static let fieldWidth: CGFloat = 264
    static let fieldHeight: CGFloat = 32
    static let fieldRadius: CGFloat = 8
    static let fieldPadding: CGFloat = 12
    static let fieldMonoFont: CGFloat = 12.5
    static let fieldFont: CGFloat = 13
    /// `bastion.json` in the line under the picker: the code font at 12.
    static let codeFont: CGFloat = 12
    /// The web's `Select` list is at least this wide, and sits this far under its button.
    static let menuWidth: CGFloat = 220
    static let menuGap: CGFloat = 6
    /// The room between a project's name and its note in the picker's list.
    static let menuNoteGap: CGFloat = 32
    /// The horizontal project tab bar (Part 32): single row, sliding horizontally.
    static let tabHeight: CGFloat = 28
    static let tabRadius: CGFloat = 7
    static let tabPaddingX: CGFloat = 10
    static let tabGap: CGFloat = 4
    static let tabInnerGap: CGFloat = 6
    static let tabIcon: CGFloat = 15
    static let tabFont: CGFloat = 12.5
    static let tabHostFont: CGFloat = 11
    static let tabStripBottom: CGFloat = 10
    static let tabNoteTop: CGFloat = 10
    static let tabNoteBottom: CGFloat = 4
    /// The ring of a field whose value was refused: the error's red at this alpha.
    static let refusedRingAlpha = 0.55
    /// A refused value, an error of the host, a file that cannot be read: the web's red of a removed line.
    static let problem = SettingsMetrics.removed
}

/// The page: the picker, then the rows of the project it shows.
private struct ProjectsPageView: View {
    @ObservedObject var model: SettingsModel
    let source: ProjectsSource?

    var body: some View {
        SettingsPane(model: model, title: "Projects") {
            if let source {
                ProjectsBody(model: model, source: source, work: source.work)
            } else {
                ProjectsEmpty(tokens: model.tokens)
            }
        }
    }
}

private struct ProjectsBody: View {
    @ObservedObject var model: SettingsModel
    let source: ProjectsSource
    @ObservedObject var work: WorkController
    /// The rows whose field holds text that is not saved.
    @State private var dirty: Set<String> = []

    var body: some View {
        let content = ProjectsPageContent(source)
        let tokens = model.tokens
        VStack(alignment: .leading, spacing: 0) {
            if let problem = content.notes[ProjectSettingsID.problem] {
                ProjectsProblem(text: problem, tokens: tokens)
                    .padding(.bottom, SettingsMetrics.rowPadding)
            }
            if content.project == nil {
                ProjectsEmpty(tokens: tokens)
            } else {
                ProjectsPicker(content: content, source: source, tokens: tokens)
                // Card A3203: the Icon block of the project shown, a new model for each project.
                if let ref = content.ref, let project = content.project {
                    ProjectIconSlot(ref: ref, project: project, connected: content.connected, tokens: tokens, run: source.work.runIcon(_:onHost:),
                                    target: model.app?.work === work ? ProjectSymbolTarget(ref, in: model) : nil)
                        .id(ref)
                }
                ProjectsRowList(model: model, content: content, source: source, menu: ProjectOrganizationMenu(content, source: source, model: model),
                                rows: ProjectsRow.allCases, headings: true, dirty: $dirty)
                if let app = model.app, app.work === work, let ref = content.ref {
                    if let scope = ProjectPreferenceScope(ref, app: app), let defaults = app.chat.defaults {
                        if let run = ProjectRunSetting(scope, app: app) {
                            ProjectRunSection(model: model, setting: run, defaults: defaults)
                                .id(run.identity)
                                .settingsRow(ProjectPageField.run.rawValue, model: model)
                        }
                        if let check = ProjectRunSetting(scope, app: app, check: true) {
                            ProjectRunSection(model: model, setting: check, defaults: defaults)
                                .id(check.identity)
                                .settingsRow(ProjectPageField.check.rawValue, model: model)
                        }
                        ProjectPreviewSection(model: model, scope: scope, defaults: defaults)
                            .id(scope.key)
                            .settingsRow(ProjectPageField.preview.rawValue, model: model)
                    }
                    ProjectChatSection(settings: model, store: app.chat.chatSettings, ref: ref)
                        .id(ref)
                    if let source = ProjectPromptSource(ref, in: model) {
                        ProjectPromptSection(model: model, work: work, source: source)
                            .id(ref)
                            .settingsRow(ProjectPageField.prompt.rawValue, model: model)
                    }
                }
            }
        }
        // A refused value and an error of the host are of a visit: a new one starts from the host's values. (Not
        // when the page goes: a field that it takes away saves its text then, card A927b.)
        .onAppear { work.send(ProjectSettingsAction.cancel) }
    }
}

/// The rows of a search, for the project the page shows, which a quiet line names first.
private struct ProjectsResults: View {
    @ObservedObject var model: SettingsModel
    let source: ProjectsSource
    @ObservedObject var work: WorkController
    let rows: [ProjectsRow]
    @State private var dirty: Set<String> = []

    var body: some View {
        let content = ProjectsPageContent(source)
        let tokens = model.tokens
        VStack(alignment: .leading, spacing: 0) {
            if let project = content.project {
                // Its machine too, when projects of several machines are listed.
                Text(Set(content.choices.map(\.ref.hostID)).count > 1 ? "For \(project.name) on \(content.machine)" : "For \(project.name)")
                    .foregroundStyle(Color(tokens.soft))
                    .text(tokens, SettingsMetrics.noteFont)
            }
            ProjectsRowList(model: model, content: content, source: source, menu: ProjectOrganizationMenu(content, source: source, model: model),
                            rows: rows, headings: false, dirty: $dirty)
        }
    }
}

/// No project on any host: where one comes from, drawn as a row's words.
private struct ProjectsEmpty: View {
    let tokens: StyleTokens

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("No project yet")
                .foregroundStyle(Color(tokens.text))
                .text(tokens, SettingsMetrics.labelFont, leading: SettingsMetrics.labelLeading)
            Text("“Add a project” at the foot of the list of workspaces adds a folder or a repository of any machine. Its settings show here then.")
                .foregroundStyle(Color(tokens.soft))
                .fixedSize(horizontal: false, vertical: true)
                .text(tokens, SettingsMetrics.descriptionFont)
                .frame(maxWidth: SettingsMetrics.descriptionWidth, alignment: .leading)
                .padding(.top, SettingsMetrics.descriptionGap)
        }
        .padding(.vertical, SettingsMetrics.rowPadding)
    }
}

/// A line of the problem's red.
private struct ProjectsProblem: View {
    let text: String
    let tokens: StyleTokens

    var body: some View {
        Text(text)
            .foregroundStyle(Color(ProjectsMetrics.problem))
            .fixedSize(horizontal: false, vertical: true)
            .text(tokens, SettingsMetrics.descriptionFont)
            .frame(maxWidth: SettingsMetrics.descriptionWidth, alignment: .leading)
    }
}

/// The horizontal sliding project tab bar (Part 32): every project in alphabetical order with its live face,
/// scrolling sideways in one row, followed by where `bastion.json` lives and any source note.
struct ProjectsPicker: View {
    let content: ProjectsPageContent
    let source: ProjectsSource
    let tokens: StyleTokens

    /// Accessibility ID for one project's tab button.
    static func tabID(of ref: ProjectSettingsRef) -> String {
        "\(ProjectSettingsID.picker).\(ref.hostID).\(ref.projectID)"
    }

    /// True when two listed projects share a name across hosts, so each tab shows its host quietly to tell them apart.
    private var duplicateNames: Set<String> {
        var seen: Set<String> = []
        var dupes: Set<String> = []
        for choice in content.choices {
            let key = choice.label.lowercased()
            if !seen.insert(key).inserted { dupes.insert(key) }
        }
        return dupes
    }

    var body: some View {
        let dupes = duplicateNames
        VStack(alignment: .leading, spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: ProjectsMetrics.tabGap) {
                        ForEach(content.choices, id: \.ref) { choice in
                            ProjectsTabButton(
                                choice: choice,
                                active: choice.ref == content.ref,
                                showHost: dupes.contains(choice.label.lowercased()),
                                tokens: tokens
                            ) {
                                // End any in-progress field edit first so typed text commits to the project it was typed for.
                                for window in NSApp.windows where window.firstResponder is NSTextView {
                                    window.makeFirstResponder(nil)
                                }
                                source.choose(choice.ref)
                            }
                            .id(choice.ref)
                        }
                    }
                    .fixedSize()
                }
                .onAppear {
                    if let ref = content.ref { proxy.scrollTo(ref, anchor: .center) }
                }
                .onChange(of: content.ref) { _, next in
                    if let next {
                        if Motion.moves {
                            withAnimation(.easeOut(duration: 0.18)) { proxy.scrollTo(next, anchor: .center) }
                        } else {
                            proxy.scrollTo(next, anchor: .center)
                        }
                    }
                }
            }
            .padding(.bottom, ProjectsMetrics.tabStripBottom)
            .overlay(alignment: .bottom) {
                Rectangle().fill(tokens.lineShade).frame(height: SettingsMetrics.line)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(ProjectSettingsID.picker)

            if let project = content.project {
                VStack(alignment: .leading, spacing: SettingsMetrics.descriptionGap) {
                    (Text("Saved in ") + Text("bastion.json").font(tokens.mono(ProjectsMetrics.codeFont))
                        + Text(" in ") + Text(project.name).font(tokens.mono(ProjectsMetrics.codeFont))
                        + Text(", so the settings travel with the repository."))
                        .foregroundStyle(Color(tokens.soft))
                        .fixedSize(horizontal: false, vertical: true)
                        .text(tokens, SettingsMetrics.descriptionFont)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let note = content.sourceNote {
                        Text(note)
                            .foregroundStyle(Color(content.sourceColor(tokens)))
                            .fixedSize(horizontal: false, vertical: true)
                            .text(tokens, SettingsMetrics.descriptionFont)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityIdentifier(ProjectSettingsID.source)
                    }
                }
                .padding(.top, ProjectsMetrics.tabNoteTop)
                .padding(.bottom, ProjectsMetrics.tabNoteBottom)
            }
        }
    }
}

/// One project tab in the horizontal strip: its live face at 15 points and its name, backed by a transparent AppKit
/// `NSButton` so clicks commit any active text field first and off-screen tests can press it directly.
private struct ProjectsTabButton: View {
    let choice: ProjectsPageContent.Choice
    let active: Bool
    let showHost: Bool
    let tokens: StyleTokens
    let action: @MainActor () -> Void

    @State private var hovered = false

    var body: some View {
        HStack(spacing: ProjectsMetrics.tabInnerGap) {
            Image(nsImage: ProjectIconRender.image(of: choice.face, side: ProjectsMetrics.tabIcon))
                .frame(width: ProjectsMetrics.tabIcon, height: ProjectsMetrics.tabIcon)
            Text(choice.label)
                .font(tokens.ui(ProjectsMetrics.tabFont, .medium))
                .foregroundStyle(Color(active ? tokens.text : tokens.soft))
                .lineLimit(1)
            if showHost, let note = choice.note, note != ProjectsPageContent.thisWorkspace {
                Text(note)
                    .font(tokens.ui(ProjectsMetrics.tabHostFont))
                    .foregroundStyle(Color(tokens.faint))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, ProjectsMetrics.tabPaddingX)
        .frame(height: ProjectsMetrics.tabHeight)
        .background(
            RoundedRectangle(cornerRadius: ProjectsMetrics.tabRadius)
                .fill(active ? tokens.pressShade : hovered ? tokens.tintShade : .clear)
        )
        .innerRing(active ? tokens.lineShade : .clear, radius: ProjectsMetrics.tabRadius)
        .overlay {
            ProjectsTabAnchor(
                id: ProjectsPicker.tabID(of: choice.ref),
                label: choice.label,
                tip: choice.note.map { "\(choice.label) · \($0)" } ?? choice.label,
                selected: active,
                action: action
            )
        }
        .onHover { hovered = $0 }
    }
}

/// Transparent AppKit button over a project tab: ends any active field edit on its window before switching projects.
private struct ProjectsTabAnchor: NSViewRepresentable {
    let id: String
    let label: String
    let tip: String
    let selected: Bool
    let action: @MainActor () -> Void

    func makeNSView(context: Context) -> ProjectsTabControl {
        let button = ProjectsTabControl()
        updateNSView(button, context: context)
        return button
    }

    func updateNSView(_ button: ProjectsTabControl, context: Context) {
        button.identifier = NSUserInterfaceItemIdentifier(id)
        button.setAccessibilityIdentifier(id)
        button.setAccessibilityLabel(label)
        button.setAccessibilitySelected(selected)
        button.toolTip = tip
        button.onPress = action
    }
}

private final class ProjectsTabControl: NSButton {
    var onPress: (@MainActor () -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        isBordered = false
        isTransparent = true
        title = ""
        target = self
        action = #selector(pressed)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("ProjectsTabControl is made in code")
    }

    @objc private func pressed() {
        if window?.firstResponder is NSTextView {
            window?.makeFirstResponder(nil)
        }
        onPress?()
    }
}

/// Rows, under the headings of their groups when `headings` (the web's `Rows`). Card A970: each row carries its id
/// and the window's wash (`settingsRow`, card A960), so that the command bar's choice of a row brings it into view
/// and flashes it.
private struct ProjectsRowList: View {
    @ObservedObject var model: SettingsModel
    let content: ProjectsPageContent
    let source: ProjectsSource
    // A new host generation can publish identical rows. Carry its identity from the observed work.
    let menu: ProjectOrganizationMenu?
    let rows: [ProjectsRow]
    let headings: Bool
    @Binding var dirty: Set<String>

    /// The rows in runs of one group, in order.
    private var groups: [(name: String?, rows: [ProjectsRow])] {
        var groups: [(name: String?, rows: [ProjectsRow])] = []
        for row in rows {
            if let last = groups.indices.last, groups[last].name == row.group {
                groups[last].rows.append(row)
            } else {
                groups.append((row.group, [row]))
            }
        }
        return groups
    }

    var body: some View {
        let tokens = model.tokens
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                if headings, let name = group.name {
                    SettingsHeading(title: name, tokens: tokens) {
                        // The sheet's "Only on this host": these two are the engine's, not the file's.
                        if name == ProjectsRow.bastionGroup {
                            Text("Kept on \(content.machine), not in bastion.json")
                                .foregroundStyle(Color(tokens.soft))
                                .text(tokens, SettingsMetrics.noteFont)
                        }
                    }
                }
                ForEach(group.rows) { row in
                    ProjectsRowView(content: content, source: source, model: model, menu: menu, tokens: tokens, row: row, dirty: $dirty)
                        .settingsRow(row.id, model: model)
                }
            }
        }
        .projectDraft(in: source.work, dirty: !dirty.isEmpty)
    }
}

/// A retained menu can outlive a pairing or a project and still have the same IDs.
@MainActor
private struct ProjectOrganizationMenu {
    let ref: ProjectSettingsRef
    let host: HostChip
    let project: BNProject
    let organizations: [BNOrganization]
    let connection: Connection?
    let machine: LiveMachineTarget?
    let generation: Int?
    let epoch: UInt32?

    init?(_ content: ProjectsPageContent, source: ProjectsSource, model: SettingsModel) {
        guard content.connected, let ref = content.ref, let project = content.project, !project.chief,
              !ref.hostID.isEmpty, !ref.hostID.contains(where: \.isWhitespace),
              !ref.projectID.isEmpty, !ref.projectID.contains(where: \.isWhitespace),
              project.projectID.utf8.elementsEqual(ref.projectID.utf8)
        else { return nil }
        let hosts = source.work.hosts().filter { $0.chip.id == ref.hostID }
        guard hosts.count == 1, let host = hosts.first, host.chip.id.utf8.elementsEqual(ref.hostID.utf8),
              host.work.projects.count(where: { $0.projectID == ref.projectID }) == 1 else { return nil }
        self.ref = ref
        self.host = host.chip
        self.project = project
        organizations = content.organizations
        connection = source.work.connection(ref.hostID)
        machine = LiveMachineTarget.resolve(ref.hostID, in: model.app)
        generation = model.app?.dashboardGeneration(ref.hostID)
        epoch = model.app?.hosts[ref.hostID]?.state.epoch
        if let app = model.app {
            guard app.work === source.work, let machine, !machine.welcome.isEmpty,
                  let generation, app.hosts[ref.hostID]?.toolSnapshotGeneration == generation,
                  epoch != nil else { return nil }
        }
        guard organization(project.organizationID) != nil else { return nil }
    }

    private func organization(_ id: String) -> BNOrganization? {
        guard !id.isEmpty, !id.contains(where: \.isWhitespace),
              organizations.count(where: { $0.organizationID == id }) == 1,
              let row = organizations.first(where: { $0.organizationID.utf8.elementsEqual(id.utf8) }),
              !row.name.isEmpty, organizations.count(where: { $0.name == row.name }) == 1 else { return nil }
        return row
    }

    func choose(_ id: String, source: ProjectsSource, model: SettingsModel) {
        guard let destination = organization(id),
              let current = Self(ProjectsPageContent(source), source: source, model: model),
              current.host == host, current.ref.hostID.utf8.elementsEqual(ref.hostID.utf8),
              current.connection === connection, current.machine == machine,
              current.generation == generation, current.epoch == epoch,
              current.project == project, current.ref.projectID.utf8.elementsEqual(ref.projectID.utf8),
              current.organization(project.organizationID) == organization(project.organizationID),
              current.organization(id) == destination,
              let form = source.work.settingsForm(of: ref),
              form.organizationID.utf8.elementsEqual(project.organizationID.utf8) else { return }
        source.set(.organization, to: id, for: ref)
    }
}

/// One row (`SettingRow`): its name, what it does, and its refused value or the host's error on the left; its
/// control on the right, off while the row cannot change. A list of several lines sits at the top of its row,
/// its first line beside the row's name.
private struct ProjectsRowView: View {
    let content: ProjectsPageContent
    let source: ProjectsSource
    let model: SettingsModel
    let menu: ProjectOrganizationMenu?
    let tokens: StyleTokens
    let row: ProjectsRow
    @Binding var dirty: Set<String>

    /// Card A927b. The switch waits while the command's field holds text that is not saved: an approval goes with
    /// the command that the owner sees saved.
    private var enabled: Bool {
        content.isEnabled(row) && !(row == .approveSetup && dirty.contains(ProjectsRow.setupCommand.id))
    }

    private var description: String {
        if row == .approveSetup, content.note(of: .setupCommand) != nil || dirty.contains(ProjectsRow.setupCommand.id) {
            return "Save the setup command first: the switch is for the command that is saved."
        }
        return content.description(of: row)
    }

    var body: some View {
        let note = content.note(of: row)
        let tall = row.control == .list && content.value(of: row).contains("\n")
        HStack(alignment: tall ? .top : .center, spacing: SettingsMetrics.rowSpacing) {
            VStack(alignment: .leading, spacing: 0) {
                Text(row.label)
                    .foregroundStyle(Color(tokens.text))
                    .text(tokens, SettingsMetrics.labelFont, leading: SettingsMetrics.labelLeading)
                Text(description)
                    .foregroundStyle(Color(tokens.soft))
                    .fixedSize(horizontal: false, vertical: true)
                    .text(tokens, SettingsMetrics.descriptionFont)
                    .frame(maxWidth: SettingsMetrics.descriptionWidth, alignment: .leading)
                    .padding(.top, SettingsMetrics.descriptionGap)
                if let note {
                    ProjectsProblem(text: note, tokens: tokens)
                }
            }
            .padding(.top, tall ? (ProjectsMetrics.fieldHeight - SettingsMetrics.labelLeading) / 2 : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            control(note: note)
                .opacity(enabled ? 1 : SettingsMetrics.offAlpha)
        }
        .padding(.vertical, SettingsMetrics.rowPadding)
    }

    @ViewBuilder private func control(note: String?) -> some View {
        let value = content.value(of: row)
        switch row.control {
        case .text, .list:
            let mono = row.control == .list || row.control == .text(mono: true)
            ProjectsTextField(
                id: row.id, project: content.ref, value: value, label: row.label, mono: mono, multiline: row.control == .list,
                placeholder: row.placeholder, enabled: enabled, note: note, tokens: tokens,
                onDirty: { on in
                    if on != dirty.contains(row.id) {
                        if on { dirty.insert(row.id) } else { dirty.remove(row.id) }
                    }
                },
                onCommit: { text, project, leaving in source.set(row, to: text, for: project, leaving: leaving) })
        case .toggle:
            // Card A927c: for the project it was drawn for, as a field's text.
            ProjectsSwitch(id: row.id, on: value == "true", label: row.label, enabled: enabled) { [ref = content.ref] in
                source.set(row, to: $0 ? "true" : "false", for: ref)
            }
                .frame(width: SettingsMetrics.switchWidth, height: SettingsMetrics.switchHeight)
        case .menu:
            ProjectMenuField(
                id: row.id, choices: content.organizations.map { ProjectsMenuChoice(value: $0.organizationID, label: $0.name) }, value: value,
                label: row.label, tokens: tokens
            ) { menu?.choose($0, source: source, model: model) }
            .disabled(!enabled || menu == nil)
        }
    }
}
