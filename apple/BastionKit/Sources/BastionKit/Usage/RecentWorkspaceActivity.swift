import Foundation

/// Recent observations by this running Mac. Even an uncut answer is not a complete history.
public struct RecentWorkspaceActivity: Sendable, Equatable {
    public struct Request: Sendable, Equatable {
        public let target: BNReadWorkspaceActivity
        private let branch: BranchHistory.Request

        public init?(workspace: BNWorkspace, project: BNProject) {
            guard let branch = BranchHistory.Request(workspace: workspace, project: project),
                  !workspace.hasError, workspace.unknownFields.data.isEmpty, workspace.pin.unknownFields.data.isEmpty,
                  project.unknownFields.data.isEmpty, project.icon.unknownFields.data.isEmpty,
                  project.settings.unknownFields.data.isEmpty, BastionID.isValid(project.organizationID),
                  BranchHistory.validTime(project.createdMs) else { return nil }
            self.branch = branch
            target = .with {
                $0.target = branch.target
                $0.projectCreatedMs = project.createdMs
                $0.organizationID = project.organizationID
                $0.originSha256 = WorkspaceRunRequest.originDigest(project.originURL)
            }
        }

        fileprivate func matches(_ echo: BNReadWorkspaceActivity) -> Bool {
            echo.unknownFields.data.isEmpty && echo.hasTarget && echo.target.unknownFields.data.isEmpty
                && echo == target && branch.matches(echo.target)
        }
    }

    public let request: Request
    public let hostID: String
    public let entries: [BNWorkspaceActivityEntry]
    public let cut: Bool

    init?(_ reply: BNCommandResult, request: Request, hostID: String) throws {
        guard ChatToolAccess.validID(hostID), reply.unknownFields.data.isEmpty,
              case .workspaceActivity(let report) = reply.result, report.unknownFields.data.isEmpty,
              report.hasTarget, request.matches(report.target), report.entries.count <= Limits.usageRowsMax,
              try reply.serializedData().count <= Limits.usageReportBytes else { return nil }
        // Observation order survives clock corrections and simultaneous events.
        var seen = Set<String>()
        for row in report.entries {
            guard row.unknownFields.data.isEmpty, BastionID.isValid(row.eventID),
                  seen.insert(row.eventID).inserted, BranchHistory.validTime(row.atMs),
                  Self.validFields(row) else { return nil }
        }
        self.request = request
        self.hostID = hostID
        entries = report.entries
        cut = report.cut
    }

    private static func validFields(_ row: BNWorkspaceActivityEntry) -> Bool {
        let noStage = row.previous == .unspecified && row.current == .unspecified
        switch row.kind {
        case .stageChanged:
            return row.requestNumber == 0 && row.head.isEmpty && row.previous != row.current
                && row.previous != .unspecified && BNWorkspaceStage.allCases.contains(row.previous)
                && row.current != .unspecified && BNWorkspaceStage.allCases.contains(row.current)
        case .pushed:
            return noStage && row.requestNumber == 0 && row.head.isEmpty
        case .openedRequest:
            return noStage && row.requestNumber > 0 && row.head.isEmpty
        case .checkPassed:
            return noStage && row.requestNumber == 0 && BranchHistory.objectID(row.head)
        case .unspecified, .UNRECOGNIZED:
            return false
        }
    }
}
