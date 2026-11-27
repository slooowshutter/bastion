import PitwallKit
import SwiftUI

// The X tab of the Ideas page while no connected Mac is signed in to X. "No
// posts from X yet" alone left the owner with no way in: the page now holds
// the sign-in of Settings → Vault itself, as three steps in place of the
// empty list. Make an app on X (the Callback URI to register, with Copy),
// paste its Client ID, Sign in with X. It drives the Vault's own feed
// (`VaultFeed`), so what it saves and the sign-in it runs are the Vault's, on
// the same host. Once signed in, the page reads X again.

/// The ids that the tests and the pictures find the parts by.
enum DashboardXSetupID {
    static let panel = "ideas.xSetup"
    static let copy = "ideas.xSetup.copy"
    static let console = "ideas.xSetup.console"
    static let clientID = "ideas.xSetup.clientID"
    static let save = "ideas.xSetup.save"
    static let replace = "ideas.xSetup.replace"
    static let signIn = "ideas.xSetup.signIn"
    static let cancel = "ideas.xSetup.cancel"
    static let vault = "ideas.xSetup.vault"
}

/// The setup's words.
enum DashboardXSetupWords {
    static let title = "Connect your X account"
    static let text = "Bastion brings in the posts you bookmark on X, with their photos and videos. You set it up once, in about five minutes."
    static let appTitle = "Make an app on X"
    static let appText =
        "At [console.x.com](https://console.x.com), click **Apps**, then **Create app**. On the app's page, under **User authentication settings**, click **Set up**: permission **Read**, type **Native App**, and this **Callback URI**:"
    static let appNote =
        "X asks for a **Website URL** too: any address of yours works. Then click **Credits** in the sidebar, **Buy credits**, and **Manage spend cap** to set a spending limit: X charges each read to your app."
    static let appDone = "Callback URI"
    static let openConsole = "Open console.x.com"
    static let clientTitle = "Paste its Client ID"
    static let clientText = "On the app's **Keys & Tokens** tab, copy its **Client ID** (OAuth 2.0). A Native App has no secret: its Client ID is all Bastion needs."
    static let signInTitle = "Sign in with X"
    static let signInText = "Approve in the browser. From then on, Bastion reads your new bookmarks each time you open this page."
    static let signInFirst = "Save the Client ID first."
    static let waiting = "Waiting for X… Approve in your browser."
    static let finishing = "Signing in…"
    static let readingAccount = "Reading your account on X…"
    static let readingPosts = "Reading your bookmarks…"
    static func reading(_ name: String) -> String { "Reading the Vault of \(name)…" }
    static func notConnected(_ name: String) -> String { "\(name) is not connected. Connect it to sign in to X." }
    static func outdated(_ name: String) -> String { "Update Bastion on \(name) to sign in to X." }
    static func failed(_ name: String, _ reason: String) -> String { "\(name) could not read its Vault: \(reason)" }
    static let noHost = "No machine yet."
    static let keptIn = "Kept in the Vault of"
    static let openVault = "Settings → Vault"
}

@MainActor
enum DashboardXSetup {
    private static let kept = NSMapTable<DashboardModel, VaultFeed>.weakToStrongObjects()

    /// The Vault's feed for the page of `model`: the app's own, the one Settings → Vault shows; else one on the page's
    /// hosts (the fixture's, a test's), made once.
    static func feed(of model: DashboardModel, commands: DashboardCommands) -> VaultFeed {
        if !model.isFixture, let app = model.registeredApp() { return VaultFeed.of(app) }
        if let feed = kept.object(forKey: model) { return feed }
        let feed = VaultFeed(
            source: VaultSource(
                hosts: { commands.hosts().map { VaultHost(id: $0.chip.id, name: $0.chip.name, isReady: commands.isReady($0.chip.id)) } },
                current: { nil },
                send: commands.send))
        kept.setObject(feed, forKey: model)
        return feed
    }

    /// The X tab offers the sign-in in place of its empty list: no post, no search, no folder, and signing in is what X
    /// waits for.
    static func shows(_ ideas: DashboardIdeas, _ x: DashboardX) -> Bool {
        ideas.kind == .x && x.folderID.isEmpty && DashboardIdeas.folded(ideas.query).isEmpty && x.line?.wantsSignIn == true && ideas.items.isEmpty
    }
}

