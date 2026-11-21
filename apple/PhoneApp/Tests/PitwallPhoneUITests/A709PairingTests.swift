import Foundation
import SwiftUI
import Testing

@testable import PitwallKit
@testable import PitwallPhoneUI

#if os(macOS)
import AppKit
#endif

// Acceptance tests of card A709: the pairing screens (CONTRACTS-7.md 5.2, 5.3)
// through `PairingFlow` and `PairingTexts`, with recorded actions and plain
// `PairingProgress` values in place of `PhoneModel`: they run no body of
// another phone card. Each test first calls a text function or the flow, so
// before the card it stops at `notBuilt("A709")`.

/// What the pairing screens asked, in order.
@MainActor
final class A709Calls {
    var camera = CameraAccess.allowed
    /// When set, `pair` throws it, as a locked Keychain does.
    var pairError: (any Error)?
    private(set) var asks: [PairingAsk] = []
    private(set) var cancels = 0
    private(set) var tries = 0
    private(set) var confirms: [Bool] = []
    private(set) var paired: [HostRecord] = []
    private(set) var dones = 0
    private(set) var settings = 0

    func ask(_ ask: PairingAsk) throws {
        if let pairError { throw pairError }
        asks.append(ask)
    }
    func cancel() { cancels += 1 }
    func tryAgain() { tries += 1 }
    func confirm(_ yes: Bool) { confirms.append(yes) }
    func add(_ record: HostRecord) { paired.append(record) }
    func done() { dones += 1 }
    func openSettings() { settings += 1 }

    var actions: PairingActions {
        PairingActions(
            pair: { try self.ask($0) }, cancel: { self.cancel() }, tryAgain: { self.tryAgain() }, confirmOtherHost: { self.confirm($0) },
            paired: { self.add($0) }, done: { self.done() }, openSettings: { self.openSettings() }, camera: { self.camera },
            resolve: { name in name == "home-mac" ? "100.64.0.1" : nil })
    }
}

let a709_link = "pitwall://pair?v=1&host=100.64.0.1&port=7433&name=home-mac&code=K7QDM2XR9FTP"
private let a709_pairLink = PairLink(host: "100.64.0.1", port: 7433, name: "home-mac", code: "K7QDM2XR9FTP")

@MainActor private func a709_flow(_ calls: A709Calls) -> PairingFlow {
    PairingFlow(phoneName: "Marc's iPhone", actions: calls.actions)
}

/// The progress of a request to 100.64.0.1:<port>, as `PhoneRoot` builds it.
private func a709_progress(
    _ state: PairingState, port: Int = 7433, endsAt: Date = Date().addingTimeInterval(600), again: HostRecord? = nil
) -> PairingProgress {
    PairingProgress(
        state: state, name: "home-mac", host: "100.64.0.1", port: port, endsAt: endsAt, phoneName: "Marc's iPhone",
        pairAgainRecordID: again?.id, recordName: again?.name)
}

private func a709_record(port: Int = 7433) throws -> HostRecord {
    let url = try #require(URL(string: "ws://100.64.0.1:\(port)/v1/socket"))
    var record = HostRecord(
        id: "rec-1", name: "Home Mac", shortName: "Home", colorHex: "#4ade80", endpoint: .webSocket(url: url), deviceID: PitwallID.make())
    record.firstHostID = "3f2b8c1e-5d4a-4e6f-9b7c-2a1d0e9f8c7b"
    return record
}

