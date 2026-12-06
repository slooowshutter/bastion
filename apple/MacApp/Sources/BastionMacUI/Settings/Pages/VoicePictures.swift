import AppKit
import BastionKit
import SwiftUI

// Part 23. The Voice page and the Vault's voice providers of the pictures:
// `BastionApp --fixture --settings --voice <case>` draws charlot's voice agent
// as the page shows it, with no app and nothing sent. The parts are the
// page's own views.

public enum VoicePictures {
    public enum Case: String, CaseIterable, Sendable {
        /// Azure, OpenRouter and Claude Code: every slot has choices.
        case ready
        /// No provider yet: the page says what is missing.
        case empty
        /// The Vault's section of the providers, Azure set, OpenRouter being added.
        case providers
    }

    static let hostID = "charlot"

    private static func choice(_ id: String, _ label: String, _ group: String, _ note: String) -> BNVoiceChoice {
        var choice = BNVoiceChoice()
        choice.id = id
        choice.label = label
        choice.group = group
        choice.note = note
        return choice
    }

    private static func voice(_ id: String, _ name: String, _ description: String, _ group: String, _ note: String) -> BNVoice {
        var voice = BNVoice()
        voice.voiceID = id
        voice.name = name
        voice.description_p = description
        voice.group = group
        voice.note = note
        return voice
    }

    static func state(_ kind: Case) -> VoiceHostState {
        var agent = BNVoiceAgent()
        agent.defaultPrompt = """
            # Who you are
            You are Bastion, the voice brainstorm partner of a founder. He builds software products with a team of AI coding \
            agents that run on his Mac in the Bastion app. He talks to you through his earphones while he walks in the street.

            # How you speak
            - One to three short sentences per turn. Plain spoken English: no lists, no headings, no markdown.
            - Ask one sharp question at a time: the one that matters most now.
            """
        agent.brainChoices = [
            choice("claude-haiku-5-5", "Haiku 5.5", "Claude Code, your plan", "first words in about 1 s"),
            choice("claude-sonnet-5-5", "Sonnet 5.5", "Claude Code, your plan", "first words in about 2.5 s"),
        ]
        agent.brain = "claude-haiku-5-5"
        var settings = BNVoiceSettings()
        settings.music = "more"
        settings.stored = true
        var voices: [BNVoice] = []
        if kind == .empty {
            agent.problem = "Add Microsoft Azure in Settings, Vault, Voice providers: the voice agent needs it to hear you."
            settings.voiceID = "56bWURjYFHyYyVf490Dp"
            settings.voiceName = "Emma"
        } else {
            agent.earsChoices = [choice("azure", "Azure Speech", "Microsoft Azure", "English and French, found by itself, about $1 an hour")]
            agent.ears = "azure"
            // Part 28 (CONTRACTS-28.md 1): the choices of the mic of every chat, as the host lists them.
            agent.dictationChoices = [
                choice("azure", "Azure Speech", "Microsoft Azure", "words as you speak, English and French, about $1 an hour"),
                choice("openrouter:microsoft/mai-transcribe-2", "MAI-Transcribe 2", "OpenRouter", "words when you stop, in about 0.7 s, $0.10 an hour"),
                choice("openrouter:openai/gpt-transcribe", "GPT Transcribe", "OpenRouter", "words when you stop, in about 1.1 s, $0.27 an hour"),
                choice("openrouter:mistralai/voxtral-small-transcribe-3-0", "Voxtral Small Transcribe 3", "OpenRouter", "words when you stop, in about 1.2 s, $0.24 an hour"),
                choice("openrouter:elevenlabs/scribe-v2", "Scribe v2", "OpenRouter", "words when you stop, in about 0.9 s, $0.22 an hour"),
                choice("openrouter:openai/gpt-4o-mini-transcribe", "GPT-4o mini Transcribe", "OpenRouter", "words when you stop, in about 0.9 s, $0.11 an hour"),
                choice("openrouter:openai/whisper-large-v3-turbo", "Whisper Large v3 Turbo", "OpenRouter", "words when you stop, in about 1.5 s, $0.05 an hour"),
            ]
            agent.dictation = "azure"
            agent.brainChoices += [
                choice("codex:gpt-5.6-luna", "GPT-5.6-Luna", "Codex, your plan", "on your ChatGPT plan"),
                choice("opencode:openai/gpt-5.4-mini", "GPT-5.4 Mini", "OpenCode · openai", "via OpenCode"),
                choice("openrouter:anthropic/claude-haiku-5.5", "Claude Haiku 5.5", "OpenRouter", "first words in about 2.4 s, pay per use"),
                choice("azure:voice-prototype-gpt-oss-120b", "gpt-oss-120b", "Microsoft Azure, your deployments", "first words in about 0.9 s"),
            ]
            settings.voiceID = "azure:en-US-Iris:MAI-Voice-2.1-Flash"
            settings.voiceName = "Iris (English)"
            voices = [
                voice("azure:en-US-Iris:MAI-Voice-2.1-Flash", "Iris (English)", "MAI-Voice 2.1 Flash, Female", "Microsoft Azure", "starts in about 0.5 s"),
                voice("azure:fr-FR-Marc:MAI-Voice-2.1-Flash", "Marc (French)", "MAI-Voice 2.1 Flash, Male", "Microsoft Azure", "starts in about 0.5 s"),
                voice(
                    "openrouter:google/gemini-3.8-flash-lite-tts:Kore", "Kore", "Gemini 3.8 Flash Lite", "Google, through OpenRouter",
                    "starts in about 1.5 s, English and French"),
            ]
        }
        return VoiceHostState(agent: agent, settings: settings, voices: voices)
    }

