import Foundation

// Card A406. The device tool on the Mac in front of the owner: the requests
// of the `device` stream of each host, the checks before a card, the cards,
// the allow list, and the answers, never two runs for one request
// (CONTRACTS-4.md 14.2 rules 1 and 7, 14.4, 14.6). Host data is text: this
// type never parses or runs a command; it only says what the app must do.

/// The two switches of the device tool for one host, kept by the app for
/// each host record (14.2). Both are off by default.
public struct DeviceToolSwitches: Equatable, Sendable, Codable {
    /// "Let agents on <host> run commands on this Mac" (14.2 rule 1).
    public var enabled: Bool
    /// "Allow 'Always' for <host>" (14.2 rule 7). While it is off the card
    /// has no "Always" button and the allow list of the host is not used.
    public var allowAlways: Bool

    public init(enabled: Bool = false, allowAlways: Bool = false) {
        self.enabled = enabled
        self.allowAlways = allowAlways
    }
}

/// One card of a request (14.4 rule 7). What the panel shows.
public struct DeviceCard: Equatable, Sendable {
    /// `HostRecord.id` of the host that asked.
    public var hostRecord: String
    /// `HostRecord.shortName` and `colorHex`, for the head of the card.
    public var hostShortName: String
    public var hostColorHex: String
    /// The request as the host sent it. Its texts are shown, never run.
    public var request: PWDeviceRunRequest
    /// `DeviceRequests.escaped(request.command)`: what the card shows.
    public var shownCommand: String
    /// The UTF-8 length of `request.command`.
    public var byteCount: Int
    /// The lines of `request.command`: its count of `\n` plus one, and a
    /// `\n` at its very end starts no line.
    public var lineCount: Int
    /// When the card showed, by the clock of this Mac. The buttons arm
    /// `Limits.deviceCardArm` after it, and `NO_ANSWER` comes after the wait.
    public var shownAt: Date
    /// "Always for this exact command" is offered: "Always" is on for the
    /// host and its list is not full.
    public var offersAlways: Bool
    /// The list of the host is full: the card says "The list is full.".
    public var listFull: Bool

    public init(
        hostRecord: String, hostShortName: String, hostColorHex: String, request: PWDeviceRunRequest, shownCommand: String, byteCount: Int,
        lineCount: Int, shownAt: Date, offersAlways: Bool, listFull: Bool
    ) {
        self.hostRecord = hostRecord
        self.hostShortName = hostShortName
        self.hostColorHex = hostColorHex
        self.request = request
        self.shownCommand = shownCommand
        self.byteCount = byteCount
        self.lineCount = lineCount
        self.shownAt = shownAt
        self.offersAlways = offersAlways
        self.listFull = listFull
    }
}

/// What the app must do, in the order of the list.
public enum DeviceAction: Equatable, Sendable {
    /// Show this card (a panel above the other windows, and a notification).
    case show(DeviceCard)
    /// Take away the card of this request ID, with no answer.
    case remove(String)
    /// Run the command of this request on the app's own Local engine
    /// (`run_device_command` with its `command`, `cwd` and `timeout_s`),
    /// then call `DeviceRequests.ran` with the decision and the result.
    case run(PWDeviceRunRequest, PWDeviceDecision)
    /// Send `answer_device_run` to the host of the request.
    case answer(requestID: String, decision: PWDeviceDecision, result: PWDeviceRunResult?)
    /// Post a notification with this text.
    case notify(String)
}

/// The device requests of every host of the app. One for the app.
@MainActor
public final class DeviceRequests {
    /// The actions that come with no call: `NO_ANSWER` for a card whose
    /// wait passed (14.4 rule 9): `[.remove(id), .answer(id, .noAnswer, nil)]`.
    public var onTimeout: (@MainActor ([DeviceAction]) -> Void)?

    /// What the app knows of one host record.
    private struct Host {
        var shortName = ""
        /// The connection that brings the requests is up: a `reset` came
        /// and no `disconnected` after it.
        var up = false
        /// The clock of the host minus the clock of this Mac, in seconds.
        var offset: TimeInterval = 0
        /// The cards that show, in the order their requests came.
        var cards: [DeviceCard] = []
        /// The last answers, oldest first (14.4 rule 2).
        var answers: [Answer] = []
    }

