import BastionKit
import SwiftUI

/// A confirmation belongs to one stopped turn and one connection to its Mac.
struct NeedsYouLimitTarget: Equatable {
    let record: HostRecord
    let connection: ObjectIdentifier
    let generation: Int
    let epoch: UInt32?
    let workspaceCreated: UInt64
    let branch: String
    let projectID: String
    let organization: BNOrganization
    let accounts: [String]
    var chat: BNChat

    @MainActor init?(_ ask: NeedsYouAsk, host: PhoneHost, connection: ObjectIdentifier, generation: Int) {
        let work = host.work
        func unique<T>(_ rows: [T]) -> T? { rows.count == 1 ? rows.first : nil }
        guard !ask.recordID.isEmpty, !ask.chatID.isEmpty, !ask.workspaceID.isEmpty,
            host.id == ask.recordID, host.state == .ready, host.row == nil, !host.catchingUp,
            host.record.firstHostID?.isEmpty == false, !host.record.deviceID.isEmpty,
            let chat = unique(work.chats.filter { $0.chatID == ask.chatID }),
            chat.workspaceID == ask.workspaceID, chat.state == .limitWait, chat.pendingApprovals == 0,
            !chat.hasRetry, ChatCapabilities(chat.capabilities).accountIsMenu, ChatCapabilities(chat.capabilities).showsLimits,
            let space = unique(work.workspaces.filter { $0.workspaceID == ask.workspaceID }),
            space.state == .ready, space.label == ask.workspace, !space.projectID.isEmpty,
            let project = unique(work.projects.filter { $0.projectID == space.projectID }),
            !project.chief, !project.organizationID.isEmpty, !work.isChiefWorkspace(ask.workspaceID),
            let org = unique(work.organizations.filter { $0.organizationID == project.organizationID }),
            work.agents.filter({ $0.agentID == AgentKinds.orClaude(chat.agent) }).count <= 1,
            PhoneUsageSource.activeClaude(in: work, chatID: chat.chatID) == chat.account
        else { return nil }
        let configured = org.accounts.filter { $0.agent == AgentKinds.claude.id }
        let names = ChatAccounts.names(of: configured).filter { name in
            !name.isEmpty && name == name.trimmingCharacters(in: .whitespacesAndNewlines) &&
                PhoneUsageSource.uniquelyOwnedClaude(name, in: work, organization: org.organizationID)
        }
        guard names.contains(chat.account), names.count > 1 else { return nil }
        self.record = host.record
        self.connection = connection
        self.generation = generation
        epoch = host.host.epoch
        workspaceCreated = space.createdMs
        self.branch = space.branch
        self.projectID = space.projectID
        self.organization = org
        self.accounts = names
        self.chat = chat
    }

    var alternatives: [String] {
        chat.continuesAtMs == 0 ? ChatAccounts.others(accounts, current: chat.account) : []
    }

    /// The host buckets by native name. Two probes can spell the same standard
    /// window differently. Use its newest reading and reject conflicting ties.
    func options(_ history: BNLimitSamples, now: Date) -> [PhoneUsageReport.Limit] {
        guard !history.cut else { return [] }
        var report = PhoneUsageReport()
        report.read(history, now: now)
        return alternatives.compactMap { name in
            let rows = history.samples.filter { $0.agent == AgentKinds.claude.id && $0.account == name }
            let windows = Dictionary(grouping: rows) { LimitPoint($0).window }
            guard windows.values.allSatisfy({ samples in
                guard let row = samples.max(by: { $0.tsMs < $1.tsMs }),
                    samples.allSatisfy({ $0.tsMs < row.tsMs ||
                        ($0.status == row.status && $0.resetsAtMs == row.resetsAtMs &&
                            LimitPoint($0).usedPercent == LimitPoint(row).usedPercent) })
                else { return false }
                let expires = Date(timeIntervalSince1970: Double(row.resetsAtMs) / 1000)
                if row.resetsAtMs > 0 && expires <= now { return true }
                let stamp = Date(timeIntervalSince1970: Double(row.tsMs) / 1000)
                return row.tsMs > 0 && stamp <= now && row.status != "rejected" && row.status != "limited" &&
                    (!row.hasUsedPercent || (0..<100).contains(row.usedPercent))
            }) else { return nil }
            return report.limits.first { limit in
                limit.id.kind == AgentKinds.claude.id && limit.id.account == name &&
                    PhoneAccountWindow(rawValue: limit.id.name) != nil && limit.percent != nil &&
                    limit.reset.map { $0 > now } == true
            }
        }
    }
}

struct NeedsYouLimitChoice: Equatable {
    let target: NeedsYouLimitTarget
    let account: String

