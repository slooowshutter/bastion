import AppKit
import BastionKit
import SwiftUI

enum DockProjectSection: String, CaseIterable {
    case general = "General", scripts = "Scripts", agent = "Agent", environment = "Environment", icon = "Icon"

    func neighbor(_ key: KeyEquivalent, modifiers: EventModifiers, rtl: Bool) -> Self? {
        let sections = Self.allCases
        guard modifiers.intersection([.command, .option, .shift, .control]).isEmpty,
              let index = sections.firstIndex(of: self) else { return nil }
        switch key {
        case .home: return sections.first
        case .end: return sections.last
        case .leftArrow, .rightArrow, .upArrow, .downArrow:
            let back = key == .upArrow || key == (rtl ? .rightArrow : .leftArrow)
            return sections[(index + (back ? sections.count - 1 : 1)) % sections.count]
        default: return nil
        }
    }
}

/// Match the web's named destinations to the rows shown for this project.
struct DockProjectLink {
    let section: DockProjectSection
    let row: ProjectsRow?

    init?(_ name: Substring) {
        switch name {
        case "project.baseBranch": section = .general; row = .baseBranch
        case "project.branchPrefix": section = .general; row = .branchPrefix
        case "project.copy": section = .general; row = .copyList
        case "project.shared": section = .general; row = .sharedFolders
        case "project.setup": section = .scripts; row = .setupCommand
        case "project.setupAuto": section = .scripts; row = .approveSetup
        case "project.rebuildable": section = .scripts; row = .rebuildable
        default:
            guard let tab = DockProjectSection.allCases.first(where: { $0.rawValue.lowercased() == name }) else { return nil }
            section = tab
            row = nil
        }
    }
}

private enum DockProjectAction: Equatable { case settings, field(String), agents, files, environment }

/// A Settings destination must still exist on the original pairing when clicked.
/// Retain the identities, never the saved settings or command text.
private struct DockProjectDestinations: Equatable {
    let registration: ObjectIdentifier
    let scopeKey: String
    let epoch: UInt32
    let generation: Int
    let target: ProjectPromptTarget
    let kind: BNProjectKind
    let fields: [ProjectPageField]

    @MainActor init?(_ report: DockProjectReport?, work: WorkController?, chat: ChatController?, app: AppModel?) {
        guard let report, !report.broken, let app, app.work === work, app.chat === chat,
              let selected = work?.selected, let project = selected.project, let chat,
              BastionID.isValid(selected.workspace.workspaceID), selected.workspace.createdMs > 0,
              selected.workspace.archivedMs == 0, selected.workspace.moveID.isEmpty,
              selected.workspace.movedMs == 0, selected.workspace.movedToHostID.isEmpty,
              let scope = ProjectPreferenceScope(report.ref, app: app),
              ObjectIdentifier(scope.machine.connection) == report.connection,
              app.hosts.values.count(where: { $0.welcomeHostID == scope.machine.welcome }) == 1,
              let target = ProjectPromptTarget(project: project, organization: scope.organization)
        else { return nil }
        registration = ObjectIdentifier(app)
        scopeKey = scope.key
        epoch = scope.epoch
        generation = scope.generation
        self.target = target
        kind = project.kind
        var shown: [ProjectPageField] = []
        if chat.defaults != nil {
            if ProjectRunSetting(scope, app: app) != nil { shown += [.run, .check] }
            shown.append(.preview)
        }
        shown += [.model, .effort]
        if ProjectPromptSource(report.ref, app: app) != nil { shown.append(.prompt) }
        fields = shown
    }
}

