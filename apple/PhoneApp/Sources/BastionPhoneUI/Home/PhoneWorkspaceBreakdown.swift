import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home
private typealias M = PhoneTheme.Metric

struct PhoneWorkspaceBreakdown: View {
    let data: WorkspaceBreakdown
    let names: [String: String]
    let verified: Bool
    let reader: ScrollViewProxy
    @Binding var measure: WorkspaceBreakdown.Measure?
    var turns: PhoneWorkspaceTurns?
    var activity: [String: WorkspaceUsageActivity] = [:]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    // Closing retires the visit but leaves the button mounted at the same position.
    @State private var anchor: (id: String, visit: UUID?)?
    private var selected: (id: String, visit: UUID)? {
        guard let anchor, let visit = anchor.visit else { return nil }
        return (anchor.id, visit)
    }
    @Environment(\.scenePhase) private var phase
    @State private var jump: String?
    @AccessibilityFocusState private var focused: String?

    private var expanded: Bool { verified && measure != nil }

    private var topCostID: String? {
        guard expanded, let id = data.topID, let name = names[id],
              names.values.count(where: { $0.localizedCaseInsensitiveCompare(name) == .orderedSame }) == 1 else { return nil }
        return id
    }

    var body: some View {
        let top = topCostID
        let rows = data.rows(by: expanded ? measure ?? .tokens : .tokens)
        VStack(alignment: .leading, spacing: 0) {
            if verified {
                Button {
                    measure = expanded ? nil : .cost
                    anchor = nil
                    jump = nil
                } label: {
                    HStack {
                        Text("Explore cost and tokens")
                        Spacer(minLength: 0)
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    }
                    .phoneFont(H.rowSize, .medium).foregroundStyle(C.accent)
                    .frame(minHeight: M.tap)
                    .contentShape(Rectangle())
                }
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                .accessibilityIdentifier("usage.workspace.explore")
            }
            if expanded { totals(rows, topID: top) }
            // The open row can grow by more than a screen when a preview arrives.
            // Keep it out of the lazy stack's height estimates while scrolling.
            if expanded, let anchor, let index = rows.firstIndex(where: { $0.id == anchor.id }) {
                otherRows(rows[..<index], top: top)
                step(rows[index], index: index, top: top)
                otherRows(rows[(index + 1)...], top: top)
            } else {
                otherRows(rows[...], top: top)
            }
        }
        .padding(.horizontal, M.cardInside)
        .background(RoundedRectangle(cornerRadius: M.cardRadius).fill(C.surface))
        .onChange(of: turns?.request.attempt) { anchor = nil }
        .onChange(of: phase) { if phase != .active { anchor = nil } }
        .onDisappear { anchor = nil }
    }

