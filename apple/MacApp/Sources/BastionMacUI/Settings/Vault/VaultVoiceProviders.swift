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
    /// The host's refusal of the last change, by provider.
    var refused: [String: String] = [:]
}

@MainActor
final class VoiceProvidersFeed: ObservableObject {
    typealias Send = FilesSource.Send

    @Published private(set) var states: [String: VoiceProvidersState] = [:]
    private let send: Send
    private weak var app: AppModel?
    private static var feeds: [ObjectIdentifier: VoiceProvidersFeed] = [:]

    init(send: @escaping Send) {
        self.send = send
    }

    static func of(_ app: AppModel) -> VoiceProvidersFeed {
        feeds = feeds.filter { $0.value.app != nil }
        if let feed = feeds[ObjectIdentifier(app)], feed.app === app { return feed }
        let feed = VoiceProvidersFeed(send: { [weak app] hostID, command, done in
            DashboardCommands.send(command, on: app?.work.connection(hostID), done: done)
        })
        feed.app = app
        feeds[ObjectIdentifier(app)] = feed
        return feed
    }

    /// The pictures' feed: these states, and nothing sent.
    static func sample(_ states: [String: VoiceProvidersState]) -> VoiceProvidersFeed {
        let feed = VoiceProvidersFeed(send: { _, _, _ in })
        feed.states = states
        return feed
    }

    func state(_ hostID: String) -> VoiceProvidersState { states[hostID] ?? VoiceProvidersState() }

    func read(_ hostID: String) {
        guard !state(hostID).reading else { return }
        change(hostID) { $0.reading = true }
        send(hostID, .listVoiceProviders(BNListVoiceProviders())) { [weak self] answer in
            self?.took(answer, hostID: hostID, provider: nil)
        }
    }

    func edit(_ hostID: String, provider: BNVoiceProvider) {
        change(hostID) {
            $0.editing = provider.providerID
            $0.endpoint = provider.endpoint
            $0.key = ""
            $0.refused[provider.providerID] = nil
        }
    }

    func cancel(_ hostID: String) {
        change(hostID) {
            $0.editing = nil
            $0.key = ""
        }
    }

    func type(_ hostID: String, endpoint: String? = nil, key: String? = nil) {
        change(hostID) {
            if let endpoint { $0.endpoint = endpoint }
            if let key { $0.key = key }
        }
    }

    /// Sends the key: the host checks it with the provider before it keeps it.
    func save(_ hostID: String, provider: String) {
        let state = self.state(hostID)
        var ask = BNSetVoiceProvider()
        ask.providerID = provider
        ask.endpoint = state.endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        ask.key = state.key.trimmingCharacters(in: .whitespacesAndNewlines)
        change(hostID) {
            $0.busy = provider
            $0.refused[provider] = nil
        }
        send(hostID, .setVoiceProvider(ask)) { [weak self] answer in
            self?.took(answer, hostID: hostID, provider: provider)
        }
    }

    func remove(_ hostID: String, provider: String) {
        var ask = BNRemoveVoiceProvider()
        ask.providerID = provider
        change(hostID) { $0.busy = provider }
        send(hostID, .removeVoiceProvider(ask)) { [weak self] answer in
            self?.took(answer, hostID: hostID, provider: provider)
        }
    }

    private func took(_ answer: DashboardCommands.Answer, hostID: String, provider: String?) {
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
        case .success:
            change(hostID) { $0.error = DashboardCommandFailure.unexpected.text }
        case .failure(let failure):
            providersLogger.error("a change of the voice providers was not done: \(failure.text, privacy: .public)")
            change(hostID) {
                if let provider { $0.refused[provider] = failure.text } else { $0.error = failure.text }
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
            if let error = state.error, state.providers.isEmpty {
                AgentsErrorLine(text: "\(hostName) did not list its voice providers: \(error)", tokens: tokens)
                AgentsButton(title: "Try again", small: true, tokens: tokens) { feed.read(hostID) }
                    .padding(.vertical, AgentsMetrics.rowButtonsTop)
            } else if state.providers.isEmpty {
                VaultBusy(text: "Reading the voice providers of \(hostName)…", tokens: tokens)
                    .padding(.vertical, SettingsMetrics.rowPadding)
            }
            ForEach(state.providers, id: \.providerID) { provider in
                VaultProviderRow(feed: feed, hostID: hostID, provider: provider, state: state, tokens: tokens)
                    .settingsRow("vault.provider.\(provider.providerID)", model: model)
            }
        }
        .onAppear { feed.read(hostID) }
        .onChange(of: hostID) { _, id in feed.read(id) }
    }
}

private struct VaultProviderRow: View {
    @ObservedObject var feed: VoiceProvidersFeed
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
            }
            .frame(minHeight: VaultMetrics.rowHeight)
            VStack(alignment: .leading, spacing: VaultMetrics.underSpacing) {
                if editing {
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
                ) { feed.save(hostID, provider: id) }
                AgentsButton(title: "Cancel", tokens: tokens) { feed.cancel(hostID) }
            } else if isSet {
                Text(provider.masked)
                    .font(tokens.mono(VaultMetrics.maskedFont))
                    .foregroundStyle(Color(tokens.soft))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(width: VaultMetrics.maskedWidth, alignment: .leading)
                AgentsButton(title: "Replace", tokens: tokens) { feed.edit(hostID, provider: provider) }
                AgentsButton(title: "Remove", tokens: tokens) { feed.remove(hostID, provider: id) }
            } else {
                AgentsButton(title: "Add", kind: .main, tokens: tokens) { feed.edit(hostID, provider: provider) }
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
                        text: Binding(get: { state.endpoint }, set: { feed.type(hostID, endpoint: $0) }),
                        placeholder: "https://your-resource.cognitiveservices.azure.com", label: "Endpoint of \(provider.name)",
                        secure: false, width: 380, focusesAtOnce: true, tokens: tokens
                    ) {
                        feed.save(hostID, provider: provider.providerID)
                    } cancel: {
                        feed.cancel(hostID)
                    }
                }
            }
            HStack(spacing: VaultMetrics.controlSpacing) {
                Text("Key").foregroundStyle(Color(tokens.soft)).frame(width: 64, alignment: .leading)
                    .text(tokens, SettingsMetrics.descriptionFont)
                VaultField(
                    text: Binding(get: { state.key }, set: { feed.type(hostID, key: $0) }),
                    placeholder: "Paste the key", label: "Key of \(provider.name)", secure: true, width: 380,
                    focusesAtOnce: !provider.needsEndpoint, tokens: tokens
                ) {
                    feed.save(hostID, provider: provider.providerID)
                } cancel: {
                    feed.cancel(hostID)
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
