import BastionKit
import SwiftUI

struct AgentsToolSource {
    struct ID: Hashable {
        let owner: ObjectIdentifier
        let link: ObjectIdentifier?
        let host: String
        let workspace: String
        let project: AgentsProject.ID?
        let filter: AgentsProject.ID?
        let chat: String
        let parent: String
        let agent: String
        let session: String
        let created: UInt64
    }

    let id: ID
    let state: ChatState

    /// A streaming item can change without advancing the stored sequence. Read the current
    /// transcript only when a tile is open, independently of the monitor's six-step cache.
    @MainActor func calls(of kind: AgentsToolKind, model: DashboardModel) -> [AgentsToolCall] {
        let entries = Dictionary(grouping: state.entries, by: \.id)
        let rows = ChatRows.make(state, timeZone: model.timeZone, locale: model.locale)
        var calls: [AgentsToolCall] = []
        for row in rows {
            guard case .tools(let tools) = row else { continue }
            for line in tools.lines where line.status != .waiting && AgentsToolKind(verb: line.verb, name: line.name) == kind {
                guard !line.id.isEmpty, let matches = entries[line.id], matches.count == 1, let entry = matches.first,
                      case .item(let item) = entry.body, item.itemID == line.id, item.kind == .toolCall else { continue }
                calls.append(AgentsToolCall(line: line, when: entry.tsMs, inputCut: item.inputCut))
            }
        }
        return calls.reversed()
    }
}

struct AgentsToolCall: Identifiable {
    let line: ToolLine
    let when: UInt64
    let inputCut: Bool
    var id: String { line.id }
    var failed: Bool { line.status == .failed || line.status == .declined }
    var status: String { line.status == .running ? "running" : line.status.label }

    static func name(_ kind: AgentsToolKind) -> String {
        guard !kind.name.isEmpty, !sensitive(kind.name) else { return "Tool" }
        return String(kind.name.unicodeScalars.prefix(Limits.toolTitleMax))
    }

    var brief: String {
        let fallback = Self.name(AgentsToolKind(verb: line.verb, name: line.name))
        guard !inputCut, !line.name.isEmpty, !Self.sensitive(line.name) else { return fallback }
        return String(line.name.unicodeScalars.prefix(Limits.toolTitleMax))
    }

    var input: String {
        guard !inputCut, line.inputJSON != #"{"cut":true}"# else { return "Input was cut by the host." }
        guard !line.inputJSON.isEmpty else { return "No input recorded." }
        return Self.safe(line.inputJSON)
    }

    var output: String {
        if line.status == .running { return "Waiting for the result…" }
        if line.outputCut { return "Output was cut by the host." }
        guard !line.output.isEmpty else { return failed ? "No error details recorded." : "No output recorded." }
        return Self.safe(line.output)
    }

