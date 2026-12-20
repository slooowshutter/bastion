import AppKit
import BastionKit
import SwiftUI

// The top of Home in the quiet design: the question, then one box that starts a task in a new workspace.
// The box is the Projects page's composer (`HomeWorkspaceStart`) in another dress: the same checks of the Mac,
// the project and the model, and the same review before anything is sent.

/// The lengths of Home's column in the quiet design.
enum QuietHomeMetrics {
    /// One column of reading width, in the middle of the page.
    static let column: CGFloat = 720
    static let side: CGFloat = 24
    static let top: CGFloat = 16
    static let partGap: CGFloat = 28
    /// A row's words start this far inside the column: its wash under the pointer reaches the column's edge.
    static let inset: CGFloat = 8
    static let headline: CGFloat = 22
    static let headlineGap: CGFloat = 16
    static let boxRadius: CGFloat = 10
    static let boxInset: CGFloat = 14
    static let boxFont: CGFloat = 14
    static let boxFoot: CGFloat = 8
    static let send: CGFloat = 26
}

private typealias Q = QuietHomeMetrics

/// "What's next?" and the box under it.
struct QuietHomeStart: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var work: NeedsYouWork
    @State private var picked: AgentsProject.ID?
    @State private var start: HomeWorkspaceStart?
    /// The words while no composer holds them (none could be made yet: the Mac is not connected, the app is behind).
    @State private var draft = ""
    @State private var visible = false
    /// The owner clicked into a box with no composer: the composer made for that click takes the keyboard.
    @State private var takesKeys = false
    @Environment(\.notionTokens) private var tokens

    static let headline = "What's next?"
    static let prompt = "Describe a task. An agent starts on it in a new workspace."

    var body: some View {
        let items = projects
        let current = items.first { $0.id == picked }
            ?? WorkspaceMachineDefault.preferred(in: items, model: model).flatMap { id in items.first { $0.id == id } }
            ?? items.first
        VStack(alignment: .leading, spacing: Q.headlineGap) {
            Text(Self.headline)
                .font(tokens.ui(Q.headline, .semibold))
                .foregroundStyle(Color(tokens.text))
                .padding(.leading, Q.inset)
                .accessibilityAddTraits(.isHeader)
            Group {
                if let start {
                    QuietStartLive(start: start, project: chip(items, current), machine: current?.project.machine ?? "",
                                   takesKeys: takesKeys, renew: { remake(current) })
                        .id(ObjectIdentifier(start))
                } else {
                    QuietStartBox(text: $draft, editable: current != nil, submit: { begin(current) }, entered: {
                        // A composer is made only while the app is in front: the click that brings it there asks again.
                        remake(current)
                        takesKeys = start != nil
                    }) {
                        chip(items, current)
                    } foot: {
                        QuietStartFoot(note: current.map { "Runs on \($0.project.machine)" } ?? "Add a project first", ready: false,
                                       action: { begin(current) })
                    }
                }
            }
        }
        .onAppear {
            visible = true
            remake(current)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if start == nil { remake(current) }
        }
        .onDisappear {
            // As the Projects page's composer: it never outlives its page.
            visible = false
            start?.dismiss()
            start = nil
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.start")
    }

    /// The Git projects a workspace can be made in.
    private var projects: [HomeProjectSummary] {
        HomeProjectSummary.make(hosts: work.source.hosts(), machines: work.source.machines(), rows: [])
            .filter { $0.projectKind == .git && !$0.unavailable && !$0.ambiguous }
    }

    @ViewBuilder
    private func chip(_ items: [HomeProjectSummary], _ current: HomeProjectSummary?) -> some View {
        if let current {
            // With the same name on two Macs, each says which.
            let twice = Set(items.map(\.project.name)).count < items.count
            QuietChip(symbol: "folder", title: current.project.name, id: "home.start.project") {
                ForEach(items) { item in
                    Button(twice ? item.project.title : item.project.name) {
                        picked = item.id
                        remake(item)
                    }
                }
            }
        }
    }

    /// A fresh composer for `item`, with the words written so far. One at work is left alone.
    private func remake(_ item: HomeProjectSummary?) {
        guard start?.busy != true else { return }
        let words = start.map(\.draft) ?? draft
        start?.dismiss()
        start = nil
        draft = words
        guard let item, let controller = model.owner?.work else { return }
        let mounted = $visible
        guard let made = HomeWorkspaceStart(item, controller: controller, model: model, selected: { mounted.wrappedValue }) else { return }
        made.edit(words)
        start = made
        draft = ""
    }

    /// Return in a box with no composer: one is tried again, and the owner hears why when none comes.
    private func begin(_ item: HomeProjectSummary?) {
        remake(item)
        if start == nil, !draft.allSatisfy(\.isWhitespace) {
            model.owner?.work?.notice("Check the selected Mac, project and organization first.")
        }
    }
}

