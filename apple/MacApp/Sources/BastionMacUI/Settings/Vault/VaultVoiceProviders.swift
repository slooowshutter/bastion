import AppKit
import BastionKit
import SwiftUI
import os

// Part 23 (CONTRACTS-23.md 1.2). Settings → Vault → Voice providers: the keys
// that the voice agent's ears, brain and voice use, kept on the host of the
// page. Azure takes its endpoint and a key; OpenRouter a key. The host checks
// a key before it keeps it, and says what it found ("Speech in eastus2, 6
// chat models deployed"). ElevenLabs uses its row above; Claude Code needs
// none.

private let providersLogger = Logger(subsystem: "bastion", category: "settings.voice-providers")

/// One host's providers as the section holds them.
struct VoiceProvidersState: Equatable {
    var providers: [BNVoiceProvider] = []
    var reading = false
    var error: String?
    /// The provider whose fields are open.
    var editing: String?
    var endpoint = ""
    var key = ""
    /// The provider being checked or removed by the host.
    var busy: String?
    struct Removal: Equatable {
        let provider: BNVoiceProvider
        let pool: BNVaultPool?
        let listing: Int
    }

    var removal: Removal?
    var confirming: String? { removal?.provider.providerID }
    /// The host's refusal of the last change, by provider.
    var refused: [String: String] = [:]
}

@MainActor
final class VoiceProvidersFeed: ObservableObject {
    typealias Send = FilesSource.Send

    @Published private(set) var states: [String: VoiceProvidersState] = [:]
    private let send: Send
    weak var vault: VaultFeed?
    private(set) var visit = 0

    func during(_ visit: Int, _ action: () -> Void) {
        if self.visit == visit { action() }
    }

    init(send: @escaping Send) {
        self.send = send
    }

    static func of(_ app: AppModel) -> VoiceProvidersFeed {
        VaultFeed.of(app).providers
    }

    func leaveHost() {
        visit += 1
        states = [:]
    }

    /// The pictures' feed: these states, and nothing sent.
    static func sample(_ states: [String: VoiceProvidersState]) -> VoiceProvidersFeed {
        let feed = VoiceProvidersFeed(send: { _, _, _ in })
        feed.states = states
        return feed
    }

    func state(_ hostID: String) -> VoiceProvidersState { states[hostID] ?? VoiceProvidersState() }

    func read(_ hostID: String) {
        guard vault?.requireCurrent(hostID) != false, !state(hostID).reading, state(hostID).busy == nil else { return }
        let visit = visit
        change(hostID) {
            $0.reading = true
            $0.removal = nil
        }
        send(hostID, .listVoiceProviders(BNListVoiceProviders())) { [weak self] answer in
            guard let self, self.visit == visit else { return }
            self.took(answer, hostID: hostID, provider: nil)
        }
    }

    private func ready(_ hostID: String, _ provider: String) -> Bool {
        let state = state(hostID)
        if let vault, !vault.requireCurrent(hostID) || vault.facts.host?.isReady != true || vault.facts.poolBusy != nil { return false }
        return state.busy == nil && !state.reading && state.providers.contains { $0.providerID == provider && !$0.builtIn }
    }

    func edit(_ hostID: String, provider: BNVoiceProvider) {
        guard ready(hostID, provider.providerID), state(hostID).providers.contains(provider) else { return }
        change(hostID) {
            $0.removal = nil
            $0.editing = provider.providerID
            $0.endpoint = provider.endpoint
            $0.key = ""
            $0.refused[provider.providerID] = nil
        }
    }

    func cancel(_ hostID: String) {
        change(hostID) {
            $0.editing = nil
            $0.removal = nil
            $0.endpoint = ""
            $0.key = ""
        }
    }

    func type(_ hostID: String, endpoint: String? = nil, key: String? = nil) {
        guard vault?.requireCurrent(hostID) != false, state(hostID).editing != nil, state(hostID).busy == nil else { return }
        change(hostID) {
            if let endpoint { $0.endpoint = endpoint }
            if let key { $0.key = key }
        }
    }

