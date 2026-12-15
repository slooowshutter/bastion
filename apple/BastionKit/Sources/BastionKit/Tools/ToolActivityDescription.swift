extension AgentToolMap.Tool {
    /// Describe only the calls matched to this row. A tool name, server or title
    /// says nothing about what ran, and a request does not imply success.
    public var activityDescription: String? {
        guard access.available, let calls else { return nil }
        let source: String
        switch access.origin {
        case .builtIn: source = "Built-in"
        case .engine: source = "Bastion"
        case .agentMcp: source = "Agent MCP"
        case .outside: source = "MCP"
        default: return nil
        }
        let profile = "\(source) · \(access.status)"
        guard access.origin == .builtIn, let verb = calls.first?.line.verb,
              calls.allSatisfy({ $0.line.verb == verb }) else { return profile }
        let activity: String
        switch verb {
        case "Read": activity = "File read requests"
        case "Edited": activity = "File edit requests"
        case "Searched": activity = "Search requests"
        case "Ran": activity = "Terminal commands"
        case "Fetched": activity = "Web requests"
        case "Asked an agent": activity = "Sub-agent requests"
        case "Asked": activity = "Questions"
        case "Planned": activity = "Plans"
        default: return profile
        }
        return "\(profile) · \(activity)"
    }
}
