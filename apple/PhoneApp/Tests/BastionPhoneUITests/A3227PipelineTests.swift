import BastionKit
import SwiftUI
import Testing

@testable import BastionPhoneUI

@MainActor private func pipelineHome() -> PhoneHomeValues {
    let machines = ["a", "b"].map {
        PhoneMachineRow(recordID: $0, machine: $0 == "a" ? .home : .work, address: "", link: .connected)
    }
    let rows = machines.flatMap { machine in
        let stages: [BNWorkspaceStage?] = [.building, .readyForPr, .inReview, .readyToMerge, .merged, .closed, .idea, nil, .unspecified]
        return stages.enumerated().map { index, stage in
            var workspace = PhoneSample.chatWorkspace
            workspace.id = String(index)
            return PhoneDrawerRow(recordID: machine.recordID, workspace: workspace, projectID: "project", stage: stage, chats: [])
        }
    }
    return PhoneHomeValues.of(rows: rows, needsYou: 0, machines: machines)
}

@MainActor @Test func a3227_onlyCurrentKnownStagesCountAndRecordIDsDoNotCollide() {
    var values = pipelineHome()
    values.rows += values.rows
    var report = PhoneHomePipeline(values)
    #expect(report.total == 10 && !report.partial)
    #expect(report.counts == [.building: 2, .readyForPr: 2, .inReview: 2, .readyToMerge: 2, .merged: 2])
    values.syncedRecordIDs = ["a"]
    report = PhoneHomePipeline(values)
    #expect(report.total == 5 && report.counts[.readyToMerge] == 1 && report.partial)
    values.syncedRecordIDs = []
    #expect(PhoneHomePipeline(values).total == 0)
}

@MainActor @Test func a3227_aStageChangeMovesOneCountAndRetiresTheOldAction() throws {
    var values = pipelineHome()
    values.syncedRecordIDs = ["a"]
    let index = try #require(values.rows.firstIndex { $0.recordID == "a" && $0.stage == .readyToMerge })
    #expect(values.canShip(values.rows[index]))
    values.rows[index].stage = .merged
    #expect(!values.canShip(values.rows[index]))
    let report = PhoneHomePipeline(values)
    #expect(report.total == 5 && report.counts[.merged] == 2 && report.counts[.readyToMerge] == nil)
}

#if os(macOS)
import AppKit

@MainActor @Test func a3227_stageCountsStaySeparateFromTheRealShipActionsAtBothTextSizes() throws {
    let values = pipelineHome()
    for size in [DynamicTypeSize.large, .accessibility3] {
        var opened: [String] = []
        let view = PhoneHomeScreen(values: values, actions: PhoneHomeActions(ship: { opened.append($0.id) }))
        let (window, page) = PhoneSnapshot.laidOutView(of: view, dynamicTypeSize: size)
        defer { withExtendedLifetime(window) {} }
        let nodes = a3012Nodes(page)
        #expect(nodes.contains { $0.id == "home.pipeline" })
        let action = try #require(nodes.first { $0.id == "home.ship.a/3" })
        #expect(action.press() && opened == ["a/3"])
    }
}
#endif
