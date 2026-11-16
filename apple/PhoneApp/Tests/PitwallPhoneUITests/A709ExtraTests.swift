import Foundation
import Testing

@testable import PitwallKit
@testable import PitwallPhoneUI

// Card A709: what the acceptance tests do not reach. Each branch that
// refuses, and each limit at its limit and one past it.

@MainActor private func extraFlow(_ calls: A709Calls) -> PairingFlow {
    PairingFlow(phoneName: "Marc's iPhone", actions: calls.actions)
}

private func extraProgress(_ state: PairingState, port: Int = Limits.portStable) -> PairingProgress {
    PairingProgress(
        state: state, name: "home-mac", host: "100.64.0.1", port: port, endsAt: Date().addingTimeInterval(600),
        phoneName: "Marc's iPhone", pairAgainRecordID: nil, recordName: nil)
}

/// `split` as one text, "<host> <port>", or nil.
private func split(_ typed: String) -> String? {
    PairingAddress.split(typed).map { "\($0.host) \($0.port)" }
}

@Test func a709_splitAtItsLimits() {
    #expect(split("home-mac") == "home-mac \(Limits.portStable)")
    #expect(split("  home-mac:1 ") == "home-mac \(1)")
    #expect(split("home-mac:65535") == "home-mac \(65_535)")
    #expect(split("home-mac:65536") == nil)
    #expect(split("home-mac:0") == nil)
    #expect(split("home-mac:") == nil)
    #expect(split("home-mac:+80") == nil)
    #expect(split("home-mac:007433") == nil, "more than five digits")
    #expect(split("") == nil)
    #expect(split(":7433") == nil)
    #expect(split("fd7a:115c:a1e0::1") == "fd7a:115c:a1e0::1 \(Limits.portStable)")
    #expect(split("[fd7a:115c:a1e0::1]:7500") == "fd7a:115c:a1e0::1 \(7500)")
    #expect(split("[fd7a:115c:a1e0::1]") == "fd7a:115c:a1e0::1 \(Limits.portStable)")
    #expect(split("[fd7a:115c:a1e0::1]x") == nil)
    #expect(split("[]:7433") == nil)
}

@Test func a709_dialableLiterals() {
    #expect(PairingAddress.dialable("100.64.0.1", allowLoopback: false) == "100.64.0.1")
    #expect(PairingAddress.dialable("100.63.255.255", allowLoopback: false) == nil, "just under the tailnet")
    #expect(PairingAddress.dialable("100.128.0.1", allowLoopback: false) == nil, "just over the tailnet")
    #expect(PairingAddress.dialable("8.8.8.8", allowLoopback: true) == nil)
    #expect(PairingAddress.dialable("127.0.0.1", allowLoopback: false) == nil, "loopback only in the Simulator")
    #expect(PairingAddress.dialable("127.0.0.1", allowLoopback: true) == "127.0.0.1")
    #expect(PairingAddress.dialable("FD7A:115C:A1E0:0:0:0:0:1", allowLoopback: false) == "fd7a:115c:a1e0::1", "RFC 5952")
    #expect(PairingAddress.dialable("home-mac", allowLoopback: true) == nil, "a name is resolved, not dialed")
    #expect(PairingAddress.text(host: "100.64.0.1", port: Limits.portStable) == "100.64.0.1")
    #expect(PairingAddress.text(host: "fd7a:115c:a1e0::1", port: 7500) == "[fd7a:115c:a1e0::1]:7500")
}

@Test func a709_resolveTheLoopbackName() async {
    // `localhost` answers from the hosts file of the system: no network.
    let loopback = await PairingAddress.resolve("localhost", allowLoopback: true)
    #expect(loopback == "127.0.0.1" || loopback == "::1")
    #expect(await PairingAddress.resolve("localhost", allowLoopback: false) == nil)
    #expect(await PairingAddress.resolve("100.64.0.7", allowLoopback: false) == "100.64.0.7")
}

