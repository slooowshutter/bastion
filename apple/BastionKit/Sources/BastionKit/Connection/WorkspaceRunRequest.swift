import CryptoKit
import Foundation

/// The exact line and destination reviewed locally. The host verifies them again before input.
public struct WorkspaceRunRequest: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public let target: BNRunWorkspaceCommand

    public init?(workspace: BNWorkspace, project: BNProject, organization: BNOrganization, command: String) {
        guard let branch = BranchHistory.Request(workspace: workspace, project: project),
              workspace.unknownFields.data.isEmpty, project.unknownFields.data.isEmpty,
              project.settings.unknownFields.data.isEmpty, organization.unknownFields.data.isEmpty,
              BranchHistory.validTime(project.createdMs), BranchHistory.validTime(organization.createdMs),
              BastionID.isValid(organization.organizationID),
              project.organizationID.utf8.elementsEqual(organization.organizationID.utf8),
              organization.gitLoginID.isEmpty || BastionID.isValid(organization.gitLoginID),
              workspace.portBase > 0, UInt16(exactly: workspace.portBase) != nil,
              Self.validCommand(command) else { return nil }
        target = .with {
            $0.target = branch.target
            $0.projectCreatedMs = project.createdMs
            $0.organizationID = organization.organizationID
            $0.organizationCreatedMs = organization.createdMs
            $0.gitLoginID = organization.gitLoginID
            $0.originSha256 = Self.originDigest(project.originURL)
            $0.port = workspace.portBase
            $0.command = command
        }
    }

    public static func validCommand(_ command: String) -> Bool {
        let scalars = command.unicodeScalars
        guard command.utf8.count <= Limits.deviceCommandMaxBytes,
              scalars.first?.properties.isWhitespace == false, scalars.last?.properties.isWhitespace == false,
              !scalars.contains(where: {
                  $0.properties.isBidiControl || [.control, .lineSeparator, .paragraphSeparator].contains($0.properties.generalCategory)
              }) else { return false }
        return !ToolCallText.sensitive(command)
    }

    public static func originDigest(_ origin: String) -> Data {
        Data(SHA256.hash(data: Data(origin.utf8)))
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        // Protobuf's Swift strings can compare equal despite different shell or Git bytes.
        lhs.target == rhs.target && lhs.target.command.utf8.elementsEqual(rhs.target.command.utf8)
            && lhs.target.target.branch.utf8.elementsEqual(rhs.target.target.branch.utf8)
            && lhs.target.target.baseBranch.utf8.elementsEqual(rhs.target.target.baseBranch.utf8)
    }

    public var description: String { "WorkspaceRunRequest(<redacted>)" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: ["target": "<redacted>"], displayStyle: .struct) }
}

extension BNRunWorkspaceCommand {
    public var debugDescription: String { "RunWorkspaceCommand(<redacted>)" }
}
