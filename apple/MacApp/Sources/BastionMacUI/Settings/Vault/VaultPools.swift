import BastionKit
import SwiftUI

/// A form belongs to the exact list the owner saw, including Azure's resource and the order of its keys.
/// The secure field lives in VaultFeed.drafts and is never part of these facts.
struct VaultPoolEdit: Equatable, Identifiable {
    enum Mode { case add, rename, replace, remove, removeInactive }

    let id = UUID()
    let hostID: String
    let pool: BNVaultPool
    let keyID: String
    let mode: Mode

    var name: String { pool.keys.first { $0.keyID == keyID }?.name ?? "" }
    var needsName: Bool { mode == .add || mode == .rename }
    var needsValue: Bool { mode == .add || mode == .replace }
}

extension BNVaultPool {
    /// Two resources can share a host and differ only by port. Show exactly the
    /// authority of a stored resource, never an address containing credentials.
    var azureResource: String? {
        guard providerID == "azure", endpoint.hasPrefix("https://") else { return nil }
        let resource = endpoint.dropFirst("https://".count)
        let parts = resource.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard let host = parts.first, host.contains("."),
            host.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") })
        else { return nil }
        if let port = parts.dropFirst().first, UInt16(port) == nil { return nil }
        return String(resource)
    }

    func removalLabel(for keyName: String) -> String {
        let provider = azureResource.map { "\(name) at \($0)" } ?? name
        return "Remove \(keyName) from \(provider)"
    }

    var isInactiveBackupList: Bool {
        guard !keys.isEmpty, keys.allSatisfy({ !$0.keyID.isEmpty && $0.keyID != "primary" && !$0.masked.isEmpty }) else { return false }
        switch providerID {
        case "azure": return azureResource != nil
        case "elevenlabs", "openrouter": return endpoint.isEmpty
        default: return false
        }
    }

    /// The current resource and previous resources can belong to the same provider.
    var statusID: String {
        isInactiveBackupList ? "inactive.\(providerID).\(endpoint)" : providerID
    }

    var scope: String {
        switch providerID {
        case "azure":
            if let azureResource { return "Only for the Azure resource at \(azureResource)." }
            return "Only for this Azure resource."
        case "elevenlabs" where !isInactiveBackupList:
            return "Each ElevenLabs alternative needs Text to Speech access. Grant Voices Read to list voices and ElevenAgents Write for Talk through ElevenAgents. For previews and speech, Bastion may try the key that listed the voice first."
        case "elevenlabs", "openrouter":
            return "Only for \(name)."
        case _ where name.lowercased() == "azure speech":
            return "For legacy Azure Speech only. Enter region:key for the same region as the original."
        default:
            return "Custom key. Bastion stores this order but does not use these keys automatically."
        }
    }
}

enum KeyPriorityMove {
    case up, down, first, last

    func order(_ ids: [String], moving id: String) -> [String]? {
        guard let from = ids.firstIndex(of: id) else { return nil }
        let to = switch self {
        case .up: from - 1
        case .down: from + 1
        case .first: 0
        case .last: ids.count - 1
        }
        guard from != to, ids.indices.contains(to) else { return nil }
        var ordered = ids
        let key = ordered.remove(at: from)
        ordered.insert(key, at: to)
        return ordered
    }
}

struct KeyPriorityFirstButton: View {
    let name: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.up.to.line")
                .frame(width: AgentsMetrics.smallButtonHeight, height: AgentsMetrics.smallButtonHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Move to first")
        .accessibilityLabel(Text(verbatim: "Move \(name) to first"))
    }
}

struct KeyPriorityLastButton: View {
    let name: String
    let index: Int
    let count: Int
    let action: () -> Void

    var body: some View {
        if index < count - 1 {
            Button("Move to last", action: action)
                .accessibilityLabel(Text(verbatim: "Move \(name) to last"))
        }
    }
}

struct VaultPools: View {
    @ObservedObject var feed: VaultFeed
    @ObservedObject private var providers: VoiceProvidersFeed
    let hostID: String
    let tokens: StyleTokens

    init(feed: VaultFeed, hostID: String, tokens: StyleTokens) {
        self.feed = feed
        self.providers = feed.providers
        self.hostID = hostID
        self.tokens = tokens
    }

