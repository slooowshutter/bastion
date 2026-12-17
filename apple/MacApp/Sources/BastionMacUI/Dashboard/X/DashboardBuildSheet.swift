import BastionKit
import SwiftUI

// Card A1802 (CONTRACTS-18.md 6.3). The sheet of Build it: what it starts
// from at the top (a post's author and first line, an idea's title), the
// project and the agent on the host that holds it, a note of the owner's,
// and Start. Start (⌘↩) sends it and closes the sheet; Esc closes it.

extension DashboardBuildDraft: Identifiable {
    var id: DashboardIdeasItem.ID { source.item }
}

/// The words of Build it and of the Asks page.
enum DashboardAsksWords {
    static let sheetTitle = "Build it"
    static let sheetText = "Can’t verify the Mac, project and agent. Check the selection or reopen Build it."
    static let notePlaceholder = "What should it build?"
    static func noProject(_ host: String) -> String { "\(host) has no project yet. Add one in Settings → Projects." }
    static func noteTooLong(_ bytes: Int) -> String { "The note is too long: \(bytes) bytes, \(Limits.buildNoteMaxBytes) at most." }
    static func starting(_ project: String) -> String { "Starting in \(project)…" }
    static func started(_ project: String) -> String { "Started in \(project)" }
    static func notStarted(_ why: String) -> String { "Build it did not start: \(why)" }

    static func count(_ n: Int) -> String { n == 1 ? "1 ask" : "\(n) asks" }
    static let from = "Every Build it, from a post of X or an idea, and what it became"
    static let reading = "Reading your asks…"
    static let emptyTitle = "No asks yet"
    static let emptyText = "Build it on a post or an idea, on the Ideas page: what it starts shows here, with what it became."
    static let startingWord = "Starting…"
    static func failed(_ why: String) -> String { "Failed: \(why)" }
    static let gone = "A workspace Bastion no longer has"
    static let noNote = "No note"
}

struct DashboardBuildSheet: View {
    let look: DashboardLook
    @State private var draft: DashboardBuildDraft
    /// The source Mac’s name when the sheet was presented.
    let hostName: String
    let start: (DashboardBuildDraft) -> Void
    /// Start was pressed: a second press, or a held ⌘↩, starts nothing more.
    @State private var started = false
    @Environment(\.dismiss) private var dismiss
    @FocusState private var noteFocused: Bool

    init(look: DashboardLook, draft: DashboardBuildDraft, hostName: String, start: @escaping (DashboardBuildDraft) -> Void) {
        self.look = look
        _draft = State(initialValue: draft)
        self.hostName = hostName
        self.start = start
    }

