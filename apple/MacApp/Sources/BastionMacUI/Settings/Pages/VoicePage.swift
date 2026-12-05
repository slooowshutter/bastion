import AVFoundation
import AppKit
import BastionKit
import SwiftUI
import os

// Part 23 (CONTRACTS-23.md section 1). The Voice page: for each server Mac,
// the three slots of the voice agent of Talk, each from any provider with a
// key in the Vault: the ears (speech to text), the brain, the voice (text to
// speech, with ▶ to hear it). Then the prompt. Everything is kept on the
// server Mac: the page reads it with `read_voice_agent`,
// `read_voice_settings` and `list_voices`, and sends each change at once.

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
    static let ears = "voice.ears"
    /// Part 28: the speech to text of the mic of every chat.
    static let dictation = "voice.dictation"
    static let brain = "voice.brain"
    static let voice = "voice.voice"
    static let prompt = "voice.prompt"
    static let note = "Talk's voice agent and the mic of every chat, on each server Mac. The providers and their keys are in the Vault."

    /// The note of the chosen item: how fast and how dear, with its provider.
    static func note(of id: String, in choices: [BNVoiceChoice], none: String) -> String {
        guard let choice = choices.first(where: { $0.id == id }) else { return none }
        return choice.note.isEmpty ? choice.group : "\(choice.group): \(choice.note)."
    }
    static let rows = [
        SettingsPage.Row(id: ears, label: "Ears", description: "Speech to text", keywords: "stt speech to text transcription azure listen"),
        SettingsPage.Row(
            id: dictation, label: "Dictation", description: "The mic of every chat",
            keywords: "dictation dictate mic microphone speech to text transcription whisper scribe"),
        SettingsPage.Row(
            id: brain, label: "Brain", description: "The model that answers",
            keywords: "model haiku sonnet opus claude codex opencode antigravity openrouter azure llm"),
        SettingsPage.Row(id: voice, label: "Voice", description: "Text to speech", keywords: "tts text to speech voice mai iris gemini elevenlabs preview"),
        SettingsPage.Row(id: prompt, label: "System prompt", description: "Who the agent is and how it talks", keywords: "prompt instructions persona"),
    ]
}

/// One server Mac's voice agent as the page holds it.
struct VoiceHostState: Equatable {
    var agent: BNVoiceAgent?
    var settings: BNVoiceSettings?
    var voices: [BNVoice] = []
    var error: String?
    var reading = false
    var saving = false
    /// The last change that the host refused, said under the rows.
    var refused: String?
    /// The voice being fetched for ▶, and the one that plays.
    var previewing: String?
    var playing: String?
}

@MainActor
final class VoiceFeed: ObservableObject {
    typealias Send = FilesSource.Send

    @Published private(set) var states: [String: VoiceHostState] = [:]

