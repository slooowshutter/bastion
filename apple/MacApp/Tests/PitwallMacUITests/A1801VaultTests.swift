import AppKit
import PitwallKit
import SwiftUI
import Testing

@testable import PitwallMacUI

// Tests of card A1801 (CONTRACTS-18.md 6.1): Settings → Vault. Two hosts in
// memory, This Mac and Home Mac, each with an engine that answers the
// Vault's and X's commands as 2.2, 3.2 and 3.3 say (a value masked by the
// rule of 2.2, a new Client ID signing X out, one pending sign-in whose
// state must come back); a test may hold the answers, to send them late or
// for a host the page no longer shows. The sign-in goes through a real
// catcher on a port of the system's choice and its path `/x/callback`; the
// browser is the test, which follows X's redirect. Nothing reaches a real
// host, X, or a browser. The pictures are in /tmp/a1801-shots/.

private let a1801Shots = URL(fileURLWithPath: "/tmp/a1801-shots", isDirectory: true)

/// 14:23 on 25 November 2026, in the Mac's own zone: the last sync was at 14:02 the same day.
@MainActor
private let a1801Now = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 25, hour: 14, minute: 23)) ?? Date()
@MainActor
private let a1801LastSync = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 25, hour: 14, minute: 2)) ?? Date()

/// Values typed in the tests: none must ever show in what the page draws.
private let a1801ClientID = "WjNSaGJtUk1VVjlZY2pGVWQwVTZNVHBqYVE"
private let a1801ElevenLabs = "sk_6f0e2d41b9a7c35e88d1407c1e"
private let a1801Mapbox = "pk.eyJ1IjoiYmFzdGlvbiIsImEiOiJjbHgifQ.Hq8x"

// MARK: - An engine in memory

/// The Vault and the account on X of one host, answering as CONTRACTS-18.md says.
@MainActor
private final class A1801Engine {
    struct Key {
        let id: String
        var name: String
        var value: String
    }

    var clientID = ""
    var elevenLabs = ""
    var keys: [Key] = []
    var account = PWXAccount()
    /// The `state` of the pending sign-in.
    var pending: String?
    var begins = 0
    /// The words every change is refused with: a device that is not an approver ("Do this from Bastion on a Mac.").
    var refusal: String?
    /// A refusal of `list_vault` and `read_x_account`: an engine older than the Vault.
    var listRefusal: String?
    /// The address `begin_x_login` gives instead of X's: a host that is not right.
    var authorizeAddress: String?

    /// 2.2: empty when not set; else the first 4 characters (3 when it has fewer than 12), "••••", the last 4; with 8
    /// characters or fewer, "••••" only.
    static func masked(_ value: String) -> String {
        guard !value.isEmpty else { return "" }
        let characters = Array(value)
        guard characters.count > 8 else { return "••••" }
        return String(characters.prefix(characters.count < 12 ? 3 : 4)) + "••••" + String(characters.suffix(4))
    }

    var vault: PWVault {
        func key(_ id: String, _ name: String, _ use: String, _ value: String, builtin: Bool) -> PWVaultKey {
            var key = PWVaultKey()
            key.keyID = id
            key.name = name
            key.use = use
            key.masked = Self.masked(value)
            key.setMs = value.isEmpty ? 0 : 1_795_000_000_000
            key.builtin = builtin
            return key
        }
        var vault = PWVault()
        vault.keys =
            [
                key("x_client_id", "X", "Bookmarks from X", clientID, builtin: true),
                key("elevenlabs", "ElevenLabs", "Talk, the voice agent", elevenLabs, builtin: true),
            ] + keys.map { key($0.id, $0.name, "Added by you", $0.value, builtin: false) }
        return vault
    }

    private func signOut() {
        let posts = account.postCount
        account = PWXAccount()
        account.postCount = posts
        account.clientIDSet = !clientID.isEmpty
    }

    private static func failure(_ text: String) -> DashboardCommands.Answer { .failure(DashboardCommandFailure(text)) }

    func answer(_ command: PWCommand.OneOf_Body) -> DashboardCommands.Answer {
        switch command {
        case .listVault:
            if let listRefusal { return Self.failure(listRefusal) }
            return .success(.vault(vault))
        case .readXAccount:
            if let listRefusal { return Self.failure(listRefusal) }
            account.clientIDSet = !clientID.isEmpty
            return .success(.xAccount(account))
        case .setVaultKey(let set):
            if let refusal { return Self.failure(refusal) }
            let value = set.value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { return Self.failure("This key is empty.") }
            guard value.utf8.count <= Limits.vaultValueMaxBytes else { return Self.failure("This key is too long.") }
            switch set.keyID {
            case "x_client_id":
                if value != clientID { signOut() }
                clientID = value
                account.clientIDSet = true
            case "elevenlabs":
                elevenLabs = value
            case "":
                let name = set.name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty, name.utf8.count <= Limits.vaultNameMaxBytes else { return Self.failure("Give the key a name.") }
                guard !keys.contains(where: { $0.name.lowercased() == name.lowercased() }) else {
                    return Self.failure("A key with this name is in the Vault.")
                }
                keys.append(Key(id: "7f3c2a10-5b4e-4d8f-9c61-\(String(format: "%012d", keys.count + 1))", name: name, value: value))
            default:
                guard let at = keys.firstIndex(where: { $0.id == set.keyID }) else { return Self.failure("This key is not in the Vault.") }
                keys[at].value = value
            }
            return .success(.vault(vault))
        case .removeVaultKey(let remove):
            if let refusal { return Self.failure(refusal) }
            switch remove.keyID {
            case "x_client_id":
                clientID = ""
                signOut()
            case "elevenlabs":
                elevenLabs = ""
            default:
                guard let at = keys.firstIndex(where: { $0.id == remove.keyID }) else { return Self.failure("This key is not in the Vault.") }
                keys.remove(at: at)
            }
            return .success(.vault(vault))
        case .beginXLogin(let begin):
            if let refusal { return Self.failure(refusal) }
            guard !clientID.isEmpty else { return Self.failure("Paste the Client ID of your X app in the Vault first.") }
            guard begin.redirectPort == UInt32(Limits.xLoginPort) else { return Self.failure("The redirect port must be 47615.") }
            begins += 1
            let state = "c3RhdGUtb2YtdGhlLXNpZ24taW4-\(begins)"
            pending = state
            var login = PWXLogin()
            login.redirectUri = "http://127.0.0.1:\(begin.redirectPort)/x/callback"
            let redirect = login.redirectUri.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
            login.authorizeURL =
                "https://x.com/i/oauth2/authorize?response_type=code&client_id=\(clientID)&redirect_uri=\(redirect)"
                + "&scope=tweet.read%20users.read%20bookmark.read%20offline.access&state=\(state)"
                + "&code_challenge=E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM&code_challenge_method=S256"
            if let authorizeAddress { login.authorizeURL = authorizeAddress }
            return .success(.xLogin(login))
        case .finishXLogin(let finish):
            if let refusal { return Self.failure(refusal) }
            defer { pending = nil }
            guard let pending, finish.state == pending else { return Self.failure("This sign-in is too old. Sign in again.") }
            guard finish.code == "good-code" else { return Self.failure("X said: Value passed for the authorization code was invalid.") }
            account = a1801SignedIn(lastSyncMs: 0)
            return .success(.xAccount(account))
        case .signOutX:
            if let refusal { return Self.failure(refusal) }
            signOut()
            return .success(.xAccount(account))
        default:
            return Self.failure("the command has no body")
        }
    }
}

/// The account of a sign-in: Jordan Lee, @jordan_builds, synced at 14:02 when `lastSyncMs` is not 0.
@MainActor
private func a1801SignedIn(lastSyncMs: Int64 = Int64(a1801LastSync.timeIntervalSince1970 * 1000), problem: String = "") -> PWXAccount {
    var account = PWXAccount()
    account.clientIDSet = true
    account.signedIn = true
    account.userID = "1849201736152338432"
    account.username = "jordan_builds"
    account.name = "Jordan Lee"
    account.profileImageURL = "https://pbs.twimg.com/profile_images/1849201736/jordan_normal.jpg"
    account.verified = true
    account.lastSyncMs = lastSyncMs
    account.lastSyncNew = 2
    account.lastSyncReads = 3
    account.problem = problem
    account.postCount = 214
    return account
}