    private struct Answer {
        var requestID: String
        var decision: PWDeviceDecision
        var result: PWDeviceRunResult?
    }

    private let wait: TimeInterval
    private let clock: @Sendable () -> Date
    private var list: DeviceAllowList
    private var switches: [String: DeviceToolSwitches] = [:]
    private var hosts: [String: Host] = [:]
    /// The requests that run now (a `.run` whose `ran` did not come), and
    /// the host record of each. A request ID that shows or runs belongs to
    /// one host only (rule 3 of `receive`), so the ID alone is a key.
    private var running: [String: String] = [:]
    /// The wait of each card that shows, by request ID.
    private var timers: [String: (deadline: ContinuousClock.Instant, task: Task<Void, Never>)] = [:]

    /// `wait`: how long a card waits for the owner, from the time it showed
    /// (`Limits.deviceApprovalWait`; a test a short one, 16.1). `clock`:
    /// the clock of this Mac (a test gives its own).
    public init(wait: TimeInterval, allowList: DeviceAllowList, clock: @escaping @Sendable () -> Date) {
        self.wait = wait
        self.list = allowList
        self.clock = clock
    }

    /// The allow list as it is now, for the device settings.
    public var allowList: DeviceAllowList {
        list
    }

    /// The switches of a host changed (or the app read them at its start).
    /// Turning `enabled` off removes every card of the host:
    /// `.remove` for each, with no answer. Turning `allowAlways` off or on
    /// changes `offersAlways` of the cards that show: `.show` again for each.
    public func setSwitches(_ switches: DeviceToolSwitches, hostRecord: String) -> [DeviceAction] {
        let old = self.switches[hostRecord] ?? DeviceToolSwitches()
        self.switches[hostRecord] = switches
        let cards = hosts[hostRecord]?.cards ?? []
        if !switches.enabled {
            return cards.map { removeCard($0.request.requestID, hostRecord: hostRecord) }
        }
        guard old.allowAlways != switches.allowAlways else { return [] }
        var actions: [DeviceAction] = []
        for index in cards.indices {
            var card = cards[index]
            (card.offersAlways, card.listFull) = always(hostRecord)
            hosts[hostRecord]?.cards[index] = card
            actions.append(.show(card))
        }
        return actions
    }

    /// Removes an entry of the allow list (the "Remove" of the device
    /// settings). Throws when the file is not written.
    public func removeAllowed(hostRecord: String, command: String, cwd: String) throws {
        try list.remove(hostRecord: hostRecord, command: command, cwd: cwd)
    }

    /// The `DeviceReset` of a subscribe to the `device` stream of a host,
    /// with `hostOffset`: the clock of the host minus the clock of this Mac,
    /// in seconds, measured from `Welcome.host_time_ms` at this connect. It
    /// replaces the cards of that host (14.4 rule 3): a card whose request
    /// is not in `pending` goes (`.remove`, no answer); each request of
    /// `pending` is then taken as `receive` takes one, in order (so one that
    /// runs now gets no card). The
    /// connection of the host counts as up from here.
    public func reset(hostRecord: HostRecord, pending: [PWDeviceRunRequest], hostOffset: TimeInterval) -> [DeviceAction] {
        var host = hosts[hostRecord.id] ?? Host()
        host.up = true
        host.offset = hostOffset
        hosts[hostRecord.id] = host
        let kept = Set(pending.map(\.requestID))
        var actions: [DeviceAction] = []
        for card in host.cards where !kept.contains(card.request.requestID) {
            actions.append(removeCard(card.request.requestID, hostRecord: hostRecord.id))
        }
        for request in pending {
            var event = PWDeviceEvent()
            event.request = request
            actions += receive(hostRecord: hostRecord, event: event)
        }
        return actions
    }