    static func providers() -> VoiceProvidersState {
        func provider(_ id: String, _ name: String, _ gives: String, masked: String = "", found: String = "", endpoint: String = "", builtIn: Bool = false)
            -> BNVoiceProvider
        {
            var provider = BNVoiceProvider()
            provider.providerID = id
            provider.name = name
            provider.gives = gives
            provider.needsEndpoint = id == "azure"
            provider.endpoint = endpoint
            provider.masked = masked
            provider.found = found
            provider.helpURL = builtIn ? "" : "https://example.com"
            provider.builtIn = builtIn
            return provider
        }
        var state = VoiceProvidersState()
        state.providers = [
            provider(
                "azure", "Microsoft Azure", "Ears, voices, and the models you deployed", masked: "8dWQ••••KJn2",
                found: "Speech in eastus2, 6 chat models deployed.", endpoint: "https://blendai-east-us-2.cognitiveservices.azure.com"),
            provider("openrouter", "OpenRouter", "Brains (any model) and Google's voices"),
            provider(
                "elevenlabs", "ElevenLabs", "Voices", found: "Its key has no Text to speech access: turn it on for the key on ElevenLabs.",
                builtIn: true),
            provider("claude", "Claude Code", "Brains, on your Claude plan", found: "Installed on this server Mac (2 accounts). No key needed.", builtIn: true),
            provider("codex", "Codex", "Brains, on your ChatGPT plan", found: "Installed on this server Mac. No key needed.", builtIn: true),
            provider("opencode", "OpenCode", "Brains, via your OpenCode providers", found: "Installed on this server Mac. No key needed.", builtIn: true),
            provider("antigravity", "Antigravity", "Brains, on your Google plan", found: "Not installed on this server Mac.", builtIn: true),
        ]
        state.editing = "openrouter"
        return state
    }

    /// The page of the picture of `kind`.
    static func page(_ kind: Case) -> SettingsPage {
        SettingsPage(
            id: .voice, label: "Voice", glyph: .mic, category: "Voice",
            rows: { _ in [] },
            view: { model in
                if kind == .providers {
                    let feed = VoiceProvidersFeed.sample([hostID: providers()])
                    return AnyView(
                        SettingsPane(model: model, title: "Vault") {
                            VaultVoiceProviders(model: model, feed: feed, hostID: hostID, hostName: "charlot")
                        })
                }
                let feed = VoiceFeed.sample([hostID: state(kind)])
                return AnyView(
                    SettingsPane(model: model, title: "Voice", note: VoicePageRows.note) {
                        VoiceHostPart(model: model, feed: feed, hostID: hostID, name: "charlot", isReady: true)
                    })
            },
            results: { _, _ in AnyView(EmptyView()) })
    }
}

extension SettingsWindowController {
    /// Part 23. The Settings window at the Voice page of the picture of `sample` (a `VoicePictures.Case` name) as a PNG,
    /// at `size` (the window's own when nil), with no window on the screen. Nil: no such sample.
    public static func voicePicture(style: StyleModel, sample: String, size: NSSize? = nil) throws -> Data? {
        guard let kind = VoicePictures.Case(rawValue: sample) else { return nil }
        let groups = SettingsPage.groups.map { group in group.map { $0.id == .voice ? VoicePictures.page(kind) : $0 } }
        let controller = SettingsWindowController(style: style, drawsLights: true, groups: groups)
        controller.model.page = .voice
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        return try controller.picture(size: size)
    }
}