/// Two hosts in memory: each command is answered at once by its host's engine, unless the test holds them.
@MainActor
private final class A1801Hosts {
    struct Sent {
        let hostID: String
        let command: PWCommand.OneOf_Body
        let done: @MainActor (DashboardCommands.Answer) -> Void
    }

    var sent: [Sent] = []
    var hosts = [VaultHost(id: "local", name: "This Mac", isReady: true), VaultHost(id: "home", name: "Home Mac", isReady: true)]
    var current: String? = "home"
    let engines = ["local": A1801Engine(), "home": A1801Engine()]
    /// True: commands wait in `sent` until the test answers them.
    var holding = false

    var home: A1801Engine { engines["home"] ?? A1801Engine() }
    var local: A1801Engine { engines["local"] ?? A1801Engine() }

    var source: VaultSource {
        VaultSource(
            hosts: { [weak self] in self?.hosts ?? [] },
            current: { [weak self] in self?.current },
            send: { [weak self] hostID, command, done in
                guard let self else { return }
                self.sent.append(Sent(hostID: hostID, command: command, done: done))
                if !self.holding, let engine = self.engines[hostID] { done(engine.answer(command)) }
            })
    }

    /// The commands of one kind, with their host, in the order they were sent.
    func commands<T>(_ pick: (PWCommand.OneOf_Body) -> T?) -> [(hostID: String, value: T)] {
        sent.compactMap { sent in pick(sent.command).map { (sent.hostID, $0) } }
    }

    /// Answers the command sent at `index` as its host's engine does now.
    func release(_ index: Int) {
        let sent = sent[index]
        sent.done(engines[sent.hostID]?.answer(sent.command) ?? .failure(DashboardCommandFailure("no host")))
    }

    func sets() -> [(hostID: String, value: PWSetVaultKey)] { commands { if case .setVaultKey(let set) = $0 { set } else { nil } } }
    func removes() -> [(hostID: String, value: PWRemoveVaultKey)] { commands { if case .removeVaultKey(let remove) = $0 { remove } else { nil } } }
    func begins() -> [(hostID: String, value: PWBeginXLogin)] { commands { if case .beginXLogin(let begin) = $0 { begin } else { nil } } }
    func finishes() -> [(hostID: String, value: PWFinishXLogin)] { commands { if case .finishXLogin(let finish) = $0 { finish } else { nil } } }
}

@MainActor
private final class A1801Kept<Value> {
    var values: [Value] = []
}

/// A photo of the account: a round face of two colors with an initial, as X's 48 × 48 `_normal` photo.
@MainActor
private let a1801Photo: Data = {
    let size = 96
    guard
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
    else { return Data() }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let rect = NSRect(x: 0, y: 0, width: size, height: size)
    NSGradient(starting: NSColor(srgbRed: 0.98, green: 0.62, blue: 0.36, alpha: 1), ending: NSColor(srgbRed: 0.55, green: 0.32, blue: 0.86, alpha: 1))?
        .draw(in: rect, angle: 60)
    let letter = NSAttributedString(
        string: "J", attributes: [.font: NSFont.systemFont(ofSize: 46, weight: .semibold), .foregroundColor: NSColor(white: 1, alpha: 0.95)])
    let box = letter.size()
    letter.draw(at: NSPoint(x: (CGFloat(size) - box.width) / 2, y: (CGFloat(size) - box.height) / 2))
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:]) ?? Data()
}()

/// How long a catcher of these tests waits: a whole run of the MacApp suite has held the main thread for ten minutes
/// and more, past the app's `X_LOGIN_WAIT`, which would close a catcher in the middle of a test.
private let a1801CatcherWait: TimeInterval = 3_600

/// A feed on the two hosts, with the test's clock, browser, pasteboard and photo; its catcher cannot listen unless a
/// test gives one.
@MainActor
private final class A1801Bench {
    let hosts = A1801Hosts()
    let feed: VaultFeed
    let opened = A1801Kept<URL>()
    let copied = A1801Kept<String>()

    init() {
        feed = VaultFeed(source: hosts.source)
        feed.now = { a1801Now }
        let (opened, copied) = (opened, copied)
        feed.actions = VaultActions(
            open: { opened.values.append($0) }, copy: { copied.values.append($0) }, catcher: { OAuthCatcher(wait: a1801CatcherWait) },
            listen: { _ in throw OAuthCatcherError.listen("a test with no catcher") }, photo: { _ in a1801Photo })
    }

    /// The page shows Home Mac's Vault.
    func shown() {
        feed.appeared()
        #expect(feed.facts.phase == .shown && feed.facts.hostID == "home")
    }

    func row(_ id: String) -> VaultRow? { feed.facts.row(id) }

    /// Waits until X's page opened `count` times in all; a sign-in that ends with an error first fails the test then,
    /// with its words, never after the whole wait.
    func pageOpens(_ count: Int = 1) async throws {
        let (opened, feed) = (opened, feed)
        try await waitUntil("X's page opens (\(count))", seconds: 60) { opened.values.count >= count || feed.facts.accountError != nil }
        #expect(feed.facts.accountError == nil && opened.values.count == count, "the sign-in ended: \(feed.facts.accountError ?? "")")
    }

    /// The keys of the owner on Home Mac, set as the engine keeps them.
    func fill() {
        hosts.home.clientID = a1801ClientID
        hosts.home.elevenLabs = a1801ElevenLabs
        hosts.home.keys = [
            .init(id: "0b7c4d2e-1111-4a8b-9c3d-000000000001", name: "OpenRouter", value: "sk-or-v1-4c8e7a12d9b0f3e6a1c591ab"),
            .init(id: "0b7c4d2e-1111-4a8b-9c3d-000000000002", name: "GitHub", value: "github_pat_11ABCDEFG0Q2mZ"),
            .init(id: "0b7c4d2e-1111-4a8b-9c3d-000000000003", name: "Vercel", value: "vck_8J2mL0pHq8x"),
            .init(id: "0b7c4d2e-1111-4a8b-9c3d-000000000004", name: "Supabase", value: "sbp_2f9a7c3e1b5d0d4e"),
        ]
        hosts.home.account = a1801SignedIn()
    }
}

// MARK: - The page in the window

@MainActor @Test func a1801_thePageIsAfterAgentsWithTheKeyAndTheSearchFindsItsRows() throws {
    let all = Array(SettingsPage.groups.joined()).map(\.id)
    let agents = try #require(all.firstIndex(of: .agents))
    #expect(all[agents + 1] == .vault)
    #expect(SettingsPage.vault.isBuilt && SettingsPage.vault.label == "Vault" && SettingsPage.vault.glyph == .key && SettingsPage.vault.category == "Vault")
    // Each mark draws inside its square of 24.
    for mark in [VaultMark.x, .elevenLabs, .key, .plus] {
        let bounds = mark.path(in: CGRect(x: 0, y: 0, width: 24, height: 24)).boundingRect
        #expect(bounds.minX >= 0 && bounds.minY >= 0 && bounds.maxX <= 24 && bounds.maxY <= 24 && bounds.width >= 10, "\(mark)")
    }

    let bench = A1801Bench()
    bench.fill()
    let window = try A1801Window(theme: "graphite", feed: bench.feed)
    defer { window.finish() }
    let model = window.model
    #expect(model.sidebar.joined().map(\.id).contains(.vault) && model.current.id == .vault)
    model.query = "client id"
    #expect(model.results?.first { $0.page.id == .vault }?.rows.map(\.id) == [VaultPageRows.key("x_client_id")])
    model.query = "voice"
    #expect(model.results?.first { $0.page.id == .vault }?.rows.map(\.label) == ["ElevenLabs"])
    // The owner's keys of the host shown, by their names.
    model.query = "openrouter"
    #expect(model.results?.first { $0.page.id == .vault }?.rows.map(\.label) == ["OpenRouter"])
    try window.shot("a1801-search-openrouter-graphite.png")
    model.query = "new key"
    #expect(model.results?.first { $0.page.id == .vault }?.rows.map(\.id) == [VaultPageRows.add])
    model.query = ""
}

// MARK: - The rows

