import SwiftUI

public struct ArchivedArtifactWorkspace: Identifiable, Sendable {
    public let workspace: BNWorkspace
    public let project: BNProject
    public var id: String { workspace.workspaceID }

    public init(workspace: BNWorkspace, project: BNProject) {
        self.workspace = workspace
        self.project = project
    }

    var eligible: Bool {
        ArchivedArtifactList.target(workspace) != nil && project.createdMs > 0 && !project.chief
            && BastionID.isValid(project.projectID) && workspace.projectID.utf8.elementsEqual(project.projectID.utf8)
    }

    public static func eligible(in work: WorkState) -> [Self] {
        let projects = Dictionary(grouping: work.projects, by: \.projectID)
        let workspaces = Dictionary(grouping: work.workspaces, by: \.workspaceID)
        return workspaces.values.compactMap { rows -> Self? in
            guard rows.count == 1, let space = rows.first, space.state == .archived,
                  space.workspaceID != work.chief.home?.workspaceID,
                  let candidates = projects[space.projectID], candidates.count == 1,
                  let project = candidates.first else { return nil }
            let item = Self(workspace: space, project: project)
            return item.eligible ? item : nil
        }.sorted {
            if $0.workspace.archivedMs != $1.workspace.archivedMs { return $0.workspace.archivedMs > $1.workspace.archivedMs }
            return $0.id < $1.id
        }
    }

    @MainActor func current(in access: SavedArtifactAccess) -> Bool {
        guard eligible, let resolved = access.resolve(id), SavedArtifactAccess.same(resolved, workspace) else { return false }
        let matches = access.archives().filter { $0.id == id }
        guard matches.count == 1, let latest = matches.first else { return false }
        return latest.eligible && latest.project.createdMs == project.createdMs
            && SavedArtifactAccess.same(latest.workspace, workspace)
    }
}

/// A verified list belongs to a single selection. A retry or a second
/// visit must not adopt a page returned for the first one.
@MainActor final class ArchivedArtifactBrowser {
    let source: ArchivedArtifactWorkspace
    private let access: SavedArtifactAccess
    private(set) var list: ArchivedArtifactList?

    init(source: ArchivedArtifactWorkspace, access: SavedArtifactAccess) {
        self.source = source
        self.access = access
    }

    var current: Bool { source.current(in: access) }

    private func check(_ list: ArchivedArtifactList? = nil) async throws -> Int {
        let generation = try await access.check(source.workspace)
        guard current, list == nil || generation == list?.generation else { throw ConnectionError.stopped }
        return generation
    }

    func load(expectedGeneration: Int? = nil) async throws -> WorkspaceArtifact.Listing {
        list = nil
        let generation = try await check()
        if let expectedGeneration, generation != expectedGeneration { throw ConnectionError.stopped }
        let names = try await access.connection.archivedArtifacts(
            source.workspace, generation: generation, expectedHostID: access.host)
        _ = try await check(names)
        list = names
        return .init(paths: names.paths, incomplete: names.incomplete)
    }

    func read(_ path: String) async throws -> WorkspaceArtifact {
        guard let list else { throw ArchivedArtifactList.changed }
        _ = try await check(list)
        let page = try await access.connection.archivedArtifact(path, workspace: source.workspace, in: list)
        _ = try await check(list)
        guard list.visit == self.list?.visit else { throw ArchivedArtifactList.changed }
        return page
    }
}

struct ArchivedArtifactRows: View {
    let rows: [ArchivedArtifactWorkspace]
    let choose: @MainActor (ArchivedArtifactWorkspace) -> Void

    var body: some View {
        if rows.isEmpty {
            ContentUnavailableView("No archived workspaces", systemImage: "archivebox")
                .accessibilityIdentifier("artifacts.archived.empty")
        } else {
            ScrollView {
                LazyVStack(alignment: .leading) {
                    Text(rows.count == 1 ? "1 archived workspace" : "\(rows.count) archived workspaces")
                        .font(.subheadline).foregroundStyle(.secondary)
                    ForEach(rows) { item in
                        Button { choose(item) } label: {
                            HStack {
                                Image(systemName: "archivebox").foregroundStyle(.tint)
                                VStack(alignment: .leading) {
                                    Text(verbatim: item.workspace.name).font(.headline)
                                    Text(verbatim: item.project.name).font(.callout)
                                    Text("Archived \(artifactDate(item.workspace.archivedMs))")
                                        .font(.footnote).foregroundStyle(.secondary)
                                }.multilineTextAlignment(.leading)
                                Spacer()
                                Image(systemName: "chevron.forward").font(.caption).foregroundStyle(.secondary)
                            }
                            .padding(.vertical).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("List pages without restoring this workspace")
                        .accessibilityIdentifier("artifacts.archive." + item.id)
                        Divider()
                    }
                }
            }
        }
    }
}
