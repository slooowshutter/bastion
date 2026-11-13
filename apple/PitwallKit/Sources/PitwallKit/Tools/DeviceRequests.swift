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

    /// `wait`: how long a card waits for the owner, from the time it showed
    /// (`Limits.deviceApprovalWait`; a test a short one, 16.1). `clock`:
    /// the clock of this Mac (a test gives its own).
    public init(wait: TimeInterval, allowList: DeviceAllowList, clock: @escaping @Sendable () -> Date) {
        notBuilt("A406")
    }

    /// The allow list as it is now, for the device settings.
    public var allowList: DeviceAllowList {
        notBuilt("A406")
    }

    /// The switches of a host changed (or the app read them at its start).
    /// Turning `enabled` off removes every card of the host:
    /// `.remove` for each, with no answer. Turning `allowAlways` off or on
    /// changes `offersAlways` of the cards that show: `.show` again for each.
    public func setSwitches(_ switches: DeviceToolSwitches, hostRecord: String) -> [DeviceAction] {
        notBuilt("A406")
    }

    /// Removes an entry of the allow list (the "Remove" of the device
    /// settings). Throws when the file is not written.
    public func removeAllowed(hostRecord: String, command: String, cwd: String) throws {
        notBuilt("A406")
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
        notBuilt("A406")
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
    ///    run ends (14.4 rule 2).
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
        notBuilt("A406")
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
        notBuilt("A406")
    }

    /// The Local engine ran (or failed to run) a request of a `.run`
    /// action. `result` nil: it could not run it, and the answer is
    /// `FAILED` with "The Local engine could not run it.". Gives
    /// `[.answer(id, decision, result)]`, and keeps that answer (rule 2 of
    /// `receive`).
    public func ran(requestID: String, decision: PWDeviceDecision, result: PWDeviceRunResult?) -> [DeviceAction] {
        notBuilt("A406")
    }

    /// The connection of a host ended. Its cards stay; until the next
    /// `reset` of that host no command runs (14.4 rule 10).
    public func disconnected(hostRecord: String) {
        notBuilt("A406")
    }

    /// The cards of a host that show now, in the order their requests came
    /// (14.4 rule 12).
    public func cards(hostRecord: String) -> [DeviceCard] {
        notBuilt("A406")
    }

    /// The command as the card shows it (14.4 rule 7): every character of
    /// the Unicode classes Cc, Cf, Zl and Zp is written as `\u{XXXX}` (at
    /// least four upper-case hex digits), except a line end, which is `\n`
    /// followed by a real line end, and a tab, which is `\t`. A backslash
    /// stays as it is. Every other character is kept.
    public static func escaped(_ command: String) -> String {
        notBuilt("A406")
    }
}
