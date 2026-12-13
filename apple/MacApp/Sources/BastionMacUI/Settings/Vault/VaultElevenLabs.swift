import BastionKit
import SwiftUI

/// Bound to the local socket and the masked alternatives shown when the form opened.
struct VaultVoiceSetup: Equatable {
    let hostID: String
    let connection: ObjectIdentifier
    let visit: Int
    let inactive: BNVaultPool?

    static func refusal(agent: String, key: String) -> String? {
        for (name, value) in [("agent ID", agent), ("API key", key)] {
            if value.isEmpty || !value.unicodeScalars.allSatisfy({ $0.isASCII && !$0.properties.isWhitespace && $0.properties.generalCategory != .control }) {
                return "Enter an ElevenLabs \(name) using printable ASCII without spaces."
            }
        }
        return nil
    }

    var note: String {
        if let inactive {
            let count = inactive.keys.count
            let saved = count == 1 ? "your saved alternative" : "all \(count) saved alternatives"
            return "Setting up Talk also reactivates \(saved) in the saved order. Each key must have access to this agent."
        }
        return "Use the agent ID from ElevenLabs and an API key with access to that agent."
    }
}

struct VaultElevenLabsForm: View {
    @ObservedObject var feed: VaultFeed
    let setup: VaultVoiceSetup
    let tokens: StyleTokens

    var body: some View {
        VStack(alignment: .leading, spacing: VaultMetrics.underSpacing) {
            Text(setup.note)
                .foregroundStyle(AgentsMetrics.mute(tokens))
                .fixedSize(horizontal: false, vertical: true)
                .text(tokens, SettingsMetrics.descriptionFont)
            field("ElevenLabs agent ID", agent: true)
            field("ElevenLabs API key", agent: false)
            HStack(spacing: VaultMetrics.controlSpacing) {
                AgentsButton(title: "Set up ElevenLabs", kind: .main, isEnabled: feed.canSetUpVoice(setup), tokens: tokens) {
                    feed.setUpVoice(setup)
                }
                AgentsButton(title: "Cancel", tokens: tokens) { feed.cancelVoiceSetup(setup) }
            }
        }
        .disabled(!feed.facts.poolEnabled || feed.facts.poolEdit != nil)
    }

    private func field(_ label: String, agent: Bool) -> some View {
        let binding = Binding(
            get: { feed.draft(agent ? VaultFeed.voiceAgent : VaultFeed.voiceKey) },
            set: { feed.typeVoice($0, agent: agent, setup: setup) })
        return VaultField(text: binding, placeholder: label, label: label, secure: true, width: nil, focusesAtOnce: false, tokens: tokens) {
            feed.setUpVoice(setup)
        } cancel: {
            feed.cancelVoiceSetup(setup)
        }
    }
}
