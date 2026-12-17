import BastionKit
import SwiftUI

/// A selection holds identity only. An update to the stream must replace the
/// displayed result, never leave an old copy underneath a different step.
struct AgentsStepChoice: Equatable {
    let source: AgentsToolSource.ID
    let visit: UUID
    let item: String
    let turn: String
    let kind: AgentsToolKind
    let when: UInt64?

    init?(step: AgentsStep, source: AgentsToolSource, visit: UUID) {
        guard let entry = source.state.entries.last(where: { $0.id.utf8.elementsEqual(step.id.utf8) }) else { return nil }
        self.source = source.id
        self.visit = visit
        item = step.id
        turn = entry.turnID
        kind = step.tool
        when = step.atMs
    }

    @MainActor fileprivate static func recent(_ detail: AgentsDetail, model: DashboardModel, link: AgentsLink)
        -> (source: AgentsToolSource, calls: ArraySlice<AgentsToolCall>)? {
        guard link.arming.onScreen, detail.request == nil, detail.agent.status != .needsYou,
              let live = link.toolSource(detail.agent), link.showsTools(live.id, in: model),
              live.state.approvals.isEmpty, live.state.chat.state != .requiresAction else { return nil }
        let rows = ChatRows.make(live.state, timeZone: model.timeZone, locale: model.locale)
        return (live, AgentsToolSource.loaded(in: live.state, rows: rows).suffix(AgentsData.stepCount))
    }

    @MainActor fileprivate func current(_ detail: AgentsDetail, visit: UUID, in live: AgentsToolSource,
                                        calls: ArraySlice<AgentsToolCall>) -> AgentsToolCall? {
        guard self.visit == visit, live.id == source,
              let entry = live.state.entries.first(where: { $0.id.utf8.elementsEqual(item.utf8) }),
              entry.turnID.utf8.elementsEqual(turn.utf8), (entry.tsMs == 0 ? nil : entry.tsMs) == when,
              detail.steps.contains(where: { $0.id.utf8.elementsEqual(item.utf8) && $0.tool == kind && $0.atMs == when })
        else { return nil }
        return calls.first { $0.id.utf8.elementsEqual(item.utf8) && $0.kind == kind }
    }

    @MainActor func current(_ detail: AgentsDetail, model: DashboardModel, link: AgentsLink) -> AgentsToolCall? {
        guard let recent = Self.recent(detail, model: model, link: link) else { return nil }
        return current(detail, visit: link.accessVisit, in: recent.source, calls: recent.calls)
    }

    /// Take only built-in marks. A custom tool or server name may contain private text.
    @MainActor static func foldedKinds(_ detail: AgentsDetail, model: DashboardModel, link: AgentsLink) -> [AgentsToolKind] {
        guard detail.known, let recent = recent(detail, model: model, link: link) else { return [] }
        let visit = link.accessVisit
        var kinds: [AgentsToolKind] = []
        for step in detail.steps.reversed() {
            switch step.tool {
            case .server, .other: continue
            default: break
            }
            guard !kinds.contains(step.tool), let choice = Self(step: step, source: recent.source, visit: visit),
                  let call = choice.current(detail, visit: visit, in: recent.source, calls: recent.calls),
                  !call.pending else { continue }
            kinds.append(step.tool)
            if kinds.count == Limits.monitorToolsShown { break }
        }
        return kinds.reversed()
    }
}