/// Retain only what this panel can show and the identity needed to check an action.
private struct DockProjectReport: Equatable {
    let ref: ProjectSettingsRef
    let workspace: ReviewController.Key
    let created: UInt64
    let workspaceCreated: UInt64
    let connection: ObjectIdentifier
    let review: ObjectIdentifier?
    let project: String
    let folder: String
    let machine: String
    let workspaceCount: Int
    let face: ProjectFace
    let icon: String
    let broken: Bool
    let baseBranch: String?
    let branchPrefix: String?
    let copyCount: Int
    let sharedCount: Int
    let setup: Bool
    let approved: Bool
    let rebuildableCount: Int
    let agents: [String]
    let agentsAvailable: Bool
    let envListed: Bool

    @MainActor static func read(work: WorkController?, chat: ChatController?) -> Self? {
        guard let work, let chat, let selected = work.selected, let project = selected.project else { return nil }
        let workspace = selected.workspace
        let host = selected.hostID
        let key = ReviewController.Key(hostID: host, workspaceID: workspace.workspaceID)
        guard !host.isEmpty, !workspace.workspaceID.isEmpty, !project.projectID.isEmpty,
              work.currentHostID == host, work.selectedWorkspaceID == workspace.workspaceID,
              workspace.state == .ready, workspace.projectID == project.projectID, !project.chief,
              work.isConnected(host), chat.isReady(host),
              let connection = work.connection(host), chat.connection(host) === connection,
              let picked = chat.selection(), picked.hostID == host, picked.workspace == workspace, picked.project == project
        else { return nil }
        let all = work.hosts()
        let hosts = all.filter { $0.chip.id == host }
        guard hosts.count == 1, let raw = hosts.first,
              all.lazy.flatMap(\.work.workspaces).filter({ $0.workspaceID == key.workspaceID && $0.state == .ready }).count == 1,
              chat.hosts().filter({ $0.chip.id == host }) == hosts,
              raw.work.projects.filter({ $0.projectID == project.projectID }) == [project],
              raw.work.workspaces.filter({ $0.workspaceID == key.workspaceID }) == [workspace] else { return nil }
        let state = WorkController.active(WorkController.withoutChief(raw.work))
        let siblings = state.workspaces.filter { $0.projectID == project.projectID }
        guard siblings.contains(workspace), state.projects.contains(project) else { return nil }
        let ids = Set(siblings.map(\.workspaceID))
        let used = Set(state.chats.filter { ids.contains($0.workspaceID) }.map(\.agent))
        let agents = AgentKinds.all.compactMap { kind -> String? in
            guard !kind.builtInID.isEmpty, used.contains(kind.builtInID) else { return nil }
            let entries = state.agents.filter { $0.agentID == kind.builtInID }
            guard entries.count == 1, let entry = entries.first, entry.builtIn, entry.kind == kind.kind,
                  entry.flavor == kind.flavor else { return nil }
            return kind.name
        }
        let review = chat.fileReview.flatMap { review in
            review.key == key && review.isReady(host) && review.connection(host) === connection ? review : nil
        }
        let settings = project.settings
        let icon = switch project.icon.pick {
        case "letter": "Letter"
        case "upload": "Uploaded image"
        case "": "Automatic"
        default: "Project image"
        }
        return Self(
            ref: ProjectSettingsRef(hostID: host, projectID: project.projectID), workspace: key,
            created: project.createdMs, workspaceCreated: workspace.createdMs, connection: ObjectIdentifier(connection),
            review: review.map(ObjectIdentifier.init),
            project: safe(project.name) ?? "Hidden", folder: safe(project.folderName) ?? "Hidden",
            machine: safe(raw.chip.name) ?? "Hidden",
            workspaceCount: siblings.count, face: ProjectFace.of(project) ?? .letter(of: project.name), icon: icon,
            broken: project.settingsSource == .fileBroken,
            baseBranch: safe(settings.baseBranch), branchPrefix: safe(project.branchPrefix),
            copyCount: settings.copyList.count, sharedCount: settings.sharedFolders.count,
            setup: !settings.setupCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            approved: project.setupApproved, rebuildableCount: settings.rebuildable.count,
            agents: agents, agentsAvailable: chat.part5.openAgentsPage != nil,
            envListed: review?.chatFiles(for: key)?.reference(".env") != nil)
    }