    var title: String { "Go on with account \(account)" }
    var explanation: String {
        ([ChatAccounts.confirmText(from: target.chat.account, to: account),
            "This asks your Mac to retry the stopped turn on the new account."] + ChatAccounts.costs).joined(separator: "\n\n")
    }

    /// A switch journals the account and limit notes. No other change to the
    /// stopped chat, organization, workspace or connection is part of this action.
    func switched(_ chat: BNChat) -> NeedsYouLimitTarget? {
        guard target.alternatives.contains(account), chat.account.utf8.elementsEqual(account.utf8),
              chat.lastSeq > target.chat.lastSeq else { return nil }
        var next = target
        next.chat.account = account
        next.chat.lastSeq = chat.lastSeq
        next.chat.activeMs = chat.activeMs
        next.chat.resetsAtMs = chat.resetsAtMs
        next.chat.continuesAtMs = chat.continuesAtMs
        if UsageWait.resetTooFar(target.chat) {
            next.chat.clearResetTooFar()
        }
        return next.chat == chat ? next : nil
    }
}

@MainActor extension PhoneModel {
    func limitTarget(_ ask: NeedsYouAsk) -> NeedsYouLimitTarget? {
        let hosts = hosts.filter { $0.id == ask.recordID }
        guard hosts.count == 1, let host = hosts.first,
            !answersOnTheirWay.keys.contains(where: { $0.chatID == ask.chatID }),
            let connection = connection(ofRecord: host.id)
        else { return nil }
        return NeedsYouLimitTarget(ask, host: host, connection: ObjectIdentifier(connection),
            generation: modelListsConnection[host.id, default: 0])
    }

    func limitOptions(_ ask: NeedsYouAsk, target: NeedsYouLimitTarget) async throws -> [PhoneUsageReport.Limit] {
        guard !Task.isCancelled, !target.alternatives.isEmpty, limitTarget(ask) == target,
            let source = PhoneUsageSource.live(recordID: ask.recordID, model: self, home: true)
        else { return [] }
        let samples = try await source.limits(PhoneUsageRange(.week, now: source.now, timeZone: .current))
        guard !Task.isCancelled, limitTarget(ask) == target else { return [] }
        return target.options(samples, now: hostNow(of: ask.recordID))
    }
}

enum NeedsYouLimitAction: Equatable {
    case idle
    case update(NeedsYouLimitChoice)
    case wait(NeedsYouLimitChoice, BNChat)
    case retry(NeedsYouLimitTarget)
    case invalid

    mutating func confirm(_ choice: NeedsYouLimitChoice, current: NeedsYouLimitTarget?) {
        guard self == .idle else { return }
        guard current == choice.target, choice.target.alternatives.contains(choice.account) else {
            self = .invalid
            return
        }
        self = .update(choice)
    }

    /// An idle process can still be stopping when update_chat replies. In either
    /// order, wait for both the reply and the matching change on the host stream.
    mutating func observe(_ current: NeedsYouLimitTarget?) {
        switch self {
        case .update(let choice):
            guard let current, current == choice.target || choice.switched(current.chat) == current else {
                self = .invalid
                return
            }
        case .wait(let choice, let answer):
            guard let current, answer == choice.target.chat || choice.switched(answer) != nil else {
                self = .invalid
                return
            }
            if current == choice.target { return }
            guard choice.switched(current.chat) == current, answer == choice.target.chat || answer == current.chat else {
                self = .invalid
                return
            }
            if current.chat.continuesAtMs != 0 {
                self = .idle
            } else {
                self = current.chat.resetsAtMs == 0 ? .retry(current) : .invalid
            }
        case .retry(let target):
            if current != target { self = .invalid }
        case .idle, .invalid: break
        }
    }
}

@MainActor extension PhoneModel {
    func changeLimitAccount(_ ask: NeedsYouAsk, choice: NeedsYouLimitChoice, visit: PhoneUsageWaitChoice? = nil) async throws -> BNChat? {
        if let visit {
            guard visit.ask == ask, visit.begin(choice, in: self) else { return nil }
        }
        let options = try await limitOptions(ask, target: choice.target)
        guard !Task.isCancelled, limitTarget(ask) == choice.target,
            options.contains(where: { $0.id.account.utf8.elementsEqual(choice.account.utf8) }),
            let connection = connection(ofRecord: ask.recordID)
        else { return nil }
        if let visit {
            guard visit.current(in: self) == choice.target else { return nil }
            let answer = try await connection.updateChat(choice.target.chat, account: choice.account,
                                                         generation: visit.link.commandGeneration, expectedHostID: visit.link.source.hostID)
            visit.received(answer)
            return answer
        }
        return try await connection.updateChat(ask.chatID, account: choice.account)
    }