    @ViewBuilder private func otherRows(_ rows: ArraySlice<WorkspaceBreakdown.Row>, top: String?) -> some View {
        if !rows.isEmpty {
            LazyVStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { offset, row in
                    step(row, index: rows.startIndex + offset, top: top)
                }
            }
        }
    }

    private func step(_ row: WorkspaceBreakdown.Row, index: Int, top: String?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if index > 0 || expanded { PhoneHairline() }
            if expanded {
                workspace(row, index: index, top: row.id == top)
            } else {
                amount(row, value: exact(row.tokens))
                    .padding(.vertical, H.gap)
                    .accessibilityElement(children: .combine)
            }
        }
        .id(row.id)
    }

    private func totals(_ rows: [WorkspaceBreakdown.Row], topID: String?) -> some View {
        VStack(alignment: .leading, spacing: H.gap) {
            HStack(spacing: 0) {
                ForEach(WorkspaceBreakdown.Measure.allCases, id: \.rawValue) { option in
                    Button { measure = option } label: {
                        Text(option.rawValue)
                            .phoneFont(H.rowSize, .medium)
                            .foregroundStyle(measure == option ? C.text : C.soft)
                            .frame(maxWidth: .infinity, minHeight: M.tap)
                            .background(RoundedRectangle(cornerRadius: M.cardRadius).fill(measure == option ? C.sunk : .clear))
                            .contentShape(Rectangle())
                    }
                    .accessibilityAddTraits(measure == option ? .isSelected : [])
                    .accessibilityIdentifier(option == .cost ? "usage.workspace.cost" : "usage.workspace.tokens")
                }
            }
            Text(verbatim: "Total cost " + cost(data.totalCost))
                .phoneFont(H.sectionSize, .semibold).foregroundStyle(C.text)
            Text(verbatim: "Total tokens " + exact(data.totalTokens))
                .phoneFont(H.rowSize, .medium).foregroundStyle(C.text)
            HStack(spacing: H.gap) {
                Label("Input \(exact(data.input))", systemImage: "circle.fill").foregroundStyle(C.accent)
                Label("Output \(exact(data.output))", systemImage: "circle.fill").foregroundStyle(C.blue)
            }
            .accessibilityElement(children: .combine)
            if let id = topID, let name = names[id], let top = rows.first(where: { $0.id == id }) {
                Button {
                    anchor = (id, UUID())
                    jump = id
                    reader.scrollTo(id, anchor: .center)
                } label: {
                    Text(verbatim: "Most expensive · \(name) · \(cost(top.cost))")
                        .phoneFont(H.rowSize, .medium).foregroundStyle(C.accent)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, minHeight: M.tap, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .accessibilityHint("Show this workspace’s details")
                .accessibilityIdentifier("usage.workspace.top")
            }
            Text("Only reported amounts are included. Bars compare the values shown.")
            if data.costPartial { Text("Some workspace costs are missing.") }
            if data.tokensPartial { Text("Some token counts are missing.") }
        }
        .phoneFont(H.detailSize).foregroundStyle(C.soft)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.bottom, H.gap)
    }

    private func workspace(_ row: WorkspaceBreakdown.Row, index: Int, top: Bool) -> some View {
        let open = selected?.id == row.id
        let state = open ? Text("Expanded") : Text("Collapsed")
        let running = activity[row.id].flatMap { status -> String? in
            guard status.running > 0 else { return nil }
            return status.running == 1 ? "1 chat running now" : "\(status.running) chats running now"
        }
        let failed = activity[row.id].flatMap { status -> String? in
            guard status.failed > 0 else { return nil }
            return status.failed == 1 ? "Latest turn failed in 1 chat" : "Latest turn failed in \(status.failed) chats"
        }
        let value = measure == .cost ? cost(row.cost) : UsageBoard.tokensText(row.tokens)
        return VStack(alignment: .leading, spacing: H.gap) {
            Button { anchor = (row.id, open ? nil : UUID()) } label: {
                VStack(alignment: .leading, spacing: H.gap) {
                    amount(row, value: value)
                    if top {
                        Text("Top cost")
                            .phoneFont(H.detailSize, .semibold).foregroundStyle(C.accent)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let running {
                        Label {
                            Text(verbatim: running)
                        } icon: {
                            if reduceMotion { Image(systemName: "play.circle.fill") }
                            else { ProgressView().controlSize(.small).tint(C.blue) }
                        }
                        .foregroundStyle(C.blue)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    if let failed {
                        Label { Text(verbatim: failed) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
                            .foregroundStyle(C.del)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    bar(row)
                }
                .phoneFont(H.detailSize)
                .multilineTextAlignment(.leading)
                .frame(minHeight: M.tap)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(Text(verbatim: [names[row.id] ?? "Unknown workspace", value, model(row), running, failed]
                .compactMap { $0 }.joined(separator: ", ")))
            .accessibilityValue(top ? Text("\(state), Top cost") : state)
            .accessibilityIdentifier("usage.workspace.row.\(index)")
            .accessibilityFocused($focused, equals: row.id)
            if open {
                let price = row.cost.map { $0 == 0 ? WorkspaceSpend.reportedDollars($0) : "USD \($0)" } ?? "Not reported"
                let time = WorkspaceBreakdown.groupedDuration(row.durationMs, exact: true) ?? "Not reported"
                Text(verbatim: "Reported cost \(price)\nTokens \(exact(row.tokens))\n\(split(row.input, row.output))\nTurn time \(time)")
                    .phoneFont(H.detailSize).foregroundStyle(C.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("usage.workspace.details")
                    .task(id: jump) {
                        // Focus once the destination has entered the lazy stack.
                        if jump == row.id {
                            focused = row.id
                            jump = nil
                        }
                    }
                if phase == .active, let visit = selected?.visit, let turns, names[row.id] != nil {
                    turns.view(row.id, visit: visit) {
                        expanded && selected?.id == row.id && selected?.visit == visit
                    }
                }
            }
        }
        .padding(.vertical, H.gap)
    }

    private func model(_ row: WorkspaceBreakdown.Row) -> String? {
        verified && names[row.id] != nil ? row.modelSummary : nil
    }

    private func amount(_ row: WorkspaceBreakdown.Row, value: String) -> some View {
        VStack(alignment: .leading, spacing: H.gap) {
            HStack(spacing: H.gap) {
                Text(verbatim: names[row.id] ?? "Unknown workspace")
                    .foregroundStyle(C.text).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Text(verbatim: value)
                    .monospacedDigit().foregroundStyle(C.soft).multilineTextAlignment(.trailing)
                if expanded {
                    Image(systemName: selected?.id == row.id ? "chevron.up" : "chevron.down").foregroundStyle(C.accent)
                }
            }
            .phoneFont(H.rowSize)
            if let summary = model(row) {
                Text(verbatim: summary)
                    .phoneFont(H.detailSize).foregroundStyle(C.soft)
                    .multilineTextAlignment(.leading)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func bar(_ row: WorkspaceBreakdown.Row) -> some View {
        GeometryReader { proxy in
            let width = proxy.size.width * row.width
            HStack(spacing: 0) {
                if measure == .tokens, let share = row.inputShare {
                    Rectangle().fill(C.accent).frame(width: width * share)
                    Rectangle().fill(C.blue)
                } else {
                    Rectangle().fill(measure == .tokens ? C.soft : C.accent)
                }
            }
            .frame(width: width)
            .offset(x: proxy.size.width * row.offset)
        }
        .frame(height: PhoneTheme.Workspaces.rowDot)
        .background(C.sunk)
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }

    private func cost(_ amount: Double?) -> String {
        amount.map { WorkspaceSpend.reportedDollars($0) } ?? "Not reported"
    }

    private func exact(_ tokens: UInt64?) -> String {
        tokens?.formatted() ?? "Not reported"
    }

    private func split(_ input: UInt64?, _ output: UInt64?) -> String {
        "Input \(exact(input)) · Output \(exact(output))"
    }
}