/// The box with a composer behind it: write, review, then the steps of the start.
private struct QuietStartLive<Project: View>: View {
    @ObservedObject var start: HomeWorkspaceStart
    let project: Project
    let machine: String
    let takesKeys: Bool
    let renew: () -> Void
    @Environment(\.notionTokens) private var tokens

    var body: some View {
        let valid = start.sameTarget
        VStack(alignment: .leading, spacing: Q.boxFoot) {
            QuietStartBox(text: Binding(get: { start.draft }, set: { start.edit($0) }),
                          editable: start.phase == .editing && start.review == nil, takesKeys: takesKeys, submit: submit, entered: {}) {
                if start.phase == .editing, start.review == nil {
                    project
                    model
                }
            } foot: {
                foot
            }
            if let issue = start.issue {
                Text(verbatim: issue)
                    .font(tokens.ui(NotionMetrics.smallFont))
                    .foregroundStyle(NotionTone.orange.quietDot)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, Q.inset)
                    .accessibilityIdentifier("home.start.issue")
            }
        }
        .task { await start.prepare() }
        // The Mac, the project or the place changed under the box: a fresh composer takes the words.
        .onChange(of: valid) { _, valid in if !valid { renew() } }
        .onChange(of: start.phase == .sent) { _, sent in if sent { renew() } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            if start.busy { start.interrupt() }
        }
    }

    private func submit() {
        if let review = start.review { start.confirm(review) } else { start.showReview() }
    }

    @ViewBuilder private var model: some View {
        let choices = start.options
        let chosen = start.option.flatMap { choices.contains($0) ? $0 : nil }
        QuietChip(symbol: nil, title: chosen.map { $0.effort.isEmpty ? $0.model.name : "\($0.model.name) · \($0.effort)" } ?? "Choose a model",
                  id: "home.start.model") {
            ForEach(choices) { option in
                Button { start.choose(option) } label: { Text(verbatim: option.label) }
            }
            Divider()
            Button("Refresh models", action: start.refresh)
        }
    }

    @ViewBuilder private var foot: some View {
        if start.busy {
            HStack(spacing: NotionMetrics.buttonGap) {
                NotionSpinner(size: NotionMetrics.spinner, label: "")
                Text(verbatim: progress).font(tokens.ui(NotionMetrics.smallFont)).foregroundStyle(Color(tokens.soft))
                NotionButton("Stop", small: true, action: start.interrupt)
                    .help("Stop the remaining steps. This cannot undo work already requested.")
            }
            .accessibilityIdentifier("home.start.progress")
        } else if start.phase == .stopped {
            NotionButton("Start over", small: true, action: renew)
        } else if let review = start.review {
            HStack(spacing: NotionMetrics.buttonGap) {
                Text(verbatim: "New workspace in \(start.choice.project.name) on \(machine), with \(review.option.model.name)")
                    .font(tokens.ui(NotionMetrics.smallFont))
                    .foregroundStyle(Color(tokens.soft))
                    .lineLimit(1)
                    .truncationMode(.middle)
                NotionButton("Back", small: true) { start.back(review) }
                    .accessibilityIdentifier("home.start.back")
                NotionButton("Create and send", kind: .primary, small: true) { start.confirm(review) }
                    .accessibilityIdentifier("home.start.confirm")
            }
        } else {
            QuietStartFoot(note: start.oversized ? "Too long for a first message" : "Runs on \(machine)", ready: start.canReview,
                           action: start.showReview)
        }
    }

    private var progress: String {
        switch start.phase {
        case .creating: "Creating the workspace…"
        case .setup: "Waiting for the workspace…"
        case .chat, .waiting: "Creating the first chat…"
        case .sending: "Sending the first message…"
        default: ""
        }
    }
}

