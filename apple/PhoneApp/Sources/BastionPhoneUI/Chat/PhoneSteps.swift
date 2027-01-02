import BastionKit
import SwiftUI
import UniformTypeIdentifiers

#if canImport(UIKit)
import UIKit
#elseif os(macOS)
import AppKit
#endif

// The agent's work between two texts, as Conductor draws it (5 Dec 2026): the thoughts and tool calls that follow
// each other make one pill, "› 4 tools, 2 thoughts" with an icon for each kind. Open, each step shows its icon, its
// label and a one-line preview. A tap on a thought shows it inline; on a call, its input and output, clamped. A tap on
// one of those blocks pushes it full screen, with Copy.

private typealias C = PhoneTheme.Color
private typealias S = PhoneTheme.Steps

extension PhoneTheme {
    enum Steps {
        static let pillHeight: CGFloat = 32
        static let pillSide: CGFloat = 2
        static let chevron: CGFloat = 10
        static let titleSize: CGFloat = 14
        static let kindIcon: CGFloat = 13
        static let kindGap: CGFloat = 6
        static let gap: CGFloat = 8
        static let markSize: CGFloat = 12.5
        /// The rule at the left of the open steps runs under the chevron of the pill.
        static let ruleInset: CGFloat = 17
        static let listIndent: CGFloat = 10
        static let listTop: CGFloat = 4
        static let rowHeight: CGFloat = 36
        static let icon: CGFloat = 13
        static let iconWidth: CGFloat = 18
        static let labelSize: CGFloat = 14
        static let previewSize: CGFloat = 12.5
        static let previewSide: CGFloat = 7
        static let previewVertical: CGFloat = 3
        static let previewRadius: CGFloat = 6
        static let thoughtSize: CGFloat = 14
        static let thoughtLine: CGFloat = 21
        /// A thought inline, and a call's input or output: past these lines, the rest is a tap away.
        static let thoughtLines = 12
        static let blockLines = 6
        static let blockSize: CGFloat = 12.5
        static let blockLine: CGFloat = 17
        static let blockInside: CGFloat = 10
        static let blockRadius: CGFloat = 10
        static let blockGap: CGFloat = 10
        static let captionSize: CGFloat = 11.5
        static let captionGap: CGFloat = 5
        static let expandIcon: CGFloat = 10
        static let detailBottom: CGFloat = 10
        /// The characters of one line of a block at the standard text size. ponytail: a guess that only decides
        /// whether "Show all" shows; the clamp itself is the text's own `lineLimit`.
        static let lineChars = 40
        static let open: Double = 0.22
        static let screenSize: CGFloat = 13
        static let screenLine: CGFloat = 19
        static let screenTitle: CGFloat = 16
        static let screenSubtitle: CGFloat = 12
        static let screenVertical: CGFloat = 14
        /// The title of the full screen keeps clear of Back and Copy.
        static let screenTitleSide: CGFloat = 116
        static let copySize: CGFloat = 14
        static let copyHeight: CGFloat = 32
        static let copySide: CGFloat = 12
        static let copied: Double = 1.6
    }
}

// MARK: Values

/// One step of the agent's work: a thought, or one tool call.
struct PhoneStep: Sendable, Equatable, Identifiable {
    enum Kind: Sendable, Equatable {
        case thought, run, read, edit, search, tool

        var action: String? {
            switch self {
            case .run: "run"
            case .read: "read"
            case .edit: "edit"
            case .search: "search"
            case .thought, .tool: nil
            }
        }

        var symbol: String {
            switch self {
            case .thought: "brain"
            case .run: "terminal"
            case .read: "doc.text"
            case .edit: "pencil"
            case .search: "magnifyingglass"
            case .tool: "wrench.adjustable"
            }
        }

        /// A call's kind from its verb (`ToolLine.verb`). Fetch, agent, question, plan and outside tools share the
        /// wrench.
        static func of(verb: String) -> Kind {
            switch verb {
            case "Ran": .run
            case "Read": .read
            case "Edited": .edit
            case "Searched": .search
            default: .tool
            }
        }
    }

    var id: String
    var kind: Kind
    /// "Thinking", "Thought"; for a call, its verb: "Ran", "Read", "Edited".
    var label: String
    /// The line in the pill: the start of a thought, a command, a file, a pattern.
    var preview: String
    /// A thought whole. Empty for a call and for a hidden thought.
    var text = ""
    /// A call's input as the owner reads it: the command of a run, else the input printed again.
    var input = ""
    var output = ""
    var outputCut = false
    var status = ToolLineStatus.done
    var editCount: EditCount?
    var recordedResult: String?
    private(set) var hubCall: HubCallName?
    var duration: String?
    var observed = false
    var redacted = false