    func shows(_ link: DockProjectLink) -> Bool {
        guard let row = link.row else { return true }
        return shows(row)
    }

    func shows(_ row: ProjectsRow) -> Bool {
        guard !broken else { return false }
        switch row {
        case .baseBranch: return baseBranch != nil
        case .branchPrefix: return branchPrefix != nil
        case .approveSetup: return setup
        case .copyList, .sharedFolders, .setupCommand, .rebuildable: return true
        case .name, .organization: return false
        }
    }

    private static func safe(_ value: String) -> String? {
        guard !value.isEmpty else { return "None" }
        guard !ToolCallText.sensitive(value), value == PairSheetModel.shown(value),
              !value.hasPrefix("/"), !value.hasPrefix("~"), !value.contains("@") else { return nil }
        return value
    }
}

@MainActor final class DockProjectSettings {
    private weak var work: WorkController?
    private weak var chat: ChatController?
    private var report: DockProjectReport?
    private var destinations: DockProjectDestinations?
    var registeredApp: () -> AppModel? = { SettingsWindowController.app }
    var openField: (String) -> Void = { SettingsWindowController.open(page: .projects, row: $0) }
    private var tokens = Theme.style
    private var visit = UUID()
    private(set) var section = DockProjectSection.general
    private(set) var highlight: (row: ProjectsRow?, ring: ShowLinkRing)?
    private lazy var host: NSHostingView<DockProjectPage> = NSHostingView(rootView: page())
    var view: NSView { host }

    init() {
        host.sizingOptions = []
    }

    func refresh(work: WorkController?, chat: ChatController?, style: StyleModel) {
        let next = DockProjectReport.read(work: work, chat: chat)
        let fields = DockProjectDestinations(next, work: work, chat: chat, app: registeredApp())
        let changed = self.work !== work || self.chat !== chat || report != next || destinations != fields
        guard changed || tokens != style.tokens else { return }
        if changed {
            visit = UUID()
            highlight = nil
        }
        self.work = work
        self.chat = chat
        report = next
        destinations = fields
        tokens = style.tokens
        host.rootView = page()
    }

    static func available(_ link: DockProjectLink, work: WorkController?, chat: ChatController?) -> Bool {
        DockProjectReport.read(work: work, chat: chat)?.shows(link) == true
    }

    func reveal(_ link: DockProjectLink) {
        guard let report, report == DockProjectReport.read(work: work, chat: chat), report.shows(link),
              view.window != nil, !view.isHiddenOrHasHiddenAncestor else { return }
        let ring = ShowLinkRing(moves: Motion.moves)
        highlight = (link.row, ring)
        if section != link.section {
            section = link.section
            visit = UUID()
        }
        host.rootView = page()
        Task { [weak self] in
            do { try await Task.sleep(until: ring.start + ring.duration, clock: .continuous) }
            catch { return }
            guard self?.highlight?.ring.start == ring.start else { return }
            self?.endLink()
        }
    }

    func endLink() {
        guard highlight != nil else { return }
        highlight = nil
        host.rootView = page()
    }

    func choose(_ next: DockProjectSection) {
        guard let report, report == DockProjectReport.read(work: work, chat: chat) else { return }
        guard section != next else { endLink(); return }
        section = next
        visit = UUID()
        highlight = nil
        host.rootView = page()
    }

    private func page() -> DockProjectPage {
        DockProjectPage(report: report, fields: destinations?.fields ?? [], section: section,
                        tokens: tokens, highlight: highlight, choose: { [weak self, visit] next in
            guard let self, self.visit == visit else { return }
            self.choose(next)
        }, open: { [weak self, visit] action in
            guard let self, self.visit == visit else { return }
            self.open(action)
        })
    }