/// The setup, centered in the pane; it scrolls when the pane is too short for it.
struct DashboardXSetupView: View {
    let look: DashboardLook
    @ObservedObject var feed: VaultFeed
    let x: DashboardX

    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView(.vertical) { content }
        }
        .onAppear { feed.appeared() }
        .onDisappear { feed.disappeared() }
        // Signed in: the page reads X again, and the sync brings the bookmarks.
        .onChange(of: Self.signedIn(feed.facts.account)) { _, now in
            if now { x.refresh(again: true) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(DashboardXSetupID.panel)
    }

    static func signedIn(_ account: VaultAccountLine?) -> Bool {
        if case .signedIn? = account { return true }
        return false
    }

    private var content: some View {
        let facts = feed.facts
        return VStack(spacing: 0) {
            DashboardXMark(size: 17, color: look.strong)
                .frame(width: DashboardMetrics.emptyIcon, height: DashboardMetrics.emptyIcon)
                .background(RoundedRectangle(cornerRadius: DashboardMetrics.emptyIconRadius, style: .continuous).fill(look.wash))
            Text(DashboardXSetupWords.title)
                .font(look.ui(DashboardMetrics.titleFont, .semibold)).foregroundStyle(look.strong)
                .padding(.top, 16)
            Text(DashboardXSetupWords.text)
                .font(look.ui(DashboardMetrics.bodyFont)).foregroundStyle(look.muted)
                .multilineTextAlignment(.center).lineSpacing(3)
                .frame(maxWidth: DashboardMetrics.emptyText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
            Group {
                if facts.phase == .shown {
                    XSetupSteps(look: look, feed: feed, facts: facts)
                } else {
                    XSetupNote(look: look, facts: facts) { feed.reload() }
                }
            }
            .frame(maxWidth: XSetupMetrics.width)
            .padding(.top, 24)
            XSetupFooter(look: look, facts: facts, feed: feed) { x.openVault() }
                .frame(maxWidth: XSetupMetrics.width)
                .padding(.top, 12)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 36)
        .frame(maxWidth: .infinity)
        // The link of the console goes through the feed: https only, in the browser.
        .environment(
            \.openURL,
            OpenURLAction { url in
                feed.open(url)
                return .handled
            })
    }
}

enum XSetupMetrics {
    static let width: CGFloat = 560
    static let badge: CGFloat = 22
    static let stepPadding: CGFloat = 18
    static let stepGap: CGFloat = 12
    static let controlHeight: CGFloat = 30
    static let controlRadius: CGFloat = 7
}

// MARK: - The steps

/// Each step's state: done (a check), the one to do now, or one after it (dimmed).
private enum XSetupStepState {
    case done, now, later
}

private struct XSetupSteps: View {
    let look: DashboardLook
    let feed: VaultFeed
    let facts: VaultPageFacts

    var body: some View {
        let row = facts.row(VaultX.keyID)
        let hostID = facts.hostID ?? ""
        let saved = row.map { $0.isSet && !$0.editing } ?? false
        let signedIn = DashboardXSetupView.signedIn(facts.account)
        VStack(alignment: .leading, spacing: 0) {
            XSetupStep(number: 1, title: DashboardXSetupWords.appTitle, state: saved ? .done : .now, look: look) {
                if saved {
                    HStack(spacing: 6) {
                        Text(DashboardXSetupWords.appDone).foregroundStyle(look.muted)
                        Text(VaultX.callbackURI).font(look.mono(11.5)).foregroundStyle(look.soft).textSelection(.enabled)
                    }
                    .font(look.ui(12.5))
                    .lineLimit(1)
                } else {
                    XSetupAppDetails(look: look, feed: feed)
                }
            }
            XSetupRule(look: look)
            XSetupStep(number: 2, title: DashboardXSetupWords.clientTitle, state: saved ? .done : .now, look: look) {
                if let row {
                    XSetupClientID(look: look, feed: feed, row: row, hostID: hostID)
                }
            }
            XSetupRule(look: look)
            XSetupStep(number: 3, title: DashboardXSetupWords.signInTitle, state: signedIn ? .done : saved ? .now : .later, look: look) {
                XSetupSignIn(look: look, feed: feed, facts: facts, hostID: hostID, ready: saved)
            }
        }
        .background(RoundedRectangle(cornerRadius: look.cardRadius, style: .continuous).fill(Color(look.tokens.text, alpha: 0.03)))
        .overlay(RoundedRectangle(cornerRadius: look.cardRadius, style: .continuous).strokeBorder(look.hairline, lineWidth: 0.5))
    }
}

/// One step: its badge, its title, then what it holds.
private struct XSetupStep<Content: View>: View {
    let number: Int
    let title: String
    let state: XSetupStepState
    let look: DashboardLook
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(alignment: .top, spacing: XSetupMetrics.stepGap) {
            badge
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(look.ui(13.5, .medium))
                    .foregroundStyle(state == .later ? look.muted : look.strong)
                    .frame(minHeight: XSetupMetrics.badge)
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(XSetupMetrics.stepPadding)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Step \(number) of 3, \(title)\(state == .done ? ", done" : "")")
    }

    private var badge: some View {
        ZStack {
            switch state {
            case .done:
                Circle().fill(look.green.opacity(0.16))
                Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(look.green)
            case .now:
                Circle().fill(look.ink)
                Text("\(number)").font(look.ui(12, .semibold)).foregroundStyle(XSetupMainButton.labelColor(look))
            case .later:
                Circle().fill(look.wash)
                Text("\(number)").font(look.ui(12, .medium)).foregroundStyle(look.muted)
            }
        }
        .frame(width: XSetupMetrics.badge, height: XSetupMetrics.badge)
        .accessibilityHidden(true)
    }
}

private struct XSetupRule: View {
    let look: DashboardLook

    var body: some View {
        Rectangle().fill(look.line).frame(height: 0.5).padding(.leading, XSetupMetrics.stepPadding + XSetupMetrics.badge + XSetupMetrics.stepGap)
    }
}

/// Step 1, to do: what to make on X, the Callback URI with Copy, the console.
private struct XSetupAppDetails: View {
    let look: DashboardLook
    let feed: VaultFeed
    @State private var copied = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            XSetupText(markdown: DashboardXSetupWords.appText, look: look)
            HStack(spacing: 8) {
                Text(VaultX.callbackURI)
                    .font(look.mono(12))
                    .foregroundStyle(look.strong)
                    .textSelection(.enabled)
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .frame(height: XSetupMetrics.controlHeight)
                    .background(RoundedRectangle(cornerRadius: XSetupMetrics.controlRadius, style: .continuous).fill(look.wash))
                    .overlay(RoundedRectangle(cornerRadius: XSetupMetrics.controlRadius, style: .continuous).strokeBorder(look.hairline, lineWidth: 0.5))
                    .accessibilityLabel("Callback URI, \(VaultX.callbackURI)")
                DashboardGhostButton(title: copied > 0 ? "Copied" : "Copy", glyph: copied > 0 ? "checkmark" : nil, look: look, id: DashboardXSetupID.copy) {
                    copy()
                }
                .help("Copy the Callback URI")
            }
            XSetupText(markdown: DashboardXSetupWords.appNote, look: look)
            DashboardGhostButton(title: DashboardXSetupWords.openConsole, glyph: "arrow.up.right", look: look, id: DashboardXSetupID.console) {
                if let url = URL(string: "https://console.x.com") { feed.open(url) }
            }
            .help("Open the X console in your browser")
        }
    }

    /// Copy, and "Copied" for a moment.
    private func copy() {
        feed.copyCallback()
        copied += 1
        let mine = copied
        Task { @MainActor in
            try? await Task.sleep(for: VaultMetrics.copiedTime)
            if copied == mine { copied = 0 }
        }
    }
}

