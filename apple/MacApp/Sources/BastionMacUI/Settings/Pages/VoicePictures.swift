import AppKit
import BastionKit
import SwiftUI

// Part 23. The Voice page of the pictures: `BastionApp --fixture --settings
// --voice <case>` draws charlot's voice agent as the page shows it, with no
// app and nothing sent. The parts are the page's own views.

public enum VoicePictures {
    public enum Case: String, CaseIterable, Sendable {
        /// Bastion's own agent, with its key.
        case bastion
        /// Bastion's own agent, no key in the Vault yet.
        case noKey = "no-key"
        /// ElevenLabs talks.
        case elevenlabs
    }

    static let hostID = "charlot"

    static func state(_ kind: Case) -> VoiceHostState {
        var agent = BNVoiceAgent()
        agent.stack = kind == .elevenlabs ? "elevenlabs" : "bastion"
        agent.brain = "claude-haiku-5-5"
        agent.brains = ["claude-haiku-5-5", "claude-sonnet-5-5", "claude-opus-5-5"]
        agent.language = "en-US"
        agent.languages = ["en-US", "fr-FR"]
        agent.defaultPrompt = """
            # Who you are
            You are Bastion, the voice brainstorm partner of a founder. He builds software products with a team of AI coding \
            agents that run on his Mac in the Bastion app. He talks to you through his earphones while he walks in the street.

            # How you speak
            - One to three short sentences per turn. Plain spoken English: no lists, no headings, no markdown.
            - Ask one sharp question at a time: the one that matters most now.
            """
        agent.azureKey = kind != .noKey
        var settings = BNVoiceSettings()
        settings.music = "more"
        settings.voiceID = kind == .elevenlabs ? "56bWURjYFHyYyVf490Dp" : "en-US-Iris:MAI-Voice-2.1-Flash"
        settings.voiceName = kind == .elevenlabs ? "Emma" : "Iris"
        settings.stored = true
        let voices: [BNVoice] =
            kind == .elevenlabs
            ? [voice("56bWURjYFHyYyVf490Dp", "Emma", "warm, British")]
            : kind == .noKey
                ? []
                : [
                    voice("en-US-Iris:MAI-Voice-2.1-Flash", "Iris", "MAI-Voice 2.1 Flash, fast, Female"),
                    voice("en-US-Grant:MAI-Voice-2.1-Flash", "Grant", "MAI-Voice 2.1 Flash, fast, Male"),
                    voice("en-US-Ava:DragonHDLatestNeural", "Ava", "HD, Female"),
                ]
        return VoiceHostState(agent: agent, settings: settings, voices: voices)
    }

    private static func voice(_ id: String, _ name: String, _ description: String) -> BNVoice {
        var voice = BNVoice()
        voice.voiceID = id
        voice.name = name
        voice.description_p = description
        return voice
    }

    /// The Voice page of the picture of `kind`.
    static func page(_ kind: Case) -> SettingsPage {
        SettingsPage(
            id: .voice, label: "Voice", glyph: .mic, category: "Voice",
            rows: { _ in [] },
            view: { model in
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
