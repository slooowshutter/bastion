# P4C The contract of part 4 (tools, MCP, sub-agents, device tool)
Status: building
Part: 4   Writer: contract writer (Opus 5.5), for the lead

You write the contract of part 4, as the leads wrote `CONTRACTS-3.md`, `CONTRACTS-5.md` and `CONTRACTS-6.md`. You do not write code of the engine or the app in this card. The lead checks every line, then a checker reads it. Ignore rule 10 of AGENTS.md (there is no gate for this card) and rule 2's "You may change" means the list below.

## Read first (in this order)

1. `IMPLEMENTATION.md` sections 1 to 7 and 13 (how cards, tests and the gate work; what part 4 is).
2. `PLAN.md` section 4, "Part 4: tools, MCP and sub-agents", the table "What you can swap", and "A tool that runs a command on the Mac in front of you".
3. `ARCHITECTURE.md` section 19 (tool profile, the tool hub, tools panel, sub-agents, "A sub-agent on another agent"), section 11 (security), and every other place that names the device tool or the hub.
4. `CONTRACTS.md` (the base: frames, commands, errors, limits, paths), `CONTRACTS-3.md` (sessions, approvals section 8, the store, the start of a Claude process 6.2, the tool hub section 16, decisions), `CONTRACTS-5.md` (the agent registry, the hub entry of Codex and OpenCode, decision 11 and the table near "Off (5.8)": the owner's MCP servers are off in Codex and OpenCode chats because a hub tool ran there with no question), `CONTRACTS-6.md` (as an example of the form: decisions, limits, cards).
5. `proto/` (the schema), `engine/` (the crates `agent`, `core`, `store`, `cli`, the hub in the engine), `apple/PitwallKit` and `apple/MacApp` only as far as you need the real names.
6. `docs/TODO.md` lines that name part 4, the device tool, or "protected store" (background only: build nothing else from that file).
7. `design/` for the look of design 15 (the tools panel is a new view in that style).

## What part 4 is (from PLAN.md, the owner's words)

- A tools panel in each chat lists every tool of the current agent: its built-in tools and the hub tools. The list changes with the agent. A switch turns a tool on or off.
- The owner adds an MCP server one time, in the app. The engine connects to it and offers its tools to every agent through the hub. Each agent needs only its one hub entry. A test for each agent proves that it sees and calls the tools.
- Sub-agents: the owner chooses which sub-agents exist and which model each one uses (an editor in the app).
- "Run another agent": a hub tool that starts another agent (example: OpenCode with a DeepSeek model) in the same workspace and returns its result to the calling agent.
- The device tool: an agent on the home Mac (the host) runs a command on the Mac in front of the owner, with an approval card on that Mac for each command unless he allowed that exact command before.

## Decisions of the lead (follow them; if one is wrong, say why in section "Questions for the lead")

1. **Outside MCP servers**: two transports, stdio (a command on the host, with arguments and environment) and Streamable HTTP (a URL; a static header, or OAuth 2.1 with PKCE and dynamic client registration). The owner's real servers are mostly HTTP with OAuth (Notion's is `https://mcp.notion.com/mcp`), so HTTP is in part 4. The OAuth browser step runs on the Mac in front of the owner, not on the host: the engine makes the authorization URL with a loopback redirect, the app opens it in the browser and catches the redirect, and sends the code to the engine, which keeps the PKCE verifier and exchanges the code. A server belongs to the host engine.
2. The engine needs HTTPS for this. The workspace has `hyper` and no TLS crate. Name the smallest set of new crates (with their licenses, against `engine/deny.toml`) and the exact `Cargo.toml` lines. The lead puts that change on main alone, first.
3. **Hub names**: an outside tool is offered as `<server>__<tool>`, cut and cleaned to the rules of every agent (give the rule and the clash rule). The hub's `tools/list` is the engine's own tools plus the tools of every outside server that is on for the chat.
4. **Approval of outside tools by the engine**: every call of an outside tool, and of "run another agent", waits for the owner's approval in the chat (the same approval card as the agent's own, section 8 of CONTRACTS-3), unless that tool is in the allow list ("Always"). Reason: Codex and OpenCode call hub tools with no question (CONTRACTS-5 recordings). For Claude the engine lists the hub tools as allowed, so the owner never gets two questions for one call. Give the time limit of a wait and what the agent gets on deny or timeout.
5. **The protected store** (a hard card of the lead): the secrets of outside servers (OAuth tokens, refresh tokens, header values, environment values). On macOS the login Keychain of the user who runs the engine; on Linux a file of mode 0600 in the engine's state folder. A secret goes from the app to the engine (write only) and never back to the app, into a log, a journal, an event, a card or a test fixture. Give the API, the item names, and the test that proves "never back".
6. **Tool profile**: for an organization, with an override for a workspace (ARCHITECTURE section 19). A switch in the panel writes the profile of the workspace of the chat. Built-in tools come from what the agent reports at start (Claude's `system` `init` frame has `tools`; look at the D1 fixtures; for Codex and OpenCode use what CONTRACTS-5 says their adapters report, or a fixed list in the contract with its source). A built-in tool that is off reaches Claude as `--disallowedTools` at the next start of its process (say when the session manager restarts it); a hub tool that is off leaves `tools/list` at once and a call of it is refused.
7. **Sub-agents**: definitions for an organization (name, description, prompt, model, tools). Claude gets them through `--agents` (check its format with `claude --help` if you can run it). OpenCode gets them through its config (say how the adapter of CONTRACTS-5 passes it, without changing a part 5 file: if a part 5 file must change, list it under "Shared changes"). Codex: say what is possible today and show the rest as not supported.
8. **Run another agent**: the hub tool `run_agent` with `agent`, `model`, `task`. The engine makes a nested chat in the same workspace with that agent of the registry (CONTRACTS-5), sends the task, waits for the end of its turn (a time limit), and returns its last text. One nested run at a time for a worktree. The calling chat shows the nested run and a link to it. Until part 5 is merged, only `claude` is in the registry: the tests use the stand-in of `claude` that replays fixtures.
9. **The device tool** (a hard card of the lead): a device is a Mac of the owner that runs the app (with its Local engine) and is connected to the host. Pairing: in the app of that Mac, the owner turns on "Let agents on <host> run commands on this Mac"; the host then knows the device by name. The hub tool `device_run` with `device`, `command`, `cwd` (optional), `timeout`. The host sends the request to the app of that device over its existing connection; the app shows an approval card on that Mac (Run once, Always for this exact command, Deny); the allow list is kept on the device only, so a host cannot add to it; the command runs on the device (say how: the device's Local engine, a login shell, an output limit, a time limit), and the result goes back. A device that is not connected: an error at once. Two devices, two names.
10. **Limits** (time limits, sizes, counts) go into the limits files through `CONTRACTS.md` rules (rule 8 of AGENTS.md). List every new limit with its value and its reason.
11. **Migration**: part 4 has `engine/migrations/0005_part4.sql`. Part 5 owns `0004_part5.sql` (not merged yet). Write 0005 so that it does not depend on any table of 0004.
12. **Test ports**: every new test that listens on a fixed port uses 47000 to 47999.
13. **Card IDs**: engine cards `E401`, `E402`, ...; app cards `A401`, ...; their acceptance tests start with `e401_`, `a401_`. Mark each card `Writer: builder` (DeepSeek, small, fully defined by its tests), `Writer: screen` (an app view; Sonnet), or `Writer: lead` (the hard parts: the protected store, the OAuth exchange, the device tool, the approval of outside tools, the wiring of each binary and of the app window). A card is one module, one job, about 400 lines of diff or less.
14. **Done when of part 4** (write it in the contract, with how each item is proven and which item needs the owner's hands):
    - The owner adds one outside MCP server once in the app. A Claude chat lists its tools in the tools panel and calls one after the approval card. A Codex chat and an OpenCode chat do the same (these two need part 5 merged).
    - A switch in the tools panel turns a built-in tool and a hub tool off; the agent no longer has it.
    - The owner makes a sub-agent with its own model in the editor; a Claude chat uses it and its turn runs on that model.
    - A Claude chat calls `run_agent` with OpenCode and a DeepSeek model; the nested run shows in the app and its result comes back (needs part 5).
    - An agent on the 14 runs `hostname` on the 16 after the approval card on the 16.

## What you write (only these paths)

- `CONTRACTS-4.md` (new): numbered sections like CONTRACTS-3 and 5: words, data, the store tables, commands and events (names exactly as in `proto/`), the hub and its outside servers, the protected store, the OAuth flow, the tool profile, the tools panel, sub-agents, `run_agent`, the device tool, security (what an agent, a server, a host and a device can and cannot do), limits, paths, the errors, the decisions with their reasons, the done-when of part 4, the cards (ID, title, writer, needs, the files it changes, its acceptance tests by name), and "Shared changes" (every change to `proto/`, `CONTRACTS.md`, the limits files, a `Cargo.toml`, a `Package.swift`, the wiring of the app window or a part 5 file, each with the exact text). Aim for 40 to 70 KB. Plain short sentences, as in the other contracts.
- `proto/`: the new messages of part 4, added in the same style; nothing of parts 1 to 6 changes.
- `engine/migrations/0005_part4.sql`.
- `cards-p4/<ID>.md`: one card for each card ID, in the template of IMPLEMENTATION.md section 4 (the lead moves them to `tasks/`).

Facts that you can check by running a command (help texts of `claude`, `codex`, `opencode`; the D1 and part 5 fixtures in the repository), check them and say so. A fact you could not check is marked "not checked". The sandbox has no internet and cannot read the owner's home folders; that is expected.

## Questions for the lead

End `CONTRACTS-4.md` with a short section "Questions for the lead": each decision above that you think is wrong or costly, with your reason and your proposal. Then end your run with a report: Done, Not done, Not sure.