/// Step 2: the field and Save; once saved, its masked value and Replace.
private struct XSetupClientID: View {
    let look: DashboardLook
    @ObservedObject var feed: VaultFeed
    let row: VaultRow
    let hostID: String
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if row.isSet && !row.editing {
                HStack(spacing: 8) {
                    Text(row.masked)
                        .font(look.mono(12)).foregroundStyle(look.soft)
                        .lineLimit(1).truncationMode(.middle)
                        .accessibilityLabel(row.masked.count > 4 ? "Saved, ends in \(String(row.masked.suffix(4)))" : "Saved")
                    if let busy = row.busy {
                        XSetupBusy(text: busy, look: look)
                    } else {
                        DashboardGhostButton(title: "Replace", look: look, id: DashboardXSetupID.replace) { feed.replace(row.id, hostID: hostID) }
                    }
                    Spacer(minLength: 0)
                }
            } else {
                XSetupText(markdown: DashboardXSetupWords.clientText, look: look)
                if let busy = row.busy {
                    XSetupBusy(text: busy, look: look).frame(height: XSetupMetrics.controlHeight)
                } else {
                    field
                }
            }
            if let error = row.error {
                XSetupError(text: PairSheetModel.shown(error), look: look)
            }
        }
    }

    private var field: some View {
        let text = feed.draft(row.id)
        let canSave = !VaultFeed.trimmed(text).isEmpty
        return HStack(spacing: 8) {
            SecureField("", text: Binding(get: { text }, set: { feed.type($0, row: row.id, hostID: hostID) }))
                .textFieldStyle(.plain)
                .font(look.mono(12))
                .foregroundStyle(look.strong)
                .autocorrectionDisabled()
                .focused($focused)
                .onSubmit { feed.save(row.id, hostID: hostID) }
                .onExitCommand { if row.isSet { feed.cancelEdit(row.id, hostID: hostID) } }
                .background(alignment: .leading) {
                    if text.isEmpty {
                        Text(row.placeholder).font(look.ui(12.5)).foregroundStyle(look.faint).allowsHitTesting(false)
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: XSetupMetrics.controlHeight)
                .background(RoundedRectangle(cornerRadius: XSetupMetrics.controlRadius, style: .continuous).fill(look.card))
                .overlay(
                    RoundedRectangle(cornerRadius: XSetupMetrics.controlRadius, style: .continuous)
                        .strokeBorder(focused ? look.hairlineStrong : look.hairline, lineWidth: focused ? 1 : 0.5))
                .accessibilityLabel(row.fieldLabel)
                .accessibilityIdentifier(DashboardXSetupID.clientID)
                .onAppear { if row.focusesField { focused = true } }
            XSetupMainButton(title: "Save", look: look, isEnabled: canSave, id: DashboardXSetupID.save) { feed.save(row.id, hostID: hostID) }
            if row.isSet {
                DashboardGhostButton(title: "Cancel", look: look, id: DashboardXSetupID.cancel) { feed.cancelEdit(row.id, hostID: hostID) }
            }
        }
    }
}

