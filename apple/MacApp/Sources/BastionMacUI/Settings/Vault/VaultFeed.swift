import AppKit
import Combine
import BastionKit
import os

// Card A1801 (CONTRACTS-18.md 6.1). What the page Settings → Vault reads of
// a host and asks of it: its keys (`list_vault`, `set_vault_key`,
// `remove_vault_key`) and its account on X (`read_x_account`, the sign-in
// of 3.2, `sign_out_x`). A value typed in a field lives here until Save
// sends it, and leaves at once: never in a log, never in the facts the page
// draws. The rules of pages that edit per host hold (A948b): everything
// shown or typed belongs to the host the page shows; a change of host drops
// it, with nothing sent; an action of a row drawn for another host is
// refused; an answer that comes after the page moved on is dropped, and an
// older list never replaces a newer one; the window's close clears every
// typed value.

// The commands' names in public; the host's words private (they can name a path or an account).
private let vaultLogger = Logger(subsystem: "bastion", category: "settings.vault")

/// A host as the page offers it.
struct VaultHost: Equatable, Identifiable, Sendable {
    let id: String
    let name: String
    let isReady: Bool
    var localConnection: ObjectIdentifier?
    var needsReview = false
}

/// How the page reaches the hosts: the app's connections, or a test's scripted hosts.
@MainActor
struct VaultSource {
    typealias Send = @MainActor (_ hostID: String, _ command: BNCommand.OneOf_Body, _ done: @escaping @MainActor (DashboardCommands.Answer) -> Void) -> Void

    /// Every host, this Mac first.
    let hosts: @MainActor () -> [VaultHost]
    /// The host of the window in front: the page shows it first.
    let current: @MainActor () -> String?
    /// One command to one host; `done` gets its answer on the main actor.
    let send: Send
    var live: VaultHostSession?
    var canCheck: @MainActor (String) -> Bool = { _ in false }

    static func app(_ app: AppModel) -> VaultSource {
        let session = VaultHostSession(app)
        return VaultSource(hosts: { session.hosts() }, current: { [weak app] in app?.work.currentHostID },
                           send: { session.send($0, $1, done: $2) }, live: session, canCheck: { [weak app] id in
            // The host makes the final approver decision for this Mac's token.
            guard let app, let record = app.hosts[id]?.record else { return false }
            return record.deviceID != "cli" && app.pairing.protocolVersion(ofHost: id) == Limits.protocolVersion
        })
    }
}

/// What the page does on this Mac. A test gives its own.
@MainActor
struct VaultActions {
    /// Opens X's sign-in page and the X console in the browser.
    var open: @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) }
    var copy: @MainActor (String) -> Void = { text in
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
    /// The catcher of a sign-in: it closes `X_LOGIN_WAIT` after it starts with no redirect waited for, and as long
    /// after the page opens. A test gives one that waits longer than the stalls of a whole run of the suite.
    var catcher: @MainActor () -> OAuthCatcher = { OAuthCatcher(wait: Limits.xLoginWait) }
    /// Starts the catcher of a sign-in: on `X_LOGIN_PORT` at `/x/callback`. A test listens on a port of its own.
    var listen: @MainActor (OAuthCatcher) async throws -> Void = { catcher in
        _ = try await catcher.start(port: Limits.xLoginPort, path: VaultX.callbackPath, page: VaultX.browserText)
    }
    /// The bytes of the account's photo, nil when it cannot be read.
    var photo: @MainActor (URL) async -> Data? = { url in try? await URLSession.shared.data(from: url).0 }
}

/// The fixed words and addresses of X (CONTRACTS-18.md 3).
enum VaultX {
    static let keyID = "x_client_id"
    static let elevenLabsID = "elevenlabs"
    static let callbackPath = "/x/callback"
    /// What the owner registers in his X app: X wants `127.0.0.1`, not `localhost`, and an exact match.
    static let callbackURI = "http://127.0.0.1:\(Limits.xLoginPort)\(callbackPath)"

    /// The steps of 3.1, in Markdown: what the row's How opens. The Callback URI and its Copy follow the first.
    /// Every page of the console sits under the owner's account number (`/accounts/<id>/apps`), and an address without
    /// it lands on the dashboard: console.x.com is the closest link, so each step names the button to click there.
    static let steps = [
        "At [console.x.com](https://console.x.com), click **Apps** in the sidebar, then **Create app**. On the app's page, under **User authentication settings**, click **Set up**: permission **Read**, type **Native App**, the **Callback URI** below, and any address of yours as the **Website URL**.",
        "On the app's **Keys & Tokens** tab, copy its **Client ID** (OAuth 2.0) into the field of X above, and Save.",
        "Click **Credits** in the sidebar, then **Buy credits**, and **Manage spend cap** to set a spending limit: X charges each read to your app.",
        "Click **Sign in with X** here, and approve in the browser.",
    ]
    static let stepsNote = "A Native App has no secret: its Client ID is all Bastion needs. Each person who runs Bastion makes their own app."

    /// The browser's page once X sent it back to Bastion.
    @Sendable static func browserText(_ redirect: OAuthRedirect) -> String {
        redirect.error.isEmpty ? "Signed in to X. You can close this tab." : "X said: \(redirect.error). You can close this tab."
    }

    static func busyText(port: UInt16) -> String { "Another app holds port \(port). Close it and try again." }

    static let refusedPage = "The host gave a sign-in page that Bastion does not open."

    /// X's page of a sign-in and its `state`, or nil when the host gave another address: only
    /// `https://x.com/i/oauth2/authorize`, with no port and no user, and a `state` to wait for (CONTRACTS-18.md 3.2).
    static func signInPage(_ address: String) -> (page: URL, state: String)? {
        guard let page = URL(string: address), let parts = URLComponents(url: page, resolvingAgainstBaseURL: false),
            parts.scheme == "https", parts.host == "x.com", parts.port == nil, parts.user == nil, parts.password == nil,
            parts.path == "/i/oauth2/authorize",
            let state = parts.queryItems?.first(where: { $0.name == "state" })?.value, !state.isEmpty
        else { return nil }
        return (page, state)
    }
}

/// Where the ElevenLabs key comes from: its API keys page, and the permissions Talk uses (the signed address and the
/// talks of ElevenAgents, the list of Voices; Write lets `deploy/voice-agent/apply.sh` make the agent with the same key).
enum VaultElevenLabs {
    static let steps = [
        "Open [API keys](https://elevenlabs.io/app/developers/api-keys) on ElevenLabs and click **Create Key**.",
        "Keep **Restrict Key** on. An original key used only for Talk through ElevenAgents needs **ElevenAgents** Write and **Voices** Read.",
        "Enable **Text to Speech** for a key that speaks directly or serves as an alternative. Leave unused permissions at No Access.",
        "Click **Create Key**, copy the key into the field of ElevenLabs above, and Save.",
    ]
    static let note = "For first setup, create the agent with `deploy/voice-agent/apply.sh` and enter its ID and key in the Vault on that Mac. To replace a configured key, keep the same agent."
}

/// One row of the Vault as the page draws it.
struct VaultRow: Equatable, Identifiable {
    let id: String
    /// The host the row was drawn for: its actions go there or nowhere.
    let hostID: String
    let name: String
    /// What it is for: "Bookmarks from X", "Talk, the voice agent", "Added by you".
    let use: String
    /// As the engine sends it; empty: not set.
    let masked: String
    let builtin: Bool
    /// The field shows: a built-in row that is not set, or Replace was clicked.
    let editing: Bool
    /// The field takes the keyboard when it shows: Replace was clicked.
    let focusesField: Bool
    /// Save or Remove on its way: "Saving…", "Removing…".
    let busy: String?
    /// Why the host refused the row's last action.
    let error: String?
    /// Remove was clicked: the question in the row.
    let question: String?
    var visit = 0

    var isSet: Bool { !masked.isEmpty }
    var mark: VaultMark { id == VaultX.keyID ? .x : id == VaultX.elevenLabsID ? .elevenLabs : .key }
    /// What the empty field says.
    var placeholder: String { id == VaultX.keyID ? "Client ID" : "Paste the key" }
    var fieldLabel: String { id == VaultX.keyID ? "The Client ID of your X app" : "The \(name) key" }
    /// What the row's How opens: where to get the key, step by step, with the link of each page. A key of the
    /// owner's has none: Bastion does not know where it comes from.
    var guide: (steps: [String], note: String)? {
        switch id {
        case VaultX.keyID: (VaultX.steps, VaultX.stepsNote)
        case VaultX.elevenLabsID: (VaultElevenLabs.steps, VaultElevenLabs.note)
        default: nil
        }
    }
}

/// The line under the X row: the account of `read_x_account`, or the sign-in that runs.
enum VaultAccountLine: Equatable {
    /// No Client ID yet: nothing to sign in with.
    case noClientID
    /// Not signed in: Sign in with X, with the host's problem ("Sign in to X again.") in the warning color.
    case signedOut(problem: String)
    /// The browser is on X's page: "Waiting for X…" and Cancel.
    case waiting
    /// X sent the owner back: `finish_x_login` is on its way.
    case finishing
    case signedIn(VaultSignedIn)
}

struct VaultSignedIn: Equatable {
    /// "Signed in as @jordan_builds".
    let title: String
    /// "Last sync: 2 new · 3 reads · 14:02".
    let sync: String
    /// The host's words when the last sync stopped early, in the warning color.
    let problem: String
    /// The account's initial, drawn while its photo is not read.
    let initial: String
    let photo: NSImage?
}

/// What the page shows at one moment.
struct VaultPageFacts: Equatable {
    enum Phase: Equatable {
        /// The app knows no host.
        case noHost
        case notConnected
        /// The first list of the host is on its way.
        case reading
        case failed(String)
        /// The host's engine is older than these commands.
        case outdated
        case shown
    }

