import BastionKit
import SwiftUI

struct PhoneModelSpendSource: Sendable {
    struct ID: Equatable, Sendable {
        let machine: PhoneToolActivity.Identity
        let epoch: UInt32?
    }

    struct Request: Sendable {
        let attempt: UUID
        let id: ID
        let period: PhoneUsagePeriod
        let range: PhoneUsageRange
        let zone: TimeZone

        func matches(_ host: PhoneUsageSource, recordID: String?, period: PhoneUsagePeriod) -> Bool {
            id.machine.recordID == recordID && self.period == period && host.models?.id == id
                && host.connectionID == id.machine.connection && contains(now: host.now)
        }

        func contains(now: Date) -> Bool {
            guard now.timeIntervalSince1970 > 0, now < .distantFuture else { return false }
            let current = PhoneUsageRange(period, now: now, timeZone: zone)
            return current.tokensFromMs == range.tokensFromMs && current.toMs >= range.toMs
        }

        func comparison(_ report: ModelSpend) -> ModelSpendChange.Request? {
            guard id.epoch != nil, range.tokensFromMs < range.toMs else { return nil }
            return ModelSpendChange.Request(shown: report, interval: range.tokensFromMs..<range.toMs,
                                            period: period == .today ? .previousDay : .previousWeek, zone: zone)
        }
    }

    let id: ID
    let current: @MainActor @Sendable () -> Bool
    let query: @Sendable (PhoneUsageRange) async throws -> BNUsageReport
    var compare: (@MainActor @Sendable (Request, ModelSpendChange.Request) async throws -> ModelSpendChange)?
    var toolCalls: (@MainActor @Sendable (Request) async throws -> UInt64)?

    @MainActor static func live(_ model: PhoneModel, recordID: String) -> Self? {
        let identity: @MainActor () -> ID? = {
            let matches = model.hosts.filter { $0.id == recordID }
            guard !recordID.isEmpty, matches.count == 1, let host = matches.first, host.state == .ready,
                  host.row == nil, !host.catchingUp, let paired = host.record.firstHostID, !paired.isEmpty,
                  let connection = model.connection(ofRecord: recordID) else { return nil }
            return ID(machine: .init(recordID: recordID, hostID: paired, connection: ObjectIdentifier(connection),
                                     generation: model.modelListsConnection[recordID, default: 0]), epoch: host.host.epoch)
        }
        guard let id = identity(), let connection = model.connection(ofRecord: recordID) else { return nil }
        var source = Self(id: id, current: { identity() == id }, query: { range in
            try await connection.usageQuery(fromMs: range.tokensFromMs, toMs: range.toMs,
                                            groupBy: [.model], utcOffsetMinutes: range.offsetMinutes)
        })
        let link: @MainActor @Sendable () -> PhoneMachineLink.ID? = {
            guard let active = model.connection(ofRecord: recordID) else { return nil }
            return PhoneMachineLink(recordID, hosts: model.hosts, connection: active,
                                    generation: model.modelListsConnection[recordID, default: 0])?.id
        }
        guard let owner = link(), owner.epoch != nil, owner.epoch == id.epoch,
              owner.source == id.machine else { return source }
        let current: @MainActor @Sendable (Request) -> Bool = { visit in
            !Task.isCancelled && visit.id == id && link() == owner && visit.contains(now: model.hostNow(of: recordID))
        }
        source.toolCalls = { visit in
            let range = visit.range
            guard visit.period == .today, range.tokensFromMs < range.toMs, current(visit) else { throw CancellationError() }
            let count = try await connection.spendToolCalls(
                interval: range.tokensFromMs..<range.toMs, offsetMinutes: range.offsetMinutes,
                generation: owner.commandGeneration, expectedHostID: owner.source.hostID)
            guard current(visit) else { throw CancellationError() }
            return count
        }
        source.compare = { visit, item in
            guard current(visit), visit.comparison(item.shown) == item else { throw CancellationError() }
            let result = try await connection.modelSpendChange(item, generation: owner.commandGeneration,
                                                               expectedHostID: owner.source.hostID)
            guard current(visit), result.request == item else { throw CancellationError() }
            return result
        }
        return source
    }

    @MainActor func read(_ request: Request) async -> Result<ModelSpend, PhoneCreateError>? {
        guard !Task.isCancelled, request.id == id, current() else { return nil }
        do {
            let report = try await query(request.range)
            guard !Task.isCancelled, current() else { return nil }
            return .success(ModelSpend(report))
        } catch {
            guard !Task.isCancelled, current() else { return nil }
            return .failure(PhoneCreateError.of(error))
        }
    }
}

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home
private typealias M = PhoneTheme.Metric

struct PhoneModelSpend: View {
    let source: PhoneModelSpendSource
    let request: PhoneModelSpendSource.Request
    @Binding var expanded: Bool
    var footer: SpendFooter?
    @State private var response: Result<ModelSpend, PhoneCreateError>?

