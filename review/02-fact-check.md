# Review 02: independent fact check

Date: 10 Nov 2026. Scope: the 20 listed claims, plus other outside facts in `PLAN.md` and `ARCHITECTURE.md`.

Method: I checked each claim against a live primary source, or with a read-only command on this laptop. I did not use the research reports as evidence. I read raw page text with `curl`, so each quote below is the exact source text. No request contained the owner's name, email or project names. I did not open `~/Documents`, and I ran no git command that writes. The home Mac was not reachable, so no fact about it is checked.

## Result

- 17 of the 20 claims are TRUE. 2 are PARTLY true (15 and 17). Claim 18 is TRUE for the first half and COULD NOT CHECK for the second half. No claim is invented.
- The scan of the two documents found 4 statements that the sources do not support (findings 1 to 4). All 4 are in text that the owner reads or that carries a core decision.
- One research measurement is wrong: the "system SQLite 3.45.3" is the miniconda binary, which is first on `PATH`. The real system SQLite is 3.51.0. The conclusion (bundle SQLite) is still correct.

| # | Claim | Verdict |
|---|---|---|
| 1 | Conductor and Meta, dates, export path | TRUE (2 notes: "joining", and 13 Nov is not an export deadline) |
| 2 | Conductor terms 2.3(vi) | TRUE |
| 3 | Anthropic Usage Policy of 12 Nov 2026 | TRUE |
| 4 | Claude Code legal page, 3 quotes | TRUE |
| 5 | `--bare` default and no OAuth in bare mode | TRUE |
| 6 | `CLAUDE_CONFIG_DIR`, `CLAUDE_CODE_PROJECT_DIR_NAME`, `--resume <path>` | TRUE |
| 7 | `rate_limit_event`, `usage_report`, `claude auth status` JSON | TRUE (with conditions) |
| 8 | 30-day transcript cleanup, `cleanupPeriodDays` | TRUE |
| 9 | Account-bound thinking blocks, cache isolation | TRUE (2 nuances) |
| 10 | Monthly API credits cover `claude -p` with an API key | TRUE (with limits) |
| 11 | `codex app-server` | TRUE |
| 12 | Agent Host Protocol 1.0 | TRUE |
| 13 | libghostty-vt 1.0.0, SwiftTerm 1.99.3, CodeEditSourceEditor | TRUE |
| 14 | Rust `vt100` formatted state | TRUE (known coverage limit) |
| 15 | System SQLite version and WAL-reset bug | PARTLY: version is 3.51.0, not 3.45.x |
| 16 | `kern.tty.ptmx_max` 511, `--relative-paths` | TRUE |
| 17 | NordVPN and 100.64.0.0/10, `tailscale nc` | PARTLY: mask verified, cause not proven |
| 18 | Secure Enclave P-256. WebSocket on a Unix socket | TRUE. COULD NOT CHECK |
| 19 | Tailscale Personal plan | TRUE |
| 20 | Paseo terminal worker and cursors | TRUE |

## Findings, ranked

### 1. MAJOR. `PLAN.md` section 5.4 and `ARCHITECTURE.md` section 6.2. The chat path is not "documented"

What is wrong: the plan tells the owner that the engine uses Claude's "documented JSON stream". Only a part is documented. The control messages and the flag value that the chat screen needs are not.

Evidence:

- CLI reference, `--permission-prompt-tool`: "Specify an MCP tool to handle permission prompts in non-interactive mode. Pass the full name, such as `mcp__<server>__<tool>`". The value `stdio` is not there. https://code.claude.com/docs/en/cli-reference
- `claude --help` on 2.1.306 has no `--permission-prompt-tool` row. The flag appears only inside the text of `--permission-prompts`. The binary contains the string (`grep -a -c` gives 18).
- The only official words on the control messages are side notes in the SDK reference: "A client that drives the CLI's control protocol directly" and "if you parse the wire protocol yourself". No protocol page exists. https://code.claude.com/docs/en/agent-sdk/typescript
- The official advice for other languages is smaller: "run the CLI as a subprocess with the `-p` flag and `--output-format json`". https://code.claude.com/docs/en/agent-sdk/overview
- `research/02-agent-integration.md` already says "Treat as undocumented". The plan dropped that warning.

Fix, `PLAN.md` 5.4: "For the chat screen, the engine starts `claude` in its JSON stream mode and keeps one process for each chat. The stream output is documented. The control messages that the chat screen needs (permission answers, interrupt, model change) are the wire format of Anthropic's own SDK. They have no public specification, and the flag value `--permission-prompt-tool stdio` is not in the CLI reference."

Fix, `ARCHITECTURE.md` 6.2, add after "It needs no SDK library.": "The control messages and the value `stdio` are not in the CLI reference, which documents only an MCP tool name for this flag. Treat this driver as undocumented."