    var hosts: [VaultHost] = []
    var hostID: String?
    var phase = Phase.noHost
    var visit = 0
    /// X, then ElevenLabs.
    var builtins: [VaultRow] = []
    /// The owner's keys, in the order they were added.
    var keys: [VaultRow] = []
    var pools: [BNVaultPool] = []
    var inactivePools: [BNVaultPool] = []
    var poolEdit: VaultPoolEdit?
    var poolEditExpired = false
    var poolEnabled = false
    var checkedOrderListing: Int?
    var poolBusy: String?
    var poolErrors: [String: String] = [:]
    var checkable: Set<String> = []
    var listing = 0
    var checks: [VaultKeyCheck: VaultKeyCheck.Status] = [:]
    var checking = false
    var voiceSetup: VaultVoiceSetup?
    var refreshError: String?
    /// Nil while the account is read.
    var account: VaultAccountLine?
    /// Why the host refused the last sign-in, sign-out or read of the account.
    var accountError: String?
    /// "Signing out…".
    var accountBusy: String?
    /// The row whose How is open: one at a time.
    var howOpen: String?
    /// X's How is open.
    var stepsOpen: Bool { howOpen == VaultX.keyID }
    /// "Add a key" is open, with its state.
    var adding = false
    var addBusy: String?
    var addError: String?
    var savedKeyRow: String?

    var host: VaultHost? { hosts.first { $0.id == hostID } }
    var hostName: String { host?.name ?? "" }

    func row(_ id: String) -> VaultRow? { (builtins + keys).first { $0.id == id } }
}

/// The Vault page of one app: the host chosen, its keys and account, and what is on its way.
@MainActor
final class VaultFeed: ObservableObject {
    @Published private(set) var facts = VaultPageFacts()
    /// What is typed in the fields, by row (`newName` and `newValue` for "Add a key"): only for the host shown.
    @Published private(set) var drafts: [String: String] = [:]
    let source: VaultSource
    var actions = VaultActions()
    /// The clock of "Last sync". A test gives its own.
    var now: @MainActor () -> Date = { Date() }

    static let newName = "vault.new.name"
    static let newValue = "vault.new.value"
    static let poolName = "vault.pool.name"
    static let poolValue = "vault.pool.value"
    static let voiceAgent = "vault.voice.agent"
    static let voiceKey = "vault.voice.key"
    private var poolEdit: VaultPoolEdit?
    private var poolEditExpired = false
    private var poolBusy: String?
    private var refreshAfterPool = false
    private var poolErrors: [String: String] = [:]
    private var checks: [VaultKeyCheck: VaultKeyCheck.Status] = [:]
    private var checking = false
    lazy var providers: VoiceProvidersFeed = {
        let feed = VoiceProvidersFeed(send: source.send)
        feed.vault = self
        return feed
    }()

    /// The host chosen in the picker; nil: the window's.
    private var chosen: String?
    private var hosts: [VaultHost] = []
    private var hostID: String?
    private var hostReady = false
    /// Grows at each change of host: an answer for an older one is dropped.
    private var visit = 0
    /// The newest command whose answer is the Vault, and the one shown: an older Vault never replaces a newer one.
    /// The same for the account.
    private var asked = 0
    private var applied = 0
    /// The action stays eligible only while its original editor is on this page.
    private var saveReceipt: (request: Int, row: String)?
    private var accountApplied = 0
    private var reading: Int?
    private var vault: BNVault?
    private var sawPoolSupport = false
    private var sawActivePools = false
    private var legacyVoiceSetup: BNVaultKey?
    private var sawCheckedProviderEdits = false
    private var sawCheckedOrder = false
    private var sawCheckedOriginalEdits = false
    private var checkedPoolEndpoints: [String: Set<String>] = [:]
    private var originals: [String: VaultOriginalEdit] = [:]
    // Secure field callbacks also expire on a change of editor or listing.
    private var originalVisit = -1
    private var listError: String?
    private var account: BNXAccount?
    private var accountError: String?
    private var accountBusy: String?
    private var editing: Set<String> = []
    private var focusing: Set<String> = []
    private var busy: [String: String] = [:]
    private var rowErrors: [String: String] = [:]
    private var confirming: (row: String, key: BNVaultKey, pool: BNVaultPool?)?
    private var adding = false
    private var addBusy: String?
    private var addError: String?
    private var howOpen: String?
    /// A sign-in that runs, numbered: a late step of an old one never touches a newer one.
    private struct SignIn {
        let number: Int
        let visit: Int
        var finishing = false
    }

    private var signIn: SignIn?
    private var signIns = 0
    /// The catcher of the sign-in that runs, and the one made last: a new sign-in waits until it let X's port go.
    private var catcher: OAuthCatcher?
    private var lastCatcher: OAuthCatcher?
    /// The photos read, by address.
    private var photos: [String: NSImage] = [:]
    private var photosAsked: Set<String> = []
    /// The pages that show the Vault now (the page, the results of a search).
    private var showing = 0

    private static var feeds: [ObjectIdentifier: VaultFeed] = [:]
    private weak var app: AppModel?

    /// The feed of `app`, made at the first ask. It reads the hosts again after each change of the app while a page
    /// shows them.
    static func of(_ app: AppModel) -> VaultFeed {
        feeds = feeds.filter { $0.value.app != nil }
        if let feed = feeds[ObjectIdentifier(app)], feed.app === app { return feed }
        let feed = VaultFeed(source: .app(app))
        feed.app = app
        feed.actions.open = { [weak app] in app?.openLoginPage($0) }
        feeds[ObjectIdentifier(app)] = feed
        let previous = app.onChange
        app.onChange = { [weak feed] in
            previous?()
            guard let feed else { return }
            if feed.showing > 0 {
                feed.hostsChanged()
            } else if let id = feed.hostID, feed.hostReady, feed.source.live?.changed(id) == true {
                feed.lostSession(id)
            }
        }
        return feed
    }

    init(source: VaultSource) {
        self.source = source
        source.live?.feed = self
    }

    // MARK: The page

    /// A page that shows the Vault comes: the hosts are read, and the Vault of the host again (another Mac may have
    /// changed it).
    func appeared() {
        showing += 1
        let shown = vault != nil
        hostsChanged()
        if shown, reading == nil { read() }
        publish()
    }

    func disappeared() {
        saveReceipt = nil
        showing = max(0, showing - 1)
        if showing == 0 {
            clearOriginals()
            retirePoolEdit()
        }
        if showing == 0 || !checks.isEmpty || facts.savedKeyRow != nil {
            checks = [:]
            publish()
        }
    }

    /// Reads the hosts again: a host that went is replaced by the window's, and a host that became ready is read.
    func hostsChanged() {
        hosts = source.hosts()
        let known = Set(hosts.map(\.id))
        let wanted = chosen.flatMap { known.contains($0) ? $0 : nil } ?? source.current().flatMap { known.contains($0) ? $0 : nil } ?? hosts.first?.id
        let ready = hosts.first { $0.id == wanted }?.isReady ?? false
        if !ready { saveReceipt = nil }
        if !ready { clearOriginals() }
        let local = hosts.first { $0.id == wanted }?.localConnection
        if wanted != hostID || local != facts.host?.localConnection || source.live?.changed(wanted) == true || (ready && !hostReady) {
            switchTo(wanted)
        } else if ready, vault == nil && reading == nil && listError == nil {
            listError = nil
            read()
        }
        hostReady = ready
        publish()
    }

    /// The picker. What was typed or asked for the host before is dropped, with nothing sent.
    func chooseHost(_ id: String) {
        guard id != hostID, hosts.contains(where: { $0.id == id }) else { return }
        chosen = id
        switchTo(id)
        publish()
    }

    /// "Try again" after a list that failed.
    func reload() {
        listError = nil
        read()
        publish()
    }

    /// A callback can win the race with AppModel's next view update.
    func lostSession(_ id: String) {
        guard id == hostID, hostReady, let index = hosts.firstIndex(where: { $0.id == id }) else { return }
        hosts[index] = VaultHost(id: id, name: hosts[index].name, isReady: false, needsReview: true)
        switchTo(id)
        publish()
    }

    /// SwiftUI can deliver the final edit of a field after it was removed.
    func during(_ visit: Int, _ action: () -> Void) {
        if self.visit == visit || originalVisit == visit { action() }
    }

    func requireCurrent(_ id: String) -> Bool {
        guard id == hostID else { return false }
        guard source.live?.accepts(id) != false else {
            lostSession(id)
            return false
        }
        return true
    }

    private func switchTo(_ id: String?) {
        saveReceipt = nil
        stopSignIn()
        poolEdit = nil
        poolEditExpired = false
        poolBusy = nil
        checks = [:]
        checking = false
        refreshAfterPool = false
        poolErrors = [:]
        if hostID != nil { providers.leaveHost() }
        visit += 1
        hostID = id
        vault = nil
        sawPoolSupport = false
        sawActivePools = false
        legacyVoiceSetup = nil
        sawCheckedProviderEdits = false
        sawCheckedOrder = false
        sawCheckedOriginalEdits = false
        checkedPoolEndpoints = [:]
        clearOriginals()
        listError = nil
        reading = nil
        account = nil
        accountError = nil
        accountBusy = nil
        editing = []
        focusing = []
        busy = [:]
        rowErrors = [:]
        confirming = nil
        adding = false
        addBusy = nil
        addError = nil
        drafts = [:]
        hostReady = hosts.first { $0.id == id }?.isReady ?? false
        source.live?.select(hostReady ? id : nil)
        if source.live != nil {
            photos = [:]
            photosAsked = []
        }
        if hostReady { read() }
    }

    private func read(includeAccount: Bool = true, excluding secret: String = "", owner: String = "", reopenFailedAdd: Bool = false) {
        clearOriginals()
        guard let hostID, hosts.first(where: { $0.id == hostID })?.isReady == true else { return }
        checks = [:]
        if poolEdit?.mode == .removeInactive { clearPoolEdit() }
        // A list can finish before the host validates a key and supersede the save's reply.
        if poolBusy != nil {
            refreshAfterPool = true
            return
        }
        let retry = reopenFailedAdd && poolEdit?.mode == .add ? poolEdit?.pool : nil
        retirePoolEdit()
        confirming = nil
        reading = asked + 1
        sendForVault(.listVault(BNListVault()), to: hostID, validating: { result in
            guard case .vault(let list) = result else { return true }
            return Self.safeLabels(in: list, value: secret, owner: owner)
        }) { [weak self] failure in
            self?.listError = Self.redactedFailure(failure, value: secret, owner: owner)
        } done: { [weak self] taken in
            // A deferred read after a refused Add keeps the validation error, never the old field bindings.
            guard taken, let retry, let self, self.showing > 0, self.reading == nil, self.poolEditExpired,
                  self.poolErrors[retry.statusID] != nil, self.vault?.pools.contains(retry) == true else { return }
            self.poolEdit = VaultPoolEdit(hostID: hostID, pool: retry, keyID: "", mode: .add)
            self.poolEditExpired = false
        }
        if includeAccount { readAccount() }
    }