    init(
        id: String, kind: Kind, label: String, preview: String, text: String = "", input: String = "", output: String = "",
        outputCut: Bool = false, status: ToolLineStatus = .done, redacted: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.label = label
        self.preview = redacted ? "" : preview
        self.text = redacted ? "" : text
        self.input = input
        self.output = output
        self.outputCut = outputCut
        self.status = status
        self.redacted = redacted
    }

    init(_ row: ReasoningRow) {
        self.init(
            id: row.id, kind: .thought, label: row.title, preview: row.preview, text: row.text,
            status: row.isStreaming ? .running : .done, redacted: row.redacted)
    }

    init(_ line: ToolLine) {
        self.init(
            id: line.id, kind: .of(verb: line.verb), label: line.verb, preview: line.name,
            input: line.command.isEmpty ? Self.printed(line.inputJSON) : line.command, output: line.output,
            outputCut: line.outputCut, status: line.status)
        editCount = line.editCount
        recordedResult = line.recordedResult
        hubCall = line.hubCall
    }

    var symbol: String {
        guard !redacted, hubCall == nil else { return kind.symbol }
        switch label {
        case "Asked an agent": return "person.2"
        case "Fetched": return "globe"
        case "Planned": return "checklist"
        case "Read" where preview == "view_image" || UTType(filenameExtension: (preview as NSString).pathExtension)?.conforms(to: .image) == true:
            return "photo"
        default: return kind.symbol
        }
    }

    var spokenLabel: String {
        let name = hubCall.map { "Server \($0.server), tool \($0.tool)" } ?? preview
        return [label, redacted ? "" : name, status.label, editCount?.accessibilityLabel ?? "",
                redacted ? "" : recordedResult ?? "", duration.map { "Duration \($0)" } ?? ""]
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// A JSON input printed again, a key a line, as the approval card prints one; the text as it is when it is no
    /// JSON object, and nothing for `{}`.
    static func printed(_ json: String) -> String {
        guard let data = json.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return json }
        guard !object.isEmpty,
            let pretty = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        else { return "" }
        return String(decoding: pretty, as: UTF8.self)
    }

    /// The lines of `text`, between its line ends.
    static func lineCount(_ text: String) -> Int {
        text.split(separator: "\n", omittingEmptySubsequences: false).count
    }

    /// The lines `text` takes when a line holds `chars` characters.
    static func lines(of text: String, chars: Int) -> Int {
        let chars = max(1, chars)
        return text.split(separator: "\n", omittingEmptySubsequences: false).reduce(0) { $0 + max(1, ($1.count + chars - 1) / chars) }
    }
}

/// Thoughts and tool groups that follow each other, gathered into one block of the chat (`PhoneRoot.chatBlocks`).
struct PhoneStepGroup {
    static let thoughtsKey = "phone.chat.thinking"
    static let openKey = "phone.chat.toolsOpen"
    // The fixture clears its own suite on launch. Never inherit a live chat's preference there.
    @MainActor static let openStore: UserDefaults? = {
        #if DEBUG || targetEnvironment(simulator)
        if PhoneRoot.start(for: ProcessInfo.processInfo.arguments) == .fixture {
            return UserDefaults(suiteName: FixtureHost.defaultsSuite)
        }
        #endif
        return nil
    }()

    private(set) var id = ""
    private(set) var steps: [PhoneStep] = []
    private var rows = 0
    /// The title of a group of one row: the tool group's own (`ToolsRow.title`) for one call, the thought's.
    private var single = ""
    private var running = false
    private var failed = false

    var isEmpty: Bool { rows == 0 }

    mutating func add(_ row: ReasoningRow) {
        begin(row.id)
        single = row.title
        running = running || row.isStreaming
        steps.append(PhoneStep(row))
    }

    mutating func add(_ row: ToolsRow, observed: LoadedToolCall.Observations? = nil) {
        begin(row.id)
        single = row.lines.count <= 1 ? row.title : ""
        running = running || row.running
        failed = failed || row.failed > 0
        for line in row.lines {
            var step = PhoneStep(line.forDisplay)
            if let call = observed?[line] {
                step.observed = true
                step.duration = call.duration
            }
            steps.append(step)
        }
    }

