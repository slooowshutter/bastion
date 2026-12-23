import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias N = PhoneTheme.NeedsYou

/// A history check is for one Mac and one local day. It never changes a
/// Chief item or adds a second copy to the completed test count.
@MainActor struct NeedsYouChiefCheck {
    struct Mac: Equatable, Identifiable {
        let link: PhoneMachineLink.ID
        let name: String
        let offset: TimeInterval
        var id: String { link.source.recordID }

        static func == (a: Self, b: Self) -> Bool {
            a.link == b.link && a.offset == b.offset && a.name.utf8.elementsEqual(b.name.utf8)
                && a.id.utf8.elementsEqual(b.id.utf8) && a.link.device.utf8.elementsEqual(b.link.device.utf8)
                && a.link.source.hostID.utf8.elementsEqual(b.link.source.hostID.utf8)
        }
    }

    let id = UUID()
    let mac: Mac
    let visit: UUID
    let window: ChiefAnswerReport.Window

    private static func machine(_ record: String, in model: PhoneModel) -> (Mac, Connection)? {
        guard let link = NeedsYouChiefReceipt.link(record, in: model), BastionID.isValid(link.id.source.hostID),
              let name = OrganizationAccounts.display(link.host.record.name), !BastionID.isValid(name.lowercased()),
              model.hosts.count(where: { OrganizationAccounts.display($0.record.name)?.lowercased() == name.lowercased() }) == 1
        else { return nil }
        var source = link.id.source
        source.epoch = link.id.epoch
        guard let clock = model.turnClock(on: source)?.host else { return nil }
        return (Mac(link: link.id, name: name, offset: clock.offset), link.connection)
    }

    static func machines(in model: PhoneModel) -> [Mac] {
        model.hosts.compactMap { machine($0.id, in: model)?.0 }
    }

    init?(_ mac: Mac, visit: UUID, now: Date, calendar: Calendar) {
        guard let window = ChiefAnswerReport.Window(now: now, calendar: calendar, offset: mac.offset) else { return nil }
        self.mac = mac
        self.visit = visit
        self.window = window
    }

    func current(in model: PhoneModel, answers: NeedsYouAnswers, now: Date, calendar: Calendar) -> Connection? {
        guard answers.listVisit == visit, let (machine, connection) = Self.machine(mac.id, in: model),
              machine == mac, window.isCurrent(now: now, calendar: calendar, offset: machine.offset) else { return nil }
        return connection
    }

    func read(in model: PhoneModel, answers: NeedsYouAnswers, calendar: @MainActor () -> Calendar,
              presented: @MainActor () -> Bool) async -> Result<ChiefAnswerReport, PhoneCreateError>? {
        func live() -> Connection? {
            guard !Task.isCancelled, presented() else { return nil }
            return current(in: model, answers: answers, now: Date(), calendar: calendar())
        }
        guard let connection = live() else { return nil }
        let result: Result<ChiefAnswerReport, PhoneCreateError>
        do {
            let report = try await connection.chiefAnswers(window, generation: mac.link.commandGeneration,
                                                            expectedHostID: mac.link.source.hostID)
            guard report.window == window else { return nil }
            result = .success(report)
        } catch {
            let text = (error as? CommandError)?.code == .invalidArgument
                ? "Update this Mac to check Chief answers." : "Chief answers are unavailable on this Mac."
            result = .failure(.init(message: text))
        }
        return live() === connection ? result : nil
    }

    static func outcome(_ outcome: BNChiefReceiptOutcome) -> String {
        switch outcome {
        case .questionAnswered: "Question answered"
        case .looksRight: "Looks right"
        case .somethingWrong: "Something is wrong"
        case .works: "Works"
        case .doesNotWork: "Does not work"
        case .unspecified, .UNRECOGNIZED: "Answer unavailable"
        }
    }
}

struct NeedsYouChiefHistory: View {
    let model: PhoneModel
    let answers: NeedsYouAnswers
    let visit: UUID
    let presented: @MainActor () -> Bool

    @Environment(\.calendar) private var calendar
    @Environment(\.timeZone) private var zone
    @State private var disclosure: UUID?
    @State private var check: NeedsYouChiefCheck?
    @State private var response: Result<ChiefAnswerReport, PhoneCreateError>?

    private var local: Calendar {
        var value = calendar
        value.timeZone = zone
        return value
    }

