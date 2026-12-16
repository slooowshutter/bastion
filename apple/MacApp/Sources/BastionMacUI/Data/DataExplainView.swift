import BastionKit
import SwiftUI

struct DataExplainConfirmation: View {
    let request: DataExplainRequest
    @ObservedObject var editor: DataSQLEditor

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Explain Analyze runs this query")
                    .font(DataLook.ui(14, .semibold))
                Spacer()
                Button("Cancel") { editor.cancelExplanation() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("data.explain.cancel")
            }
            // In a short split, keep the action below the warning, never
            // alongside a clipped preview. Long statements scroll separately.
            ViewThatFits(in: .vertical) {
                VStack(alignment: .leading, spacing: 8) {
                    warning
                    ScrollView { sql }.frame(minHeight: DataLook.header)
                    run
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) { warning; sql; run }
                }
            }
        }
        .buttonStyle(.bordered)
        .padding(12)
    }

    private var warning: some View {
        let endpoint = URLComponents(string: request.database.address)?.percentEncodedHost
        let destination = [DataTagMark.name(request.database.tag), request.database.name, endpoint, request.host]
            .compactMap { $0 }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: destination)
                .foregroundStyle(request.database.tag == .production ? DataLook.red : DataLook.text)
                .accessibilityIdentifier("data.explain.target")
            Text(verbatim: "Workspace \(request.workspace) · Connection \(request.database.connectionID)")
                .foregroundStyle(DataLook.mute)
            if request.database.tag == .production {
                Text("This query will run on Production. It can affect live workloads.")
                    .foregroundStyle(DataLook.red)
            }
            Text("PostgreSQL uses a read-only transaction. Functions can still have side effects. Use a role with read-only privileges.")
                .foregroundStyle(DataLook.soft)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var sql: some View {
        Text(verbatim: request.sql)
            .font(DataLook.mono())
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10).background(DataLook.wash, in: RoundedRectangle(cornerRadius: 8))
            .accessibilityIdentifier("data.explain.statement")
    }

    private var run: some View {
        Button(request.database.tag == .production ? "Run Explain Analyze on Production" : "Run Explain Analyze") {
            editor.confirm(request)
        }
        .disabled(editor.checking != nil)
        .accessibilityIdentifier("data.explain.confirm")
    }
}

struct DataExplainView: View {
    let plan: DataExplainPlan
    let result: BNDataResult
    @State private var selected = 0
    @FocusState private var focused: Int?