    private let send: Send
    private weak var app: AppModel?
    private var player: AVAudioPlayer?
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
        send(hostID, .readVoiceSettings(BNReadVoiceSettings())) { [weak self] answer in
            if case .success(.voiceSettings(let settings)) = answer {
                self?.change(hostID) { $0.settings = settings }
            } else if case .failure(let failure) = answer {
                voiceLogger.error("the voice settings of a host were not read: \(failure.text, privacy: .public)")
            }
        }
        send(hostID, .listVoices(BNListVoices())) { [weak self] answer in
            switch answer {
            case .success(.voices(let list)): self?.change(hostID) { $0.voices = list.voices }
            case .failure(let failure):
                voiceLogger.error("the voices of a host were not listed: \(failure.text, privacy: .public)")
                self?.change(hostID) { $0.voices = [] }
            case .success: break
            }
        }
    }

    /// Changes one or more fields of the agent; the others stay as stored.
    func setAgent(_ hostID: String, _ edit: (inout BNSetVoiceAgent) -> Void) {
        var ask = BNSetVoiceAgent()
        edit(&ask)
        change(hostID) {
            $0.saving = true
            $0.refused = nil
        }
        send(hostID, .setVoiceAgent(ask)) { [weak self] answer in
            guard let self else { return }
            switch answer {
            case .success(.voiceAgent(let agent)): self.change(hostID) { $0.agent = agent }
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

    /// ▶: the host says a sentence with the voice, and this Mac plays it. A second ▶ stops it.
    func preview(_ hostID: String, voiceID: String) {
        if state(hostID).playing == voiceID {
            player?.stop()
            change(hostID) { $0.playing = nil }
            return
        }
        var ask = BNPreviewVoice()
        ask.voiceID = voiceID
        change(hostID) {
            $0.previewing = voiceID
            $0.refused = nil
        }
        send(hostID, .previewVoice(ask)) { [weak self] answer in
            guard let self else { return }
            self.change(hostID) { $0.previewing = nil }
            switch answer {
            case .success(.voicePreview(let preview)): self.play(preview.pcm, hostID: hostID, voiceID: voiceID)
            case .success: self.change(hostID) { $0.refused = DashboardCommandFailure.unexpected.text }
            case .failure(let failure): self.change(hostID) { $0.refused = failure.text }
            }
        }
    }

    private func play(_ pcm: Data, hostID: String, voiceID: String) {
        do {
            player?.stop()
            let player = try AVAudioPlayer(data: Self.wave(pcm))
            self.player = player
            player.play()
            change(hostID) { $0.playing = voiceID }
            let seconds = player.duration
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(seconds))
                self?.change(hostID) { if $0.playing == voiceID { $0.playing = nil } }
            }
        } catch {
            voiceLogger.error("a preview of a voice did not play: \(error.localizedDescription, privacy: .public)")
            change(hostID) { $0.refused = "The preview did not play: \(error.localizedDescription)" }
        }
    }

    /// 16 kHz 16-bit mono PCM in a WAV file, as `AVAudioPlayer` takes it.
    static func wave(_ pcm: Data) -> Data {
        var data = Data()
        func put<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        data.append(contentsOf: Array("RIFF".utf8))
        put(UInt32(36 + pcm.count))
        data.append(contentsOf: Array("WAVEfmt ".utf8))
        put(UInt32(16))
        put(UInt16(1))
        put(UInt16(1))
        put(UInt32(16_000))
        put(UInt32(32_000))
        put(UInt16(2))
        put(UInt16(16))
        data.append(contentsOf: Array("data".utf8))
        put(UInt32(pcm.count))
        data.append(pcm)
        return data
    }

    private func change(_ hostID: String, _ edit: (inout VoiceHostState) -> Void) {
        var state = self.state(hostID)
        edit(&state)
        if states[hostID] != state { states[hostID] = state }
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
            // Each time the page shows: a provider added in the Vault brings new choices.
            for host in servers where host.connection == .ready { feed.read(host.id) }
        }
        .onDisappear { machines.watch(false) }
        .onChange(of: servers.map { "\($0.id)\($0.connection == .ready)" }) { _, _ in
            for host in servers where host.connection == .ready && feed.state(host.id).agent == nil { feed.read(host.id) }
        }
    }
}