    private mutating func begin(_ rowID: String) {
        if rows == 0 { id = rowID }
        rows += 1
    }

    /// One row: its own title. More: "4 tools, 2 thoughts".
    var title: String {
        if rows == 1, !single.isEmpty { return single }
        let thoughts = steps.filter { $0.kind == .thought }.count
        let tools = steps.count - thoughts
        return [(tools, "tool"), (thoughts, "thought")].filter { $0.0 > 0 }.map { "\($0.0) \($0.1)\($0.0 == 1 ? "" : "s")" }
            .joined(separator: ", ")
    }

    var status: String { running ? "running" : failed ? "failed" : "done" }

    /// Project the cached group for display. Keep its ID, outcomes and measured calls intact.
    static func withoutThoughts(_ entry: PhoneChatEntry) -> PhoneChatEntry? {
        guard case .tool(_, _, let steps) = entry.block, steps.contains(where: { $0.kind == .thought }) else { return entry }
        var group = PhoneStepGroup()
        for step in steps where step.kind != .thought {
            group.begin(entry.id)
            group.steps.append(step)
            group.running = group.running || step.status == .running
            group.failed = group.failed || step.status == .failed || step.status == .declined
        }
        guard !group.isEmpty else { return nil }
        var visible = entry
        visible.block = .tool(title: group.title, status: group.status, steps: group.steps)
        return visible
    }

    /// Only a result recorded for this chat can describe the whole folded group.
    static func foldedResult(_ steps: [PhoneStep], status: String) -> String? {
        guard status == "done", steps.count == 1, let step = steps.first,
              step.observed, step.status == .done, step.kind != .thought, !step.outputCut, !step.redacted,
              let result = step.recordedResult, !result.isEmpty else { return nil }
        return result
    }

    var entry: PhoneChatEntry { PhoneChatEntry(id: id, block: .tool(title: title, status: status, steps: steps)) }
}

/// A block of a step that the chat pushes full screen.
struct PhoneStepDetail: Hashable, Sendable {
    /// "Output", "Input", "Thought".
    var title: String
    /// The step: "Ran npm test".
    var step: String
    var text: String
    var thoughtID: String?
    var route: PhoneAttachmentTarget.Route?

    // Navigation keeps the identity only. A thought can be redacted by its final event.
    func current(in blocks: [PhoneChatEntry], on source: PhoneAttachmentTarget.Route?, hidesThoughts: Bool) -> Self? {
        guard let thoughtID else { return self }
        guard !hidesThoughts, !thoughtID.isEmpty, route == source else { return nil }
        if let route, let source {
            guard route.recordID.utf8.elementsEqual(source.recordID.utf8),
                  route.workspaceID.utf8.elementsEqual(source.workspaceID.utf8),
                  route.chatID.utf8.elementsEqual(source.chatID.utf8) else { return nil }
        }
        var current: Self?
        for entry in blocks {
            guard case .tool(_, _, let steps) = entry.block else { continue }
            for step in steps where step.id == thoughtID {
                guard current == nil, step.id.utf8.elementsEqual(thoughtID.utf8),
                      step.kind == .thought, !step.redacted, !step.text.isEmpty else { return nil }
                var detail = self
                detail.step = step.label
                detail.text = step.text
                current = detail
            }
        }
        return current
    }

    var lines: String {
        let count = PhoneStep.lineCount(text)
        return count == 1 ? "1 line" : "\(count) lines"
    }

    var subtitle: String { [step, lines].filter { !$0.isEmpty }.joined(separator: " · ") }
}

private struct PhoneOpenStepKey: EnvironmentKey {
    static let defaultValue: (@MainActor @Sendable (PhoneStepDetail) -> Void)? = nil
}

extension EnvironmentValues {
    /// Pushes a block of a step full screen. Set by the chat; nil in the pictures, where a tap does nothing.
    var phoneOpenStep: (@MainActor @Sendable (PhoneStepDetail) -> Void)? {
        get { self[PhoneOpenStepKey.self] }
        set { self[PhoneOpenStepKey.self] = newValue }
    }
}

// MARK: The pill and its steps

struct PhoneStepsView: View {
    var title: String
    var status: String
    var steps: [PhoneStep]

    // Only a group opened by the preference must fold when a thought joins it mid-turn.
    private enum Disclosure { case automatic, opened, closed }
    @State private var disclosure: Disclosure
    @State private var shown: Set<String>
    @Environment(\.phoneOpenStep) private var push
    @Environment(\.phoneStepFiles) private var files
    @Environment(\.dynamicTypeSize) private var setting

