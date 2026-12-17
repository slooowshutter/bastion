import AppKit
import BastionKit
import SwiftUI

/// One local-day report for one visible disclosure. It never contributes to the receipt count.
@MainActor
final class NeedsYouChiefHistory: ObservableObject {
    struct Mac: Equatable, Identifiable {
        let target: LiveMachineTarget
        let generation: Int
        let epoch: UInt32
        let offset: TimeInterval
        let day: Date
        let zone: TimeZone
        let visit: UUID
        let registration: Int
        let placement: UUID
        let disclosure: UUID
        let spelling: Data
        var id: String { target.record.id }
        var name: String { target.record.name }
    }

    struct ButtonTarget {
        let mac: Mac
        let generation: Int
    }

    private struct Read {
        let id = UUID()
        let mac: Mac
        let window: ChiefAnswerReport.Window
    }

    struct Answer: Equatable {
        let time: String
        let outcome: String

        init?(_ item: BNChiefReceipt, time: String) {
            self.time = time
            switch item.outcome {
            case .questionAnswered: outcome = "Question answered"
            case .looksRight: outcome = "Looks right"
            case .somethingWrong: outcome = "Something is wrong"
            case .works: outcome = "Works"
            case .doesNotWork: outcome = "Does not work"
            case .unspecified, .UNRECOGNIZED: return nil
            }
        }
    }

    enum Status: Equatable {
        case checking
        case unavailable
        case checked(time: String, answers: [Answer], cut: Bool)
    }

    private weak var model: DashboardModel?
    private weak var work: NeedsYouWork?
    private var kind: HomeNeedKind?
    private var pending: Task<Void, Never>?
    private var read: Read?
    @Published private var disclosure: UUID?
    @Published private var macs: [Mac] = []
    @Published private var result: Status?

    init(model: DashboardModel?, work: NeedsYouWork) {
        self.model = model
        self.work = work
    }

    var expanded: Bool { disclosure != nil }

    func select(_ kind: HomeNeedKind?) {
        guard kind != self.kind else { return }
        self.kind = kind
        close()
    }

    func open(_ show: Bool) {
        guard show else { close(); return }
        guard !expanded, allowed, let model, work?.answerPlacement(in: model) != nil else { return }
        disclosure = UUID()
        refresh()
    }

    func close() {
        guard expanded else { return }
        disclosure = nil
        macs = []
        drop()
    }

    private func drop() {
        pending?.cancel()
        pending = nil
        read = nil
        result = nil
    }

    private var allowed: Bool {
        guard kind == nil, let model, model.page == .needsYou, !model.isFixture, !model.showingProjects,
              model.needsYou.projectID == nil, model.activeAtWorkMenu == nil, let work,
              NeedsYouWork.of(model) === work, work.visibleDashboard(in: model) != nil,
              let app = work.source.testApp?(), app === model.registeredApp(), app.work === model.owner?.work,
              app.appIsActive(), !app.anySheetOpen(), NSApp.modalWindow == nil else { return false }
        return true
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        if let model { calendar.timeZone = model.timeZone }
        return calendar
    }

    private var available: [Mac] {
        guard let disclosure, allowed, let model, let placement = model.owner?.dashboard?.placement,
              let app = model.registeredApp() else { return [] }
        let now = model.clock()
        let calendar = calendar
        return app.order.compactMap { id in
            guard let target = LiveMachineTarget.resolve(id, in: app), BastionID.isValid(target.welcome),
                  let host = app.hosts[id], host.welcomeOS == "macos",
                  app.pairing.protocolVersion(ofHost: id) == Limits.protocolVersion,
                  let generation = app.dashboardGeneration(id), host.toolSnapshotGeneration == generation,
                  let epoch = host.state.epoch, let offset = host.verifiedClockOffset,
                  ChiefAnswerReport.Window(now: now, calendar: calendar, offset: offset) != nil else { return nil }
            let name = target.record.name
            guard OrganizationAccounts.display(name) == name, NeedsYouTestReceipt.safe(name),
                  !BastionID.isValid(name.lowercased()), name != id, name != target.record.deviceID,
                  app.hosts.values.count(where: { $0.welcomeHostID == target.welcome }) == 1,
                  app.hosts.values.count(where: { $0.record.name.lowercased() == name.lowercased() }) == 1
            else { return nil }
            return Mac(target: target, generation: generation, epoch: epoch, offset: offset,
                       day: calendar.startOfDay(for: now), zone: calendar.timeZone, visit: model.overviewVisit,
                       registration: model.appGeneration, placement: placement, disclosure: disclosure,
                       spelling: Data(name.utf8))
        }
    }

    var choices: [Mac] {
        let live = available
        return macs.filter { live.contains($0) }
    }

    private func current(_ request: Read) -> Bool {
        guard request.id == read?.id, let model, choices.contains(request.mac) else { return false }
        return request.window.isCurrent(now: model.clock(), calendar: calendar, offset: request.mac.offset)
    }