    /// Azure and OpenRouter answer with provider metadata. Their priority lists come from the Vault.
    func providerChanged(on host: String, refresh: Bool, excluding secret: String = "") {
        guard host == hostID else { return }
        checks = [:]
        if refresh {
            retirePoolEdit()
            poolErrors = [:]
            vault?.pools = []
            vault?.inactivePools = []
            read(includeAccount: false, excluding: secret)
        }
        publish()
    }

    private func readAccount() {
        guard let hostID else { return }
        sendForAccount(.readXAccount(BNReadXAccount()), to: hostID)
    }

    // MARK: Typing

    /// What a field holds now.
    func draft(_ row: String) -> String { drafts[row] ?? "" }

    /// A field of a row drawn for `hostID` changed. A field of another host types nothing.
    func type(_ text: String, row: String, hostID: String) {
        guard requireCurrent(hostID), drafts[row] != text else { return }
        if row == Self.newName || row == Self.newValue {
            guard adding, addBusy == nil else { return }
        }
        if row == VaultX.elevenLabsID || BastionID.isValid(row) {
            guard let shown = facts.row(row), shown.editing, shown.busy == nil else { return }
            if shown.isSet, !currentOriginal(row, on: hostID) {
                rejectOriginal(row)
                return
            }
        }
        drafts[row] = text.isEmpty ? nil : text
    }

    /// The value of a field as Save sends it: without the spaces and line ends around it, as the host trims it.
    static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    // MARK: Local ElevenLabs setup

    func typeVoice(_ text: String, agent: Bool, setup: VaultVoiceSetup) {
        guard facts.voiceSetup == setup, facts.poolEnabled else { return }
        type(text, row: agent ? Self.voiceAgent : Self.voiceKey, hostID: setup.hostID)
    }

    private func clearVoiceDrafts() {
        drafts[Self.voiceAgent] = nil
        drafts[Self.voiceKey] = nil
    }

    func cancelVoiceSetup(_ setup: VaultVoiceSetup) {
        guard facts.voiceSetup == setup else { return }
        clearVoiceDrafts()
        rowErrors[VaultX.elevenLabsID] = nil
        publish()
    }

    func canSetUpVoice(_ setup: VaultVoiceSetup) -> Bool {
        facts.voiceSetup == setup && facts.poolEnabled && facts.poolEdit == nil
            && !Self.trimmed(draft(Self.voiceAgent)).isEmpty && !Self.trimmed(draft(Self.voiceKey)).isEmpty
    }

    func setUpVoice(_ setup: VaultVoiceSetup) {
        // The socket may have been replaced while this form still showed the previous visit.
        hostsChanged()
        guard canSetUpVoice(setup) else { return }
        let id = VaultX.elevenLabsID
        let agent = Self.trimmed(draft(Self.voiceAgent))
        let key = Self.trimmed(draft(Self.voiceKey))
        clearVoiceDrafts()
        if let reason = entryRefusal(value: key, name: facts.row(id)?.name ?? "", pool: setup.inactive)
            ?? Self.refusal(value: key) ?? VaultVoiceSetup.refusal(agent: agent, key: key) {
            rowErrors[id] = reason
            publish()
            return
        }
        var action = BNConfigureElevenLabs()
        action.settings.agentID = agent
        action.settings.apiKey = key
        if let inactive = setup.inactive { action.inactive = inactive }
        let change = BNChangeVaultPool.with { $0.providerID = id; $0.configureElevenlabs = action }
        busy[id] = "Setting up…"
        rowErrors[id] = nil
        poolBusy = id
        sendForVault(.changeVaultPool(change), to: setup.hostID) { [weak self] failure in
            self?.rowErrors[id] = failure
        } done: { [weak self] taken in
            guard let self else { return }
            self.busy[id] = nil
            self.poolBusy = nil
            // A legacy setup can consume a dormant list and acknowledge just the newly configured original.
            if taken, setup.inactive != nil, setup.visit == self.visit, !self.sawActivePools,
               !self.sawCheckedProviderEdits, !self.sawCheckedOrder, !self.sawCheckedOriginalEdits,
               let vault = self.vault, vault.pools.isEmpty, vault.inactivePools.isEmpty,
               let host = self.facts.host, host.localConnection == setup.connection {
                self.legacyVoiceSetup = VaultOriginalEdit(id, host: host, visit: self.visit, listing: self.applied, vault: vault)?.row
            }
            if self.refreshAfterPool || !taken {
                self.refreshAfterPool = false
                self.read(excluding: key)
            }
        }
        publish()
    }

    // MARK: The rows

    private func clearOriginals() {
        originalVisit -= 1
        for id in originals.keys {
            drafts[id] = nil
            editing.remove(id)
            focusing.remove(id)
        }
        originals = [:]
    }

    private func original(_ row: String, on hostID: String) -> VaultOriginalEdit? {
        guard showing > 0, hostReady, reading == nil, listError == nil,
              let host = facts.host, host.id.utf8.elementsEqual(hostID.utf8), host.isReady,
              source.hosts().filter({ $0.id == hostID }) == [host],
              source.live?.accepts(hostID) != false, let vault,
              !sawCheckedOriginalEdits || vault.checkedOriginalEdits,
              let edit = VaultOriginalEdit(row, host: host, visit: visit, listing: applied, vault: vault),
              !sawPoolSupport || edit.pool != nil || edit.row == legacyVoiceSetup else { return nil }
        return edit
    }

    private func currentOriginal(_ row: String, on hostID: String) -> Bool {
        guard let shown = originals[row], shown == original(row, on: hostID) else { return false }
        return shown.pool.map { vault?.matchesActive($0) == true } ?? true
    }

    private func rejectOriginal(_ row: String) {
        originalVisit -= 1
        originals[row] = nil
        editing.remove(row)
        focusing.remove(row)
        drafts[row] = nil
        rowErrors[row] = VaultOriginalEdit.review
        publish()
    }

    /// "Replace": the row's field opens, empty, and takes the keyboard.
    func replace(_ row: String, hostID: String) {
        guard poolBusy == nil, requireCurrent(hostID), facts.row(row)?.isSet == true, busy[row] == nil else { return }
        saveReceipt = nil
        if row != VaultX.keyID {
            guard facts.poolEnabled, let shown = original(row, on: hostID) else {
                rejectOriginal(row)
                return
            }
            originalVisit -= 1
            originals[row] = shown
        }
        editing.insert(row)
        focusing.insert(row)
        drafts[row] = nil
        rowErrors[row] = nil
        confirming = nil
        publish()
    }

    /// "Cancel" of Replace, or Escape in the field: what was typed goes, unsent.
    func cancelEdit(_ row: String, hostID: String) {
        guard hostID == self.hostID else { return }
        saveReceipt = nil
        if originals.removeValue(forKey: row) != nil { originalVisit -= 1 }
        editing.remove(row)
        focusing.remove(row)
        drafts[row] = nil
        rowErrors[row] = nil
        publish()
    }

    /// Save of a row: what its field holds goes to the host the row was drawn for, and leaves the field at once.
    func save(_ row: String, hostID: String) {
        if row == VaultX.elevenLabsID, facts.voiceSetup != nil { return }
        guard poolBusy == nil, requireCurrent(hostID), let shown = facts.row(row), !shown.isSet || shown.editing, busy[row] == nil else { return }
        if !shown.isSet, row != VaultX.keyID {
            guard row == VaultX.elevenLabsID, shown.builtin, let vault,
                  vault.keys.count(where: { $0.keyID == row }) == 1,
                  !vault.pools.contains(where: { $0.providerID == row }),
                  !sawCheckedOriginalEdits || (vault.checkedOriginalEdits && facts.poolEnabled) else {
                rejectOriginal(row)
                return
            }
        }
        if shown.isSet, row != VaultX.keyID, !facts.poolEnabled || !currentOriginal(row, on: hostID) {
            rejectOriginal(row)
            return
        }
        let value = Self.trimmed(draft(row))
        guard !value.isEmpty else { return }
        drafts[row] = nil
        if let refusal = entryRefusal(value: value, name: shown.name, pool: originals[row]?.pool,
                                      speechKey: Self.speechKey(value, owner: shown.name))
            ?? Self.refusal(value: value) {
            rowErrors[row] = refusal
            publish()
            return
        }
        busy[row] = "Saving…"
        rowErrors[row] = nil
        var set = BNSetVaultKey()
        set.keyID = row
        set.value = value
        let reviewed = originals[row]
        let command: BNCommand.OneOf_Body
        if let reviewed, reviewed.checked {
            guard let pool = reviewed.pool else {
                busy[row] = nil
                rejectOriginal(row)
                return
            }
            var change = BNChangeVaultPool()
            change.providerID = row
            change.replaceOriginal.expected = pool
            change.replaceOriginal.replacement = set
            command = .changeVaultPool(change)
        } else {
            command = .setVaultKey(set)
        }
        if reviewed != nil { originalVisit -= 1 }
        sendForVault(command, to: hostID, replacing: reviewed) { [weak self] failure in
            self?.rowErrors[row] = failure
        } done: { [weak self] taken in
            self?.busy[row] = nil
            guard taken else {
                if let self, let reviewed, reviewed.checked, reviewed == self.originals[row] {
                    self.rejectOriginal(row)
                    if self.reading == nil { self.read(includeAccount: false, excluding: value, owner: reviewed.row.name) }
                }
                return
            }
            self?.editing.remove(row)
            self?.focusing.remove(row)
            // A new Client ID signs X out, and makes the sign-in possible: the account is read again.
            if row == VaultX.keyID { self?.readAccount() }
        }
        publish()
    }