### 2. MAJOR. `PLAN.md` section 7. "Conductor's local app should still work then" has no support

What is wrong: v1 lands in February 2027. Conductor promises nothing for that month.

Evidence, https://www.conductor.build/announcement and https://www.conductor.build/changelog :

- "Local Conductor will continue to receive new models and critical bug fixes until early 2027."
- "Local Conductor will continue working as normal for now. It will start winding down in early 2027."
- Changelog 0.93.0: "We'll be winding down Conductor over the next weeks and months".

February 2027 is inside "early 2027". New sign-ups and downloads stopped on 4 Nov ("New users can no longer sign up for Conductor or download the app").

Fix: "Do not count on Conductor then. Conductor promises fixes only \"until early 2027\" and says the local app \"will start winding down in early 2027\". February 2027 is inside that window. The safe date is v0.5 at about week 7 (late December 2026), which already lets you work without Conductor."

### 3. MAJOR. `ARCHITECTURE.md` section 4.8. The Agent Host Protocol covers more than the text says

What is wrong: "covers agent sessions, not hosts, files and git" is false for files, and partly false for hosts and diffs. This sentence is the stated reason for the decision "own protocol".

Evidence, specification tag `spec/v1.0.0`, https://github.com/microsoft/agent-host-protocol :

- Root channel: `resourceRead`, `resourceWrite`, `resourceList`, `resourceCopy`, `resourceDelete`, `resourceMove`, and `createResourceWatch` ("Opens a file-change watcher").
- Root channel summary: "agents, terminals catalogue, host config, session catalogue events".
- A terminal channel exists: "per-terminal pty state, data flow, claims, command detection".
- Changesets: "a named, individually subscribable view of file changes", for example "uncommitted working-tree edits" and "the staged index".
- True part: WebSocket messages "are sent as WebSocket **text** frames", so terminal output travels as JSON text.
- I found no worktree, branch or pull request command in the specification pages that I read.

Fix: "It also covers terminals, file read, write and watch, and diffs (changesets), but it sends everything as JSON text frames, terminal output included. I found no worktree or pull request commands in its 1.0 specification. Decision: own protocol that copies its semantics, because of the binary terminal lane and the workspace model."

### 4. MAJOR. `PLAN.md` section 9, urgent item 2. The export deadline is not 13 Nov

What is wrong: both the date and the reason. 13 Nov is the day that cloud workspaces become read-only. Export still works after it. The deadline that Conductor gives is 20 Nov, and it is for Conductor Cloud data. The plan itself says the owner has 0 cloud workspaces.

Evidence, https://www.conductor.build/announcement :

- "Friday, Nov 13 ... Conductor Cloud workspaces go read-only. You can still read old chats and export data, but you can't send new messages."
- "Friday, Nov 20 ... We begin deleting Conductor Cloud user data. Please export your data before this date."
- "We'll delete all Conductor user data when the app shuts down in early 2027." The page does not say if local files are included.

Fix: "**Export from Conductor this week** (Settings, Account, Export data), and copy its local data folder to a backup. Conductor's own deadline is 20 Nov, and it applies to Conductor Cloud data. You have no cloud workspaces. The local database is the only copy of your Claude chats older than 11 Oct. Conductor will delete \"all Conductor user data\" at shutdown in early 2027 and does not say if local files are included."

Local check that supports the second half: `~/.claude/projects` holds 759 transcripts, 0 are older than 30 days, and the oldest is from 11 Oct 2026.

### 5. MINOR. `ARCHITECTURE.md` section 3.5 and `research/04-host-daemon.md` lines 23 and 479. Wrong SQLite version

What is wrong: the research says "macOS 26.6.2 ships SQLite 3.45.3". That number is the miniconda binary.

Evidence, commands on this laptop:

- `command -v sqlite3` gives `/opt/homebrew/Caskroom/miniconda/base/bin/sqlite3`, version `3.45.3 2024-04-15`.
- `/usr/bin/sqlite3 --version` gives `3.51.0 2025-06-12 13:14:41 f0ca7bba...apl (64-bit)`. `/usr/bin/python3` reports the same library version, 3.51.0.
- https://www.sqlite.org/wal.html : "The bug is likely present in all version of SQLite from 3.7.0 (2010-07-21) through 3.51.2 (2026-01-09). It is fixed in version 3.51.3 (2026-03-13) and later."

So 3.51.0 is inside the bug range, unless Apple added the fix to its own build. I cannot see that. The decision to bundle SQLite stays correct. The same page also says "this is not an emergency".

Fix, `ARCHITECTURE.md` 3.5: "The engine bundles its own SQLite (3.51.3 or later). The macOS system SQLite on 26.6.2 is 3.51.0, which is inside the range of the WAL-reset bug (3.7.0 through 3.51.2)."