    func retryLimit(_ ask: NeedsYouAsk, target: NeedsYouLimitTarget, visit: PhoneUsageWaitChoice? = nil) async throws -> Bool {
        guard !Task.isCancelled, target.chat.continuesAtMs == 0, target.chat.resetsAtMs == 0, limitTarget(ask) == target,
            let connection = connection(ofRecord: ask.recordID)
        else { return false }
        if let visit {
            guard visit.ask == ask, visit.beginRetry(target, in: self) else { return false }
            try await connection.retryChat(target.chat, generation: visit.link.commandGeneration,
                                            expectedHostID: visit.link.source.hostID)
        } else {
            try await connection.retryChat(ask.chatID)
        }
        return true
    }
}

private typealias C = PhoneTheme.Color
private typealias N = PhoneTheme.NeedsYou

struct NeedsYouLimitCard: View {
    let ask: NeedsYouAsk
    let chat: BNChat
    let model: PhoneModel?
    let open: @MainActor () -> Void
    let report: @MainActor (String) -> Void
    var visit: PhoneUsageWaitChoice?
    var doneID: String?

    private struct Confirmation {
        let choice: NeedsYouLimitChoice
        let inspection: PhoneUsageWaitChoice
    }

    @State private var loaded: NeedsYouLimitTarget?
    @State private var options: [PhoneUsageReport.Limit] = []
    @State private var failure: String?
    @State private var choice: Confirmation?
    @State private var confirmed: PhoneUsageWaitChoice?
    @State private var action: NeedsYouLimitAction = .idle
    @Environment(\.scenePhase) private var phase
    @State private var displayed = true

    private var inspection: PhoneUsageWaitChoice? {
        guard displayed, phase == .active, let model else { return nil }
        if let visit { return visit }
        if let confirmed { return confirmed }
        return PhoneUsageWaitChoice.forAsk(ask, model: model) { [$displayed] in $displayed.wrappedValue }
    }

    private var target: NeedsYouLimitTarget? {
        guard let model else { return nil }
        return inspection?.current(in: model)
    }

    static func explanation(_ chat: BNChat, now: Date) -> String {
        let name = chat.account.allSatisfy(\.isWhitespace) ? "(not reported)" : chat.account
        let reset = Date(timeIntervalSince1970: Double(chat.resetsAtMs) / 1000)
        let time = reset > now && reset < .distantFuture ? chat.resetsAtMs : 0
        var line = "Stopped. " + ChatAccounts.limitText(
            account: name, resetsAtMs: time, now: now, timeZone: .current, locale: .current)
        if UsageWait.resetTooFar(chat) { return line + " " + UsageWait.resetTooFarReason + "." }
        let scheduled = Date(timeIntervalSince1970: Double(chat.continuesAtMs) / 1000)
        if !chat.resetTooFar, scheduled > now && scheduled < .distantFuture {
            line += " " + ChatAccounts.goOnText(
                continuesAtMs: chat.continuesAtMs, resetsAtMs: time, now: now, timeZone: .current, locale: .current) + "."
        }
        return line
    }

    var body: some View {
        let current = target
        let operation = action
        let now = model?.hostNow(of: ask.recordID) ?? Date()
        VStack(alignment: .leading, spacing: N.buttonGap) {
            Text(verbatim: Self.explanation(chat, now: now))
                .phoneFont(N.stepSize).foregroundStyle(C.body)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("needsYou.limit.reason")
            if visit == nil {
                AnswerButton(title: "Open chat", filled: false, sending: false, off: false, action: open)
                    .accessibilityIdentifier("needsYou.limit.open")
            }
            if action != .idle {
                ProgressView(action == .invalid ? "Checking chat…" : "Waiting for your Mac…")
            } else if let current, current.chat == chat, loaded == current {
                if let failure {
                    Text(verbatim: failure).phoneFont(N.stepSize).foregroundStyle(C.soft)
                } else if visit != nil, !options.contains(where: { ($0.reset ?? .distantPast) > now }) {
                    Text("No other account has a verified available limit.")
                        .phoneFont(N.stepSize).foregroundStyle(C.soft)
                }
                ForEach(options) { limit in
                    if let reset = limit.reset, reset > now {
                        option(limit, target: current, now: now)
                    }
                }
            } else if let visit {
                if current == visit.target {
                    ProgressView("Checking other accounts…")
                } else {
                    Text("This waiting chat changed. Check its current status.").phoneFont(N.stepSize).foregroundStyle(C.soft)
                }
            }
            if visit != nil {
                AnswerButton(title: doneID == nil ? "Back to Usage" : "Done", filled: false, sending: false, off: sending, action: open)
                    .accessibilityIdentifier(doneID ?? "usage.wait.back")
            }
        }
        .padding(.bottom, N.cardVertical)
        .alert("Change account and retry?", isPresented: Binding(
            get: { choice != nil }, set: { if !$0 { choice = nil } }), presenting: choice
        ) { pick in
            Button(pick.choice.title) {
                guard action == .idle, displayed, phase == .active, let model,
                      pick.inspection.current(in: model) == pick.choice.target,
                      target == pick.choice.target else { return }
                confirmed = pick.inspection
                action.confirm(pick.choice, current: target)
            }
            Button("Cancel", role: .cancel) {}
        } message: { pick in
            let scope = pick.inspection.context + "\n\nOnly this chat will change account. Your default account and automatic restart settings will stay the same.\n\n"
            Text(verbatim: scope + pick.choice.explanation)
        }
        .task(id: current) { await load(current) }
        .onChange(of: current) { _, next in
            choice = nil
            observe(next)
        }
        .task(id: operation) { await perform(operation) }
        .interactiveDismissDisabled(visit != nil && sending)
        .onAppear { displayed = true }
        .onDisappear { invalidate() }
        .onChange(of: phase == .active && model != nil) { _, visible in
            if visible { displayed = true } else { invalidate() }
        }
    }

