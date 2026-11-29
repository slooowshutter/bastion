import AppKit
import CoreImage
import BastionKit
import Testing

@testable import BastionMacUI

// Acceptance tests of card A706 in MacApp: the sheet "Add a phone" and its
// model (CONTRACTS-7.md 4.5, "The Mac app"), and its menu item (5.1). The
// code below is a fixture; it is the only place in the repository where a
// test writes one.

private let link = "bastion://pair?v=1&host=100.64.0.1&port=7433&name=home-mac&code=K7QDM2XR9FTP"
private let code = "K7QDM2XR9FTP"
private let grouped = "K7QD-M2XR-9FTP"
/// The clock of the Mac in these tests.
private let now = Date(timeIntervalSince1970: 1_800_000_000)
/// The uptime of the Mac at that moment: the clock that the arm of "Allow" uses.
private let up: TimeInterval = 1000

private func a706Ms(_ date: Date) -> UInt64 { UInt64(date.timeIntervalSince1970 * 1000) }

private func a706Offer(
    expires: Date? = nil, asker: (name: String, kind: BNDeviceKind, machine: String, connected: Bool)? = nil, id: String = "offer-1"
) -> BNPairOfferInfo {
    var offer = BNPairOfferInfo()
    offer.offerID = id
    offer.expiresMs = a706Ms(expires ?? now.addingTimeInterval(600))
    offer.createdBy = "device-mac"
    if let asker {
        var value = BNPairAsker()
        value.deviceID = "device-phone"
        value.name = asker.name
        value.kind = asker.kind
        value.machine = asker.machine
        value.connected = asker.connected
        value.askedMs = a706Ms(now)
        offer.asker = value
    }
    return offer
}

private func a706Ended(_ outcome: BNPairOutcome, id: String = "offer-1") -> BNPairOfferEnded {
    var end = BNPairOfferEnded()
    end.offerID = id
    end.outcome = outcome
    return end
}

/// The answer of `begin_pairing` for the offer of the tests. With `nil` for
/// the link and the code, it holds only the offer ID (this Mac lost them).
private func a706Begun(link: String? = link, code: String? = code, id: String = "offer-1", expires: Date? = nil) -> BNPairingOffer {
    var begun = BNPairingOffer()
    begun.offerID = id
    begun.link = link ?? ""
    begun.code = code ?? ""
    begun.expiresMs = a706Ms(expires ?? now.addingTimeInterval(600))
    return begun
}

/// `shown` is the uptime at which the asker first showed; `uptime` is the uptime now.
private func a706Model(
    offer: BNPairOfferInfo?, end: BNPairOfferEnded? = nil, link: String? = link, code: String? = code, at time: Date = now,
    uptime: TimeInterval = up, offset: TimeInterval = 0, shown: TimeInterval? = nil, host: String = "home-mac", seen: Bool = false
) -> PairSheetModel {
    PairSheetModel(
        hostName: host, begun: a706Begun(link: link, code: code, expires: offer.map { Date(timeIntervalSince1970: Double($0.expiresMs) / 1000) }),
        offer: offer, offerSeen: seen, end: end, now: time, hostOffset: offset, uptime: uptime, askerShownAt: shown)
}

private func a706Button(_ model: PairSheetModel, _ id: PairSheetModel.ButtonID) -> PairSheetModel.Button? {
    model.buttons.first { $0.id == id }
}

private let a706Phone = (name: "Marc's iPhone", kind: BNDeviceKind.phone, machine: "marcs-iphone", connected: true)

/// Runs the main run loop, so the timers of the view fire, until `done`
/// holds, for at most `seconds`. The lead, 21 Nov: a fixed 0.7 s spin missed
/// the sheet's 0.5 s timer on a gate at load 500; the timer is real, only its
/// firing time is not ours.
@MainActor
private func a706Spin(until done: () -> Bool, seconds: TimeInterval = 30) {
    let end = Date().addingTimeInterval(seconds)
    while !done() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
}

@MainActor
private final class A706Clock {
    var date = now
    var uptime = up
    /// Time passes on both clocks.
    func advance(_ seconds: TimeInterval) {
        date = date.addingTimeInterval(seconds)
        uptime += seconds
    }
}

// MARK: The model

@Test func a706_codeShownInGroups() {
    let shown = a706Model(offer: a706Offer())
    #expect(shown.row == .code)
    #expect(shown.title == "Add a phone to home-mac")
    #expect(shown.code == grouped)
    #expect(shown.qrLink == link)
    #expect(
        shown.lines.map(\.text) == [
            "On the iPhone, open the Camera and point it at this code.",
            "Or type on the phone:",
            "This code works once, for 10 more minutes.",
        ])
    // The two rows come under "Or type on the phone:", before the small line.
    #expect(shown.fieldsAfter == 2)
    #expect(shown.fields == [.init(word: "Host", value: "100.64.0.1"), .init(word: "Code", value: grouped)])
    // The hyphens of the code are the plain character U+002D.
    #expect(shown.fields[1].value.unicodeScalars.filter { $0 == "-" }.count == 2)
    #expect(shown.buttons == [.init(id: .cancel, title: "Cancel", isOn: true)])
    // A port that is not PORT_STABLE follows the address.
    let other = a706Model(offer: a706Offer(), link: "bastion://pair?v=1&host=100.64.0.1&port=7434&name=home-mac&code=K7QDM2XR9FTP")
    #expect(other.fields[0] == .init(word: "Host", value: "100.64.0.1:7434"))
    // A code typed in lower case with spaces reads the same (4.2).
    #expect(a706Model(offer: a706Offer(), code: "k7qd m2xr 9ftp").code == grouped)
}

@Test func a706_askerSheet() {
    let withMachine = a706Model(offer: a706Offer(asker: a706Phone), shown: up)
    #expect(withMachine.row == .asker)
    #expect(withMachine.title == "Marc's iPhone (iPhone) asks to connect to home-mac, from the Tailscale device marcs-iphone.")
    #expect(withMachine.lines.map(\.text) == ["Allow only if this is your phone and you just typed or scanned the code."])
    #expect(withMachine.buttons.map(\.title) == ["Deny", "Allow"])
    #expect(withMachine.buttons.allSatisfy { $0.id != .cancel })

    let noMachine = a706Model(offer: a706Offer(asker: (name: "Work Mac", kind: .mac, machine: "", connected: true)), shown: up)
    #expect(noMachine.title == "Work Mac (Mac) asks to connect to home-mac.")
    // The asker's answer does not need the code or the link.
    let lost = a706Model(offer: a706Offer(asker: a706Phone), link: nil, code: nil, shown: up)
    #expect(lost.row == .asker)
}

@Test func a706_allowIsArmedLate() {
    let ask = a706Offer(asker: a706Phone)
    let first = a706Model(offer: ask, uptime: up, shown: up)
    #expect(a706Button(first, .deny)?.isOn == true)
    #expect(a706Button(first, .allow)?.isOn == false)
    let early = a706Model(offer: ask, uptime: up + Limits.deviceCardArm - 0.1, shown: up)
    #expect(a706Button(early, .allow)?.isOn == false)
    let ready = a706Model(offer: ask, uptime: up + Limits.deviceCardArm, shown: up)
    #expect(a706Button(ready, .allow)?.isOn == true)
    #expect(a706Button(ready, .deny)?.isOn == true)
    // The arm counts from the moment that the asker first showed, not from the offer.
    let unseen = a706Model(offer: ask, at: now.addingTimeInterval(60), uptime: up + 60, shown: nil)
    #expect(a706Button(unseen, .allow)?.isOn == false)
    // The model says when it must be made again.
    let wait = first.refreshAfter ?? 0
    #expect(wait >= Limits.deviceCardArm && wait < Limits.deviceCardArm + 0.5)
    #expect(ready.refreshAfter == nil)
    // The wall clock does not move the arm: an hour back does not lock "Allow", an hour forward does not open it.
    let back = a706Model(offer: ask, at: now.addingTimeInterval(-3600), uptime: up + 2, shown: up)
    #expect(a706Button(back, .allow)?.isOn == true)
    let forward = a706Model(offer: ask, at: now.addingTimeInterval(3600), uptime: up, shown: up)
    #expect(a706Button(forward, .allow)?.isOn == false)
    // A start that lies in the future of the uptime is "just now".
    #expect(a706Button(a706Model(offer: ask, uptime: up, shown: up + 50), .allow)?.isOn == false)
}