    /// One `device_event` of the `device` stream of a host.
    ///
    /// `cancelled`: `.remove(id)` when its card shows; else nothing.
    ///
    /// A request, in this order (14.4):
    /// 1. The host is off (`enabled` false): nothing, no card, no answer.
    /// 2. A request ID that this app answered already for this host (the
    ///    last `Limits.devicePendingMax × 4` of it, in memory): the same
    ///    answer again, at once (`.answer`), with no card and no run.
    /// 3. A request whose card shows already, or that runs now (a `.run`
    ///    whose `ran` did not come yet): nothing; its answer goes when the
    ///    run ends (14.4 rule 2). When that card or run is of another host:
    ///    `FAILED` with "The request ID is in use.", no card.
    /// 4. The rules of 14.5 (2 to 4): one that breaks one is answered
    ///    `FAILED` with its fixed text of section 18 ("The command is
    ///    empty.", "The command is longer than <n> bytes.", "The command
    ///    holds a NUL.", "The folder is longer than <n> bytes.", "The time
    ///    limit is not 1 to <n> seconds."), with no card. The folder itself
    ///    is checked by the Local engine.
    /// 5. `Limits.devicePendingMax` cards of the host show already:
    ///    `FAILED` with "Too many requests.", no card.
    /// 6. The allow list holds this host, command and `cwd` exactly, and
    ///    `allowAlways` is on: the check of `answer` before a run, then
    ///    `.run(request, .allowedByList)` and `.notify("<host short name>
    ///    ran <the first 80 characters of escaped(command)>")`.
    /// 7. Else `.show(card)`, and the wait of the card starts.
    ///
    /// Every answer goes into the memory of rule 2.
    public func receive(hostRecord: HostRecord, event: PWDeviceEvent) -> [DeviceAction] {
        let id = hostRecord.id
        switch event.event {
        case .cancelled(let requestID)?:
            guard hosts[id]?.cards.contains(where: { $0.request.requestID == requestID }) == true else { return [] }
            return [removeCard(requestID, hostRecord: id)]
        case .request(let request)?:
            let switches = self.switches[id] ?? DeviceToolSwitches()
            guard switches.enabled else { return [] }
            hosts[id, default: Host()].shortName = hostRecord.shortName
            let requestID = request.requestID
            if let old = hosts[id]?.answers.last(where: { $0.requestID == requestID }) {
                return [.answer(requestID: requestID, decision: old.decision, result: old.result)]
            }
            if running[requestID] == id || hosts[id]?.cards.contains(where: { $0.request.requestID == requestID }) == true {
                return []
            }
            // A live request ID belongs to one host only: the maps of this
            // type, the panels and the answers are keyed by it.
            if running[requestID] != nil || findCard(requestID) != nil {
                return [keep(requestID, hostRecord: id, decision: .failed, result: Self.failure("The request ID is in use."))]
            }
            if let broken = Self.broken(request) {
                return [keep(requestID, hostRecord: id, decision: .failed, result: Self.failure(broken))]
            }
            if (hosts[id]?.cards.count ?? 0) >= Limits.devicePendingMax {
                return [keep(requestID, hostRecord: id, decision: .failed, result: Self.failure("Too many requests."))]
            }
            if switches.allowAlways, list.contains(hostRecord: id, command: request.command, cwd: request.cwd) {
                guard canRun(request, hostRecord: id) else {
                    return [keep(requestID, hostRecord: id, decision: .failed, result: Self.failure(Self.expired))]
                }
                running[requestID] = id
                let shown = String(Self.escaped(request.command).prefix(80))
                return [.run(request, .allowedByList), .notify("\(hostRecord.shortName) ran \(shown)")]
            }
            return [.show(show(request, hostRecord: hostRecord))]
        case nil:
            return []
        }
    }

