import BastionKit
import SwiftUI

extension PhoneHomeOrganizations {
    static func firstClaude(_ owner: BNOrganization, in work: WorkState) -> String? {
        guard let first = owner.accounts.first(where: { $0.agent == AgentKinds.claude.id }),
              !ToolCallText.sensitive(first.name),
              OrganizationAccounts.claudeOwner(of: first.name, in: work.organizations) == owner
        else { return nil }
        return first.name
    }
}

extension PhoneHomeValues {
    @MainActor func projectAccount(_ project: PhoneProject) -> PhoneProjectAccount? {
        guard currentRecordIDs.contains(project.recordID),
              let mac = machines.first(where: { $0.recordID.utf8.elementsEqual(project.recordID.utf8) }),
              mac.machine == project.machine, machines.count(where: { $0.recordID == project.recordID }) == 1,
              projects.filter({ $0.id == project.id }) == [project],
              let detail = organizations[project], detail.online,
              detail.verifiedName?.utf8.elementsEqual(project.name.utf8) == true,
              let owner = organizations.choices.first(where: { $0.id == detail.owner }), owner.online,
              owner.machine.utf8.elementsEqual(mac.machine.name.utf8), let account = owner.firstClaude
        else { return nil }
        return PhoneProjectAccount(organization: owner.name, machine: owner.machine, account: account)
    }
}

struct PhoneProjectAccount: View {
    let organization: String
    let machine: String
    let account: String

    var body: some View {
        Text(verbatim: "\(organization) tries \(account) first for new Claude chats.")
            .font(.footnote)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(Text(verbatim: "First choice for new Claude chats in \(organization) on \(machine) is \(account)"))
            .accessibilityIdentifier("projects.firstClaude")
    }
}
