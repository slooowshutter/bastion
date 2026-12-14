import SwiftUI

/// Access comes from the checked profile. Counts describe only loaded calls,
/// including calls that predate the current permissions.
public struct AgentToolDiagram: View {
    private let map: AgentToolMap
    private let agentName: String
    private let detail: String
    private let accent: Color
    private let rowPrefix: String
    private let open: (AgentToolMap.Tool) -> Void
    private let restore: Int?
    private let acceptRestore: @MainActor (Int) async -> Bool
    @FocusState private var focus: Int?
    @AccessibilityFocusState private var spoken: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled
    private var allowsMotion = true
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.layoutDirection) private var direction
    @ScaledMetric(relativeTo: .body) private var nodeWidth: CGFloat = 120
    @State private var wide: Bool?

    public init(map: AgentToolMap, agentName: String, detail: String, accent: Color, rowPrefix: String,
                open: @escaping (AgentToolMap.Tool) -> Void) {
        self.init(map: map, agentName: agentName, detail: detail, accent: accent, rowPrefix: rowPrefix,
                  restore: nil, acceptRestore: { _ in false }, open: open)
    }

    /// The caller scrolls to the row identifier, then confirms and consumes
    /// the pending return once the corresponding button has mounted.
    public init(map: AgentToolMap, agentName: String, detail: String, accent: Color, rowPrefix: String,
                restore: Int?, acceptRestore: @escaping @MainActor (Int) async -> Bool,
                open: @escaping (AgentToolMap.Tool) -> Void) {
        self.restore = restore
        self.acceptRestore = acceptRestore
        self.map = map
        self.agentName = ToolCallText.safe(agentName)
        self.detail = ToolCallText.safe(detail)
        self.accent = accent
        self.rowPrefix = rowPrefix
        self.open = open
    }

    /// A host app can further reduce motion without overriding accessibility settings.
    public func toolMotion(_ moves: Bool) -> Self {
        var diagram = self
        diagram.allowsMotion = moves
        return diagram
    }

    private static func count(_ n: Int) -> String {
        "\(n) loaded \(n == 1 ? "call" : "calls")"
    }

    var totals: String {
        guard let total = map.total, let running = map.running else { return "Loaded calls unknown" }
        return "\(Self.count(total)) · \(running) running"
    }

    var unmatchedNote: String? {
        guard let count = map.unmatched, count > 0 else { return nil }
        return count == 1
            ? "1 call couldn’t be matched to a listed tool."
            : "\(count) calls couldn’t be matched to listed tools."
    }

    static func value(_ tool: AgentToolMap.Tool) -> String {
        guard let calls = tool.calls, let activity = tool.activity else { return "Loaded calls unknown" }
        if calls.isEmpty { return activity }
        return "\(count(calls.count)) · \(tool.running > 1 ? "\(tool.running) running" : activity)"
    }

    static func label(_ row: ChatToolAccess.Row) -> String {
        "\(row.name), \(row.source), \(row.status)"
    }

    private static func canOpen(_ tool: AgentToolMap.Tool) -> Bool {
        tool.access.available && tool.calls != nil
    }

    func activate(_ id: Int) {
        guard let tool = map.rows.first(where: { $0.id == id }), Self.canOpen(tool) else { return }
        open(tool)
    }

    func acceptsReturn(to id: Int) async -> Bool {
        guard id == restore, let tool = map.rows.first(where: { $0.id == id }), Self.canOpen(tool) else { return false }
        await Task.yield()
        guard !Task.isCancelled, await acceptRestore(id) else { return false }
        return !Task.isCancelled
    }

    private var loadedActivity: some View {
        Text(verbatim: totals)
            .font(.subheadline.weight(.medium)).monospacedDigit()
            .accessibilityLabel("Loaded tool activity")
            .accessibilityValue(Text(verbatim: totals))
            .accessibilityIdentifier("\(rowPrefix).totals")
    }

    public var body: some View {
        let twoSides = wide == true && !typeSize.isAccessibilitySize && map.rows.count > 1
        let needed = nodeWidth * 4
        VStack(alignment: .leading, spacing: 10) {
            if let count = map.running, count > 0, let total = map.total {
                HStack(spacing: 8) {
                    Text("\(count) running")
                        .foregroundStyle(.blue)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Color.blue.opacity(0.12), in: Capsule())
                    Text(verbatim: Self.count(total))
                }
                .font(.subheadline.weight(.medium)).monospacedDigit()
                .accessibilityRepresentation { loadedActivity }
            } else {
                loadedActivity
            }
            if let note = unmatchedNote {
                Text(verbatim: note)
                    .font(.footnote).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("\(rowPrefix).unmatched")
            }
            Group {
                if twoSides {
                    let middle = (map.rows.count + 1) / 2
                    HStack(spacing: 28) {
                        tools(map.rows.prefix(middle))
                        agent.frame(width: nodeWidth)
                        tools(map.rows.dropFirst(middle))
                    }
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        agent
                        tools(map.rows[...]).padding(.leading, 24)
                    }
                }
            }
            .backgroundPreferenceValue(Endpoints.self) { points in
                GeometryReader { proxy in
                    if let origin = points[.agent] {
                        ForEach(map.rows) { tool in
                            if let end = points[.row(tool.id)] {
                                branch(tool, from: proxy[origin], to: proxy[end], wide: twoSides)
                            }
                        }
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .lineLimit(nil).multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: Bool.self) { $0.size.width >= needed } action: { wide = $0 }
    }

    private var agent: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: "person.crop.circle").foregroundStyle(accent).accessibilityHidden(true)
                Text(verbatim: agentName).font(.headline)
            }
            if !detail.isEmpty { Text(verbatim: detail).font(.footnote).foregroundStyle(.secondary) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(accent.opacity(0.45)) }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("\(rowPrefix).agent")
        .anchorPreference(key: Endpoints.self, value: .bounds) { [.agent: $0] }
    }

    private func tools(_ rows: ArraySlice<AgentToolMap.Tool>) -> some View {
        LazyVStack(spacing: 8) {
            ForEach(rows) { tool in
                let row = tool.access
                let value = Self.value(tool)
                let identifier = "\(rowPrefix).\(row.id)"
                // Measuring a wide diagram replaces the initial stack of buttons.
                let returning = restore == row.id && wide != nil
                Button { activate(tool.id) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(verbatim: row.name).font(.subheadline.weight(.semibold))
                            if Self.canOpen(tool) {
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.forward").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Text(verbatim: "\(row.source) · \(row.status)").font(.footnote).foregroundStyle(.secondary)
                        Text(verbatim: value)
                            .font(.caption.weight(.medium)).monospacedDigit()
                            .foregroundStyle(enabled && row.available && tool.running > 0 ? Color.blue : tool.calls?.first?.failed == true ? .red : .primary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!Self.canOpen(tool))
                #if os(macOS)
                .focusable(Self.canOpen(tool))
                #endif
                .focused($focus, equals: row.id)
                #if os(macOS)
                .onKeyPress(.return) { activate(row.id); return .handled }
                #endif
                .accessibilityLabel(Text(verbatim: Self.label(row)))
                .accessibilityValue(Text(verbatim: value))
                .accessibilityFocused($spoken, equals: row.id)
                .accessibilityIdentifier(identifier)
                .anchorPreference(key: Endpoints.self, value: .bounds) { [.row(row.id): $0] }
                .task(id: returning) {
                    guard returning, await acceptsReturn(to: row.id) else { return }
                    focus = row.id
                    spoken = row.id
                }
                .id(identifier)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private enum Endpoint: Hashable { case agent, row(Int) }
    private struct Endpoints: PreferenceKey {
        static var defaultValue: [Endpoint: Anchor<CGRect>] { [:] }
        static func reduce(value: inout [Endpoint: Anchor<CGRect>], nextValue: () -> [Endpoint: Anchor<CGRect>]) {
            value.merge(nextValue()) { _, new in new }
        }
    }

    enum Indicator: Equatable { case none, endpoint, glint }

    func indicator(_ tool: AgentToolMap.Tool, enabled: Bool, reduced: Bool) -> Indicator {
        guard enabled, Self.canOpen(tool), tool.running > 0 else { return .none }
        return reduced || !allowsMotion ? .endpoint : .glint
    }

    static func link(from node: CGRect, to card: CGRect, wide: Bool, direction: LayoutDirection) -> Path {
        let left = wide ? card.midX < node.midX : direction == .rightToLeft
        let end = CGPoint(x: left ? card.maxX : card.minX, y: card.midY)
        let x = end.x + (left ? 12 : -12)
        return Path { line in
            if wide {
                let start = CGPoint(x: left ? node.minX : node.maxX, y: node.midY)
                line.move(to: start)
                line.addCurve(to: end, control1: CGPoint(x: x, y: start.y), control2: CGPoint(x: x, y: end.y))
            } else {
                line.move(to: CGPoint(x: x, y: node.maxY))
                line.addLine(to: CGPoint(x: x, y: end.y - 8))
                line.addQuadCurve(to: end, control: CGPoint(x: x, y: end.y))
            }
        }
    }

    /// The prototype's 12% dash enters at the agent and leaves at the tool.
    nonisolated static func glint(on line: Path, at phase: CGFloat) -> Path {
        guard phase > 0, phase < 1 else { return Path() }
        let length: CGFloat = 0.12
        let head = phase * (1 + length)
        return line.trimmedPath(from: max(0, head - length), to: min(1, head))
    }

    @ViewBuilder private func branch(_ tool: AgentToolMap.Tool, from node: CGRect, to card: CGRect, wide: Bool) -> some View {
        let line = Self.link(from: node, to: card, wide: wide, direction: direction)
        let color = tool.access.available ? accent : Color.secondary
        let marker = indicator(tool, enabled: enabled, reduced: reduceMotion)
        line.stroke(color.opacity(marker == .glint ? 0.45 : 0.72),
                    style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: tool.access.available ? [] : [3, 4]))
        if marker == .endpoint, let end = line.currentPoint {
            Circle().fill(color).frame(width: 7, height: 7).position(end)
        } else if marker == .glint {
            KeyframeAnimator(initialValue: CGFloat.zero, repeating: true) { phase in
                Self.glint(on: line, at: phase)
                    .stroke(color, style: StrokeStyle(lineWidth: 1.75, lineCap: .round))
            } keyframes: { _ in
                MoveKeyframe(0)
                LinearKeyframe(1, duration: 1.4)
            }
        }
    }
}