    /// `open` and `shown`: how the pictures draw it.
    init(
        title: String, status: String, steps: [PhoneStep], open: Bool = false, shown: Set<String> = [],
        openTools: Bool = false
    ) {
        self.title = title
        self.status = status
        self.steps = steps
        let automatic = openTools && Self.toolsOnly(steps)
        _disclosure = State(initialValue: open ? .opened : automatic ? .automatic : .closed)
        _shown = State(initialValue: shown)
    }

    private static func toolsOnly(_ steps: [PhoneStep]) -> Bool {
        !steps.isEmpty && !steps.contains { $0.kind == .thought }
    }

    private var open: Bool {
        switch disclosure {
        case .automatic: Self.toolsOnly(steps)
        case .opened: true
        case .closed: false
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            pill
            if open && !steps.isEmpty {
                list.transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .onChange(of: Self.toolsOnly(steps)) { _, onlyTools in
            if onlyTools, !shown.isEmpty { shown.formIntersection(steps.map(\.id)) }
        }
    }

    /// Count calls by kind, never the number of files or commands in their inputs.
    private var summary: (kinds: [PhoneStep.Kind], failures: Int, actions: String) {
        var kinds: [PhoneStep.Kind] = []
        var counts: [PhoneStep.Kind: Int] = [:]
        var failures = 0
        for step in steps {
            if !kinds.contains(step.kind) { kinds.append(step.kind) }
            if step.status == .failed || step.status == .declined { failures += 1 }
            if step.observed { counts[step.kind, default: 0] += 1 }
        }
        let actions = kinds.compactMap { kind -> String? in
            guard steps.count > 1, let action = kind.action, let count = counts[kind] else { return nil }
            return "\(count) \(action) \(count == 1 ? "call" : "calls")"
        }
        return (kinds, failures, actions.joined(separator: " · "))
    }

    private var pill: some View {
        let (kinds, failures, actions) = summary
        let result = open ? nil : PhoneStepGroup.foldedResult(steps, status: status)
        let label = [title, status == "done" && result == nil ? "" : status,
                     status == "running" && failures > 0 ? "\(failures) failed" : "", actions, result ?? ""]
        return Button {
            withAnimation(.snappy(duration: S.open)) { disclosure = open ? .closed : .opened }
        } label: {
            VStack(alignment: .leading, spacing: S.listTop) {
                ViewThatFits(in: .horizontal) {
                    header(kinds: kinds, failures: failures, result: result).fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: S.listTop) {
                        header(kinds: [], failures: failures)
                        if let result {
                            success(result)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.leading, S.ruleInset)
                        }
                    }
                }
                if !actions.isEmpty {
                    Text(verbatim: actions)
                        .phoneFont(S.markSize).foregroundStyle(C.soft)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, S.ruleInset)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .disabled(steps.isEmpty)
        .accessibilityLabel(Text(verbatim: label.filter { !$0.isEmpty }.joined(separator: ", ")))
        .accessibilityValue(steps.isEmpty ? "" : open ? "Open" : "Closed")
        .accessibilityIdentifier("chat.steps")
    }

    private func success(_ result: String) -> some View {
        Label {
            resultLabel(result)
        } icon: {
            Image(systemName: "checkmark.circle.fill").phoneFont(S.markSize).foregroundStyle(C.add)
        }
        .labelStyle(PhoneStepMarkStyle())
    }

    private func header(kinds: [PhoneStep.Kind], failures: Int, result: String? = nil) -> some View {
        HStack(spacing: S.gap) {
            Image(systemName: "chevron.right")
                .phoneFont(S.chevron, .bold)
                .foregroundStyle(C.mute)
                .rotationEffect(.degrees(open ? 90 : 0))
            Text(title)
                .phoneFont(S.titleSize, .medium)
                .foregroundStyle(C.soft)
                .lineLimit(1)
                .layoutPriority(1)
            if !kinds.isEmpty {
                HStack(spacing: S.kindGap) {
                    ForEach(kinds, id: \.self) { kind in
                        Image(systemName: kind.symbol).phoneFont(S.kindIcon, .medium).foregroundStyle(C.mute)
                    }
                }
                .fixedSize()
                .accessibilityHidden(true)
            }
            if status == "running" {
                ProgressView().controlSize(.mini).tint(C.mute)
            }
            if let result { success(result) }
            if failures > 0 || status == "failed" {
                Label(failures > 1 ? "\(failures) failed" : "failed", systemImage: "xmark.circle.fill")
                    .labelStyle(PhoneStepMarkStyle())
                    .phoneFont(S.markSize, .medium)
                    .foregroundStyle(C.del)
                    .fixedSize()
            }
        }
        .padding(.horizontal, S.pillSide)
        .frame(minHeight: S.pillHeight)
        .contentShape(Rectangle())
        .tapTarget(height: S.pillHeight)
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(steps) { step in
                row(step)
                if let files, let link = files.files[step.id], link.matches(step) {
                    Button { files.open(link) } label: {
                        Label("View changes", systemImage: "doc.text.magnifyingglass")
                            .phoneFont(S.titleSize, .medium)
                            .foregroundStyle(C.accent)
                            .frame(minHeight: PhoneTheme.Metric.tap)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PhonePlainStyle())
                    .padding(.leading, S.iconWidth + S.gap)
                    .accessibilityLabel(Text(verbatim: "View changes to " + link.file.path))
                    .accessibilityIdentifier("chat.step.changes." + step.id)
                }
                if shown.contains(step.id) {
                    detail(step).transition(.opacity)
                }
            }
        }
        .padding(.leading, S.listIndent)
        .overlay(alignment: .leading) { Rectangle().fill(C.lineStrong).frame(width: PhoneTheme.Metric.hairline) }
        .padding(.leading, S.ruleInset)
        .padding(.top, S.listTop)
    }

    private func row(_ step: PhoneStep) -> some View {
        Button {
            withAnimation(.snappy(duration: S.open)) {
                if shown.contains(step.id) { shown.remove(step.id) } else { shown.insert(step.id) }
            }
        } label: {
            Group {
                if let call = step.hubCall, !step.redacted {
                    ViewThatFits(in: .horizontal) {
                        rowLine(step)
                        VStack(alignment: .leading, spacing: S.listTop) {
                            rowLine(step, below: true)
                            service(call).padding(.leading, S.iconWidth + S.gap)
                        }
                        .padding(.vertical, S.previewVertical)
                    }
                } else if let result = step.recordedResult, !step.redacted {
                    ViewThatFits(in: .horizontal) {
                        rowLine(step)
                        VStack(alignment: .leading, spacing: S.listTop) {
                            rowLine(step, below: true)
                            resultLabel(result)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.leading, S.iconWidth + S.gap)
                        }
                        .padding(.vertical, S.previewVertical)
                    }
                } else {
                    rowLine(step)
                }
            }
            .frame(maxWidth: .infinity, minHeight: S.rowHeight, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel(Text(verbatim: step.spokenLabel))
        .accessibilityValue(shown.contains(step.id) ? "Shown" : "")
        .accessibilityIdentifier("chat.step.\(step.id)")
    }

    private func rowLine(_ step: PhoneStep, below: Bool = false) -> some View {
        HStack(spacing: S.gap) {
            Image(systemName: shown.contains(step.id) ? "minus" : step.symbol)
                .phoneFont(S.icon)
                .foregroundStyle(C.soft)
                .frame(width: S.iconWidth)
            Text(step.label)
                .phoneFont(S.labelSize)
                .foregroundStyle(C.text)
                .lineLimit(1)
                .layoutPriority(1)
            if let call = step.hubCall, !step.redacted {
                if !below { service(call) }
            } else if !step.preview.isEmpty, !step.redacted {
                Text(verbatim: step.preview)
                    .phoneFont(S.previewSize, mono: step.kind != .thought)
                    .foregroundStyle(C.soft)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, S.previewSide)
                    .padding(.vertical, S.previewVertical)
                    .background(RoundedRectangle(cornerRadius: S.previewRadius, style: .continuous).fill(C.codeWash))
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: S.listTop) {
                if let count = step.editCount {
                    HStack(spacing: S.gap) {
                        Text(verbatim: count.addedText).foregroundStyle(C.add)
                        Text(verbatim: count.removedText).foregroundStyle(C.del)
                    }
                    .phoneFont(S.markSize, mono: true)
                    .fixedSize()
                }
                if !below, !step.redacted, let result = step.recordedResult {
                    resultLabel(result).fixedSize()
                }
                mark(step.status)
                if let duration = step.duration {
                    Text(verbatim: duration)
                        .phoneFont(S.markSize, mono: true).foregroundStyle(C.soft)
                        .fixedSize()
                }
            }
        }
    }

    private func resultLabel(_ result: String) -> some View {
        Text(verbatim: result)
            .phoneFont(S.markSize, mono: true).foregroundStyle(C.soft)
    }

    private func service(_ call: HubCallName) -> some View {
        var name = AttributedString(call.server)
        name.foregroundColor = C.accent
        name.append(AttributedString(" · " + call.tool))
        return Text(name)
            .phoneFont(S.previewSize, mono: true)
            .foregroundStyle(C.soft)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, S.previewSide)
            .padding(.vertical, S.previewVertical)
            .background(RoundedRectangle(cornerRadius: S.previewRadius, style: .continuous).fill(C.codeWash))
    }