@Test func a706_armIsForOneAskerOfOneOffer() {
    var arm = PairArm()
    #expect(arm.since == nil)
    arm.note(offerID: "o1", deviceID: "a", connected: true, uptime: 10)
    #expect(arm.since == 10)
    arm.note(offerID: "o1", deviceID: "a", connected: true, uptime: 20)
    #expect(arm.since == 10)
    // Another device on the same offer.
    arm.note(offerID: "o1", deviceID: "b", connected: true, uptime: 30)
    #expect(arm.since == 30)
    // The same device on a new offer.
    arm.note(offerID: "o2", deviceID: "b", connected: true, uptime: 40)
    #expect(arm.since == 40)
    // Each time that the asker goes from not connected to connected.
    arm.note(offerID: "o2", deviceID: "b", connected: false, uptime: 50)
    #expect(arm.since == 40)
    arm.note(offerID: "o2", deviceID: "b", connected: true, uptime: 60)
    #expect(arm.since == 60)
    arm.note(offerID: "o2", deviceID: "b", connected: true, uptime: 70)
    #expect(arm.since == 60)
    // No asker, then the same one again: a new wait.
    arm.clear()
    #expect(arm.since == nil)
    arm.note(offerID: "o2", deviceID: "b", connected: true, uptime: 80)
    #expect(arm.since == 80)
}

@MainActor @Test func a706_allowIsArmedLateInTheView() throws {
    _ = NSApplication.shared
    // The wall clock starts at `now` and runs; the uptime is the real one.
    let start = Date()
    let sheet = PairSheetView(hostName: "home-mac", clock: { now.addingTimeInterval(Date().timeIntervalSince(start)) })
    sheet.update(begun: a706Begun(), offer: a706Offer(asker: a706Phone), end: nil)
    #expect(a706Button(sheet.model, .allow)?.isOn == false)
    let allow = try #require(a706Find(sheet, PairSheetID.allow) as? NSButton)
    #expect(!allow.isEnabled)
    a706Spin(until: { a706Button(sheet.model, .allow)?.isOn == true })
    #expect(Date().timeIntervalSince(start) >= Limits.deviceCardArm, "Allow came on before its arm time")
    #expect(a706Button(sheet.model, .allow)?.isOn == true)
    let armed = try #require(a706Find(sheet, PairSheetID.allow) as? NSButton)
    #expect(armed.isEnabled)
}

@Test func a706_notConnectedLine() {
    let away = a706Model(offer: a706Offer(asker: (name: "Marc's iPhone", kind: .phone, machine: "m", connected: false)), shown: up)
    #expect(away.lines.map(\.text) == [
        "Allow only if this is your phone and you just typed or scanned the code.",
        "Marc's iPhone is not connected now. Open Bastion on Marc's iPhone to allow it.",
    ])
    // A notice, not an error: the view draws `.warning` in `amber`.
    #expect(away.lines[1].style == .warning)
    let here = a706Model(offer: a706Offer(asker: a706Phone), shown: up)
    #expect(here.lines.count == 1)
}

@Test func a706_allowOffWhenNotConnected() {
    let away = a706Offer(asker: (name: "Marc's iPhone", kind: .phone, machine: "m", connected: false))
    // Long after the arm, "Allow" stays off while the phone is not connected; "Deny" is on.
    let late = a706Model(offer: away, at: now.addingTimeInterval(120), uptime: up + 120, shown: up)
    #expect(a706Button(late, .allow)?.isOn == false)
    #expect(a706Button(late, .deny)?.isOn == true)
    #expect(late.refreshAfter == nil)
}

@Test func a706_endedTexts() {
    let named = a706Offer(asker: a706Phone)
    let showNew = [PairSheetModel.Button(id: .showNewCode, title: "Show a new code", isOn: true)]

    let allowed = a706Model(offer: named, end: a706Ended(.allowed))
    #expect(allowed.row == .allowed)
    #expect(allowed.title == "Marc's iPhone can now use home-mac.")
    #expect(allowed.buttons == [.init(id: .done, title: "Done", isOn: true)])

    for outcome in [BNPairOutcome.denied] {
        let closes = a706Model(offer: named, end: a706Ended(outcome))
        #expect(closes.row == .closes && closes.buttons.isEmpty)
    }

    let expired = a706Model(offer: a706Offer(), end: a706Ended(.expired))
    #expect(expired.title == "This code ran out." && expired.buttons == showNew)
    let tries = a706Model(offer: a706Offer(), end: a706Ended(.triesUsed))
    #expect(tries.title == "Someone tried wrong codes, so this code no longer works." && tries.buttons == showNew)
    let contested = a706Model(offer: named, end: a706Ended(.contested))
    #expect(
        contested.title == "Two devices used this code, so it no longer works. Show a new code where nobody else can see it."
            && contested.buttons == showNew)

    let canceledWith = a706Model(offer: named, end: a706Ended(.canceled))
    #expect(canceledWith.title == "Marc's iPhone canceled." && canceledWith.buttons == showNew)
    let canceledWithout = a706Model(offer: a706Offer(), end: a706Ended(.canceled))
    #expect(canceledWithout.row == .closes && canceledWithout.buttons.isEmpty)

    let replaced = a706Model(offer: a706Offer(), end: a706Ended(.replaced))
    #expect(replaced.title == "This code no longer works." && replaced.buttons == showNew)
    // The offer is missing from a new snapshot: no offer, no end.
    let missing = a706Model(offer: nil, seen: true)
    #expect(missing.title == "This code no longer works." && missing.buttons == showNew)
    // An end of another offer does not end this sheet.
    #expect(a706Model(offer: a706Offer(), end: a706Ended(.expired, id: "other")).row == .code)
    // An outcome that this app does not know shows the same text.
    #expect(a706Model(offer: a706Offer(), end: a706Ended(.UNRECOGNIZED(99))).title == "This code no longer works.")
    // A live offer whose code this Mac lost (the app started again).
    #expect(a706Model(offer: a706Offer(), link: nil, code: nil).title == "This code no longer works.")
    // No text of an ended row holds the code.
    for shown in [allowed, expired, tries, contested, replaced] { #expect(shown.code == nil && shown.qrLink == nil) }
}

@Test func a706_localEngineExplains() {
    let local = PairSheetModel.localEngine()
    #expect(local.row == .localEngine)
    #expect(local.title == "A phone connects to a host that stays on, like your home Mac. Use Add a phone in the menu of that host.")
    #expect(local.lines.isEmpty && local.qrLink == nil)
    #expect(local.buttons == [.init(id: .close, title: "Close", isOn: true)])
    let refused = PairSheetModel.refused(message: "Add a phone from a Mac.")
    #expect(refused.title == "Add a phone from a Mac." && refused.buttons.map(\.title) == ["Close"])
}

@Test func a706_minutesLeftFromTheHostClock() {
    let expires = now.addingTimeInterval(600)
    #expect(a706Model(offer: a706Offer(expires: expires)).minutesLeft == 10)
    #expect(a706Model(offer: a706Offer(expires: expires), at: now.addingTimeInterval(1)).minutesLeft == 10)
    #expect(a706Model(offer: a706Offer(expires: expires), at: now.addingTimeInterval(61)).minutesLeft == 9)
    #expect(a706Model(offer: a706Offer(expires: expires), at: now.addingTimeInterval(540)).minutesLeft == 1)
    #expect(a706Model(offer: a706Offer(expires: expires), at: now.addingTimeInterval(541)).minutesLeft == 1)
    #expect(a706Model(offer: a706Offer(expires: expires), at: now.addingTimeInterval(599)).minutesLeft == 1)
    // A host whose clock runs 300 seconds ahead of this Mac has 300 seconds less.
    let ahead = a706Model(offer: a706Offer(expires: expires), offset: 300)
    #expect(ahead.minutesLeft == 5)
    #expect(ahead.lines[2].text == "This code works once, for 5 more minutes.")
    // A host that is behind has more.
    // (Not more than the life of an offer, `PAIR_OFFER_TTL`.)
    #expect(a706Model(offer: a706Offer(expires: expires), offset: -120).minutesLeft == 10)
    #expect(a706Model(offer: a706Offer(expires: now.addingTimeInterval(300)), offset: -120).minutesLeft == 7)
    // The text changes at the minute: the model says when.
    let wait = a706Model(offer: a706Offer(expires: expires), at: now.addingTimeInterval(1)).refreshAfter ?? 0
    #expect(abs(wait - 59.05) < 0.01)
}

