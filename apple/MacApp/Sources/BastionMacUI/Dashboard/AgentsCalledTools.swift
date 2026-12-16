import BastionKit
import SwiftUI

/// A call can predate today's access. Keep the two facts visible separately,
/// including calls that matched tools the agent can no longer use.
struct AgentsCalledTools: View {
    let map: AgentToolMap
    let look: DashboardLook
    let expanded: Bool
    let restore: String?
    let restored: () -> Void
    let acceptsKey: () -> Bool
    let toggle: (_ restoreFocus: Bool) -> Bool
    let open: (AgentToolMap.Tool, Bool) -> Bool
    @FocusState private var focus: String?
    @AccessibilityFocusState private var spoken: String?
    @State private var chipWidth = DashboardAgentsMetrics.toolCenter

    static let profile = "dashboard.agents.access.profile"

    static func identifier(_ id: Int, chip: Bool) -> String {
        chip ? "dashboard.agents.called.tool.\(id)" : "dashboard.agents.access.tool.\(id)"
    }

    private func count(_ value: Int) -> String {
        "\(value) loaded \(value == 1 ? "call" : "calls")"
    }

    private var totals: String {
        guard let total = map.total, let running = map.running else { return "Loaded calls unknown" }
        return "\(count(total)) · \(running) running"
    }

    var body: some View {
        let called = map.rows.filter { $0.calls?.isEmpty == false }
        VStack(alignment: .leading, spacing: 8) {
            NotionHeading("Tools it called")
            Text(verbatim: totals)
                .monospacedDigit()
                .foregroundStyle((map.running ?? 0) > 0 ? look.accent : look.body)
                .accessibilityLabel("Loaded tool activity")
                .accessibilityValue(Text(verbatim: totals))
                .accessibilityIdentifier("dashboard.agents.access.tool.totals")
            if !called.isEmpty {
                DashboardFlow(spacing: 6, lineSpacing: 6) {
                    ForEach(called) { row in button(row, chip: true) }
                }
            }
            if let unmatched = map.unmatched, unmatched > 0 {
                Text(verbatim: "\(count(unmatched)) couldn’t be matched to the listed tools.")
                    .foregroundStyle(look.body)
                    .accessibilityIdentifier("dashboard.agents.access.tool.unmatched")
            }
            Button { _ = toggle(false) } label: {
                HStack(spacing: 6) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    Text("Current tool access").fontWeight(.medium)
                    Text("\(map.rows.count)").monospacedDigit().foregroundStyle(look.muted)
                }
                .foregroundStyle(look.strong)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusable()
            .focused($focus, equals: Self.profile)
            .onKeyPress(keys: [.return, .escape], phases: .down) { event in
                guard event.modifiers.isEmpty, focus == Self.profile, acceptsKey() else { return .ignored }
                if event.key == .escape { return collapse() }
                return toggle(false) ? .handled : .ignored
            }
            .accessibilityLabel("Current tool access")
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            .accessibilityFocused($spoken, equals: Self.profile)
            .accessibilityIdentifier(Self.profile)
            .id(Self.profile)
            if expanded {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(map.rows) { row in button(row, chip: false) }
                }
            }
        }
        .font(look.ui(DashboardMetrics.bodyFont))
        .frame(maxWidth: .infinity, alignment: .leading)
        .notionTokens(look.tokens)
        .onGeometryChange(for: CGFloat.self) { min(DashboardAgentsMetrics.toolCenter, $0.size.width) } action: {
            chipWidth = $0
        }
    }

    private func collapse() -> KeyPress.Result {
        guard expanded, toggle(true) else { return .ignored }
        focus = Self.profile
        spoken = Self.profile
        return .handled
    }

    private func activity(_ row: AgentToolMap.Tool) -> String {
        guard let calls = row.calls, let status = row.activity else { return "Loaded calls unknown" }
        if calls.isEmpty { return status }
        return count(calls.count) + " · " + (row.running > 1 ? "\(row.running) running" : status)
    }

    private func button(_ row: AgentToolMap.Tool, chip: Bool) -> some View {
        let tool = row.access
        let enabled = tool.available && row.calls != nil
        let id = Self.identifier(row.id, chip: chip)
        let label = "\(tool.name), \(tool.source), \(tool.status)"
        let value = activity(row)
        let act = {
            guard enabled, open(row, chip) else { return false }
            // A press can arrive while the disclosure still has keyboard focus.
            // Release it before the call list replaces this view and takes focus.
            focus = nil
            spoken = nil
            return true
        }
        return Button { _ = act() } label: {
            if chip {
                HStack(spacing: 6) {
                    if row.running > 0 {
                        Image(systemName: "circle.dotted").foregroundStyle(look.accent)
                    } else if row.calls?.first?.failed == true {
                        Image(systemName: "exclamationmark.circle").foregroundStyle(look.red)
                    }
                    Text(verbatim: tool.name).lineLimit(1).truncationMode(.middle)
                    if let calls = row.calls {
                        Text("\(calls.count)").monospacedDigit().foregroundStyle(look.soft).fixedSize()
                    }
                    if !enabled { Image(systemName: "lock") }
                }
                .foregroundStyle(look.strong)
                .padding(.horizontal, 8)
                .frame(maxWidth: chipWidth, minHeight: 28)
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(look.hairlineStrong) }
                .contentShape(Rectangle())
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: "\(tool.name) · \(tool.status)").foregroundStyle(look.strong)
                    Text(verbatim: "\(tool.source) · \(value)").font(look.ui(DashboardMetrics.smallFont))
                        .monospacedDigit().foregroundStyle(look.body)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .focusable(enabled)
        .focused($focus, equals: id)
        .onKeyPress(keys: [.return, .escape], phases: .down) { event in
            guard event.modifiers.isEmpty, enabled, focus == id, acceptsKey() else { return .ignored }
            if event.key == .escape { return chip ? .ignored : collapse() }
            return act() ? .handled : .ignored
        }
        .help(Text(verbatim: label + " · " + value))
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityValue(Text(verbatim: value))
        .accessibilityFocused($spoken, equals: id)
        .accessibilityIdentifier(id)
        // The call list still owns focus during the transaction that removes
        // it. Restore on the mounted row after the scroll back to it.
        .task(id: restore == id) {
            guard restore == id, enabled else { return }
            await Task.yield()
            guard !Task.isCancelled else { return }
            focus = id
            spoken = id
            restored()
        }
        .id(id)
    }
}