    /// A button of a card: `.runOnce`, `.always` or `.deny`. Any other
    /// decision, and a request with no card: `[]`.
    /// - `.deny`: `.remove(id)`, `.answer(id, .deny, nil)`.
    /// - `.runOnce` and `.always` (only when the card offers it): first the
    ///   check of 14.4 rule 10: the connection of the host is up (no
    ///   `disconnected` since its last `reset`), and, by the clock of the
    ///   host (`clock()` plus the `hostOffset` of the last reset), at least
    ///   `timeout_s + Limits.deviceReplyMargin` is left before
    ///   `expires_ms`. Else `.remove(id)` and `.answer(id, .failed,
    ///   result with error "The request expired.")`, and nothing runs.
    ///   Then, for `.always`, the entry is added to the allow list (a list
    ///   that is not written: the run goes on, with `.notify` of the error).
    ///   Then `.remove(id)`, `.run(request, decision)`.
    public func answer(requestID: String, decision: PWDeviceDecision) -> [DeviceAction] {
        guard let (id, card) = findCard(requestID) else { return [] }
        if let timer = timers[requestID], ContinuousClock.now >= timer.deadline {
            return noAnswer(requestID, hostRecord: id)
        }
        let request = card.request
        switch decision {
        case .deny:
            return [removeCard(requestID, hostRecord: id), keep(requestID, hostRecord: id, decision: .deny, result: nil)]
        case .runOnce, .always:
            if decision == .always, !card.offersAlways { return [] }
            guard canRun(request, hostRecord: id) else {
                return [removeCard(requestID, hostRecord: id), keep(requestID, hostRecord: id, decision: .failed, result: Self.failure(Self.expired))]
            }
            var actions: [DeviceAction] = []
            if decision == .always {
                do {
                    try list.add(hostRecord: id, command: request.command, cwd: request.cwd, now: clock())
                } catch {
                    actions.append(.notify("The command was not added to the allow list: \(error.localizedDescription)"))
                }
            }
            running[requestID] = id
            return actions + [removeCard(requestID, hostRecord: id), .run(request, decision)]
        default:
            return []
        }
    }

    /// The Local engine ran (or failed to run) a request of a `.run`
    /// action. `result` nil: it could not run it, and the answer is
    /// `FAILED` with "The Local engine could not run it.". Gives
    /// `[.answer(id, decision, result)]`, and keeps that answer (rule 2 of
    /// `receive`).
    public func ran(requestID: String, decision: PWDeviceDecision, result: PWDeviceRunResult?) -> [DeviceAction] {
        let id = running.removeValue(forKey: requestID)
        guard let result else {
            return [keep(requestID, hostRecord: id, decision: .failed, result: Self.failure("The Local engine could not run it."))]
        }
        return [keep(requestID, hostRecord: id, decision: decision, result: result)]
    }

    /// The connection of a host ended. Its cards stay; until the next
    /// `reset` of that host no command runs (14.4 rule 10).
    public func disconnected(hostRecord: String) {
        hosts[hostRecord]?.up = false
    }

    /// The cards of a host that show now, in the order their requests came
    /// (14.4 rule 12).
    public func cards(hostRecord: String) -> [DeviceCard] {
        hosts[hostRecord]?.cards ?? []
    }