Note for all later local checks: miniconda is first on `PATH` on this laptop. Use absolute paths for system tools.

### 6. MINOR. `ARCHITECTURE.md` section 6.2. The API credit is real but narrow

What is wrong: "monthly API credit that covers this path" has 3 limits that the text does not show.

Evidence:

- https://support.claude.com/en/articles/17154008-monthly-api-credits-for-max-ultra-and-team-plans : "API credits cover claude -p and the Claude Agent SDK when you run them yourself with an API key from your linked Claude Console organization, because that usage is billed as Agent SDK usage."
- Same page: "Runs started by the Claude Code GitHub Action, an IDE extension or the Claude desktop app count as Claude Code usage, so API credits don't cover them, even with -p."
- Same page: the credits do not apply to "Interactive Claude Code in the terminal, IDE, desktop, or web".
- https://platform.claude.com/docs/en/about-claude/api-credits-for-subscribers : 100 USD (Max) and 200 USD (Ultra) each month, no rollover, one Console organization for each plan. Its table says "Claude Code: No".

This product is an IDE that starts `claude -p`. How Anthropic classes such a run is not known.

Fix: "**API key option:** a chat can run on an API key. Max and Ultra plans include a monthly API credit (100 USD and 200 USD) that covers `claude -p` with a key from the Console organization linked to the plan. The credit does not cover the terminal driver. Anthropic counts a run started by \"an IDE extension\" as Claude Code usage, which the credit does not cover, so prototype 5 checks how a run from this app is billed."

### 7. MINOR. `PLAN.md` section 8 and `ARCHITECTURE.md` section 10. The NordVPN cause is likely, not found

What is wrong: "I found the cause" and "its tunnel takes the whole 100.64.0.0/10 range" say more than the laptop shows.

Evidence, with NordVPN connected and Tailscale stopped:

- `ifconfig utun6`: `inet 100.87.179.24 --> 100.87.179.24 netmask 0xffc00000`, `mtu 1420`. The mask is /10. The interface has no `CHANNEL_DRV` flag, so a helper made it, not a network extension. The NordVPN helper runs as root.
- `netstat -rn -f inet` has no 100.64/10 route. It has `default 100.87.179.24 UGScg utun6` and two host routes.
- `route -n get 100.100.100.100` answers `destination: default ... interface: utun6`. So Tailscale addresses go to NordVPN only through the default route.
- `tailscale status`: "Tailscale is stopped." So nobody saw the conflict itself.

Fix, `PLAN.md` 8: "NordVPN on the laptop blocks Tailscale. A likely cause: the NordVPN tunnel interface uses an address in the Tailscale range with a /10 mask. This is not proven. Tailscale was stopped during the check, and the route table shows no /10 route."

Fix, `ARCHITECTURE.md` 10: "The NordVPN conflict: its tunnel interface has an address in 100.64.0.0/10 with a /10 mask, which is the range of every Tailscale address. The route table shows only a default route through it, so the exact cause is not proven."

### 8. MINOR. `ARCHITECTURE.md` section 6.2. The prompt cache reason is out of date

What is wrong: "A new process for each turn loses the prompt cache when `git status` changes" comes from an issue of July 2026. The current documentation says the opposite for the versions that the engine will pin.

Evidence:

- https://code.claude.com/docs/en/cli-reference : "By default, Claude Code builds the system prompt once, on a conversation's first request ... and records it in the session. Until the conversation is compacted, every later request uses that recorded prompt, including after you return to the conversation with `--resume` or `--continue`." `--system-prompt-snapshot` "Requires Claude Code v2.1.257 or later".
- The issue is anthropics/claude-code 78720, created 18 Jul 2026, still open, label `stale`, 2 comments.

Fix: "An open issue from July 2026 (anthropics/claude-code 78720) reports that a new process for each turn lost the prompt cache when `git status` changed. Since 2.1.257 the documentation says that a resumed conversation reuses its recorded system prompt. Prototype 4 measures the cache use of both modes."

### 9. MINOR. `ARCHITECTURE.md` section 7. Thinking blocks: one exception and one extra rule are missing

Evidence, https://platform.claude.com/docs/en/build-with-claude/preserved-thinking :

- "Thinking blocks that Claude Sonnet 5.5, Claude Haiku 5.5, Claude Fable 5.2, or Claude Mythos 5.2 produces work only in the account that produced them or in an account linked to it."
- "Blocks from other models aren't affected." "Without the header, the drop is silent."
- "The API can also leave out a thinking block that another account produced, if that account is no longer in good standing. This applies to requests to Claude Fable and Claude Mythos models, Claude Opus 5, Claude Opus 5.5, Claude Sonnet 5.5, and Claude Haiku 5.5."

