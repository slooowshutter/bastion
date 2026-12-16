import BastionKit
import SwiftUI

// Card A1803 (CONTRACTS-18.md 6.3, 7). Build it, on a post or an idea: the
// source at the top, the project and the agent of the ideas host (the last
// used first), a note, and Start. Start sends `start_build` with an ask ID
// made when the sheet opened, so that a second tap after a failure is the
// same ask; the sheet closes when the host answers.

private typealias C = PhoneTheme.Color
private typealias N = PhoneTheme.NewWorkspace
private typealias W = PhoneTheme.Workspaces
private typealias T = PhoneTheme.Talks
private typealias X = PhoneTheme.X

struct BuildItSheet: View {
    var source: BuildItSource
    var choices: BuildItChoices
    /// `start_build`; throws an `IdeasError` with the host's reason.
    var start: @MainActor @Sendable (_ request: BuildRequest, _ askID: String) async throws -> Void
    /// What the note holds at first: the pictures.
    var draft = ""

    @Environment(\.dismiss) private var dismiss
    private let namedProject: BuildChoice?
    @State private var version: Int?
    @State private var review: BuildReview?
    @State private var bookmark: BuildBookmark?
    @State private var unconfirmed: BuildRequest?
    @State private var project: String
    @State private var agent: String
    @State private var note: String
    @State private var sending = false
    @State private var failure: String?
    @State private var askID = BastionID.make()
    @FocusState private var typing: Bool

    init(
        source: BuildItSource, choices: BuildItChoices,
        start: @escaping @MainActor @Sendable (_ request: BuildRequest, _ askID: String) async throws -> Void, draft: String = ""
    ) {
        self.source = source
        self.choices = choices
        self.start = start
        self.draft = draft
        let named = choices.namedProject(for: source)
        namedProject = named
        _version = State(initialValue: choices.version)
        _review = State(initialValue: choices.review)
        _bookmark = State(initialValue: choices.bookmark(source))
        _project = State(initialValue: choices.initialProject(named: named))
        _agent = State(initialValue: choices.agent)
        _note = State(initialValue: draft)
    }

    private var tooLong: Bool { Self.trimmed(note).utf8.count > Limits.buildNoteMaxBytes }
    private var locked: Bool { sending || unconfirmed != nil }

    private var request: BuildRequest? {
        guard version == choices.version else { return nil }
        if version != nil, case .post = source {
            guard let bookmark, choices.bookmark(source) == bookmark else { return nil }
        }
        return Self.request(source, choices: choices, review: review, project: project, agent: agent, note: note)
    }

    nonisolated static func request(_ source: BuildItSource, choices: BuildItChoices, review: BuildReview?,
                                   project: String, agent: String, note: String) -> BuildRequest? {
        guard canStart(choices, project: project, agent: agent) else { return nil }
        var request = BuildRequest(source: source.command, projectID: project, agent: agent, note: trimmed(note), version: choices.version)
        if choices.version != nil {
            guard let destination = review?.destination(project: project, agent: agent),
                  destination == choices.review?.destination(project: project, agent: agent) else { return nil }
            if case .post = source, choices.postList != nil {
                guard let bookmark = choices.bookmark(source) else { return nil }
                request.bookmark = bookmark
            }
            request.destination = destination
            request.projectName = choices.projects.first { $0.id == project }?.name
        }
        return request
    }

    /// Start needs a connected host, and a project and an agent it offers.
    nonisolated static func canStart(_ choices: BuildItChoices, project: String, agent: String) -> Bool {
        choices.ready && choices.projects.count(where: { $0.id == project }) == 1
            && choices.projects.contains { $0.id.utf8.elementsEqual(project.utf8) }
            && choices.agents.contains { $0.id.utf8.elementsEqual(agent.utf8) }
    }

    /// What stays picked when the host's choices change under the sheet (the
    /// projects or agents came after it opened): the pick while it is still
    /// offered, else the host's first pick.
    nonisolated static func kept(_ picked: String, in items: [BuildChoice], else first: String) -> String {
        items.contains { $0.id.utf8.elementsEqual(picked.utf8) } ? picked : first
    }

