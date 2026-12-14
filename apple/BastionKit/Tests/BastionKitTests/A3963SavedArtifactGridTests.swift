import SwiftUI
import Testing
@testable import BastionKit

@MainActor @Test func a3963_matchTheAvailableWidthAndKeepAccessibleTypeInOneColumn() {
    let two = CGFloat(Limits.artifactGridTwo)
    let three = CGFloat(Limits.artifactGridThree)
    #expect(SavedArtifactGrid.columns(two.nextDown, size: .large) == 1)
    #expect(SavedArtifactGrid.columns(two, size: .large) == 2)
    #expect(SavedArtifactGrid.columns(three.nextDown, size: .large) == 2)
    #expect(SavedArtifactGrid.columns(three, size: .large) == 3)
    #expect(SavedArtifactGrid.columns(three, size: .accessibility1) == 1)
}

@MainActor @Test func a3963_countIdentitiesAcrossDatesWithoutFetchingTheSavedPages() async throws {
    let wire = ReplayDialer(connections: [])
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    let host = BastionID.make()
    let workspace = BNWorkspace.with {
        $0.workspaceID = BastionID.make()
        $0.name = "Reports"
        $0.createdMs = 1
        $0.state = .archived
        $0.archivedMs = 6
    }
    var second = workspace
    second.workspaceID = BastionID.make()
    func item(_ source: BNWorkspace, _ name: String, _ at: UInt64) -> BNSavedArtifact {
        .with {
            $0.savedID = BastionID.make()
            $0.source.workspaceID = source.workspaceID
            $0.source.workspaceCreatedMs = source.createdMs
            $0.source.path = ".context/artifacts/" + name + ".html"
            $0.bytes = 1
            $0.revision = KeyProofs.fingerprint(Data([65]))
            $0.savedMs = at
        }
    }
    let entries = [item(workspace, "week", 5), item(workspace, "daily", 4), item(second, "week", 3)]
    func snapshot(_ count: Int) throws -> SavedArtifactList {
        let wire = BNSavedArtifacts.with { $0.revision = BastionID.make(); $0.entries = Array(entries.prefix(count)) }
        return try SavedArtifactList(wire, connection: client, generation: 1, host: host)
    }
    #expect(try SavedArtifactGrid.headline(snapshot(1)) == "1 saved artifact from 1 workspace")
    #expect(try SavedArtifactGrid.headline(snapshot(2)) == "2 saved artifacts from 1 workspace")
    let list = try snapshot(3)
    #expect(SavedArtifactGrid.headline(list) == "3 saved artifacts from 2 workspaces")
    let tile = SavedArtifactTile(item: try #require(list.entries.first), space: workspace)
        .frame(width: CGFloat(Limits.artifactGridTwo) / 2)
        .environment(\.dynamicTypeSize, .accessibility1)
    #expect(ImageRenderer(content: tile).cgImage != nil)
    #expect(await wire.dials == 0)
}