Fix: "Thinking blocks from Sonnet 5.5, Haiku 5.5, Fable 5.2 and Mythos 5.2 are bound to the account. The API drops them silently for another account, unless the two accounts are linked. Opus 5.5 blocks are not bound, but the API can leave them out if the first account is no longer in good standing."

### 10. MINOR. `ARCHITECTURE.md` section 7. A shared session folder is not a documented form

What is wrong: "The documented forms are a session ID with a shared session folder, or the absolute path of the transcript file." Only the second form is documented.

Evidence:

- https://code.claude.com/docs/en/authentication : "Each directory has its own settings, session history, and claude.ai login or API key."
- https://code.claude.com/docs/en/sessions : "`claude --resume <transcript-path>` Resumes the session stored in the `.jsonl` transcript file at that absolute path".
- https://code.claude.com/docs/en/agent-sdk/sessions : "Move the session file ... restore it inside any directory under `~/.claude/projects/` on the new host before calling `resume`."
- Local: `~/.claude-b/projects` is a symbolic link to `~/.claude/projects`. That is the owner's own setup, not Anthropic's.

Fix: "The documented forms are the absolute path of the transcript file, or a copy of the transcript file into the `projects/` folder of the other account. A `projects/` folder that two account folders share through a symbolic link is the owner's setup today and is not documented."

### 11. MINOR. `PLAN.md` section 5.7. "Two teams gave up on a native streaming chat" overstates the sources

Evidence:

- https://justsitandgrin.im/posts/native-all-the-way-until-you-need-text/ (17 May 2026) is one developer, not a team. Quotes: "Streaming is still terrible." (TextKit 2) and "So you try WebKit to render Markdown. And it works." The post does not say that he shipped a WebKit chat.
- https://www.raycast.com/blog/a-technical-deep-dive-into-the-new-raycast (14 May 2026): Raycast moved its whole UI, mainly to share one UI between macOS and Windows: "Maintaining two separate UI stacks would mean twice the work without moving any faster." It adds: "AI Chat and any feature involving rich text rendering is where WebKit really shines."

Fix: "The chat list is the known hard part: in May 2026 one developer documented that SwiftUI, `NSTextView` and TextKit 2 all failed for a streaming chat while WebKit worked, and Raycast moved its whole UI to a web view and named AI chat as a place where WebKit is strongest."

### 12. MINOR. `PLAN.md` section 2. "Meta bought Conductor"

Evidence: the announcement says only "Conductor is joining Meta." It gives no deal form. The terms page (last modified 3 Nov 2026) still names "Melty Labs, Inc." as the party. The footer says "Conductor from Meta". The date 4 Nov 2026 is correct (changelog entry 0.93.0).

Fix: "Conductor announced on 4 Nov 2026 that it is joining Meta."

### 13. MINOR. `PLAN.md` section 6 and `ARCHITECTURE.md` section 15. The penalty is "can", not "is"

Evidence, https://www.anthropic.com/legal/consumer-terms (effective 8 Oct 2025): "We may suspend or terminate your access to the Services (including any Subscriptions) at any time without notice to you if we believe that you have breached these Terms ... you will not be entitled to any refund." The text does not say that all accounts of one person go together.

Fix, both files: "The penalty can be the loss of the accounts with no refund."

### 14. MINOR. `ARCHITECTURE.md` section 2. The license list is not exact