@Test func a709_textsFillOnce() {
    #expect(PairingTexts.fill("<name> at <address>", ["name": "<address>", "address": "x"]) == "<address> at x")
    #expect(PairingTexts.fill("<name> and <other>", ["name": "a"]) == "a and <other>")
    #expect(PairingTexts.fill("open < without end", [:]) == "open < without end")
    #expect(PairingTexts.nameProblem(.forbidden("\u{AD}")) == "The name can't hold U+00AD.")
    #expect(PairingTexts.nameProblem(.forbidden("\u{E0001}")) == "The name can't hold U+E0001.")
    #expect(PairingTexts.minutes(-3) == "Less than a minute left.")
    #expect(PairingTexts.minutes(2) == "2 minutes left.")
    #expect(PairingTexts.groups("") == "")
}

@MainActor @Test func a709_nameAtItsLimit() {
    let flow = extraFlow(A709Calls())
    flow.address = "100.64.0.1"
    flow.code = "K7QDM2XR9FTP"
    flow.phoneName = String(repeating: "a", count: Limits.deviceNameMax)
    #expect(flow.nameHint == nil)
    #expect(flow.pairEnabled)
    flow.address = "   "
    #expect(flow.pairEnabled == false, "an empty address")
    #expect(flow.codeHint == nil)
    flow.code = ""
    #expect(flow.codeHint == nil, "nothing under an empty code field")
}

@MainActor @Test func a709_timeLeftAtTheMinute() {
    let flow = extraFlow(A709Calls())
    let now = Date()
    #expect(flow.timeLeft(now: now) == nil, "no progress")
    var progress = extraProgress(.waiting)
    progress.endsAt = now.addingTimeInterval(120)
    flow.follow(progress)
    #expect(flow.timeLeft(now: now) == "2 minutes left.")
    #expect(flow.timeLeft(now: now.addingTimeInterval(1)) == "1 minute left.")
    #expect(flow.timeLeft(now: now.addingTimeInterval(60)) == "1 minute left.")
    #expect(flow.timeLeft(now: now.addingTimeInterval(61)) == "Less than a minute left.")
}

