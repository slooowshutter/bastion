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

    @MainActor fileprivate func matches(_ detail: AgentsDetail, in live: AgentsToolSource) -> Bool {
        guard live.id == source,
              live.state.approvals.isEmpty, live.state.chat.state != .requiresAction,
              let entry = live.state.entries.first(where: { $0.id.utf8.elementsEqual(item.utf8) }),
              entry.turnID.utf8.elementsEqual(turn.utf8), (entry.tsMs == 0 ? nil : entry.tsMs) == when,
              detail.steps.contains(where: { $0.id.utf8.elementsEqual(item.utf8) && $0.tool == kind && $0.atMs == when })
        else { return false }
        return true
    }

    @MainActor func current(_ detail: AgentsDetail, model: DashboardModel, link: AgentsLink) -> AgentsToolCall? {
        guard link.arming.onScreen, link.accessVisit == visit, detail.request == nil, detail.agent.status != .needsYou,
              link.showsTools(source, in: model), let live = link.toolSource(detail.agent), matches(detail, in: live)
        else { return nil }
        let rows = ChatRows.make(live.state, timeZone: model.timeZone, locale: model.locale)
        return AgentsToolSource.loaded(in: live.state, rows: rows).suffix(AgentsData.stepCount)
            .first { $0.id.utf8.elementsEqual(item.utf8) && $0.kind == kind }
    }
}

struct AgentsSteps: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var link: AgentsLink
    let detail: AgentsDetail
    let choices: [AgentsStepChoice?]

    @State private var visible = false
    @State private var visibleRows = Set<String>()
    @State private var visibleInspector: String?
    @State private var opened: AgentsStepChoice?
    @State private var returning: String?
    @FocusState private var focus: String?
    private var look: DashboardLook { model.look }

    var body: some View {
        let call = visible ? opened?.current(detail, model: model, link: link) : nil
        let live = running(call)
        AgentsStepTimes(model: model, clock: live?.clock, calls: live?.calls ?? []) { elapsed in
            VStack(alignment: .leading, spacing: 0) {
                if detail.request != nil || detail.agent.status == .needsYou {
                    // A request owns the space between its box and buttons. A new
                    // one also retires any inspector without moving keyboard focus.
                    ForEach(detail.steps) { row($0) }
                } else if let call {
                    inspector(call, elapsed: elapsed[call.id])
                } else {
                    list(elapsed)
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

    private func running(_ inspected: AgentsToolCall?) -> (clock: AgentsToolClock, calls: [AgentsToolCall])? {
        guard visible, !model.isFixture, detail.request == nil, detail.agent.status == .running,
              link.arming.onScreen, model.page == .agents, !model.needsYou.windowHidden else { return nil }
        if let inspected {
            guard visibleInspector == inspected.id, AgentsToolActivity(inspected).running else { return nil }
        } else if visibleRows.isEmpty { return nil }
        guard let source = link.toolSource(detail.agent), link.showsTools(source.id, in: model),
              let clock = AgentsToolClock(source, in: model) else { return nil }
        if let inspected { return (clock, [inspected]) }

        let rows = ChatRows.make(source.state, timeZone: model.timeZone, locale: model.locale)
        let calls = AgentsToolSource.loaded(in: source.state, rows: rows).suffix(AgentsData.stepCount)
        let verified = calls.filter { call in
            guard AgentsToolActivity(call).running, visibleRows.contains(call.id) else { return false }
            return choices.contains { choice in
                guard let choice, choice.visit == link.accessVisit, call.id.utf8.elementsEqual(choice.item.utf8),
                      call.kind == choice.kind else { return false }
                return choice.matches(detail, in: source)
            }
        }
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

    private func list(_ elapsed: [String: String]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            let count = detail.tools.reduce(0) { $0 + $1.calls }
            Text("Showing \(detail.steps.count) of \(count) loaded \(count == 1 ? "call" : "calls")")
                .font(look.ui(12)).foregroundStyle(look.muted)
                .accessibilityIdentifier("dashboard.agents.steps.count")
            ForEach(Array(detail.steps.enumerated()), id: \.element.id) { index, step in
                let time = elapsed[step.id]
                Button {
                    guard visible, choices.indices.contains(index), let choice = choices[index],
                          choice.current(detail, model: model, link: link) != nil else { return }
                    opened = choice
                } label: {
                    HStack(spacing: 4) {
                        row(step, elapsed: time)
                        Image(systemName: "chevron.right").font(look.ui(11)).foregroundStyle(look.muted)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable()
                .focused($focus, equals: step.id)
                .background { visibility(step.id, running: step.activity.running) }
                .accessibilityLabel("Inspect \(step.label), \(status(step.activity, elapsed: time))")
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
                  let index = detail.steps.firstIndex(where: { $0.id == focus }),
                  let next = AgentsToolCall.destination(key.key, current: index, count: detail.steps.count)
            else { return .ignored }
            focus = detail.steps[next].id
            return .handled
        }
    }

    private func status(_ activity: AgentsToolActivity, elapsed: String?) -> String {
        guard activity.running, let elapsed else { return activity.label }
        return "\(activity.label) · \(elapsed) elapsed"
    }

    private func inspector(_ call: AgentsToolCall, elapsed: String?) -> some View {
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

    private func row(_ step: AgentsStep, elapsed: String? = nil) -> some View {
        HStack(spacing: 10) {
            AgentsStepMark(step: step, look: look)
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