@Test func a709_textsOfEveryRow() {
    let expected: [PairingRow: (String, [String])] = [
        .unreachable: ("Can't reach home-mac. Check that home-mac is awake, and that Tailscale is on, on this phone and on home-mac.", ["Try again", "Cancel"]),
        .noTailnet: ("Bastion reaches your Mac through Tailscale. Install or open the Tailscale app, turn it on, then try again.", ["Try again", "Cancel"]),
        .forbidden: ("home-mac did not let this phone in. Sign in to Tailscale on this phone with the same account as home-mac, then try again.", ["Try again", "Cancel"]),
        .hostTooOld: ("home-mac runs an older Bastion that cannot add a phone. Check the address, or update Bastion on home-mac.", ["Try again"]),
        .appTooOld: ("Update Bastion on this phone.", ["Try again"]),
        .codeRefused: ("home-mac did not take this code. A code works once, and only for a few minutes: choose Add a phone on your Mac again and use the new code.", ["Enter the code again"]),
        .notTheMac: ("The machine at 100.64.0.1 is not the Mac that shows this code. Bastion did not pair.", ["Start over"]),
        .denied: ("The request was denied on your Mac.", ["Start over"]),
        .expired: ("This request ran out before it was allowed on your Mac.", ["Start over"]),
        .stopped: ("Pairing was stopped on your Mac.", ["Start over"]),
        .codeGone: ("This code no longer works. Choose Add a phone on your Mac again.", ["Start over"]),
        .lastRoundUnanswered: ("Can't reach home-mac to finish pairing. Check that home-mac is awake and that Tailscale is on.", ["Try again", "Cancel"]),
        .secureStorage: ("Bastion could not use the secure storage of this phone. Unlock the phone, then try again. If this keeps happening, restart the phone.", ["Try again", "Cancel"]),
    ]
    for row in PairingRow.allCases {
        #expect(PairingTexts.text(row, name: "home-mac", address: "100.64.0.1") == expected[row]?.0, "row \(row.rawValue)")
        #expect(PairingTexts.buttons(row) == expected[row]?.1, "row \(row.rawValue)")
    }
    let host: [HostRow: (String, [String])] = [
        .noTailnet: ("Bastion reaches your Mac through Tailscale. Install or open the Tailscale app, turn it on, then try again.", ["Try again"]),
        .forbidden: ("Home Mac did not let this phone in. Sign in to Tailscale on this phone with the same account as Home Mac, then try again.", ["Try again"]),
        .updateThisApp: ("Update Bastion on this phone.", ["Try again"]),
        .secureStorage: ("Bastion could not use the secure storage of this phone. Unlock the phone, then try again. If this keeps happening, restart the phone.", ["Try again"]),
        .refusedUnknownCode: ("Home Mac refused this phone for a reason that this Bastion does not know. Update Bastion on this phone.", ["Try again"]),
        .unreachable: ("Can't reach Home Mac. Check that Home Mac is awake and on Tailscale.", ["Try again"]),
        .unverified: ("Bastion can't verify Home Mac, so it did not connect. If you set up Home Mac again, pair again. If you did not, do not pair again: something else answers at this address.", ["Try again", "Pair again"]),
        .unknownDevice: ("Home Mac does not know this phone any more.", ["Pair again"]),
        .revoked: ("Home Mac removed this phone.", ["Pair again"]),
        .keyMissing: ("This phone lost what it needs to connect to Home Mac.", ["Pair again"]),
        .updateHost: ("Update Bastion on Home Mac.", ["Try again"]),
    ]
    for row in HostRow.allCases {
        #expect(PairingTexts.hostText(row, name: "Home Mac") == host[row]?.0, "row \(row.rawValue)")
        #expect(PairingTexts.hostButtons(row) == host[row]?.1, "row \(row.rawValue)")
    }
    #expect(PairingTexts.notificationsOff == "Notifications are off for Bastion. You will not hear when a chat needs you.")
    #expect(PairingTexts.rows[14] == PairingTexts.Row(
        text: "Bastion cannot use the camera. Turn on Camera for Bastion in Settings, or type what your Mac shows below.", buttons: ["Open Settings"]))
    #expect(PairingTexts.rows[16] == PairingTexts.Row(text: "This device has no camera. Type what your Mac shows below.", buttons: ["Type the code"]))
    #expect(PairingTexts.rows[17] == PairingTexts.Row(text: "This link comes from a newer Bastion. Update Bastion on this phone.", buttons: ["Type the code"]))
    #expect(PairingTexts.rows[18] == PairingTexts.Row(text: "This is not a Bastion pairing link.", buttons: ["Type the code"]))
    #expect(PairingTexts.groups("K7QDM2XR9FTP") == "K7QD-M2XR-9FTP")
    #expect(PairingTexts.minutes(0) == "Less than a minute left.")
    #expect(PairingTexts.minutes(1) == "1 minute left.")
    #expect(PairingTexts.minutes(7) == "7 minutes left.")
}