    /// The command as the card shows it (14.4 rule 7): every character of
    /// the Unicode classes Cc, Cf, Zl and Zp is written as `\u{XXXX}` (at
    /// least four upper-case hex digits), except a line end, which is `\n`
    /// followed by a real line end, and a tab, which is `\t`. A backslash
    /// stays as it is. Every other character is kept.
    public static func escaped(_ command: String) -> String {
        var out = ""
        out.unicodeScalars.reserveCapacity(command.unicodeScalars.count)
        for scalar in command.unicodeScalars {
            switch scalar {
            case "\n": out += "\\n\n"
            case "\t": out += "\\t"
            default:
                switch scalar.properties.generalCategory {
                case .control, .format, .lineSeparator, .paragraphSeparator:
                    let hex = String(scalar.value, radix: 16, uppercase: true)
                    out += "\\u{" + String(repeating: "0", count: max(0, 4 - hex.count)) + hex + "}"
                default:
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return out
    }

    // MARK: - Private

    private static let expired = "The request expired."

    private static func failure(_ error: String) -> PWDeviceRunResult {
        var result = PWDeviceRunResult()
        result.error = error
        return result
    }

    /// The first rule of 14.5 (2 to 4) that the request breaks, as its text.
    private static func broken(_ request: PWDeviceRunRequest) -> String? {
        let maxTimeout = Int(Limits.deviceRunMaxTimeout)
        if request.command.isEmpty { return "The command is empty." }
        if request.command.utf8.count > Limits.deviceCommandMaxBytes {
            return "The command is longer than \(Limits.deviceCommandMaxBytes) bytes."
        }
        if request.command.utf8.contains(0) { return "The command holds a NUL." }
        if request.cwd.utf8.count > Limits.deviceCwdMaxBytes { return "The folder is longer than \(Limits.deviceCwdMaxBytes) bytes." }
        if request.timeoutS < 1 || Int(request.timeoutS) > maxTimeout { return "The time limit is not 1 to \(maxTimeout) seconds." }
        return nil
    }

    /// `offersAlways` and `listFull` of a card of this host now.
    private func always(_ hostRecord: String) -> (offers: Bool, full: Bool) {
        guard switches[hostRecord]?.allowAlways == true else { return (false, false) }
        let full = list.isFull(hostRecord: hostRecord)
        return (!full, full)
    }

    /// The check of 14.4 rule 10.
    private func canRun(_ request: PWDeviceRunRequest, hostRecord: String) -> Bool {
        guard let host = hosts[hostRecord], host.up else { return false }
        let hostNow = clock().timeIntervalSince1970 + host.offset
        let left = Double(request.expiresMs) / 1000 - hostNow
        return left >= Double(request.timeoutS) + Limits.deviceReplyMargin
    }

    private func findCard(_ requestID: String) -> (String, DeviceCard)? {
        for (id, host) in hosts {
            if let card = host.cards.first(where: { $0.request.requestID == requestID }) { return (id, card) }
        }
        return nil
    }

    /// Makes the card of a request, keeps it, and starts its wait.
    private func show(_ request: PWDeviceRunRequest, hostRecord: HostRecord) -> DeviceCard {
        let (offers, full) = always(hostRecord.id)
        let newLines = request.command.utf8.reduce(0) { $0 + ($1 == UInt8(ascii: "\n") ? 1 : 0) }
        let card = DeviceCard(
            hostRecord: hostRecord.id, hostShortName: hostRecord.shortName, hostColorHex: hostRecord.colorHex, request: request,
            shownCommand: Self.escaped(request.command), byteCount: request.command.utf8.count,
            lineCount: newLines + 1 - (request.command.hasSuffix("\n") ? 1 : 0), shownAt: clock(), offersAlways: offers, listFull: full)
        hosts[hostRecord.id, default: Host()].cards.append(card)
        let (requestID, id) = (request.requestID, hostRecord.id)
        // Capture the deadline while showing the card, even if the main actor is busy.
        let deadline = ContinuousClock.now + .seconds(wait)
        let task = Task(priority: .userInitiated) { [weak self] in
            do {
                if ContinuousClock.now < deadline { try await Task.sleep(until: deadline, clock: .continuous) }
            } catch is CancellationError {
                return
            } catch {
                NSLog("Pitwall: waiting for a device approval failed: \(error)")
            }
            guard !Task.isCancelled, let self else { return }
            let actions = self.noAnswer(requestID, hostRecord: id)
            self.onTimeout?(actions)
        }
        timers[requestID] = (deadline, task)
        return card
    }

    private func noAnswer(_ requestID: String, hostRecord: String) -> [DeviceAction] {
        [removeCard(requestID, hostRecord: hostRecord), keep(requestID, hostRecord: hostRecord, decision: .noAnswer, result: nil)]
    }

    /// Takes the card away and stops its wait.
    private func removeCard(_ requestID: String, hostRecord: String) -> DeviceAction {
        hosts[hostRecord]?.cards.removeAll { $0.request.requestID == requestID }
        timers.removeValue(forKey: requestID)?.task.cancel()
        return .remove(requestID)
    }

    /// Keeps an answer for rule 2 of `receive`, and gives its action.
    private func keep(_ requestID: String, hostRecord: String?, decision: PWDeviceDecision, result: PWDeviceRunResult?) -> DeviceAction {
        if let hostRecord {
            var answers = hosts[hostRecord, default: Host()].answers
            answers.removeAll { $0.requestID == requestID }
            answers.append(Answer(requestID: requestID, decision: decision, result: result))
            // The cache of 14.4 rule 2 is derived, not a limit of its own (16).
            if answers.count > Limits.devicePendingMax * 4 { answers.removeFirst(answers.count - Limits.devicePendingMax * 4) }
            hosts[hostRecord, default: Host()].answers = answers
        }
        return .answer(requestID: requestID, decision: decision, result: result)
    }
}
