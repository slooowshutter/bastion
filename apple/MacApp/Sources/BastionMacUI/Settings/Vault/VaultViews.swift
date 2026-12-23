import AppKit
import BastionKit
import SwiftUI

// Card A1801 (CONTRACTS-18.md 6.1). The Vault page as v11-vault.tsx draws
// it, in the Settings window's tokens: for the host chosen at the top (a
// picker when the app knows more than one), X and ElevenLabs, then the
// owner's keys and "Add a key", then where they are kept. Each row: its mark
// in a square, its name and what it is for, then its field and Save, or its
// masked value with Replace and Remove. A built-in row has a small How
// before its controls: it opens, under the row, where to get the key, with
// the link of each page. Under X: the account on X with Sign in with X or
// Sign out. The page draws
// `VaultFeed.facts`; every action goes through the feed with the host its
// row was drawn for.

/// The page, or the rows that a search found (`found`).
struct VaultContent: View {
    @ObservedObject var model: SettingsModel
    let feed: VaultFeed?
    let found: Set<String>?

    var body: some View {
        if let feed {
            VaultSections(model: model, feed: feed, found: found)
                .onAppear { feed.appeared() }
                .onChange(of: found) { feed.clearSaveReceipt() }
                .onDisappear { feed.disappeared() }
                // The window's close clears what was typed, also once the owner has left the page.
                .background(VaultWindowWatcher { [weak feed] in feed?.watch($0) })
        } else if found == nil {
            // A picture of the window, with no app.
            VaultNote(text: "No machine yet.", tokens: model.tokens)
        }
    }
}

private struct VaultSections: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var feed: VaultFeed
    let found: Set<String>?

    var body: some View {
        let tokens = model.tokens
        let facts = feed.facts
        VStack(alignment: .leading, spacing: 0) {
            if found == nil, facts.hosts.count > 1, let hostID = facts.hostID {
                AgentsFormRow(label: "Machine", note: "The keys kept on it.", tokens: tokens) {
                    MenuField(choices: facts.hosts.map { ThemeChoice(value: $0.id, label: $0.name) }, value: hostID, label: "Machine", tokens: tokens) {
                        feed.chooseHost($0)
                    }
                }
            }
            // One identity for each machine: what was typed in a field never passes to another (A948b).
            VaultHostView(model: model, feed: feed, facts: facts, found: found)
                .id(facts.visit)
        }
    }
}

/// What the page shows of the host chosen.
private struct VaultHostView: View {
    @ObservedObject var model: SettingsModel
    let feed: VaultFeed
    let facts: VaultPageFacts
    let found: Set<String>?

    var body: some View {
        let tokens = model.tokens
        let name = facts.hostName
        switch facts.phase {
        case .noHost:
            VaultNote(text: "No machine yet.", tokens: tokens)
        case .notConnected:
            if facts.host?.needsReview == true {
                VaultNote(text: "Reconnect and review \(name) before editing its Vault. Refresh to check any pending changes.", tokens: tokens)
                AgentsButton(title: "Refresh", small: true, tokens: tokens) { feed.hostsChanged() }
            } else {
                VaultNote(text: "\(name) is not connected. Its Vault shows once it is.", tokens: tokens)
            }
        case .reading:
            VaultBusy(text: "Reading the Vault of \(name)…", tokens: tokens)
                .padding(.vertical, SettingsMetrics.rowPadding)
        case .outdated:
            VaultNote(text: "Update Bastion on \(name) to keep keys in its Vault.", tokens: tokens)
        case .failed(let reason):
            VStack(alignment: .leading, spacing: 0) {
                AgentsErrorLine(text: "\(name) could not read its Vault: \(PairSheetModel.shown(reason))", tokens: tokens)
                AgentsButton(title: "Try again", small: true, tokens: tokens) { feed.reload() }
                    .padding(.top, AgentsMetrics.rowButtonsTop)
            }
            .padding(.vertical, SettingsMetrics.rowPadding)
        case .shown:
            VaultShown(model: model, feed: feed, facts: facts, found: found)
        }
    }
}

private struct VaultShown: View {
    @ObservedObject var model: SettingsModel
    let feed: VaultFeed
    let facts: VaultPageFacts
    let found: Set<String>?

