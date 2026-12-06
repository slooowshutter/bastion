import Foundation

// Card A3000 (CONTRACTS-30.md section 3 and 10.1 point 2). The three levels
// of a workspace as both apps name them: the chip above a chat, and its menu
// with one line for each. Pure functions.

public enum WorkspaceLevels {
    /// The three levels, in the order of the menu: from the least that
    /// Chief does to the most.
    public static let all: [BNWorkspaceLevel] = [.youSteer, .chiefDrafts, .chiefSteers]

    /// The level that a value of the schema means: `UNSPECIFIED` is read as
    /// "You steer" (section 2.2), and so is a value that this build does not
    /// know, since it is the level where Chief does the least.
    public static func level(_ level: BNWorkspaceLevel) -> BNWorkspaceLevel {
        switch level {
        case .chiefDrafts, .chiefSteers: level
        case .youSteer, .unspecified, .UNRECOGNIZED: .youSteer
        }
    }

    /// "You steer", "Chief drafts" or "Chief steers".
    public static func name(_ level: BNWorkspaceLevel) -> String {
        switch Self.level(level) {
        case .chiefDrafts: "Chief drafts"
        case .chiefSteers: "Chief steers"
        default: "You steer"
        }
    }

    /// What the level means, in one line of the menu (the table of section 3).
    public static func meaning(_ level: BNWorkspaceLevel) -> String {
        switch Self.level(level) {
        case .chiefDrafts: "Chief writes drafts for the chats here. You send them."
        case .chiefSteers: "Chief sends messages and answers questions here. You have \(undoSeconds) seconds to undo each one."
        default: "Chief only reads here. What it would send waits as a draft in its own thread."
        }
    }

    /// The first row of the menu at "Chief steers": it sets "You steer"
    /// (10.3 rule 5).
    public static let takeBack = "Take back"

    /// True where Chief's mark shows on the row of a workspace: filled at
    /// "Chief steers", outlined at "Chief drafts" (10.2 rule 4).
    public static func showsMark(_ level: BNWorkspaceLevel) -> Bool {
        Self.level(level) != .youSteer
    }

    private static var undoSeconds: Int { Int(Limits.chiefUndoWait) }
}