    private static func sensitive(_ value: String) -> Bool {
        DataExport.unsafeForChat(value) || DataExport.hasPrivateContent(value)
            || value.contains(/(?i)(?:^|[^\w])\.env\b|(?:^|[\s"'-])(?:\w+[_-])?(?:pass(?:word|wd)?|pwd|token|key|auth|secret|credentials?|cookie|signature|dsn|api[_-]?key)\b/)
    }

    private static func safe(_ value: String) -> String {
        guard value.count <= AgentsRequest.mostShown else { return "Too long to display here." }
        let hidden = "Sensitive content hidden."
        if sensitive(value) { return hidden }
        let first = value.first { !$0.isWhitespace }
        guard first == "{" || first == "[" else { return value }
        // Check decoded fields as well, including escaped keys inside arrays.
        var pending: [Any]
        do {
            pending = [try JSONSerialization.jsonObject(with: Data(value.utf8))]
        } catch {
            return "Incomplete or unreadable JSON."
        }
        while let node = pending.popLast() {
            if let object = node as? [String: Any] {
                for (key, child) in object {
                    if EnvFile.shown(EnvVar(line: 1, end: 1, key: key, value: "value"), template: false).hidden || sensitive(key) {
                        return hidden
                    }
                    pending.append(child)
                }
            } else if let list = node as? [Any] {
                pending += list
            } else if let text = node as? String, sensitive(text) {
                return hidden
            }
        }
        return value
    }

    static func destination(_ key: KeyEquivalent, current: Int, count: Int) -> Int? {
        guard (0..<count).contains(current) else { return nil }
        switch key {
        case .upArrow: return max(0, current - 1)
        case .downArrow: return min(count - 1, current + 1)
        case .home: return 0
        case .end: return count - 1
        default: return nil
        }
    }
}

struct AgentsToolCalls: View {
    @ObservedObject var model: DashboardModel
    let kind: AgentsToolKind
    let calls: [AgentsToolCall]
    let back: () -> Void
    @State private var selected: String?
    @FocusState private var focus: String?

    private var look: DashboardLook { model.look }

    var body: some View {
        let call = calls.first { $0.id == selected } ?? calls.first
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button(action: back) {
                    Image(systemName: "chevron.left").frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back to tools")
                .accessibilityIdentifier("dashboard.agents.calls.back")
                .focused($focus, equals: "")
                Text(verbatim: AgentsToolCall.name(kind)).font(look.ui(14, .medium)).lineLimit(1)
                Spacer(minLength: 4)
                Text("Loaded history only").foregroundStyle(look.muted)
            }
            if let call {
                list(selected: call.id)
                block("Input", text: call.input, time: call.when, id: "input")
                block(call.failed ? "Error" : "Output", text: call.output, id: "output")
            } else {
                Text("No calls for this tool in the loaded history.").foregroundStyle(look.muted)
            }
        }
        .font(look.ui(12.5))
        .foregroundStyle(look.strong)
        .onAppear { focus = call?.id ?? "" }
        .onKeyPress(.escape) { back(); return .handled }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("dashboard.agents.calls")
    }

    private func list(selected id: String) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(calls.enumerated()), id: \.element.id) { index, call in
                        Button {
                            selected = call.id
                            focus = call.id
                        } label: {
                            HStack(spacing: 8) {
                                if call.line.status == .running {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: call.failed ? "exclamationmark.circle" :
                                            (call.line.status == .cancelled ? "stop.circle" : "checkmark.circle"))
                                }
                                Text(verbatim: call.brief).lineLimit(1)
                                Spacer(minLength: 0)
                                Text(verbatim: call.status).foregroundStyle(call.failed ? look.red : look.muted).fixedSize()
                            }
                            .padding(7)
                            .background(id == call.id ? look.accentWash : .clear, in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(call.brief), \(call.status)")
                        .accessibilityAddTraits(id == call.id ? .isSelected : [])
                        .accessibilityIdentifier("dashboard.agents.call.\(index)")
                        .focused($focus, equals: call.id)
                        .id(call.id)
                    }
                }
            }
            .frame(minHeight: DashboardAgentsMetrics.toolTile, maxHeight: DashboardAgentsMetrics.boxMost)
            .onKeyPress(keys: [.upArrow, .downArrow, .home, .end]) { key in
                guard key.modifiers.intersection([.control, .command, .option]).isEmpty,
                      let index = calls.firstIndex(where: { $0.id == id }),
                      let next = AgentsToolCall.destination(key.key, current: index, count: calls.count) else { return .ignored }
                let destination = calls[next].id
                reader.scrollTo(destination)
                selected = destination
                focus = destination
                return .handled
            }
            .onChange(of: calls.first?.id) { _, latest in
                selected = latest
                if let latest {
                    reader.scrollTo(latest)
                    focus = latest
                }
            }
        }
    }

    private func block(_ title: String, text: String, time: UInt64? = nil, id: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(verbatim: title).font(look.ui(12.5, .medium))
                Spacer()
                if let time, time >= DashboardState.knownFrom {
                    Text(verbatim: model.clock(of: Date(timeIntervalSince1970: Double(time) / 1000)))
                        .monospacedDigit().foregroundStyle(look.muted)
                }
            }
            ScrollView {
                Text(verbatim: text).font(look.mono(12)).foregroundStyle(look.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(9)
                    .accessibilityIdentifier("dashboard.agents.calls.\(id)")
            }
            .frame(minHeight: DashboardAgentsMetrics.toolTile, maxHeight: DashboardAgentsMetrics.boxMost)
            .background(look.well, in: RoundedRectangle(cornerRadius: 8))
            .id(selected)
        }
    }
}
