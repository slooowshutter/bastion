import BastionKit
import Foundation

/// A visit pins the project and its owner, while tool status can still change on this connection.
struct PhoneProjectTools: Identifiable, Equatable {
    let project: PhoneProject
    var id: String { project.id }
    let visit: UUID
    private let link: PhoneMachineLink.ID
    private let owner: PhoneHomeOrganizations.ID
    private let created: UInt64

    @MainActor init?(_ project: PhoneProject, in home: PhoneHomeValues, model: PhoneModel, visit: UUID) {
        let record = project.recordID
        guard home.currentRecordIDs.contains(record), home.projects.filter({ $0.id == project.id }) == [project],
              home.machines.count(where: { $0.id == record }) == 1,
              let machine = home.machines.first(where: { $0.id.utf8.elementsEqual(record.utf8) }),
              machine.machine == project.machine, let connection = model.connection(ofRecord: record),
              let mac = PhoneMachineLink(record, hosts: model.hosts, connection: connection,
                                         generation: model.modelListsConnection[record, default: 0]),
              mac.matches(machine), let detail = home.organizations[project], detail.online,
              detail.verifiedName?.utf8.elementsEqual(project.name.utf8) == true, detail.created > 0,
              let owner = detail.owner, owner.created > 0, owner.record.utf8.elementsEqual(record.utf8),
              owner.pairing?.utf8.elementsEqual(mac.id.source.hostID.utf8) == true,
              BastionID.isValid(owner.organization) else { return nil }
        let work = mac.host.work
        guard work.projects.count(where: { $0.projectID == project.projectID }) == 1,
              let live = work.projects.first(where: { $0.projectID.utf8.elementsEqual(project.projectID.utf8) }),
              !live.chief, live.kind == .git || live.kind == .folder, live.createdMs == detail.created,
              live.name.utf8.elementsEqual(project.name.utf8),
              live.organizationID.utf8.elementsEqual(owner.organization.utf8),
              work.organizations.count(where: { $0.organizationID == owner.organization }) == 1,
              let org = work.organizations.first(where: { $0.organizationID.utf8.elementsEqual(owner.organization.utf8) }),
              org.createdMs == owner.created else { return nil }
        self.project = project
        self.visit = visit
        self.link = mac.id
        self.owner = owner
        self.created = live.createdMs
    }

    @MainActor func sheet(in home: PhoneHomeValues, model: PhoneModel, current: @escaping @MainActor () -> Bool) -> PhoneToolsSheet {
        PhoneToolsSheet(machines: home.machines.filter { $0.id == project.recordID }, source: { record in
            guard record.utf8.elementsEqual(project.recordID.utf8), current(),
                  Self(project, in: home, model: model, visit: visit) == self else { return nil }
            return PhoneToolsSnapshot.live(recordID: record, model: model)
        }, selectedID: project.recordID, pinnedProject: project)
    }
}