/// Step 3: Sign in with X, the wait for X, or who is signed in.
private struct XSetupSignIn: View {
    let look: DashboardLook
    let feed: VaultFeed
    let facts: VaultPageFacts
    let hostID: String
    /// The Client ID is saved: the sign-in can run.
    let ready: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch facts.account {
            case .waiting?:
                HStack(spacing: 10) {
                    XSetupBusy(text: DashboardXSetupWords.waiting, look: look)
                        .help("Bastion waits up to \(Int(Limits.xLoginWait / 60)) minutes.")
                    Spacer(minLength: 0)
                    DashboardGhostButton(title: "Cancel", look: look, id: DashboardXSetupID.cancel) { feed.cancelSignIn() }
                }
            case .finishing?:
                XSetupBusy(text: DashboardXSetupWords.finishing, look: look)
            case .signedIn(let account)?:
                HStack(spacing: 6) {
                    Text(account.title).font(look.ui(12.5, .medium)).foregroundStyle(look.strong)
                    Text("·").foregroundStyle(look.faint)
                    XSetupBusy(text: DashboardXSetupWords.readingPosts, look: look)
                }
            case nil where ready:
                XSetupBusy(text: DashboardXSetupWords.readingAccount, look: look)
            case nil, .noClientID?, .signedOut?:
                XSetupText(markdown: ready ? DashboardXSetupWords.signInText : DashboardXSetupWords.signInFirst, look: look, dim: !ready)
                if case .signedOut(let problem)? = facts.account, !problem.isEmpty {
                    Text(PairSheetModel.shown(problem)).font(look.ui(12.5)).foregroundStyle(look.amber).fixedSize(horizontal: false, vertical: true)
                }
                XSetupMainButton(title: DashboardXSetupWords.signInTitle, look: look, isEnabled: ready, mark: true, id: DashboardXSetupID.signIn) {
                    feed.signIn(hostID: hostID)
                }
            }
            if let error = facts.accountError {
                XSetupError(text: PairSheetModel.shown(error), look: look)
            }
        }
    }
}

// MARK: - Around the steps

/// What keeps the steps from showing: the Vault on its way, a host not connected or too old, a read that failed.
private struct XSetupNote: View {
    let look: DashboardLook
    let facts: VaultPageFacts
    let reload: () -> Void