    static let width: CGFloat = 500

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(draft.retryOf == nil ? DashboardAsksWords.sheetTitle : "Try again on \(hostName)").font(look.ui(16, .semibold)).foregroundStyle(look.strong)
            Group {
                if draft.retryOf != nil {
                    Text("Start creates a new workspace and runs the agent again. The earlier workspace and its files stay on the Mac.")
                } else if let dashboard = draft.reviewDashboard {
                    Summary(dashboard: dashboard, draft: draft, hostName: hostName)
                } else {
                    Text(DashboardAsksWords.sheetText)
                }
            }
            .font(look.ui(12.5)).foregroundStyle(look.soft).lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 4)
            .accessibilityIdentifier("build.summary")
            source.padding(.top, 16)
            field("Project", aside: draft.retryOf == nil ? nil : "on \(hostName)") {
                if draft.projects.isEmpty {
                    Text(draft.retryOf == nil ? "No project is available. Check the names in Settings → Projects." : DashboardAsksWords.noProject(hostName))
                        .font(look.ui(12.5)).foregroundStyle(look.amber).fixedSize(horizontal: false, vertical: true)
                } else {
                    menu(draft.project(draft.projectID), glyph: "folder", id: "build.project") {
                        ForEach(draft.projects, id: \.projectID) { project in
                            choice(PairSheetModel.shown(project.name), on: project.projectID == draft.projectID) { draft.choose(project) }
                        }
                    }
                    if let named = draft.suggestedProject, draft.retryOf == nil {
                        Button { draft.choose(named) } label: {
                            Text(verbatim: "Use \(PairSheetModel.shown(named.name))")
                                .font(look.ui(12.5, .medium)).foregroundStyle(look.strong)
                                .lineLimit(1).truncationMode(.middle)
                        }
                        .buttonStyle(.plain)
                        .disabled(started)
                        .accessibilityIdentifier("build.useProject")
                    }
                }
            }
            .padding(.top, 18)
            field("Agent") {
                menu(draft.agents.first { $0.agentID == draft.agentID }.map(DashboardAsks.agentName) ?? "Choose an agent", glyph: "sparkle", id: "build.agent") {
                    ForEach(Array(draft.agents.enumerated()), id: \.element.agentID) { index, agent in
                        choice(DashboardAsks.agentName(agent) + (index == 0 ? " (default)" : ""), on: agent.agentID == draft.agentID) { draft.agentID = agent.agentID }
                    }
                }
            }
            .padding(.top, 14)
            field("Note", aside: "optional") {
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $draft.note)
                        .font(look.ui(13))
                        .foregroundStyle(look.ink)
                        .scrollContentBackground(.hidden)
                        .focused($noteFocused)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 7)
                        .accessibilityIdentifier("build.note")
                    if draft.note.isEmpty {
                        Text(DashboardAsksWords.notePlaceholder)
                            .font(look.ui(13)).foregroundStyle(look.faint)
                            .padding(.horizontal, 11).padding(.vertical, 7)
                            .allowsHitTesting(false)
                    }
                }
                .frame(height: 104)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(look.card))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(draft.noteFits ? (noteFocused ? look.hairlineStrong : look.hairline) : look.red, lineWidth: noteFocused ? 1 : 0.5))
                if !draft.noteFits {
                    Text(DashboardAsksWords.noteTooLong(draft.note.utf8.count)).font(look.ui(12)).foregroundStyle(look.red).padding(.top, 6)
                }
            }
            .padding(.top, 14)
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(.plain)
                    .font(look.ui(13, .medium)).foregroundStyle(look.strong)
                    .padding(.horizontal, 12).frame(height: 30)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(look.wash))
                    .keyboardShortcut(.cancelAction)
                Button {
                    guard !started else { return }
                    started = true
                    start(draft)
                    dismiss()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "hammer").font(.system(size: 11, weight: .semibold))
                        Text("Start").font(look.ui(13, .medium))
                    }
                    .foregroundStyle(DashboardLook.mix(look.tokens.raised, 0.16, look.tokens.sheet))
                    .padding(.horizontal, 14).frame(height: 30)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(draft.canStart && !started ? look.ink : look.faint))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!draft.canStart || started)
                .keyboardShortcut(.return, modifiers: .command)
                .help("Start (⌘↩)")
                .accessibilityIdentifier("build.start")
            }
            .padding(.top, 20)
        }
        .padding(22)
        .frame(width: Self.width)
        .background(DashboardLook.mix(look.tokens.raised, 0.16, look.tokens.sheet))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("build.sheet")
    }

    private struct Summary: View {
        @ObservedObject var dashboard: DashboardModel
        let draft: DashboardBuildDraft
        let hostName: String

        var body: some View {
            let text = DashboardAsks.of(dashboard).buildSummary(draft, hostName: hostName) ?? DashboardAsksWords.sheetText
            Text(verbatim: text)
        }
    }

    /// What it starts from: the post's author and first line, or the idea's title and first line.
    private var source: some View {
        HStack(alignment: .top, spacing: 10) {
            switch draft.source.item {
            case .post:
                DashboardXMark(size: 13, color: look.strong)
                    .frame(width: 30, height: 30)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(look.wash))
            case .idea:
                DashboardIdeaBadge(look: look, size: 30)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(draft.source.title).font(look.ui(13, .semibold)).foregroundStyle(look.strong).lineLimit(1)
                    if !draft.source.handle.isEmpty {
                        Text(draft.source.handle).font(look.ui(12.5)).foregroundStyle(look.soft).lineLimit(1)
                    }
                }
                if !draft.source.detail.isEmpty {
                    Text(draft.source.detail).font(look.ui(12.5)).foregroundStyle(look.soft).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(look.wash))
    }

    private func field<Content: View>(_ label: String, aside: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(label).font(look.ui(12.5, .medium)).foregroundStyle(look.body)
                if let aside { Text(aside).font(look.ui(12)).foregroundStyle(look.muted) }
            }
            content()
        }
    }

    private func menu<Items: View>(_ title: String, glyph: String, id: String, @ViewBuilder items: () -> Items) -> some View {
        Menu {
            items()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: glyph).font(.system(size: 11, weight: .medium)).foregroundStyle(look.soft)
                Text(title).font(look.ui(13)).foregroundStyle(look.strong).lineLimit(1)
                Spacer(minLength: 8)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(look.muted)
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(look.card))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(look.hairline, lineWidth: 0.5))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .accessibilityIdentifier(id)
    }

    private func choice(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if on { Label(title, systemImage: "checkmark") } else { Text(title) }
        }
    }
}