@MainActor @Test func a1801_eachRowInEachStateNotSetSetAndReplaced() throws {
    let bench = A1801Bench()
    bench.shown()
    // Nothing set: X and ElevenLabs show their fields, X's says "Client ID"; no key of the owner's; no sign-in yet.
    let facts = bench.feed.facts
    #expect(facts.builtins.map(\.id) == ["x_client_id", "elevenlabs"] && facts.keys.isEmpty)
    let x = try #require(bench.row("x_client_id"))
    #expect(x.name == "X" && x.use == "Bookmarks from X" && x.mark == .x && !x.isSet && x.editing && x.placeholder == "Client ID")
    let voice = try #require(bench.row("elevenlabs"))
    #expect(voice.name == "ElevenLabs" && voice.use == "Talk, the voice agent" && voice.mark == .elevenLabs && voice.editing)
    #expect(voice.placeholder == "Paste the key" && !voice.focusesField)
    #expect(facts.account == .noClientID && facts.accountError == nil)
    #expect(bench.hosts.commands { if case .listVault = $0 { true } else { nil } }.map(\.hostID) == ["home"])

    // Set: the masked value, Replace and Remove; the field is gone.
    bench.feed.type("  \(a1801ElevenLabs)\n", row: "elevenlabs", hostID: "home")
    bench.feed.save("elevenlabs", hostID: "home")
    let saved = try #require(bench.row("elevenlabs"))
    #expect(saved.isSet && !saved.editing && saved.masked == "sk_6••••7c1e" && saved.busy == nil && saved.error == nil)
    // Replace: an empty field that takes the keyboard; Cancel puts the masked value back, with nothing sent.
    bench.feed.replace("elevenlabs", hostID: "home")
    #expect(bench.row("elevenlabs")?.editing == true && bench.row("elevenlabs")?.focusesField == true && bench.feed.draft("elevenlabs").isEmpty)
    bench.feed.type("sk_typed_then_cancelled_0000", row: "elevenlabs", hostID: "home")
    bench.feed.cancelEdit("elevenlabs", hostID: "home")
    #expect(bench.row("elevenlabs")?.editing == false && bench.feed.draft("elevenlabs").isEmpty)
    #expect(bench.hosts.sets().count == 1)
    // A key of the owner's: its name, "Added by you", its masked value.
    bench.hosts.home.keys = [.init(id: "0b7c4d2e-1111-4a8b-9c3d-000000000001", name: "OpenRouter", value: "sk-or-v1-4c8e7a12d9b0f3e6a1c591ab")]
    bench.feed.appeared()
    let own = try #require(bench.feed.facts.keys.first)
    #expect(own.name == "OpenRouter" && own.use == "Added by you" && own.mark == .key && own.masked == "sk-o••••91ab" && !own.builtin)
}

@MainActor @Test func a1801_theMaskedTextIsTheEnginesOwn() throws {
    let bench = A1801Bench()
    bench.fill()
    bench.shown()
    // As the engine sends it, character for character: the page never masks again, nor adds to it.
    let sent = bench.hosts.home.vault.keys
    let shown = bench.feed.facts.builtins + bench.feed.facts.keys
    #expect(shown.map(\.id) == sent.map(\.keyID) && shown.map(\.masked) == sent.map(\.masked))
    #expect(shown.map(\.masked) == ["WjNS••••qYVE", "sk_6••••7c1e", "sk-o••••91ab", "gith••••Q2mZ", "vck_••••Hq8x", "sbp_••••0d4e"])
    // Whatever the engine sends shows as it is: a mask of another shape too.
    var odd = bench.hosts.home.vault
    odd.keys[1].masked = "••••"
    bench.hosts.holding = true
    bench.feed.appeared()
    let list = try #require(bench.hosts.sent.lastIndex { if case .listVault = $0.command { true } else { false } })
    bench.hosts.sent[list].done(.success(.vault(odd)))
    #expect(bench.row("elevenlabs")?.masked == "••••" && bench.row("elevenlabs")?.isSet == true)
    bench.hosts.holding = false
    // A value typed is never in what the page draws, and is not kept once sent.
    bench.feed.replace("elevenlabs", hostID: "home")
    bench.feed.type("sk_never_shown_9f8e7d6c5b4a", row: "elevenlabs", hostID: "home")
    #expect(!String(describing: bench.feed.facts).contains("sk_never_shown"))
    bench.feed.save("elevenlabs", hostID: "home")
    #expect(bench.feed.drafts.isEmpty && !String(describing: bench.feed.facts).contains("sk_never_shown"))
    #expect(bench.hosts.sets().last?.value.value == "sk_never_shown_9f8e7d6c5b4a")
}

@MainActor @Test func a1801_theAccountOnXInEachState() async throws {
    let bench = A1801Bench()
    // No Client ID: nothing to sign in with.
    bench.shown()
    #expect(bench.feed.facts.account == .noClientID)
    bench.feed.signIn(hostID: "home")
    #expect(bench.hosts.begins().isEmpty && bench.feed.facts.account == .noClientID)
    // A Client ID, not signed in: Sign in with X.
    bench.feed.type(a1801ClientID, row: "x_client_id", hostID: "home")
    bench.feed.save("x_client_id", hostID: "home")
    #expect(bench.feed.facts.account == .signedOut(problem: ""))
    // The host signed out by itself (a refresh X refused): its words, with Sign in with X.
    bench.hosts.home.account.problem = "Sign in to X again."
    bench.feed.appeared()
    #expect(bench.feed.facts.account == .signedOut(problem: "Sign in to X again."))
    // Signed in: who, the last sync, and the photo once it is read.
    bench.hosts.home.account = a1801SignedIn()
    bench.feed.appeared()
    guard case .signedIn(let account)? = bench.feed.facts.account else {
        Issue.record("not signed in: \(String(describing: bench.feed.facts.account))")
        return
    }
    #expect(account.title == "Signed in as @jordan_builds" && account.initial == "J" && account.problem.isEmpty)
    #expect(account.sync == "Last sync: 2 new · 3 reads · \(a1801LastSync.formatted(date: .omitted, time: .shortened))")
    let feed = bench.feed
    try await waitUntil("the photo is read", seconds: 30) {
        if case .signedIn(let account)? = feed.facts.account { account.photo != nil } else { false }
    }
    // Signed in, the last sync stopped early: its words in the warning color, under the sync.
    bench.hosts.home.account = a1801SignedIn(problem: "X asks to wait until 14:05.")
    bench.feed.appeared()
    if case .signedIn(let account)? = bench.feed.facts.account {
        #expect(account.problem == "X asks to wait until 14:05.")
    } else {
        Issue.record("not signed in")
    }
    // The last sync of another day says its day; none yet, and one read, say so.
    var older = a1801SignedIn()
    older.lastSyncMs -= 2 * 86_400_000
    older.lastSyncReads = 1
    let day = Date(timeIntervalSince1970: Double(older.lastSyncMs) / 1000)
    #expect(VaultFeed.syncText(older, now: a1801Now) == "Last sync: 2 new · 1 read · \(day.formatted(date: .abbreviated, time: .shortened))")
    #expect(VaultFeed.syncText(a1801SignedIn(lastSyncMs: 0), now: a1801Now) == "No sync yet")
    // Sign out: the host forgets the token; Sign in with X again.
    bench.feed.signOut(hostID: "home")
    #expect(bench.hosts.commands { if case .signOutX = $0 { true } else { nil } }.map(\.hostID) == ["home"])
    #expect(bench.feed.facts.account == .signedOut(problem: "") && bench.feed.facts.accountBusy == nil)
}

