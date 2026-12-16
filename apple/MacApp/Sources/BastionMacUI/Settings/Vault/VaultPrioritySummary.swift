import BastionKit
import SwiftUI

/// The provider row and the priority list arrive independently. Show their order
/// only when they agree on this Mac, resource and masked original.
struct VaultPrioritySummary: View {
    enum Row {
        case elevenLabs(VaultRow)
        case voice(String, BNVoiceProvider)
    }

    @ObservedObject private var feed: VaultFeed
    @ObservedObject private var providers: VoiceProvidersFeed
    private let row: Row
    private let tokens: StyleTokens

    init(feed: VaultFeed, row: Row, tokens: StyleTokens) {
        self.feed = feed
        providers = feed.providers
        self.row = row
        self.tokens = tokens
    }

    var body: some View {
        if let detail {
            Text(verbatim: detail)
                .foregroundStyle(AgentsMetrics.mute(tokens))
                .text(tokens, SettingsMetrics.descriptionFont)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(Text(verbatim: detail))
        }
    }

    var detail: String? {
        let facts = feed.facts
        guard let host = facts.host, host.isReady, !host.needsReview,
              feed.source.hosts().filter({ $0.id == host.id }) == [host],
              feed.source.live?.accepts(host.id) != false, feed.source.canCheck(host.id),
              facts.checkedOrderListing == facts.listing, feed.canCheckKey(on: host.id) else { return nil }

        let pool: BNVaultPool
        switch row {
        case .elevenLabs(let key):
            guard key.id == VaultX.elevenLabsID, key.builtin, key.hostID == host.id,
                  facts.row(key.id) == key, key.error == nil, feed.canRemove(key.id, hostID: host.id),
                  let active = facts.pools.first(where: { $0.providerID == key.id }) else { return nil }
            pool = active
        case .voice(let id, let provider):
            let state = providers.state(id)
            guard host.id == id, provider.unknownFields.data.isEmpty, !state.reading, !state.readAgain,
                  state.error == nil, state.refused[provider.providerID] == nil,
                  state.providers.filter({ $0.providerID == provider.providerID }) == [provider],
                  let saved = feed.providerSave(provider, hostID: id), saved.checked, saved.listing == facts.listing,
                  let active = saved.active else { return nil }
            pool = active
        }
        let id = pool.providerID
        guard pool.checkedEdits, pool.unknownFields.data.isEmpty, facts.checkable.contains(id),
              facts.poolErrors[id] == nil, let original = pool.keys.firstIndex(where: { $0.keyID == "primary" }),
              pool.keys.count - 1 <= Limits.vaultKeysMax,
              pool.keys.allSatisfy({ key in
                  key.unknownFields.data.isEmpty && key.setMs > 0 &&
                      (key.builtin ? key.keyID == "primary" : BastionID.isValid(key.keyID))
              }), !facts.checks.contains(where: { $0.key.providerID == id && $0.value == .failed(.changed) })
        else { return nil }

        let count = pool.keys.count
        let keys = count == 1 ? "1 key configured" : "\(count) keys configured"
        let backups = count == 1 ? "No backups" : count == 2 ? "1 backup" : "\(count - 1) backups"
        var text = "\(keys) · Original priority \(original + 1) · \(backups)"
        // A check concerns one key only. Refer to its rank instead of copying a private label.
        for (index, key) in pool.keys.enumerated() {
            let check = VaultKeyCheck(providerID: id, keyID: key.keyID)
            guard let status = facts.checks[check] else { continue }
            let result: String
            switch status {
            case .checking, .failed(.changed): return nil
            case .accepted: result = check.accepted
            case .failed(let problem): result = check.message(problem)
            }
            text += "\nPriority \(index + 1) check · \(result)"
            break
        }
        return text
    }
}