    @ViewBuilder private func mark(_ status: ToolLineStatus) -> some View {
        switch status {
        case .running:
            ProgressView().controlSize(.mini).tint(C.mute)
        case .failed, .declined, .cancelled:
            Label(status.label, systemImage: status == .cancelled ? "stop.circle" : "xmark.circle.fill")
                .labelStyle(PhoneStepMarkStyle())
                .phoneFont(S.markSize)
                .foregroundStyle(status == .cancelled ? C.mute : C.del)
                .fixedSize()
        case .waiting:
            Text(status.label).phoneFont(S.markSize).foregroundStyle(C.amber).fixedSize()
        case .done:
            EmptyView()
        }
    }

    // MARK: A step shown

    private var chars: Int { Int(CGFloat(S.lineChars) / PhoneTheme.factor(setting)) }

    @ViewBuilder private func detail(_ step: PhoneStep) -> some View {
        VStack(alignment: .leading, spacing: S.blockGap) {
            if step.kind == .thought {
                thought(step)
            } else {
                block("Input", step.input, empty: "No input.", step: step)
                block(
                    step.outputCut ? "Output, cut by the host" : "Output", step.output,
                    empty: step.status == .running ? "Running…" : step.status == .waiting ? "Waiting for your answer." : "No output.",
                    step: step)
            }
        }
        .padding(.leading, S.iconWidth + S.gap)
        .padding(.bottom, S.detailBottom)
    }

