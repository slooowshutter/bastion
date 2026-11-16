import Foundation

// Skeleton S5a. The install command of each built-in agent, as the app
// copies it (CONTRACTS-5.md 18.6). The app copies a command; it never runs
// one. Data of the app, not a limit: the contract names `Limits.swift`,
// which this skeleton may not change, so the texts are here (see the report
// of S5a).

public enum AgentInstall {
    /// The install command of a built-in agent, by its `agent_id`. An agent
    /// that the owner added has none: the app then shows the terminal
    /// button alone.
    public static let commands: [String: String] = [
        "codex": "npm install -g @openai/codex",
        "opencode": "curl -fsSL https://opencode.ai/install | bash",
        "claude": "curl -fsSL https://claude.ai/install.sh | bash",
    ]
}
