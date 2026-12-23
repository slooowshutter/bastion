import BastionKit
import SwiftUI

/// An organization may have the same ID on several Macs. Its projects
/// and availability are local to the Mac whose list we are browsing.
struct HomeOrganization: Identifiable {
    typealias ID = OrganizationRef

    let id: ID
    let name: String
    let machine: String
    let unavailable: Bool
    let accounts: [String]

    var title: String { "\(name) · \(machine)" }

    static func make(hosts: [WorkHost], machines: [NeedsYouMachine]) -> [Self] {
        let ids = Dictionary(grouping: hosts, by: \.chip.id)
        let names = Dictionary(grouping: hosts, by: \.chip.name)
        var choices: [Self] = []
        for host in hosts where !host.chip.id.isEmpty && ids[host.chip.id]?.count == 1 {
            let chip = host.chip
            let machine = label(chip.name, id: chip.id, duplicate: names[chip.name]?.count != 1)
            let away = HomeProjectSummary.unavailable(host: chip.id, machines: machines)
            let records = host.work.organizations
            let owners = Dictionary(grouping: records, by: \.organizationID)
            let titles = Dictionary(grouping: records, by: \.name)
            for record in records where !record.organizationID.isEmpty && owners[record.organizationID]?.count == 1 {
                let key = ID(hostID: chip.id, organizationID: record.organizationID)
                let name = label(record.name, id: key.organizationID, duplicate: titles[record.name]?.count != 1)
                choices.append(Self(id: key, name: name, machine: machine, unavailable: away,
                                    accounts: away ? [] : OrganizationAccounts.names(record, in: host.work)))
            }
        }
        return choices
    }

    static func label(_ name: String, id: String, duplicate: Bool) -> String {
        if name.isEmpty { return id }
        return duplicate ? "\(name) (\(id))" : name
    }
}

private typealias M = HomeOverviewMetrics

struct HomeOrganizationChoices: View {
    let organizations: [HomeOrganization]
    let projects: [HomeProjectSummary]
    let picked: HomeOrganization.ID?
    let wide: Bool
    let select: @MainActor (HomeOrganization.ID?) -> Void
    @Environment(\.notionTokens) private var tokens

    var body: some View {
        let counts = Dictionary(grouping: projects, by: \.organizationKey).mapValues(HomeOrganization.summary)
        if wide {
            VStack(alignment: .leading, spacing: M.sideGap) { buttons(counts) }
                .frame(width: M.wordsMin)
        } else {
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    HStack(spacing: M.sideGap) { buttons(counts) }
                }
                .onChange(of: picked, initial: true) { _, id in
                    if let id { reader.scrollTo(id, anchor: .center) }
                }
            }
        }
    }

    @ViewBuilder private func buttons(_ counts: [HomeOrganization.ID?: String]) -> some View {
        choice(nil, summary: projects.count == 1 ? "1 project" : "\(projects.count) projects")
        ForEach(organizations) { organization in
            choice(organization, summary: counts[organization.id, default: HomeOrganization.summary([])])
        }
    }

    private func choice(_ organization: HomeOrganization?, summary: String) -> some View {
        let active = picked == organization?.id
        let name = organization?.name ?? "All"
        let title = organization?.title ?? "All organizations"
        let offline = organization?.unavailable == true
        let words = offline ? "Last known · " + summary : summary
        return Button {
            select(organization?.id)
        } label: {
            HStack(spacing: M.lineGap) {
                Image(systemName: organization == nil ? "square.grid.2x2" : "building.2")
                    .foregroundStyle(Color(tokens.soft))
                VStack(alignment: .leading, spacing: M.sideGap) {
                    Text(verbatim: name).font(tokens.ui(M.nameFont, .medium))
                        .lineLimit(1).truncationMode(.middle)
                    if let organization {
                        Text(verbatim: organization.machine)
                            .font(tokens.ui(M.hostFont)).foregroundStyle(Color(tokens.soft))
                            .lineLimit(1).truncationMode(.middle)
                        Text(verbatim: words)
                            .font(tokens.ui(M.hostFont)).foregroundStyle(Color(tokens.soft))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if wide { Spacer(minLength: 0) }
                if offline { Image(systemName: "wifi.slash").foregroundStyle(Color(tokens.soft)) }
                if organization == nil { Text("\(projects.count)").monospacedDigit().foregroundStyle(Color(tokens.soft)) }
            }
            .font(tokens.ui(M.sideFont))
            .foregroundStyle(Color(tokens.text))
            .padding(.horizontal, M.cardInsetX)
            .padding(.vertical, M.lineGap)
            .background(active ? tokens.tintShade : Color.clear, in: RoundedRectangle(cornerRadius: M.cardRadius))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(title + " · " + words)
        .accessibilityLabel(title)
        .accessibilityValue(offline ? words + ", not connected" : words)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}