    @ViewBuilder private func thought(_ step: PhoneStep) -> some View {
        if step.redacted || step.text.isEmpty {
            Text(step.redacted ? "The agent kept this thought hidden." : step.status == .running ? "Thinking…" : "No text.")
                .phoneFont(S.thoughtSize)
                .foregroundStyle(C.faint)
        } else {
            let lines = PhoneStep.lines(of: step.text, chars: chars)
            Button {
                push?(PhoneStepDetail(title: "Thought", step: step.label, text: "", thoughtID: step.id))
            } label: {
                VStack(alignment: .leading, spacing: S.captionGap) {
                    Text(verbatim: step.text)
                        .phoneFont(S.thoughtSize, lineHeight: S.thoughtLine)
                        .foregroundStyle(C.body)
                        .multilineTextAlignment(.leading)
                        .lineLimit(S.thoughtLines)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if lines > S.thoughtLines { showAll(nil) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PhonePlainStyle())
            .accessibilityHint("Opens the whole thought")
            .accessibilityIdentifier("chat.step.\(step.id).thought")
        }
    }

    private func block(_ caption: String, _ text: String, empty: String, step: PhoneStep) -> some View {
        let lines = PhoneStep.lines(of: text, chars: chars)
        let title = caption.hasPrefix("Output") ? "Output" : caption
        return VStack(alignment: .leading, spacing: S.captionGap) {
            Text(caption)
                .phoneFont(S.captionSize, .medium)
                .foregroundStyle(C.mute)
                .accessibilityAddTraits(.isHeader)
            if text.isEmpty {
                Text(empty).phoneFont(S.blockSize).foregroundStyle(C.faint)
            } else {
                Button {
                    push?(PhoneStepDetail(title: title, step: [step.label, step.preview].joined(separator: " "), text: text))
                } label: {
                    VStack(alignment: .leading, spacing: S.captionGap) {
                        Text(verbatim: text)
                            .phoneFont(S.blockSize, mono: true, lineHeight: S.blockLine)
                            .foregroundStyle(C.text)
                            .multilineTextAlignment(.leading)
                            .lineLimit(S.blockLines)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if lines > S.blockLines { showAll(PhoneStep.lineCount(text)) }
                    }
                    .padding(S.blockInside)
                    .background(RoundedRectangle(cornerRadius: S.blockRadius, style: .continuous).fill(C.surface))
                    .overlay(
                        RoundedRectangle(cornerRadius: S.blockRadius, style: .continuous)
                            .strokeBorder(C.line, lineWidth: PhoneTheme.Metric.hairline))
                    .overlay(alignment: .topTrailing) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .phoneFont(S.expandIcon, .semibold)
                            .foregroundStyle(C.faint)
                            .padding(S.blockInside - 2)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PhonePlainStyle())
                .accessibilityLabel(Text(verbatim: "\(title): \(text)"))
                .accessibilityHint("Opens it full screen")
                .accessibilityIdentifier("chat.step.\(step.id).\(title.lowercased())")
            }
        }
    }

    /// "Show all", with the count of lines of a block (what the full screen counts too).
    private func showAll(_ lines: Int?) -> some View {
        HStack(spacing: 4) {
            Text(lines.map { "Show all · \($0) lines" } ?? "Show all")
            Image(systemName: "chevron.right").phoneFont(S.expandIcon, .semibold)
        }
        .phoneFont(S.markSize, .medium)
        .foregroundStyle(C.soft)
    }
}

/// The icon and the word of a status, close together.
private struct PhoneStepMarkStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon
            configuration.title
        }
    }
}