    /// Sends the key: the host checks it with the provider before it keeps it.
    func save(_ hostID: String, provider: String) {
        let state = self.state(hostID)
        guard ready(hostID, provider), state.editing == provider else { return }
        var ask = BNSetVoiceProvider()
        ask.providerID = provider
        ask.endpoint = state.endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        ask.key = state.key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ask.key.isEmpty, !ask.endpoint.isEmpty || state.providers.first(where: { $0.providerID == provider })?.needsEndpoint != true else { return }
        submit(.setVoiceProvider(ask), hostID: hostID, provider: provider, secret: ask.key)
    }

    func invalidateRemoval(_ hostID: String) {
        guard state(hostID).removal != nil else { return }
        change(hostID) { $0.removal = nil }
    }

    fileprivate func currentRemoval(_ hostID: String, provider: String) -> VoiceProvidersState.Removal? {
        let state = state(hostID)
        let matches = state.providers.filter { $0.providerID == provider }
        guard !state.reading, state.error == nil, state.busy == nil, matches.count == 1, let row = matches.first else { return nil }
        return vault?.providerRemoval(row, hostID: hostID)
    }

    func askRemove(_ hostID: String, provider: String) {
        guard ready(hostID, provider) else { return }
        guard let removal = currentRemoval(hostID, provider: provider) else {
            invalidateRemoval(hostID)
            change(hostID) { $0.refused[provider] = "Refresh the Vault before removing this key." }
            return
        }
        cancel(hostID)
        change(hostID) {
            $0.removal = removal
            $0.refused[provider] = nil
        }
    }

    func removalQuestion(_ provider: BNVoiceProvider) -> String {
        let question = "Remove the \(provider.name) key?"
        guard vault?.facts.pools.contains(where: { $0.providerID == provider.providerID && $0.keys.count > 1 }) == true else { return question }
        let scope = provider.needsEndpoint ? "the same Azure resource" : provider.name
        return question + " Its alternatives stay saved but inactive until you set up \(scope) again."
    }

    func remove(_ hostID: String, provider: String) {
        guard ready(hostID, provider), let shown = state(hostID).removal, shown.provider.providerID == provider else { return }
        guard currentRemoval(hostID, provider: provider) == shown else {
            cancel(hostID)
            change(hostID) { $0.refused[provider] = "The key list changed. Check it before removing this key." }
            return
        }
        if let pool = shown.pool {
            let change = BNChangeVaultPool.with {
                $0.providerID = provider
                $0.endpoint = pool.endpoint
                $0.removeOriginal = pool
            }
            submit(.changeVaultPool(change), hostID: hostID, provider: provider, secret: "")
            return
        }
        var ask = BNRemoveVoiceProvider()
        ask.providerID = provider
        submit(.removeVoiceProvider(ask), hostID: hostID, provider: provider, secret: "")
    }

    private func submit(_ command: BNCommand.OneOf_Body, hostID: String, provider: String, secret: String) {
        change(hostID) {
            $0.key = ""
            $0.removal = nil
            $0.busy = provider
            $0.refused[provider] = nil
        }
        vault?.providerChanged(on: hostID, refresh: false)
        let checkedRemoval = if case .changeVaultPool = command { true } else { false }
        let visit = visit
        send(hostID, command) { [weak self] answer in
            guard let self, self.visit == visit else { return }
            if checkedRemoval {
                // This reply lists keys, not provider metadata. Reconcile both even on an unconfirmed removal.
                if case .success(.vault) = answer {
                    self.change(hostID) { $0.busy = nil }
                } else {
                    self.took(answer, hostID: hostID, provider: provider)
                }
                self.vault?.providerChanged(on: hostID, refresh: true)
                self.read(hostID)
                return
            }
            self.took(answer, hostID: hostID, provider: provider, secret: secret)
            if case .success(.voiceProviders) = answer {
                self.vault?.providerChanged(on: hostID, refresh: true)
            } else {
                self.vault?.providerChanged(on: hostID, refresh: false)
            }
        }
    }

    private func took(_ answer: DashboardCommands.Answer, hostID: String, provider: String?, secret: String = "") {
        switch answer {
        case .success(.voiceProviders(let list)):
            change(hostID) {
                $0.providers = list.providers
                $0.error = nil
                if provider != nil {
                    $0.editing = nil
                    $0.key = ""
                }
            }
        case .success, .failure:
            providersLogger.error("A voice provider request failed")
            let reason: String
            if case .failure(let failure) = answer {
                reason = VaultFeed.redactedFailure(failure.text, value: secret)
            } else {
                reason = DashboardCommandFailure.unexpected.text
            }
            change(hostID) {
                if let provider { $0.refused[provider] = reason } else { $0.error = reason }
            }
        }
        change(hostID) {
            $0.reading = false
            $0.busy = nil
        }
    }