    var body: some View {
        VStack(alignment: .leading, spacing: H.gap) {
            Button {
                response = nil
                expanded.toggle()
            } label: {
                HStack {
                    Text("Spend by model").phoneFont(H.rowSize, .medium)
                    Spacer(minLength: 0)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                }
                .frame(minHeight: M.tap)
                .contentShape(Rectangle())
            }
            .foregroundStyle(C.accent)
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            .accessibilityIdentifier("usage.models")
            if expanded {
                switch response {
                case .success(let report):
                    PhoneModelSpendRows(report: report, period: request.period, source: source, visit: request, footer: footer)
                case .failure(let error):
                    Text(verbatim: "Couldn’t load model costs. " + error.message)
                        .phoneFont(H.detailSize).foregroundStyle(C.del)
                        .accessibilityIdentifier("usage.models.error")
                case nil:
                    ProgressView("Reading reported costs…")
                }
            }
        }
        .padding(.horizontal, M.cardInside)
        .padding(.bottom, expanded ? M.cardInside : 0)
        .background(RoundedRectangle(cornerRadius: M.cardRadius).fill(C.surface))
        .task(id: expanded) {
            guard expanded else { return }
            let next = await source.read(request)
            if !Task.isCancelled { response = next }
        }
    }
}

struct PhoneModelSpendRows: View {
    let report: ModelSpend
    let period: PhoneUsagePeriod
    var source: PhoneModelSpendSource?
    var visit: PhoneModelSpendSource.Request?
    var footer: SpendFooter?
    @Environment(\.timeZone) private var zone
    @Environment(\.scenePhase) private var phase
    @State private var selectedID: String?

    var body: some View {
        let selected = report.parts.first { $0.id == selectedID }
        VStack(alignment: .leading, spacing: H.gap) {
            if let amount = selected?.amount ?? report.total {
                Text(verbatim: WorkspaceSpend.reportedDollars(amount) + " reported")
                    .phoneFont(H.sectionSize, .semibold).foregroundStyle(C.text).monospacedDigit()
                    .accessibilityIdentifier("usage.models.amount")
                if selectedID == nil, phase == .active, let source, let visit,
                   visit.id == source.id, visit.zone == zone, visit.period == period, source.current(),
                   let compare = source.compare, let request = visit.comparison(report) {
                    ModelSpendComparison(request, increase: C.del, decrease: C.add) { item in
                        let current: @MainActor () -> Bool = {
                            !Task.isCancelled && phase == .active && selectedID == nil && source.current()
                                && zone == visit.zone && item == request
                        }
                        guard current() else { throw CancellationError() }
                        let result = try await compare(visit, item)
                        guard current() else { throw CancellationError() }
                        return result
                    }
                    .foregroundStyle(C.accent)
                }
                Text(verbatim: [period.rawValue, selected?.title ?? "All models", percent(selected)]
                    .filter { !$0.isEmpty }.joined(separator: " · "))
                    .accessibilityIdentifier("usage.models.selection")
                if !report.cut, let total = report.total, total > 0 {
                    Canvas { context, size in
                        var left: CGFloat = 0
                        for (index, part) in report.parts.enumerated() {
                            guard let share = part.share else { continue }
                            let width = size.width * share
                            let area = CGRect(x: left, y: 0, width: width, height: size.height)
                            context.fill(Path(area), with: .color(tone(index)))
                            left += width
                        }
                    }
                    .frame(height: PhoneTheme.Workspaces.rowDot)
                    .clipShape(Capsule())
                    .accessibilityHidden(true)
                }
                ForEach(Array(report.parts.enumerated()), id: \.element.id) { index, part in
                    model(part, index: index)
                }
            } else {
                Text("No model costs reported for this period.")
                    .accessibilityIdentifier("usage.models.empty")
            }
            if report.cut {
                Text("Only part of this report is available. Model shares are unavailable.")
            } else if report.partial, let total = report.total {
                Text(total > 0 ? "Some costs are missing. Shares use reported prices only." : "Some costs are missing. Model shares are unavailable.")
            } else if report.total != nil {
                Text("Includes only prices reported by agents.")
            }
            // Workspace tokens and tool calls cover all models.
            if selectedID == nil, let footer { footer.foregroundStyle(C.accent) }
        }
        .phoneFont(H.detailSize)
        .foregroundStyle(C.soft)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("usage.models.report")
    }

    private func tone(_ index: Int) -> Color {
        C.accent.opacity(1 - 0.7 * Double(index) / Double(report.parts.count))
    }

    private func percent(_ part: ModelSpend.Part?) -> String {
        part?.share?.formatted(.percent.precision(.fractionLength(0...1))) ?? ""
    }

    private func model(_ part: ModelSpend.Part, index: Int) -> some View {
        let selected = part.id == selectedID
        let amount = [WorkspaceSpend.reportedDollars(part.amount), percent(part)].filter { !$0.isEmpty }.joined(separator: " · ")
        return Button {
            selectedID = selected ? nil : part.id
        } label: {
            HStack(spacing: H.gap) {
                Circle().fill(tone(index)).frame(width: PhoneTheme.Workspaces.rowDot, height: PhoneTheme.Workspaces.rowDot)
                Text(verbatim: part.title).foregroundStyle(C.text).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Text(verbatim: amount).monospacedDigit().multilineTextAlignment(.trailing).layoutPriority(1)
                if selected { Image(systemName: "checkmark").foregroundStyle(C.accent) }
            }
            .frame(minHeight: M.tap)
            .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel(Text(verbatim: "\(part.title), \(amount) reported"))
        .accessibilityHint(selected ? "Returns to all models" : "Shows this model’s reported spend")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("usage.models.row.\(index)")
    }
}