    private func clear() {
        disclosure = nil
        check = nil
        response = nil
    }

    private func active(_ request: NeedsYouChiefCheck) -> Bool {
        disclosure != nil && check?.id == request.id && presented()
            && request.current(in: model, answers: answers, now: Date(), calendar: local) != nil
    }

    var body: some View {
        let valid = check.map(active) ?? true
        VStack(alignment: .leading, spacing: N.buttonGap) {
            Button {
                if disclosure != nil { clear() }
                else if presented(), answers.listVisit == visit { disclosure = UUID() }
            } label: {
                HStack(spacing: N.buttonGap) {
                    Image(systemName: "clock")
                    Text("Check Chief answers").fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Image(systemName: disclosure == nil ? "chevron.down" : "chevron.up")
                }
                .phoneFont(N.stepSize, .semibold)
                .frame(minHeight: PhoneTheme.Metric.tap)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Check Chief answers")
            .accessibilityValue(disclosure == nil ? "Collapsed" : "Expanded")
            .accessibilityIdentifier("needsYou.history")
            if let drawing = disclosure {
                let machines = NeedsYouChiefCheck.machines(in: model).filter {
                    ChiefAnswerReport.Window(now: Date(), calendar: local, offset: $0.offset) != nil
                }
                if machines.isEmpty {
                    line("No paired Mac is available to check today’s Chief answers.", id: "unavailable")
                } else {
                    ForEach(machines) { mac in
                        let selected = check?.mac == mac && valid
                        let busy = selected && response == nil
                        let action = selected ? (busy ? "Checking" : "Refresh") : "Check"
                        Button {
                            guard disclosure == drawing, presented(), answers.listVisit == visit,
                                  check?.mac != mac || response != nil,
                                  let next = NeedsYouChiefCheck(mac, visit: visit, now: Date(), calendar: local),
                                  next.current(in: model, answers: answers, now: Date(), calendar: local) != nil else { return }
                            response = nil
                            check = next
                        } label: {
                            Text(verbatim: "\(action) · \(mac.name)")
                                .phoneFont(N.stepSize, .medium)
                                .foregroundStyle(C.accent)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, minHeight: PhoneTheme.Metric.tap, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .accessibilityHint("Checks today’s recorded Chief answers on this Mac.")
                        .accessibilityIdentifier("needsYou.history.check")
                        .disabled(busy)
                    }
                }
                if valid, let check {
                    switch response {
                    case .success(let report): details(report, name: check.mac.name)
                    case .failure(let error): line("\(check.mac.name) · \(error.message)", id: "unavailable")
                    case nil: line("Checking today’s answers on \(check.mac.name)…", id: "waiting")
                    }
                }
            }
        }
        .buttonStyle(PhonePlainStyle())
        .foregroundStyle(C.text)
        .padding(.horizontal, PhoneTheme.Metric.side)
        .onDisappear { clear() }
        .onChange(of: valid) { if !valid { clear() } }
        .onChange(of: local) { clear() }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in clear() }
        .task(id: check?.id) {
            guard let check, response == nil, active(check) else { return }
            let result = await check.read(in: model, answers: answers, calendar: { local }, presented: { active(check) })
            guard !Task.isCancelled, self.check?.id == check.id else { return }
            guard active(check), let result else { clear(); return }
            response = result
        }
    }

    private func line(_ text: String, id: String) -> some View {
        Text(verbatim: text)
            .phoneFont(N.linkSize)
            .foregroundStyle(C.soft)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("needsYou.history." + id)
    }

    private func time(_ date: Date) -> String {
        var format = Date.FormatStyle(date: .omitted, time: .shortened)
        format.timeZone = zone
        return date.formatted(format)
    }

    @ViewBuilder private func details(_ report: ChiefAnswerReport, name: String) -> some View {
        line("\(name) · Checked today at \(time(report.window.checkedAt))", id: "source")
        let rows = report.reply.receipts
        if rows.isEmpty {
            line("No Chief answers recorded today.", id: "empty")
        } else {
            if report.reply.cut { line("Showing only the latest \(rows.count) answers.", id: "cut") }
            ForEach(rows.indices, id: \.self) { index in
                let item = rows[index]
                line("\(NeedsYouChiefCheck.outcome(item.outcome)) · \(time(report.answerDate(item)))", id: "row")
            }
        }
    }
}