    private func invalidate() {
        displayed = false
        choice?.inspection.close()
        choice = nil
        confirmed?.close()
        confirmed = nil
        action = .idle
    }

    private var sending: Bool {
        switch action {
        case .update, .retry: true
        default: false
        }
    }

    private func observe(_ next: NeedsYouLimitTarget?) {
        let before = action
        if let visit, before == .idle, next != visit.target {
            report("This waiting chat changed. Check its current status.")
            return
        }
        action.observe(next)
        if visit != nil, case .wait = before, action == .idle { open() }
    }

    private func option(_ limit: PhoneUsageReport.Limit, target: NeedsYouLimitTarget, now: Date) -> some View {
        let pick = NeedsYouLimitChoice(target: target, account: limit.id.account)
        let meter = PhoneHomeUsageMeter(limit: limit, now: now)
        return Button {
            guard action == .idle, let inspection, let model,
                  inspection.target == target, inspection.current(in: model) == target else { return }
            choice = Confirmation(choice: pick, inspection: inspection)
        } label: {
            VStack(spacing: N.laterGap) {
                Text(verbatim: pick.title).phoneFont(N.buttonSize, .semibold)
                Text(verbatim: meter.title + " · " + meter.reading).phoneFont(N.stepSize)
            }
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(C.bg)
            .frame(maxWidth: .infinity, minHeight: PhoneTheme.Metric.tap)
            .padding(N.buttonGap)
            .background(C.text, in: RoundedRectangle(cornerRadius: PhoneTheme.Metric.cardRadius))
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityIdentifier("needsYou.limit.continue")
    }

    private func load(_ current: NeedsYouLimitTarget?) async {
        loaded = nil
        options = []
        failure = nil
        guard action == .idle, let current, current.chat == chat, let model, visit == nil || current == visit?.target else { return }
        do {
            let rows = try await model.limitOptions(ask, target: current)
            guard !Task.isCancelled, target == current else { return }
            options = rows
        } catch {
            guard !Task.isCancelled else { return }
            failure = "Couldn’t verify account limits. Check this Mac and try again."
        }
        loaded = current
    }

    private func perform(_ step: NeedsYouLimitAction) async {
        guard !Task.isCancelled, step == action else { return }
        do {
            switch step {
            case .idle:
                confirmed = nil
                return
            case .wait: return
            case .invalid:
                report("The chat or its accounts changed. Open the chat to check its status.")
                action = .idle
            case .update(let pick):
                guard let model, let confirmed, target == pick.target else { action = .invalid; return }
                let answer = try await model.changeLimitAccount(confirmed.ask, choice: pick, visit: confirmed)
                guard !Task.isCancelled, step == action else { return }
                guard let answer else { action = .invalid; return }
                action = .wait(pick, answer)
                observe(target)
            case .retry(let expected):
                guard let model, let confirmed, target == expected,
                      try await model.retryLimit(confirmed.ask, target: expected, visit: confirmed) else {
                    if !Task.isCancelled { action = .invalid }
                    return
                }
                if !Task.isCancelled {
                    if visit != nil { open() }
                    action = .idle
                }
            }
        } catch {
            guard !Task.isCancelled, step == action else { return }
            if visit != nil {
                report("Couldn’t confirm the change and retry. Open the chat to check its status.")
                action = .idle
                return
            }
            let reason = PhoneCreateError.of(error).message
            if case .retry = step {
                report("The account changed, but the retry failed. " + reason)
            } else {
                report("Couldn’t change the account. " + reason)
            }
            action = .idle
        }
    }
}