    /// Only a complete, current list can tell us that a host uses single keys.
    func canRemove(_ row: String, hostID: String) -> Bool {
        guard hostID == self.hostID, facts.poolEnabled, facts.row(row)?.isSet == true, let vault else { return false }
        if row == VaultX.keyID { return true }
        if vault.checkedOriginalEdits || sawCheckedOriginalEdits {
            return original(row, on: hostID)?.pool != nil
        }
        let rows = vault.keys.filter { $0.keyID == row }
        guard rows.count == 1, let key = rows.first, key.keyID.utf8.elementsEqual(row.utf8),
              key.builtin == (row == VaultX.elevenLabsID) else { return false }
        if vault.pools.isEmpty && vault.inactivePools.isEmpty { return !sawPoolSupport }
        // Older lists can lack revision times and primary flags. They still identify the original by ID and mask.
        guard let pool = facts.pools.first(where: { $0.providerID == row }),
              pool.providerID.utf8.elementsEqual(row.utf8), pool.endpoint.isEmpty, vault.matchesActive(pool),
              let primary = pool.keys.first(where: { $0.keyID == "primary" }),
              primary.masked.utf8.elementsEqual(key.masked.utf8) else { return false }
        return key.setMs == 0 || primary.setMs == key.setMs
    }

    func providerSave(_ row: BNVoiceProvider, hostID: String) -> VaultProviderSave? {
        guard self.hostID == hostID, hostReady, facts.poolEnabled, reading == nil, listError == nil, let vault,
              !sawCheckedProviderEdits || vault.checkedProviderEdits else { return nil }
        return VaultProviderSave(hostID: hostID, visit: visit, listing: applied, row: row, vault: vault)
    }

    /// A filtered list can omit an existing provider. Only the original response can establish legacy support.
    func providerRemoval(_ row: BNVoiceProvider, hostID: String) -> VoiceProvidersState.Removal? {
        guard self.hostID == hostID, hostReady, facts.poolEnabled, reading == nil, listError == nil,
              let vault, !row.builtIn, VaultKeyCheck.masked(row.masked) else { return nil }
        switch row.providerID {
        case "azure":
            let resource = BNVaultPool.with { $0.providerID = row.providerID; $0.endpoint = row.endpoint }
            guard resource.azureResource != nil else { return nil }
        case "openrouter": guard row.endpoint.isEmpty else { return nil }
        default: return nil
        }
        if !sawPoolSupport, !vault.checkedProviderEdits, vault.pools.isEmpty, vault.inactivePools.isEmpty {
            return .init(provider: row, pool: nil, listing: applied)
        }
        guard let pool = vault.pools.first(where: { $0.providerID == row.providerID }),
              vault.supportsCheck(pool), pool.endpoint.utf8.elementsEqual(row.endpoint.utf8),
              let primary = pool.keys.first(where: { $0.keyID == "primary" }),
              primary.masked.utf8.elementsEqual(row.masked.utf8) else { return nil }
        return .init(provider: row, pool: pool, listing: applied)
    }

    /// "Remove": the question, in the row.
    func askRemove(_ row: String, hostID: String) {
        guard requireCurrent(hostID), canRemove(row, hostID: hostID), let key = vault?.keys.first(where: { $0.keyID == row }) else { return }
        saveReceipt = nil
        let pool = facts.pools.first { $0.providerID == row }
        confirming = (row, key, pool)
        publish()
    }

    /// "Keep": nothing is sent.
    func keep() {
        confirming = nil
        publish()
    }

    /// The answer to the question: sent to the host it was asked for, if the page still shows it.
    func confirmRemove(_ row: String, hostID: String) {
        guard poolBusy == nil, requireCurrent(hostID), let shown = confirming, shown.row == row else { return }
        confirming = nil
        guard canRemove(row, hostID: hostID), let key = facts.row(row),
              shown.key == vault?.keys.first(where: { $0.keyID == row }),
              shown.pool == facts.pools.first(where: { $0.providerID == row }) else {
            publish()
            return
        }
        busy[row] = "Removing…"
        rowErrors[row] = nil
        let command: BNCommand.OneOf_Body
        if let pool = shown.pool, row == VaultX.elevenLabsID {
            command = .changeVaultPool(.with {
                $0.providerID = row
                $0.removeOriginal = pool
            })
        } else if let pool = shown.pool, !key.builtin {
            // An older host must refuse this action instead of ignoring a guard on remove_vault_key.
            command = .changeVaultPool(.with {
                $0.providerID = row
                $0.removeCustom = pool
            })
        } else {
            command = .removeVaultKey(.with { $0.keyID = row })
        }
        sendForVault(command, to: hostID) { [weak self] failure in
            self?.rowErrors[row] = failure
        } done: { [weak self] taken in
            self?.busy[row] = nil
            guard taken else {
                if shown.pool != nil { self?.read(includeAccount: false) }
                return
            }
            self?.editing.remove(row)
            self?.focusing.remove(row)
            self?.drafts[row] = nil
            // No Client ID: X is signed out.
            if row == VaultX.keyID { self?.readAccount() }
        }
        publish()
    }

    /// The question before Remove: the owner's key by its name; X and ElevenLabs with what goes with them.
    static func question(id: String, name: String) -> String {
        switch id {
        case VaultX.keyID: "Remove the Client ID of X from the Vault? Bastion signs out of X."
        case VaultX.elevenLabsID: "Remove the ElevenLabs key from the Vault? Talk stops until a key is set again."
        default: "Remove \(name) from the Vault?"
        }
    }

    /// What the host would refuse of a value, said before it is sent (the host's own words, CONTRACTS-18.md 2.2):
    /// a value too long never travels.
    static func refusal(value: String) -> String? {
        value.utf8.count > Limits.vaultValueMaxBytes ? "This key is too long." : nil
    }

    static func nameMatchesValue(_ name: String, _ value: String) -> Bool {
        BNVaultKey.isExposed(value, in: [name])
    }

    // Only the legacy Speech entry sends the part after the first colon as a credential.
    private static func speechKey(_ value: String, owner: String) -> String {
        guard owner.lowercased() == "azure speech", value.unicodeScalars.allSatisfy(\.isASCII),
              let match = value.wholeMatch(of: /[a-zA-Z0-9]+:([!-~]+)/) else { return "" }
        return String(match.1)
    }

    func entryRefusal(value: String, name: String, pool: BNVaultPool? = nil, speechKey: String = "") -> String? {
        guard !value.isEmpty else { return nil }
        let labels = [name, "Primary"] + facts.keys.map(\.name)
            + (facts.pools + facts.inactivePools).flatMap { $0.keys.map(\.name) }
        return Self.nameRefusal(value: value, names: labels, pool: pool)
            ?? Self.nameRefusal(value: speechKey, names: labels, pool: pool)
    }

    /// Checked writes send the reviewed labels back to the host, even on a value-only replacement.
    static func nameRefusal(value: String, names: [String], pool: BNVaultPool? = nil, inactive: [BNVaultPool] = []) -> String? {
        guard !value.isEmpty else { return nil }
        func matches(_ list: BNVaultPool) -> Bool {
            nameMatchesValue(list.name, value) || list.keys.contains { nameMatchesValue($0.name, value) }
        }
        guard names.contains(where: { nameMatchesValue($0, value) }) || pool.map({ matches($0) }) == true
            || inactive.contains(where: { matches($0) })
        else { return nil }
        return "A public name can’t match the key. Choose a different name or key."
    }

    // MARK: API key priority

    func canCheckKey(on hostID: String) -> Bool {
        let provider = providers.state(hostID)
        return showing > 0 && self.hostID == hostID && facts.poolEnabled && poolEdit == nil
            && editing.isEmpty && confirming == nil && drafts.isEmpty && !adding
            && provider.editing == nil && provider.confirming == nil && provider.busy == nil
    }

    func checkKey(_ keyID: String, in pool: BNVaultPool, hostID: String, listing: Int) {
        guard requireCurrent(hostID), canCheckKey(on: hostID), source.canCheck(hostID), listing == applied,
              accepts(pool, hostID: hostID), vault?.supportsCheck(pool) == true,
              pool.keys.contains(where: { $0.keyID.utf8.elementsEqual(keyID.utf8) }) else { return }
        let check = VaultKeyCheck(providerID: pool.providerID, keyID: keyID)
        let command = BNChangeVaultPool.with {
            $0.providerID = pool.providerID
            $0.endpoint = pool.endpoint
            $0.verify.keyID = keyID
            $0.verify.expected = pool
        }
        let visit = visit
        checks[check] = .checking
        checking = true
        poolBusy = pool.statusID
        publish()
        // A check does not change the Vault. Never replace the listing or display
        // the host's words, even if an older engine returns an unexpected reply.
        source.send(hostID, .changeVaultPool(command)) { [weak self] answer in
            guard let self, self.visit == visit, self.requireCurrent(hostID) else { return }
            self.poolBusy = nil
            self.checking = false
            if self.refreshAfterPool {
                self.refreshAfterPool = false
                self.read()
            } else if self.checks[check] == .checking, self.source.canCheck(hostID),
                      self.applied == listing, self.vault?.supportsCheck(pool) == true {
                let status: VaultKeyCheck.Status
                switch answer {
                case .success(.vault(let reply)):
                    if reply.pools != self.vault?.pools { self.checks = [:] }
                    status = reply.supportsCheck(pool) ? .accepted : .failed(.changed)
                case .failure(let failure): status = .failed(.reason(failure.text))
                case .success: status = .failed(.unconfirmed)
                }
                if status == .failed(.changed) { self.checks = [:] }
                self.checks[check] = status
            }
            self.publish()
        }
    }

    private func accepts(_ pool: BNVaultPool, hostID: String, inactive: Bool = false) -> Bool {
        let lists = inactive ? facts.inactivePools : facts.pools
        return hostID == self.hostID && facts.poolEnabled && lists.contains(pool) && poolBusy == nil
    }

    private func canEditPool(_ pool: BNVaultPool, hostID: String, inactive: Bool) -> Bool {
        guard accepts(pool, hostID: hostID, inactive: inactive) else { return false }
        guard let live = source.live else { return true }
        guard live.accepts(hostID), live.hasSnapshot(hostID) else { return false }
        guard live.reviewsEdits else { return true }
        guard let vault, pool.checkedEdits, pool.unknownFields.data.isEmpty,
              pool.keys.allSatisfy({ $0.unknownFields.data.isEmpty }) else { return false }
        return inactive ? Self.inactiveIndex(pool, in: vault) != nil : vault.matchesActive(pool)
    }