    var body: some View {
        let request = self.request
        let host = choices.runsOn(version: version, review: review)
        VStack(spacing: 0) {
            head
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    BuildItSourceCard(source: source)
                    group("Where") {
                        VStack(spacing: 0) {
                            picker("Project", symbol: "folder", items: choices.displayProjects, chosen: $project, id: "build.project")
                            if let namedProject, version == choices.version, choices.rememberedProject,
                               project == choices.project, project != namedProject.id {
                                Button {
                                    project = namedProject.id
                                } label: {
                                    Text(verbatim: "Use \(namedProject.name)")
                                        .phoneFont(15, .medium)
                                        .foregroundStyle(C.accent)
                                        .frame(maxWidth: .infinity, minHeight: PhoneTheme.Metric.tap, alignment: .leading)
                                        .padding(.horizontal, PhoneTheme.Metric.cardInside)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(PhonePlainStyle())
                                .disabled(locked)
                                .accessibilityIdentifier("build.useProject")
                            }
                            PhoneHairline().padding(.leading, PhoneTheme.Metric.cardInside + 30)
                            picker("Agent", symbol: "sparkles", items: choices.agents, chosen: $agent, id: "build.agent")
                            PhoneHairline().padding(.leading, PhoneTheme.Metric.cardInside + 30)
                            field("Runs on", symbol: "desktopcomputer", value: host, menu: false)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(Text(verbatim: "Runs on \(host)"))
                                .accessibilityIdentifier("build.host")
                        }
                    }
                    group("Note") { noteField }
                    Text(footnote(request))
                        .phoneFont(W.detailSize - 1, lineHeight: 18)
                        .foregroundStyle(tooLong || failure != nil ? C.del : C.mute)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                        .padding(.top, 10)
                        .accessibilityIdentifier(failure == nil ? "build.footnote" : "build.error")
                }
                .padding(.horizontal, PhoneTheme.Metric.side)
                .padding(.top, 4)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) { startButton(request) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(C.surface.ignoresSafeArea())
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationBackground(C.surface)
        .presentationCornerRadius(N.radius)
        .interactiveDismissDisabled(sending)
        .onChange(of: choices) { _, offered in
            // A live sheet cannot adopt a replacement just because the old ID disappeared.
            guard !locked, version == nil, offered.version == nil else { return }
            project = Self.kept(project, in: offered.projects, else: offered.initialProject(named: namedProject))
            agent = Self.kept(agent, in: offered.agents, else: offered.agent)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sheet.build")
    }

    private func footnote(_ request: BuildRequest?) -> String {
        if unconfirmed != nil {
            return request == nil ? "Start unconfirmed. Check Asks on the original Mac." : "Start unconfirmed. Check Asks or resend the same request."
        }
        guard version == choices.version else { return "The Mac or source changed. Reopen Build it." }
        if version != nil, case .post = source, choices.ready,
           bookmark == nil || choices.bookmark(source) != bookmark {
            return "This bookmark can’t be verified. Refresh Bookmarks and reopen Build it."
        }
        if version != nil, choices.ready, !project.isEmpty, request == nil {
            return "The Mac, project or agent changed. Reopen Build it."
        }
        return Self.footnote(choices, project: project, agent: agent, source: source, failure: failure, tooLong: tooLong)
    }

    /// Under the note: the host's refusal, why Start cannot run, or what it does.
    nonisolated static func footnote(
        _ choices: BuildItChoices, project: String, agent: String, source: BuildItSource, failure: String?, tooLong: Bool
    ) -> String {
        if let failure { return "Not started: \(failure)" }
        if tooLong { return "The note is too long: at most \(Limits.buildNoteMaxBytes / 1024) KB." }
        let host = choices.displayHost ?? "your Mac"
        if !choices.ready { return "\(host) is not connected. Build it can start once it is." }
        if choices.projects.isEmpty { return "\(host) has no git project yet. Add one on your Mac, then come back." }
        guard let projectName = choices.displayProjects.first(where: { $0.id == project })?.name else { return "Pick a project." }
        guard let agentName = choices.agents.first(where: { $0.id == agent })?.name else { return "Pick an agent." }
        return "\(host) makes a new workspace in \(projectName), puts \(source.what) in its .context folder, and starts \(agentName) with your note."
    }

    private var head: some View {
        HStack(spacing: 0) {
            Text("Build it")
                .phoneFont(N.titleSize, .semibold)
                .foregroundStyle(C.text)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: N.gap)
            Button("Cancel") { dismiss() }
                .phoneFont(N.cancelSize)
                .foregroundStyle(sending ? C.faint : C.soft)
                .frame(minHeight: PhoneTheme.Metric.tap)
                .buttonStyle(PhonePlainStyle())
                .disabled(sending)
                .accessibilityIdentifier("build.cancel")
        }
        .padding(.horizontal, PhoneTheme.Metric.side)
        .padding(.top, N.headTop)
        .frame(minHeight: N.headHeight)
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: W.groupBottom) {
            Text(title)
                .phoneFont(W.groupSize, .medium)
                .foregroundStyle(C.mute)
                .padding(.leading, 4)
                .accessibilityAddTraits(.isHeader)
            content()
                .background(RoundedRectangle(cornerRadius: PhoneTheme.Metric.cardRadius, style: .continuous).fill(C.raised))
                .overlay(
                    RoundedRectangle(cornerRadius: PhoneTheme.Metric.cardRadius, style: .continuous)
                        .strokeBorder(C.line, lineWidth: PhoneTheme.Metric.hairline))
        }
        .padding(.top, 22)
    }