    var body: some View {
        VStack(alignment: .leading, spacing: VaultMetrics.underSpacing) {
            SettingsHeading(title: "API key priority", tokens: tokens) { EmptyView() }
            note("Use the arrows to set priority. Supported services can try the next key if the provider refuses a request before work starts. Replace or remove the original in its provider or Vault row above.")
            if feed.facts.host?.isReady != true {
                note("Connect to this machine to change its keys.")
            } else if feed.facts.poolEditExpired {
                note("Your unsaved edit closed. Review the current key list and open the edit again.")
            }
            ForEach(feed.facts.pools, id: \.providerID) { pool in
                group(pool)
            }
            if !feed.facts.inactivePools.isEmpty {
                SettingsHeading(title: "Inactive keys", tokens: tokens) { EmptyView() }
                note("These alternatives are still saved. Bastion won’t use them while the original provider or resource is off.")
                ForEach(feed.facts.inactivePools, id: \.statusID) { pool in
                    group(pool)
                }
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(AgentsMetrics.mute(tokens))
            .fixedSize(horizontal: false, vertical: true)
            .text(tokens, SettingsMetrics.descriptionFont)
    }

    private func group(_ pool: BNVaultPool) -> some View {
        let facts = feed.facts
        return VStack(alignment: .leading, spacing: VaultMetrics.underSpacing) {
            HStack(spacing: VaultMetrics.rowSpacing) {
                Text(pool.name).foregroundStyle(Color(tokens.text)).text(tokens, SettingsMetrics.labelFont)
                Spacer(minLength: 0)
                if facts.poolBusy == pool.statusID {
                    if facts.checking {
                        VaultBusy(text: facts.checks.values.contains(.checking) ? "Checking…" : "Waiting for the host…", tokens: tokens)
                    } else {
                        VaultBusy(text: "Saving…", tokens: tokens)
                    }
                } else if !pool.isInactiveBackupList {
                    AgentsButton(title: "Add alternative", small: true, isEnabled: facts.poolEnabled && facts.poolEdit == nil, tokens: tokens,
                                 action: feed.poolEditAction(.add, in: pool, hostID: hostID, shown: facts))
                }
            }
            note(pool.scope)
            ForEach(Array(pool.keys.enumerated()), id: \.element.keyID) { index, key in
                row(key, index: index, in: pool)
                let check = VaultKeyCheck(providerID: pool.providerID, keyID: key.keyID)
                if !pool.isInactiveBackupList, let status = facts.checks[check] {
                    switch status {
                    case .checking: note("Checking \(key.name) for \(check.scope)…")
                    case .accepted:
                        Label(check.accepted, systemImage: "checkmark.circle.fill")
                            .font(tokens.ui(SettingsMetrics.descriptionFont))
                            .foregroundStyle(Color(tokens.text), Color(tokens.accent))
                            .fixedSize(horizontal: false, vertical: true)
                    case .failed(let reason): AgentsErrorLine(text: check.message(reason), tokens: tokens)
                    }
                }
            }
            if let edit = facts.poolEdit, edit.pool == pool, facts.poolBusy == nil {
                form(edit).id(edit.id)
            }
            if let error = facts.poolErrors[pool.statusID] {
                AgentsErrorLine(text: PairSheetModel.shown(error), tokens: tokens)
            }
        }
        .padding(.vertical, SettingsMetrics.rowPadding)
    }

    private func row(_ key: BNVaultKey, index: Int, in pool: BNVaultPool) -> some View {
        let facts = feed.facts
        let visit = facts.visit
        let masked = Text(VaultKeyCheck.masked(key.masked) ? key.masked : "••••")
            .font(tokens.mono(VaultMetrics.maskedFont)).foregroundStyle(Color(tokens.soft))
        let name = Text(key.name).foregroundStyle(Color(tokens.text)).help(key.name)
        return HStack(spacing: VaultMetrics.controlSpacing) {
            Text("\(index + 1)").monospacedDigit().foregroundStyle(Color(tokens.soft))
                .frame(width: VaultMetrics.stepNumber)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: VaultMetrics.controlSpacing) {
                    name
                    if key.keyID == "primary" { note("Original") }
                    Spacer(minLength: 0)
                    masked.frame(width: VaultMetrics.maskedWidth, alignment: .leading)
                }
                VStack(alignment: .leading, spacing: 0) {
                    name.lineLimit(1)
                    if key.keyID == "primary" { note("Original") }
                    masked
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if pool.isInactiveBackupList {
                Button("Remove…", role: .destructive,
                       action: feed.poolEditAction(.removeInactive, keyID: key.keyID, in: pool, hostID: hostID, shown: facts))
                    .accessibilityLabel(pool.removalLabel(for: key.name))
            } else {
                if facts.checkable.contains(pool.providerID) {
                    let check = VaultKeyCheck(providerID: pool.providerID, keyID: key.keyID)
                    AgentsButton(title: "Check", small: true, isEnabled: feed.canCheckKey(on: hostID), tokens: tokens) {
                        feed.during(visit) {
                            feed.checkKey(key.keyID, in: pool, hostID: hostID, listing: facts.listing)
                        }
                    }
                    .accessibilityLabel("Check \(key.name) for \(check.scope)")
                    .help("Check this saved key for \(check.scope).")
                }
                if index > 0, let listing = facts.checkedOrderListing {
                    KeyPriorityFirstButton(name: key.name) {
                        feed.during(visit) {
                            feed.movePoolKey(key.keyID, move: .first, in: pool, hostID: hostID, listing: listing)
                        }
                    }
                }
                moveButton(key, in: pool, up: true, enabled: index > 0)
                moveButton(key, in: pool, up: false, enabled: index < pool.keys.count - 1)
                Menu {
                    if let listing = facts.checkedOrderListing {
                        KeyPriorityLastButton(name: key.name, index: index, count: pool.keys.count) {
                            feed.during(visit) {
                                feed.movePoolKey(key.keyID, move: .last, in: pool, hostID: hostID, listing: listing)
                            }
                        }
                    }
                    Button("Rename…", action: feed.poolEditAction(.rename, keyID: key.keyID, in: pool, hostID: hostID, shown: facts))
                    if key.keyID != "primary" {
                        Button("Replace…", action: feed.poolEditAction(.replace, keyID: key.keyID, in: pool, hostID: hostID, shown: facts))
                        Button("Remove…", role: .destructive,
                               action: feed.poolEditAction(.remove, keyID: key.keyID, in: pool, hostID: hostID, shown: facts))
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .accessibilityLabel("Manage \(key.name)")
            }
        }
        .font(tokens.ui(SettingsMetrics.descriptionFont))
        .frame(minHeight: VaultMetrics.fieldHeight)
        .disabled(!feed.facts.poolEnabled || feed.facts.poolEdit != nil)
    }

    private func moveButton(_ key: BNVaultKey, in pool: BNVaultPool, up: Bool, enabled: Bool) -> some View {
        let visit = feed.facts.visit
        let listing = feed.facts.listing
        let label = "Move \(key.name) \(up ? "up" : "down")"
        return Button {
            feed.during(visit) {
                feed.movePoolKey(key.keyID, move: up ? .up : .down, in: pool, hostID: hostID, listing: listing)
            }
        } label: {
            Image(systemName: up ? "arrow.up" : "arrow.down")
                .frame(width: AgentsMetrics.smallButtonHeight, height: AgentsMetrics.smallButtonHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .disabled(!enabled)
    }

    @ViewBuilder
    private func form(_ edit: VaultPoolEdit) -> some View {
        if edit.mode == .remove || edit.mode == .removeInactive {
            VaultQuestion(text: edit.pool.removalLabel(for: edit.name) + "?", tokens: tokens) {
                feed.cancelPoolEdit(edit)
            } remove: {
                feed.savePoolEdit(edit)
            }
        } else {
            VStack(alignment: .leading, spacing: VaultMetrics.underSpacing) {
                if edit.needsName { field(edit, secure: false) }
                if edit.needsValue { field(edit, secure: true) }
                HStack(spacing: VaultMetrics.controlSpacing) {
                    AgentsButton(title: "Save", kind: .main, isEnabled: feed.canSavePoolEdit(edit), tokens: tokens) {
                        feed.savePoolEdit(edit)
                    }
                    AgentsButton(title: "Cancel", tokens: tokens) { feed.cancelPoolEdit(edit) }
                }
            }
            .padding(.top, VaultMetrics.underSpacing)
        }
    }

    private func field(_ edit: VaultPoolEdit, secure: Bool) -> some View {
        let field = secure ? VaultFeed.poolValue : VaultFeed.poolName
        let target = edit.mode == .add ? edit.pool.name : edit.name
        return VaultField(
            text: Binding(get: { feed.facts.poolEdit == edit ? feed.draft(field) : "" },
                          set: { feed.typePool($0, secure: secure, edit: edit) }),
            placeholder: secure ? "Paste the key for \(target)" : "Key name", label: secure ? "Key for \(target)" : "Name for \(target)",
            secure: secure, width: nil, focusesAtOnce: !secure || !edit.needsName, tokens: tokens
        ) {
            feed.savePoolEdit(edit)
        } cancel: {
            feed.cancelPoolEdit(edit)
        }
    }
}