    private func change(_ hostID: String, _ edit: (inout VoiceProvidersState) -> Void) {
        var state = self.state(hostID)
        edit(&state)
        if states[hostID] != state { states[hostID] = state }
    }
}

/// The section of the Vault: its heading, then a row for each provider.
struct VaultVoiceProviders: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var feed: VoiceProvidersFeed
    let hostID: String
    let hostName: String

    var body: some View {
        let tokens = model.tokens
        let state = feed.state(hostID)
        VStack(alignment: .leading, spacing: 0) {
            SettingsHeading(title: "Voice providers", tokens: tokens) {
                Text("For Talk: its ears, brain and voice")
                    .foregroundStyle(AgentsMetrics.mute(tokens))
                    .text(tokens, SettingsMetrics.noteFont)
            }
            if let error = state.error {
                let message = state.providers.isEmpty ? "\(hostName) did not list its voice providers: \(error)" : "Refresh the voice providers before removing a key."
                AgentsErrorLine(text: message, tokens: tokens)
                AgentsButton(title: "Try again", small: true, tokens: tokens) { feed.read(hostID) }
                    .padding(.vertical, AgentsMetrics.rowButtonsTop)
            } else if state.providers.isEmpty {
                VaultBusy(text: "Reading the voice providers of \(hostName)…", tokens: tokens)
                    .padding(.vertical, SettingsMetrics.rowPadding)
            }
            ForEach(state.providers, id: \.providerID) { provider in
                VaultProviderRow(feed: feed, visit: feed.visit, hostID: hostID, provider: provider, state: state, tokens: tokens)
                    .settingsRow("vault.provider.\(provider.providerID)", model: model)
            }
        }
        .onAppear { feed.read(hostID) }
        .onChange(of: hostID) { _, id in feed.read(id) }
    }
}

private struct VaultProviderRow: View {
    @ObservedObject var feed: VoiceProvidersFeed
    let visit: Int

    let hostID: String
    let provider: BNVoiceProvider
    let state: VoiceProvidersState
    let tokens: StyleTokens

    var body: some View {
        let id = provider.providerID
        let editing = state.editing == id
        let isSet = !provider.masked.isEmpty
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: VaultMetrics.rowSpacing) {
                VaultTile(mark: .key, tokens: tokens)
                VStack(alignment: .leading, spacing: 0) {
                    Text(provider.name).foregroundStyle(Color(tokens.text)).lineLimit(1)
                        .text(tokens, SettingsMetrics.labelFont, leading: SettingsMetrics.labelLeading)
                    Text(provider.gives).foregroundStyle(AgentsMetrics.mute(tokens)).lineLimit(1)
                        .text(tokens, VaultMetrics.useFont, leading: VaultMetrics.useLeading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                controls(editing: editing, isSet: isSet)
                    .disabled(state.busy != nil || state.reading)
            }
            .frame(minHeight: VaultMetrics.rowHeight)
            VStack(alignment: .leading, spacing: VaultMetrics.underSpacing) {
                if state.confirming == id {
                    VaultQuestion(text: feed.removalQuestion(provider), tokens: tokens) {
                        feed.during(visit) { feed.cancel(hostID) }
                    } remove: {
                        feed.during(visit) {
                            if feed.state(hostID).removal == state.removal { feed.remove(hostID, provider: id) }
                        }
                    }
                }
                if editing && state.busy == nil {
                    fields
                }
                if !provider.found.isEmpty {
                    Text(provider.found)
                        .foregroundStyle(Color(tokens.soft))
                        .fixedSize(horizontal: false, vertical: true)
                        .text(tokens, SettingsMetrics.descriptionFont)
                }
                if let refused = state.refused[id] {
                    AgentsErrorLine(text: PairSheetModel.shown(refused), tokens: tokens)
                }
            }
            .padding(.leading, VaultMetrics.textColumn)
            .padding(.bottom, VaultMetrics.underBottom)
        }
    }