    var body: some View {
        let name = facts.hostName
        HStack(spacing: 10) {
            switch facts.phase {
            case .reading:
                XSetupBusy(text: DashboardXSetupWords.reading(name), look: look)
            case .notConnected:
                Text(DashboardXSetupWords.notConnected(name)).foregroundStyle(look.soft)
            case .outdated:
                Text(DashboardXSetupWords.outdated(name)).foregroundStyle(look.soft)
            case .failed(let reason):
                Text(DashboardXSetupWords.failed(name, PairSheetModel.shown(reason))).foregroundStyle(look.red).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                DashboardGhostButton(title: "Try again", look: look, id: "ideas.xSetup.again", action: reload)
            case .noHost, .shown:
                Text(DashboardXSetupWords.noHost).foregroundStyle(look.soft)
            }
            Spacer(minLength: 0)
        }
        .font(look.ui(12.5))
        .padding(XSetupMetrics.stepPadding)
        .background(RoundedRectangle(cornerRadius: look.cardRadius, style: .continuous).fill(Color(look.tokens.text, alpha: 0.03)))
        .overlay(RoundedRectangle(cornerRadius: look.cardRadius, style: .continuous).strokeBorder(look.hairline, lineWidth: 0.5))
    }
}

/// Under the steps: the Mac whose Vault keeps the sign-in (a menu when there are several), and the Vault itself.
private struct XSetupFooter: View {
    let look: DashboardLook
    let facts: VaultPageFacts
    let feed: VaultFeed
    let openVault: () -> Void

    var body: some View {
        HStack(spacing: 5) {
            if !facts.hostName.isEmpty {
                Text(DashboardXSetupWords.keptIn).foregroundStyle(look.muted)
                if facts.hosts.count > 1, let hostID = facts.hostID {
                    Menu {
                        ForEach(facts.hosts) { host in
                            Button {
                                feed.chooseHost(host.id)
                            } label: {
                                if host.id == hostID { Label(host.name, systemImage: "checkmark") } else { Text(host.name) }
                            }
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Text(facts.hostName).foregroundStyle(look.body)
                            Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(look.muted)
                        }
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("The Mac that signs in to X and keeps your bookmarks")
                } else {
                    Text(facts.hostName).foregroundStyle(look.body)
                }
            }
            Spacer(minLength: 8)
            Button(action: openVault) {
                HStack(spacing: 4) {
                    Text(DashboardXSetupWords.openVault)
                    Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .semibold))
                }
                .foregroundStyle(look.soft)
            }
            .buttonStyle(.plain)
            .help("Open Settings → Vault")
            .accessibilityIdentifier(DashboardXSetupID.vault)
        }
        .font(look.ui(12))
        .padding(.horizontal, 4)
    }
}

// MARK: - Parts

/// The step's words in Markdown: its strong words and its link in the text's color.
private struct XSetupText: View {
    let markdown: String
    let look: DashboardLook
    var dim = false

    var body: some View {
        Text(attributed)
            .font(look.ui(12.5))
            .foregroundStyle(dim ? look.muted : look.body)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var attributed: AttributedString {
        var text = (try? AttributedString(markdown: markdown)) ?? AttributedString(markdown)
        for run in text.runs {
            if run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true {
                text[run.range].font = look.ui(12.5, .medium)
                text[run.range].foregroundColor = dim ? look.muted : look.strong
            }
            if run.link != nil {
                text[run.range].foregroundColor = look.strong
                text[run.range].underlineStyle = .single
            }
        }
        return text
    }
}

private struct XSetupBusy: View {
    let text: String
    let look: DashboardLook

    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.mini).frame(width: 12, height: 12)
            Text(text).font(look.ui(12.5)).foregroundStyle(look.soft).lineLimit(1)
        }
    }
}

private struct XSetupError: View {
    let text: String
    let look: DashboardLook

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.circle").font(.system(size: 11, weight: .medium))
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(look.ui(12.5))
        .foregroundStyle(look.red)
    }
}

/// The main button of a step, as Start of Build it: dark on light, X's mark before its title when `mark`.
private struct XSetupMainButton: View {
    let title: String
    let look: DashboardLook
    var isEnabled = true
    var mark = false
    let id: String
    let action: () -> Void
    @State private var hovering = false

    static func labelColor(_ look: DashboardLook) -> Color { DashboardLook.mix(look.tokens.raised, 0.16, look.tokens.sheet) }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if mark { DashboardXMark(size: 11, color: Self.labelColor(look)) }
                Text(title).font(look.ui(13, .medium))
            }
            .foregroundStyle(Self.labelColor(look))
            .padding(.horizontal, 14)
            .frame(height: XSetupMetrics.controlHeight)
            .background(
                RoundedRectangle(cornerRadius: XSetupMetrics.controlRadius, style: .continuous)
                    .fill(isEnabled ? look.ink.opacity(hovering ? 0.86 : 1) : look.faint))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .onHover { hovering = $0 }
        .accessibilityIdentifier(id)
    }
}