@Test func a706_minutesLineHasOneText() {
    func line(_ left: TimeInterval, offset: TimeInterval = 0) -> String? {
        let model = a706Model(offer: a706Offer(expires: now.addingTimeInterval(left)), offset: offset)
        return model.row == .code ? model.lines[2].text : nil
    }
    #expect(line(600) == "This code works once, for 10 more minutes.")
    #expect(line(120) == "This code works once, for 2 more minutes.")
    // The minutes that are left, rounded up; "minute" for one (CONTRACTS-7.md 4.5).
    #expect(line(60) == "This code works once, for 1 more minute.")
    #expect(line(59) == "This code works once, for 1 more minute.")
    #expect(line(1) == "This code works once, for 1 more minute.")
    // A host clock that is far behind does not give more than the life of an offer.
    #expect(line(600, offset: -7200) == "This code works once, for 10 more minutes.")
    #expect(a706Model(offer: a706Offer(expires: now.addingTimeInterval(600)), offset: -7200).refreshAfter ?? 0 <= 60.05 + 0.001)
    #expect(line(100, offset: 90) == "This code works once, for 1 more minute.")
    // At the end time and after it: no line, the row of a code that ran out.
    #expect(line(0) == nil && line(-500) == nil && line(100, offset: 100) == nil)
    for left in stride(from: -100.0, through: 700.0, by: 7.5) where left > 0 {
        let text = line(left) ?? ""
        let minutes = Int(text.dropFirst("This code works once, for ".count).prefix { $0.isNumber }) ?? 0
        #expect((1...10).contains(minutes) && text.hasSuffix(minutes == 1 ? " more minute." : " more minutes."), "\(text)")
    }
    // The model says when it changes: at the minute, and in the last minute at the end time.
    let two = a706Model(offer: a706Offer(expires: now.addingTimeInterval(90))).refreshAfter ?? 0
    #expect(abs(two - 30.05) < 0.01)
    let last = a706Model(offer: a706Offer(expires: now.addingTimeInterval(30))).refreshAfter ?? 0
    #expect(abs(last - 30.05) < 0.01)
    // A host clock that is not a number: a code that ran out, no crash.
    #expect(a706Model(offer: a706Offer(), offset: .nan).row == .ranOut)
}

@Test func a706_pastTheEndTimeTheCodeRanOut() {
    // No end event came (the connection is down): after `expires_ms` the row is that of a code that ran out.
    let expires = now.addingTimeInterval(600)
    let live = a706Model(offer: a706Offer(expires: expires), at: now.addingTimeInterval(599))
    #expect(live.row == .code)
    for left in [0.0, -1, -3600] {
        let past = a706Model(offer: a706Offer(expires: expires), at: expires.addingTimeInterval(-left))
        #expect(past.row == .ranOut && past.title == "This code ran out.", "left \(left)")
        #expect(past.buttons == [.init(id: .showNewCode, title: "Show a new code", isOn: true)])
        #expect(past.code == nil && past.qrLink == nil && past.fields.isEmpty)
    }
    // The clock of the host decides, not that of the Mac.
    #expect(a706Model(offer: a706Offer(expires: expires), at: now.addingTimeInterval(500), offset: 100).row == .ranOut)
    // From the answer of `begin_pairing`, before any event of the stream.
    let early = PairSheetModel(
        hostName: "home-mac", begun: a706Begun(expires: expires), offer: nil, end: nil, now: expires, hostOffset: 0, uptime: up, askerShownAt: nil)
    #expect(early.row == .ranOut)
}

@MainActor @Test func a706_viewRunsOutAtTheEndTime() throws {
    _ = NSApplication.shared
    let clock = A706Clock()
    let sheet = PairSheetView(hostName: "home-mac", clock: { clock.date }, uptime: { clock.uptime })
    sheet.update(begun: a706Begun(expires: now.addingTimeInterval(0.5)), offer: nil, end: nil)
    #expect(sheet.model.row == .code)
    #expect(sheet.model.refreshAfter != nil)
    clock.advance(1)
    a706Spin(until: { sheet.model.row == .ranOut })
    #expect(sheet.model.row == .ranOut)
    #expect(a706Find(sheet, PairSheetID.qr) == nil)
    #expect(a706Text(of: sheet, PairSheetID.title) == "This code ran out.")
}

@Test func a706_beginAnswerIsTheStart() {
    // Before the first event of the `host` stream: no offer, the answer of `begin_pairing`.
    let begun = a706Begun()
    func start(offer: BNPairOfferInfo? = nil, seen: Bool = false, end: BNPairOfferEnded? = nil, begun: BNPairingOffer? = begun) -> PairSheetModel {
        PairSheetModel(
            hostName: "home-mac", begun: begun, offer: offer, offerSeen: seen, end: end, now: now, hostOffset: 0, uptime: up, askerShownAt: nil)
    }
    let first = start()
    #expect(first.row == .code && first.code == grouped && first.qrLink == link)
    #expect(first.lines[2].text == "This code works once, for 10 more minutes.")
    // The first event of the stream agrees with it and the sheet stays the same.
    #expect(start(offer: a706Offer(), seen: true) == first)
    // The end time of the stream wins over that of the answer.
    #expect(start(offer: a706Offer(expires: now.addingTimeInterval(300)), seen: true).minutesLeft == 5)
    // An end of that offer arrives before any offer event: it counts.
    #expect(start(end: a706Ended(.canceled)).row == .closes)
    #expect(start(end: a706Ended(.expired)).row == .ranOut)
    // An end of another offer does not.
    #expect(start(end: a706Ended(.expired, id: "other")).row == .code)
    // The offer was seen and is now missing (the engine restarted): the code no longer works.
    let missing = start(seen: true)
    #expect(missing.row == .noLongerWorks && missing.code == nil && missing.qrLink == nil)
    #expect(missing.buttons.map(\.title) == ["Show a new code"])
    // An offer with another ID is not the offer of that code.
    #expect(start(offer: a706Offer(id: "offer-2"), seen: true).row == .noLongerWorks)
    // No answer yet: the quiet waiting state, whatever the stream holds.
    #expect(start(begun: nil).row == .waiting)
    #expect(start(offer: a706Offer(asker: a706Phone), begun: nil).row == .waiting)
}