// MARK: Full screen

/// A thought, an input or an output whole: monospaced, selectable, with Copy. Pushed over the chat.
struct PhoneStepDetailScreen: View {
    var detail: PhoneStepDetail

    @Environment(\.dismiss) private var dismiss
    @Environment(\.phoneDrawerHold) private var holdDrawer
    @State private var copied = false

    var body: some View {
        VStack(spacing: 0) {
            head
            PhoneHairline()
            ScrollView {
                Text(verbatim: detail.text)
                    .phoneFont(S.screenSize, mono: true, lineHeight: S.screenLine)
                    .foregroundStyle(C.text)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, PhoneTheme.Metric.side)
                    .padding(.vertical, S.screenVertical)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(C.bg.ignoresSafeArea())
        .phoneKeepsSwipeBack()
        // While it shows, a drag to the right goes back to the chat; it does not open the drawer.
        .onAppear { holdDrawer?(true) }
        .onDisappear { holdDrawer?(false) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.step")
    }

    private var head: some View {
        ZStack {
            VStack(spacing: 1) {
                Text(detail.title)
                    .phoneFont(S.screenTitle, .semibold)
                    .foregroundStyle(C.text)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                // A long step gives way; the count of lines stays whole.
                HStack(spacing: 0) {
                    if !detail.step.isEmpty {
                        Text(verbatim: detail.step).truncationMode(.tail)
                        Text(verbatim: " · ").fixedSize()
                    }
                    Text(verbatim: detail.lines).fixedSize()
                }
                .phoneFont(S.screenSubtitle)
                .foregroundStyle(C.soft)
                .lineLimit(1)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: detail.subtitle))
            }
            .padding(.horizontal, S.screenTitleSide)
            HStack(spacing: 0) {
                PhoneBackButton { dismiss() }
                Spacer(minLength: 0)
                copyButton
            }
            .padding(.horizontal, 4)
        }
        .frame(minHeight: PhoneTheme.Head.height)
    }