@MainActor @Test func a709_linkAsksFirst() async throws {
    let calls = A709Calls()
    let flow = a709_flow(calls)
    flow.openLink(try #require(URL(string: a709_link)))
    #expect(flow.stage == .confirmLink(a709_pairLink))
    #expect(flow.isOpen)
    #expect(calls.asks.isEmpty, "a link never starts a request by itself")
    #expect(flow.shownName == "home-mac")
    #expect(flow.addressText == "100.64.0.1")
    #expect(
        PairingTexts.fill(PairingTexts.linkAsk, ["name": "home-mac", "address": "100.64.0.1", "code": PairingTexts.groups("K7QDM2XR9FTP")])
            == "Pair with home-mac at 100.64.0.1? Continue only if your Mac shows the code K7QD-M2XR-9FTP right now.")
    await flow.pairTapped()
    #expect(calls.asks == [PairingAsk(
        code: "K7QDM2XR9FTP", phoneName: "Marc's iPhone", shownName: "home-mac", host: "100.64.0.1", port: 7433, pairAgainRecordID: nil)])

    let newer = a709_flow(A709Calls())
    newer.openLink(try #require(URL(string: "pitwall://pair?v=2&host=100.64.0.1&port=7433&name=home-mac&code=K7QDM2XR9FTP")))
    #expect(newer.stage == .row(17))
    let broken = a709_flow(A709Calls())
    broken.openLink(try #require(URL(string: "pitwall://pair?v=1&host=100.64.0.1&port=7433&name=home-mac")))
    #expect(broken.stage == .row(18))
}

@MainActor @Test func a709_secondLinkIsIgnored() throws {
    let flow = a709_flow(A709Calls())
    flow.openLink(try #require(URL(string: a709_link)))
    flow.openLink(try #require(URL(string: "pitwall://pair?v=1&host=100.64.0.9&port=7433&name=other-mac&code=AAAABBBBCCCC")))
    #expect(flow.stage == .confirmLink(a709_pairLink), "the first link stays until the owner answers it")
}

@MainActor @Test func a709_scannerAsksFirst() async throws {
    let calls = A709Calls()
    let flow = a709_flow(calls)
    flow.scanTapped()
    #expect(flow.stage == .scanning)
    flow.scanned(try #require(URL(string: a709_link)))
    #expect(flow.stage == .confirmLink(a709_pairLink))
    #expect(calls.asks.isEmpty, "a QR code never starts a request by itself")

    let denied = A709Calls()
    denied.camera = .denied
    let noCamera = a709_flow(denied)
    noCamera.scanTapped()
    #expect(noCamera.stage == .row(14))
    noCamera.rowButtonTapped()
    #expect(denied.settings == 1, "row 14: Open Settings")

    let none = A709Calls()
    none.camera = .none
    let simulator = a709_flow(none)
    simulator.scanTapped()
    #expect(simulator.stage == .row(16))
}

@MainActor @Test func a709_codeFieldReadingRule() async {
    let calls = A709Calls()
    let flow = a709_flow(calls)
    flow.address = "100.64.0.1"
    flow.code = "K7QD-M2XR-9FT"
    #expect(flow.codeHint == "Type the code exactly as your Mac shows it.")
    #expect(flow.pairEnabled == false)
    flow.code = "k7qd-m2xr-9ftp"
    #expect(flow.codeHint == nil, "upper case, dashes and spaces taken out")
    #expect(flow.pairEnabled)
    await flow.pairTapped()
    #expect(calls.asks.map(\.code) == ["K7QDM2XR9FTP"])
    #expect(calls.asks.map(\.host) == ["100.64.0.1"])
    #expect(calls.asks.map(\.port) == [Limits.portStable])

    // A name is resolved first, and the request shows the typed name.
    let named = A709Calls()
    let byName = a709_flow(named)
    byName.address = "home-mac:7500"
    byName.code = "K7QDM2XR9FTP"
    await byName.pairTapped()
    #expect(named.asks.map(\.host) == ["100.64.0.1"])
    #expect(named.asks.map(\.port) == [7500])
    #expect(named.asks.map(\.shownName) == ["home-mac"])

    let lost = A709Calls()
    let unknown = a709_flow(lost)
    unknown.address = "nowhere"
    unknown.code = "K7QDM2XR9FTP"
    await unknown.pairTapped()
    #expect(unknown.stage == .unresolved, "row 1 with no request")
    #expect(lost.asks.isEmpty)
    unknown.cancelTapped()
    #expect(unknown.stage == .fields, "Cancel goes back to the typed fields")
    #expect(unknown.address == "nowhere")
}

@MainActor @Test func a709_nameRuleWhileTyping() {
    let flow = a709_flow(A709Calls())
    flow.address = "100.64.0.1"
    flow.code = "K7QDM2XR9FTP"
    #expect(flow.pairEnabled)
    flow.phoneName = "Marc\u{200B}s iPhone"
    #expect(flow.nameHint == "The name can't hold U+200B.")
    #expect(flow.pairEnabled == false)
    flow.phoneName = ""
    #expect(flow.nameHint == "The name is empty.")
    flow.phoneName = String(repeating: "a", count: Limits.deviceNameMax + 1)
    #expect(flow.nameHint == "The name is longer than \(Limits.deviceNameMax) characters.")
    flow.phoneName = "Marc's iPhone"
    #expect(flow.nameHint == nil)
}

@MainActor @Test func a709_pairAgainFillsAddress() async throws {
    let calls = A709Calls()
    let flow = a709_flow(calls)
    flow.code = "K7QDM2XR9FTP"
    flow.pairAgain(try a709_record())
    #expect(flow.isOpen)
    #expect(flow.title == "Pair again with Home Mac")
    #expect(flow.address == "100.64.0.1", "the stable port is not written")
    #expect(flow.code.isEmpty, "a new code is needed")
    #expect(flow.pairAgainRecord?.id == "rec-1")
    flow.pairAgain(try a709_record(port: 7500))
    #expect(flow.address == "100.64.0.1:7500")
    flow.code = "K7QDM2XR9FTP"
    await flow.pairTapped()
    #expect(calls.asks.map(\.pairAgainRecordID) == ["rec-1"], "Pair of Pair again names its record")
    #expect(calls.asks.map(\.port) == [7500])
    #expect(a709_flow(A709Calls()).title == "Add this phone to your Mac")
}

@MainActor @Test func a709_pairAgainOtherHostAsks() throws {
    let calls = A709Calls()
    let flow = a709_flow(calls)
    let record = try a709_record()
    flow.pairAgain(record)
    var progress = a709_progress(.otherHost("New Mac"), again: record)
    progress.name = "New Mac"
    flow.follow(progress)
    #expect(flow.stage == .session(.otherHost("New Mac")))
    #expect(
        PairingTexts.fill(PairingTexts.otherHost, ["record name": "Home Mac", "name": "New Mac"])
            == "This is not the Home Mac that this phone was paired with. Pair with New Mac in its place?")
    flow.answerOtherHost(true)
    flow.answerOtherHost(false)
    #expect(calls.confirms == [true, false])
}

@Test func a709_noForbiddenWords() throws {
    var texts = PairingRow.allCases.map { PairingTexts.text($0, name: "home-mac", address: "100.64.0.1") }
    texts += HostRow.allCases.map { PairingTexts.hostText($0, name: "Home Mac") }
    texts += PairingTexts.rows.values.flatMap { [$0.text] + $0.buttons }
    texts += [PairingTexts.nameProblem(.empty), PairingTexts.nameProblem(.tooLong), PairingTexts.nameProblem(.forbidden("\u{200B}"))]
    texts += [0, 1, 7].map { PairingTexts.minutes($0) }
    texts += [
        PairingTexts.firstTitle, PairingTexts.pairAgainTitle, PairingTexts.nameField, PairingTexts.scan, PairingTexts.typeHeading,
        PairingTexts.addressField, PairingTexts.addressPlaceholder, PairingTexts.codeField, PairingTexts.codePlaceholder,
        PairingTexts.codeHint, PairingTexts.linkAsk, PairingTexts.connecting, PairingTexts.waitTitle, PairingTexts.waitDetail,
        PairingTexts.reconnecting, PairingTexts.otherHost, PairingTexts.minutesLeft, PairingTexts.oneMinuteLeft,
        PairingTexts.lessThanAMinuteLeft, PairingTexts.nameEmpty, PairingTexts.nameForbidden, PairingTexts.nameTooLong,
        PairingTexts.cancel, PairingTexts.pair, PairingTexts.tryAgain, PairingTexts.startOver, PairingTexts.pairAgain,
        PairingTexts.openSettings, PairingTexts.typeTheCode,
    ]
    let words = try Regex("(?i)\\b(key|keys|proof|host)\\b")
    // A command line names the tool in lower case ("pitwall pair new"); the
    // product in a sentence is "Bastion".
    let commands = try Regex("(\\bpitwall [a-z]+|(?i:\\.sh\\b|\\.py\\b|xcrun|tailscale up)|\\$ )")
    for text in texts {
        #expect(text.firstMatch(of: words) == nil, "\(text)")
        #expect(text.firstMatch(of: commands) == nil, "\(text)")
    }
}

@MainActor @Test func a709_cancelAfterRequestCancels() throws {
    let calls = A709Calls()
    let flow = a709_flow(calls)
    flow.openLink(try #require(URL(string: a709_link)))
    flow.cancelTapped()
    #expect(flow.stage == .fields, "Cancel of the link screen: no request exists yet")
    #expect(calls.cancels == 0)
    flow.code = "K7QDM2XR9FTP"
    flow.follow(a709_progress(.dialing))
    flow.cancelTapped()
    #expect(calls.cancels == 1, "Cancel of step 5 moves the request to canceling")
    flow.follow(a709_progress(.waiting))
    flow.cancelTapped()
    #expect(calls.cancels == 2, "Cancel of step 6 too")
    flow.follow(a709_progress(.row(.unreachable)))
    flow.cancelTapped()
    #expect(calls.cancels == 3, "Cancel of a row that keeps")
    flow.address = ""
    flow.follow(a709_progress(.canceled, port: 7500))
    #expect(flow.stage == .fields, "canceled: the first screen")
    #expect(flow.address == "100.64.0.1:7500", "with the address of the request")
    #expect(flow.code.isEmpty, "and the code empty")
}

@MainActor @Test func a709_startOverFillsTheAddress() {
    // A start of the app with a pairing.json that ends on row 8.
    let calls = A709Calls()
    let flow = a709_flow(calls)
    flow.follow(a709_progress(.row(.denied)))
    #expect(flow.stage == .session(.row(.denied)))
    flow.code = "K7QDM2XR9FTP"
    flow.rowButtonTapped()
    #expect(flow.stage == .fields)
    #expect(flow.address == "100.64.0.1", "Start over: the address of the request")
    #expect(flow.code.isEmpty)
    #expect(calls.dones == 1)

    let refused = A709Calls()
    let again = a709_flow(refused)
    again.follow(a709_progress(.row(.codeRefused), port: 7500))
    again.code = "K7QDM2XR9FTP"
    again.rowButtonTapped()
    #expect(again.stage == .fields)
    #expect(again.address == "100.64.0.1:7500", "Enter the code again: the address kept")
    #expect(again.code.isEmpty)
}

@MainActor @Test func a709_row4KeepsTheFields() async {
    let calls = A709Calls()
    let flow = a709_flow(calls)
    flow.address = "home-mac"
    flow.code = "K7QD-M2XR-9FTP"
    await flow.pairTapped()
    flow.follow(a709_progress(.row(.hostTooOld)))
    flow.rowButtonTapped()
    #expect(flow.stage == .fields)
    #expect(flow.address == "home-mac", "the fields as they were")
    #expect(flow.code == "K7QD-M2XR-9FTP")
}

@MainActor @Test func a709_keepRowsTryAgain() {
    let calls = A709Calls()
    let flow = a709_flow(calls)
    flow.follow(a709_progress(.row(.unreachable)))
    flow.rowButtonTapped()
    #expect(calls.tries == 1, "row 1: Try again dials with the same request")
    flow.follow(a709_progress(.row(.lastRoundUnanswered)))
    flow.rowButtonTapped()
    #expect(calls.tries == 2, "row 12")
    #expect(calls.dones == 0)
}

@MainActor @Test func a709_pairThrowShowsRow13() async {
    struct Locked: Error {}
    let calls = A709Calls()
    calls.pairError = Locked()
    let flow = a709_flow(calls)
    flow.address = "100.64.0.1"
    flow.code = "K7QDM2XR9FTP"
    await flow.pairTapped()
    #expect(flow.stage == .pairFailed, "row 13 with no request")
    #expect(PairingTexts.buttons(.secureStorage) == ["Try again", "Cancel"])
    // "Try again": the same Pair again, with the same fields.
    calls.pairError = nil
    flow.rowButtonTapped()
    await phoneEventually("the same ask again") { calls.asks.count == 1 }
    #expect(calls.asks == [PairingAsk(
        code: "K7QDM2XR9FTP", phoneName: "Marc's iPhone", shownName: "100.64.0.1", host: "100.64.0.1", port: Limits.portStable,
        pairAgainRecordID: nil)])

    // "Cancel": back to the fields, which keep the address and the name.
    let failing = A709Calls()
    failing.pairError = Locked()
    let other = a709_flow(failing)
    other.address = "100.64.0.1"
    other.code = "K7QDM2XR9FTP"
    other.phoneName = "Marc's other iPhone"
    await other.pairTapped()
    other.cancelTapped()
    #expect(other.stage == .fields)
    #expect(other.address == "100.64.0.1")
    #expect(other.phoneName == "Marc's other iPhone")
    #expect(failing.cancels == 0, "no request to cancel")
}

@MainActor @Test func a709_fieldsWithARecordHaveCancel() throws {
    let calls = A709Calls()
    let flow = a709_flow(calls)
    #expect(flow.fieldsHaveCancel == false, "no record: nothing to go back to")
    flow.hasRecords = true
    #expect(flow.fieldsHaveCancel)
    flow.pairAgain(try a709_record())
    #expect(flow.isOpen)
    flow.cancelTapped()
    #expect(flow.isOpen == false, "Cancel on the first screen closes the flow: the workspaces show")
    #expect(calls.cancels == 0)

    // After `.canceled` with a record: the same first screen, the same way back.
    let canceled = a709_flow(A709Calls())
    canceled.hasRecords = true
    canceled.follow(a709_progress(.canceled))
    #expect(canceled.stage == .fields)
    #expect(canceled.isOpen)
    canceled.cancelTapped()
    #expect(canceled.isOpen == false)
}

@MainActor @Test func a709_pairedCallsAdd() throws {
    let calls = A709Calls()
    let flow = a709_flow(calls)
    let record = try a709_record()
    flow.openLink(try #require(URL(string: a709_link)))
    flow.follow(a709_progress(.waiting))
    #expect(calls.paired.isEmpty)
    flow.follow(a709_progress(.paired(record)))
    flow.follow(a709_progress(.paired(record)))
    #expect(calls.paired == [record], "PhoneModel.add with the record, once")
    #expect(flow.stage == .fields, "the flow closed")
    #expect(flow.isOpen == false)
    #expect(flow.code.isEmpty && flow.progress == nil, "the code and the link are not kept after paired")
}

@MainActor @Test func a709_closeClearsTheSecrets() throws {
    let flow = a709_flow(A709Calls())
    flow.openLink(try #require(URL(string: a709_link)))
    flow.code = "K7QDM2XR9FTP"
    flow.address = "100.64.0.1"
    flow.close()
    #expect(flow.stage == .fields, "no link kept")
    #expect(flow.code.isEmpty && flow.address.isEmpty)
    #expect(flow.isOpen == false)
}

@MainActor @Test func a709_waitingShowsMinutesLeft() {
    let flow = a709_flow(A709Calls())
    let now = Date()
    flow.follow(a709_progress(.waiting, endsAt: now.addingTimeInterval(600)))
    #expect(flow.timeLeft(now: now) == "10 minutes left.")
    #expect(flow.timeLeft(now: now.addingTimeInterval(539)) == "1 minute left.")
    #expect(flow.timeLeft(now: now.addingTimeInterval(570)) == "Less than a minute left.")
    #expect(flow.timeLeft(now: now.addingTimeInterval(700)) == "Less than a minute left.")
}

@Test func a709_keepRowsHaveCancel() {
    for row in PairingRow.allCases {
        let buttons = PairingTexts.buttons(row)
        #expect((buttons.last == "Cancel") == row.keeps, "row \(row.rawValue): \(buttons)")
        #expect(buttons.filter { $0 == "Cancel" }.count <= 1)
    }
}

#if os(macOS)
@MainActor @Test func a709_pictureOfTheFirstScreen() throws {
    let flow = a709_flow(A709Calls())
    expectThemePicture(try phonePicture(PairingScreen(flow: flow)), "the first screen", colors: 20)
}

@MainActor @Test func a709_pictureOfTheLinkScreen() throws {
    let flow = a709_flow(A709Calls())
    flow.openLink(try #require(URL(string: a709_link)))
    expectThemePicture(try phonePicture(PairingScreen(flow: flow)), "the link screen", colors: 20)
}

@MainActor @Test func a709_pictureOfWaiting() throws {
    let flow = a709_flow(A709Calls())
    flow.follow(a709_progress(.waiting))
    expectThemePicture(try phonePicture(PairingScreen(flow: flow)), "Click Allow on your Mac. with the minutes left", colors: 10)
}

@MainActor @Test func a709_pictureOfARow() throws {
    let flow = a709_flow(A709Calls())
    flow.follow(a709_progress(.row(.unreachable)))
    expectThemePicture(try phonePicture(PairingScreen(flow: flow)), "row 1 with Try again and Cancel", colors: 10)
}
#endif