/// The box: the words, and under them the choices at the left and the way out at the right.
private struct QuietStartBox<Chips: View, Foot: View>: View {
    @Binding var text: String
    let editable: Bool
    var takesKeys = false
    let submit: () -> Void
    /// The keyboard came into the field.
    var entered: () -> Void = {}
    @ViewBuilder let chips: Chips
    @ViewBuilder let foot: Foot
    @FocusState private var focused: Bool
    @Environment(\.notionTokens) private var tokens

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Q.boxRadius)
        VStack(alignment: .leading, spacing: 0) {
            // The field's own prompt takes the color of the text: the quiet one is drawn under an empty field.
            TextField("First message", text: $text, prompt: Text(verbatim: ""), axis: .vertical)
                .textFieldStyle(.plain)
                .font(tokens.ui(Q.boxFont))
                .lineLimit(2...10)
                .focused($focused)
                .onSubmit(submit)
                .disabled(!editable)
                .background(alignment: .topLeading) {
                    if text.isEmpty {
                        Text(QuietHomeStart.prompt).font(tokens.ui(Q.boxFont)).foregroundStyle(Color(tokens.faint)).lineLimit(1)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.horizontal, Q.boxInset)
                .padding(.top, Q.boxInset - 2)
                .accessibilityLabel("First message")
                .accessibilityIdentifier("home.start.message")
            HStack(spacing: 2) {
                chips
                Spacer(minLength: Q.boxFoot)
                foot
            }
            .padding(Q.boxFoot)
        }
        .background(shape.fill(tokens.tintShade))
        .overlay(shape.strokeBorder(focused ? tokens.pressShade : tokens.lineShade, lineWidth: 1))
        .contentShape(shape)
        .onTapGesture { focused = true }
        .onAppear { if takesKeys { focused = true } }
        .onChange(of: focused) { _, on in if on { entered() } }
    }
}

/// The right end of the box at rest: where the task runs, and the round button that starts it.
private struct QuietStartFoot: View {
    let note: String
    let ready: Bool
    let action: () -> Void
    @Environment(\.notionTokens) private var tokens

    var body: some View {
        HStack(spacing: Q.boxInset - 2) {
            Text(verbatim: note).font(tokens.ui(NotionMetrics.smallFont)).foregroundStyle(Color(tokens.faint)).lineLimit(1)
            Button(action: action) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color(tokens.window))
                    .frame(width: Q.send, height: Q.send)
                    .background(Circle().fill(Color(tokens.text)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .opacity(ready ? 1 : NotionMetrics.disabledAlpha)
            .disabled(!ready)
            .help("Review, then create the workspace and send")
            .accessibilityLabel("Start")
            .accessibilityIdentifier("home.start.send")
        }
    }
}

/// A choice of the box: its word and a small arrow, a wash under the pointer, its menu under it.
private struct QuietChip<Items: View>: View {
    let symbol: String?
    let title: String
    let id: String
    @ViewBuilder let items: Items
    @Environment(\.notionTokens) private var tokens
    @State private var hovering = false

    var body: some View {
        Menu {
            items
        } label: {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol).font(.system(size: 11)) }
                Text(verbatim: title).font(tokens.ui(Quiet.text)).lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).opacity(0.7)
            }
            .foregroundStyle(Color(tokens.soft))
            .padding(.horizontal, Q.inset)
            .frame(height: Quiet.button)
            .background(RoundedRectangle(cornerRadius: Quiet.radius).fill(hovering ? tokens.tintShade : .clear))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hovering = $0 }
        .accessibilityLabel(title)
        .accessibilityIdentifier(id)
    }
}