    private var copyButton: some View {
        Button {
            PhoneStepDetailScreen.copy(detail.text)
            copied = true
            Task {
                try? await Task.sleep(for: .seconds(S.copied))
                copied = false
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: copied ? "checkmark" : "doc.on.doc").phoneFont(S.copySize - 1, .medium)
                Text(copied ? "Copied" : "Copy").phoneFont(S.copySize, .medium)
            }
            .foregroundStyle(copied ? C.add : C.text)
            .padding(.horizontal, S.copySide)
            .frame(minHeight: S.copyHeight)
            .background(Capsule().fill(C.surface))
            .overlay(Capsule().strokeBorder(C.line, lineWidth: PhoneTheme.Metric.hairline))
            .tapTarget(height: S.copyHeight)
        }
        .buttonStyle(PhonePlainStyle())
        .padding(.trailing, PhoneTheme.Metric.side - 4)
        .accessibilityLabel(copied ? "Copied" : "Copy")
        .accessibilityIdentifier("step.copy")
    }

    static func copy(_ text: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = text
        #elseif os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}

// MARK: The sample (pictures and tests)

extension PhoneChatSample {
    /// The work behind "Fixed." of the sample chat: two thoughts and four calls.
    static let steps: [PhoneStep] = [
        PhoneStep(
            id: "think-1", kind: .thought, label: "Thought",
            preview: "The tie rule lives in competitionRank; the standings route only sorts what it returns.",
            text: """
                The tie rule lives in competitionRank; the standings route only sorts what it returns.
                Today it gives each row its index plus one, so two people at 9,000 come out as #1 and #2.
                A competition rank counts the people strictly above you and adds one: both are #1, the next is #3.
                The order inside a tie should not jump between refreshes, so sort ties by user id as well.
                """),
        PhoneStep(
            id: "read-1", kind: .read, label: "Read", preview: "src/lib/score-fight.ts",
            input: "{\n  \"file_path\" : \"src/lib/score-fight.ts\"\n}",
            output: """
                 1  import type { Score } from "./types";
                 2
                 3  export function competitionRank(scores: Score[]) {
                 4    const sorted = [...scores].sort((a, b) => b.points - a.points);
                 5    return sorted.map((score, index) => ({ ...score, rank: index + 1 }));
                 6  }
                """),
        PhoneStep(
            id: "search-1", kind: .search, label: "Searched", preview: "competitionRank",
            input: "{\n  \"pattern\" : \"competitionRank\"\n}",
            output: "src/lib/score-fight.ts:3\nsrc/app/api/standings/route.ts:19\nsrc/lib/score-fight.test.ts:1"),
        PhoneStep(
            id: "edit-1", kind: .edit, label: "Edited", preview: "src/lib/score-fight.ts",
            input: """
                {
                  "file_path" : "src/lib/score-fight.ts",
                  "new_string" : "rank: sorted.filter((other) => other.points > score.points).length + 1",
                  "old_string" : "rank: index + 1"
                }
                """,
            output: "The file src/lib/score-fight.ts has been updated."),
        PhoneStep(
            id: "think-2", kind: .thought, label: "Thought", preview: "Two tests: a tie at the top, and the rank after a tie.",
            text: "Two tests: a tie at the top, and the rank after a tie. Then run the scoring suite alone, it is fast."),
        PhoneStep(
            id: "run-1", kind: .run, label: "Ran", preview: "npm test -- score-fight", input: "npm test -- score-fight",
            output: """
                > standings@0.4.0 test
                > vitest run score-fight

                 RUN  v2.1.4 /Users/marc/standings

                 ✓ src/lib/score-fight.test.ts (6 tests) 14ms
                   ✓ ranks a tie at the top as #1 and #1
                   ✓ ranks the person after a tie as #3
                   ✓ keeps the order of a tie by user id

                 Test Files  1 passed (1)
                      Tests  6 passed (6)
                   Duration  412ms
                """),
    ]

    /// The chat of the pictures `chat-steps`: the pill closed, then a turn that still works.
    static let stepsBlocks: [PhoneChatEntry] = [
        PhoneChatEntry(id: "ask-fix", block: .owner(time: "2:14 PM", text: "Two people at 9,000 get #1 and #2. Fix the tie-break.")),
        PhoneChatEntry(id: "work", block: .tool(title: "4 tools, 2 thoughts", status: "done", steps: steps)),
        blocks[0],
        blocks[3],
        PhoneChatEntry(id: "ask-badge", block: .owner(time: "2:16 PM", text: "Show a small “tied” badge next to the rank.")),
        PhoneChatEntry(
            id: "work-2",
            block: .tool(
                title: "2 tools, 1 thought", status: "running",
                steps: [
                    PhoneStep(id: "think-3", kind: .thought, label: "Thought", preview: "The row already has tiedWith; the badge only reads it."),
                    PhoneStep(id: "read-2", kind: .read, label: "Read", preview: "src/app/standings/Row.tsx"),
                    PhoneStep(id: "run-2", kind: .run, label: "Ran", preview: "npm run lint", status: .running),
                ])),
    ]

    /// The chat of the picture `chat-steps-open`: the pill open, the run shown.
    static let stepsOpenBlocks: [PhoneChatEntry] = [
        PhoneChatEntry(id: "work", block: .tool(title: "4 tools, 2 thoughts", status: "done", steps: steps)),
        blocks[0],
    ]

    /// What `chat-steps-open` draws open: the pill, and the run.
    static let stepsOpen: Set<String> = ["work", "run-1"]

    /// The output of the run, full screen.
    static var stepDetail: PhoneStepDetail {
        PhoneStepDetail(title: "Output", step: "Ran npm test -- score-fight", text: steps.last?.output ?? "")
    }
}