@Test func a706_namesFromAPeerAreEscaped() {
    let name = "Ma\u{7}rc\u{202E}x\ny"
    // A line break shows as its escape and breaks no line.
    let escaped = "Ma\\u{0007}rc\\u{202E}x\\ny"
    let hostile = a706Offer(asker: (name: name, kind: .phone, machine: "m\u{2066}ac", connected: false))
    let shown = a706Model(offer: hostile, shown: up, host: "h\u{200B}ost")
    #expect(shown.title == "\(escaped) (iPhone) asks to connect to h\\u{200B}ost, from the Tailscale device m\\u{2066}ac.")
    #expect(shown.lines[1].text == "\(escaped) is not connected now. Open Bastion on \(escaped) to allow it.")
    #expect(a706Model(offer: hostile, end: a706Ended(.allowed)).title == "\(escaped) can now use home-mac.")
    #expect(a706Model(offer: hostile, end: a706Ended(.canceled)).title == "\(escaped) canceled.")
    // The host name in the title of the code row.
    #expect(a706Model(offer: a706Offer(), host: "h\u{202E}ost").title == "Add a phone to h\\u{202E}ost")
    #expect(!shown.title.unicodeScalars.contains("\u{202E}"))
    for text in [shown.title, shown.lines[1].text] { #expect(!text.contains("\n") && !text.contains("\u{2028}")) }
    #expect(PairSheetModel.shown("a\nb\r\nc") == "a\\nb\\u{000D}\\nc")
    #expect(PairSheetModel.shown("a\u{2028}b\u{2029}c") == "a\\u{2028}b\\u{2029}c")
}

@MainActor @Test func a706_escapeMatchesTheRuleOfTheDeviceCard() {
    // A line break is the one difference: here it breaks no line.
    #expect(PairSheetModel.shown("a\nb") == DeviceRequests.escaped("a\nb").replacingOccurrences(of: "\n", with: ""))
    for text in ["plain", "a\tb", "\u{0}\u{1F}\u{7F}\u{9F}", "\u{202E}\u{2066}\u{2069}", "\u{2028}\u{2029}", "e\u{301} \u{1F468}\u{200D}\u{1F469}"] {
        #expect(PairSheetModel.shown(text) == DeviceRequests.escaped(text))
    }
}

@MainActor @Test func a706_theCodeIsNowhereButTheSheet() throws {
    _ = NSApplication.shared
    let secrets = [code, grouped, "K7QD", "M2XR", "9FTP", "bastion://", "code=", link]
    let shown = a706Model(offer: a706Offer())
    let sheet = PairSheetView(hostName: "home-mac", clock: { now })
    sheet.update(begun: a706Begun(), offer: a706Offer(), end: nil)
    #expect(sheet.model.code == grouped)

    var texts: [String] = []
    for value: Any in [shown, sheet, sheet.model, shown.fields, shown.fields[1], sheet.model.fields] {
        var dumped = ""
        dump(value, to: &dumped)
        texts += [String(describing: value), String(reflecting: value), dumped]
    }
    for text in texts {
        for secret in secrets { #expect(!text.contains(secret), "a description holds a secret") }
    }
    // The labels cannot be selected, so Copy has nothing to take.
    for field in a706All(sheet).compactMap({ $0 as? NSTextField }) { #expect(!field.isSelectable) }

    // The sources of the sheet write no log and touch no pasteboard.
    let folder = repoRoot.appendingPathComponent("apple/MacApp/Sources/BastionMacUI/Pairing")
    for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
        let source = try String(contentsOf: file, encoding: .utf8)
        for word in ["print(", "NSLog", "os_log", "Logger", "NSPasteboard", "debugPrint", "dump("] {
            #expect(!source.contains(word), "\(file.lastPathComponent) uses \(word)")
        }
    }
}

// MARK: The view

@MainActor
private func a706All(_ view: NSView) -> [NSView] {
    [view] + view.subviews.flatMap(a706All)
}

@MainActor
private func a706Find(_ view: NSView, _ id: String) -> NSView? {
    a706All(view).first { $0.identifier?.rawValue == id }
}

@MainActor
private func a706Text(of view: NSView, _ id: String) -> String? {
    (a706Find(view, id) as? NSTextField)?.stringValue
}

@MainActor
private func a706Click(_ view: NSView, _ id: String) {
    (a706Find(view, id) as? NSButton)?.performClick(nil)
}

@MainActor @Test func a706_buttonsCallBackAndReturnDoesNothing() throws {
    _ = NSApplication.shared
    let clock = A706Clock()
    let sheet = PairSheetView(hostName: "home-mac", clock: { clock.date }, uptime: { clock.uptime })
    var calls: [String] = []
    sheet.onCancel = { calls.append("cancel") }
    sheet.onDeny = { calls.append("deny") }
    sheet.onAllow = { calls.append("allow") }
    sheet.onDone = { calls.append("done") }
    sheet.onShowNewCode = { calls.append("new") }
    sheet.onClose = { calls.append("close") }

    sheet.update(begun: a706Begun(), offer: a706Offer(), end: nil)
    a706Click(sheet, PairSheetID.cancel)
    sheet.update(begun: a706Begun(), offer: a706Offer(asker: a706Phone), end: nil)
    a706Click(sheet, PairSheetID.allow)  // off: nothing
    a706Click(sheet, PairSheetID.deny)
    clock.advance(2)
    sheet.update(begun: a706Begun(), offer: a706Offer(asker: a706Phone), end: nil)
    a706Click(sheet, PairSheetID.allow)
    sheet.update(begun: a706Begun(), offer: a706Offer(asker: a706Phone), end: a706Ended(.allowed))
    a706Click(sheet, PairSheetID.done)
    sheet.update(begun: a706Begun(), offer: a706Offer(), end: a706Ended(.expired))
    a706Click(sheet, PairSheetID.showNewCode)
    #expect(calls == ["cancel", "deny", "allow", "done", "new"])

    // The sheet closes by itself for DENIED, once.
    sheet.update(begun: a706Begun(), offer: a706Offer(asker: a706Phone), end: a706Ended(.denied))
    sheet.update(begun: a706Begun(), offer: a706Offer(asker: a706Phone), end: a706Ended(.denied))
    #expect(calls.filter { $0 == "close" }.count == 1)
    sheet.showLocalEngine()
    a706Click(sheet, PairSheetID.close)
    #expect(calls.last == "close")

    // No button is the default one.
    sheet.update(begun: a706Begun(), offer: a706Offer(asker: a706Phone), end: nil)
    for button in a706All(sheet).compactMap({ $0 as? NSButton }) { #expect(button.keyEquivalent.isEmpty) }
}

private func a706Key(_ code: UInt16, window: Int = 0) throws -> NSEvent {
    let characters = code == 49 ? " " : code == 36 ? "\r" : "\u{3}"
    return try #require(
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window, context: nil, characters: characters,
            charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
}

/// Return, Enter and Space, sent to the sheet, to every button and through the window: no call.
@MainActor @Test func a706_noKeyPressesAButton() throws {
    _ = NSApplication.shared
    let clock = A706Clock()
    let sheet = PairSheetView(hostName: "home-mac", clock: { clock.date }, uptime: { clock.uptime })
    var calls: [String] = []
    sheet.onCancel = { calls.append("cancel") }
    sheet.onDeny = { calls.append("deny") }
    sheet.onAllow = { calls.append("allow") }
    sheet.onDone = { calls.append("done") }
    sheet.onShowNewCode = { calls.append("new") }
    sheet.onClose = { calls.append("close") }
    // An off-screen window that never shows.
    let window = NSWindow(contentRect: sheet.frame, styleMask: [.borderless], backing: .buffered, defer: true)
    window.contentView = sheet

    let screens: [(BNPairingOffer, BNPairOfferInfo?, BNPairOfferEnded?)] = [
        (a706Begun(), a706Offer(), nil),
        (a706Begun(), a706Offer(asker: a706Phone), nil),
        (a706Begun(), a706Offer(asker: a706Phone), a706Ended(.allowed)),
        (a706Begun(), a706Offer(), a706Ended(.expired)),
    ]
    for (begun, offer, end) in screens {
        sheet.update(begun: begun, offer: offer, end: end)
        clock.advance(2)
        sheet.update(begun: begun, offer: offer, end: end)
        let buttons = a706All(sheet).compactMap { $0 as? NSButton }
        #expect(!buttons.isEmpty)
        for button in buttons {
            // No button takes the focus, so Space cannot press one that has it (Full Keyboard Access too).
            #expect(!button.acceptsFirstResponder && !button.canBecomeKeyView)
            // The window may say yes, but the button does not become the first responder.
            _ = window.makeFirstResponder(button)
            #expect(window.firstResponder !== button)
            for code in [UInt16(36), 76, 49] {
                let event = try a706Key(code, window: window.windowNumber)
                button.keyDown(with: event)
                button.keyUp(with: event)
                _ = button.performKeyEquivalent(with: event)
                #expect(sheet.performKeyEquivalent(with: event))
                sheet.keyDown(with: event)
                _ = window.performKeyEquivalent(with: event)
                window.sendEvent(event)
            }
        }
        #expect(window.firstResponder === window)
    }
    #expect(calls.isEmpty, "a key pressed a button: \(calls)")
    // A click still does.
    sheet.update(begun: a706Begun(), offer: a706Offer(asker: a706Phone), end: nil)
    a706Click(sheet, PairSheetID.deny)
    #expect(calls == ["deny"])
}

@MainActor @Test func a706_viewShowsTheModelAndTheMinuteMoves() throws {
    _ = NSApplication.shared
    let clock = A706Clock()
    let sheet = PairSheetView(hostName: "home-mac", hostOffset: 0, clock: { clock.date })
    sheet.update(begun: a706Begun(), offer: a706Offer(), end: nil)
    #expect(a706Text(of: sheet, PairSheetID.title) == "Add a phone to home-mac")
    #expect(a706Text(of: sheet, PairSheetID.line(2)) == "This code works once, for 10 more minutes.")
    #expect(a706Find(sheet, PairSheetID.qr) is PairQRView)
    clock.date = now.addingTimeInterval(61)
    sheet.hostOffset = 0  // draws again
    #expect(a706Text(of: sheet, PairSheetID.line(2)) == "This code works once, for 9 more minutes.")
    sheet.hostOffset = 120
    #expect(a706Text(of: sheet, PairSheetID.line(2)) == "This code works once, for 7 more minutes.")
    sheet.showRefusal("Add a phone from a Mac.")
    #expect(a706Text(of: sheet, PairSheetID.title) == "Add a phone from a Mac.")
    #expect(a706Find(sheet, PairSheetID.qr) == nil)
}

@Test func a706_waitingForTheAnswer() {
    // Until the answer of `begin_pairing` came: a quiet text and "Cancel", never an old end.
    let stale = [
        PairSheetModel(
            hostName: "home-mac", begun: nil, offer: a706Offer(asker: a706Phone), end: a706Ended(.denied), now: now, hostOffset: 0,
            uptime: up, askerShownAt: up - 10),
        PairSheetModel(hostName: "home-mac", begun: nil, offer: nil, end: a706Ended(.allowed), now: now, hostOffset: 0, uptime: up, askerShownAt: nil),
        PairSheetModel(hostName: "home-mac", begun: nil, offer: nil, end: a706Ended(.expired), now: now, hostOffset: 0, uptime: up, askerShownAt: nil),
        PairSheetModel(hostName: "home-mac", begun: nil, offer: nil, offerSeen: true, end: nil, now: now, hostOffset: 0, uptime: up, askerShownAt: nil),
    ]
    for waiting in stale {
        #expect(waiting.row == .waiting)
        #expect(waiting.title == "Getting a code from home-mac…")
        #expect(waiting.lines.isEmpty && waiting.code == nil && waiting.qrLink == nil)
        #expect(waiting.buttons == [.init(id: .cancel, title: "Cancel", isOn: true)])
    }
    // The name of the host is escaped.
    #expect(
        PairSheetModel(hostName: "h\u{202E}", begun: nil, offer: nil, end: nil, now: now, hostOffset: 0, uptime: up, askerShownAt: nil).title
            == "Getting a code from h\\u{202E}…")
}

@MainActor @Test func a706_viewWaitsAndNeverClosesOnAnOldEnd() throws {
    _ = NSApplication.shared
    let sheet = PairSheetView(hostName: "home-mac", clock: { now })
    var closed = 0
    sheet.onClose = { closed += 1 }
    #expect(sheet.model.row == .waiting)
    #expect(a706Text(of: sheet, PairSheetID.title) == "Getting a code from home-mac…")
    #expect(a706Find(sheet, PairSheetID.cancel) is NSButton)
    // The end of the last offer (`lastPairEnd`) is there from the start.
    sheet.update(begun: nil, offer: nil, end: a706Ended(.denied, id: "old"))
    sheet.update(begun: nil, offer: nil, end: a706Ended(.expired, id: "old"))
    #expect(sheet.model.row == .waiting && closed == 0)
    // The answer comes: the old end is of another offer.
    sheet.update(begun: a706Begun(), offer: nil, end: a706Ended(.denied, id: "old"))
    #expect(sheet.model.row == .code && closed == 0)
}

@Test func a706_anotherOfferIsAsIfNothingCame() {
    let foreign = a706Offer(asker: a706Phone, id: "offer-2")
    let begun = a706Begun()
    func make(offer: BNPairOfferInfo?, end: BNPairOfferEnded? = nil, seen: Bool = false) -> PairSheetModel {
        PairSheetModel(
            hostName: "home-mac", begun: begun, offer: offer, offerSeen: seen, end: end, now: now, hostOffset: 0, uptime: up + 5,
            askerShownAt: up)
    }
    // No asker, no "Allow", and the same sheet as with no offer at all.
    let own = make(offer: nil)
    #expect(make(offer: foreign) == own)
    #expect(own.row == .code)
    #expect(make(offer: foreign).buttons.allSatisfy { $0.id != .allow && $0.id != .deny })
    // The offer of this sheet was seen, then only another one shows: the code no longer works.
    #expect(make(offer: foreign, seen: true).row == .noLongerWorks)
    // The end of this offer counts, with the offer of another ID next to it; the end of another one does not.
    #expect(make(offer: foreign, end: a706Ended(.expired)).row == .ranOut)
    #expect(make(offer: foreign, end: a706Ended(.denied, id: "offer-2")).row == .code)
    #expect(make(offer: nil, end: a706Ended(.denied, id: "offer-2")).row == .code)
    // The same offer with the asker is the asker row.
    #expect(make(offer: a706Offer(asker: a706Phone)).row == .asker)
}

@MainActor @Test func a706_viewNeverAllowsAnAskerOfAnotherOffer() throws {
    _ = NSApplication.shared
    let clock = A706Clock()
    let sheet = PairSheetView(hostName: "home-mac", clock: { clock.date }, uptime: { clock.uptime })
    var calls: [String] = []
    sheet.onAllow = { calls.append("allow") }
    sheet.update(begun: a706Begun(), offer: a706Offer(asker: a706Phone, id: "offer-2"), end: nil)
    clock.advance(5)
    sheet.update(begun: a706Begun(), offer: a706Offer(asker: a706Phone, id: "offer-2"), end: nil)
    #expect(sheet.model.row == .code)
    #expect(a706Find(sheet, PairSheetID.allow) == nil && a706Find(sheet, PairSheetID.deny) == nil)
    // The offer of the sheet shows its asker later: the wait starts then, not before.
    sheet.update(begun: a706Begun(), offer: a706Offer(asker: a706Phone), end: nil)
    #expect(a706Button(sheet.model, .allow)?.isOn == false)
    a706Click(sheet, PairSheetID.allow)
    #expect(calls.isEmpty)
}

@MainActor @Test func a706_viewRestartsTheWaitForANewAsker() throws {
    _ = NSApplication.shared
    let clock = A706Clock()
    let sheet = PairSheetView(hostName: "home-mac", clock: { clock.date }, uptime: { clock.uptime })
    func asker(_ offerID: String, device: String = "device-phone", connected: Bool = true) -> BNPairOfferInfo {
        var offer = a706Offer(asker: (name: "Marc's iPhone", kind: .phone, machine: "m", connected: connected), id: offerID)
        offer.asker.deviceID = device
        return offer
    }
    func allowIsOn() -> Bool? { a706Button(sheet.model, .allow)?.isOn }
    sheet.update(begun: a706Begun(), offer: asker("offer-1"), end: nil)
    clock.advance(30)
    sheet.update(begun: a706Begun(), offer: asker("offer-1"), end: nil)
    #expect(allowIsOn() == true)
    // Canceled, and a new offer with the same device ID, in one update: the wait starts again.
    sheet.update(begun: a706Begun(id: "offer-2"), offer: asker("offer-2"), end: a706Ended(.canceled))
    #expect(sheet.model.row == .asker && allowIsOn() == false)
    clock.advance(2)
    sheet.update(begun: a706Begun(id: "offer-2"), offer: asker("offer-2"), end: a706Ended(.canceled))
    #expect(allowIsOn() == true)
    // Another device on the same offer.
    sheet.update(begun: a706Begun(id: "offer-2"), offer: asker("offer-2", device: "device-two"), end: nil)
    #expect(allowIsOn() == false)
    clock.advance(2)
    sheet.update(begun: a706Begun(id: "offer-2"), offer: asker("offer-2", device: "device-two"), end: nil)
    #expect(allowIsOn() == true)
    // Not connected, then connected: the wait starts again.
    clock.advance(30)
    sheet.update(begun: a706Begun(id: "offer-2"), offer: asker("offer-2", device: "device-two", connected: false), end: nil)
    #expect(allowIsOn() == false)
    clock.advance(30)
    sheet.update(begun: a706Begun(id: "offer-2"), offer: asker("offer-2", device: "device-two", connected: true), end: nil)
    #expect(allowIsOn() == false)
    clock.advance(1)
    sheet.update(begun: a706Begun(id: "offer-2"), offer: asker("offer-2", device: "device-two", connected: true), end: nil)
    #expect(allowIsOn() == true)
    // The wall clock jumps back an hour: "Allow" stays as it is.
    clock.date = clock.date.addingTimeInterval(-3600)
    sheet.hostOffset = 0
    #expect(allowIsOn() == true)
    // The asker goes (the offer shows no asker), and comes back: the wait starts again.
    sheet.update(begun: a706Begun(id: "offer-2"), offer: a706Offer(id: "offer-2"), end: nil)
    sheet.update(begun: a706Begun(id: "offer-2"), offer: asker("offer-2", device: "device-two"), end: nil)
    #expect(allowIsOn() == false)
}

@MainActor @Test func a706_viewKeepsTheOfferMissingFromANewSnapshot() throws {
    _ = NSApplication.shared
    let sheet = PairSheetView(hostName: "home-mac", clock: { now })
    sheet.update(begun: a706Begun(), offer: a706Offer(), end: nil)
    #expect(sheet.model.row == .code)
    sheet.update(begun: a706Begun(), offer: nil, end: nil)
    #expect(sheet.model.row == .noLongerWorks)
    #expect(a706Text(of: sheet, PairSheetID.title) == "This code no longer works.")
}

@MainActor @Test func a706_theRefreshStopsWhenTheSheetLeavesItsWindow() throws {
    _ = NSApplication.shared
    let sheet = PairSheetView(hostName: "home-mac", clock: { now })
    sheet.update(begun: a706Begun(), offer: a706Offer(), end: nil)
    #expect(sheet.isRefreshScheduled)
    let window = NSWindow(contentRect: sheet.frame, styleMask: [.borderless], backing: .buffered, defer: true)
    window.contentView = sheet
    #expect(sheet.isRefreshScheduled)
    sheet.removeFromSuperview()
    #expect(!sheet.isRefreshScheduled)
    window.contentView = sheet
    #expect(sheet.isRefreshScheduled)
}

@MainActor @Test func a706_textsReadLeftToRight() throws {
    _ = NSApplication.shared
    // A name that starts with Hebrew letters does not turn the sentence around it.
    let hebrew = (name: "\u{5D3}\u{5E0}\u{5D9}\u{5D0}\u{5DC}", kind: BNDeviceKind.phone, machine: "\u{5D3}\u{5E0}", connected: false)
    let sheet = PairSheetView(hostName: "home-mac", clock: { now })
    sheet.update(begun: a706Begun(), offer: a706Offer(asker: hebrew), end: nil)
    func ours() -> [NSTextField] {
        a706All(sheet).compactMap { $0 as? NSTextField }.filter { $0.identifier?.rawValue.hasPrefix("pair.") == true }
    }
    var fields = ours()
    #expect(fields.count == 3)
    for field in fields {
        #expect(field.baseWritingDirection == .leftToRight, "\(field.stringValue)")
        let style = field.attributedStringValue.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        #expect(style?.baseWritingDirection == .leftToRight, "\(field.stringValue)")
    }
    sheet.update(begun: a706Begun(), offer: a706Offer(), end: nil)
    fields = ours()
    #expect(fields.count == 8)
    for field in fields {
        let style = field.attributedStringValue.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        #expect(field.baseWritingDirection == .leftToRight && style?.baseWritingDirection == .leftToRight, "\(field.stringValue)")
    }
}

// MARK: The QR code

@MainActor @Test func a706_qrIsSharpAndDecodes() throws {
    let modules = try #require(PairQR.modules(of: link))
    #expect(modules.dark.count == modules.side * modules.side)
    #expect(modules.dark.contains(true) && modules.dark.contains(false))
    let qr = try #require(PairQRView(link: link))
    #expect(qr.totalModules == modules.side + 8)
    #expect(qr.frame.width == qr.frame.height)
    #expect(qr.frame.width == CGFloat(qr.totalModules * qr.pointsPerModule))
    // Drawn at one and at two pixels for each point, it decodes and every module is a hard block.
    for scale in [CGFloat(1), 2] {
        let png = try Snapshotter.png(of: qr, size: qr.frame.size, scale: scale)
        let picture = try A706Picture(png)
        #expect(try a706DecodeQR(png) == link)
        let cell = Int(scale) * qr.pointsPerModule
        for row in 0..<qr.totalModules {
            for column in 0..<qr.totalModules {
                let inside = (4..<(4 + modules.side)).contains(row) && (4..<(4 + modules.side)).contains(column)
                let expectedDark = inside && modules.dark[(row - 4) * modules.side + (column - 4)]
                for dy in [0, cell - 1] {
                    for dx in [0, cell - 1, cell / 2] {
                        let pixel = picture.pixel(column * cell + dx, row * cell + dy)
                        #expect((pixel.red < 8) == expectedDark && (pixel.red > 247) == !expectedDark, "module \(row),\(column)")
                    }
                }
            }
        }
    }
}

private let a706LongLink =
    "bastion://pair?v=1&host=fd7a:115c:a1e0:ab12:4843:cd96:6258:1234&port=7434&name=home-mac&code=K7QDM2XR9FTP"

@MainActor @Test func a706_qrLevelIsM() throws {
    let qr = try #require(PairQRView(link: link))
    let png = try Snapshotter.png(of: qr, size: qr.frame.size, scale: 2)
    let image = try #require(CIImage(data: png))
    let detector = try #require(CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: nil))
    let feature = try #require(detector.features(in: image).compactMap { $0 as? CIQRCodeFeature }.first)
    #expect(feature.symbolDescriptor?.errorCorrectionLevel == .levelM)
}

/// A long IPv6 link: the code sits on whole points, the address shrinks (to 11 at the least) and is not cut, the code never shrinks.
@MainActor @Test func a706_longAddressShrinksAndTheQRSitsOnWholePoints() throws {
    _ = NSApplication.shared
    let sheet = PairSheetView(hostName: "home-mac", clock: { now })
    sheet.update(begun: a706Begun(link: a706LongLink), offer: a706Offer(), end: nil)
    #expect(sheet.model.row == .code)
    let qr = try #require(a706Find(sheet, PairSheetID.qr) as? PairQRView)
    let place = a706Box(qr, in: sheet)
    #expect(place.minX == place.minX.rounded() && place.minY == place.minY.rounded(), "the code is at \(place)")
    #expect(abs(place.midX - sheet.bounds.width / 2) <= 1)
    let png = try Snapshotter.png(of: sheet, size: NSSize(width: sheet.frame.width, height: ceil(sheet.frame.height)))
    #expect(try a706DecodeQR(png) == a706LongLink)

    let host = try #require(a706Find(sheet, PairSheetID.fieldValue(0)) as? NSTextField)
    let codeValue = try #require(a706Find(sheet, PairSheetID.fieldValue(1)) as? NSTextField)
    func size(_ field: NSTextField) -> CGFloat? { (field.attributedStringValue.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize }
    let hostSize = try #require(size(host))
    #expect(hostSize >= 11 && hostSize < 15, "the address is \(hostSize) points")
    #expect(size(codeValue) == 15)
    #expect(host.stringValue == "fd7a:115c:a1e0:ab12:4843:cd96:6258:1234:7434" || host.stringValue.hasPrefix("fd7a:"))
    // Not cut: the value is as wide as its text, and inside the padding.
    #expect(host.frame.width >= ceil(host.attributedStringValue.size().width))
    #expect(a706Box(host, in: sheet).maxX <= sheet.bounds.width - Theme.Sheet.padding + 0.5)
    a706CheckLayout(sheet)
    // A short address keeps 15.
    sheet.update(begun: a706Begun(), offer: a706Offer(), end: nil)
    let short = try #require(a706Find(sheet, PairSheetID.fieldValue(0)) as? NSTextField)
    #expect(size(short) == 15)
}

// MARK: Pictures

private struct A706Pixel { var red: Int, green: Int, blue: Int }

/// The pixels of a PNG, read as bytes in the color space of the picture.
private struct A706Picture {
    let bitmap: NSBitmapImageRep

    init(_ png: Data) throws {
        guard let bitmap = NSBitmapImageRep(data: png) else { throw Snapshotter.Failed() }
        self.bitmap = bitmap
    }

    var width: Int { bitmap.pixelsWide }
    var height: Int { bitmap.pixelsHigh }

    func pixel(_ x: Int, _ y: Int) -> A706Pixel {
        var raw = [Int](repeating: 0, count: bitmap.samplesPerPixel)
        bitmap.getPixel(&raw, atX: x, y: y)
        return A706Pixel(red: raw[0], green: raw.count > 1 ? raw[1] : raw[0], blue: raw.count > 2 ? raw[2] : raw[0])
    }

    /// The share of pixels within `tolerance` of `color`, and how many.
    func count(of color: NSColor, tolerance: Int = 3) -> Int {
        guard let rgb = color.usingColorSpace(.sRGB) else { return 0 }
        let want = (Int((rgb.redComponent * 255).rounded()), Int((rgb.greenComponent * 255).rounded()), Int((rgb.blueComponent * 255).rounded()))
        var found = 0
        for y in 0..<height {
            for x in 0..<width {
                let p = pixel(x, y)
                if abs(p.red - want.0) <= tolerance, abs(p.green - want.1) <= tolerance, abs(p.blue - want.2) <= tolerance { found += 1 }
            }
        }
        return found
    }
}

private func a706DecodeQR(_ png: Data) throws -> String? {
    guard let image = CIImage(data: png), let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: nil) else {
        throw Snapshotter.Failed()
    }
    return detector.features(in: image).compactMap { ($0 as? CIQRCodeFeature)?.messageString }.first
}

/// The frame of `child` in the sheet, in points from the top left.
@MainActor
private func a706Box(_ child: NSView, in sheet: NSView) -> NSRect {
    // The alignment rect: a label draws its text 2 points inside its frame.
    let frame = child.convert(child.alignmentRect(forFrame: child.bounds), to: sheet)
    return NSRect(x: frame.minX, y: sheet.bounds.height - frame.maxY, width: frame.width, height: frame.height)
}

/// Nothing is cut, nothing overlaps, and 24 points are free inside the sheet.
@MainActor
private func a706CheckLayout(_ sheet: PairSheetView) {
    let pad = Theme.Sheet.padding
    let parts = sheet.subviews.flatMap { $0.subviews }.filter { !($0 is NSStackView && $0.subviews.isEmpty) }
    var boxes = parts.map { a706Box($0, in: sheet) }.filter { $0.height > 0 }
    #expect(!boxes.isEmpty)
    boxes.sort { $0.minY < $1.minY }
    for (index, frame) in boxes.enumerated() {
        #expect(frame.minX >= pad - 0.5 && frame.maxX <= sheet.bounds.width - pad + 0.5, "outside the padding: \(frame)")
        #expect(frame.minY >= pad - 0.5 && frame.maxY <= sheet.bounds.height - pad + 0.5, "outside the padding: \(frame)")
        if index > 0 { #expect(frame.minY >= boxes[index - 1].maxY - 0.5, "overlap: \(boxes[index - 1]) and \(frame)") }
    }
    // Every label holds all its text: its height is that of its wrapped text.
    for field in a706All(sheet).compactMap({ $0 as? NSTextField }) {
        let want = field.attributedStringValue.boundingRect(
            with: NSSize(width: field.frame.width, height: 10_000), options: [.usesLineFragmentOrigin, .usesFontLeading])
        #expect(field.frame.height >= ceil(want.height) - 1, "a text is cut: \(field.stringValue)")
    }
}

@MainActor
private func a706Picture(_ sheet: PairSheetView, state: String) throws -> (Data, A706Picture) {
    let size = NSSize(width: sheet.frame.width, height: ceil(sheet.frame.height))
    let png = try Snapshotter.png(of: sheet, size: size)
    try png.write(to: shotsDir.appendingPathComponent("a706-\(state).png"))
    return (png, try A706Picture(png))
}

/// A picture that is not blank and holds the colors of the theme.
@MainActor
private func a706CheckTheme(_ shot: A706Picture, buttonsAt points: [NSPoint], png: Data) {
    #expect(shot.count(of: Theme.Color.surface) > shot.width * shot.height / 2, "the sheet is not drawn on `surface`")
    #expect(shot.count(of: Theme.Color.text, tolerance: 12) > 20, "no text in `text`")
    #expect(shot.count(of: Theme.Color.body, tolerance: 12) > 20, "no text in `body`")
    for point in points {
        let color = Snapshotter.color(in: png, at: point)
        let raised = Theme.Color.raised.usingColorSpace(.sRGB)
        #expect(
            color != nil && abs((color?.redComponent ?? 0) - (raised?.redComponent ?? 1)) < 0.02, "a button is not on `raised` at \(point)")
    }
}

/// The box in points (from the top left) of the pixels in `area` that are not
/// the color of the sheet, or `nil` when there are none.
private func a706Ink(_ shot: A706Picture, in area: NSRect, scale: CGFloat = 2) -> NSRect? {
    let background = Theme.Color.surface.usingColorSpace(.sRGB)
    let want = (
        Int(((background?.redComponent ?? 0) * 255).rounded()), Int(((background?.greenComponent ?? 0) * 255).rounded()),
        Int(((background?.blueComponent ?? 0) * 255).rounded())
    )
    var box: (minX: Int, minY: Int, maxX: Int, maxY: Int)?
    let x0 = max(0, Int(area.minX * scale)), x1 = min(shot.width, Int(area.maxX * scale))
    let y0 = max(0, Int(area.minY * scale)), y1 = min(shot.height, Int(area.maxY * scale))
    guard x0 < x1, y0 < y1 else { return nil }
    for y in y0..<y1 {
        for x in x0..<x1 {
            let p = shot.pixel(x, y)
            if abs(p.red - want.0) > 6 || abs(p.green - want.1) > 6 || abs(p.blue - want.2) > 6 {
                box = (min(box?.minX ?? x, x), min(box?.minY ?? y, y), max(box?.maxX ?? x, x), max(box?.maxY ?? y, y))
            }
        }
    }
    guard let box else { return nil }
    return NSRect(
        x: CGFloat(box.minX) / scale, y: CGFloat(box.minY) / scale, width: CGFloat(box.maxX - box.minX + 1) / scale,
        height: CGFloat(box.maxY - box.minY + 1) / scale)
}

@MainActor @Test func a706_pictureCode() throws {
    _ = NSApplication.shared
    let sheet = PairSheetView(hostName: "home-mac", clock: { now })
    sheet.update(begun: a706Begun(), offer: a706Offer(), end: nil)
    #expect(a706Text(of: sheet, PairSheetID.line(2)) == "This code works once, for 10 more minutes.")
    let (png, shot) = try a706Picture(sheet, state: "code")
    a706CheckLayout(sheet)
    try a706CheckFieldRows(sheet, shot: shot)
    let cancel = try #require(a706Find(sheet, PairSheetID.cancel))
    let frame = a706Box(cancel, in: sheet)
    // The button is at the right, 24 points from the edge and from the bottom.
    #expect(abs(frame.maxX - (sheet.bounds.width - Theme.Sheet.padding)) < 1 && abs(frame.maxY - (sheet.bounds.height - Theme.Sheet.padding)) < 1)
    a706CheckTheme(shot, buttonsAt: [NSPoint(x: frame.minX + 3, y: frame.midY)], png: png)
    // The QR code is square, centered, and decodes to the link, with a quiet margin of four modules.
    let qr = try #require(a706Find(sheet, PairSheetID.qr) as? PairQRView)
    let place = a706Box(qr, in: sheet)
    #expect(place.width == place.height)
    #expect(abs(place.midX - sheet.bounds.width / 2) < 1)
    #expect(try a706DecodeQR(png) == link)
    let margin = CGFloat(4 * qr.pointsPerModule)
    for step in stride(from: 0.0, to: Double(margin), by: 1) {
        for edge in [place.minX + step, place.maxX - 1 - step] {
            let color = Snapshotter.color(in: png, at: NSPoint(x: edge, y: place.midY))
            #expect((color?.redComponent ?? 0) > 0.98, "the quiet margin is not white")
        }
    }
    // The code is drawn in `text` and the sheet holds white for the QR code.
    #expect(shot.count(of: NSColor.white, tolerance: 1) > Int(place.width * place.height))
}

/// The rows "Host" and "Code": the words in a column of their own, left
/// aligned; each value on one line, monospaced, not cut; 6 between the rows
/// and 12 between a word and its value. The same numbers are measured on
/// the pixels of the picture.
@MainActor
private func a706CheckFieldRows(_ sheet: PairSheetView, shot: A706Picture) throws {
    let words = try (0..<2).map { a706Box(try #require(a706Find(sheet, PairSheetID.fieldWord($0))), in: sheet) }
    let valueFields = try (0..<2).map { try #require(a706Find(sheet, PairSheetID.fieldValue($0)) as? NSTextField) }
    let values = valueFields.map { a706Box($0, in: sheet) }
    let wordFields = try (0..<2).map { try #require(a706Find(sheet, PairSheetID.fieldWord($0)) as? NSTextField) }
    #expect(wordFields.map(\.stringValue) == ["Host", "Code"])
    #expect(valueFields.map(\.stringValue) == ["100.64.0.1", grouped])

    // Left aligned columns, 12 between the longest word and the values.
    #expect(abs(words[0].minX - words[1].minX) < 0.5 && abs(values[0].minX - values[1].minX) < 0.5)
    #expect(abs(words[0].minX - Theme.Sheet.padding) < 0.5)
    #expect(abs(values[0].minX - (words.map(\.maxX).max() ?? 0) - Theme.Sheet.gap) < 0.5)
    // 6 between the two rows (the row is as high as its value).
    #expect(abs(values[1].minY - values[0].maxY - 6) < 0.5, "rows are \(values[1].minY - values[0].maxY) apart")
    // Each value: one line, 15 semibold monospaced in `text`, never cut.
    for field in valueFields {
        #expect(field.maximumNumberOfLines == 1 && field.lineBreakMode == .byClipping)
        let font = field.attributedStringValue.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        #expect(font?.pointSize == 15 && font?.isFixedPitch == true)
        #expect(field.attributedStringValue.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == Theme.Color.text)
        let want = field.attributedStringValue.size()
        #expect(field.frame.width >= ceil(want.width) && field.frame.height < want.height * 1.6, "a value is cut or wraps")
    }
    for field in wordFields {
        let font = field.attributedStringValue.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        #expect(font?.pointSize == 12 && font?.isFixedPitch == false)
        #expect(field.attributedStringValue.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == Theme.Color.mute)
    }
    // The pixels: each value's ink is inside its box and inside the padding, and the rows do not touch.
    let inks = try values.map { try #require(a706Ink(shot, in: $0.insetBy(dx: -3, dy: -3).intersection(NSRect(x: 0, y: 0, width: sheet.bounds.width, height: sheet.bounds.height)))) }
    for (ink, box) in zip(inks, values) {
        #expect(ink.minX >= box.minX - 1 && ink.maxX <= box.maxX + 1, "ink \(ink) leaves \(box)")
        #expect(ink.maxX <= sheet.bounds.width - Theme.Sheet.padding)
    }
    #expect(inks[0].maxY < inks[1].minY)
}

@MainActor @Test func a706_pictureAsker() throws {
    _ = NSApplication.shared
    let clock = A706Clock()
    let sheet = PairSheetView(hostName: "home-mac", clock: { clock.date }, uptime: { clock.uptime })
    sheet.update(begun: a706Begun(), offer: a706Offer(asker: (name: "Marc's iPhone", kind: .phone, machine: "marcs-iphone", connected: false)), end: nil)
    clock.advance(5)
    sheet.update(begun: a706Begun(), offer: a706Offer(asker: (name: "Marc's iPhone", kind: .phone, machine: "marcs-iphone", connected: false)), end: nil)
    let (png, shot) = try a706Picture(sheet, state: "asker")
    a706CheckLayout(sheet)
    let deny = a706Box(try #require(a706Find(sheet, PairSheetID.deny)), in: sheet)
    let allow = a706Box(try #require(a706Find(sheet, PairSheetID.allow)), in: sheet)
    #expect(deny.maxX < allow.minX && abs(allow.maxX - (sheet.bounds.width - Theme.Sheet.padding)) < 1)
    a706CheckTheme(shot, buttonsAt: [NSPoint(x: deny.minX + 3, y: deny.midY), NSPoint(x: allow.minX + 3, y: allow.midY)], png: png)
    // The line "not connected now" is a notice: `amber`, not `del`.
    #expect(shot.count(of: Theme.Color.amber, tolerance: 12) > 20)
    #expect(shot.count(of: Theme.Color.del, tolerance: 12) == 0)
}

@MainActor @Test func a706_pictureEnded() throws {
    _ = NSApplication.shared
    let sheet = PairSheetView(hostName: "home-mac", clock: { now })
    sheet.update(begun: a706Begun(), offer: a706Offer(), end: a706Ended(.contested))
    let (png, shot) = try a706Picture(sheet, state: "ended")
    a706CheckLayout(sheet)
    let again = a706Box(try #require(a706Find(sheet, PairSheetID.showNewCode)), in: sheet)
    #expect(abs(again.maxX - (sheet.bounds.width - Theme.Sheet.padding)) < 1)
    a706CheckTheme(shot, buttonsAt: [NSPoint(x: again.minX + 3, y: again.midY)], png: png)
    #expect(a706Find(sheet, PairSheetID.qr) == nil)
}

// MARK: The menu item

@MainActor @Test func a706_menuItemAddAPhone() throws {
    _ = NSApplication.shared
    let home = HostRecord(
        id: "rec-home", name: "Home Mac", shortName: "Home", colorHex: "#4f8cff", endpoint: .webSocket(url: try #require(URL(string: "ws://home-mac:7433/v1/socket"))),
        deviceID: "d1")
    let local = HostRecord(
        id: "rec-local", name: "This Mac", shortName: "Local", colorHex: "#60a5fa", endpoint: .local(socketPath: "/tmp/bastion.sock"), deviceID: "d2")
    var picked: [String] = []

    let on = HostChipMenu.addPhoneItem(to: nil, host: home, isApprover: true) { picked.append($0.id) }
    let item = try #require(on.items.first)
    #expect(item.title == "Add a phone…" && item.identifier?.rawValue == HostChipMenuID.addPhone && item.isEnabled)
    on.performActionForItem(at: 0)
    #expect(picked == ["rec-home"])

    #expect(item.toolTip == nil)
    let off = HostChipMenu.addPhoneItem(to: nil, host: home, isApprover: false) { picked.append($0.id) }
    #expect(off.items.first?.isEnabled == false)
    // One text for both causes: no connection, or no approver.
    #expect(off.items.first?.toolTip == "Connect to Home Mac to add a phone.")

    // The Local engine: on, and it opens the text that explains.
    let explains = HostChipMenu.addPhoneItem(to: nil, host: local, isApprover: false) { picked.append($0.id) }
    #expect(explains.items.first?.isEnabled == true && explains.items.first?.toolTip == nil)
    explains.performActionForItem(at: 0)
    #expect(picked == ["rec-home", "rec-local"])

    // After the items of a menu: a separator first.
    let joined = HostChipMenu.addPhoneItem(to: on, host: home, isApprover: true) { _ in }
    #expect(joined.items.count == 3 && joined.items[1].isSeparatorItem)
}