    var body: some View {
        let tokens = model.tokens
        VStack(alignment: .leading, spacing: 0) {
            ForEach(facts.builtins.filter { found?.contains(VaultPageRows.key($0.id)) ?? true }) { row in
                if row.id == VaultX.keyID {
                    VaultRowView(tokens: tokens, row: row, feed: feed, open: facts.howOpen == row.id, hasMore: true) {
                        VaultAccountView(tokens: tokens, facts: facts, feed: feed)
                    }
                    .settingsRow(VaultPageRows.key(row.id), model: model)
                } else if let setup = facts.voiceSetup, row.id == VaultX.elevenLabsID {
                    VaultRowView(tokens: tokens, row: row, feed: feed, open: facts.howOpen == row.id, hasMore: row.busy == nil) {
                        if row.busy == nil { VaultElevenLabsForm(feed: feed, setup: setup, tokens: tokens) }
                    }
                    .settingsRow(VaultPageRows.key(row.id), model: model)
                } else {
                    VaultRowView(tokens: tokens, row: row, feed: feed, open: facts.howOpen == row.id, hasMore: false) { EmptyView() }
                        .settingsRow(VaultPageRows.key(row.id), model: model)
                }
            }
            if found == nil {
                SettingsHeading(title: "Your keys", tokens: tokens) {
                    if !facts.keys.isEmpty {
                        Text(facts.keys.count == 1 ? "1 key" : "\(facts.keys.count) keys")
                            .foregroundStyle(AgentsMetrics.mute(tokens)).monospacedDigit().text(tokens, SettingsMetrics.noteFont)
                    }
                }
            }
            ForEach(facts.keys.filter { found?.contains(VaultPageRows.key($0.id)) ?? true }) { row in
                VaultRowView(tokens: tokens, row: row, feed: feed, open: false, hasMore: false) { EmptyView() }
                    .settingsRow(VaultPageRows.key(row.id), model: model)
            }
            if found == nil, !facts.adding {
                VaultAvailableServices(tokens: tokens, facts: facts, feed: feed)
            }
            if found?.contains(VaultPageRows.add) ?? true {
                Group {
                    if facts.adding {
                        VaultAddRow(tokens: tokens, facts: facts, feed: feed)
                    } else {
                        VaultAddButton(tokens: tokens) { feed.during(facts.visit) { feed.add() } }
                            .disabled(facts.addBusy != nil)
                            .overlay(alignment: .trailing) {
                                if facts.savedKeyRow == VaultPageRows.add { VaultSavedKey(tokens: tokens) }
                            }
                    }
                }
                .settingsRow(VaultPageRows.add, model: model)
                .disabled(facts.poolBusy != nil)
            }
            if found == nil, let hostID = facts.hostID, let app = model.app {
                // Part 23: the providers of the voice agent, kept on the same host.
                VaultVoiceProviders(model: model, feed: VoiceProvidersFeed.of(app), hostID: hostID, hostName: facts.hostName)
                    .disabled(facts.poolBusy != nil || facts.host?.isReady != true)
            }
            if !facts.pools.isEmpty || !facts.inactivePools.isEmpty, let hostID = facts.hostID, found?.contains(VaultPageRows.priorities) ?? true {
                VaultPools(feed: feed, hostID: hostID, tokens: tokens)
                    .settingsRow(VaultPageRows.priorities, model: model)
            }
            if let error = facts.refreshError {
                AgentsErrorLine(text: "Could not refresh the Vault. \(PairSheetModel.shown(error))", tokens: tokens)
                AgentsButton(title: "Try again", small: true, tokens: tokens) { feed.reload() }
            }
            if found == nil {
                VaultNote(text: "Kept on \(facts.hostName). A key is never shown again.", tokens: tokens)
                    .padding(.top, VaultMetrics.noteTop - SettingsMetrics.rowPadding)
            }
        }
    }
}

// MARK: - A row

private struct VaultSavedKey: View {
    let tokens: StyleTokens
    private let message = "Key saved"

    var body: some View {
        Label(message, systemImage: "checkmark.circle.fill")
            .font(tokens.ui(SettingsMetrics.descriptionFont))
            .foregroundStyle(Color(tokens.text), Color(tokens.accent))
            .allowsHitTesting(false)
            .accessibilityLabel(message)
            .onAppear { AccessibilityNotification.Announcement(message).post() }
    }
}