    private func open(_ action: DockProjectAction) {
        guard let work, let chat, let report, report == DockProjectReport.read(work: work, chat: chat),
              let window = view.window, !view.isHiddenOrHasHiddenAncestor, window.attachedSheet == nil,
              work.sheet == nil, !work.chatSheetIsOpen(), !chat.hasSheet, !PageCover.isCovered(view) else { return }
        let owner = window.windowController as? DockWindowController
        if let owner {
            guard owner.work === work, owner.chat === chat, !owner.root.hasSheet, !owner.palette.isOpen,
                  !owner.home.isOn, !owner.chief.isOn, owner.dock.draggedPanel == nil, owner.dock.renaming == nil else { return }
        }
        let ref = report.ref
        switch action {
        case .settings:
            work.send(ProjectSettingsAction.choose(hostID: ref.hostID, projectID: ref.projectID))
            guard work.settingsProject == ref, report == DockProjectReport.read(work: work, chat: chat) else { return }
            work.openSettings(.projects)
        case .field(let id):
            guard let app = registeredApp(), app.work === work, app.chat === chat,
                  let target = LiveMachineTarget.resolve(ref.hostID, in: app),
                  ObjectIdentifier(target.connection) == report.connection else { return }
            let source = ProjectsSource.of(app)
            let originalVisit = visit
            @MainActor func available() -> Bool {
                guard originalVisit == visit, registeredApp() === app,
                      report == DockProjectReport.read(work: work, chat: chat) else { return false }
                if let row = ProjectsRow.allCases.first(where: { $0.id == id }) { return report.shows(row) }
                guard let field = ProjectPageField(rawValue: id), let destinations,
                      destinations.fields.contains(field) else { return false }
                return destinations == DockProjectDestinations(report, work: work, chat: chat, app: app)
            }
            guard available() else { return }
            guard !source.hasPendingEdits else {
                app.notice("Finish editing in Projects before opening this setting.")
                return
            }
            source.choose(ref)
            guard work.settingsProject == ref, available(), !source.hasPendingEdits else { return }
            openField(id)
        case .agents:
            guard section == .agent, report.agentsAvailable else { return }
            chat.openAgentsSheet(onHost: ref.hostID)
        case .environment, .files:
            guard section == .environment, let review = chat.fileReview,
                  ObjectIdentifier(review) == report.review, review.key == report.workspace else { return }
            if action == .environment {
                guard let file = review.chatFiles(for: report.workspace)?.reference(".env") else { return }
                review.openChatFile(file)
            } else if let owner, owner.review === review {
                owner.reviewHost?.show(.files)
            }
        }
    }
}

private struct DockProjectPage: View {
    let report: DockProjectReport?
    let fields: [ProjectPageField]
    let section: DockProjectSection
    let tokens: StyleTokens
    let highlight: (row: ProjectsRow?, ring: ShowLinkRing)?
    let choose: (DockProjectSection) -> Void
    let open: (DockProjectAction) -> Void
    @FocusState private var focused: DockProjectSection?
    @Environment(\.layoutDirection) private var layout