@MainActor @Test func a709_rowsOfTheFirstScreen() throws {
    let none = A709Calls()
    none.camera = .none
    let flow = extraFlow(none)
    flow.scanTapped()
    #expect(flow.stage == .row(16))
    flow.address = "100.64.0.1"
    flow.code = "K7QDM2XR9FTP"
    #expect(flow.pairEnabled, "the typed fields show under the row")
    flow.rowButtonTapped()
    #expect(flow.stage == .fields, "Type the code")
    #expect(none.settings == 0)
    flow.openLink(try #require(URL(string: "pitwall://pair?v=1")))
    flow.cancelTapped()
    #expect(flow.stage == .fields, "Cancel of row 18: the first screen")
    #expect(flow.isOpen)
}

@MainActor @Test func a709_cancelOfEachState() {
    let calls = A709Calls()
    let flow = extraFlow(calls)
    flow.cancelTapped()
    #expect(flow.stage == .fields && calls.cancels == 0, "no record: Cancel of the first screen does nothing")
    flow.follow(extraProgress(.canceling))
    flow.cancelTapped()
    #expect(calls.cancels == 0, "canceling runs already")
    flow.follow(extraProgress(.row(.denied)))
    flow.cancelTapped()
    #expect(calls.cancels == 0, "a row that forgets has no request")
    flow.follow(extraProgress(.otherHost("New Mac")))
    flow.cancelTapped()
    #expect(calls.confirms == [false], "Cancel of the question answers no")
    for state in [PairingState.redialing, .finishing, .row(.noTailnet), .row(.forbidden), .row(.secureStorage)] {
        flow.follow(extraProgress(state))
        flow.cancelTapped()
    }
    #expect(calls.cancels == 5)
}

@MainActor @Test func a709_rowButtonsThatForget() {
    for row in [PairingRow.notTheMac, .expired, .stopped, .codeGone] {
        let calls = A709Calls()
        let flow = extraFlow(calls)
        flow.code = "K7QDM2XR9FTP"
        flow.follow(extraProgress(.row(row), port: 7500))
        flow.rowButtonTapped()
        #expect(flow.stage == .fields, "row \(row.rawValue)")
        #expect(flow.address == "100.64.0.1:7500" && flow.code.isEmpty, "row \(row.rawValue): Start over")
        #expect(calls.dones == 1 && calls.tries == 0)
    }
    let calls = A709Calls()
    let flow = extraFlow(calls)
    flow.address = "home-mac"
    flow.code = "K7QDM2XR9FTP"
    flow.follow(extraProgress(.row(.appTooOld)))
    flow.rowButtonTapped()
    #expect(flow.stage == .fields && flow.address == "home-mac" && flow.code == "K7QDM2XR9FTP", "row 5: the fields as they were")
    #expect(calls.dones == 1)
    flow.rowButtonTapped()
    #expect(calls.dones == 1, "no row shows: nothing")
}

@MainActor @Test func a709_pairedOnceForEachRequest() throws {
    let url = try #require(URL(string: "ws://100.64.0.1:7433/v1/socket"))
    let record = HostRecord(id: "rec-1", name: "Home Mac", shortName: "Home", colorHex: "#4ade80", endpoint: .webSocket(url: url), deviceID: "d")
    let calls = A709Calls()
    let flow = extraFlow(calls)
    flow.follow(extraProgress(.paired(record)))
    flow.follow(extraProgress(.paired(record)))
    #expect(calls.paired.count == 1)
    // "Pair again" of the same record is a new request: added again.
    flow.pairAgain(record)
    flow.follow(extraProgress(.waiting))
    flow.follow(extraProgress(.paired(record)))
    #expect(calls.paired.count == 2)
    flow.follow(nil)
    #expect(flow.isOpen == false, "nil changes nothing")
}

@MainActor @Test func a709_canceledOnceAndSecretsCleared() async {
    let calls = A709Calls()
    let flow = extraFlow(calls)
    flow.follow(extraProgress(.canceled))
    flow.follow(extraProgress(.canceled))
    #expect(calls.dones == 1, "the same end again calls done once")

    struct Locked: Error {}
    let locked = A709Calls()
    locked.pairError = Locked()
    let failing = extraFlow(locked)
    failing.address = "100.64.0.1"
    failing.code = "K7QDM2XR9FTP"
    await failing.pairTapped()
    #expect(failing.stage == .pairFailed)
    failing.close()
    locked.pairError = nil
    failing.rowButtonTapped()
    #expect(locked.asks.isEmpty, "close forgot the kept ask and its code")
}

@MainActor @Test func a709_linksWhileARequestRuns() throws {
    let link = try #require(URL(string: a709_link))
    let calls = A709Calls()
    let flow = extraFlow(calls)
    flow.follow(extraProgress(.dialing))
    flow.openLink(link)
    #expect(flow.stage == .session(.dialing), "a request runs: the link is ignored")
    flow.follow(extraProgress(.row(.unreachable)))
    flow.openLink(link)
    #expect(flow.stage == .session(.row(.unreachable)), "a row that keeps holds a request")
    #expect(calls.dones == 0)
    flow.follow(extraProgress(.row(.denied)))
    flow.openLink(link)
    if case .confirmLink = flow.stage {} else { Issue.record("a row that forgets has no request: the link shows") }
    #expect(calls.dones == 1, "the ended session ends in PhoneModel first")
    #expect(flow.progress == nil)
    flow.cancelTapped()
    flow.hasRecords = true
    flow.cancelTapped()
    #expect(flow.isOpen == false, "the screens can close after that link")

    // A QR code that is not a pairing link.
    let scanner = extraFlow(A709Calls())
    scanner.scanTapped()
    scanner.scanned(try #require(URL(string: "https://example.com/page")))
    #expect(scanner.stage == .row(18))
}

@MainActor @Test func a709_cameraRefusedInThePrompt() {
    let calls = A709Calls()
    let flow = extraFlow(calls)
    flow.cameraRefused()
    #expect(flow.stage == .fields, "only the scanner asks")
    flow.scanTapped()
    #expect(flow.stage == .scanning)
    flow.cameraRefused()
    #expect(flow.stage == .row(14), "a no in the system prompt: row 14")
    flow.rowButtonTapped()
    #expect(calls.settings == 1)
}

@MainActor @Test func a709_addressThatCannotBeRead() async {
    let calls = A709Calls()
    let flow = extraFlow(calls)
    flow.code = "K7QDM2XR9FTP"
    #expect(flow.addressHint == nil, "nothing under an empty field")
    for typed in ["home-mac:70000", "home-mac:0", "home-mac:", "[fd7a:115c:a1e0::1", "[fd7a:115c:a1e0::1]x"] {
        flow.address = typed
        #expect(flow.addressHint == "Type the address exactly as your Mac shows it.", "\(typed)")
        #expect(flow.pairEnabled == false, "\(typed)")
    }
    await flow.pairTapped()
    #expect(calls.asks.isEmpty && flow.stage == .fields)
    for typed in ["home-mac:65535", "fd7a:115c:a1e0::1", "[fd7a:115c:a1e0::1]:7500"] {
        flow.address = typed
        #expect(flow.addressHint == nil, "\(typed)")
        #expect(flow.pairEnabled, "\(typed)")
    }
    flow.address = "fd7a:115c:a1e0::1"
    await flow.pairTapped()
    #expect(calls.asks.map(\.host) == ["fd7a:115c:a1e0::1"], "more than one colon: an IPv6 address with no port")
    #expect(calls.asks.map(\.port) == [Limits.portStable])
}

@MainActor @Test func a709_unresolvedAndLiterals() async {
    let calls = A709Calls()
    let flow = extraFlow(calls)
    flow.address = "8.8.8.8"
    flow.code = "K7QDM2XR9FTP"
    await flow.pairTapped()
    #expect(flow.stage == .unresolved, "a literal outside the tailnet: row 1, no request")
    #expect(flow.shownName == "8.8.8.8")
    flow.cancelTapped()
    flow.address = "nowhere"
    await flow.pairTapped()
    #expect(flow.stage == .unresolved)
    flow.address = "home-mac"
    await flow.rowButtonAction()
    #expect(calls.asks.map(\.host) == ["100.64.0.1"], "Try again resolves again")
    #expect(flow.stage == .session(.dialing))
    #expect(flow.shownName == "home-mac", "the name of the ask until a progress comes")
}

/// A resolver that the test answers by hand, and that says when it is asked.
@MainActor private final class A709HandResolver {
    let (asked, ask) = AsyncStream.makeStream(of: String.self)
    let (answers, answer) = AsyncStream.makeStream(of: String?.self)

    func actions(_ calls: A709Calls) -> PairingActions {
        let base = calls.actions
        let (ask, answers) = (ask, answers)
        return PairingActions(
            pair: base.pair, cancel: base.cancel, tryAgain: base.tryAgain, confirmOtherHost: base.confirmOtherHost,
            paired: base.paired, done: base.done, openSettings: base.openSettings, camera: base.camera,
            resolve: { name in
                ask.yield(name)
                for await answer in answers { return answer }
                return nil
            })
    }

    func waitForAsk() async {
        for await _ in asked { return }
    }
}

@MainActor @Test func a709_leavingDropsTheResolver() async {
    for leaveBy in ["close", "scan"] {
        let hand = A709HandResolver()
        let calls = A709Calls()
        let flow = PairingFlow(phoneName: "Marc's iPhone", actions: hand.actions(calls))
        flow.hasRecords = true
        flow.address = "home-mac"
        flow.code = "K7QDM2XR9FTP"
        let pairing = Task { await flow.pairTapped() }
        await hand.waitForAsk()
        #expect(flow.isResolving)
        #expect(flow.pairEnabled == false, "one Pair, one request")
        if leaveBy == "close" { flow.cancelTapped() } else { flow.scanTapped() }
        hand.answer.yield("100.64.0.1")
        await pairing.value
        #expect(calls.asks.isEmpty, "\(leaveBy): the owner left, no request")
        #expect(flow.isResolving == false)
        #expect(flow.stage == (leaveBy == "close" ? .fields : .scanning))
    }
}

@MainActor @Test func a709_nameTakenBeforeTheWait() async {
    let hand = A709HandResolver()
    let calls = A709Calls()
    let flow = PairingFlow(phoneName: "Marc's iPhone", actions: hand.actions(calls))
    flow.address = "home-mac"
    flow.code = "K7QDM2XR9FTP"
    let pairing = Task { await flow.pairTapped() }
    await hand.waitForAsk()
    flow.phoneName = ""
    flow.code = ""
    hand.answer.yield("100.64.0.1")
    await pairing.value
    #expect(calls.asks.map(\.phoneName) == ["Marc's iPhone"], "the name of the tap, not the edit")
    #expect(calls.asks.map(\.code) == ["K7QDM2XR9FTP"])
}

@MainActor @Test func a709_tryAgainTakesNoSecondTap() async {
    let hand = A709HandResolver()
    let calls = A709Calls()
    let flow = PairingFlow(phoneName: "Marc's iPhone", actions: hand.actions(calls))
    flow.address = "home-mac"
    flow.code = "K7QDM2XR9FTP"
    let first = Task { await flow.pairTapped() }
    await hand.waitForAsk()
    hand.answer.yield(nil)
    await first.value
    #expect(flow.stage == .unresolved)
    let again = Task { await flow.rowButtonAction() }
    await hand.waitForAsk()
    #expect(flow.isResolving, "Try again shows that it works")
    await flow.rowButtonAction()
    flow.rowButtonTapped()
    hand.answer.yield("100.64.0.1")
    await again.value
    #expect(calls.asks.count == 1, "the taps during the wait did nothing")
}

@MainActor @Test func a709_codeLeavesTheField() {
    for (state, kept) in [
        (PairingState.dialing, true), (.row(.hostTooOld), true), (.row(.appTooOld), true), (.row(.unreachable), true),
        (.waiting, false), (.redialing, false), (.finishing, false), (.otherHost("New Mac"), false),
        (.row(.codeRefused), false), (.row(.notTheMac), false), (.row(.denied), false), (.row(.expired), false),
        (.row(.stopped), false), (.row(.codeGone), false),
    ] {
        let flow = extraFlow(A709Calls())
        flow.code = "K7QDM2XR9FTP"
        flow.follow(extraProgress(state))
        #expect(flow.code.isEmpty != kept, "\(state)")
    }
}

@MainActor @Test func a709_cancelingHasItsText() {
    #expect(PairingTexts.canceling == "Canceling…")
    #expect(PairingTexts.addressHint == "Type the address exactly as your Mac shows it.")
    let words = try? Regex("(?i)\\b(key|keys|proof|host)\\b")
    for text in [PairingTexts.canceling, PairingTexts.addressHint] {
        #expect(words.flatMap { text.firstMatch(of: $0) } == nil)
    }
    let calls = A709Calls()
    let flow = extraFlow(calls)
    flow.follow(extraProgress(.canceling))
    flow.cancelTapped()
    flow.rowButtonTapped()
    #expect(calls.cancels == 0 && calls.dones == 0 && calls.tries == 0, "canceling ends by itself")
}