    /// One row with its name at the left and the choice in a menu at the right.
    private func picker(_ title: String, symbol: String, items: [BuildChoice], chosen: Binding<String>, id: String) -> some View {
        let name = items.first { $0.id == chosen.wrappedValue }?.name
        return Menu {
            ForEach(items) { item in
                Button {
                    chosen.wrappedValue = item.id
                } label: {
                    if item.id == chosen.wrappedValue { Label(item.name, systemImage: "checkmark") } else { Text(item.name) }
                }
            }
        } label: {
            field(title, symbol: symbol, value: name, menu: true)
        }
        .menuStyle(.button)
        .buttonStyle(PhonePlainStyle())
        .disabled(items.isEmpty || locked)
        .accessibilityLabel(title)
        .accessibilityValue(name ?? "None")
        .accessibilityIdentifier(id)
    }

    private func field(_ title: String, symbol: String, value: String?, menu: Bool) -> some View {
        let label = Text(title).phoneFont(16).foregroundStyle(C.text)
        let name = Text(verbatim: value ?? "None").phoneFont(16).foregroundStyle(value == nil ? C.mute : C.soft)
        return HStack(spacing: 12) {
            Image(systemName: symbol)
                .phoneFont(15)
                .foregroundStyle(C.soft)
                .frame(width: 18)
            ViewThatFits(in: .horizontal) {
                HStack {
                    label.fixedSize()
                    Spacer(minLength: 12)
                    name.fixedSize()
                }
                VStack(alignment: .leading, spacing: W.rowLineGap) {
                    label
                    name.lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, W.rowVertical)
            }
            if menu {
                Image(systemName: "chevron.up.chevron.down")
                    .phoneFont(12, .semibold)
                    .foregroundStyle(C.mute)
            }
        }
        .padding(.horizontal, PhoneTheme.Metric.cardInside)
        .frame(maxWidth: .infinity, minHeight: N.rowHeight - 6)
        .contentShape(Rectangle())
    }