    @ViewBuilder private func controls(editing: Bool, isSet: Bool) -> some View {
        let id = provider.providerID
        HStack(spacing: VaultMetrics.controlSpacing) {
            if let url = URL(string: provider.helpURL), !provider.helpURL.isEmpty, !provider.builtIn {
                AgentsButton(title: "Get a key", tokens: tokens) { NSWorkspace.shared.open(url) }
                    .help("Opens the page of \(provider.name) where you make a key")
            }
            if state.busy == id {
                VaultBusy(text: isSet && !editing ? "Removing…" : "Checking with \(provider.name)…", tokens: tokens)
            } else if provider.builtIn {
                EmptyView()
            } else if editing {
                AgentsButton(
                    title: "Save", kind: .main,
                    isEnabled: !state.key.trimmingCharacters(in: .whitespaces).isEmpty
                        && (!provider.needsEndpoint || !state.endpoint.trimmingCharacters(in: .whitespaces).isEmpty),
                    tokens: tokens
                ) { feed.during(visit) { feed.save(hostID, provider: id) } }
                AgentsButton(title: "Cancel", tokens: tokens) { feed.during(visit) { feed.cancel(hostID) } }
            } else if isSet {
                Text(VaultKeyCheck.masked(provider.masked) ? provider.masked : "••••")
                    .font(tokens.mono(VaultMetrics.maskedFont))
                    .foregroundStyle(Color(tokens.soft))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(width: VaultMetrics.maskedWidth, alignment: .leading)
                AgentsButton(title: "Replace", tokens: tokens) { feed.during(visit) { feed.edit(hostID, provider: provider) } }
                AgentsButton(title: "Remove", isEnabled: feed.currentRemoval(hostID, provider: id) != nil, tokens: tokens) {
                    feed.during(visit) { feed.askRemove(hostID, provider: id) }
                }
            } else {
                AgentsButton(title: "Add", kind: .main, tokens: tokens) { feed.during(visit) { feed.edit(hostID, provider: provider) } }
            }
        }
        .fixedSize()
    }

    /// The endpoint (Azure) and the key, one under the other.
    private var fields: some View {
        VStack(alignment: .leading, spacing: VaultMetrics.underSpacing) {
            if provider.needsEndpoint {
                HStack(spacing: VaultMetrics.controlSpacing) {
                    Text("Endpoint").foregroundStyle(Color(tokens.soft)).frame(width: 64, alignment: .leading)
                        .text(tokens, SettingsMetrics.descriptionFont)
                    VaultField(
                        text: Binding(get: { state.endpoint }, set: { text in feed.during(visit) { feed.type(hostID, endpoint: text) } }),
                        placeholder: "https://your-resource.cognitiveservices.azure.com", label: "Endpoint of \(provider.name)",
                        secure: false, width: 380, focusesAtOnce: true, tokens: tokens
                    ) {
                        feed.during(visit) { feed.save(hostID, provider: provider.providerID) }
                    } cancel: {
                        feed.during(visit) { feed.cancel(hostID) }
                    }
                }
            }
            HStack(spacing: VaultMetrics.controlSpacing) {
                Text("Key").foregroundStyle(Color(tokens.soft)).frame(width: 64, alignment: .leading)
                    .text(tokens, SettingsMetrics.descriptionFont)
                VaultField(
                    text: Binding(get: { state.key }, set: { text in feed.during(visit) { feed.type(hostID, key: text) } }),
                    placeholder: "Paste the key", label: "Key of \(provider.name)", secure: true, width: 380,
                    focusesAtOnce: !provider.needsEndpoint, tokens: tokens
                ) {
                    feed.during(visit) { feed.save(hostID, provider: provider.providerID) }
                } cancel: {
                    feed.during(visit) { feed.cancel(hostID) }
                }
            }
            if provider.needsEndpoint {
                Text("Azure portal → your AI services or Speech resource → Keys and Endpoint. One key works for its voices and its models.")
                    .foregroundStyle(AgentsMetrics.mute(tokens))
                    .fixedSize(horizontal: false, vertical: true)
                    .text(tokens, SettingsMetrics.descriptionFont)
            }
        }
    }
}