Evidence: crates.io gives `notify` the license `CC0-1.0` (https://crates.io/crates/notify). SQLite is in the public domain. Both are safe, but neither is "MIT, Apache 2.0, BSD or ISC". `rusqlite`, `axum`, `tokio`, `portable-pty` and `vt100` are MIT, and `prost` is Apache-2.0.

Fix: "Every dependency above has a permissive license (MIT, Apache 2.0, BSD or ISC), except `notify` (CC0) and SQLite (public domain), which are also free to use."

### 15. MINOR. `ARCHITECTURE.md` section 15. The Tailscale plan limit applies now, not only "before any sale"

Evidence, https://tailscale.com/pricing : "Our Personal plan is for individuals who want to use Tailscale at home. This is a free plan and is only suitable for non-commercial use of Tailscale." The home Mac already does work for a commercial app and runs CI. This is a reading for the owner, not a clear breach.

Fix, add one line to section 12: "Tailscale: the Personal plan is \"only suitable for non-commercial use\". The owner decides if daily work on a commercial app needs the Standard plan (8 USD for each user each month)."

## Claims 1 to 20: evidence

**1. Conductor and Meta. TRUE, with 2 notes.**
Sources: https://www.conductor.build/announcement , https://www.conductor.build/changelog
Quotes: "Conductor is joining Meta." Changelog: "0.93.0 November 4, 2026 Conductor is joining Meta". "Friday, Nov 13 ... Conductor Cloud workspaces go read-only." "Friday, Nov 20 ... We begin deleting Conductor Cloud user data." "Local Conductor will continue to receive new models and critical bug fixes until early 2027." "We'll delete all Conductor user data when the app shuts down in early 2027." "To download all your data, go to Settings → Account → Export data."
Notes: the page says "joining", not "acquired" (finding 12). 13 Nov is not an export deadline (finding 4).

**2. Conductor terms 2.3(vi). TRUE.**
Source: https://www.conductor.build/terms , "Last Modified: November 3, 2026".
Quote: "(vi) access or use any Conductor IP for purposes of competitive analysis of Conductor or the Platform, the development, provision, or use of a competing software service or product, or any other purpose that is to Conductor's detriment or commercial disadvantage".
Also: "Conductor IP" means "the Platform, and any and all intellectual property provided to Customer". Section 12.4 does not list section 2 among the clauses that survive the end of the agreement. The clause also forbids "competitive analysis", which covers the feature inventory work.

**3. Usage Policy of 12 Nov 2026. TRUE.**
Sources: https://www.anthropic.com/legal/aup ("Effective Nov 12, 2026") and the earlier version at https://www.anthropic.com/legal/archive/22742366-2ef0-4c7a-a833-6523f10d3944 ("Effective Sep 15, 2025").
Old: "Coordinate malicious activity across multiple accounts to avoid detection or circumvent product guardrails or generating identical or similar inputs that otherwise violate our Usage Policy".
New: "Coordinate malicious activity across multiple accounts, or create multiple accounts, to avoid detection, circumvent product guardrails, or generate identical or similar inputs that otherwise violate our Usage Policy".
Old: "Intentionally bypass capabilities, restrictions, or guardrails established within our products for the purposes of instructing the model to produce harmful outputs".
New: "Intentionally bypass or interfere with capabilities, restrictions, or guardrails established within our products, including by circumvention of the account sign-up or log-in process or by instructing the model to produce harmful outputs".
New bullets also exist: "otherwise evade payment for our services" and "Resell, proxy, or otherwise provide access to Claude through unauthorized means, including services that route requests through consumer subscriptions or misrepresent the product or client being used".

**4. Claude Code legal page. TRUE.**
Source: https://code.claude.com/docs/en/legal-and-compliance
Quotes: "developers may not collect, store, or intermediate Claude.ai credentials or session tokens". "**The Claude Code binary must not be modified.**" "Nor does it prevent an end user from signing in to the unmodified Claude Code binary with their own Claude subscription, including where a platform hosts Claude Code".
Context that matters for a sale: "preinstalling or running Claude Code in your products or services ... requires agreeing to our Commercial Terms of Service".

**5. `--bare`. TRUE.**
Source: https://code.claude.com/docs/en/headless
Quotes: "`--bare` is the recommended mode for scripted and SDK calls, and will become the default for `-p` in a future release." "In bare mode, Claude Code never reads OAuth credentials or the system keychain."
Local `claude --help` (2.1.306): "Anthropic auth is strictly ANTHROPIC_API_KEY or apiKeyHelper via --settings (OAuth and keychain are never read)". The docs give no date and no opt-out flag.

**6. Config folder, project folder name, resume by path. TRUE.**
Sources: https://code.claude.com/docs/en/env-vars , https://code.claude.com/docs/en/sessions , https://code.claude.com/docs/en/cli-reference
Quotes: `CLAUDE_CONFIG_DIR`: "Useful for running multiple accounts side by side". `CLAUDE_CODE_PROJECT_DIR_NAME`: "Set together with `CLAUDE_CONFIG_DIR` to choose the `projects/` directory name ... Requires Claude Code v2.1.234 or later". `--resume`: "In place of an ID, you can pass the absolute path to a session's `.jsonl` transcript file".
Limits to know: the name must be "1-64 letters, digits, hyphens, or underscores". Claude Code "reads it only from the environment you start `claude` from". Local: the 2.1.306 binary contains the variable name.

**7. Stream messages and auth status. TRUE, with conditions.**
Sources: https://code.claude.com/docs/en/agent-sdk/typescript , https://code.claude.com/docs/en/cli-reference , local `claude auth status --help`.
Quotes: `type: "rate_limit_event"` with `status: "allowed" | "allowed_warning" | "rejected"`. "When you send `/usage` as a prompt, Claude Code delivers the report as an assistant message ... It attaches `usage_report` to that same message only when the session meets all of these conditions". The conditions: a claude.ai credential, a known plan type or the `user:profile` scope, and no usage-based billing. "The type is experimental: its shape may change."
Local: `--json  Output as JSON (default)`. The JSON keys are `authMethod`, `configDirectory`, `email`, `loggedIn`, `orgId`, `orgName`, `projectsDirectory`, `subscriptionType`, `apiProvider`, `analyticsDisabled`. There is no "expired" state, so the "expired" badge in `ARCHITECTURE.md` section 7 has no documented source.
Note: these messages are in the Agent SDK reference. The headless page does not list them.

**8. Transcript cleanup. TRUE.**
Sources: https://code.claude.com/docs/en/data-usage , https://code.claude.com/docs/en/settings-reference
Quotes: "Claude Code clients store session transcripts locally in plaintext under `~/.claude/projects/` for 30 days by default ... Adjust the period with `cleanupPeriodDays`." "Setting `0` fails validation, so pick a large value such as `3650` for long retention."
Local: `cleanupPeriodDays` is not set. `~/.claude-b/settings.json` is a symbolic link to `~/.claude/settings.json`, so one change covers both accounts. The oldest transcript is from 11 Oct 2026.

**9. Thinking blocks and cache isolation. TRUE, with 2 nuances (finding 9).**
Sources: https://platform.claude.com/docs/en/build-with-claude/preserved-thinking , https://platform.claude.com/docs/en/build-with-claude/prompt-caching
Quote: "Caches are isolated between organizations. Different organizations never share caches, even if they use identical prompts."
Local: `claude auth status` reports a different `orgId` for the two config folders (compared by hash, not printed).

**10. Monthly API credits. TRUE, with limits (finding 6).**

**11. `codex app-server`. TRUE.**
Local (`codex-cli 0.153.4`): `app-server  [experimental] Run the app server or related tooling`, and `generate-json-schema  [experimental] Generate JSON Schema for the app server protocol`.
Source: https://learn.chatgpt.com/docs/app-server . The old URL `developers.openai.com/codex/app-server` now answers with a 308 redirect to it.
Quotes: "codex app-server supports bidirectional communication using JSON-RPC 2.0 messages". The page lists `thread/start`, `turn/start`, `turn/interrupt`, `account/rateLimits/read`, `account/rateLimits/updated` and `usageLimitExceeded`. "App-server authentication has never been permitted for commercial or hosted services." "Codex app-server is the interface Codex uses to power rich clients (for example, the Codex VS Code extension)."
Also true: the newest stable release is `rust-v0.167.0` (6 Nov 2026), so 0.153.4 is 14 versions behind.

**12. Agent Host Protocol. TRUE.**
Source: https://github.com/microsoft/agent-host-protocol (license MIT). Releases "AHP Spec v1.0.0" and "AHP Swift Package v1.0.0", both published 2026-10-02 (23:35 and 23:37 UTC).
Quotes: `Package.swift`: "AgentHostProtocol is the official Swift client for the Agent Host Protocol." Lifecycle page: the `reconnect` request carries `lastSeenServerSeq`. The answer is `"type": "replay"`, or "If the gap exceeds the replay buffer, the server sends fresh snapshots instead".
See finding 3 for what the protocol covers.

**13. Terminal and editor libraries. TRUE.**
- libghostty-vt: tag `vt-1.0.0`, tagger date 2026-11-06T22:55:16Z, MIT. https://lib.ghostty.org/vt/stability.html : "The C ABI is stable." The file `ghostty-vt-1.0.0.xcframework.zip` exists at `release.files.ghostty.org/libghostty-vt/1.0.0/`. Limit: "The snapshot byte format is versioned separately from the library and isn't covered by the ABI promise." So both ends need the same version for a binary snapshot.
- SwiftTerm: release `v1.99.3`, published 2026-11-06. Its README lists "Bundled Headless terminal" and "Optional GPU-accelerated rendering via Metal (macOS, iOS, visionOS)". The 1.99 line is named "Preview before 2.0."
- CodeEditSourceEditor: the last commit on `main` is from 2025-12-31 ("Fix macOS 13 compatibility (#356)"). The last release is 0.15.2 (2025-09-16). The repository shows a push on 2026-10-18 to another ref, which I did not inspect.

**14. Rust `vt100`. TRUE.**
Source: https://docs.rs/vt100/latest/vt100/struct.Screen.html (0.18.1, 19 Oct 2026, MIT).
Quotes: `state_formatted`: "Return escape codes sufficient to reproduce the entire contents of the current terminal state." `contents_formatted`: "The result will be suitable for feeding directly to a raw terminal parser, and will result in the same visual output."
Limit: `input_mode_formatted` says "Supported modes are: application keypad, application cursor, bracketed paste, xterm mouse support". It does not list kitty keyboard flags or synchronized output. `ARCHITECTURE.md` section 17 item 10 already names this risk. `research/04-host-daemon.md` picked libghostty-vt first for this reason, and the design picked `vt100` first.

**15. System SQLite. PARTLY.** See finding 5. Corrected statement: "The macOS 26.6.2 system SQLite is 3.51.0. The WAL-reset bug is in 3.7.0 through 3.51.2 and is fixed in 3.51.3."

**16. PTY limit and git option. TRUE.**
Commands: `sysctl kern.tty.ptmx_max` gives `kern.tty.ptmx_max: 511`. `git --version` gives `git version 2.54.0 (Apple Git-157)`. The manual page `git-worktree.1` has `--[no-]relative-paths`: "Link worktrees using relative paths or absolute paths (default)." The git binary contains the help string "use relative paths for worktrees".
Limit: git in this workspace fails with "fatal: not a git repository", so I could not run `git worktree add -h`. The git version on the home Mac is not checked.

**17. NordVPN and Tailscale. PARTLY.** See finding 7. `tailscale nc` exists (Tailscale 1.98.2): "Connect to a port on a host, connected to stdin/stdout". It needs the Tailscale app to run, so it does not help if NordVPN stops Tailscale itself.
Corrected statement: "The NordVPN tunnel interface has an address in 100.64.0.0/10 with a /10 mask. No /10 route exists. The conflict with Tailscale was not observed, because Tailscale was stopped."

**18. Secure Enclave and WebSocket on a Unix socket. TRUE, and COULD NOT CHECK.**
- Secure Enclave, https://developer.apple.com/documentation/security/protecting-keys-with-the-secure-enclave : the Secure Enclave "Works only with NIST P-256 elliptic curve keys." The CryptoKit `SecureEnclave` type lists `P256`, `MLKEM768`, `MLKEM1024`, `MLDSA65` and `MLDSA87`. It has no Curve25519 type.
- WebSocket on a Unix socket: the documentation has both parts and no statement on the pair. `NWProtocolWebSocket`: "A network protocol for connections that use WebSocket." `NWEndpoint.unix(path:)`: "An endpoint represented as a UNIX domain path." So the label "unproven" in the design is correct.
- Also true: `URLSessionWebSocketTask`: "You create a `URLSessionWebSocketTask` with either a ws: or wss: URL." It has no Unix socket form.

**19. Tailscale Personal plan. TRUE.** See finding 15 for the quote.

**20. Paseo. TRUE.**
Sources: https://github.com/getpaseo/paseo `CHANGELOG.md`, `docs/terminal-worker.md`, `docs/timeline-sync.md`.
Quotes: "## 0.15.0 - 2026-11-03 ... Kept terminal programs running across daemon restarts, crashes and supported updates". "Every terminal's PTY lives in the terminal worker, a process separate from the daemon." "The launcher spawns the worker `detached`, waits for `ready` on fd 3". The attach request "carries its `{ epoch, seq }`, and the response answers `current` or `behind`".

## Other facts that I checked

| Statement | Where | Verdict and evidence |
|---|---|---|
| "Claude Code ships about 5 releases each week" | PLAN 8, ARCH 6.6 | TRUE. npm registry: 21 releases in the last 28 days. Latest is 2.1.321 (9 Nov). The `stable` tag is 2.1.311. The owner has 2.1.306 (21 Oct) |
| "Anthropic changed its rules for the JSON path twice in 2026" | PLAN 5.4 | TRUE. Web archive capture of 19 Feb 2026 of the legal page forbade plan logins "in any other product, tool, or service", with the Agent SDK named. The live page has no such sentence. Support article 15036540: "Update June 15, 2026: We've paused the previously-announced changes to Claude Agent SDK usage." |
| The Codex CLI "uses the same parts" | PLAN 5.1 | TRUE. `codex-rs/Cargo.toml` at `rust-v0.167.0`: `tokio`, `axum 0.8`, `portable-pty 0.9.0`, `vt100 0.16.2`, `notify 8.2.0`. Codex uses `sqlx`, not `rusqlite` |
| vibe-kanban drives `claude` from Rust | ARCH 6.2 | TRUE. Its `claude.rs` passes `--permission-prompt-tool=stdio`, `--output-format=stream-json` and `--input-format=stream-json`. It pins Claude Code 2.1.119 |
| Three limit signals in the Claude stream | ARCH 6.5 | TRUE. The SDK reference has `rate_limit_event`, the assistant error value `'rate_limit'`, and `api_error_status` on the result |
| Status line carries usage | ARCH 7 | TRUE. `rate_limits.five_hour.used_percentage` and `rate_limits.seven_day.used_percentage` are documented |
| A locked Keychain over SSH gives a plaintext login file | ARCH 3.3 | TRUE. Authentication page: "When the Keychain rejects the write, such as when it's locked in an SSH session, Claude Code stores your login in `~/.claude/.credentials.json`" |
| Default `ProcessType` throttles | ARCH 3.3 | TRUE. `man launchd.plist`: "If left unspecified, the system will apply light resource limits to the job, throttling its CPU usage and I/O bandwidth." |
| `fdesetup authrestart` skips the unlock | ARCH 12, PLAN 8 | TRUE on the laptop. `man fdesetup`: "it restarts the system, bypassing the initial unlock". It must run as root and asks for a password |
| Unlock over SSH after a reboot | ARCH 12 | TRUE. `man apple_ssh_and_filevault`: "The capability to unlock the data volume over SSH appeared in macOS 26 Tahoe." It needs Remote Login and a password |
| Lima is installed | ARCH 11 | TRUE. `limactl version 2.2.1` |
| Login commands exist | ARCH 7 | TRUE. `claude auth login`, `codex login --device-auth`, `codex login status` |
| A 1.8 times usage report for `-p` is an open issue | ARCH 17 | TRUE. anthropics/claude-code 97074, open, 73 comments |
| Swift on Linux has no PTY in its process library | PLAN 5.1 | Consistent. The swift-subprocess README has no PTY API and lists "Static Linux SDK: Build only". Not checked further |

## Not checked

- cmux, T3 Code, Orca, Paradev and VS Code claims (protocol design and terminal process moves). Paseo and the Agent Host Protocol are checked.
- The Agent Client Protocol sentence in `ARCHITECTURE.md` 4.8.
- The Codex sandbox and worktree trap in `ARCHITECTURE.md` 6.3.
- The cloud Mac price of 149, and all v2 provider facts.
- The owner's Conductor data counts, and every fact about the home Mac.
- The iCloud move at 02:17. I did not open `~/Documents`. The broken git in this workspace is consistent with it.

## Corrections the author must make

Each line gives the file, the exact current sentence, and the finding that holds the new text.

1. `PLAN.md` 5.4: "For the chat screen, the engine starts `claude` with its documented JSON stream and keeps one process for each chat." See finding 1.
2. `ARCHITECTURE.md` 6.2: add one sentence after "It needs no SDK library." See finding 1.
3. `PLAN.md` 7: "Conductor's local app should still work then." See finding 2.
4. `ARCHITECTURE.md` 4.8: "It has no binary terminal frames and covers agent sessions, not hosts, files and git." See finding 3.
5. `PLAN.md` 9, urgent item 2: "**Export from Conductor before 13 Nov** (Settings, Account, Export data). Its database is the only copy of your Claude chats older than 11 Oct." See finding 4.
6. `ARCHITECTURE.md` 3.5: "The engine bundles its own SQLite. The macOS system SQLite has a known bug that can corrupt a WAL database." See finding 5. Also correct "3.45.3" in `research/04-host-daemon.md` lines 23 and 479 to "3.51.0".
7. `ARCHITECTURE.md` 6.2: "**API key option:** a chat can run on an API key. Max and Ultra plans include monthly API credit that covers this path." See finding 6.
8. `PLAN.md` 8: "NordVPN on the laptop blocks Tailscale. I found the cause: NordVPN claims the whole Tailscale address range." See finding 7.
9. `ARCHITECTURE.md` 10: "The NordVPN conflict: its tunnel takes the whole 100.64.0.0/10 range, which is every Tailscale address." See finding 7.
10. `ARCHITECTURE.md` 6.2: "A new process for each turn loses the prompt cache when `git status` changes." See finding 8.
11. `ARCHITECTURE.md` 7: "Thinking blocks from Sonnet 5.5, Haiku 5.5, Fable 5.2 and Mythos 5.2 are bound to the account. The API drops them silently for another account. Opus 5.5 is not affected." See finding 9.
12. `ARCHITECTURE.md` 7: "The documented forms are a session ID with a shared session folder, or the absolute path of the transcript file." See finding 10.
13. `PLAN.md` 5.7: "The chat list is the known hard part: in 2026 two teams gave up on a native streaming chat and used a web view." See finding 11.
14. `PLAN.md` 2: "Meta bought Conductor on 4 Nov 2026." See finding 12.
15. `PLAN.md` 6: "An automatic switch is medium to high risk, and the penalty is the loss of all accounts with no refund." And `ARCHITECTURE.md` 15: "The penalty is the loss of every account with no refund." See finding 13.
16. `ARCHITECTURE.md` 2: "Every dependency above has a permissive license (MIT, Apache 2.0, BSD or ISC)." See finding 14.
17. `ARCHITECTURE.md` 12: add the Tailscale plan line. See finding 15.
18. `ARCHITECTURE.md` 7: "The app shows a badge for each account on each host: logged in, logged out, expired." Remove "expired", or name its source. `claude auth status` reports only `loggedIn` (claim 7).