    func poolEditAction(
        _ mode: VaultPoolEdit.Mode, keyID: String = "", in pool: BNVaultPool, hostID: String, shown: VaultPageFacts
    ) -> () -> Void {
        { [weak self, visit = shown.visit, listing = shown.listing] in
            guard let self, showing > 0, visit == self.visit, listing == applied else { return }
            editPool(mode, keyID: keyID, in: pool, hostID: hostID)
        }
    }

    func editPool(_ mode: VaultPoolEdit.Mode, keyID: String = "", in pool: BNVaultPool, hostID: String) {
        guard requireCurrent(hostID), canEditPool(pool, hostID: hostID, inactive: mode == .removeInactive), poolEdit == nil else { return }
        if mode == .add {
            guard keyID.isEmpty else { return }
        } else {
            guard !keyID.isEmpty, pool.keys.contains(where: { $0.keyID.utf8.elementsEqual(keyID.utf8) }),
                  keyID != "primary" || mode == .rename else { return }
        }
        let edit = VaultPoolEdit(hostID: hostID, pool: pool, keyID: keyID, mode: mode)
        saveReceipt = nil
        poolEdit = edit
        poolEditExpired = false
        poolErrors[pool.statusID] = nil
        if mode == .rename { drafts[Self.poolName] = edit.name }
        publish()
    }

    func typePool(_ text: String, secure: Bool, edit: VaultPoolEdit) {
        guard poolEdit == edit, poolBusy == nil, secure ? edit.needsValue : edit.needsName else { return }
        type(text, row: secure ? Self.poolValue : Self.poolName, hostID: edit.hostID)
    }

    private func retirePoolEdit() {
        guard poolEdit != nil, poolBusy == nil else { return }
        poolEditExpired = true
        clearPoolEdit()
    }

    private func clearPoolEdit() {
        poolEdit = nil
        drafts[Self.poolValue] = nil
        drafts[Self.poolName] = nil
    }

    func cancelPoolEdit(_ edit: VaultPoolEdit) {
        guard poolEdit == edit, poolBusy == nil else { return }
        clearPoolEdit()
        poolErrors[edit.pool.statusID] = nil
        publish()
    }

    func canSavePoolEdit(_ edit: VaultPoolEdit) -> Bool {
        poolEdit == edit && canEditPool(edit.pool, hostID: edit.hostID, inactive: edit.mode == .removeInactive)
            && (!edit.needsName || !Self.trimmed(draft(Self.poolName)).isEmpty)
            && (!edit.needsValue || !Self.trimmed(draft(Self.poolValue)).isEmpty)
    }

    func savePoolEdit(_ edit: VaultPoolEdit) {
        guard poolEdit == edit, requireCurrent(edit.hostID), canSavePoolEdit(edit) else { return }
        if edit.mode == .remove || edit.mode == .removeInactive {
            changePool(edit.mode == .remove ? .removeID(edit.keyID) : .removeInactiveID(edit.keyID), pool: edit.pool, hostID: edit.hostID)
            return
        }
        let name = edit.needsName ? Self.trimmed(draft(Self.poolName)) : edit.name
        let value = edit.needsValue ? Self.trimmed(draft(Self.poolValue)) : ""
        let speechKey = Self.speechKey(value, owner: edit.pool.name)
        if edit.needsName && (Self.nameMatchesValue(name, value) || Self.nameMatchesValue(name, speechKey)) {
            drafts[Self.poolName] = nil
        }
        if edit.needsValue { drafts[Self.poolValue] = nil }
        if let reason = entryRefusal(value: value, name: name, pool: edit.pool, speechKey: speechKey)
            ?? (name.utf8.count > Limits.vaultNameMaxBytes ? "This name is too long." : Self.refusal(value: value)) {
            poolErrors[edit.pool.statusID] = reason
            publish()
            return
        }
        var set = BNSetVaultKey()
        set.keyID = edit.keyID
        set.name = name
        set.value = value
        changePool(.save(set), pool: edit.pool, hostID: edit.hostID)
    }

    func movePoolKey(_ id: String, up: Bool, in pool: BNVaultPool, hostID: String) {
        movePoolKey(id, move: up ? .up : .down, in: pool, hostID: hostID)
    }

    func movePoolKey(_ id: String, move: KeyPriorityMove, in pool: BNVaultPool, hostID: String, listing: Int? = nil) {
        // A refresh can restore the exact same order while an old control is still retained.
        if let listing, showing == 0 || listing != applied { return }
        guard requireCurrent(hostID), accepts(pool, hostID: hostID), poolEdit == nil, let vault else { return }
        if move == .first || move == .last {
            guard vault.checkedOrder, listing != nil else { return }
        }
        let ids = pool.keys.map(\.keyID)
        guard let next = move.order(ids, moving: id) else { return }
        var order = BNVaultKeyOrder()
        order.previousIds = ids
        order.keyIds = next
        if vault.checkedOrder {
            guard vault.matchesActive(pool), !pool.providerID.isEmpty,
                  pool.providerID == "azure" ? pool.azureResource != nil : pool.endpoint.isEmpty else {
                poolErrors[pool.statusID] = "Refresh the Vault before changing key priority."
                publish()
                return
            }
            var checked = BNCheckedVaultOrder()
            checked.expected = pool
            checked.order = order
            changePool(.checkedOrder(checked), pool: pool, hostID: hostID)
        } else if sawCheckedOrder {
            poolErrors[pool.statusID] = "This host can no longer verify key priority. Refresh the Vault."
            publish()
        } else {
            changePool(.order(order), pool: pool, hostID: hostID)
        }
    }

    private func changePool(_ action: BNChangeVaultPool.OneOf_Action, pool: BNVaultPool, hostID: String) {
        if !pool.checkedEdits, checkedPoolEndpoints[pool.providerID]?.contains(pool.endpoint) == true {
            clearPoolEdit()
            poolErrors[pool.statusID] = "This host can no longer verify key edits. Refresh the Vault."
            publish()
            return
        }
        var command = BNChangeVaultPool()
        command.providerID = pool.providerID
        command.endpoint = pool.endpoint
        command.action = action
        if source.live?.reviewsEdits == true, poolEdit != nil {
            var reviewed = BNReviewedVaultEdit()
            reviewed.expected = pool
            switch action {
            case .save(let save): reviewed.save = save
            case .removeID(let id): reviewed.removeID = id
            case .removeInactiveID(let id): reviewed.removeInactiveID = id
            default: return
            }
            command.reviewedEdit = reviewed
        } else if pool.checkedEdits, let edit = poolEdit, !edit.keyID.isEmpty {
            guard let key = pool.keys.first(where: { $0.keyID == edit.keyID }) else { return }
            var checked = BNCheckedVaultEdit()
            checked.previousSetMs = key.setMs
            checked.previousName = key.name
            switch action {
            case .save(let save): checked.save = save
            case .removeID(let id): checked.removeID = id
            case .removeInactiveID(let id): checked.removeInactiveID = id
            case .order, .checkedOrder, .checked, .removeCustom, .removeOriginal, .configureElevenlabs, .configureProvider,
                 .verify, .replaceOriginal, .reviewedEdit: return
            }
            command.checked = checked
        }
        let changesRouting: Bool
        switch action {
        case .save(let key): changesRouting = !key.value.isEmpty
        case .order, .checkedOrder, .removeID: changesRouting = true
        default: changesRouting = false
        }
        var refreshOnFailure: Bool
        switch command.action {
        case .checked, .order, .checkedOrder: refreshOnFailure = true
        case .reviewedEdit: refreshOnFailure = poolEdit?.mode != .add
        default: refreshOnFailure = false
        }
        poolBusy = pool.statusID
        poolErrors[pool.statusID] = nil
        sendForVault(.changeVaultPool(command), to: hostID, validating: { [weak self] result in
            guard let self else { return false }
            guard case .vault(let reply) = result, self.acceptsPoolChange(action, in: pool, reply: reply) else {
                // A malformed acknowledgement cannot authorize another read or a retry.
                refreshOnFailure = false
                self.refreshAfterPool = false
                self.clearPoolEdit()
                return false
            }
            return true
        }) { [weak self] failure in
            self?.poolErrors[pool.statusID] = failure
        } done: { [weak self] taken in
            guard let self else { return }
            self.poolBusy = nil
            let secret = if case .save(let key) = action { key.value } else { "" }
            if taken {
                self.clearPoolEdit()
                if changesRouting { self.providers.poolChanged(hostID, provider: pool.providerID, excluding: secret) }
            }
            if self.refreshAfterPool {
                self.refreshAfterPool = false
                self.read(excluding: secret, owner: pool.name, reopenFailedAdd: !taken)
            } else if !taken, refreshOnFailure {
                self.read(includeAccount: false, excluding: secret, owner: pool.name)
            }
        }
        publish()
    }