struct AgentsSteps: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var link: AgentsLink
    let detail: AgentsDetail
    let choices: [AgentsStepChoice?]
    var folded = false

    @State private var visible = false
    @State private var visibleRows = Set<String>()
    @State private var visibleInspector: String?
    @State private var opened: AgentsStepChoice?
    @State private var returning: String?
    @State private var newestFirstVisit: UUID?
    @FocusState private var focus: String?
    private var look: DashboardLook { model.look }

    var body: some View {
        // Keep the visit's sort choice, but discard the inspector and stop its clock.
        if !folded { content }
    }

    private var content: some View {
        let checklist = model.layout() == .notion && !model.needsYou.windowHidden && !model.needsYou.cover.covered
        let needsCalls = opened != nil || !visibleRows.isEmpty || detail.steps.contains {
            $0.activity.duration != nil || (checklist && $0.status == .done)
        }
        let recent = visible && needsCalls ? AgentsStepChoice.recent(detail, model: model, link: link) : nil
        let call = recent.flatMap { opened?.current(detail, visit: link.accessVisit, in: $0.source, calls: $0.calls) }
        let calls: [AgentsToolCall] = recent.map { history in
            choices.compactMap { $0?.current(detail, visit: link.accessVisit, in: history.source, calls: history.calls) }
        } ?? []
        let results = checklist && call == nil ? previews(calls, source: recent?.source) : []
        let newestFirst: [AgentsToolCall] = calls.reversed()
        let strip = timeline(newestFirst, selected: call?.id)
        let live = running(call, calls: calls, source: recent?.source)
        let canSort = visible && detail.steps.count > 1 && link.arming.onScreen && model.page == .agents
            && !model.needsYou.windowHidden && !model.needsYou.cover.covered
            && (needsCalls ? recent != nil : link.toolSource(detail.agent).map {
                $0.state.approvals.isEmpty && $0.state.chat.state != .requiresAction
            } == true)
        return AgentsStepTimes(model: model, clock: live?.clock, calls: live?.calls ?? []) { elapsed in
            VStack(alignment: .leading, spacing: 0) {
                if detail.request != nil || detail.agent.status == .needsYou {
                    // A request owns the space between its box and buttons. A new
                    // one also retires any inspector without moving keyboard focus.
                    ForEach(detail.steps) { row($0) }
                } else {
                    strip
                    if let call {
                        inspector(call, elapsed: elapsed[call.id], in: newestFirst)
                    } else {
                        list(elapsed, results: results, canSort: canSort)
                    }
                }
            }
        }
        .onAppear { visible = true }
        .onDisappear {
            visible = false
            opened = nil
            returning = nil
        }
        // A request can arrive between the click and the first inspector draw.
        // In that case the displayed call ID is nil both before and after the click.
        .onChange(of: opened != nil && call == nil) { _, expired in
            if expired { opened = nil }
        }
    }

    private func timeline(_ calls: [AgentsToolCall], selected: String?) -> some View {
        // The strip takes newest first. Keep only the drawn timing and identity
        // for its action, then check the live result again before opening it.
        let times = calls.map { ($0.id, $0.durationMs) }
        return AgentStepStrip(calls: calls, selected: selected, accent: look.accent,
                              failure: look.red, height: DashboardAgentsMetrics.toolTile / 2) { id in
            guard visible, let duration = times.first(where: { $0.0.utf8.elementsEqual(id.utf8) })?.1, duration > 0,
                  let choice = choices.compactMap({ $0 }).first(where: { $0.item.utf8.elementsEqual(id.utf8) }),
                  let current = choice.current(detail, model: model, link: link),
                  !current.pending, current.durationMs == duration else { return }
            opened = choice
        }
        .font(look.ui(12.5))
        .foregroundStyle(look.muted)
    }

    private func running(_ inspected: AgentsToolCall?, calls: [AgentsToolCall], source: AgentsToolSource?)
        -> (clock: AgentsToolClock, calls: [AgentsToolCall])? {
        guard visible, !model.isFixture, detail.request == nil, detail.agent.status == .running,
              link.arming.onScreen, model.page == .agents, !model.needsYou.windowHidden else { return nil }
        if let inspected {
            guard visibleInspector == inspected.id, AgentsToolActivity(inspected).running else { return nil }
        } else if visibleRows.isEmpty { return nil }
        guard let source, let clock = AgentsToolClock(source, in: model) else { return nil }
        if let inspected { return (clock, [inspected]) }

        let verified = calls.filter { AgentsToolActivity($0).running && visibleRows.contains($0.id) }
        return verified.isEmpty ? nil : (clock, verified)
    }

    @ViewBuilder private func visibility(_ id: String, running: Bool, inspector: Bool = false) -> some View {
        if running && !model.isFixture && detail.agent.status == .running && detail.request == nil {
            Color.clear
                .onGeometryChange(for: Bool.self) { proxy in
                    guard let page = proxy.bounds(of: .named(AgentsID.scroll)) else { return false }
                    return page.intersects(CGRect(origin: .zero, size: proxy.size))
                } action: { shown in
                    if inspector { visibleInspector = shown ? id : nil }
                    else if shown { visibleRows.insert(id) }
                    else { visibleRows.remove(id) }
                }
                .onDisappear {
                    if inspector {
                        if visibleInspector == id { visibleInspector = nil }
                    } else { visibleRows.remove(id) }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .id(id)
        }
    }

    // Check the whole output once per redraw, outside the elapsed-time ticker.
    private func previews(_ calls: [AgentsToolCall], source: AgentsToolSource?) -> [String?] {
        guard let source else { return [] }
        return detail.steps.map { step in
            guard step.status == .done, !step.activity.pending,
                  let call = calls.first(where: { $0.id.utf8.elementsEqual(step.id.utf8) }),
                  AgentsToolActivity(call) == step.activity, !call.inputCut, !call.line.outputCut,
                  let entry = source.state.entries.last(where: { $0.id.utf8.elementsEqual(step.id.utf8) }),
                  !entry.turnID.isEmpty, !entry.isStreaming, case .item(let item) = entry.body, !item.textCut,
                  !ToolCallText.sensitive(call.line.output) else { return nil }
            let line = String(call.line.output.prefix { !$0.isNewline }).trimmingCharacters(in: .whitespaces)
            return line.isEmpty ? nil : line
        }
    }

    private func list(_ elapsed: [String: String], results: [String?], canSort: Bool) -> some View {
        let visit = link.accessVisit
        // The inspector, result lines and accessibility IDs use the original indices.
        let steps = detail.steps.enumerated()
        let rows = newestFirstVisit == visit ? Array(steps.reversed()) : Array(steps)
        return VStack(alignment: .leading, spacing: 0) {
            let count = detail.tools.reduce(0) { $0 + $1.calls }
            HStack {
                Text("Showing \(detail.steps.count) of \(count) loaded \(count == 1 ? "call" : "calls")")
                    .font(look.ui(12)).foregroundStyle(look.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("dashboard.agents.steps.count")
                if canSort {
                    Spacer(minLength: 0)
                    Toggle("Newest first", isOn: Binding(
                        get: { newestFirstVisit == visit },
                        set: { value in
                            guard visible, link.accessVisit == visit else { return }
                            newestFirstVisit = value ? visit : nil
                        }
                    ))
                    .toggleStyle(.checkbox).controlSize(.small)
                    .fixedSize()
                    .accessibilityLabel("Newest first")
                    .accessibilityIdentifier("dashboard.agents.steps.newestFirst")
                }
            }
            ForEach(rows, id: \.element.id) { index, step in
                let time = elapsed[step.id]
                let result = results.indices.contains(index) ? results[index] : nil
                let label = "Inspect \(step.label), \(status(step.activity, elapsed: time))"
                Button {
                    guard visible, choices.indices.contains(index), let choice = choices[index],
                          choice.current(detail, model: model, link: link) != nil else { return }
                    opened = choice
                } label: {
                    HStack(spacing: 4) {
                        VStack(alignment: .leading, spacing: 0) {
                            row(step, elapsed: time)
                            if let result {
                                Text(verbatim: result).font(look.mono(12)).foregroundStyle(look.muted)
                                    .lineLimit(1).padding(.leading, 30)
                            }
                        }
                        Image(systemName: "chevron.right").font(look.ui(11)).foregroundStyle(look.muted)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable()
                .focused($focus, equals: step.id)
                .background { visibility(step.id, running: step.activity.running) }
                .accessibilityLabel(Text(verbatim: result.map { label + ", " + $0 } ?? label))
                .accessibilityIdentifier("dashboard.agents.step.\(index)")
                .onAppear {
                    if returning == step.id {
                        focus = step.id
                        returning = nil
                    }
                }
            }
        }
        .onKeyPress(keys: [.upArrow, .downArrow, .home, .end]) { key in
            guard visible, key.modifiers.intersection([.control, .command, .option, .shift]).isEmpty,
                  let index = rows.firstIndex(where: { $0.element.id == focus }),
                  let next = AgentsToolCall.destination(key.key, current: index, count: rows.count)
            else { return .ignored }
            focus = rows[next].element.id
            return .handled
        }
    }

    private func status(_ activity: AgentsToolActivity, elapsed: String?) -> String {
        guard activity.running, let elapsed else { return activity.label }
        return "\(activity.label) · \(elapsed) elapsed"
    }

    private func inspector(_ call: AgentsToolCall, elapsed: String?, in calls: [AgentsToolCall]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                close(call)
            } label: {
                Label("Back to recent steps", systemImage: "chevron.left")
            }
            .buttonStyle(.plain)
            .foregroundStyle(look.accent)
            .focusable()
            .focused($focus, equals: "")
            .accessibilityIdentifier("dashboard.agents.step.back")
            HStack {
                Text(verbatim: call.brief).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Text(verbatim: status(AgentsToolActivity(call), elapsed: elapsed)).monospacedDigit().fixedSize()
                    .background { visibility(call.id, running: AgentsToolActivity(call).running, inspector: true) }
                    .accessibilityIdentifier("dashboard.agents.step.status")
                    .foregroundStyle(call.failed ? look.red : look.muted)
            }
            if call.durationMs != nil, let timing = LoadedToolCall.measuredTiming(of: call.id, in: calls) {
                let position = "Measured step \(timing.position) of \(timing.count)"
                let start = "Start +\(timing.offset) from the first measured step"
                let took = "Took \(timing.duration)"
                let share = "\(timing.share) of measured tool time in this list"
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: position).fontWeight(.semibold)
                    Text(verbatim: start)
                    Text(verbatim: took)
                    Text(verbatim: share)
                }
                .monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: position))
                .accessibilityValue(Text(verbatim: "\(start). \(took). \(share)."))
                .accessibilityIdentifier("dashboard.agents.step.timing")
            }
            AgentsCallBlocks(model: model, call: call, prefix: "dashboard.agents.step")
        }
        .font(look.ui(12.5))
        .foregroundStyle(look.strong)
        .onAppear { focus = "" }
        .onKeyPress(.escape) { close(call); return .handled }
    }

    private func close(_ call: AgentsToolCall) {
        guard visible, let opened, opened.item == call.id else { return }
        if opened.current(detail, model: model, link: link) != nil { returning = call.id }
        self.opened = nil
    }

    private func checkmark(_ step: AgentsStep) -> some View {
        let mark: (String, Color) = switch step.status {
        case .done: ("checkmark.circle.fill", look.green)
        case .failed: ("exclamationmark.circle.fill", look.red)
        case .declined: ("nosign", look.red)
        case .cancelled: ("stop.circle", look.muted)
        case .waiting: ("hand.raised", look.amber)
        case .running: step.activity.pending ? ("clock", look.muted) : ("play.circle", look.accent)
        }
        return Image(systemName: mark.0).font(look.ui(13, .medium)).foregroundStyle(mark.1)
            .frame(width: 20, height: 20)
    }

    private func row(_ step: AgentsStep, elapsed: String? = nil) -> some View {
        HStack(spacing: 10) {
            if model.layout() == .notion { checkmark(step) }
            else { AgentsStepMark(step: step, look: look) }
            Text(step.label)
                .font(look.ui(DashboardMetrics.bodyFont))
                .foregroundStyle(step.activity.failed ? look.red : look.body)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            if !step.activity.running, step.status != .done {
                Text(step.activity.word.lowercased()).font(look.ui(12)).foregroundStyle(look.muted)
            }
            if step.activity.running, let elapsed {
                Text(verbatim: "Live · \(elapsed)").font(look.ui(12.5)).monospacedDigit().foregroundStyle(look.muted)
            }
            if let duration = step.activity.duration {
                Text(verbatim: duration).font(look.ui(12.5)).monospacedDigit().foregroundStyle(look.muted)
            } else if let at = step.atMs {
                Text(model.clock(of: Date(timeIntervalSince1970: Double(at) / 1000))).font(look.ui(12.5)).monospacedDigit().foregroundStyle(look.muted)
            }
        }
        .frame(height: 26)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(step.label), \(step.activity.label)")
    }
}