/// One key: its mark, name and use, its controls at the right; under it, the question of Remove, the host's refusal,
/// `more` (X's account), and the steps of its How when `open`.
private struct VaultRowView<More: View>: View {
    let tokens: StyleTokens
    let row: VaultRow
    @ObservedObject var feed: VaultFeed
    let open: Bool
    /// `more` draws something.
    let hasMore: Bool
    @ViewBuilder var more: () -> More

    var body: some View {
        let mute = AgentsMetrics.mute(tokens)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: VaultMetrics.rowSpacing) {
                VaultTile(mark: row.mark, tokens: tokens)
                VStack(alignment: .leading, spacing: 0) {
                    Text(row.name).foregroundStyle(Color(tokens.text)).lineLimit(1).text(tokens, SettingsMetrics.labelFont, leading: SettingsMetrics.labelLeading)
                    if feed.facts.savedKeyRow == VaultPageRows.key(row.id) {
                        VaultSavedKey(tokens: tokens)
                    } else {
                        Text(row.use).foregroundStyle(mute).lineLimit(1).text(tokens, VaultMetrics.useFont, leading: VaultMetrics.useLeading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                VaultControls(tokens: tokens, row: row, feed: feed, open: open)
                    .disabled(feed.facts.poolBusy != nil)
            }
            .frame(minHeight: VaultMetrics.rowHeight)
            if row.id == VaultX.elevenLabsID {
                VaultPrioritySummary(feed: feed, row: .elevenLabs(row), tokens: tokens)
                    .padding(.leading, VaultMetrics.textColumn)
            }
            if row.question != nil || row.error != nil || hasMore || open {
                VStack(alignment: .leading, spacing: VaultMetrics.underSpacing) {
                    if let question = row.question {
                        VaultQuestion(text: question, tokens: tokens) {
                            feed.during(row.visit) { feed.keep() }
                        } remove: {
                            feed.during(row.visit) { feed.confirmRemove(row.id, hostID: row.hostID) }
                        }
                        .disabled(feed.facts.poolBusy != nil)
                    }
                    if let error = row.error {
                        AgentsErrorLine(text: PairSheetModel.shown(error), tokens: tokens)
                    }
                    more()
                    if open, let guide = row.guide {
                        VaultSteps(tokens: tokens, steps: guide.steps, note: guide.note, callback: row.id == VaultX.keyID, feed: feed)
                    }
                }
                .padding(.leading, VaultMetrics.textColumn)
                .padding(.bottom, VaultMetrics.underBottom)
            }
        }
    }
}

/// The mark of a row in its square.
struct VaultTile: View {
    let mark: VaultMark
    let tokens: StyleTokens

    var body: some View {
        let size =
            switch mark {
            case .x: VaultMetrics.xMark
            case .elevenLabs: VaultMetrics.elevenLabsMark
            case .key, .plus: VaultMetrics.keyMark
            }
        mark.view(size: size, color: Color(tokens.text))
            .frame(width: VaultMetrics.tile, height: VaultMetrics.tile)
            .background(RoundedRectangle(cornerRadius: VaultMetrics.tileRadius).fill(tokens.pressShade))
            .accessibilityHidden(true)
    }
}

/// The right of a row: How when the row has steps; then what is on its way; or the field with Save (and Cancel of
/// Replace); or the masked value with Replace and Remove.
private struct VaultControls: View {
    let tokens: StyleTokens
    let row: VaultRow
    @ObservedObject var feed: VaultFeed
    let open: Bool

