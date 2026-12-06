import Foundation

// Card A3000 (CONTRACTS-30.md 10.1 point 2). Where an action of Chief goes,
// as both apps write it: "→ project / workspace / chat", with the names of
// when it was asked (section 1, "Action"). Pure functions.

public enum ChiefWhere {
    /// What the line starts with.
    public static let arrow = "→"
    /// Between two parts.
    public static let separator = " / "

    /// "→ project / workspace / chat". A part that is empty, or only spaces
    /// and line ends, is left out with its separator: a start has no chat
    /// yet, and a new workspace no workspace either. No part at all: "".
    public static func line(project: String, workspace: String, chat: String) -> String {
        joined([project, workspace, chat])
    }

    /// The short form, for a narrow row: the project is left out when the
    /// workspace or the chat is named. "→ workspace / chat", "→ workspace",
    /// "→ chat"; with neither, "→ project". No part at all: "".
    public static func short(project: String, workspace: String, chat: String) -> String {
        let near = joined([workspace, chat])
        return near.isEmpty ? joined([project]) : near
    }

    /// The line of an action, from its three names.
    public static func line(_ action: BNChiefAction) -> String {
        line(project: action.projectName, workspace: action.workspaceName, chat: action.chatTitle)
    }

    /// The short form of the line of an action.
    public static func short(_ action: BNChiefAction) -> String {
        short(project: action.projectName, workspace: action.workspaceName, chat: action.chatTitle)
    }

    private static func joined(_ parts: [String]) -> String {
        let named = parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return named.isEmpty ? "" : arrow + " " + named.joined(separator: separator)
    }
}