    var body: some View {
        ScrollViewReader { reader in
            page.onChange(of: highlight?.ring.start, initial: true) { _, start in
                guard let start, let highlight, start == highlight.ring.start else { return }
                if let row = highlight.row { reader.scrollTo(row, anchor: .center) }
                else { reader.scrollTo(section, anchor: .center) }
            }
        }
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SettingsMetrics.sectionSpacing) {
                if let report {
                    header(report)
                    tabs
                    Divider()
                    contents(report)
                } else {
                    Text("Project settings").font(tokens.ui(SettingsMetrics.pageTitleFont, .semibold))
                    note("Select a ready workspace on a connected Mac to see its project settings.")
                }
            }
            .font(tokens.ui(SettingsMetrics.labelFont))
            .foregroundStyle(Color(tokens.text))
            .frame(maxWidth: SettingsMetrics.pageWidth, alignment: .leading)
            .padding(SettingsMetrics.sidePadding)
        }
        .background(Color(tokens.frame))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Project settings")
    }

    private func header(_ report: DockProjectReport) -> some View {
        let mark = Image(nsImage: ProjectIconRender.image(of: report.face, side: SettingsMetrics.titleRow))
            .accessibilityHidden(true)
        let name = Text(verbatim: report.project).font(tokens.ui(SettingsMetrics.pageTitleFont, .semibold)).lineLimit(1)
        let machine = Text(verbatim: report.machine).font(tokens.ui(SettingsMetrics.noteFont))
            .foregroundStyle(Color(tokens.soft)).lineLimit(1)
        let count = Text(verbatim: DashboardToolsWords.count(report.workspaceCount, "workspace"))
            .font(tokens.ui(SettingsMetrics.noteFont)).foregroundStyle(Color(tokens.soft))
        let settings = Button("All settings") { open(.settings) }
            .controlSize(.small)
            .help("Open this project in Settings")
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: SettingsMetrics.titleSpacing) {
                mark
                name
                machine
                folder(report)
                Spacer(minLength: 0)
                count
                settings
            }
            VStack(alignment: .leading, spacing: ProjectsMetrics.tabGap) {
                HStack(spacing: SettingsMetrics.titleSpacing) {
                    mark
                    VStack(alignment: .leading, spacing: 0) {
                        name
                        machine
                        folder(report)
                    }
                    Spacer(minLength: 0)
                }
                DashboardFlow(spacing: SettingsMetrics.titleSpacing, lineSpacing: ProjectsMetrics.tabGap) {
                    count
                    settings
                }
            }
        }
    }

    @ViewBuilder private func folder(_ report: DockProjectReport) -> some View {
        if report.folder != "Hidden" && report.folder != "None" && !report.folder.contains("/") && !report.folder.contains("\\") {
            Text(verbatim: report.folder)
                .font(tokens.mono(SettingsMetrics.noteFont)).foregroundStyle(Color(tokens.soft))
                .lineLimit(1).truncationMode(.middle)
                .accessibilityLabel(Text(verbatim: "Project folder, " + report.folder))
                .accessibilityIdentifier("dock.project.folder")
                .help(report.folder + " · Shared settings use bastion.json. Run, Check, Preview and new chat defaults stay on this Mac.")
        }
    }

    private var tabs: some View {
        DashboardFlow(spacing: ProjectsMetrics.tabGap, lineSpacing: ProjectsMetrics.tabGap) {
            ForEach(DockProjectSection.allCases, id: \.self) { item in
                Button {
                    choose(item)
                    focused = item
                } label: {
                    Text(item.rawValue)
                        .font(tokens.ui(ProjectsMetrics.tabFont, item == section ? .medium : .regular))
                        .padding(.horizontal, ProjectsMetrics.tabPaddingX)
                        .frame(height: ProjectsMetrics.tabHeight)
                        .foregroundStyle(Color(item == section ? tokens.text : tokens.soft))
                        .background(RoundedRectangle(cornerRadius: ProjectsMetrics.tabRadius)
                            .fill(item == section ? tokens.pressShade : Color.clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .background {
                    if let highlight, highlight.row == nil, item == section {
                        highlight.ring.background(accent: tokens.accent)
                    }
                }
                .id(item)
                .focused($focused, equals: item)
                .accessibilityAddTraits(item == section ? .isSelected : [])
            }
        }
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end]) { key in
            guard let next = focused?.neighbor(key.key, modifiers: key.modifiers, rtl: layout == .rightToLeft) else { return .ignored }
            choose(next)
            focused = next
            return .handled
        }
    }

    @ViewBuilder private func contents(_ report: DockProjectReport) -> some View {
        switch section {
        case .general:
            if report.broken {
                note("Bastion can’t read bastion.json. Check the file in the project folder.")
            } else {
                row(.baseBranch, report.baseBranch ?? "Hidden")
                row(.copyList, DashboardToolsWords.count(report.copyCount, "entry", "entries"))
                row(.sharedFolders, DashboardToolsWords.count(report.sharedCount, "folder"))
            }
            row(.branchPrefix, report.branchPrefix ?? "Hidden")
        case .scripts:
            if report.broken {
                note("Bastion can’t read the setup settings in bastion.json.")
            } else {
                row(.setupCommand, report.setup ? "Configured" : "None")
                if report.setup { row(.approveSetup, report.approved ? "On" : "Off") }
                row(.rebuildable, DashboardToolsWords.count(report.rebuildableCount, "folder"))
                note("View or edit the setup command in All settings.")
                jump(.run, "Run command")
                jump(.check, "Check command")
                jump(.preview, "Preview path")
            }
        case .agent:
            jump(.model, "Model")
            jump(.effort, "Effort")
            jump(.prompt, "Project prompt")
            Text("Built-in agents used in this project").font(tokens.ui(SettingsMetrics.labelFont, .medium))
            if report.agents.isEmpty {
                note("No built-in agents appear in active workspace chats.")
            } else {
                Text(verbatim: report.agents.joined(separator: ", "))
            }
            if report.agentsAvailable {
                Button("Agents settings") { open(.agents) }
                note("Opens the agents for \(report.machine). Changes there apply across projects.")
            } else {
                note("Agent settings are unavailable for this Mac.")
            }
        case .environment:
            note("Environment files belong to each workspace. Variable values stay out of this panel.")
            if report.envListed {
                Button("Open .env") { open(.environment) }
            } else if report.review != nil {
                Button("Open Files") { open(.files) }
            } else {
                note("Files are unavailable for this workspace.")
            }
        case .icon:
            HStack(spacing: SettingsMetrics.titleSpacing) {
                Image(nsImage: ProjectIconRender.image(of: report.face, side: SettingsMetrics.sectionHeight))
                    .accessibilityHidden(true)
                Text(report.icon)
            }
            Button("Edit project icon") { open(.settings) }
        }
    }

    @ViewBuilder private func jump(_ field: ProjectPageField, _ title: String) -> some View {
        if fields.contains(field) {
            let place = field == .prompt ? "Project’s Mac" : "This Mac"
            button(field.rawValue, title, place)
                .help(field == .prompt ? "Edit the project prompt on the project’s Mac." : "Edit " + title + " on this Mac.")
        }
    }

    private func row(_ item: ProjectsRow, _ detail: String) -> some View {
        button(item.id, item.label, detail)
        .disabled(report?.shows(item) != true)
        .help(item.description(machine: report?.machine ?? "this Mac"))
        .background {
            if let highlight, highlight.row == item {
                highlight.ring.background(accent: tokens.accent, around: true)
            }
        }
        .id(item)
    }

    private func button(_ id: String, _ title: String, _ detail: String) -> some View {
        Button { open(.field(id)) } label: {
            HStack(spacing: SettingsMetrics.titleSpacing) {
                row(title, detail)
                Image(systemName: "chevron.right").foregroundStyle(Color(tokens.soft)).accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: title + ", " + detail))
        .accessibilityHint("Open this row in Project settings")
        .accessibilityIdentifier("dock.project.field." + id)
    }

    private func row(_ title: String, _ detail: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                Text(title)
                Spacer(minLength: SettingsMetrics.titleSpacing)
                Text(verbatim: detail).foregroundStyle(Color(tokens.soft))
            }
            VStack(alignment: .leading) {
                Text(title)
                Text(verbatim: detail).foregroundStyle(Color(tokens.soft)).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), \(detail)")
    }

    private func note(_ text: String) -> some View {
        Text(verbatim: text).font(tokens.ui(SettingsMetrics.noteFont)).foregroundStyle(Color(tokens.soft))
            .fixedSize(horizontal: false, vertical: true)
    }
}