    var body: some View {
        HStack(spacing: VaultMetrics.controlSpacing) {
            if row.guide != nil {
                VaultHowButton(name: row.name, open: open, tokens: tokens) { feed.toggleHow(row.id) }
            }
            if let busy = row.busy {
                VaultBusy(text: busy, tokens: tokens)
            } else if row.id == VaultX.elevenLabsID && feed.facts.voiceSetup != nil {
                EmptyView()
            } else if row.editing {
                let text = feed.draft(row.id)
                VaultField(
                    text: Binding(get: { text }, set: { value in feed.during(row.visit) { feed.type(value, row: row.id, hostID: row.hostID) } }), placeholder: row.placeholder,
                    label: row.fieldLabel, secure: true, focusesAtOnce: row.focusesField, tokens: tokens
                ) {
                    feed.during(row.visit) { feed.save(row.id, hostID: row.hostID) }
                } cancel: {
                    feed.during(row.visit) { feed.cancelEdit(row.id, hostID: row.hostID) }
                }
                AgentsButton(title: "Save", kind: .main, isEnabled: !VaultFeed.trimmed(text).isEmpty, tokens: tokens) {
                    feed.during(row.visit) { feed.save(row.id, hostID: row.hostID) }
                }
                if row.isSet {
                    AgentsButton(title: "Cancel", tokens: tokens) { feed.during(row.visit) { feed.cancelEdit(row.id, hostID: row.hostID) } }
                }
            } else {
                Text(row.masked)
                    .font(tokens.mono(VaultMetrics.maskedFont))
                    .foregroundStyle(Color(tokens.soft))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(width: VaultMetrics.maskedWidth, alignment: .leading)
                    .accessibilityLabel(row.masked.count > 4 ? "Saved, ends in \(String(row.masked.suffix(4)))" : "Saved")
                AgentsButton(title: "Replace", tokens: tokens) { feed.during(row.visit) { feed.replace(row.id, hostID: row.hostID) } }
                AgentsButton(title: "Remove", isEnabled: feed.canRemove(row.id, hostID: row.hostID), tokens: tokens) {
                    feed.during(row.visit) { feed.askRemove(row.id, hostID: row.hostID) }
                }
            }
        }
        .fixedSize()
    }
}

/// A field of the web's look (`KeyField` and the name of a new key): a value never shows (`secure`), a name does.
/// Return saves; Escape cancels.
struct VaultField: View {
    @Binding var text: String
    let placeholder: String
    let label: String
    let secure: Bool
    var width: CGFloat? = VaultMetrics.fieldWidth
    let focusesAtOnce: Bool
    let tokens: StyleTokens
    let submit: () -> Void
    let cancel: () -> Void

    @FocusState private var focused: Bool

    var body: some View {
        let font = secure ? tokens.mono(VaultMetrics.fieldFont) : tokens.ui(AgentsMetrics.fieldFont)
        Group {
            if secure {
                SecureField("", text: $text)
            } else {
                TextField("", text: $text)
            }
        }
        .textFieldStyle(.plain)
        .font(font)
        .foregroundStyle(Color(tokens.text))
        .autocorrectionDisabled()
        .focused($focused)
        .onSubmit(submit)
        .onExitCommand(perform: cancel)
        .background(alignment: .leading) {
            if text.isEmpty {
                Text(placeholder).font(tokens.ui(secure ? VaultMetrics.fieldFont : AgentsMetrics.fieldFont)).foregroundStyle(AgentsMetrics.mute(tokens))
                    .lineLimit(1).allowsHitTesting(false)
            }
        }
        .padding(.horizontal, VaultMetrics.fieldPadding)
        .frame(width: width, height: VaultMetrics.fieldHeight)
        .frame(minWidth: width == nil ? VaultMetrics.nameMinWidth : nil, maxWidth: width == nil ? .infinity : nil)
        .background(RoundedRectangle(cornerRadius: VaultMetrics.fieldRadius).fill(tokens.tintShade))
        .innerRing(focused ? Color(SettingsMetrics.white, alpha: SettingsMetrics.focusAlpha) : tokens.lineShade, radius: VaultMetrics.fieldRadius)
        .accessibilityLabel(label)
        .onAppear {
            if focusesAtOnce { focused = true }
        }
    }
}

/// The question of Remove, in the row: Keep, or Remove in red.
struct VaultQuestion: View {
    let text: String
    let tokens: StyleTokens
    let keep: () -> Void
    let remove: () -> Void

    var body: some View {
        HStack(spacing: AgentsMetrics.buttonSpacing) {
            Text(text).foregroundStyle(Color(tokens.text)).fixedSize(horizontal: false, vertical: true).text(tokens, SettingsMetrics.descriptionFont)
            Spacer(minLength: 0)
            AgentsButton(title: "Keep", small: true, tokens: tokens, action: keep)
            AgentsButton(title: "Remove", kind: .destructive, small: true, tokens: tokens, action: remove)
        }
    }
}

/// What is on its way, with a spinner in the theme's colors.
struct VaultBusy: View {
    let text: String
    let tokens: StyleTokens