    private func acceptsPoolChange(_ action: BNChangeVaultPool.OneOf_Action, in pool: BNVaultPool, reply: BNVault) -> Bool {
        guard let vault, reply.unknownFields.data.isEmpty else { return false }
        switch action {
        case .save(let save) where save.value.isEmpty:
            return Self.matchesPoolEdit(save.keyID, rename: save.name, in: pool, previous: vault, reply: reply)
        case .removeID(let id):
            return Self.matchesPoolEdit(id, in: pool, previous: vault, reply: reply)
        case .removeInactiveID(let id):
            return Self.matchesPoolEdit(id, inactive: true, in: pool, previous: vault, reply: reply)
        default: break
        }
        guard vault.matchesActive(pool),
              let updated = reply.pools.first(where: { $0.providerID == pool.providerID }),
              !pool.checkedEdits || updated.checkedEdits else { return false }
        var expected = pool
        expected.checkedEdits = updated.checkedEdits
        func ordered(_ order: BNVaultKeyOrder) -> Bool {
            expected.keys = order.keyIds.compactMap { id in pool.keys.first { $0.keyID == id } }
            return expected.keys.count == pool.keys.count && reply.matchesActive(expected)
        }
        switch action {
        case .checkedOrder(let checked): return reply.checkedOrder && ordered(checked.order)
        case .order(let order): return ordered(order)
        case .save(let save) where !save.value.isEmpty:
            let adding = save.keyID.isEmpty
            let index = adding ? pool.keys.count : pool.keys.firstIndex(where: { $0.keyID == save.keyID })
            guard let index, updated.keys.indices.contains(index) else { return false }
            let key = updated.keys[index]
            if updated.checkedEdits {
                let previous = adding ? 0 : pool.keys[index].setMs
                guard BastionID.isValid(key.keyID), key.setMs > 0, key.setMs > previous,
                      !reply.keys.contains(where: { $0.keyID == key.keyID }),
                      (reply.pools + reply.inactivePools).flatMap(\.keys).count(where: { $0.keyID == key.keyID }) == 1
                else { return false }
            }
            guard !key.builtin, key.keyID != "primary", key.unknownFields.data.isEmpty, key.setMs >= 0,
                  key.name.utf8.elementsEqual(save.name.utf8),
                  key.masked.utf8.elementsEqual(Self.expectedMask(save.value).utf8)
                    || (!updated.checkedEdits && key.masked == "••••"),
                  Self.safeBackupReply(reply, previous: vault, value: save.value, owner: pool.name)
            else { return false }
            if adding {
                guard !pool.keys.contains(where: { $0.name.lowercased() == key.name.lowercased() }),
                      key.use.isEmpty || key.use.utf8.elementsEqual(pool.name.utf8) else { return false }
                expected.keys.append(key)
            } else {
                expected.keys[index].masked = key.masked
                expected.keys[index].setMs = key.setMs
            }
            return reply.matchesActive(expected)
        default: return false
        }
    }

    private static func inactiveIndex(_ pool: BNVaultPool, in vault: BNVault) -> Int? {
        func sameResource(_ list: BNVaultPool) -> Bool {
            list.providerID == pool.providerID && list.endpoint == pool.endpoint
        }
        guard pool.isInactiveBackupList, !vault.pools.contains(where: sameResource),
              vault.inactivePools.count(where: sameResource) == 1,
              let index = vault.inactivePools.firstIndex(of: pool),
              Set(pool.keys.map(\.keyID)).count == pool.keys.count,
              pool.keys.allSatisfy({ VaultKeyCheck.masked($0.masked) }) else { return nil }
        do {
            return try vault.inactivePools[index].serializedData() == pool.serializedData() ? index : nil
        } catch {
            vaultLogger.error("Could not encode the masked Vault to verify inactive keys.")
            return nil
        }
    }

    /// Neither a label change nor a removal can introduce new values or revisions.
    private static func matchesPoolEdit(
        _ id: String, rename: String? = nil, inactive: Bool = false,
        in pool: BNVaultPool, previous: BNVault, reply: BNVault
    ) -> Bool {
        guard !pool.providerID.isEmpty, !id.isEmpty,
              let index = pool.keys.firstIndex(where: { $0.keyID.utf8.elementsEqual(id.utf8) }) else { return false }
        if pool.checkedEdits, id != "primary" {
            guard BastionID.isValid(id), !pool.keys[index].builtin, pool.keys[index].setMs > 0,
                  !previous.keys.contains(where: { $0.keyID == id }),
                  (previous.pools + previous.inactivePools).flatMap(\.keys).count(where: { $0.keyID == id }) == 1
            else { return false }
        }
        var expected = previous
        if inactive {
            guard let list = inactiveIndex(pool, in: previous) else { return false }
            expected.inactivePools[list].keys.remove(at: index)
            if expected.inactivePools[list].keys.isEmpty { expected.inactivePools.remove(at: list) }
        } else {
            guard previous.matchesActive(pool), let list = previous.pools.firstIndex(of: pool) else { return false }
            if let rename {
                guard !rename.utf8.elementsEqual(pool.keys[index].name.utf8),
                      !pool.keys.contains(where: { $0.keyID != id && $0.name.lowercased() == rename.lowercased() })
                else { return false }
                expected.pools[list].keys[index].name = rename
            } else {
                guard id != "primary" else { return false }
                expected.pools[list].keys.remove(at: index)
            }
        }
        // Swift string equality normalizes Unicode, while the host checks exact bytes.
        do {
            return try expected.serializedData() == reply.serializedData()
        } catch {
            vaultLogger.error("Could not encode the masked Vault to verify a key edit.")
            return false
        }
    }

    private static func fields(_ vault: BNVault) -> [String] {
        let lists = vault.pools + vault.inactivePools
        let keys = vault.keys + lists.flatMap(\.keys)
        return lists.flatMap { [$0.providerID, $0.endpoint, $0.name] }
            + keys.flatMap { [$0.keyID, $0.name, $0.use, $0.masked] }
    }

    static func safeLabels(in reply: BNVault, value: String, owner: String = "") -> Bool {
        guard !value.isEmpty else { return true }
        let bare = speechKey(value, owner: owner)
        return !fields(reply).contains { nameMatchesValue($0, value) || nameMatchesValue($0, bare) }
    }

    private static func safeBackupReply(_ reply: BNVault, previous: BNVault, value: String, owner: String) -> Bool {
        let rows = reply.keys + (reply.pools + reply.inactivePools).flatMap(\.keys)
        guard rows.allSatisfy({ $0.masked.isEmpty || VaultKeyCheck.masked($0.masked) }) else { return false }
        // Existing words and newly generated UUIDs can contain a short key by coincidence.
        let known = Set(fields(previous))
        let secrets = [value, speechKey(value, owner: owner)].filter { !$0.isEmpty }
        return fields(reply).allSatisfy { field in
            guard !secrets.contains(where: { nameMatchesValue(field, $0) }) else { return false }
            return known.contains(field) || BastionID.isValid(field)
                || !secrets.contains { field.range(of: $0, options: .caseInsensitive) != nil }
        }
    }

    // MARK: Add a key

    func add() {
        guard poolBusy == nil, let hostID, requireCurrent(hostID), vault != nil, !adding, addBusy == nil else { return }
        saveReceipt = nil
        adding = true
        addError = nil
        confirming = nil
        publish()
    }

    func cancelAdd() {
        saveReceipt = nil
        adding = false
        addError = nil
        drafts[Self.newName] = nil
        drafts[Self.newValue] = nil
        publish()
    }

    /// Save of "Add a key": its name and value go to the host the row was drawn for.
    func saveNew(hostID: String) {
        guard poolBusy == nil, requireCurrent(hostID), adding, addBusy == nil else { return }
        let name = Self.trimmed(draft(Self.newName))
        let value = Self.trimmed(draft(Self.newValue))
        guard !name.isEmpty, !value.isEmpty else { return }
        if Self.nameMatchesValue(name, value) { drafts[Self.newName] = nil }
        drafts[Self.newValue] = nil
        if let refusal = entryRefusal(value: value, name: name, speechKey: Self.speechKey(value, owner: name))
            ?? (name.utf8.count > Limits.vaultNameMaxBytes ? "Give the key a name." : Self.refusal(value: value)) {
            addError = refusal
            publish()
            return
        }
        addBusy = "Saving…"
        addError = nil
        var set = BNSetVaultKey()
        set.name = name
        set.value = value
        sendForVault(.setVaultKey(set), to: hostID) { [weak self] failure in
            self?.addError = failure
        } done: { [weak self] taken in
            self?.addBusy = nil
            guard taken, let self else { return }
            self.adding = false
            self.drafts[Self.newName] = nil
        }
        publish()
    }

    // MARK: X

    /// X's How.
    func toggleSteps() {
        toggleHow(VaultX.keyID)
    }

    /// A row's How: opens its steps under it, and closes the ones open under another row.
    func toggleHow(_ id: String) {
        howOpen = howOpen == id ? nil : id
        publish()
    }

    func copyCallback() {
        actions.copy(VaultX.callbackURI)
    }

    /// A link of the steps (console.x.com, ElevenLabs' API keys): in the browser, as an https address only.
    func open(_ url: URL) {
        guard url.scheme?.lowercased() == "https", url.host != nil else { return }
        actions.open(url)
    }

    /// "Sign in with X" (3.2): the catcher listens on X's port, the host gives X's page, the browser opens it, the
    /// catcher takes the redirect, and the host finishes with its code. One at a time.
    func signIn(hostID: String) {
        guard requireCurrent(hostID), signIn == nil, accountBusy == nil, facts.row(VaultX.keyID)?.isSet == true else { return }
        signIns += 1
        let number = signIns
        signIn = SignIn(number: number, visit: visit)
        accountError = nil
        publish()
        Task { [weak self] in await self?.runSignIn(number: number, hostID: hostID) }
    }

    private func runSignIn(number: Int, hostID: String) async {
        guard isCurrent(number) else { return }
        // The catcher is the sign-in's from now: a Cancel stops it, also while it starts. A catcher before it (a sign-in
        // cancelled a moment ago) lets the port go first.
        let catcher = actions.catcher()
        let before = lastCatcher
        lastCatcher = catcher
        self.catcher = catcher
        await before?.released()
        guard isCurrent(number) else { return catcher.stop() }
        do {
            try await actions.listen(catcher)
        } catch {
            return signInFailed(Self.text(ofCatcher: error), number: number)
        }
        guard isCurrent(number) else { return catcher.stop() }
        var begin = BNBeginXLogin()
        begin.redirectPort = UInt32(Limits.xLoginPort)
        let login: BNXLogin
        switch await ask(.beginXLogin(begin), hostID: hostID) {
        case .success(.xLogin(let given)): login = given
        case .success: return signInFailed(DashboardCommandFailure.unexpected.text, number: number)
        case .failure(let failure): return signInFailed(failure.text, number: number)
        }
        guard isCurrent(number) else { return }
        // X's own page, or nothing is opened.
        guard let (page, state) = VaultX.signInPage(login.authorizeURL) else { return signInFailed(VaultX.refusedPage, number: number) }
        // The host answered after the catcher's wait: a page opened now would send the owner to a port that no
        // longer listens (card A971c).
        guard catcher.isOpen else { return signInFailed(McpLoginFlow.LateHost().description, number: number) }
        actions.open(page)
        let redirect: OAuthRedirect
        do {
            redirect = try await catcher.redirect(forState: state)
        } catch {
            // Cancelled, or another host: no longer current, nothing to say. Else the catcher ended under the sign-in:
            // the page never stays on "Waiting for X…".
            return signInFailed(Self.text(ofCatcher: error), number: number)
        }
        guard isCurrent(number) else { return }
        self.catcher = nil
        guard redirect.error.isEmpty else { return signInFailed("X said: \(redirect.error).", number: number) }
        signIn?.finishing = true
        publish()
        var finish = BNFinishXLogin()
        finish.code = redirect.code
        finish.state = redirect.state
        let answer = await ask(.finishXLogin(finish), hostID: hostID)
        guard isCurrent(number) else { return }
        signIn = nil
        switch answer {
        case .success(.xAccount(let account)):
            take(account, number: nextNumber())
        case .success:
            accountError = DashboardCommandFailure.unexpected.text
        case .failure(let failure):
            vaultLogger.error("finish_x_login failed on \(hostID, privacy: .private): \(failure.text, privacy: .private)")
            accountError = failure.text
        }
        publish()
    }