/// One server Mac: its heading, then its three slots and its prompt.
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
                    AgentsButton(title: "Try again", isEnabled: !state.reading, tokens: tokens) { feed.read(hostID) }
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
        VStack(alignment: .leading, spacing: 0) {
            if !agent.problem.isEmpty {
                HStack(spacing: SettingsMetrics.buttonSpacing) {
                    VoiceLine(text: agent.problem, color: AgentsMetrics.red(tokens), tokens: tokens)
                    Spacer(minLength: 0)
                    AgentsButton(title: "Open the Vault", tokens: tokens) { model.show(page: .vault, row: nil) }
                }
                .padding(.bottom, SettingsMetrics.rowPadding / 2)
            }

            VoiceRow(tokens: tokens, label: "Ears", description: note(of: agent.ears, in: agent.earsChoices, none: "Speech to text. Add Microsoft Azure in the Vault.")) {
                VoiceMenu(
                    items: agent.earsChoices.map { VoiceMenu.Item(id: $0.id, label: $0.label, group: $0.group) },
                    value: agent.ears, label: "Ears", empty: "No provider", tokens: tokens
                ) { ears in feed.setAgent(hostID) { $0.ears = ears } }
            }
            .settingsRow(VoicePageRows.ears, model: model)
            VoiceDivider(tokens: tokens)

            VoiceDictationRow(feed: feed, hostID: hostID, agent: agent, tokens: tokens)
                .settingsRow(VoicePageRows.dictation, model: model)
            VoiceDivider(tokens: tokens)

            VoiceRow(tokens: tokens, label: "Brain", description: note(of: agent.brain, in: agent.brainChoices, none: "The model that answers.")) {
                VoiceMenu(
                    items: agent.brainChoices.map { VoiceMenu.Item(id: $0.id, label: $0.label, group: $0.group) },
                    value: agent.brain, label: "Brain", empty: "No brain", tokens: tokens
                ) { brain in feed.setAgent(hostID) { $0.brain = brain } }
            }
            .settingsRow(VoicePageRows.brain, model: model)
            VoiceDivider(tokens: tokens)

            VoiceRow(tokens: tokens, label: "Voice", description: voiceNote) {
                HStack(spacing: SettingsMetrics.buttonSpacing) {
                    let current = state.settings?.voiceID ?? ""
                    VoicePlayButton(
                        playing: state.playing == current, waiting: state.previewing == current, isEnabled: !current.isEmpty && !state.voices.isEmpty,
                        tokens: tokens
                    ) { feed.preview(hostID, voiceID: current) }
                    VoiceMenu(
                        items: voiceItems, value: current, label: "Voice", empty: "No voice", tokens: tokens
                    ) { id in
                        if let voice = state.voices.first(where: { $0.voiceID == id }) { feed.setVoice(hostID, voice) }
                    }
                }
            }
            .settingsRow(VoicePageRows.voice, model: model)
            VoiceDivider(tokens: tokens)

            VoicePromptRow(feed: feed, hostID: hostID, agent: agent, tokens: tokens)
                .settingsRow(VoicePageRows.prompt, model: model)

            if let refused = state.refused {
                VoiceLine(text: "Not done: \(refused)", color: AgentsMetrics.red(tokens), tokens: tokens)
            }
            VoiceLine(
                text: "A change applies to the next talk or dictation. English and French are both heard: the agent answers in the one you speak.",
                color: Color(tokens.soft), tokens: tokens
            )
            .padding(.top, NetworkMetrics.footTop - SettingsMetrics.rowSpacing)
        }
    }

    /// The note of the chosen item: how fast and how dear, with its provider.
    private func note(of id: String, in choices: [BNVoiceChoice], none: String) -> String {
        VoicePageRows.note(of: id, in: choices, none: none)
    }

    private var voiceItems: [VoiceMenu.Item] {
        var items = state.voices.map { voice in
            VoiceMenu.Item(id: voice.voiceID, label: voice.description_p.isEmpty ? voice.name : "\(voice.name), \(voice.description_p)", group: voice.group)
        }
        if let settings = state.settings, !settings.voiceID.isEmpty, !items.contains(where: { $0.id == settings.voiceID }) {
            items.insert(VoiceMenu.Item(id: settings.voiceID, label: settings.voiceName, group: "Now"), at: 0)
        }
        return items
    }

    private var voiceNote: String {
        guard let voice = state.voices.first(where: { $0.voiceID == state.settings?.voiceID }) else {
            return state.voices.isEmpty ? "Text to speech. Add a provider in the Vault." : "Text to speech. ▶ plays it."
        }
        return voice.note.isEmpty ? "\(voice.group). ▶ plays it." : "\(voice.group): \(voice.note). ▶ plays it."
    }
}

/// Part 28 (CONTRACTS-28.md 1). The speech to text of the mic of every chat
/// on this server Mac: its own slot of the voice agent, apart from the ears
/// of Talk. The menu is the host's choices under their provider; a pick is
/// sent at once.
struct VoiceDictationRow: View {
    @ObservedObject var feed: VoiceFeed
    let hostID: String
    let agent: BNVoiceAgent
    let tokens: StyleTokens

    /// With no provider for it in the Vault.
    static let none = "The mic of every chat. Add Microsoft Azure or OpenRouter in the Vault."

    /// The choices of the host, in its order, under their provider.
    var items: [VoiceMenu.Item] {
        agent.dictationChoices.map { VoiceMenu.Item(id: $0.id, label: $0.label, group: $0.group) }
    }

    /// The note of the choice ("Microsoft Azure: words as you speak, …"), or what is missing.
    var description: String {
        VoicePageRows.note(of: agent.dictation, in: agent.dictationChoices, none: Self.none)
    }

    /// A choice of the menu: the host keeps it, the other slots stay.
    func pick(_ id: String) {
        feed.setAgent(hostID) { $0.dictation = id }
    }

    var body: some View {
        VoiceRow(tokens: tokens, label: "Dictation", description: description) {
            VoiceMenu(items: items, value: agent.dictation, label: "Dictation", empty: "No provider", tokens: tokens) { pick($0) }
        }
    }
}

/// A menu of items under the heading of their provider, drawn as `MenuField`.
struct VoiceMenu: View {
    nonisolated struct Item: Hashable, Sendable {
        let id: String
        let label: String
        let group: String
    }

    nonisolated struct GroupSection: Equatable, Sendable {
        let group: String
        let items: [Item]
        let asSubmenu: Bool
    }

    nonisolated static let submenuThreshold = 12