    var body: some View {
        if let message = plan.fallback {
            Text(verbatim: message).foregroundStyle(DataLook.amber)
                .padding(.horizontal, 16)
                .accessibilityIdentifier("data.explain.fallback")
            if result.columns.count == 1, !result.rows.isEmpty,
               result.rows.allSatisfy({ $0.cells.count == 1 && $0.cells.first?.isNull == false }) {
                ScrollView([.vertical, .horizontal]) {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        ForEach(result.rows.indices, id: \.self) { i in
                            if let cell = result.rows[i].cells.first {
                                Text(verbatim: cell.cut ? cell.text + "…" : cell.text)
                                    .fixedSize().textSelection(.enabled)
                            }
                        }
                    }
                    .font(DataLook.mono()).padding(12)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .accessibilityIdentifier("data.explain.raw")
            } else if !result.columns.isEmpty {
                DataResultGrid(result: result)
            }
        } else {
            ScrollViewReader { reader in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(verbatim: [plan.planning.map { "Planning \($0) ms" }, plan.execution.map { "Execution \($0) ms" }]
                            .compactMap { $0 }.joined(separator: " · "))
                            .monospacedDigit()
                            .accessibilityIdentifier("data.explain.timing")
                        Spacer()
                        navigation(reader)
                    }
                    if let buffers = plan.planningBuffers {
                        Text(verbatim: "Planning buffers · " + buffers)
                            .foregroundStyle(DataLook.soft)
                            .monospacedDigit()
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("data.explain.planningBuffers")
                    }
                    Text("Step times include child steps. Bars compare time across all loops.")
                        .foregroundStyle(DataLook.soft)
                    list(reader)
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private func navigation(_ reader: ScrollViewProxy) -> some View {
        HStack {
            Button("Parent step", systemImage: "arrow.left") { move(.leftArrow, from: selected, using: reader) }
                .disabled(Self.destination(for: .leftArrow, from: selected, in: plan) == selected)
                .help("Go to parent step (←)")
                .accessibilityIdentifier("data.explain.parent")
            Button("First child step", systemImage: "arrow.right") { move(.rightArrow, from: selected, using: reader) }
                .disabled(Self.destination(for: .rightArrow, from: selected, in: plan) == selected)
                .help("Go to first child step (→)")
                .accessibilityIdentifier("data.explain.child")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    private func list(_ reader: ScrollViewProxy) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(plan.steps.indices, id: \.self) { i in
                    step(plan.steps[i], index: i)
                        .focused($focused, equals: i)
                        .id(i)
                }
            }
        }
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end]) { key in
            guard let focused, key.modifiers.intersection([.command, .option, .control]).isEmpty else { return .ignored }
            move(key.key, from: focused, using: reader)
            return .handled
        }
    }

    private func move(_ key: KeyEquivalent, from index: Int, using reader: ScrollViewProxy) {
        let destination = Self.destination(for: key, from: index, in: plan)
        selected = destination
        reader.scrollTo(destination)
        focused = destination
    }

    static func destination(for key: KeyEquivalent, from index: Int, in plan: DataExplainPlan) -> Int {
        guard plan.steps.indices.contains(index) else { return index }
        return switch key {
        case .leftArrow: plan.steps[index].parent ?? index
        case .rightArrow: plan.steps[index].firstChild ?? index
        case .upArrow: max(0, index - 1)
        case .downArrow: min(plan.steps.count - 1, index + 1)
        case .home: 0
        case .end: plan.steps.count - 1
        default: index
        }
    }

    private func step(_ step: DataExplainPlan.Step, index: Int) -> some View {
        let indent = min(CGFloat(step.level) * (DataLook.row / 2), DataLook.header)
        let slowest = index == plan.slowest
        let warning = step.estimateWarning
        let details = selected == index ? step.explainedDetails : []
        let tip = selected == index ? step.scanTip : nil
        let label = ["Step \(index + 1), level \(step.level + 1)", step.title, step.operation, step.facts,
                     slowest ? "Slowest including child steps" : nil, warning,
                     details.isEmpty ? nil : details.joined(separator: ", "), tip]
            .compactMap { $0 }.joined(separator: ", ")
        return Button {
            selected = index
            focused = index
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                if slowest { Text("Slowest including child steps").foregroundStyle(DataLook.amber) }
                Text(verbatim: step.title).font(DataLook.mono()).foregroundStyle(DataLook.text)
                if let operation = step.operation { Text(verbatim: operation).foregroundStyle(DataLook.soft) }
                if let warning { Text(verbatim: warning).foregroundStyle(DataLook.amber) }
                Text(verbatim: step.facts).monospacedDigit().foregroundStyle(DataLook.soft)
                if let elapsed = step.inclusive, let longest = plan.longest {
                    GeometryReader { proxy in
                        Rectangle().fill(slowest ? DataLook.amber : DataLook.green)
                            .frame(width: proxy.size.width * CGFloat(elapsed / longest))
                    }
                    .frame(height: 3)
                }
                if !details.isEmpty {
                    Text(verbatim: details.joined(separator: "\n")).font(DataLook.mono()).foregroundStyle(DataLook.soft)
                }
                if let tip { Text(verbatim: tip).foregroundStyle(DataLook.soft) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(9)
            .background(selected == index ? DataLook.selected : DataLook.wash, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.leading, indent)
        .padding(.top, index == 0 ? 0 : 5)
        .background(alignment: .leading) {
            if indent > 0 { branches(to: index).frame(width: indent) }
        }
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityAddTraits(selected == index ? .isSelected : [])
        .accessibilityIdentifier("data.explain.step.\(index)")
    }

    private func branches(to index: Int) -> some View {
        GeometryReader { proxy in
            Path { path in
                let unit = DataLook.row / 2
                let size = proxy.size
                var x = (size.width / unit).rounded(.down) * unit - unit / 2
                var child = index
                // Only walk the levels that fit in the capped gutter.
                while x > 0, let parent = plan.steps[child].parent {
                    let continues = plan.steps[parent].lastChild != child
                    if child == index || continues {
                        path.move(to: CGPoint(x: x, y: 0))
                        path.addLine(to: CGPoint(x: x, y: continues ? size.height : size.height / 2))
                    }
                    if child == index {
                        path.move(to: CGPoint(x: x, y: size.height / 2))
                        path.addLine(to: CGPoint(x: size.width, y: size.height / 2))
                    }
                    child = parent
                    x -= unit
                }
            }
            .stroke(DataLook.mute)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
