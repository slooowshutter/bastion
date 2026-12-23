import Foundation

/// The host also verifies the project and its owner under the same store lock.
public struct ProjectPromptTarget: Sendable, Equatable {
    let request: BNReadProjectPrompt

    public init?(project: BNProject, organization: BNOrganization) {
        guard !project.chief, project.kind == .git || project.kind == .folder,
              project.unknownFields.data.isEmpty, organization.unknownFields.data.isEmpty,
              BastionID.isValid(project.projectID), BastionID.isValid(organization.organizationID),
              project.createdMs > 0, Int64(exactly: project.createdMs) != nil,
              organization.createdMs > 0, Int64(exactly: organization.createdMs) != nil,
              project.organizationID.utf8.elementsEqual(organization.organizationID.utf8) else { return nil }
        request = .with {
            $0.projectID = project.projectID
            $0.projectCreatedMs = project.createdMs
            $0.organizationID = organization.organizationID
            $0.organizationCreatedMs = organization.createdMs
            $0.originSha256 = WorkspaceRunRequest.originDigest(project.originURL)
        }
    }

    /// Empty clears. Keep line feeds, tabs and surrounding whitespace exactly as reviewed.
    public static func accepts(_ text: String) -> Bool {
        if text.isEmpty { return true }
        let scalars = text.unicodeScalars
        return text.utf8.count <= Limits.subagentPromptMaxBytes
            && scalars.contains { !$0.properties.isWhitespace }
            && !scalars.contains {
                $0.properties.isBidiControl || ($0.properties.generalCategory == .control && $0 != "\n" && $0 != "\t")
            }
    }

    func matches(_ prompt: BNProjectPrompt) -> Bool {
        guard prompt.unknownFields.data.isEmpty, prompt.hasTarget, prompt.target.unknownFields.data.isEmpty,
              prompt.target == request, Self.accepts(prompt.text) else { return false }
        // A cleared setting has a revision. Only a project with no preference can have none.
        return prompt.revision.isEmpty ? prompt.text.isEmpty : BastionID.isValid(prompt.revision)
    }
}
