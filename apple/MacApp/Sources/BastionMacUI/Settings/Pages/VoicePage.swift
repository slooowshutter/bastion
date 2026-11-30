import AppKit
import BastionKit
import SwiftUI
import os

// Part 23 (CONTRACTS-23.md 1.1). The Voice page: for each server Mac, which
// voice agent talks (Bastion's own, or ElevenLabs), its brain, its voice, the
// language of its ears and its prompt. Everything is kept on the server Mac:
// the page reads it with `read_voice_agent`, `read_voice_settings` and
// `list_voices`, and each change is sent at once.

private let voiceLogger = Logger(subsystem: "bastion", category: "settings.voice")

extension SettingsPage {
    static let voice = SettingsPage(
        id: .voice, label: "Voice", glyph: .mic, category: "Voice",
        rows: { _ in VoicePageRows.rows },
        view: { model in
            AnyView(
                SettingsPane(model: model, title: "Voice", note: VoicePageRows.note) {
                    VoiceContent(model: model)
                })
        },
        results: { model, _ in AnyView(VoiceContent(model: model)) })
}

/// The rows of the page for the window's search and the command bar ("Voice: Brain").
enum VoicePageRows {
    static let agent = "voice.agent"
    static let brain = "voice.brain"
    static let voice = "voice.voice"
    static let language = "voice.language"
    static let prompt = "voice.prompt"
    static let note = "The voice agent of Talk, on each server Mac."
    static let rows = [
        SettingsPage.Row(id: agent, label: "Voice agent", description: "Bastion's own, or ElevenLabs", keywords: "talk azure elevenlabs stack speech"),
        SettingsPage.Row(id: brain, label: "Brain", description: "The Claude model that answers", keywords: "model haiku sonnet opus claude llm"),
        SettingsPage.Row(id: voice, label: "Voice", description: "How the agent sounds", keywords: "tts text to speech mai iris"),
        SettingsPage.Row(id: language, label: "Language", description: "What the ears listen for", keywords: "stt speech to text english french"),
        SettingsPage.Row(id: prompt, label: "System prompt", description: "Who the agent is and how it talks", keywords: "prompt instructions persona"),
    ]
}

/// One server Mac's voice as the page holds it.
struct VoiceHostState: Equatable {
    var agent: BNVoiceAgent?
    var settings: BNVoiceSettings?
    var voices: [BNVoice] = []
    var error: String?
    var reading = false
    var saving = false
    /// The last change that the host refused, said under the rows.
    var refused: String?
}

@MainActor
final class VoiceFeed: ObservableObject {
    typealias Send = FilesSource.Send

    @Published private(set) var states: [String: VoiceHostState] = [:]

    private let send: Send
    private weak var app: AppModel?
    private static var feeds: [ObjectIdentifier: VoiceFeed] = [:]

    init(send: @escaping Send) {
        self.send = send
    }

    /// The pictures' feed: these states, and nothing sent.
    static func sample(_ states: [String: VoiceHostState]) -> VoiceFeed {
        let feed = VoiceFeed(send: { _, _, _ in })
        feed.states = states
        return feed
    }

    static func of(_ app: AppModel) -> VoiceFeed {
        feeds = feeds.filter { $0.value.app != nil }
        if let feed = feeds[ObjectIdentifier(app)], feed.app === app { return feed }
        let feed = VoiceFeed(send: { [weak app] hostID, command, done in
            DashboardCommands.send(command, on: app?.work.connection(hostID), done: done)
        })
        feed.app = app
        feeds[ObjectIdentifier(app)] = feed
        return feed
    }

    func state(_ hostID: String) -> VoiceHostState {
        states[hostID] ?? VoiceHostState()
    }

    /// Reads the three answers of a host: the agent, the settings, the voices.
    func read(_ hostID: String) {
        guard !state(hostID).reading else { return }
        change(hostID) { $0.reading = true }
        send(hostID, .readVoiceAgent(BNReadVoiceAgent())) { [weak self] answer in
            guard let self else { return }
            switch answer {
            case .success(.voiceAgent(let agent)):
                self.change(hostID) {
                    $0.agent = agent
                    $0.error = nil
                }
            case .success: self.change(hostID) { $0.error = DashboardCommandFailure.unexpected.text }
            case .failure(let failure):
                voiceLogger.error("the voice agent of a host was not read: \(failure.text, privacy: .public)")
                self.change(hostID) { $0.error = failure.text }
            }
            self.change(hostID) { $0.reading = false }
        }
        readSettings(hostID)
        readVoices(hostID)
    }

