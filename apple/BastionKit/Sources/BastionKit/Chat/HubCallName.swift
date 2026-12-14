/// An outside tool as the hub named it when the call ran. The suffix may
/// already be shortened by the host. It cannot identify an account or project.
public struct HubCallName: Equatable, Sendable {
    public let server: String
    public let tool: String

    init?(_ item: BNItem) {
        guard item.kind == .toolCall, item.toolKind == .mcp, item.status == .completed || item.status == .failed,
              !item.redacted, !item.synthetic, !item.textCut, !item.inputCut, !item.outputCut, item.inputJson != #"{"cut":true}"#,
              item.name.utf8.count <= Limits.eventNameMaxBytes,
              let match = item.name.wholeMatch(of: /(?:mcp__bastion__|bastion_)(([a-z][a-z0-9-]*)__([A-Za-z0-9_-]+))/),
              match.1.utf8.count <= Limits.hubNameMax, match.2.utf8.count <= Limits.mcpServerNameMax, match.2 != "bastion"
        else { return nil }
        server = String(match.2)
        tool = String(match.3)
        guard !ToolCallText.sensitive(server), !ToolCallText.sensitive(tool) else { return nil }
    }
}