    /// "Cancel" while X's page is open: the catcher closes, nothing is sent.
    func cancelSignIn() {
        guard signIn?.finishing == false else { return }
        stopSignIn()
        publish()
    }

    /// "Sign out" (3.3): the host forgets the token; the posts stay.
    func signOut(hostID: String) {
        guard requireCurrent(hostID), signIn == nil, accountBusy == nil else { return }
        accountBusy = "Signing out…"
        accountError = nil
        sendForAccount(.signOutX(BNSignOutX()), to: hostID) { [weak self] in
            self?.accountBusy = nil
        }
        publish()
    }

    private func isCurrent(_ number: Int) -> Bool {
        guard let hostID else { return false }
        return signIn?.number == number && signIn?.visit == visit && requireCurrent(hostID)
    }

    /// The sign-in `number` ends with `text` under the X row, if it is still the one that runs.
    private func signInFailed(_ text: String, number: Int) {
        guard isCurrent(number) else { return }
        vaultLogger.error("a sign-in to X failed: \(text, privacy: .private)")
        stopSignIn()
        accountError = text
        publish()
    }

    private func stopSignIn() {
        catcher?.stop()
        catcher = nil
        signIn = nil
    }

    private static func text(ofCatcher error: any Error) -> String {
        switch error as? OAuthCatcherError {
        case .busy(let port)?: VaultX.busyText(port: port)
        case .expired?: "The sign-in took too long. Sign in again."
        case .listen?, .stopped?: "Bastion could not wait for X. Try again."
        case nil: AppModel.text(of: error)
        }
    }

    // MARK: The window

    /// The Settings windows that showed the page, each watched until it closes: a window that closes while it shows
    /// another page clears the typed values too.
    private final class Watched {
        weak var window: NSWindow?
        var observer: NSObjectProtocol?

        init(_ window: NSWindow) {
            self.window = window
        }
    }

    private var watched: [ObjectIdentifier: Watched] = [:]