    private func readSettings(_ hostID: String) {
        send(hostID, .readVoiceSettings(BNReadVoiceSettings())) { [weak self] answer in
            guard let self else { return }
            if case .success(.voiceSettings(let settings)) = answer {
                self.change(hostID) { $0.settings = settings }
            } else if case .failure(let failure) = answer {
                voiceLogger.error("the voice settings of a host were not read: \(failure.text, privacy: .public)")
            }
        }
    }

    private func readVoices(_ hostID: String) {
        send(hostID, .listVoices(BNListVoices())) { [weak self] answer in
            guard let self else { return }
            switch answer {
            case .success(.voices(let list)): self.change(hostID) { $0.voices = list.voices }
            case .failure(let failure):
                voiceLogger.error("the voices of a host were not listed: \(failure.text, privacy: .public)")
                self.change(hostID) { $0.voices = [] }
            case .success: break
            }
        }
    }

    /// Changes one or more fields of the agent; the others stay as stored.
    func setAgent(_ hostID: String, _ edit: (inout BNSetVoiceAgent) -> Void) {
        var ask = BNSetVoiceAgent()
        edit(&ask)
        let stackChanges = ask.hasStack
        change(hostID) {
            $0.saving = true
            $0.refused = nil
        }
        send(hostID, .setVoiceAgent(ask)) { [weak self] answer in
            guard let self else { return }
            switch answer {
            case .success(.voiceAgent(let agent)):
                self.change(hostID) { $0.agent = agent }
                // The other agent speaks with other voices.
                if stackChanges {
                    self.readSettings(hostID)
                    self.readVoices(hostID)
                }
            case .success: self.change(hostID) { $0.refused = DashboardCommandFailure.unexpected.text }
            case .failure(let failure): self.change(hostID) { $0.refused = failure.text }
            }
            self.change(hostID) { $0.saving = false }
        }
    }

    /// The agent's voice; the music level stays as stored.
    func setVoice(_ hostID: String, _ voice: BNVoice) {
        let settings = state(hostID).settings ?? BNVoiceSettings()
        var ask = BNSetVoiceSettings()
        ask.music = settings.music.isEmpty ? "more" : settings.music
        ask.voiceID = voice.voiceID
        ask.voiceName = voice.name
        change(hostID) { $0.refused = nil }
        send(hostID, .setVoiceSettings(ask)) { [weak self] answer in
            guard let self else { return }
            switch answer {
            case .success(.voiceSettings(let settings)): self.change(hostID) { $0.settings = settings }
            case .success: self.change(hostID) { $0.refused = DashboardCommandFailure.unexpected.text }
            case .failure(let failure): self.change(hostID) { $0.refused = failure.text }
            }
        }
    }

    private func change(_ hostID: String, _ edit: (inout VoiceHostState) -> Void) {
        var state = self.state(hostID)
        edit(&state)
        if states[hostID] != state { states[hostID] = state }
    }
}

/// The names of the brains, as Claude Code names them.
enum VoiceWords {
    static func brain(_ id: String) -> String {
        switch id {
        case "claude-haiku-5-5": "Haiku 5.5, fastest"
        case "claude-sonnet-5-5": "Sonnet 5.5"
        case "claude-opus-5-5": "Opus 5.5, slowest"
        default: id
        }
    }

    static func language(_ id: String) -> String {
        switch id {
        case "en-US": "English"
        case "fr-FR": "Français"
        default: id
        }
    }
}

private struct VoiceContent: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        if let app = model.app {
            VoiceHosts(model: model, machines: MachinesFeed.of(app), feed: VoiceFeed.of(app))
        } else {
            VoiceLine(text: "Connect to a server Mac to set its voice agent.", color: Color(model.tokens.soft), tokens: model.tokens)
        }
    }
}