    var body: some View {
        HStack(spacing: AgentsMetrics.buttonSpacing) {
            AgentLoadsSpinner(tokens: tokens)
            Text(text).foregroundStyle(Color(tokens.soft)).lineLimit(1).fixedSize().text(tokens, SettingsMetrics.descriptionFont)
        }
        .frame(height: SettingsMetrics.buttonHeight)
    }
}

/// A quiet line where the list would be, and the note under it.
private struct VaultNote: View {
    let text: String
    let tokens: StyleTokens

    var body: some View {
        Text(text)
            .foregroundStyle(AgentsMetrics.mute(tokens))
            .fixedSize(horizontal: false, vertical: true)
            .text(tokens, SettingsMetrics.descriptionFont)
            .padding(.vertical, SettingsMetrics.rowPadding)
    }
}

// MARK: - X

/// The account on X under its row: Sign in with X, the wait for X, or who is signed in with the last sync and Sign
/// out; the host's refusal under it.
private struct VaultAccountView: View {
    let tokens: StyleTokens
    let facts: VaultPageFacts
    let feed: VaultFeed

    var body: some View {
        let mute = AgentsMetrics.mute(tokens)
        let hostID = facts.hostID ?? ""
        VStack(alignment: .leading, spacing: 0) {
            switch facts.account {
            case nil, .noClientID?:
                EmptyView()
            case .signedOut(let problem)?:
                HStack(spacing: VaultMetrics.rowSpacing) {
                    Text(problem.isEmpty ? "Not signed in. Bastion reads your bookmarks once you are." : problem)
                        .foregroundStyle(problem.isEmpty ? mute : AgentsMetrics.amber(tokens))
                        .fixedSize(horizontal: false, vertical: true)
                        .text(tokens, SettingsMetrics.descriptionFont)
                    Spacer(minLength: 0)
                    AgentsButton(title: "Sign in with X", kind: .main, tokens: tokens) { feed.during(facts.visit) { feed.signIn(hostID: hostID) } }
                }
            case .waiting?:
                HStack(spacing: VaultMetrics.rowSpacing) {
                    VaultBusy(text: "Waiting for X…", tokens: tokens)
                        .help("Approve in the browser. Bastion waits up to \(Int(Limits.xLoginWait / 60)) minutes.")
                    Spacer(minLength: 0)
                    AgentsButton(title: "Cancel", tokens: tokens) { feed.during(facts.visit) { feed.cancelSignIn() } }
                }
            case .finishing?:
                VaultBusy(text: "Signing in…", tokens: tokens)
            case .signedIn(let account)?:
                HStack(spacing: VaultMetrics.photoSpacing) {
                    VaultPhoto(account: account, tokens: tokens)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(account.title).foregroundStyle(Color(tokens.text)).lineLimit(1).text(tokens, SettingsMetrics.descriptionFont, .medium)
                        Text(account.sync).foregroundStyle(mute).monospacedDigit().lineLimit(1).text(tokens, SettingsMetrics.descriptionFont)
                        if !account.problem.isEmpty {
                            Text(account.problem).foregroundStyle(AgentsMetrics.amber(tokens)).fixedSize(horizontal: false, vertical: true)
                                .text(tokens, SettingsMetrics.descriptionFont)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    Spacer(minLength: 0)
                    if let busy = facts.accountBusy {
                        VaultBusy(text: busy, tokens: tokens)
                    } else {
                        AgentsButton(title: "Sign out", tokens: tokens) { feed.during(facts.visit) { feed.signOut(hostID: hostID) } }
                    }
                }
            }
            if let error = facts.accountError {
                AgentsErrorLine(text: PairSheetModel.shown(error), tokens: tokens)
            }
        }
    }
}

/// The account's photo, round; its initial on a wash while it is not read.
private struct VaultPhoto: View {
    let account: VaultSignedIn
    let tokens: StyleTokens