    nonisolated static func sections(from items: [Item]) -> [GroupSection] {
        var groups: [String] = []
        var grouped: [String: [Item]] = [:]
        for item in items {
            if grouped[item.group] == nil { groups.append(item.group) }
            grouped[item.group, default: []].append(item)
        }
        return groups.map { group in
            let groupItems = grouped[group] ?? []
            return GroupSection(group: group, items: groupItems, asSubmenu: groupItems.count > submenuThreshold)
        }
    }

    let items: [Item]
    let value: String
    let label: String
    let empty: String
    let tokens: StyleTokens
    let onChange: (String) -> Void

    var body: some View {
        let chosen = items.first { $0.id == value }?.label ?? (items.isEmpty ? empty : value)
        let sections = Self.sections(from: items)
        return Menu {
            ForEach(sections, id: \.group) { section in
                if section.asSubmenu {
                    let hasChosen = section.items.contains { $0.id == value }
                    Menu {
                        ForEach(section.items, id: \.id) { item in
                            menuItemButton(item)
                        }
                    } label: {
                        let title = "\(section.group) (\(section.items.count))"
                        if hasChosen { Label(title, systemImage: "checkmark") } else { Text(title) }
                    }
                } else {
                    Section(section.group) {
                        ForEach(section.items, id: \.id) { item in
                            menuItemButton(item)
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: SettingsMetrics.menuSpacing) {
                Text(chosen)
                    .font(tokens.ui(SettingsMetrics.menuFont))
                    .foregroundStyle(Color(tokens.text))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                SettingsGlyph.chevronsUpDown.view(size: SettingsMetrics.menuGlyph, color: Color(tokens.soft))
            }
            .padding(.leading, SettingsMetrics.menuLeading)
            .padding(.trailing, SettingsMetrics.menuTrailing)
            .frame(width: 300, height: SettingsMetrics.menuHeight)
            .background(RoundedRectangle(cornerRadius: SettingsMetrics.menuRadius).fill(Color(tokens.text, alpha: SettingsMetrics.menuAlpha)))
            .contentShape(RoundedRectangle(cornerRadius: SettingsMetrics.menuRadius))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(items.isEmpty)
        .opacity(items.isEmpty ? SettingsMetrics.offAlpha : 1)
        .accessibilityLabel("\(label): \(chosen)")
    }

    @ViewBuilder private func menuItemButton(_ item: Item) -> some View {
        Button {
            onChange(item.id)
        } label: {
            if item.id == value { Label(item.label, systemImage: "checkmark") } else { Text(item.label) }
        }
    }
}

/// ▶ of the chosen voice: a spinner while the host makes the sound, ■ while it plays.
private struct VoicePlayButton: View {
    let playing: Bool
    let waiting: Bool
    let isEnabled: Bool
    let tokens: StyleTokens
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Group {
                if waiting {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: playing ? "stop.fill" : "play.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color(tokens.text))
                }
            }
            .frame(width: SettingsMetrics.menuHeight, height: SettingsMetrics.menuHeight)
            .background(
                RoundedRectangle(cornerRadius: SettingsMetrics.menuRadius)
                    .fill(Color(tokens.text, alpha: hovered && isEnabled ? AgentsMetrics.buttonHoverAlpha : AgentsMetrics.buttonAlpha)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled || waiting)
        .opacity(isEnabled ? 1 : SettingsMetrics.offAlpha)
        .onHover { hovered = $0 }
        .help(playing ? "Stop" : "Hear this voice")
        .accessibilityLabel(playing ? "Stop the preview" : "Hear this voice")
    }
}

/// The prompt: the owner's own, or the default, edited in place and saved on "Save".
private struct VoicePromptRow: View {
    @ObservedObject var feed: VoiceFeed
    let hostID: String
    let agent: BNVoiceAgent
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
                    Text("Who the agent is and how it talks, whatever the brain. Bastion adds its rules for taking turns after it.")
                        .foregroundStyle(Color(tokens.soft))
                        .fixedSize(horizontal: false, vertical: true)
                        .text(tokens, SettingsMetrics.descriptionFont)
                        .frame(maxWidth: SettingsMetrics.descriptionWidth, alignment: .leading)
                        .padding(.top, SettingsMetrics.descriptionGap)
                }
                Spacer(minLength: 0)
                AgentsButton(title: "Back to the default", isEnabled: !agent.prompt.isEmpty, tokens: tokens) {
                    feed.setAgent(hostID) { $0.prompt = "" }
                }
                AgentsButton(
                    title: "Save", kind: .main, isEnabled: draft != stored && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    tokens: tokens
                ) {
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