private struct VoiceHosts: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var machines: MachinesFeed
    @ObservedObject var feed: VoiceFeed

    var body: some View {
        let servers = machines.facts.filter { !$0.isLocal }
        VStack(alignment: .leading, spacing: 0) {
            if servers.isEmpty {
                VoiceLine(
                    text: "No server Mac yet. The voice agent runs on the Mac that runs Bastion for your other devices.",
                    color: Color(model.tokens.soft), tokens: model.tokens)
            }
            ForEach(servers, id: \.id) { host in
                VoiceHostPart(model: model, feed: feed, hostID: host.id, name: host.name, isReady: host.connection == .ready)
            }
        }
        .onAppear {
            machines.watch(true)
            for host in servers where host.connection == .ready { feed.read(host.id) }
        }
        .onDisappear { machines.watch(false) }
        .onChange(of: servers.map { "\($0.id)\($0.connection == .ready)" }) { _, _ in
            for host in servers where host.connection == .ready && feed.state(host.id).agent == nil { feed.read(host.id) }
        }
    }
}

/// One server Mac: its heading, then the rows of its voice agent.
struct VoiceHostPart: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var feed: VoiceFeed
    let hostID: String
    let name: String
    let isReady: Bool

    var body: some View {
        let tokens = model.tokens
        let state = feed.state(hostID)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: SettingsMetrics.buttonSpacing) {
                Text("On \(name)")
                    .foregroundStyle(Color(tokens.text))
                    .lineLimit(1)
                    .text(tokens, SettingsMetrics.headingFont, .medium)
                if state.saving || state.reading { ProgressView().controlSize(.small) }
                Spacer(minLength: 0)
            }
            .padding(.top, NetworkMetrics.hostTop)
            .padding(.bottom, NetworkMetrics.hostBottom)

            if !isReady {
                VoiceLine(text: "\(name) is not connected.", color: Color(tokens.soft), tokens: tokens)
            } else if let agent = state.agent {
                VoiceRows(model: model, feed: feed, hostID: hostID, state: state, agent: agent)
            } else if let error = state.error {
                HStack(spacing: SettingsMetrics.buttonSpacing) {
                    VoiceLine(text: "The voice agent of \(name) was not read: \(error)", color: AgentsMetrics.red(tokens), tokens: tokens)
                    VoiceButton(tokens: tokens, title: "Try again", on: !state.reading) { feed.read(hostID) }
                }
            } else {
                VoiceLine(text: "Reading the voice agent of \(name)…", color: Color(tokens.soft), tokens: tokens)
            }
        }
    }
}