    var body: some View {
        Group {
            if let photo = account.photo {
                Image(nsImage: photo).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
            } else {
                Text(account.initial).font(tokens.ui(VaultMetrics.photoFont, .medium)).foregroundStyle(Color(tokens.soft))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(tokens.pressShade)
            }
        }
        .frame(width: VaultMetrics.photo, height: VaultMetrics.photo)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

/// A row's How: a quiet "How" with a chevron, that opens or closes where to get the key under the row.
private struct VaultHowButton: View {
    let name: String
    let open: Bool
    let tokens: StyleTokens
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: VaultMetrics.howSpacing) {
                Text("How").lineLimit(1).fixedSize().text(tokens, SettingsMetrics.descriptionFont)
                Image(systemName: "chevron.down")
                    .font(.system(size: AgentLoadsMetrics.chevron, weight: .semibold))
                    .rotationEffect(.degrees(open ? 180 : 0))
            }
            .foregroundStyle(Color(hovered || open ? tokens.text : tokens.soft))
            .padding(.horizontal, AgentsMetrics.smallButtonPadding)
            .frame(height: AgentsMetrics.smallButtonHeight)
            .background(RoundedRectangle(cornerRadius: AgentsMetrics.smallButtonRadius).fill(hovered || open ? tokens.tintShade : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(AgentsAsDrawn())
        .onHover { hovered = $0 }
        .help("Where to get the \(name) key")
        .accessibilityLabel("How to get the \(name) key")
        .accessibilityValue(open ? "Open" : "Closed")
    }
}

/// Where to get a key, step by step with the link of each page, and a note. X's has the Callback URI to register,
/// with Copy beside it, under its first step (`callback`).
private struct VaultSteps: View {
    let tokens: StyleTokens
    let steps: [String]
    let note: String
    let callback: Bool
    let feed: VaultFeed
    @State private var copied = 0

    var body: some View {
        let mute = AgentsMetrics.mute(tokens)
        VStack(alignment: .leading, spacing: VaultMetrics.stepSpacing) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text("\(index + 1).").foregroundStyle(mute).monospacedDigit().text(tokens, SettingsMetrics.descriptionFont)
                        .frame(width: VaultMetrics.stepNumber, alignment: .leading)
                    VStack(alignment: .leading, spacing: VaultMetrics.stepSpacing) {
                        Text(Self.attributed(step, tokens: tokens))
                            .foregroundStyle(Color(tokens.soft))
                            .tint(Color(tokens.text))
                            .fixedSize(horizontal: false, vertical: true)
                            .text(tokens, SettingsMetrics.descriptionFont)
                        if callback, index == 0 {
                            HStack(spacing: AgentsMetrics.buttonSpacing) {
                                Text(VaultX.callbackURI)
                                    .font(tokens.mono(VaultMetrics.uriFont))
                                    .foregroundStyle(Color(tokens.text))
                                    .textSelection(.enabled)
                                    .lineLimit(1)
                                    .fixedSize()
                                    .padding(.horizontal, VaultMetrics.uriPadding)
                                    .frame(height: VaultMetrics.uriHeight)
                                    .background(RoundedRectangle(cornerRadius: VaultMetrics.uriRadius).fill(tokens.tintShade))
                                    .innerRing(tokens.lineShade, radius: VaultMetrics.uriRadius)
                                    .accessibilityLabel("Callback URI")
                                AgentsButton(title: copied > 0 ? "Copied" : "Copy", small: true, tokens: tokens) { copy() }
                            }
                        }
                    }
                }
            }
            Text(Self.attributed(note, tokens: tokens)).foregroundStyle(mute).fixedSize(horizontal: false, vertical: true)
                .text(tokens, SettingsMetrics.descriptionFont)
                .padding(.leading, VaultMetrics.stepNumber)
        }
        .padding(VaultMetrics.stepsPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: VaultMetrics.stepsRadius).fill(Color(tokens.text, alpha: VaultMetrics.stepsAlpha)))
        // A link of the steps goes through the feed: https only, in the browser.
        .environment(\.openURL, OpenURLAction { url in
            feed.open(url)
            return .handled
        })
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

    /// A step's Markdown: its strong words and its link in the text's color, the strong ones a little heavier; a
    /// command in mono.
    static func attributed(_ markdown: String, tokens: StyleTokens) -> AttributedString {
        var text = (try? AttributedString(markdown: markdown)) ?? AttributedString(markdown)
        for run in text.runs {
            if run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true {
                text[run.range].font = tokens.ui(SettingsMetrics.descriptionFont, .medium)
                text[run.range].foregroundColor = Color(tokens.text)
            }
            if run.link != nil {
                text[run.range].foregroundColor = Color(tokens.text)
                text[run.range].underlineStyle = .single
            }
            if run.inlinePresentationIntent?.contains(.code) == true {
                text[run.range].font = tokens.mono(VaultMetrics.uriFont)
            }
        }
        return text
    }
}

// MARK: - Add a key

/// "Add a key", as the web's row-wide button: a plus where a mark would be.
private struct VaultAddButton: View {
    let tokens: StyleTokens
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: VaultMetrics.rowSpacing) {
                VaultMark.plus.view(size: VaultMetrics.addGlyph, color: Color(tokens.soft))
                    .frame(width: VaultMetrics.tile, height: VaultMetrics.tile)
                Text("Add a key").foregroundStyle(Color(tokens.soft)).text(tokens, SettingsMetrics.labelFont, leading: SettingsMetrics.labelLeading)
                Spacer(minLength: 0)
            }
            .frame(height: VaultMetrics.addHeight)
            .background {
                RoundedRectangle(cornerRadius: AgentsMetrics.formRadius).fill(hovered ? tokens.tintShade : .clear)
                    .padding(.horizontal, -AgentsMetrics.formInset)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .padding(.top, VaultMetrics.addTop)
    }
}

