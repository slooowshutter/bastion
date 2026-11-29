# Fixtures of part 4

`init-agent-mcp.json`: the `system` `init` frame of the D1 fixture
`claude-stream/text.frames.jsonl` (`claude` 2.1.322, 29 built-in tools), with
two names added at the end of `tools`: `mcp__github__create_issue` (an agent
MCP tool of the server `github`, CONTRACTS-4.md 10.3) and
`mcp__bastion__workspace_info` (a hub tool, which the built-in list leaves
out), and the two servers in `mcp_servers`. For the tests of E403 and E413.
Made by P4.0 from the D1 frame; no secret.
