import Foundation

// Skeleton S5a. The install command of each built-in agent, as the app
// copies it (CONTRACTS-5.md 18.6). The app copies a command; it never runs
// one. The commands are rows of `AgentKinds`.

public enum AgentInstall {
    /// The install command of a built-in agent, by its `agent_id`. An agent
    /// that the owner added has none: the app then shows the terminal
    /// button alone.
    public static let commands: [String: String] = Dictionary(
        uniqueKeysWithValues: AgentKinds.all.filter { !$0.builtInID.isEmpty && !$0.install.isEmpty }.map { ($0.builtInID, $0.install) })
}
