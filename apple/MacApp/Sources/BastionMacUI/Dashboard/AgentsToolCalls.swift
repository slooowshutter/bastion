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
        let rows = ChatRows.make(state, timeZone: model.timeZone, locale: model.locale)
        return Self.loaded(in: state, rows: rows).reversed().filter { $0.kind == kind }
    }

    static func loaded(in state: ChatState, rows: [ChatRow]) -> [AgentsToolCall] {
        let entries = Dictionary(grouping: state.entries, by: \.id)
        // A waiting or hidden item still owns its ID. ChatRows uses the nested
        // ID, while timestamps and cut flags come from the enclosing entry.
        var counts: [String: Int] = [:]
        for entry in state.entries {
            if case .item(let item) = entry.body { counts[item.itemID, default: 0] += 1 }
        }
        var calls: [AgentsToolCall] = []
        for row in rows {
            guard case .tools(let tools) = row else { continue }
            for var line in tools.lines where line.status != .waiting {
                guard !line.id.isEmpty, !line.id.unicodeScalars.contains(where: {
                    $0.properties.isWhitespace || $0.properties.generalCategory == .control || $0.properties.isBidiControl
                }), counts[line.id] == 1, let matches = entries[line.id], matches.count == 1, let entry = matches.first,
                      case .item(let item) = entry.body, entry.id.utf8.elementsEqual(item.itemID.utf8),
                      item.kind == .toolCall, !item.redacted, item.status != .unspecified, item.toolKind != .unspecified else { continue }
                if case .UNRECOGNIZED = item.status { continue }
                if case .UNRECOGNIZED = item.toolKind { continue }
                let cut = item.inputCut || line.inputJSON == #"{"cut":true}"#
                let pending = item.status == .pending
                if pending || cut || ToolCallText.sensitive(line.name) || ToolCallText.sensitive(line.command) || ToolCallText.sensitive(line.inputJSON) {
                    line.name = AgentsToolKind(verb: line.verb, name: "Tool").name
                }
                calls.append(AgentsToolCall(line: line, when: entry.tsMs, inputCut: cut, pending: pending))
            }
        }
        return calls
    }
}

struct AgentsToolCall: Identifiable {
    let line: ToolLine
    let when: UInt64
    let inputCut: Bool
    var pending = false
    var kind: AgentsToolKind { AgentsToolKind(verb: line.verb, name: line.name) }
    var id: String { line.id }
    var failed: Bool { line.status == .failed || line.status == .declined }
    var status: String { line.status == .running ? "running" : line.status.label }

    static func name(_ kind: AgentsToolKind) -> String {
        guard !kind.name.isEmpty, !ToolCallText.sensitive(kind.name) else { return "Tool" }
        return String(kind.name.unicodeScalars.prefix(Limits.toolTitleMax))
    }

    var brief: String {
        let fallback = Self.name(kind)
        guard !inputCut, !line.name.isEmpty, !ToolCallText.sensitive(line.name) else { return fallback }
        return String(line.name.unicodeScalars.prefix(Limits.toolTitleMax))
    }

    var input: String {
        guard !inputCut, line.inputJSON != #"{"cut":true}"# else { return "Input was cut by the host." }
        if pending { return "Waiting for input…" }
        guard !line.inputJSON.isEmpty else { return "No input recorded." }
        return ToolCallText.safe(line.inputJSON)
    }

    var output: String {
        if line.status == .running { return "Waiting for the result…" }
        if line.outputCut { return "Output was cut by the host." }
        guard !line.output.isEmpty else { return failed ? "No error details recorded." : "No output recorded." }
        return ToolCallText.safe(line.output)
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
