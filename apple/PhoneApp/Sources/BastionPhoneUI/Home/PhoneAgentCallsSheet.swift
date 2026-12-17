import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home
private typealias M = PhoneTheme.Metric

struct PhoneAgentCallsSheet: View {
    let calls: [PhoneAgentCalls.Call]
    var access: PhoneToolAccess.Source? = nil
    var tool: String?
    var clock: PhoneToolClock?
    var hasEarlierEvents: Bool?
    var activityDescription: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var category: String?
    @State private var expanded: String?
    @State private var showingAccess = false
    @State private var reading = PhoneToolClock.Reading()

    private struct Running: PreferenceKey {
        static let defaultValue = false
        static func reduce(value: inout Bool, nextValue: () -> Bool) { value = nextValue() || value }
    }

    var body: some View {
        let groups = Dictionary(grouping: calls, by: \.category)
        let shown = category.flatMap { groups[$0] } ?? calls
        VStack(alignment: .leading, spacing: H.gap) {
            if tool != nil {
                heading(shown.count)
                if let activityDescription {
                    Text(verbatim: activityDescription)
                        .phoneFont(H.detailSize).foregroundStyle(C.soft)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("access.calls.activity")
                }
            } else {
                HStack {
                    if showingAccess {
                        Text("Tool access")
                            .phoneFont(H.sectionSize, .semibold).accessibilityAddTraits(.isHeader)
                    } else {
                        heading(shown.count)
                    }
                    Spacer(minLength: 0)
                    Button("Done") { dismiss() }
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(minHeight: M.tap)
                        .foregroundStyle(C.accent)
                        .accessibilityIdentifier("calls.done")
                }
            }
            if let access {
                PhoneToolAccess(source: access, showing: $showingAccess)
            }
            if let hasEarlierEvents {
                Text(hasEarlierEvents ? "Finished calls from a recent snapshot. Earlier events aren’t included."
                                      : "Snapshot of finished calls through your last check.")
                    .phoneFont(H.detailSize).foregroundStyle(C.soft)
                    .accessibilityIdentifier("inspect.recent.scope")
            }
            if !showingAccess {
                if calls.isEmpty {
                    Text(hasEarlierEvents != nil ? "No finished calls in this snapshot."
                         : tool == nil ? "No tool calls in the loaded history." : "No loaded calls for this tool.")
                        .phoneFont(H.detailSize).foregroundStyle(C.soft)
                        .accessibilityIdentifier("calls.empty")
                    Spacer(minLength: 0)
                } else {
                    let activity = PhoneToolActivitySummary(calls)
                    let visible = category == nil ? activity : PhoneToolActivitySummary(shown)
                    Text(verbatim: hasEarlierEvents == nil ? visible.heading : "Newest finished calls first")
                        .phoneFont(H.detailSize).foregroundStyle(C.soft)
                        .accessibilityIdentifier("calls.activity")
                    ScrollView(.horizontal) {
                        HStack(spacing: H.gap) {
                            filter(nil, activity: activity)
                            ForEach(groups.keys.sorted(), id: \.self) { key in
                                if let group = groups[key] { filter(key, activity: PhoneToolActivitySummary(group)) }
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                    ScrollViewReader { reader in
                        AgentStepStrip(calls: shown, selected: expanded, accent: C.accent, failure: C.del,
                                       height: M.tap) { target in
                            expanded = target
                            reader.scrollTo(target, anchor: .top)
                        }
                        .phoneFont(H.detailSize)
                        .foregroundStyle(C.soft)
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: H.gap) {
                                ForEach(Array(shown.enumerated()), id: \.element.id) { index, call in
                                    row(call, index: index, in: shown).id(call.id)
                                }
                            }
                        }
                        .backgroundPreferenceValue(Running.self) { visible in
                            if visible, phase == .active, let clock {
                                PhoneToolClock.Ticker(clock: clock, reading: reading).id(clock.id)
                            }
                        }
                    }
                    .id(category)
                }
            }
        }
        .buttonStyle(PhonePlainStyle())
        .onChange(of: groups.keys.sorted()) {
            if let category, groups[category] == nil {
                self.category = nil
                expanded = nil
            }
        }
        .padding(M.cardInside)
        .foregroundStyle(C.text)
        .background(C.bg.ignoresSafeArea())
        .textSelection(.disabled)
        .presentationDragIndicator(.visible)
    }

    private func heading(_ count: Int) -> some View {
        let scope = hasEarlierEvents == nil ? "loaded" : "recorded"
        let title = Text(verbatim: tool ?? (hasEarlierEvents == nil ? "Tool calls" : "Recorded tool calls"))
            .phoneFont(H.sectionSize, .semibold)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier(tool == nil ? "calls.title" : "access.calls.title")
        let amount = Text(verbatim: "\(count) \(scope) \(count == 1 ? "call" : "calls")")
            .phoneFont(H.detailSize).foregroundStyle(C.soft)
            .accessibilityIdentifier(tool == nil ? "calls.count" : "access.calls.count")
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: H.gap) {
                title.fixedSize()
                amount.fixedSize()
            }
            VStack(alignment: .leading, spacing: 0) {
                title.lineLimit(tool == nil ? nil : 1).truncationMode(.middle)
                amount.fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func filter(_ key: String?, activity: PhoneToolActivitySummary) -> some View {
        let title = key ?? "All"
        let selected = key == category
        return Button {
            expanded = nil
            category = key
        } label: {
            VStack {
                Text(verbatim: "\(title) · \(PhoneFormat.count(activity.total))")
                    .phoneFont(H.rowSize, .medium)
                    .foregroundStyle(selected ? C.accent : C.soft)
                Text(verbatim: activity.summary)
                    .phoneFont(H.detailSize)
                    .foregroundStyle(activity.running > 0 ? C.accent : activity.latest?.failed == true ? C.del : C.soft)
            }
            .padding(.horizontal, M.cardInside)
            .frame(minHeight: M.tap)
            .background(C.surface, in: RoundedRectangle(cornerRadius: M.cardRadius))
        }
        .accessibilityLabel(Text(verbatim: activity.spoken(title)))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("calls.filter.\(title)")
    }

    private func row(_ call: PhoneAgentCalls.Call, index: Int, in shown: [PhoneAgentCalls.Call]) -> some View {
        let open = call.id == expanded
        let title = call.title
        let when = call.when == 0 ? "" : Date(timeIntervalSince1970: Double(call.when) / 1000)
            .formatted(date: .abbreviated, time: .standard)
        let detail = [title == call.category ? "" : call.category, reading.status(call, on: clock), when]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: H.gap) {
            Button {
                expanded = open ? nil : call.id
            } label: {
                HStack {
                    Image(systemName: PhoneStep.Kind.of(verb: call.line.verb).symbol)
                        .phoneFont(PhoneTheme.Steps.icon)
                        .foregroundStyle(C.soft)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: H.gap) {
                        Text(verbatim: title).phoneFont(H.rowSize, .medium)
                        Text(verbatim: detail).phoneFont(H.detailSize).foregroundStyle(call.failed ? C.del : C.soft)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: open ? "chevron.up" : "chevron.down").foregroundStyle(C.soft).accessibilityHidden(true)
                }
                .multilineTextAlignment(.leading)
                .frame(minHeight: M.tap)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(Text(verbatim: "\(title), \(detail)"))
            .accessibilityValue(open ? "Expanded" : "Collapsed")
            .accessibilityIdentifier("calls.row.\(index)")
            if open {
                if let expanded, let timing = LoadedToolCall.measuredTiming(of: expanded, in: shown) {
                    let position = "Measured step \(timing.position) of \(timing.count)"
                    let start = "Start +\(timing.offset) from the first measured step"
                    let took = "Took \(timing.duration)"
                    let share = "\(timing.share) of measured tool time in this list"
                    VStack(alignment: .leading, spacing: PhoneTheme.Workspaces.rowLineGap) {
                        Text(verbatim: position).fontWeight(.semibold)
                        Text(verbatim: start)
                        Text(verbatim: took)
                        Text(verbatim: share)
                    }
                    .phoneFont(H.detailSize)
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: position))
                    .accessibilityValue(Text(verbatim: "\(start). \(took). \(share)."))
                    .accessibilityIdentifier("calls.timing")
                }
                if let steps = call.helperSummary {
                    field(steps.title, text: steps.text, id: "calls.helper")
                }
                field("Input", text: call.input, id: "calls.input")
                field(call.resultTitle, text: call.output, id: "calls.output")
            }
        }
        .padding(M.cardInside)
        .background(C.surface, in: RoundedRectangle(cornerRadius: M.cardRadius))
        .preference(key: Running.self, value: call.line.status == .running && !call.pending)
    }

    private func field(_ heading: String, text: String, id: String) -> some View {
        VStack(alignment: .leading, spacing: H.gap) {
            Text(verbatim: heading).phoneFont(H.detailSize, .semibold).foregroundStyle(C.soft).accessibilityAddTraits(.isHeader)
            Text(verbatim: text).phoneFont(H.detailSize, mono: true)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(id)
        }
    }
}
