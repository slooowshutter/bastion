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
    var watch: ObjectIdentifier?

    /// A streaming item can change without advancing the stored sequence. Read the current
    /// transcript only when a tile is open, independently of the monitor's six-step cache.
    @MainActor func calls(of kind: AgentsToolKind, model: DashboardModel) -> [AgentsToolCall] {
        let rows = ChatRows.make(state, timeZone: model.timeZone, locale: model.locale)
        return Self.loaded(in: state, rows: rows).reversed().filter { $0.kind == kind }
    }

    static func loaded(in state: ChatState, rows: [ChatRow]) -> [AgentsToolCall] {
        LoadedToolCall.history(in: state, rows: rows)
    }
}

typealias AgentsToolCall = LoadedToolCall

extension LoadedToolCall {
    var kind: AgentsToolKind { AgentsToolKind(verb: line.verb, name: line.name.isEmpty ? "Tool" : line.name) }

    static func name(_ kind: AgentsToolKind) -> String {
        guard !kind.name.isEmpty, !ToolCallText.sensitive(kind.name) else { return "Tool" }
        return String(kind.name.unicodeScalars.prefix(Limits.toolTitleMax))
    }

    var brief: String { shortName ?? Self.name(kind) }

    func historyStatus(atHostMs time: UInt64?) -> String {
        if pending { return "pending" }
        guard let elapsed = liveDuration(atHostMs: time) else { return statusWithDuration }
        return "\(status) · \(elapsed)"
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
    var clock: AgentsToolClock?
    var recorded = false
    var activityDescription: String?
    let back: () -> Void
    @State private var visibleRuns = Set<String>()
    @State private var reading: AgentsToolClock.Reading?
    @State private var selected: String?
    @FocusState private var focus: String?
    @Environment(\.accessibilityReduceMotion) private var reduced

    private var look: DashboardLook { model.look }
    private var listMinimum: CGFloat {
        let tile = DashboardAgentsMetrics.toolTile
        guard recorded else { return tile }
        return min(DashboardAgentsMetrics.boxMost, tile * CGFloat(max(1, calls.count)))
    }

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
                .focusable()
                .focused($focus, equals: "")
                let name = AgentsToolCall.name(kind)
                let scope = recorded ? "Recorded only" : "Loaded history only"
                let count = "\(calls.count) \(calls.count == 1 ? "call" : "calls")"
                let title = Text(verbatim: name).font(look.ui(14, .medium))
                let summary = Text(verbatim: "\(count) · \(scope)").foregroundStyle(look.muted)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        title.fixedSize()
                        Spacer(minLength: 4)
                        summary.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        title.lineLimit(1).truncationMode(.middle)
                        summary.fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: "\(name), \(count), \(scope)"))
                .accessibilityIdentifier("dashboard.agents.calls.heading")
            }
            if let activityDescription {
                Text(verbatim: activityDescription)
                    .foregroundStyle(look.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("dashboard.agents.calls.activity")
            }
            if let call {
                list(selected: call.id)
                AgentsCallBlocks(model: model, call: call, prefix: "dashboard.agents.calls")
            } else {
                Text(recorded ? "No recorded calls in this history." : "No calls for this tool in the loaded history.")
                    .foregroundStyle(look.muted)
            }
        }
        .font(look.ui(12.5))
        .foregroundStyle(look.strong)
        // A delayed snapshot must not move focus away from a newer request.
        .onAppear { if !recorded { focus = call?.id ?? "" } }
        .onKeyPress(.escape) { back(); return .handled }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("dashboard.agents.calls")
    }

    private func list(selected id: String) -> some View {
        ScrollViewReader { reader in
            AgentStepStrip(calls: calls, selected: id, accent: look.accent, failure: look.red,
                           height: DashboardAgentsMetrics.toolTile / 2) { target in
                guard calls.contains(where: { $0.id == target }) else { return }
                selected = target
                reader.scrollTo(target)
                focus = target
            }
            .foregroundStyle(look.muted)
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(Array(calls.enumerated()), id: \.element.id) { index, call in
                        let activity = AgentsToolActivity(call)
                        let time = reading?.clock == clock && visibleRuns.contains(call.id) ? reading?.time : nil
                        let status = call.historyStatus(atHostMs: time)
                        Button {
                            selected = call.id
                            focus = call.id
                        } label: {
                            HStack(spacing: 8) {
                                if activity.pending || (activity.running && (reduced || !Motion.moves)) {
                                    Image(systemName: activity.pending ? "clock" : "circle.dotted").foregroundStyle(look.accent)
                                } else if activity.running {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: call.failed ? "exclamationmark.circle" :
                                            (call.line.status == .cancelled ? "stop.circle" : "checkmark.circle"))
                                }
                                Text(verbatim: call.brief).lineLimit(1)
                                Spacer(minLength: 0)
                                Text(verbatim: status).monospacedDigit().foregroundStyle(call.failed ? look.red : look.muted).fixedSize()
                            }
                            .padding(7)
                            .background(id == call.id ? look.accentWash : .clear, in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(call.brief), \(status)")
                        .accessibilityAddTraits(id == call.id ? .isSelected : [])
                        .accessibilityIdentifier("dashboard.agents.call.\(index)")
                        .focusable()
                        .focused($focus, equals: call.id)
                        .background {
                            if clock != nil, activity.running, !activity.pending {
                                Color.clear
                                    .onGeometryChange(for: Bool.self) { proxy in
                                        guard let list = proxy.bounds(of: .scrollView),
                                              let page = proxy.bounds(of: .named(AgentsID.scroll)) else { return false }
                                        return list.intersection(page).intersects(CGRect(origin: .zero, size: proxy.size))
                                    } action: { visible in
                                        if visible { visibleRuns.insert(call.id) } else { visibleRuns.remove(call.id) }
                                    }
                                    .onDisappear { visibleRuns.remove(call.id) }
                            }
                        }
                        .id(call.id)
                    }
                }
            }
            .frame(minHeight: listMinimum, maxHeight: DashboardAgentsMetrics.boxMost)
            .background {
                if let clock, !visibleRuns.isEmpty {
                    AgentsToolTicker(model: model, clock: clock, calls: calls, visible: visibleRuns, reading: $reading)
                }
            }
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
                if let latest, !recorded {
                    reader.scrollTo(latest)
                    focus = latest
                }
            }
        }
    }

}

/// Both entry points show the same inert, masked call and the same measured time.
struct AgentsCallBlocks: View {
    let model: DashboardModel
    let call: AgentsToolCall
    let prefix: String
    private var look: DashboardLook { model.look }

    var body: some View {
        if let steps = call.helperSummary {
            block(steps.title, text: steps.text, id: "helper")
        }
        block("Input", text: call.input, time: call.when, id: "input")
        block(call.resultTitle, text: call.output, id: "output")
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
                    .accessibilityIdentifier("\(prefix).\(id)")
            }
            .frame(minHeight: DashboardAgentsMetrics.toolTile, maxHeight: DashboardAgentsMetrics.boxMost)
            .background(look.well, in: RoundedRectangle(cornerRadius: 8))
            .id(call.id)
        }
    }
}