    func watch(_ window: NSWindow?) {
        watched = watched.filter { $0.value.window != nil }
        guard let window, watched[ObjectIdentifier(window)] == nil else { return }
        let key = ObjectIdentifier(window)
        let entry = Watched(window)
        entry.observer = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let gone = self.watched.removeValue(forKey: key), let observer = gone.observer {
                    NotificationCenter.default.removeObserver(observer)
                }
                self.windowWillClose()
            }
        }
        watched[key] = entry
    }

    /// The Settings window closes: every typed value goes, and the fields and questions close, with nothing sent. A
    /// sign-in goes on: the browser holds it, and it ends on Cancel, at its end, or after `X_LOGIN_WAIT`.
    func windowWillClose() {
        saveReceipt = nil
        clearOriginals()
        drafts = [:]
        checks = [:]
        poolEdit = nil
        poolEditExpired = false
        poolErrors = [:]
        if let hostID { providers.cancel(hostID) }
        editing = []
        focusing = []
        confirming = nil
        adding = false
        addError = nil
        publish()
    }

    // MARK: The answers

    func clearSaveReceipt() {
        guard saveReceipt != nil else { return }
        saveReceipt = nil
        publish()
    }

    /// CONTRACTS-18 §2.2. The engine counts Unicode scalars, not grapheme clusters.
    private static func expectedMask(_ value: String) -> String {
        let middle = "••••"
        let scalars = value.unicodeScalars
        guard scalars.count >= Limits.vaultMaskMinChars else { return middle }
        return String(scalars.prefix(middle.count)) + middle + String(scalars.suffix(middle.count))
    }

    /// Validate before installing any part of a save response, even after its confirmation was dismissed.
    private func savedKey(in reply: BNVault, owner: String, replacing: VaultOriginalEdit?, value: String) -> (key: BNVaultKey, verified: Bool)? {
        func safe(_ key: BNVaultKey) -> Bool { key.masked.isEmpty || VaultKeyCheck.masked(key.masked) }
        let name = replacing?.row.name ?? owner
        let matches = reply.keys.filter { $0.name.caseInsensitiveCompare(name) == .orderedSame }
        guard let previous = vault, let host = facts.host,
              matches.count == 1, let key = matches.first, key.name.utf8.elementsEqual(name.utf8),
              reply.keys.allSatisfy({ safe($0) }),
              (reply.pools + reply.inactivePools).allSatisfy({ $0.keys.allSatisfy { safe($0) } }),
              VaultOriginalEdit(key.keyID, host: host, visit: visit, listing: applied, vault: reply) != nil,
              replacing.map({ $0.row.keyID == key.keyID }) ??
                (!key.builtin && !previous.keys.contains { $0.keyID == key.keyID || $0.name.caseInsensitiveCompare(name) == .orderedSame })
        else { return nil }
        // Some old hosts fully hide even long values. Display them without claiming a match.
        let verified = key.masked.utf8.elementsEqual(Self.expectedMask(value).utf8)
        guard verified || key.masked == "••••" else { return nil }
        return (key, verified)
    }

    private func confirmSave(_ number: Int, key: BNVaultKey?, replacing: VaultOriginalEdit?) {
        guard saveReceipt?.request == number else { return }
        guard let key, let hostID, key.setMs > (replacing?.row.setMs ?? 0), original(key.keyID, on: hostID) != nil
        else { saveReceipt = nil; return }
        DispatchQueue.main.asyncAfter(deadline: .now() + Theme.Bar.toastTime) { [weak self] in
            if self?.saveReceipt?.request == number { self?.clearSaveReceipt() }
        }
    }

    private func nextNumber() -> Int {
        asked += 1
        return asked
    }

    /// One command, its answer awaited on the main actor.
    private func ask(_ command: BNCommand.OneOf_Body, hostID: String) async -> DashboardCommands.Answer {
        await withCheckedContinuation { continuation in
            source.send(hostID, command) { continuation.resume(returning: $0) }
        }
    }

    /// Sends a command whose answer is the Vault. The Vault replaces the one shown only while the page shows the
    /// same host and no newer one came; `failed` gets the host's words; `done` runs at any answer for this host, with
    /// whether the host took the command.
    private func sendForVault(
        _ command: BNCommand.OneOf_Body, to hostID: String, replacing: VaultOriginalEdit? = nil,
        validating: @escaping @MainActor (BNCommandResult.OneOf_Result) -> Bool = { _ in true },
        failed: @escaping @MainActor (String) -> Void,
        done: @escaping @MainActor (Bool) -> Void = { _ in }
    ) {
        providers.invalidateSelection(hostID)
        checks = [:]
        let number = nextNumber()
        let visit = visit
        let commandName = Self.name(of: command)
        var saveRow = replacing.map { VaultPageRows.key($0.row.keyID) }
        let secret: String
        var agent = ""
        var owner = ""
        switch command {
        case .setVaultKey(let set):
            if set.keyID.isEmpty { saveRow = VaultPageRows.add }
            secret = set.value
            owner = set.name
        case .changeVaultPool(let change):
            if let edit = poolEdit, edit.pool.providerID == change.providerID { owner = edit.pool.name }
            if case .replaceOriginal(let edit) = change.action {
                secret = edit.replacement.value
            } else if case .configureElevenlabs(let setup) = change.action {
                secret = setup.settings.apiKey
                agent = setup.settings.agentID
            } else if case .configureProvider(let setup) = change.action {
                secret = setup.settings.key
            } else if case .checked(let edit) = change.action {
                secret = edit.save.value
            } else if case .reviewedEdit(let edit) = change.action {
                secret = edit.save.value
            } else {
                secret = change.save.value
            }
        default: secret = ""
        }
        saveReceipt = showing > 0 && hostReady && reading == nil && listError == nil ? saveRow.map { (number, $0) } : nil
        source.send(hostID, command) { [weak self] answer in
            guard let self, self.visit == visit, self.hostID == hostID else { return }
            if self.reading == number { self.reading = nil }
            guard number > self.applied, replacing.map({ edit in
                edit == self.originals[edit.row.keyID] && self.currentOriginal(edit.row.keyID, on: hostID)
            }) != false else {
                done(false)
                self.publish()
                return
            }
            if case .success(let result) = answer, !validating(result) {
                failed("This Mac didn’t confirm the change. Refresh the Vault.")
                done(false)
                self.publish()
                return
            }
            switch answer {
            case .success(.vault(let vault)):
                guard Self.safeLabels(in: vault, value: secret, owner: replacing?.row.name ?? owner) else {
                    failed(replacing == nil ? DashboardCommandFailure.unexpected.text : VaultOriginalEdit.review)
                    done(false)
                    self.publish()
                    return
                }
                var confirmed: BNVaultKey?
                if saveRow != nil {
                    guard let saved = self.savedKey(in: vault, owner: owner, replacing: replacing, value: secret) else {
                        failed(replacing == nil ? DashboardCommandFailure.unexpected.text : VaultOriginalEdit.review)
                        done(false)
                        self.publish()
                        return
                    }
                    if saved.verified { confirmed = saved.key }
                }
                if vault.checkedOriginalEdits { self.sawCheckedOriginalEdits = true }
                if let replacing, !replacing.accepts(vault) {
                    failed(VaultOriginalEdit.review)
                    done(false)
                    self.publish()
                    return
                }
                self.clearOriginals()
                self.retirePoolEdit()
                if vault.keys.contains(where: { $0.keyID == VaultX.elevenLabsID && !$0.masked.isEmpty }) {
                    self.drafts[VaultX.elevenLabsID] = nil
                }
                self.applied = number
                self.vault = vault
                for pool in vault.pools + vault.inactivePools where pool.checkedEdits {
                    self.checkedPoolEndpoints[pool.providerID, default: []].insert(pool.endpoint)
                }
                if !vault.pools.isEmpty { self.sawActivePools = true }
                if let original = self.legacyVoiceSetup,
                   !vault.keys.contains(original) || !vault.pools.isEmpty || !vault.inactivePools.isEmpty ||
                    vault.checkedOrder || vault.checkedProviderEdits || vault.checkedOriginalEdits {
                    self.legacyVoiceSetup = nil
                }
                if vault.checkedProviderEdits { self.sawCheckedProviderEdits = true }
                if vault.checkedOrder { self.sawCheckedOrder = true }
                if vault.checkedProviderEdits || vault.checkedOrder || vault.checkedOriginalEdits || !vault.pools.isEmpty || !vault.inactivePools.isEmpty {
                    self.sawPoolSupport = true
                }
                self.listError = nil
                self.confirmSave(number, key: confirmed, replacing: replacing)
                done(true)
            case .success:
                failed(DashboardCommandFailure.unexpected.text)
                done(false)
            case .failure(let failure):
                vaultLogger.error("\(commandName, privacy: .public) failed on \(hostID, privacy: .private)")
                if let replacing {
                    let permission = "Do this from Bastion on a Mac."
                    failed(!replacing.checked && failure.text == permission ? permission : VaultOriginalEdit.review)
                } else {
                    let message = Self.redactedFailure(failure.text, value: secret, owner: owner)
                    failed(Self.redactedFailure(message, value: agent))
                }
                done(false)
            }
            self.publish()
        }
    }

    /// A refusal must never echo what was just pasted into a secure field.
    static func redactedFailure(_ text: String, value: String, owner: String = "") -> String {
        guard !value.isEmpty else { return text }
        let message = text.replacingOccurrences(of: value, with: "••••",
                                                options: value.unicodeScalars.count >= Limits.vaultMaskMinChars ? .caseInsensitive : [])
        let key = speechKey(value, owner: owner)
        return key.isEmpty ? message : message.replacingOccurrences(of: key, with: "••••", options: .caseInsensitive)
    }

    /// Sends a command whose answer is the account, as `sendForVault`. A refusal shows under the X row.
    private func sendForAccount(_ command: BNCommand.OneOf_Body, to hostID: String, done: @escaping @MainActor () -> Void = {}) {
        let number = nextNumber()
        let visit = visit
        source.send(hostID, command) { [weak self] answer in
            guard let self, self.visit == visit, self.hostID == hostID else { return }
            done()
            switch answer {
            case .success(.xAccount(let account)):
                self.take(account, number: number)
            case .success:
                self.accountError = DashboardCommandFailure.unexpected.text
            case .failure(let failure):
                vaultLogger.error("\(Self.name(of: command), privacy: .public) failed on \(hostID, privacy: .private): \(failure.text, privacy: .private)")
                self.accountError = failure.text
            }
            self.publish()
        }
    }

    /// An account of the host shown, unless a newer one is shown already.
    private func take(_ account: BNXAccount, number: Int) {
        guard number > accountApplied else { return }
        accountApplied = number
        self.account = account
        accountError = nil
        loadPhoto(of: account)
    }

    private func loadPhoto(of account: BNXAccount) {
        let address = account.profileImageURL
        guard account.signedIn, photos[address] == nil, !photosAsked.contains(address), let url = URL(string: address),
            url.scheme?.lowercased() == "https"
        else { return }
        photosAsked.insert(address)
        let read = actions.photo
        let visit = visit
        Task { [weak self] in
            guard let data = await read(url), let image = NSImage(data: data) else { return }
            guard let self, self.source.live == nil || self.visit == visit else { return }
            if let id = self.hostID, !self.requireCurrent(id) { return }
            self.photos[address] = image
            self.publish()
        }
    }

    /// The command's name on the wire, for the app's log.
    private static func name(of command: BNCommand.OneOf_Body) -> String {
        switch command {
        case .listVault: "list_vault"
        case .setVaultKey: "set_vault_key"
        case .changeVaultPool: "change_vault_pool"
        case .removeVaultKey: "remove_vault_key"
        case .readXAccount: "read_x_account"
        case .signOutX: "sign_out_x"
        default: "a command"
        }
    }

    // MARK: The facts

    private func publish() {
        var facts = VaultPageFacts()
        facts.hosts = hosts
        facts.visit = visit
        facts.hostID = hostID
        facts.howOpen = howOpen
        defer { if facts != self.facts { self.facts = facts } }
        guard let hostID, let host = hosts.first(where: { $0.id == hostID }) else { return }
        guard let vault else {
            facts.phase =
                listError.map { FilesPageFacts.isOutdated($0) ? .outdated : .failed($0) } ?? (reading != nil || host.isReady ? .reading : .notConnected)
            return
        }
        facts.phase = .shown
        if saveReceipt?.request == applied { facts.savedKeyRow = saveReceipt?.row }
        facts.pools = vault.pools.filter { pool in
            pool.providerID != VaultX.keyID && pool.keys.contains { $0.keyID == "primary" && !$0.masked.isEmpty }
        }
        facts.inactivePools = vault.inactivePools.filter { pool in
            pool.isInactiveBackupList && !facts.pools.contains { $0.providerID == pool.providerID && $0.endpoint == pool.endpoint }
        }
        if let poolEdit {
            let current = poolEdit.mode == .removeInactive ? facts.inactivePools : facts.pools
            if !host.isReady || !current.contains(poolEdit.pool) { clearPoolEdit() }
        }
        if let shown = confirming, !host.isReady || shown.key != vault.keys.first(where: { $0.keyID == shown.row })
            || shown.pool != facts.pools.first(where: { $0.providerID == shown.row }) {
            confirming = nil
        }
        facts.refreshError = listError
        facts.poolEnabled = host.isReady && reading == nil && listError == nil && busy.isEmpty && addBusy == nil
            && poolBusy == nil && providers.state(hostID).busy == nil
        facts.poolBusy = poolBusy
        facts.listing = applied
        facts.checkedOrderListing = vault.checkedOrder ? applied : nil
        facts.poolEdit = poolEdit
        facts.poolEditExpired = poolEditExpired
        facts.poolErrors = poolErrors
        facts.checking = checking
        if host.isReady, source.canCheck(hostID) {
            facts.checkable = Set(facts.pools.filter(vault.supportsCheck).map(\.providerID))
            facts.checks = checks
        } else {
            checks = [:]
        }
        let rows = vault.keys.map { key in
            VaultRow(
                id: key.keyID, hostID: hostID, name: key.name, use: key.use, masked: key.masked, builtin: key.builtin,
                editing: (key.builtin && key.masked.isEmpty) || editing.contains(key.keyID), focusesField: focusing.contains(key.keyID),
                busy: busy[key.keyID], error: rowErrors[key.keyID], question: key.keyID == confirming?.row ? removalQuestion(key) : nil,
                visit: key.keyID == VaultX.keyID ? visit : originalVisit)
        }
        facts.builtins = rows.filter(\.builtin)
        facts.keys = rows.filter { !$0.builtin }
        if let local = host.localConnection, let voice = facts.builtins.first(where: { $0.id == VaultX.elevenLabsID }), !voice.isSet,
           !facts.pools.contains(where: { $0.providerID == voice.id }) {
            facts.voiceSetup = VaultVoiceSetup(hostID: hostID, connection: local, visit: visit,
                                              inactive: facts.inactivePools.first(where: { $0.providerID == voice.id }))
        }
        if facts.voiceSetup != self.facts.voiceSetup { clearVoiceDrafts() }
        facts.account = accountLine(clientSet: facts.row(VaultX.keyID)?.isSet == true)
        facts.accountError = accountError
        facts.accountBusy = accountBusy
        facts.adding = adding
        facts.addBusy = addBusy
        facts.addError = addError
    }

    private func removalQuestion(_ key: BNVaultKey) -> String {
        var question = Self.question(id: key.keyID, name: key.name)
        guard let pool = vault?.pools.first(where: { $0.providerID == key.keyID }) else { return question }
        if key.keyID == VaultX.elevenLabsID { question += " This also removes the ElevenLabs agent ID from this Mac." }
        guard pool.keys.count > 1 else { return question }
        return question + (key.builtin ? " Its alternatives stay saved but inactive." : " This also deletes its alternatives.")
    }

    private func accountLine(clientSet: Bool) -> VaultAccountLine? {
        if let signIn { return signIn.finishing ? .finishing : .waiting }
        guard clientSet else { return .noClientID }
        guard let account else { return nil }
        guard account.signedIn else { return .signedOut(problem: account.problem) }
        let handle = account.username.isEmpty ? account.name : "@\(account.username)"
        return .signedIn(
            VaultSignedIn(
                title: "Signed in as \(handle)", sync: Self.syncText(account, now: now()), problem: account.problem,
                initial: (account.name.first ?? account.username.first).map { String($0).uppercased() } ?? "X",
                photo: photos[account.profileImageURL]))
    }

    /// "Last sync: 2 new · 3 reads · 14:02": its time alone today, with its day before.
    static func syncText(_ account: BNXAccount, now: Date) -> String {
        guard account.lastSyncMs > 0 else { return "No sync yet" }
        let date = Date(timeIntervalSince1970: Double(account.lastSyncMs) / 1000)
        let time = Calendar.current.isDate(date, inSameDayAs: now) ? date.formatted(date: .omitted, time: .shortened) : date.formatted(date: .abbreviated, time: .shortened)
        let reads = account.lastSyncReads == 1 ? "1 read" : "\(account.lastSyncReads) reads"
        return "Last sync: \(account.lastSyncNew) new · \(reads) · \(time)"
    }
}
