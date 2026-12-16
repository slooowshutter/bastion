import AppKit
import BastionKit
import SwiftUI
import os

/// A list read for a previous agent configuration or owner cannot authorize sharing.
struct AgentServerCopySource: Equatable {
    let epoch: UInt32
    let agentRevision: String
    let ownerRevision: String
    let owner: String
    let machine: String
    let agent: String

    @MainActor init?(_ keys: AgentLoadsState.Keys, in app: AppModel?) {
        let id = keys.hostID
        let selected = keys.inventory
        guard selected.workspaceID.isEmpty, !selected.account.isEmpty, let app,
              let host = app.hosts[id], host.work.supportsCheckedServerCopy,
              let epoch = host.state.epoch, app.pairing.protocolVersion(ofHost: id) == Limits.protocolVersion,
              BastionID.isValid(host.welcomeHostID), host.record.deviceID != "cli",
              app.hosts.values.count(where: { $0.welcomeHostID == host.welcomeHostID }) == 1,
              app.hosts.values.count(where: { $0.record.name == host.record.name }) == 1,
              host.work.organizations.count == 1, let owner = host.work.organizations.first,
              owner.organizationID.utf8.elementsEqual(selected.organizationID.utf8),
              host.work.agents.count(where: { $0.agentID == selected.agent }) == 1,
              let entry = host.work.agents.first(where: { $0.agentID.utf8.elementsEqual(selected.agent.utf8) }),
              entry.builtIn, !entry.hasModelProvider, entry.unknownFields.data.isEmpty, let kind = AgentKinds.of(entry),
              kind.builtInID == entry.agentID, kind.flavor == entry.flavor,
              let revision = AgentKinds.launchFingerprint(entry),
              [owner.name, host.record.name].allSatisfy({ OrganizationAccounts.display($0) == $0 && !ToolCallText.sensitive($0) })
        else { return nil }
        do {
            ownerRevision = KeyProofs.fingerprint(try owner.serializedData())
        } catch {
            Logger(subsystem: "bastion", category: "settings.agents")
                .error("Could not identify the reviewed owner: \(String(reflecting: type(of: error)))")
            return nil
        }
        self.epoch = epoch
        agentRevision = revision
        self.owner = owner.name
        agent = kind.name
        machine = host.record.name
    }
}

struct AgentServerCopyReview {
    let id: UUID
    let source: AgentServerCopySource
    let checked: CheckedServerCopy.Review

    var title: String { "Add \(checked.request.name) to the hub as \(checked.hubName)?" }
    var detail: String {
        let request = checked.request
        return "\(source.agent) · \(request.account) · \(source.owner) on \(source.machine) · \(request.urlHost)\n"
            + "The original stays in place. Sign in to the new copy on Mac before agents in \(source.owner) can use it."
    }
}

struct AgentServerCopyConfirmation: View {
    let review: AgentServerCopyReview
    let tokens: StyleTokens
    let loads: AgentLoadsState

    var body: some View {
        VStack(alignment: .leading, spacing: AgentsMetrics.buttonSpacing) {
            Text(verbatim: review.title)
                .foregroundStyle(Color(tokens.text))
                .text(tokens, SettingsMetrics.labelFont)
            Text(verbatim: review.detail)
                .foregroundStyle(AgentsMetrics.mute(tokens))
                .text(tokens, SettingsMetrics.descriptionFont)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: AgentsMetrics.buttonSpacing) {
                AgentsButton(title: "Cancel", small: true, tokens: tokens) { loads.cancelCopy(review) }
                    .accessibilityIdentifier("agentLoads.copy.cancel")
                AgentsButton(title: "Add to hub", kind: .main, small: true, tokens: tokens) { loads.confirmCopy(review) }
                    .accessibilityIdentifier("agentLoads.copy.confirm")
                    .accessibilityHint(review.detail)
            }
        }
        .accessibilityElement(children: .contain)
        .padding(.top, AgentLoadsMetrics.pasteTop)
        .padding(.leading, AgentsMetrics.dot + AgentsMetrics.dotSpacing)
    }
}
