import Foundation

/// A change to the default never overrides a chat's own choice.
public struct ResetDefault: UsageLimitPolicy, Identifiable {
    public let owner: BNOrganization
    public var id: String { owner.organizationID }
    public var automatic: Bool { owner.continueAtReset != "off" }
    public var action: String { automatic ? "Turn off automatic restarts" : "Turn on automatic restarts" }

    public init?(_ owner: BNOrganization, in organizations: [BNOrganization]) {
        guard owner.createdMs > 0, ["", "on", "off"].contains(owner.continueAtReset),
              OrganizationAccounts.verified(owner, in: organizations),
              let stored = organizations.first(where: { $0.organizationID == owner.organizationID }),
              stored.name.utf8.elementsEqual(owner.name.utf8) else { return nil }
        self.owner = owner
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.owner == rhs.owner && lhs.owner.name.utf8.elementsEqual(rhs.owner.name.utf8)
    }

    public func confirmation(on machine: String) -> String {
        let detail = automatic
            ? "Chats using this default won’t restart automatically after a limit. A scheduled restart may still appear until the Mac checks it at reset."
            : "Chats using this default can restart after a limit resets. This won’t schedule a restart for a chat already waiting without one."
        return "\(owner.name) on \(machine)\n\n\(detail) Each chat’s own setting still takes priority."
    }

    public var request: BNSetResetDefault {
        var next = BNSetResetDefault()
        next.organizationID = id
        next.organizationName = owner.name
        next.createdMs = owner.createdMs
        next.expectedContinueAtReset = owner.continueAtReset
        next.continueAtReset = automatic ? "off" : "on"
        return next
    }

    func matches(_ updated: BNOrganization) -> Bool {
        updated.organizationID == id && updated.createdMs == owner.createdMs
            && updated.name.utf8.elementsEqual(owner.name.utf8) && updated.continueAtReset == request.continueAtReset
    }

    public func confirmsChange(from previous: Self) -> Bool {
        previous.matches(owner)
    }

    public func apply(on connection: Connection, generation: Int) async throws {
        _ = try await connection.setResetDefault(self, generation: generation)
    }
}