/// A new key: its name, its value, Save and Cancel; the host's refusal under it.
private struct VaultAddRow: View {
    let tokens: StyleTokens
    let facts: VaultPageFacts
    @ObservedObject var feed: VaultFeed

    var body: some View {
        let hostID = facts.hostID ?? ""
        let name = feed.draft(VaultFeed.newName)
        let value = feed.draft(VaultFeed.newValue)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: VaultMetrics.rowSpacing) {
                VaultMark.key.view(size: VaultMetrics.keyMark, color: Color(tokens.soft))
                    .frame(width: VaultMetrics.tile, height: VaultMetrics.tile)
                    .background(RoundedRectangle(cornerRadius: VaultMetrics.tileRadius).fill(tokens.pressShade))
                    .accessibilityHidden(true)
                VaultField(
                    text: Binding(get: { name }, set: { text in feed.during(facts.visit) { feed.type(text, row: VaultFeed.newName, hostID: hostID) } }), placeholder: "Name, like Mapbox",
                    label: "The name of the key", secure: false, width: nil, focusesAtOnce: true, tokens: tokens
                ) {
                    feed.during(facts.visit) { feed.saveNew(hostID: hostID) }
                } cancel: {
                    feed.during(facts.visit) { feed.cancelAdd() }
                }
                .disabled(facts.addBusy != nil)
            }
            .frame(minHeight: VaultMetrics.rowHeight)
            HStack(spacing: VaultMetrics.controlSpacing) {
                if let busy = facts.addBusy {
                    VaultBusy(text: busy, tokens: tokens)
                } else {
                    VaultField(
                        text: Binding(get: { value }, set: { text in feed.during(facts.visit) { feed.type(text, row: VaultFeed.newValue, hostID: hostID) } }), placeholder: "Paste the key",
                        label: "The key", secure: true, width: nil, focusesAtOnce: false, tokens: tokens
                    ) {
                        feed.during(facts.visit) { feed.saveNew(hostID: hostID) }
                    } cancel: {
                        feed.during(facts.visit) { feed.cancelAdd() }
                    }
                    AgentsButton(
                        title: "Save", kind: .main, isEnabled: !VaultFeed.trimmed(name).isEmpty && !VaultFeed.trimmed(value).isEmpty, tokens: tokens
                    ) { feed.during(facts.visit) { feed.saveNew(hostID: hostID) } }
                    AgentsButton(title: "Cancel", tokens: tokens) { feed.during(facts.visit) { feed.cancelAdd() } }
                }
            }
            .padding(.leading, VaultMetrics.textColumn)
            .padding(.bottom, VaultMetrics.underBottom)
            if facts.addBusy == nil {
                VaultServiceShortcuts(tokens: tokens, facts: facts, feed: feed)
            }
            if let error = facts.addError {
                AgentsErrorLine(text: PairSheetModel.shown(error), tokens: tokens)
                    .padding(.leading, VaultMetrics.textColumn)
                    .padding(.bottom, VaultMetrics.underBottom)
            }
        }
    }
}

// MARK: - The window

/// Tells `shown` each window that the page shows in: the feed watches it until it closes.
private struct VaultWindowWatcher: NSViewRepresentable {
    let shown: @MainActor (NSWindow) -> Void

    func makeNSView(context: Context) -> WatcherView {
        let view = WatcherView()
        view.shown = shown
        return view
    }

    func updateNSView(_ view: WatcherView, context: Context) {
        view.shown = shown
    }

    final class WatcherView: NSView {
        var shown: (@MainActor (NSWindow) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { shown?(window) }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