@MainActor @Test func a1801_theFourStepsAndTheCallbackURIWithItsCopy() throws {
    #expect(VaultX.callbackURI == "http://127.0.0.1:47615/x/callback")
    #expect(VaultX.steps.count == 4)
    // 1: the app at console.x.com, Native App, Read, the Callback URI, a Website URL. 2: the Client ID. 3: credits and a
    // spending limit. 4: Sign in with X.
    #expect(VaultX.steps[0].contains("console.x.com") && VaultX.steps[0].contains("**User authentication settings**"))
    #expect(VaultX.steps[0].contains("**Native App**") && VaultX.steps[0].contains("**Read**") && VaultX.steps[0].contains("**Callback URI**"))
    #expect(VaultX.steps[0].contains("**Website URL**"))
    #expect(VaultX.steps[1].contains("**Client ID** (OAuth 2.0)"))
    #expect(VaultX.steps[2].contains("credits") && VaultX.steps[2].contains("spending limit"))
    #expect(VaultX.steps[3].contains("**Sign in with X**"))
    // Each step reads as Markdown, its link to the console with it.
    for step in VaultX.steps {
        let text = try AttributedString(markdown: step)
        #expect(!String(text.characters).contains("**"))
    }
    #expect(try AttributedString(markdown: VaultX.steps[0]).runs.contains { $0.link == URL(string: "https://console.x.com") })

    let bench = A1801Bench()
    bench.shown()
    #expect(!bench.feed.facts.stepsOpen)
    bench.feed.toggleSteps()
    #expect(bench.feed.facts.stepsOpen)
    bench.feed.copyCallback()
    #expect(bench.copied.values == ["http://127.0.0.1:47615/x/callback"])
    // The console opens in the browser; an address that is not https does not.
    bench.feed.open(try #require(URL(string: "https://console.x.com")))
    bench.feed.open(try #require(URL(string: "file:///etc/hosts")))
    bench.feed.open(try #require(URL(string: "http://console.x.com")))
    #expect(bench.opened.values == [URL(string: "https://console.x.com")])
    bench.feed.toggleSteps()
    #expect(!bench.feed.facts.stepsOpen)
}

// MARK: - Save, Remove, Add

@MainActor @Test func a1801_saveSendsTheTrimmedValueToTheRowsHostAndForgetsIt() throws {
    let bench = A1801Bench()
    bench.shown()
    // Spaces only: nothing to save.
    bench.feed.type("   \n", row: "x_client_id", hostID: "home")
    bench.feed.save("x_client_id", hostID: "home")
    #expect(bench.hosts.sets().isEmpty)
    bench.feed.type("\t\(a1801ClientID)  \n", row: "x_client_id", hostID: "home")
    bench.hosts.holding = true
    bench.feed.save("x_client_id", hostID: "home")
    // On its way: the field is empty at once, the row says so, and a second Save sends nothing.
    #expect(bench.feed.draft("x_client_id").isEmpty && bench.row("x_client_id")?.busy == "Saving…")
    bench.feed.save("x_client_id", hostID: "home")
    let sets = bench.hosts.sets()
    #expect(sets.count == 1 && sets.first?.hostID == "home")
    #expect(sets.first?.value.keyID == "x_client_id" && sets.first?.value.value == a1801ClientID && sets.first?.value.name == "")
    let index = try #require(bench.hosts.sent.lastIndex { if case .setVaultKey = $0.command { true } else { false } })
    bench.hosts.release(index)
    #expect(bench.row("x_client_id")?.isSet == true && bench.row("x_client_id")?.busy == nil)
    // A new Client ID signs X out: the account is read again after it.
    #expect(bench.hosts.sent.suffix(1).contains { if case .readXAccount = $0.command { true } else { false } })
    bench.hosts.holding = false
    // Too long: refused here in the host's words, never sent.
    bench.feed.replace("x_client_id", hostID: "home")
    bench.feed.type(String(repeating: "a", count: Limits.vaultValueMaxBytes + 1), row: "x_client_id", hostID: "home")
    bench.feed.save("x_client_id", hostID: "home")
    #expect(bench.hosts.sets().count == 1 && bench.row("x_client_id")?.error == "This key is too long." && bench.feed.drafts.isEmpty)
}

@MainActor @Test func a1801_removeAsksFirstAndAKeyOfYoursIsNamedInTheQuestion() throws {
    let bench = A1801Bench()
    bench.fill()
    bench.shown()
    let openRouter = "0b7c4d2e-1111-4a8b-9c3d-000000000001"
    bench.feed.askRemove(openRouter, hostID: "home")
    #expect(bench.row(openRouter)?.question == "Remove OpenRouter from the Vault?" && bench.hosts.removes().isEmpty)
    // Keep: nothing is sent.
    bench.feed.keep()
    #expect(bench.row(openRouter)?.question == nil && bench.hosts.removes().isEmpty)
    bench.feed.askRemove(openRouter, hostID: "home")
    bench.feed.confirmRemove(openRouter, hostID: "home")
    #expect(bench.hosts.removes().map(\.value.keyID) == [openRouter] && bench.hosts.removes().map(\.hostID) == ["home"])
    #expect(bench.feed.facts.keys.map(\.name) == ["GitHub", "Vercel", "Supabase"])
    // X and ElevenLabs say what goes with them.
    bench.feed.askRemove("x_client_id", hostID: "home")
    #expect(bench.row("x_client_id")?.question == "Remove the Client ID of X from the Vault? Bastion signs out of X.")
    bench.feed.askRemove("elevenlabs", hostID: "home")
    #expect(bench.row("x_client_id")?.question == nil)
    #expect(bench.row("elevenlabs")?.question == "Remove the ElevenLabs key from the Vault? Talk stops until a key is set again.")
    // Removing X's Client ID signs X out: its field comes back, and nothing to sign in with.
    bench.feed.askRemove("x_client_id", hostID: "home")
    bench.feed.confirmRemove("x_client_id", hostID: "home")
    #expect(bench.row("x_client_id")?.isSet == false && bench.row("x_client_id")?.editing == true && bench.feed.facts.account == .noClientID)
    // A question asked on another host is not answered here.
    bench.feed.askRemove("elevenlabs", hostID: "home")
    bench.feed.chooseHost("local")
    bench.feed.confirmRemove("elevenlabs", hostID: "home")
    #expect(bench.hosts.removes().count == 2)
}

@MainActor @Test func a1801_addAKeyByItsName() throws {
    let bench = A1801Bench()
    bench.shown()
    bench.feed.add()
    #expect(bench.feed.facts.adding)
    // A name and a value are both needed.
    bench.feed.type("Mapbox", row: VaultFeed.newName, hostID: "home")
    bench.feed.saveNew(hostID: "home")
    #expect(bench.hosts.sets().isEmpty)
    bench.feed.type(" \(a1801Mapbox) ", row: VaultFeed.newValue, hostID: "home")
    bench.feed.saveNew(hostID: "home")
    let set = try #require(bench.hosts.sets().last)
    #expect(set.hostID == "home" && set.value.keyID == "" && set.value.name == "Mapbox" && set.value.value == a1801Mapbox)
    #expect(!bench.feed.facts.adding && bench.feed.drafts.isEmpty)
    let key = try #require(bench.feed.facts.keys.first)
    #expect(key.name == "Mapbox" && key.use == "Added by you" && key.masked == "pk.e••••Hq8x")
    // The same name again: the host's words under the row, and the name stays to be changed.
    bench.feed.add()
    bench.feed.type("mapbox", row: VaultFeed.newName, hostID: "home")
    bench.feed.type("pk.another_key_value_1234", row: VaultFeed.newValue, hostID: "home")
    bench.feed.saveNew(hostID: "home")
    #expect(bench.feed.facts.adding && bench.feed.facts.addError == "A key with this name is in the Vault.")
    #expect(bench.feed.draft(VaultFeed.newName) == "mapbox" && bench.feed.draft(VaultFeed.newValue).isEmpty)
    // A name longer than the engine takes: its words, never sent.
    bench.feed.type(String(repeating: "n", count: Limits.vaultNameMaxBytes + 1), row: VaultFeed.newName, hostID: "home")
    bench.feed.type("pk.another_key_value_1234", row: VaultFeed.newValue, hostID: "home")
    bench.feed.saveNew(hostID: "home")
    #expect(bench.feed.facts.addError == "Give the key a name." && bench.hosts.sets().count == 2)
    bench.feed.cancelAdd()
    #expect(!bench.feed.facts.adding && bench.feed.drafts.isEmpty && bench.feed.facts.addError == nil)
}

@MainActor @Test func a1801_anErrorOfTheEngineShowsUnderItsRow() throws {
    let bench = A1801Bench()
    bench.fill()
    bench.hosts.home.account = PWXAccount()
    bench.shown()
    // Set, remove and sign in from a device that is not an approver: the engine's own words, under the row.
    bench.hosts.home.refusal = "Do this from Bastion on a Mac."
    bench.feed.replace("elevenlabs", hostID: "home")
    bench.feed.type("sk_0123456789abcdef", row: "elevenlabs", hostID: "home")
    bench.feed.save("elevenlabs", hostID: "home")
    #expect(bench.row("elevenlabs")?.error == "Do this from Bastion on a Mac." && bench.row("elevenlabs")?.editing == true)
    #expect(bench.row("x_client_id")?.error == nil)
    let github = "0b7c4d2e-1111-4a8b-9c3d-000000000002"
    bench.feed.askRemove(github, hostID: "home")
    bench.feed.confirmRemove(github, hostID: "home")
    #expect(bench.row(github)?.error == "Do this from Bastion on a Mac." && bench.row(github)?.isSet == true)
    bench.feed.signOut(hostID: "home")
    #expect(bench.feed.facts.accountError == "Do this from Bastion on a Mac.")
    // Cancel of the field clears its error; the other row keeps its own.
    bench.feed.cancelEdit("elevenlabs", hostID: "home")
    #expect(bench.row("elevenlabs")?.error == nil && bench.row(github)?.error != nil)
}

// MARK: - The host

@MainActor @Test func a1801_anEditIsDroppedOnAHostChangeAndNeverReachesAnotherHost() throws {
    let bench = A1801Bench()
    bench.fill()
    bench.hosts.local.clientID = "TG9jYWxDbGllbnRJRE9mVGhpc01hYw"
    bench.shown()
    // Typed on Home Mac, in a field of Replace and in a new key.
    bench.feed.replace("x_client_id", hostID: "home")
    bench.feed.type("SG9tZU1hY05ld0NsaWVudElE", row: "x_client_id", hostID: "home")
    bench.feed.add()
    bench.feed.type("Mapbox", row: VaultFeed.newName, hostID: "home")
    bench.feed.type(a1801Mapbox, row: VaultFeed.newValue, hostID: "home")
    bench.feed.askRemove("elevenlabs", hostID: "home")
    // The picker: This Mac. Everything of Home Mac goes, unsent.
    bench.feed.chooseHost("local")
    #expect(bench.feed.facts.hostID == "local" && bench.feed.drafts.isEmpty && !bench.feed.facts.adding)
    #expect(bench.row("x_client_id")?.editing == false && bench.row("x_client_id")?.hostID == "local")
    #expect(bench.row("elevenlabs")?.question == nil)
    // A Save of a row drawn for Home Mac is refused, and so is typing into it.
    bench.feed.type("SG9tZU1hY05ld0NsaWVudElE", row: "x_client_id", hostID: "home")
    bench.feed.save("x_client_id", hostID: "home")
    bench.feed.saveNew(hostID: "home")
    bench.feed.signIn(hostID: "home")
    bench.feed.signOut(hostID: "home")
    #expect(bench.hosts.sets().isEmpty && bench.hosts.begins().isEmpty && bench.feed.drafts.isEmpty)
    #expect(bench.hosts.commands { if case .signOutX = $0 { true } else { nil } }.isEmpty)
    // The window's host changes too: the page follows only when no host was chosen.
    bench.hosts.current = "home"
    bench.feed.hostsChanged()
    #expect(bench.feed.facts.hostID == "local")
}

@MainActor @Test func a1801_aStaleAnswerIsDroppedAndAnOlderVaultNeverReplacesANewerOne() throws {
    let bench = A1801Bench()
    bench.fill()
    bench.hosts.holding = true
    bench.feed.appeared()
    #expect(bench.feed.facts.phase == .reading)
    let firstList = try #require(bench.hosts.sent.firstIndex { if case .listVault = $0.command { true } else { false } })
    // Home Mac's answers come after the page moved to This Mac: dropped.
    bench.feed.chooseHost("local")
    for index in bench.hosts.sent.indices where bench.hosts.sent[index].hostID == "home" { bench.hosts.release(index) }
    #expect(bench.feed.facts.hostID == "local" && bench.feed.facts.phase == .reading && bench.feed.facts.builtins.isEmpty)
    // On This Mac: a list, then a Save whose answer (the newer Vault) comes before the list's.
    let list = try #require(bench.hosts.sent.lastIndex { $0.hostID == "local" && { if case .listVault = $0.command { true } else { false } }($0) })
    let olderVault = bench.hosts.local.vault
    let account = try #require(bench.hosts.sent.lastIndex { $0.hostID == "local" && { if case .readXAccount = $0.command { true } else { false } }($0) })
    bench.hosts.release(account)
    bench.hosts.sent[list].done(.success(.vault(olderVault)))
    #expect(bench.feed.facts.phase == .shown && firstList < list)
    // The page reads the Vault again (it came back to the screen), and a Save goes after that list.
    bench.feed.appeared()
    let reread = try #require(bench.hosts.sent.lastIndex { $0.hostID == "local" && { if case .listVault = $0.command { true } else { false } }($0) })
    bench.feed.type(a1801ElevenLabs, row: "elevenlabs", hostID: "local")
    bench.feed.save("elevenlabs", hostID: "local")
    let save = try #require(bench.hosts.sent.lastIndex { if case .setVaultKey = $0.command { true } else { false } })
    #expect(reread < save)
    bench.hosts.release(save)
    #expect(bench.row("elevenlabs")?.masked == "sk_6••••7c1e" && bench.row("elevenlabs")?.isSet == true)
    // The list's answer comes last: it was asked before the Save, and its Vault is the one before. Dropped.
    bench.hosts.sent[reread].done(.success(.vault(olderVault)))
    #expect(bench.row("elevenlabs")?.masked == "sk_6••••7c1e")
    // A Vault asked after the Save is taken.
    bench.feed.appeared()
    let last = try #require(bench.hosts.sent.lastIndex { $0.hostID == "local" && { if case .listVault = $0.command { true } else { false } }($0) })
    bench.hosts.local.elevenLabs = ""
    bench.hosts.release(last)
    #expect(bench.row("elevenlabs")?.isSet == false)
}

@MainActor @Test func a1801_thePhasesOfThePage() throws {
    let bench = A1801Bench()
    bench.hosts.hosts = []
    bench.hosts.current = nil
    bench.feed.appeared()
    #expect(bench.feed.facts.phase == .noHost)
    bench.hosts.hosts = [VaultHost(id: "home", name: "Home Mac", isReady: false)]
    bench.feed.hostsChanged()
    #expect(bench.feed.facts.phase == .notConnected && bench.hosts.sent.isEmpty)
    // Ready, with an engine older than the Vault: read at once, and the page says to update it.
    bench.hosts.home.listRefusal = "This command needs protocol 2."
    bench.hosts.hosts = [VaultHost(id: "home", name: "Home Mac", isReady: true)]
    bench.feed.hostsChanged()
    #expect(bench.feed.facts.phase == .outdated)
    // A refusal of another kind, then "Try again".
    bench.hosts.home.listRefusal = "the database is locked"
    bench.feed.reload()
    #expect(bench.feed.facts.phase == .failed("the database is locked"))
    bench.hosts.home.listRefusal = nil
    bench.feed.reload()
    #expect(bench.feed.facts.phase == .shown)
    // The host goes away and comes back: read again once it is ready.
    bench.hosts.hosts = [VaultHost(id: "home", name: "Home Mac", isReady: false)]
    bench.feed.hostsChanged()
    let lists = bench.hosts.commands { if case .listVault = $0 { true } else { nil } }.count
    bench.hosts.hosts = [VaultHost(id: "home", name: "Home Mac", isReady: true)]
    bench.feed.hostsChanged()
    #expect(bench.hosts.commands { if case .listVault = $0 { true } else { nil } }.count == lists + 1)
}

@MainActor @Test func a1801_typedValuesAreClearedWhenTheWindowCloses() throws {
    let bench = A1801Bench()
    bench.fill()
    let window = try A1801Window(theme: "graphite", feed: bench.feed)
    defer { window.finish() }
    try window.shot("a1801-before-close-graphite.png")
    #expect(bench.feed.facts.phase == .shown)
    bench.feed.replace("elevenlabs", hostID: "home")
    bench.feed.type("sk_typed_before_the_close_00", row: "elevenlabs", hostID: "home")
    bench.feed.add()
    bench.feed.type("Mapbox", row: VaultFeed.newName, hostID: "home")
    bench.feed.type(a1801Mapbox, row: VaultFeed.newValue, hostID: "home")
    bench.feed.askRemove("x_client_id", hostID: "home")
    try window.shot("a1801-typed-graphite.png")
    #expect(!bench.feed.drafts.isEmpty)
    window.controller.window?.close()
    #expect(bench.feed.drafts.isEmpty && !bench.feed.facts.adding && bench.row("elevenlabs")?.editing == false)
    #expect(bench.row("x_client_id")?.question == nil && bench.hosts.sets().isEmpty && bench.hosts.removes().isEmpty)
}

@MainActor @Test func a1801_thePageOfTheAppReadsItsHosts() async throws {
    let root = URL(fileURLWithPath: "/tmp/pw-a1801-\(UUID().uuidString.prefix(8))")
    let suite = "pitwall.test.a1801.\(UUID().uuidString)"
    defer {
        UserDefaults.standard.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }
    let app = AppModel(
        config: AppConfig(
            enginePath: root.appendingPathComponent("pitwalld"), toolPath: root.appendingPathComponent("pitwall"),
            hostsFile: root.appendingPathComponent("hosts.json"), localRoot: root),
        tokens: A1801NoTokens(), defaults: try #require(UserDefaults(suiteName: suite)), dock: dockHost())
    let feed = VaultFeed.of(app)
    #expect(VaultFeed.of(app) === feed)
    // The browser of the app's sign-in pages: a test of the app sets its own, and the feed follows it.
    let opened = A1801Kept<URL>()
    app.openLoginPage = { opened.values.append($0) }
    feed.open(try #require(URL(string: "https://console.x.com")))
    #expect(opened.values == [URL(string: "https://console.x.com")])
    feed.appeared()
    #expect(feed.facts.phase == .noHost && feed.facts.hosts.isEmpty)
    feed.disappeared()
    await app.stop()
}

private struct A1801NoTokens: TokenStore {
    func token(forHost hostID: String) throws -> String? { nil }
    func setToken(_ token: String?, forHost hostID: String) throws {}
}

// MARK: - Sign in with X

/// A catcher on a port of the system's choice at X's path, as the app's on 47615: the test is the browser.
@MainActor
private final class A1801Catchers {
    var catchers: [OAuthCatcher] = []
    var ports: [UInt16] = []

    func listen(_ catcher: OAuthCatcher) async throws {
        catchers.append(catcher)
        ports.append(try await catcher.start(port: 0, path: VaultX.callbackPath, page: VaultX.browserText))
    }
}

/// The `state` of X's page.
private func a1801State(of page: URL?) throws -> String {
    let page = try #require(page)
    return try #require(URLComponents(url: page, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "state" }?.value)
}

/// One GET of the test's browser: its status and page, nil when nothing answered. Its answer comes from URLSession's
/// own queue to the main actor: no thread of Swift's pool is needed, which the whole suite holds for minutes.
@MainActor
private func a1801Get(_ url: URL) async -> (status: Int, body: String)? {
    await withCheckedContinuation { continuation in
        URLSession.shared.dataTask(with: url) { data, response, error in
            guard error == nil, let response = response as? HTTPURLResponse else { return continuation.resume(returning: nil) }
            continuation.resume(returning: (response.statusCode, String(decoding: data ?? Data(), as: UTF8.self)))
        }.resume()
    }
}

/// What the browser does after X: it goes to the redirect, on the test's port; the page's status and text.
@MainActor
private func a1801Follow(port: UInt16, query: String) async throws -> (status: Int, body: String) {
    let url = try #require(URL(string: "http://127.0.0.1:\(port)\(VaultX.callbackPath)?\(query)"))
    let answer = await a1801Get(url)
    return try #require(answer)
}

/// A port of the system's choice, free again: the fixed port of a test, as 47615 is the app's (which the tests of
/// PitwallKit take, in another process that may run beside this one).
@MainActor
private func a1801FreePort() async throws -> UInt16 {
    let probe = OAuthCatcher(wait: 10)
    let port = try await probe.start()
    probe.stop()
    await probe.released()
    return port
}

@MainActor @Test func a1801_signInWithXGoesThroughTheCatcherAndTheHostFinishesIt() async throws {
    let bench = A1801Bench()
    bench.hosts.home.clientID = a1801ClientID
    let catchers = A1801Catchers()
    bench.feed.actions.listen = { try await catchers.listen($0) }
    bench.shown()
    #expect(bench.feed.facts.account == .signedOut(problem: ""))
    bench.feed.signIn(hostID: "home")
    #expect(bench.feed.facts.account == .waiting)
    // A second click while it runs does nothing.
    bench.feed.signIn(hostID: "home")
    let opened = bench.opened
    try await bench.pageOpens()
    #expect(catchers.catchers.count == 1 && bench.hosts.begins().count == 1)
    // `begin_x_login` with X's port; the page is X's, with its state.
    #expect(bench.hosts.begins().first?.value.redirectPort == 47_615 && bench.hosts.begins().first?.hostID == "home")
    let page = try #require(opened.values.first)
    #expect(page.host == "x.com" && page.path == "/i/oauth2/authorize")
    let state = try a1801State(of: page)
    #expect(bench.feed.facts.account == .waiting)
    // X sends the owner back: the browser's page says so, and the host finishes with the code and the state.
    let port = try #require(catchers.ports.first)
    let back = try await a1801Follow(port: port, query: "state=\(state)&code=good-code")
    #expect(back.status == 200 && back.body.contains("Signed in to X. You can close this tab."))
    let feed = bench.feed
    try await waitUntil("signed in", seconds: 60) { if case .signedIn? = feed.facts.account { true } else { false } }
    #expect(bench.hosts.finishes().map(\.value.code) == ["good-code"] && bench.hosts.finishes().map(\.value.state) == [state])
    if case .signedIn(let account)? = bench.feed.facts.account {
        #expect(account.title == "Signed in as @jordan_builds" && account.sync == "No sync yet")
    }
    #expect(!(catchers.catchers.first?.isOpen ?? true) && bench.feed.facts.accountError == nil)
}

@MainActor @Test func a1801_aWrongStateIsRefusedAndCancelClosesTheCatcher() async throws {
    let bench = A1801Bench()
    bench.hosts.home.clientID = a1801ClientID
    let catchers = A1801Catchers()
    bench.feed.actions.listen = { try await catchers.listen($0) }
    bench.shown()
    bench.feed.signIn(hostID: "home")
    let opened = bench.opened
    try await bench.pageOpens()
    let port = try #require(catchers.ports.first)
    // Another page sends the browser to the catcher with a state of its own, or none: refused, and the wait goes on.
    #expect(try await a1801Follow(port: port, query: "state=forged&code=evil").status == 400)
    #expect(try await a1801Follow(port: port, query: "code=evil").status == 400)
    // Another path of the port is not the sign-in's.
    let other = try #require(URL(string: "http://127.0.0.1:\(port)/callback?state=x&code=y"))
    #expect(await a1801Get(other)?.status == 404)
    #expect(bench.feed.facts.account == .waiting && bench.hosts.finishes().isEmpty)
    // Cancel: the catcher closes, nothing goes to the host, and Sign in with X is back.
    bench.feed.cancelSignIn()
    #expect(bench.feed.facts.account == .signedOut(problem: "") && bench.feed.facts.accountError == nil)
    #expect(catchers.catchers.first?.isOpen == false)
    try await Task.sleep(for: .milliseconds(200))
    #expect(bench.hosts.finishes().isEmpty && bench.feed.facts.accountError == nil)
    // A page of an old sign-in sent to a new one: the host says it is too old.
    bench.hosts.home.pending = "an-old-state"
    bench.feed.signIn(hostID: "home")
    try await bench.pageOpens(2)
    let state = try a1801State(of: opened.values[1])
    bench.hosts.home.pending = "replaced-by-another-begin"
    _ = try await a1801Follow(port: try #require(catchers.ports.last), query: "state=\(state)&code=good-code")
    let feed = bench.feed
    try await waitUntil("the host refuses", seconds: 60) { feed.facts.accountError != nil }
    #expect(feed.facts.accountError == "This sign-in is too old. Sign in again." && feed.facts.account == .signedOut(problem: ""))
}

@MainActor @Test func a1801_aSignInRightAfterACancelWaitsUntilThePortIsFree() async throws {
    let bench = A1801Bench()
    bench.hosts.home.clientID = a1801ClientID
    // A catcher on one fixed port, as the app's on 47615: Cancel, and Sign in with X again at once, on the same port.
    let port = try await a1801FreePort()
    bench.feed.actions.listen = { catcher in _ = try await catcher.start(port: port, path: VaultX.callbackPath, page: VaultX.browserText) }
    bench.shown()
    let feed = bench.feed
    for round in 1...3 {
        bench.feed.signIn(hostID: "home")
        try await bench.pageOpens(round)
        #expect(feed.facts.account == .waiting, "round \(round)")
        bench.feed.cancelSignIn()
    }
    #expect(bench.hosts.begins().count == 3 && bench.hosts.finishes().isEmpty)
}

/// A door a test opens: what waits at it goes on then.
@MainActor
private final class A1801Door {
    private var waiter: CheckedContinuation<Void, Never>?
    private var isOpen = false

    func pass() async {
        guard !isOpen else { return }
        await withCheckedContinuation { waiter = $0 }
    }

    func open() {
        isOpen = true
        waiter?.resume()
        waiter = nil
    }
}

@MainActor @Test func a1801_aCancelWhileTheCatcherStartsStopsItAndTheNextSignInGoesOn() async throws {
    let bench = A1801Bench()
    bench.hosts.home.clientID = a1801ClientID
    let catchers = A1801Catchers()
    let door = A1801Door()
    let starts = A1801Kept<String>()
    let held = A1801Kept<OAuthCatcher>()
    // The first catcher is held before it starts, as a listener that is slow to start.
    bench.feed.actions.listen = { catcher in
        if held.values.isEmpty {
            held.values.append(catcher)
            await door.pass()
        }
        do {
            try await catchers.listen(catcher)
            starts.values.append("listening")
        } catch {
            starts.values.append("\(error)")
            throw error
        }
    }
    bench.shown()
    bench.feed.signIn(hostID: "home")
    try await waitUntil("the catcher starts", seconds: 60) { !held.values.isEmpty }
    // Cancel while it starts: it is stopped then, so it never takes the port.
    bench.feed.cancelSignIn()
    #expect(bench.feed.facts.account == .signedOut(problem: "") && bench.feed.facts.accountError == nil)
    door.open()
    try await waitUntil("the first start ends", seconds: 60) { !starts.values.isEmpty }
    #expect(starts.values == ["stopped"] && held.values.first?.isOpen == false && catchers.ports.isEmpty)
    #expect(bench.hosts.begins().isEmpty && bench.feed.facts.accountError == nil)
    // The next sign-in goes on, with a catcher of its own.
    bench.feed.signIn(hostID: "home")
    try await bench.pageOpens()
    #expect(starts.values == ["stopped", "listening"] && bench.feed.facts.account == .waiting && bench.hosts.begins().count == 1)
    bench.feed.cancelSignIn()
}

@MainActor @Test func a1801_aBusyPortSaysWhatToDoAndXsRefusalSaysWhatXSaid() async throws {
    // Another app holds the port of the sign-in: the catcher says so, with the port, and nothing goes to the host. (A
    // port of the test's: the app's, 47615, is the PitwallKit tests'.)
    #expect(VaultX.busyText(port: Limits.xLoginPort) == "Another app holds port 47615. Close it and try again.")
    let holder = OAuthCatcher(wait: a1801CatcherWait)
    defer { holder.stop() }
    let port = try await holder.start()
    let bench = A1801Bench()
    bench.hosts.home.clientID = a1801ClientID
    bench.feed.actions.listen = { catcher in _ = try await catcher.start(port: port, path: VaultX.callbackPath, page: VaultX.browserText) }
    bench.shown()
    bench.feed.signIn(hostID: "home")
    let feed = bench.feed
    try await waitUntil("the sign-in stops", seconds: 60) { feed.facts.accountError != nil || !bench.opened.values.isEmpty }
    #expect(feed.facts.accountError == "Another app holds port \(port). Close it and try again.")
    #expect(feed.facts.account == .signedOut(problem: "") && bench.hosts.begins().isEmpty)
    holder.stop()
    await holder.released()

    // The owner refuses on X's page: X's words, and no finish.
    let catchers = A1801Catchers()
    bench.feed.actions.listen = { try await catchers.listen($0) }
    bench.feed.signIn(hostID: "home")
    #expect(feed.facts.accountError == nil)
    let opened = bench.opened
    try await bench.pageOpens()
    let state = try a1801State(of: opened.values.last)
    let back = try await a1801Follow(port: try #require(catchers.ports.last), query: "error=access_denied&state=\(state)")
    #expect(back.status == 200 && back.body.contains("X said: access_denied. You can close this tab."))
    try await waitUntil("X's refusal shows", seconds: 60) { feed.facts.accountError != nil }
    #expect(feed.facts.accountError == "X said: access_denied." && bench.hosts.finishes().isEmpty)
    // The host refuses to begin (no Client ID there any more): its words, the catcher closed.
    bench.hosts.home.clientID = ""
    bench.feed.signIn(hostID: "home")
    try await waitUntil("the host's refusal shows", seconds: 60) { feed.facts.accountError == "Paste the Client ID of your X app in the Vault first." }
    #expect(catchers.catchers.last?.isOpen == false)
}

@MainActor @Test func a1801_aHostChangeStopsTheSignIn() async throws {
    let bench = A1801Bench()
    bench.hosts.home.clientID = a1801ClientID
    let catchers = A1801Catchers()
    bench.feed.actions.listen = { try await catchers.listen($0) }
    bench.shown()
    bench.feed.signIn(hostID: "home")
    let opened = bench.opened
    try await bench.pageOpens()
    let state = try a1801State(of: opened.values.first)
    bench.feed.chooseHost("local")
    #expect(catchers.catchers.first?.isOpen == false)
    // The redirect finds no catcher; nothing reaches either host.
    let port = try #require(catchers.ports.first)
    let url = try #require(URL(string: "http://127.0.0.1:\(port)\(VaultX.callbackPath)?state=\(state)&code=good-code"))
    #expect(await a1801Get(url) == nil)
    try await Task.sleep(for: .milliseconds(200))
    #expect(bench.hosts.finishes().isEmpty && bench.feed.facts.account == .noClientID && bench.feed.facts.accountError == nil)
}

// MARK: - Pictures

/// A Settings window at the Vault that never comes on the screen, on a style model with defaults of its own, its page
/// fed by `feed` (nil: a picture with no app).
@MainActor
private final class A1801Window {
    let suite = "pitwall.test.a1801.window.\(UUID().uuidString)"
    let style: StyleModel
    let controller: SettingsWindowController
    var model: SettingsModel { controller.model }

    init(theme: String, custom: ThemeCustom? = nil, feed: VaultFeed?) throws {
        _ = NSApplication.shared
        style = StyleModel(defaults: try #require(UserDefaults(suiteName: suite)))
        style.select(theme)
        if let custom { style.setCustom(custom, for: theme) }
        let groups = SettingsPage.groups.map { group in group.map { $0.id == .vault ? SettingsPage.vaultPage { _ in feed } : $0 } }
        controller = SettingsWindowController(style: style, drawsLights: true, groups: groups)
        controller.model.page = .vault
        try #require(controller.window?.contentView).layoutSubtreeIfNeeded()
        settle()
    }

    func finish() {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    /// The window as a PNG once SwiftUI took in the changes, also kept in `/tmp/a1801-shots/` as `name`.
    @discardableResult
    func shot(_ name: String, size: NSSize? = nil) throws -> Data {
        settle()
        let png = try controller.picture(size: size)
        try FileManager.default.createDirectory(at: a1801Shots, withIntermediateDirectories: true)
        try png.write(to: a1801Shots.appendingPathComponent(name))
        return png
    }

    /// The whole page in one picture: the window as tall as the page, with the room under it that the window keeps.
    @discardableResult
    func shotOfThePage(_ name: String) throws -> Data {
        controller.window?.setContentSize(NSSize(width: SettingsMetrics.width, height: Self.tall))
        settle()
        let content = try #require(controller.window?.contentView)
        let page = try #require(Self.scrolls(in: content).max { $0.height < $1.height })
        let room = Self.tall - page.visible
        return try shot(name, size: NSSize(width: SettingsMetrics.width, height: max(SettingsMetrics.height, page.height + room)))
    }

    func settle() {
        for _ in 0..<3 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            controller.window?.contentView?.layoutSubtreeIfNeeded()
        }
    }

    private static let tall: CGFloat = 4_000

    private static func scrolls(in view: NSView) -> [(height: CGFloat, visible: CGFloat)] {
        let own = (view as? NSScrollView).flatMap { scroll in scroll.documentView.map { [($0.frame.height, scroll.contentView.bounds.height)] } } ?? []
        return own + view.subviews.flatMap { scrolls(in: $0) }
    }
}

/// Graphite made light by the owner on the Theme page: its six colors changed.
private let a1801Light = ThemeCustom(colors: [
    .window: RGB(red: 0xf3, green: 0xf2, blue: 0xef), .sheet: RGB(red: 0xfb, green: 0xfa, blue: 0xf8), .raised: RGB(red: 0xe6, green: 0xe4, blue: 0xdf),
    .text: RGB(red: 0x1f, green: 0x1e, blue: 0x1c), .soft: RGB(red: 0x64, green: 0x62, blue: 0x5d), .accent: RGB(red: 0x9a, green: 0x6b, blue: 0x2c),
])

private let a1801Themes: [(theme: String, custom: ThemeCustom?, name: String)] = [("graphite", nil, "graphite"), ("graphite", a1801Light, "light")]

@MainActor @Test func a1801_picturesOfThePageInEachState() async throws {
    let none = try A1801Window(theme: "graphite", feed: nil)
    defer { none.finish() }
    #expect(try !none.shot("a1801-no-app-graphite.png").isEmpty)

    for (theme, custom, look) in a1801Themes {
        // Nothing set yet: X's Client ID and the ElevenLabs key to paste, the steps open.
        let empty = A1801Bench()
        let first = try A1801Window(theme: theme, custom: custom, feed: empty.feed)
        defer { first.finish() }
        try first.shotOfThePage("a1801-not-set-\(look).png")
        empty.feed.toggleSteps()
        try first.shotOfThePage("a1801-steps-\(look).png")

        // Everything set and signed in, with the photo and the last sync.
        let full = A1801Bench()
        full.fill()
        let window = try A1801Window(theme: theme, custom: custom, feed: full.feed)
        defer { window.finish() }
        let feed = full.feed
        try await waitUntil("the photo is read", seconds: 30) {
            if case .signedIn(let account)? = feed.facts.account { account.photo != nil } else { false }
        }
        try window.shotOfThePage("a1801-signed-in-\(look).png")

        // Signed out by the host: its problem in the warning color, with Sign in with X.
        full.hosts.home.account = PWXAccount()
        full.hosts.home.account.problem = "Sign in to X again."
        full.feed.appeared()
        try window.shotOfThePage("a1801-problem-\(look).png")

        // Signing in: the browser is on X's page.
        let catchers = A1801Catchers()
        full.feed.actions.listen = { try await catchers.listen($0) }
        full.feed.signIn(hostID: "home")
        try await full.pageOpens()
        try window.shotOfThePage("a1801-signing-in-\(look).png")
        full.feed.cancelSignIn()

        // Signed in, the last sync stopped by X; a new key, typed; Replace of ElevenLabs, typed once its field took
        // the keyboard; a refusal under a row; the question of Remove.
        full.hosts.home.account = a1801SignedIn(problem: "X asks to wait until 14:05.")
        full.feed.appeared()
        full.feed.add()
        full.feed.type("Mapbox", row: VaultFeed.newName, hostID: "home")
        full.feed.type(a1801Mapbox, row: VaultFeed.newValue, hostID: "home")
        full.feed.replace("elevenlabs", hostID: "home")
        window.settle()
        full.feed.type("sk_9a8b7c6d5e4f3a2b1c0d", row: "elevenlabs", hostID: "home")
        full.hosts.home.refusal = "Do this from Bastion on a Mac."
        full.feed.askRemove("0b7c4d2e-1111-4a8b-9c3d-000000000003", hostID: "home")
        full.feed.confirmRemove("0b7c4d2e-1111-4a8b-9c3d-000000000003", hostID: "home")
        full.hosts.home.refusal = nil
        full.feed.askRemove("0b7c4d2e-1111-4a8b-9c3d-000000000002", hostID: "home")
        try window.shotOfThePage("a1801-editing-\(look).png")
        full.feed.windowWillClose()
    }

    // The phases, in Graphite.
    let away = A1801Bench()
    away.hosts.hosts[1] = VaultHost(id: "home", name: "Home Mac", isReady: false)
    let awayWindow = try A1801Window(theme: "graphite", feed: away.feed)
    defer { awayWindow.finish() }
    try awayWindow.shot("a1801-not-connected-graphite.png")
    let slow = A1801Bench()
    slow.hosts.holding = true
    let slowWindow = try A1801Window(theme: "graphite", feed: slow.feed)
    defer { slowWindow.finish() }
    try slowWindow.shot("a1801-reading-graphite.png")
    let old = A1801Bench()
    old.hosts.home.listRefusal = "This command needs protocol 2."
    let oldWindow = try A1801Window(theme: "graphite", feed: old.feed)
    defer { oldWindow.finish() }
    try oldWindow.shot("a1801-outdated-graphite.png")
    #expect(old.feed.facts.phase == .outdated && slow.feed.facts.phase == .reading && away.feed.facts.phase == .notConnected)
}

@MainActor @Test func a1801_onlyXsOwnSignInPageOpens() async throws {
    // X's page: https, x.com with no port and no user, its path, and a state to wait for.
    let good = "https://x.com/i/oauth2/authorize?response_type=code&client_id=c&state=st-1&code_challenge=x&code_challenge_method=S256"
    #expect(VaultX.signInPage(good)?.state == "st-1" && VaultX.signInPage(good)?.page == URL(string: good))
    let refused = [
        "https://x.com.evil.example/i/oauth2/authorize?state=st-1",
        "https://evil.example/i/oauth2/authorize?state=st-1",
        "https://twitter.com/i/oauth2/authorize?state=st-1",
        "http://x.com/i/oauth2/authorize?state=st-1",
        "https://x.com:8443/i/oauth2/authorize?state=st-1",
        "https://owner@x.com/i/oauth2/authorize?state=st-1",
        "https://owner:pw@x.com/i/oauth2/authorize?state=st-1",
        "https://x.com/i/oauth2/authorize/../../logout?state=st-1",
        "https://x.com/oauth2/authorize?state=st-1",
        "https://x.com/i/oauth2/authorize",
        "https://x.com/i/oauth2/authorize?state=",
        "https://x.com/i/oauth2/authorize?client_id=c",
        "javascript:alert(1)",
        "",
    ]
    for address in refused { #expect(VaultX.signInPage(address) == nil, "\(address)") }

    // A host that gives another page: the error under the X row, nothing opened, the catcher closed.
    for address in ["https://evil.example/i/oauth2/authorize?state=st-1", "https://x.com/i/flow/login?state=st-1", "https://x.com/i/oauth2/authorize?client_id=c"] {
        let bench = A1801Bench()
        bench.hosts.home.clientID = a1801ClientID
        bench.hosts.home.authorizeAddress = address
        let catchers = A1801Catchers()
        bench.feed.actions.listen = { try await catchers.listen($0) }
        bench.shown()
        bench.feed.signIn(hostID: "home")
        let feed = bench.feed
        try await waitUntil("the page is refused", seconds: 60) { feed.facts.accountError != nil }
        #expect(feed.facts.accountError == "The host gave a sign-in page that Bastion does not open.", "\(address)")
        #expect(bench.opened.values.isEmpty && feed.facts.account == .signedOut(problem: "") && catchers.catchers.first?.isOpen == false)
    }
}

@MainActor @Test func a1801_aCatcherThatEndsUnderTheSignInNeverLeavesItWaiting() async throws {
    let bench = A1801Bench()
    bench.hosts.home.clientID = a1801ClientID
    let catchers = A1801Catchers()
    bench.feed.actions.listen = { try await catchers.listen($0) }
    bench.shown()
    bench.feed.signIn(hostID: "home")
    try await bench.pageOpens()
    #expect(bench.feed.facts.account == .waiting)
    // The catcher stops by itself, the sign-in still running: the page says so, and Sign in with X is back.
    try #require(catchers.catchers.first).stop()
    let feed = bench.feed
    try await waitUntil("the sign-in ends", seconds: 60) { feed.facts.account != .waiting }
    #expect(feed.facts.accountError == "Bastion could not wait for X. Try again." && feed.facts.account == .signedOut(problem: ""))
    #expect(bench.hosts.finishes().isEmpty)
}
