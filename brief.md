# Shared brief for every research agent (10 Nov 2026)

## Product
A new native macOS IDE to run many AI coding agents in parallel. Built from scratch by one developer for his own use first. It replaces Conductor (conductor.build), which Meta acquired on 4 Nov 2026 (its cloud shuts down 20 Nov 2026). Goals: every pixel under his control, faster and more beautiful than Conductor, Apple Silicon only.

## Topology
- An always-on HOST runs everything: git worktrees, agent processes (`claude`, `codex`), terminals, builds, tests.
- v1 host: home MacBook Pro M1 Max, 64 GB, macOS 26.5, Xcode 26.6, always on, reached over Tailscale (SSH key auth works). Other software already runs in the same user session there (CI runners under another user).
- Clients are thin screens. v1 client: native Mac app on the laptop (M4 Pro, 48 GB, macOS 26.6, Swift 6.4, Xcode 27 beta). Later: iPhone app.
- Closing the laptop must stop nothing. A reconnecting client must catch up exactly.
- FUTURE (first-class design goal): the host must be replaceable by a Linux VM, a cloud endpoint, a rented Mac, or any other provider, with no change in the client. Other people may later bring their own host.

## Must-have behaviors
- Several terminal tabs per workspace. Each terminal is bound to a target: "Local" (the laptop itself) or a host (home Mac now, VM later). The UI shows which target each terminal uses.
- Layout reference (Conductor): left sidebar = workspaces grouped by status (in progress, in review, done, backlog, canceled) with +/- line counts. Center = agent chat, several chat tabs per workspace, model picker, composer with attachments and dictation. Right top = Artifacts / All files / Changes (diff) / Checks. Right bottom = Setup / Run / Terminal tabs plus custom actions. One workspace = one git worktree on its own branch.
- Agents: Claude Code CLI (2.1.x) and OpenAI Codex CLI (0.153.x), on the owner's own subscriptions. He has several Claude subscriptions; a wrapper script picks the account per chat by setting `CLAUDE_CONFIG_DIR`. Wish: when an account reaches its usage limit, the same chat continues on another account (a `--resume` across accounts worked in one small test).
- Compliance: run the official `claude` binary unchanged with the user's own login. Never extract, store, or proxy OAuth tokens.

## Decisions already made in the conversation (challenge them only with evidence)
- One copy of the code, on the host. No git-based mirroring to clients.
- One WebSocket: JSON events with sequence numbers, binary frames for terminal bytes, history fetch after reconnect.
- File saves carry a revision; the host rejects a save if the file changed.
- No Redis, no Kafka.
- Native Swift UI. Candidate parts: SwiftTerm, CodeEditSourceEditor, Runestone (iPhone).
- Optional later: Mutagen sync for a "run locally" mode; "Open in Cursor" button.
- The earlier idea was to reuse the open-source Paseo server (getpaseo/paseo). The owner now wants everything built from scratch. Treat Paseo, Orca, Nimbalyst, Zed, VS Code as prior art to learn from, not dependencies.

## Rules for you
- Today is 10 Nov 2026. Your training data can be stale. Verify with live primary sources (official docs, source repos, changelogs). Use WebSearch (load it with ToolSearch if it is deferred). Read GitHub with `gh api` or raw file URLs. Give a URL for each important claim. Mark each claim VERIFIED (you read the source today) or UNVERIFIED.
- Privacy: never put the owner's name, email, or project names in a request to an outside service.
- Read-only work: do not install software, do not run downloaded code, do not edit the repository. The only file you write is your report.
- Do not start sub-agents. If you must, they must use model `fable` only.
- Never use em dashes or en dashes. Use plain words and short sentences.
- Write the full report to the path given in your task. Structure: (1) Recommendation in 10 lines, (2) Findings with evidence, (3) Options compared in a table, (4) Risks and unknowns, (5) What to prototype first, (6) Sources. Be specific: versions, licenses, exact commands, exact API names.
- Your final message to the lead: 300 words maximum, with the recommendation and the 3 most important surprises.