    private func mayRead(_ request: Read) -> Bool {
        guard let model, current(request) else { return false }
        return work?.answerPlacement(in: model) == request.mac.placement
    }

    var display: (mac: Mac, status: Status)? {
        guard let read, let result, current(read) else { return nil }
        return (read.mac, result)
    }

    /// The existing host listener can only invalidate a read. A fresh tap is always required.
    func refresh() {
        guard expanded else { return }
        guard allowed else { close(); return }
        let live = available
        if macs != live { macs = live }
        if let read, !current(read) { drop() }
    }

    // Reading the socket's generation is local. Only a click below can issue a command.
    func button(for mac: Mac) async -> ButtonTarget? {
        guard let generation = await mac.target.connection.chatActionGeneration,
              !Task.isCancelled, choices.contains(mac) else { return nil }
        return ButtonTarget(mac: mac, generation: generation)
    }

    func check(_ button: ButtonTarget) {
        let mac = button.mac
        guard pending == nil, let model, choices.contains(mac), work?.answerPlacement(in: model) == mac.placement,
              let window = ChiefAnswerReport.Window(now: model.clock(), calendar: calendar, offset: mac.offset)
        else { return }
        let request = Read(mac: mac, window: window)
        read = request
        result = .checking
        pending = Task { [weak self] in
            let connection = mac.target.connection
            let generation = await connection.chatActionGeneration
            guard let self, !Task.isCancelled, self.read?.id == request.id else { return }
            defer { if self.read?.id == request.id { self.pending = nil } }
            guard self.mayRead(request) else { self.drop(); return }
            guard generation == button.generation else { self.drop(); return }
            do {
                let report = try await connection.chiefAnswers(window, generation: button.generation,
                                                               expectedHostID: mac.target.welcome)
                let after = await connection.chatActionGeneration
                guard !Task.isCancelled, self.read?.id == request.id else { return }
                guard after == generation, self.mayRead(request), report.window == window else { self.drop(); return }
                let answers = report.reply.receipts.compactMap { item in
                    Answer(item, time: model.clock(of: report.answerDate(item)))
                }
                guard answers.count == report.reply.receipts.count else { self.result = .unavailable; return }
                self.result = .checked(time: model.clock(of: window.checkedAt), answers: answers, cut: report.reply.cut)
            } catch {
                guard !Task.isCancelled, self.read?.id == request.id else { return }
                guard self.mayRead(request) else { self.drop(); return }
                self.result = .unavailable
            }
        }
    }
}

struct NeedsYouChiefHistorySection: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var history: NeedsYouChiefHistory

    var body: some View {
        let look = model.look
        let choices = history.choices
        let display = history.display
        DisclosureGroup(isExpanded: Binding(get: { history.expanded }, set: { history.open($0) })) {
            VStack(alignment: .leading, spacing: 6) {
                if choices.isEmpty {
                    Text("No verified Mac available.")
                }
                ForEach(choices) { mac in
                    let action = display?.mac == mac ? "Refresh" : "Check"
                    ChiefHistoryButton(mac: mac, history: history, action: action)
                        .disabled(display?.status == .checking)
                }
                if let display {
                    Text(verbatim: display.mac.name).font(look.ui(12, .medium)).foregroundStyle(look.strong)
                    switch display.status {
                    case .checking:
                        Text("Checking today’s Chief answers…")
                    case .unavailable:
                        Text("Chief answers unavailable. Check the connection and try again.")
                    case .checked(let time, let answers, let cut):
                        Text(verbatim: "Checked today at \(time)")
                        if cut { Text("Showing only the latest answers.") }
                        if answers.isEmpty { Text("No Chief answers yet today.") }
                        ForEach(Array(answers.enumerated()), id: \.offset) { _, answer in
                            Text(verbatim: "\(answer.outcome) · \(answer.time)")
                        }
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .font(look.ui(12)).foregroundStyle(look.soft)
            .controlSize(.small)
        } label: {
            Text("Check Chief answers").font(look.ui(12, .medium)).foregroundStyle(look.strong)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("needs-you.chief-history")
        .onDisappear { history.close() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in history.close() }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in history.close() }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in history.close() }
    }
}

private struct ChiefHistoryButton: View {
    let mac: NeedsYouChiefHistory.Mac
    let history: NeedsYouChiefHistory
    let action: String
    @State private var target: NeedsYouChiefHistory.ButtonTarget?

    var body: some View {
        let drawn = target
        Button {
            if let drawn, drawn.mac == mac { history.check(drawn) }
        } label: {
            Text(verbatim: "\(action) \(mac.name)").multilineTextAlignment(.leading)
        }
        .disabled(drawn?.mac != mac)
        .accessibilityIdentifier("needs-you.chief-history.check")
        .task(id: mac) {
            let current = await history.button(for: mac)
            if !Task.isCancelled { target = current }
        }
    }
}
