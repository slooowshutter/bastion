import BastionKit
import SwiftUI
import os

extension PhoneUsageReport {
    func splitRevision(on host: PhoneUsageSource, selected: String?) -> UUID? {
        guard !limitsCut, limitsError == nil, let id = host.split?.id,
              id.machine.recordID == selected, id.machine.connection == host.connectionID,
              id == limitSource, id == host.models?.id, limitOwners == host.organizations else { return nil }
        return historyRevision
    }
}

struct PhoneUsageSplitSource: Sendable {
    struct Target: Equatable, Sendable {
        let revision: UUID
        let id: PhoneModelSpendSource.ID
        let point: LimitPoint
        let request: UsageSplitCosts.Request
    }

    let id: PhoneModelSpendSource.ID
    let current: @MainActor @Sendable () -> (work: WorkState, now: Date)?
    let query: @Sendable (UsageSplitCosts.Request) async throws -> BNUsageReport

    @MainActor func target(_ limit: PhoneUsageReport.Limit, revision: UUID, now: Date) -> Target? {
        guard id.epoch != nil, let point = limit.point, limit.id.kind == point.kind,
              limit.id.account.utf8.elementsEqual(point.account.utf8), limit.id.name == point.window,
              limit.percent == point.usedPercent, !limit.expired, let reset = limit.reset, reset > now,
              reset == Date(timeIntervalSince1970: Double(point.resetsAtMs) / 1000), let live = current(),
              let request = UsageSplitCosts.Request(point: point, cut: false, in: live.work, now: live.now)
        else { return nil }
        return Target(revision: revision, id: id, point: point, request: request)
    }

    @MainActor func read(_ target: Target) async -> Result<UsageSplitCosts, PhoneCreateError>? {
        func valid() -> Bool {
            guard !Task.isCancelled, target.id == id, let live = current() else { return false }
            return target.request == UsageSplitCosts.Request(point: target.point, cut: false, in: live.work, now: live.now)
        }
        guard valid() else { return nil }
        do {
            let report = try await query(target.request)
            guard valid() else { return nil }
            guard let costs = UsageSplitCosts(report, request: target.request) else {
                return .failure(.init(message: "No complete workspace prices for this reading."))
            }
            return .success(costs)
        } catch {
            guard valid() else { return nil }
            Logger(subsystem: "com.marclamy.bastion", category: "phone-usage")
                .error("Workspace costs failed: \(String(describing: error), privacy: .private)")
            return .failure(.init(message: "Couldn’t load workspace costs. Try again."))
        }
    }
}

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home

struct PhoneUsageSplit: View {
    let source: PhoneUsageSplitSource
    let target: PhoneUsageSplitSource.Target
    @State private var opened: PhoneUsageSplitSource.Target?
    @State private var response: Result<UsageSplitCosts, PhoneCreateError>?
    @State private var pending: Task<Void, Never>?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let expanded = opened == target
        VStack(alignment: .leading, spacing: H.gap) {
            Button {
                if expanded { close() } else { load() }
            } label: {
                HStack {
                    Text("By workspace")
                    Spacer(minLength: 0)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                }
                .frame(minHeight: PhoneTheme.Metric.tap)
                .contentShape(Rectangle())
            }
            .phoneFont(H.rowSize, .medium).foregroundStyle(C.accent)
            .accessibilityLabel(Text(verbatim: "Reported costs by workspace, \(target.point.account), \(target.request.period)"))
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            .accessibilityIdentifier("usage.split")
            .disabled(!expanded && pending != nil)
            if expanded {
                switch response {
                case .success(let costs):
                    PhoneUsageSplitRows(costs: costs, point: target.point)
                case .failure(let error):
                    Text(verbatim: error.message)
                        .phoneFont(H.detailSize).foregroundStyle(C.soft)
                        .accessibilityIdentifier("usage.split.error")
                case nil:
                    ProgressView("Reading workspace costs…")
                }
            }
        }
        .onChange(of: target) { close() }
        .onChange(of: phase) { if phase != .active { close() } }
        .onDisappear { close() }
    }

    private func close() {
        pending?.cancel()
        opened = nil
        response = nil
    }

    private func load() {
        guard pending == nil else { return }
        opened = target
        pending = Task {
            defer { pending = nil }
            let result = await source.read(target)
            guard !Task.isCancelled, opened == target else { return }
            if let result { response = result } else { close() }
        }
    }
}