private struct VoiceRows: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var feed: VoiceFeed
    let hostID: String
    let state: VoiceHostState
    let agent: BNVoiceAgent

    var body: some View {
        let tokens = model.tokens
        let own = agent.stack == "bastion"
        VStack(alignment: .leading, spacing: 0) {
            VoiceRow(
                tokens: tokens, label: "Voice agent",
                description: own
                    ? "Bastion's own: Azure Speech hears and speaks, Claude Code thinks on this Mac's plan. About $0.02 a minute."
                    : "ElevenLabs' agent, paid with ElevenLabs credits."
            ) {
                SegmentedControl(
                    choices: [ThemeChoice(value: "bastion", label: "Bastion"), ThemeChoice(value: "elevenlabs", label: "ElevenLabs")],
                    value: agent.stack, label: "Voice agent", tokens: tokens
                ) { stack in feed.setAgent(hostID) { $0.stack = stack } }
            }
            .settingsRow(VoicePageRows.agent, model: model)
            if own && !agent.azureKey {
                HStack(spacing: SettingsMetrics.buttonSpacing) {
                    VoiceLine(
                        text: "Add your Azure Speech key in the Vault, as a key named “Azure Speech”. Until then Talk cannot start.",
                        color: AgentsMetrics.red(tokens), tokens: tokens)
                    VoiceButton(tokens: tokens, title: "Open the Vault", on: true) { model.show(page: .vault, row: nil) }
                }
            }
            VoiceDivider(tokens: tokens)

            VoiceRow(
                tokens: tokens, label: "Brain",
                description: own
                    ? "The Claude model that answers. Haiku starts talking in about 1 s, Sonnet in about 2.5 s."
                    : "ElevenLabs runs its own model: choose Bastion to pick one."
            ) {
                MenuField(
                    choices: agent.brains.map { ThemeChoice(value: $0, label: VoiceWords.brain($0)) },
                    value: agent.brain, label: "Brain", tokens: tokens
                ) { brain in feed.setAgent(hostID) { $0.brain = brain } }
                .disabled(!own)
                .opacity(own ? 1 : SettingsMetrics.offAlpha)
            }
            .settingsRow(VoicePageRows.brain, model: model)
            VoiceDivider(tokens: tokens)

            VoiceRow(tokens: tokens, label: "Voice", description: voiceDescription(own: own)) {
                MenuField(choices: voiceChoices, value: state.settings?.voiceID ?? "", label: "Voice", tokens: tokens) { id in
                    if let voice = state.voices.first(where: { $0.voiceID == id }) { feed.setVoice(hostID, voice) }
                }
                .disabled(state.voices.isEmpty)
                .opacity(state.voices.isEmpty ? SettingsMetrics.offAlpha : 1)
            }
            .settingsRow(VoicePageRows.voice, model: model)
            VoiceDivider(tokens: tokens)

            VoiceRow(
                tokens: tokens, label: "Language",
                description: own ? "The language the ears listen for. The brain answers in it." : "ElevenLabs hears every language by itself."
            ) {
                SegmentedControl(
                    choices: agent.languages.map { ThemeChoice(value: $0, label: VoiceWords.language($0)) },
                    value: agent.language, label: "Language", tokens: tokens
                ) { language in feed.setAgent(hostID) { $0.language = language } }
                .disabled(!own)
                .opacity(own ? 1 : SettingsMetrics.offAlpha)
            }
            .settingsRow(VoicePageRows.language, model: model)
            VoiceDivider(tokens: tokens)

            VoicePromptRow(feed: feed, hostID: hostID, agent: agent, own: own, tokens: tokens)
                .settingsRow(VoicePageRows.prompt, model: model)

            if let refused = state.refused {
                VoiceLine(text: "Not saved: \(refused)", color: AgentsMetrics.red(tokens), tokens: tokens)
            }
            VoiceLine(
                text: "A change applies to the next talk. A talk that runs keeps what it started with.",
                color: Color(tokens.soft), tokens: tokens
            )
            .padding(.top, NetworkMetrics.footTop - SettingsMetrics.rowSpacing)
        }
    }

    private var voiceChoices: [ThemeChoice] {
        var choices = state.voices.map { ThemeChoice(value: $0.voiceID, label: $0.description_p.isEmpty ? $0.name : "\($0.name), \($0.description_p)") }
        if let settings = state.settings, !choices.contains(where: { $0.value == settings.voiceID }) {
            choices.insert(ThemeChoice(value: settings.voiceID, label: settings.voiceName), at: 0)
        }
        return choices
    }

    private func voiceDescription(own: Bool) -> String {
        if state.voices.isEmpty { return own ? "The voices come from Azure Speech once its key is in the Vault." : "The voices of your ElevenLabs account." }
        return own ? "Microsoft's voices on Azure. The MAI-Voice voices start fastest." : "The voices of your ElevenLabs account."
    }
}

/// The prompt: the owner's own, or the default, edited in place and saved on "Save".
private struct VoicePromptRow: View {
    @ObservedObject var feed: VoiceFeed
    let hostID: String
    let agent: BNVoiceAgent
    let own: Bool
    let tokens: StyleTokens
    @State private var draft = ""
    @State private var loaded: String?