    private var noteField: some View {
        ZStack(alignment: .topLeading) {
            if note.isEmpty {
                Text("What should it build?")
                    .phoneFont(16, lineHeight: 22)
                    .foregroundStyle(C.placeholder)
                    .padding(.top, 1)
                    .accessibilityHidden(true)
            }
            TextField("", text: $note, axis: .vertical)
                .textFieldStyle(.plain)
                .phoneFont(16, lineHeight: 22)
                .foregroundStyle(C.text)
                .tint(C.text)
                .lineLimit(5...12)
                .focused($typing)
                .disabled(locked)
                .accessibilityLabel("Note, optional")
                .accessibilityHint("What should it build?")
                .accessibilityIdentifier("build.note")
        }
        .padding(PhoneTheme.Metric.cardInside)
        .contentShape(Rectangle())
        .onTapGesture { typing = true }
    }

    private func startButton(_ request: BuildRequest?) -> some View {
        let canStart = !sending && !tooLong && request != nil
        return Button(action: send) {
            HStack(spacing: 9) {
                if sending {
                    ProgressView().controlSize(.small).tint(C.bg)
                    Text("Starting…")
                        .phoneFont(T.barSize, .semibold)
                } else {
                    Image(systemName: "hammer.fill")
                        .phoneFont(X.barIcon, .semibold)
                    Text(unconfirmed == nil ? "Start" : "Resend same request")
                        .phoneFont(T.barSize, .semibold)
                }
            }
            .foregroundStyle(C.bg)
            .frame(maxWidth: .infinity)
            .phoneMinHeight(T.barHeight, text: T.barSize)
            .background(RoundedRectangle(cornerRadius: T.barRadius, style: .continuous).fill(C.accent))
            .contentShape(RoundedRectangle(cornerRadius: T.barRadius, style: .continuous))
        }
        .buttonStyle(PhonePlainStyle())
        .disabled(!canStart)
        .opacity(canStart || sending ? 1 : T.dimmed)
        // On the button, not on its bar: the bar's ground runs under the keyboard.
        .accessibilityIdentifier("build.start")
        .padding(.horizontal, PhoneTheme.Metric.side)
        .padding(.top, T.barTop)
        .padding(.bottom, T.barBottom)
        .background(C.surface.ignoresSafeArea(edges: .bottom))
    }

    private func send() {
        guard !sending, !tooLong, let checked = self.request else { return }
        let request = unconfirmed ?? checked
        typing = false
        sending = true
        failure = nil
        Task {
            do {
                try await start(request, askID)
                sending = false
                dismiss()
            } catch {
                if request.destination != nil {
                    switch error {
                    case IdeasError.refused, IdeasError.noHost, IdeasError.notConnected: break
                    default: unconfirmed = request
                    }
                }
                failure = Self.reason(error)
                sending = false
            }
        }
    }

    nonisolated static func trimmed(_ note: String) -> String {
        note.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    nonisolated static func reason(_ error: any Error) -> String {
        switch error {
        case let error as IdeasError: error.description
        case ConnectionError.stopped: "Your Mac is not connected."
        default: String(describing: error)
        }
    }
}

/// The post or the idea that Build it starts from, at the top of the sheet.
struct BuildItSourceCard: View {
    var source: BuildItSource

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            switch source {
            case .post(_, let name, let username, let verified, let line, let avatar):
                XAvatar(tile: avatar, name: name, size: 36, marked: true, ring: C.raised)
                VStack(alignment: .leading, spacing: 3) {
                    XAuthorLine(name: name, username: username, verified: verified, date: "", size: 14.5)
                    Text(verbatim: line)
                        .phoneFont(14.5, lineHeight: 20)
                        .foregroundStyle(C.body)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            case .idea(_, let title):
                IdeaBadge(size: 36)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Idea")
                        .phoneFont(12.5, .medium)
                        .foregroundStyle(C.mute)
                    Text(verbatim: title)
                        .phoneFont(16, .medium, lineHeight: 21)
                        .foregroundStyle(C.text)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(PhoneTheme.Metric.cardInside)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: PhoneTheme.Metric.cardRadius, style: .continuous).fill(C.raised))
        .overlay(
            RoundedRectangle(cornerRadius: PhoneTheme.Metric.cardRadius, style: .continuous)
                .strokeBorder(C.line, lineWidth: PhoneTheme.Metric.hairline))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("build.source")
    }
}