struct PhoneUsageSplitRows: View {
    let costs: UsageSplitCosts
    let point: LimitPoint
    @State private var selected: String?
    @FocusState private var focused: Bool

    var body: some View {
        let sample = Date(timeIntervalSince1970: Double(point.tsMs) / 1000)
        let parts = Array(costs.parts.enumerated())
        VStack(alignment: .leading, spacing: H.gap) {
            Text(verbatim: costs.summary)
                .phoneFont(H.rowSize, .semibold).foregroundStyle(C.text)
                .accessibilityIdentifier("usage.split.total")
            Text("Through \(sample.formatted(date: .abbreviated, time: .shortened))")
                .accessibilityIdentifier("usage.split.time")
            bar
            if let part = costs.parts.first(where: { $0.id == selected }) {
                Text(verbatim: part.readout)
                    .phoneFont(H.rowSize, .semibold).foregroundStyle(C.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("usage.split.readout")
            }
            ForEach(parts, id: \.element.id) { index, part in
                let focus = selected == part.id
                Button {
                    toggle(part.id)
                } label: {
                    HStack(spacing: H.gap) {
                        Circle().fill(tone(index)).frame(width: H.talkDot, height: H.talkDot)
                        Text(verbatim: part.readout).foregroundStyle(C.text).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        if focus { Image(systemName: "checkmark").foregroundStyle(C.accent) }
                    }
                    .frame(minHeight: PhoneTheme.Metric.tap)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel(Text(verbatim: part.readout))
                .accessibilityHint(focus ? "Show all shares" : "Highlight this share")
                .accessibilityAddTraits(focus ? .isSelected : [])
                .accessibilityIdentifier("usage.split.part.\(index)")
            }
            Text(verbatim: costs.note).accessibilityIdentifier("usage.split.note")
        }
        .phoneFont(H.detailSize)
        .foregroundStyle(C.soft)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: costs) { selected = nil }
        .onChange(of: point) { selected = nil }
    }

    // The shares are cumulative. A boundary belongs to the segment starting
    // there, and the last positive share includes the bar's trailing edge.
    static func segment(at x: CGFloat, width: CGFloat, parts: [UsageSplitCosts.Part]) -> String? {
        guard width.isFinite, width > 0, x >= 0, x <= width else { return nil }
        return parts.last { $0.width > 0 && width * $0.offset <= x }?.id
    }

    private var bar: some View {
        let parts = costs.parts
        let value = parts.first { $0.id == selected }?.readout ?? costs.summary
        return GeometryReader { proxy in
            Canvas { context, size in
                for (index, part) in parts.enumerated() {
                    let rect = CGRect(x: size.width * part.offset, y: 0, width: size.width * part.width, height: size.height)
                    let faded = selected != nil && selected != part.id
                    context.fill(Path(rect), with: .color(tone(index).opacity(faded ? 0.2 : 1)))
                }
            }
            .frame(height: PhoneTheme.Workspaces.rowDot)
            .clipShape(Capsule())
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { location in
                guard let id = Self.segment(at: location.x, width: proxy.size.width, parts: parts) else { return }
                focused = true
                toggle(id)
            }
        }
        .frame(height: PhoneTheme.Metric.tap)
        .focusable()
        .focused($focused)
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { key in
            guard focused, key.modifiers.intersection([.option, .shift, .command, .control]).isEmpty else { return .ignored }
            move(forward: key.key == .rightArrow)
            return .handled
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Reported cost by workspace")
        .accessibilityValue(Text(verbatim: value))
        .accessibilityHint("Swipe up or down to move between workspaces and the total.")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: move(forward: true)
            case .decrement: move(forward: false)
            @unknown default: break
            }
        }
        .accessibilityIdentifier("usage.split.bar")
    }

    private func toggle(_ id: String) {
        selected = selected == id ? nil : id
    }

    private func move(forward: Bool) {
        let parts = costs.parts.filter { $0.width > 0 }
        guard let index = parts.firstIndex(where: { $0.id == selected }) else {
            selected = (forward ? parts.first : parts.last)?.id
            return
        }
        let next = index + (forward ? 1 : -1)
        selected = parts.indices.contains(next) ? parts[next].id : nil
    }

    private func tone(_ index: Int) -> Color {
        let colors = [C.accent, C.blue, C.orange, C.amber]
        return colors[index % colors.count]
    }
}