    private var stored: String { agent.prompt.isEmpty ? agent.defaultPrompt : agent.prompt }

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsMetrics.descriptionGap * 3) {
            HStack(spacing: SettingsMetrics.buttonSpacing) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: SettingsMetrics.buttonSpacing) {
                        Text("System prompt")
                            .foregroundStyle(Color(tokens.text))
                            .text(tokens, SettingsMetrics.labelFont, leading: SettingsMetrics.labelLeading)
                        Text(agent.prompt.isEmpty ? "Default" : "Your own")
                            .foregroundStyle(Color(tokens.soft))
                            .text(tokens, SettingsMetrics.descriptionFont)
                            .padding(.horizontal, 6)
                            .background(RoundedRectangle(cornerRadius: 4).fill(tokens.tintShade))
                    }
                    Text(
                        own
                            ? "Who the agent is and how it talks. Bastion adds its rules for taking turns after it."
                            : "Used by Bastion's own agent. ElevenLabs keeps the prompt of deploy/voice-agent/agent.json."
                    )
                    .foregroundStyle(Color(tokens.soft))
                    .fixedSize(horizontal: false, vertical: true)
                    .text(tokens, SettingsMetrics.descriptionFont)
                    .frame(maxWidth: SettingsMetrics.descriptionWidth, alignment: .leading)
                    .padding(.top, SettingsMetrics.descriptionGap)
                }
                Spacer(minLength: 0)
                VoiceButton(tokens: tokens, title: "Back to the default", on: !agent.prompt.isEmpty) {
                    feed.setAgent(hostID) { $0.prompt = "" }
                }
                VoiceButton(tokens: tokens, title: "Save", on: draft != stored && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                    let text = draft
                    feed.setAgent(hostID) { $0.prompt = text }
                }
            }
            TextEditor(text: $draft)
                .font(tokens.mono(12))
                .foregroundStyle(Color(tokens.text))
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(height: 280)
                .background(RoundedRectangle(cornerRadius: SettingsMetrics.menuRadius).fill(tokens.tintShade))
                .innerRing(tokens.lineShade, radius: SettingsMetrics.menuRadius)
                .accessibilityLabel("System prompt")
        }
        .padding(.vertical, SettingsMetrics.rowPadding)
        .onAppear { sync() }
        .onChange(of: stored) { _, _ in sync() }
    }

    /// The stored prompt in the field, unless the owner is typing a change of it.
    private func sync() {
        if loaded == nil || draft == loaded { draft = stored }
        loaded = stored
    }
}

/// A row: its words at the left, its control at the right.
private struct VoiceRow<Control: View>: View {
    let tokens: StyleTokens
    let label: String
    let description: String
    @ViewBuilder let control: () -> Control

    var body: some View {
        HStack(spacing: SettingsMetrics.rowSpacing) {
            VStack(alignment: .leading, spacing: 0) {
                Text(label)
                    .foregroundStyle(Color(tokens.text))
                    .text(tokens, SettingsMetrics.labelFont, leading: SettingsMetrics.labelLeading)
                Text(description)
                    .foregroundStyle(Color(tokens.soft))
                    .fixedSize(horizontal: false, vertical: true)
                    .text(tokens, SettingsMetrics.descriptionFont)
                    .frame(maxWidth: SettingsMetrics.descriptionWidth, alignment: .leading)
                    .padding(.top, SettingsMetrics.descriptionGap)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            control()
        }
        .padding(.vertical, SettingsMetrics.rowPadding)
    }
}

private struct VoiceDivider: View {
    let tokens: StyleTokens

    var body: some View {
        Rectangle().fill(tokens.lineShade).frame(height: SettingsMetrics.line)
    }
}

private struct VoiceLine: View {
    let text: String
    let color: Color
    let tokens: StyleTokens

    var body: some View {
        Text(text)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
            .text(tokens, SettingsMetrics.descriptionFont)
            .padding(.vertical, SettingsMetrics.rowPadding / 2)
    }
}

/// The web's `Button`: white at 0.08, at 0.12 under the pointer.
private struct VoiceButton: View {
    let tokens: StyleTokens
    let title: String
    let on: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(tokens.ui(MachinesMetrics.buttonFont))
                .foregroundStyle(Color(tokens.text))
                .lineLimit(1)
                .padding(.horizontal, SettingsMetrics.buttonPadding)
                .frame(height: SettingsMetrics.buttonHeight)
                .background(
                    RoundedRectangle(cornerRadius: SettingsMetrics.buttonRadius)
                        .fill(Color(SettingsMetrics.white, alpha: hovered && on ? MachinesMetrics.buttonHoverAlpha : MachinesMetrics.buttonAlpha)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!on)
        .opacity(on ? 1 : SettingsMetrics.offAlpha)
        .onHover { hovered = $0 }
    }
}
