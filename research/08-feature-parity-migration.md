# 08. Feature parity with Conductor and migration of the existing work

Research date: 10 Nov 2026. Scope: what the new IDE must do to replace Conductor for this owner, and how to move his work. This is a prioritized scope, not a design.

Marks: VERIFIED = I read the source today. UNVERIFIED = I did not.

## 0. Incident note (short)

At 02:17:50 on 10 Nov 2026 the iCloud "Desktop & Documents Folders" setting changed on the laptop (Finder and `AppleIDSettings` log lines, VERIFIED). macOS made a new empty `~/Documents`. The old content, with `Code` (127 folders), went to `~/Library/Mobile Documents/com~apple~CloudDocs/Documents/Documents - Marc’s MacBook Pro/`.

Each Conductor worktree holds an absolute pointer such as `gitdir: ~/Documents/Code/<repo>/.git/worktrees/<name>`. Git therefore failed in all 197 workspace folders that have a pointer. The working files are not touched. The coordinator confirmed the incident and informs the owner. The final place of `Code` is an open decision for the owner.

Effect on this report:

- The git scan is PARTIAL. It checked 106 worktrees before the move.
- I did not measure the size of the repository roots.
- The migration plan in section 3 assumes that `Code` is back at `~/Documents/Code`.

## 1. Recommendation in 10 lines

1. Build v0 without a chat screen. Give v0 the host engine, the client, and terminal tabs with a target. The owner can run `claude` and `codex` in a host terminal on day 1.
2. In v1, support Claude Code and Codex as equals. Codex has 880 visible chats and Claude has 765. The lead changes month by month.
3. In v1, copy the core loop only: create a worktree, chat, see the diff, create a PR, see checks, archive. He made 1,262 workspaces in 8 months and archived 1,210.
4. Do not build Setup, Run, actions, ports, cloud, organizations, Linear, notes, pins or linked directories. His data shows zero use of each.
5. Keep one thing from the script area: copy `.env*` files into each new worktree. He has no setup script, so he depends on this default.
6. Make the account switch inside one chat a v1 Must. It is his stated pain. Take the usage numbers from the `rate_limits` data that Claude Code gives to a status line command. Do not read tokens, as `claude-lb` does today.
7. Migrate 52 folders, not 207. Only 52 workspace folders belong to open workspaces. The other 155 are leftovers.
8. Move with `rsync` over SSH to the same absolute paths on the home Mac. Then git pointers and Claude session keys stay valid with no rewrite. Keep a `git bundle` of each repository as a backup.
9. Protect the old chats now. Claude Code deleted its transcripts older than 30 days. The 8.8 GB Conductor database is the only copy of the older chats, and Conductor will delete user data in early 2027.
10. In the new IDE, keep repositories and worktrees outside every folder that iCloud can manage, and link new worktrees with relative paths.

## 2. Findings with evidence

### 2.1 Method and limits

- Local data, read-only: folder lists, counts, `du -sh`, `git status` with `GIT_OPTIONAL_LOCKS=0`, and the schema plus row counts of a clone of `conductor.db` in `/tmp`. I deleted the clones. I printed no chat text, no setting values from the database, and no secrets.
- The Conductor skill for agents is not under `~/.claude/plugins`. Conductor loads it from inside its app bundle with `--plugin-dir`. I read its text through the Skill tool only. I opened no file in the bundle.
- Public sources: the Conductor announcement, changelog and docs, the Claude Code docs, and the git manual. URLs are in section 6.
- I did not connect to the home Mac. All host facts are UNVERIFIED.

### 2.2 How he uses Conductor (VERIFIED on the laptop)

Disk:

| Folder | Size | Content |
|---|---|---|
| `~/conductor/workspaces` | 55 GB | 47 repository folders (30 are empty), 207 workspace folders |
| `~/conductor/archived-contexts` | 47 GB | 1,241 context folders of archived workspaces. Some hold `node_modules` |
| `~/conductor/cloud-workspaces` | 1.6 GB | mirrors of 7 repositories for 2 cloud organizations |
| `~/conductor/repos` | 45 MB | 5 small repositories |
| `~/conductor/remote-workspace-sync` | 0 B | 5 folders with `.sync` only |
| `conductor.db` in `~/Library/Application Support/com.conductor.app/` | 8.8 GB | all workspaces, chats and messages |
| `cache.db` in the same folder | 1.6 GB | cache |
| `~/.claude/projects` | 9.2 GB | 277 project folders, 759 `.jsonl` files, the oldest from 11 Oct 2026 |
| `~/.codex/sessions` | 3.4 GB | 3,282 files from July to November: 59 `.jsonl`, 3,223 `.zst` |

Workspace folders against the database:

| Kind of folder | Count |
|---|---|
| Belongs to an open (`ready`) workspace | 52 |
| Belongs only to archived workspaces (leftover) | 102 |
| Has no row in the database | 53 |
| Total | 207 |

Of the 207 folders, 197 have a `.git` pointer file. 10 do not: 4 are empty and 6 hold a few leftover folders.

Database counts:

- 45 repositories, 3 hidden. All remotes are on github.com. 41 have their root under `~/Documents`. 4 are under `~/conductor/repos`. Default branch: `main` 41, `develop` 3.
- 1,262 workspaces since March 2026. 52 are open, 1,210 are archived. He made 200 to 300 new workspaces each month from June to October.
- The 52 open workspaces: 20 in progress, 14 backlog, 13 canceled, 5 done. Two repositories hold 42 of them. The same two hold 1,021 of all 1,262.
- No workspace has a hosting server. He does not use Conductor Cloud now. The mirror folders are from 24 and 25 Oct, so he probably tested it then.
- 3,165 sessions. 1,718 are visible chats: Codex 880, Claude 765, Cursor 44, OpenCode (ACP) 29.
- Visible chats per month, Claude / Codex: Jun 216 / 131, Jul 145 / 178, Aug 32 / 258, Sep 56 / 303, Oct 268 / 7, Nov 35 / 1. Cursor and OpenCode: 0 since October.
- Chats per workspace: mean 1.35, maximum 9. 1,004 of 1,270 workspaces have one chat. For the 52 open workspaces: mean 1.9, maximum 7.
- 115 workspaces used two or more agent types.
- 1,403,621 messages, 13,696 from the user. A session has 443 messages on average, so lazy loading of history is necessary.
- Plan mode: 203 sessions (6%). Fast mode: 130 sessions (4%).
- 556 workspaces (44%) have a stored PR title.
- 1,082 diff comments. 797 came from GitHub and 284 have a bot author. About 280 are his own local comments.
- 30 terminal sessions are open in 24 workspaces.
- Zero rows or zero use: pinned workspaces, notes, descriptions, linked directories, linked workspaces, port forwards, templates, file sync.
- Repository settings: setup script 0, run script 0, archive script 0, custom prompts 0, files-to-copy globs 0, Spotlight testing 0. One repository has a `conductor_config`.

Settings and accounts:

- `~/.conductor/settings.toml` has few values: `claude_code_executable_path` = `~/.local/bin/claude-lb`, default model `gpt-6-sol`, review model `opus-5-5-1m`, Claude effort `max`, Codex thinking `xhigh`, Claude personality `concise`, branch prefix `none`, and 12 OpenCode models.
- Two Claude accounts: `~/.claude` (a) and `~/.claude-b` (b). Account b links `projects`, `plugins`, `settings.json`, `skills`, `memory` and more to account a. Both accounts see the same sessions. This is why a `--resume` on another account can work.
- `claude-lb` picks the account for each new Conductor chat with `CLAUDE_CONFIG_DIR`. An open chat keeps its account.
- `claude-lb` reads the OAuth token from the Keychain, refreshes it, writes it back, and calls `api.anthropic.com/api/oauth/usage`. This conflicts with the brief rule "never extract, store, or proxy OAuth tokens". The new IDE must not carry this part over.

Git state, PARTIAL (106 worktrees checked before 02:17:50):

- 40 dirty. 31 of them have untracked files only.
- 87 have no upstream branch. 2 are ahead of their upstream.
- An earlier count in the conversation found 191 worktrees and 40 dirty. I could not confirm 191.

Conductor's future (VERIFIED, https://www.conductor.build/announcement):

- 13 Nov 2026: "Conductor Cloud workspaces go read-only."
- 20 Nov 2026: "We begin deleting Conductor Cloud user data."
- "Local Conductor will continue to receive new models and critical bug fixes until early 2027."
- "We'll delete all Conductor user data when the app shuts down in early 2027."
- Export: "Settings → Account → Export data". Cloud to Mac: "right-click it and choose Transfer to local".

### 2.3 The two screenshots: each visible element and what it implies

Left sidebar:

| Element | Implied feature |
|---|---|
| Sidebar toggle | Collapsible sidebar |
| Chip "3.45 GB" / "2.93 GB" | Memory meter of the app. It is there because the app is heavy |
| Back and forward arrows | Navigation history across workspaces and chats |
| "Marc Lamy's Mac" with avatar and menu | Switch between the local Mac and cloud organizations |
| Dashboard, Home, Create, Search | Overview page, workspace list page, new workspace, search of workspaces and chats |
| "My workspaces" with groups Done, In review, In progress, Backlog 14, Canceled 13 | Status groups. Collapsed groups show a count |
| Repository icon on each row | Many repositories in one list |
| Git icon on each row (purple merge icon in Done, branch icon in progress, moving dots on the active one) | PR or branch state, and "agent is working" |
| Bold title | Unread state |
| `+4.1k -10` | Added and removed lines against the base branch |
| Pencil icon on some rows | Probably an unsent draft. UNVERIFIED |
| "PRO", help, gear | Plan badge, help, settings |

Center:

| Element | Implied feature |
|---|---|
| `fitfight > bern/conductor-ide-rebuild ...` | Repository and branch in the header, with a workspace menu |
| Folder name and an app button with a menu | "Open in" an external editor. Icons for Cursor, VS Code, Xcode and Antigravity exist in the app data folder |
| Panel toggle | Hide the right panel |
| Tabs "Conductor IDE rebuild", "Event Summary", "Untitled", pencil, "+" | Several chats per workspace, automatic titles, rename, new chat |
| "New chat in /conductor-ide-rebuild." and "Add chat transcripts:" chips | A new chat can take the transcript of another chat as context |
| Assistant text with code chips, lists, "Sources" links | Markdown display with links |
| "56s · 9:31 AM", copy, "..." | Time per turn, copy, message menu (revert to checkpoint is here in Conductor) |
| "1 tool call, 2 messages" | Collapsed groups of tool calls |
| "Thinking", "Read ...", "Agent · Haiku 5.5" rows, "39.9s" | Live thinking, tool rows with a command preview, sub-agent rows, a running timer |
| Short lines at the top right of the chat | Chat outline to jump to a message |
| "Next unread" | Jump to the next chat that needs him |
| Composer text | Multi-line input. A draft stays per chat |
| "Opus 5.5 Extra high" | Model and effort picker per chat |
| Grid icon, ring, "+", microphone, stop, send | Probably skills or commands, context use, attach, dictation, stop, send or queue. The first two are UNVERIFIED |

Right side:

| Element | Implied feature |
|---|---|
| "Working..." | Agent state for the workspace |
| Tabs Artifacts, All files, Changes 0, Checks | Files made by agents, file tree, diff with a count, PR and CI state |
| Three icons at the right | Tree mode, search in files, new file |
| File tree with icons, hidden folders shown | File browser that shows `.context` and other hidden folders |
| Setup, Run, Terminal, "+", "Add action" | Script logs, run actions, terminal tabs, a new terminal, custom actions |
| Prompt `conductor-ide-rebuild git:(bern/conductor-ide-rebuild)` | The terminal uses his zsh setup in the worktree folder |
| Toast "New update available, Fable 5.2, See changes, Restart" | Auto update with release notes |
| "Dictation 00:12, Today 18:56" card | Looks like an outside dictation tool over the window. UNVERIFIED. The owner dictates a lot |

### 2.4 Feature inventory with MoSCoW priority

v0 = the first goal: app on the laptop, engine on the home Mac, several terminals with Local and Home Mac targets.
v1 = the daily driver that replaces Conductor.
M = Must, S = Should, C = Could, W = Will not. A dash means "already done in an earlier phase".

Workspaces and worktrees:

| Feature in Conductor | v0 | v1 | Later | Reason from his use |
|---|---|---|---|---|
| Open an existing repository or worktree folder on the host | M | - | - | v0 needs a folder for each terminal |
| Workspace = one git worktree on its own branch, made from the base branch after `git fetch origin` | C | M | - | 1,262 workspaces in 8 months |
| Automatic folder name, title from the first chat, branch renamed by the agent | W | M | - | He named 40 of 1,262 by hand |
| Sidebar groups by status: in progress, in review, done (derived) and backlog, canceled (manual) | C | M | - | 20 / 14 / 13 / 5 in the 52 open ones |
| `+` and `-` line counts and git state per row | W | S | - | Layout reference in the brief |
| Archive, with the folder removed and `.context` kept | W | M | - | 1,210 of 1,262 are archived |
| Restore from History with the chats | W | S | - | No count available |
| Copy ignored files into a new worktree (`.worktreeinclude`, globs, default `.env*`) | W | M | - | 0 setup scripts and 0 globs: he depends on the `.env*` default |
| Base branch per repository | W | M | - | 3 repositories use `develop` |
| Change target branch, branch prefix | W | C | - | Prefix is `none` |
| Create from an existing branch | W | S | - | No count available |
| Create from a PR | W | C | - | No count available |
| Create from a GitHub or Linear issue | W | W | C | His backlog is in Notion |
| Repository list: add by path, clone from GitHub, icon, hide | S | M | - | 45 repositories, 17 with an icon, 3 hidden |
| Fork a workspace, pins, sections, manual order, notes, descriptions | W | W | C | 0 rows for each |
| Clean leftover folders after archive | W | S | - | 155 of 207 folders are leftovers |

Chats and agents:

| Feature in Conductor | v0 | v1 | Later | Reason from his use |
|---|---|---|---|---|
| Claude Code chat with the official binary | C (in a terminal) | M | - | 765 visible chats, 268 in October |
| Codex chat | C (in a terminal) | M | - | 880 visible chats, the main agent in August and September |
| Cursor agent, OpenCode, OpenRouter models | W | W | C | 73 chats (4%), 0 since October |
| Several chat tabs per workspace, title, rename | W | M | - | 266 workspaces have 2 or more chats |
| Model and effort picker, defaults for new chats | W | M | - | Defaults are `max` and `xhigh` |
| Composer: draft per chat, queue while the agent works, stop | W | M | - | 20 workspaces run in parallel |
| Attachments (paste, images, files) saved under `.context/attachments/` | W | M | - | 59 images, 138 draft folders, mockups are daily work |
| Dictated text in the composer | W | M | - | He dictates. An outside tool already works in any text field |
| Built-in microphone button | W | C | S | Only needed if the outside tool is not enough |
| Permission prompts and agent questions shown in the client | W | M | - | Without them an agent on the host waits with no sign |
| Thinking, tool rows, sub-agent rows, timers, time per turn, copy | W | M | - | Seen in screenshot 2 |
| Collapsed tool groups, chat outline, find in chat | W | S | - | 443 messages per session on average |
| History loads newest first | W | M | - | Same reason |
| Plan mode with approve and feedback | W | S | - | 6% of sessions |
| Fast mode | W | C | - | 4% of sessions |
| Context use indicator, compact | W | S | - | 1M context models are his default |
| "Add chat transcripts" to a new chat | W | S | - | His workaround today. Also useful to move between Claude and Codex (115 workspaces) |
| Review action with a review model | W | S | - | He set a review model and review effort |
| Checkpoints: revert chat and code to a turn | W | C | S | No count available. Claude Code has its own rewind |
| Slash commands, skills, sub-agents of the agent | W | M | - | They come with the binary. Autocomplete is S |
| Chat summaries, hand off a plan to a new chat | W | C | - | No count available |

Review:

| Feature in Conductor | v0 | v1 | Later | Reason from his use |
|---|---|---|---|---|
| Changes tab: diff against the base branch, file list | W | M | - | Core of the review step |
| Per-turn and per-commit diff | W | C | S | No count available |
| Line comments sent to the agent | W | S | - | About 280 local comments |
| GitHub review comments shown, resolve thread | W | S | - | 797 synced comments, 284 from bots |
| Checks tab: git status, PR data, CI checks | W | M | - | 44% of workspaces reach a PR |
| Checks tab: deployments | W | S | - | Web projects deploy on Vercel |
| Checks tab: todos that block a merge | W | C | - | No count available |
| Create PR with a drafted description, editable title | W | M | - | 556 stored PR titles. Only on his click: `AGENTS.md` forbids automatic PRs |
| Merge button, archive after merge | W | S | - | Same rule: only on his click |
| Send failing checks or conflicts to the agent | W | S | - | No count available |
| Edit in the diff, mark as viewed, revert a file | W | C | - | No count available |
| Stacks, PR page | W | W | C | No sign of use |

Terminals and scripts:

| Feature in Conductor | v0 | v1 | Later | Reason from his use |
|---|---|---|---|---|
| Several terminal tabs per workspace, in the worktree folder | M | - | - | 30 open terminals in 24 workspaces |
| Terminal keeps running and replays after a reconnect | M | - | - | Brief: closing the laptop stops nothing |
| The host shell has his login environment (PATH, zsh setup) | M | - | - | Screenshot shows his zsh prompt |
| Agent can read terminal output | W | S | - | Tool `GetTerminalOutput` exists |
| Setup tab, Run tab, actions, "Add action" | W | C | - | 0 scripts in 45 repositories |
| Environment variables for scripts, ten ports per workspace | W | C | - | No script uses them |
| Big terminal mode | W | W | - | 0 rows |

Files and search:

| Feature in Conductor | v0 | v1 | Later | Reason from his use |
|---|---|---|---|---|
| File tree with hidden folders | C | M | - | He opens `.context` and docs |
| Preview: code, Markdown, images | W | M | - | Agents write plans and images |
| Preview: HTML | W | S | - | The app mirror `app.html` is central in `AGENTS.md` |
| Edit and save with a revision check | W | S | - | Decision in the brief. Deep editing goes to Cursor |
| Artifacts tab | W | S | - | On by default since 0.92.0 |
| File links in chat open the file | W | S | - | Seen in the chat rows |
| Search in files | W | S | - | In Conductor since 0.87.0 |
| Search of workspaces and chats | W | S | - | 1,262 workspaces, 3,165 chats |
| Command palette | W | S | - | No count available |

Notifications and unread state:

| Feature in Conductor | v0 | v1 | Later | Reason from his use |
|---|---|---|---|---|
| State per workspace: working, waits for him, done, error | C | M | - | 20 in progress at the same time |
| Unread per chat and workspace, "Next unread" | W | M | - | Same reason |
| macOS notification when an agent stops or asks | W | M | - | He works away from the screen |
| Push to the phone | W | W | M | He works from the phone |
| Sounds | W | W | C | No sign of use |

Settings, repositories, remote, phone:

| Feature in Conductor | v0 | v1 | Later | Reason from his use |
|---|---|---|---|---|
| Path of the agent program per agent | W | M | - | He points Conductor at `claude-lb` |
| Default model, review model, default effort | W | M | - | The only model settings he changed |
| One user settings file and one file per repository | W | S | - | His user file has 13 values |
| Variables for agent processes | W | S | - | 1 shared variable |
| Shortcut editor, themes, fonts | W | C | S | No sign of use |
| Managed settings, enterprise privacy, Bedrock, Vertex | W | W | W | Single user on subscriptions |
| Many repositories in one sidebar | S | M | - | 45 repositories |
| Linked directories, multi-repository workspace | W | W | C | 0 rows |
| Conductor Cloud, sandboxes, preview URLs, cost | W | W | W | 0 hosted workspaces |
| See a dev server of the host in the laptop browser (port forward) | C | S | - | Not used in Conductor, but new with the engine on the host |
| Conductor for iOS and Remote control (browse, read, send, pick model, stop) | W | W | M | Phone first. The protocol must allow it from v0 |
| Switch of machine or organization | W | S | M | Becomes the host switch |

Integrations and shortcuts:

| Feature in Conductor | v0 | v1 | Later | Reason from his use |
|---|---|---|---|---|
| GitHub through `gh` on the host: PR, checks, comments | W | M | - | All 45 remotes are on github.com |
| GitHub Actions and Vercel state | W | S | - | In the Checks tab |
| Linear | W | W | C | Backlog is in Notion |
| MCP servers of the agents | W | M | - | Nothing to build: each agent reads its own config |
| MCP status indicator | W | C | - | No count available |
| Open the workspace in an editor | W | S | - | See 2.5 |
| Links to a workspace or chat | W | C | S | Useful for the phone |
| Shortcuts: new workspace (Cmd Shift N), diff (Cmd Shift D), create PR (Cmd Shift P), list (Cmd /), find in chat (Cmd F), back, forward, next unread | C | M | - | Use the same keys so his habits stay |

Context features:

| Feature in Conductor | v0 | v1 | Later | Reason from his use |
|---|---|---|---|---|
| `.context` folder per workspace, not committed | W | M | - | 104 live and 1,241 archived, 47 GB |
| Attachments stored in `.context/attachments/<id>/` | W | M | - | The two screenshots of this task are there |
| Transcript of another chat as context | W | S | - | See chats table |
| Todos with `@todos` | W | C | - | No count available |
| Notes tab | W | W | - | 0 rows |

### 2.5 The owner's extra wishes (not in Conductor)

| Wish | v0 | v1 | Later | Notes |
|---|---|---|---|---|
| Engine on the home Mac. The laptop and the phone are screens | M | - | - | The base of the product |
| Terminal with a target, Local or Home Mac, shown in the tab | M | - | - | Not in Conductor |
| Exact catch-up after a reconnect | M | - | - | Brief |
| Change the account inside one chat when a limit is reached | W | M | - | Stop the process, start `claude --resume <id>` with another `CLAUDE_CONFIG_DIR`. One small test worked. UNVERIFIED at a real limit |
| Automatic choice of the account with the most room | W | S | - | `claude-lb auto` does this today for new chats |
| Usage view per account | W | S | - | Source without tokens: `rate_limits.five_hour` and `rate_limits.seven_day` in the status line data (VERIFIED in the docs). Limits: no data before the first reply of a session, no weekly limit per model, no data for an idle account |
| Usage view for Codex | W | C | S | Not researched here |
| Custom look with floating cards | C | S | - | v0 only needs a clean base |
| "Open in Cursor" | W | S | - | The code is on the host, so this must open Cursor in SSH remote mode on the host path. UNVERIFIED. Xcode cannot open a remote folder |
| "Run locally" with a sync to the laptop | W | W | C | Brief: optional, later |
| Other hosts: Linux VM, cloud, rented Mac | W | W | M | Path keys are the hard part. See 3.3 |

### 2.6 What Conductor adds to an agent session (VERIFIED on this session)

- Launch flags of `claude` (names only, from `ps`): `--input-format`, `--output-format`, `--session-id` or `--resume`, `--model`, `--effort`, `--thinking`, `--thinking-display`, `--permission-mode`, `--permission-prompt-tool`, `--settings`, `--setting-sources`, `--plugin-dir`, `--disallowedTools`, `--max-turns`, `--chrome`, `--session-mirror`, `--verbose`. There is no `--append-system-prompt` flag.
- A comment in `claude-lb` says that Conductor starts chats with `--output-format stream-json`.
- A skill named `conductor`, loaded with `--plugin-dir`. It tells the agent about settings files, scripts, files to copy, and review rules.
- Five tools from an MCP server named `conductor`: `AskUserQuestion`, `DiffComment`, `GetDiffComments`, `GetTerminalOutput`, `GetWorkspaceDiff`.
- 18 `CONDUCTOR_*` variables. The documented ones are `CONDUCTOR_WORKSPACE_NAME`, `CONDUCTOR_WORKSPACE_ID`, `CONDUCTOR_WORKSPACE_PATH`, `CONDUCTOR_ROOT_PATH`, `CONDUCTOR_DEFAULT_BRANCH`, `CONDUCTOR_PORT`, `CONDUCTOR_IS_LOCAL`.
- Six repository prompts: general, code review, create PR, fix errors, resolve conflicts, rename branch. He uses none.
- An instruction in the first chat to rename the branch (docs).
- The `personality = "concise"` setting.

Priority for the new IDE: the same launch path is a v1 Must. A small skill of its own and its own variables for the workspace path and name are v1 Should. A question tool is v1 Should. The diff and terminal tools are v1 Could.

### 2.7 What the new IDE should NOT copy

Each item has zero or near zero use in his data.

1. Conductor Cloud: sandboxes, preview URLs, sleep and wake, cost, cloud file sync, port forward rules. 0 hosted workspaces, 0 port forwards.
2. Organizations, multiplayer, assignee, watchers, permission levels, API keys, billing.
3. Setup, Run and Archive scripts, actions, run modes, ten ports per workspace, Spotlight testing. 0 scripts in 45 repositories.
4. The six custom prompts per repository. 0 used.
5. Notes, pins, sections, descriptions, linked directories, linked workspaces, templates, fork. 0 rows.
6. Cursor agent, OpenCode, ACP providers, the OpenRouter model list. 4% of chats and 0 since October. Keep the agent interface open for later.
7. Linear and "create from issue". His backlog is in Notion.
8. Routines, Dispatcher, Stacks, the Conductor API, the Conductor CLI.
9. Managed settings, enterprise privacy, Bedrock, Vertex, custom providers.
10. Fast mode, Codex personalities, sounds, font choice, big terminal mode, video player, Wrapped.
11. A full code editor. Preview and small edits are enough because "Open in Cursor" covers the rest.
12. A second copy of each message in an app database. Conductor's database is 8.8 GB for 1.4 million messages. Index the transcript files of the agents instead, and stop their 30-day cleanup.
13. The memory chip. A native app should not need it. A load meter for the host is a better use of that place.
14. The token read in `claude-lb`.

### 2.8 Naming note (low priority)

No trademark, domain or App Store check was done. All five are UNVERIFIED for availability.

| Name | One line |
|---|---|
| Bastion | The place where race engineers watch all cars at the same time |
| Paddock | The area where many teams prepare in parallel |
| Roundhouse | The rail building where many engines stand ready around one turntable |
| Switchyard | The place that routes many trains to the right track |
| Hangar | One always-on home for many machines |

## 3. Options compared, and the migration plan

### 3.1 Options for the move

| Option | Keeps uncommitted files | Keeps unpushed branches | Keeps stash, index, ignored files | Chats can resume | Work | Main risk |
|---|---|---|---|---|---|---|
| A. `rsync` of repository roots and workspace folders to the same absolute paths | Yes | Yes | Yes | Yes, if the session files go to the same paths (UNVERIFIED on the host) | Low | Large copy. The workspace must be idle during the last sync |
| B. `git bundle --all`, then `git worktree add` on the host, then a patch for dirty files | Only with an extra step | Yes | No. `.env*` and `.context` need a separate copy | Yes | High: 52 worktrees to make again | Easy to miss ignored files |
| C. Push all branches to GitHub and clone on the host | No | Yes | No | Yes | Medium | 87 of 106 checked branches have no upstream. A push makes many remote branches. The FitFight repository is public, so unfinished work becomes public |
| D. No move. New work starts on the host. Old work ends in Conductor | Not applicable | Not applicable | Not applicable | No | None | Two tools for weeks. Old chats are lost when Conductor deletes its data |

Recommendation: option A, with the bundle from option B as a backup file for each repository.

### 3.2 Two rules that come from the incident

a. Every Conductor worktree holds an absolute `gitdir` pointer into `~/Documents/Code`, and iCloud can move that folder. The new IDE must keep its repositories and worktrees outside every iCloud-managed folder: not in `~/Documents`, not in `~/Desktop`, not in `~/Library/Mobile Documents`. Use one root of its own, for example `~/<ide>/repos/<repo>` and `~/<ide>/workspaces/<repo>/<name>`. The host engine should refuse or warn on a repository root inside those folders. It should also check that the repository root exists before each agent start, and pause the workspace if it does not.

b. The final place of `Code` is the owner's decision. This plan starts only when `Code` is back at `~/Documents/Code` and `git status` works again in the workspaces. Until then, do not copy anything.

Also for new worktrees: `git worktree add --relative-paths` and the `worktree.useRelativePaths` setting link a worktree with relative paths (VERIFIED in the git manual. The manual warns that older Git versions cannot read such links). With repositories and workspaces under one root, the whole root can then move with no repair.

### 3.3 Why the same paths matter

- Git: the worktree pointer and the back pointer in `<root>/.git/worktrees/<name>/gitdir` are absolute paths.
- Claude Code: session files are in `~/.claude/projects/<key>/`, and the key is the working folder with `/` replaced by `-`, for example `-Users-<user>-conductor-workspaces-fitfight-bern` (VERIFIED on this session). The project memory uses the path of the main repository in the same way.
- The home Mac has the same user name, so `/Users/<user>/...` is equal on both machines. Then nothing needs a rewrite.
- For a later Linux host the home folder is different. Then git needs `git worktree repair`, and the session folders need new keys. Test this before the IDE promises "any host". UNVERIFIED.

### 3.4 Plan

Step 0. Protect the data now (laptop). This step does not depend on the `Code` decision.

1. In Conductor, use Settings → Account → Export data. Do this before 13 Nov.
2. Check the two cloud organizations for workspaces. If one exists, right-click it and choose Transfer to local. The local database shows none.
3. Quit Conductor. Copy `conductor.db`, `conductor.db-wal` and `conductor.db-shm` to a backup folder. It is the only copy of the Claude chats older than 11 Oct.
4. Set `"cleanupPeriodDays"` to a large number in `~/.claude/settings.json`. The default is 30 days (VERIFIED). The file is shared by both accounts.

Step 1. Owner decision on `Code` (rule b). Then check: `git -C ~/conductor/workspaces/<repo>/<name> status` works.

Step 2. Full inventory on the laptop, read-only. For each of the 52 open workspaces, record branch, `HEAD`, dirty state and upstream. Save the list as the reference for the checks in step 6. This completes the PARTIAL scan.

Step 3. Prepare the home Mac.

1. Check free disk with `df -h ~`, and the versions of `git`, `claude`, `codex`, `gh`, Node and Xcode.
2. Turn iCloud "Desktop & Documents Folders" off on the home Mac, and confirm it stays off.
3. Log in on the host: `claude` then `/login` for account a, `CLAUDE_CONFIG_DIR=~/.claude-b claude` then `/login` for account b, `codex login`, `gh auth login`. Do not copy Keychain items, `~/.codex/auth.json`, or the `oauthAccount` part of `~/.claude.json`.
4. Copy the shared Claude setup: `settings.json`, `CLAUDE.md`, `agents`, `skills`, `plugins`, `hooks`. Make account b on the host with the same links.

Step 4. Pilot with one repository and one open workspace.

```
rsync -a -e ssh ~/Documents/Code/<repo>/ <host>:Documents/Code/<repo>/
rsync -a -e ssh ~/conductor/workspaces/<repo>/<name>/ <host>:conductor/workspaces/<repo>/<name>/
rsync -a -e ssh ~/.claude/projects/-Users-<user>-conductor-workspaces-<repo>-<name>/ \
      <host>:.claude/projects/-Users-<user>-conductor-workspaces-<repo>-<name>/
git -C ~/Documents/Code/<repo> bundle create ~/migration/<repo>.bundle --all
git bundle verify ~/migration/<repo>.bundle
```

Note: `/usr/bin/rsync` on macOS 26.6 is `openrsync` (protocol 29, VERIFIED). Use basic flags only. If a flag fails, use `tar -cf - <dir> | ssh <host> 'tar -xpf - -C <parent>'` for the first copy.

Step 5. Move the rest in this order.

1. The two main repositories and their 42 open workspaces.
2. The other 10 open workspaces and their repositories.
3. All of `~/.claude/projects` (9.2 GB) and `~/.codex/sessions` (3.4 GB).
4. Later, or never: the 155 leftover folders and `~/conductor/archived-contexts` (47 GB). They can stay on the laptop as an archive.

Step 6. Checks after each copy.

| Check | Command on both machines | Pass when |
|---|---|---|
| Repository is complete | `git -C <root> fsck --no-dangling` | No error |
| Same branches | `git -C <root> for-each-ref --format='%(refname) %(objectname)' \| shasum` | Same sum |
| Worktrees are linked | `git -C <root> worktree list --porcelain` | Same list, no `prunable` line |
| Same working state | `git -C <workspace> status --porcelain=v2 --branch \| shasum` | Same sum |
| Same stashes | `git -C <root> stash list \| wc -l` | Same count |
| No file is missing | `rsync -a -n -v` again | No file in the list |
| Claude chat resumes | `claude --resume <session-id>` in the workspace folder on the host | The history shows and a new message works |
| Codex chat resumes | `codex resume <session-id>` on the host | Same. UNVERIFIED for `.zst` files |

Step 7. Use both apps side by side.

- Conductor stays on the laptop and uses the laptop copy. The new client on the laptop only talks to the host. They do not share files.
- Rule: one workspace has one owner. To hand a workspace over: stop its agents in Conductor, sync one last time, run the checks, then archive it in Conductor or mark it in its title. Do not continue the same chat on both machines, because the two transcripts then split.
- Both apps use the same subscriptions, so their usage adds up.
- New work starts in the new IDE. Conductor is only for the workspaces that are not yet handed over.

Step 8. Import into the new IDE (v1). Rebuild the sidebar from the export of step 0: title, status, branch, folder, and the session id of each chat. For migrated workspaces, the IDE should adopt the folder in place at `~/conductor/workspaces/...` on the host. New workspaces go to the IDE's own root (rule a).

Step 9. Later, when all of the above is stable: move the migrated repositories on the host out of `~/Documents` to the IDE's root and run `git worktree repair` once.

Size of the move: the 52 open folders are about a quarter of the 207 folders in 55 GB. The exact size and the size of the repository roots are not measured.

## 4. Risks and unknowns

| Risk or unknown | Why it matters | How to close it |
|---|---|---|
| Place of `Code` and the iCloud setting are not decided | Nothing can move before this | Owner decision, then step 1 |
| Git scan is PARTIAL (106 worktrees) | Dirty and unpushed counts for the 52 open workspaces are not known | Step 2 |
| The home Mac was not checked | Free disk, tools, logins and its iCloud setting are unknown | Step 3 |
| Resume of a copied Claude session on another machine | The whole chat move depends on it | Pilot in step 4 |
| Resume of Codex sessions stored as `.zst` | 3,223 of 3,282 Codex files | Pilot in step 4 |
| Account change inside a chat at a real limit | Only one small test exists | Prototype 3 |
| Usage view without tokens | No weekly limit per model in the status line data. No data for an idle account | Prototype 4 |
| Format of the Conductor export | The import in step 8 depends on it | Run the export and read it |
| Conductor "will delete all user data" in early 2027 | It is not clear if local files are included | Keep the backup of step 0 |
| `openrsync` flags | Some rsync 3 flags do not exist | Use basic flags or `tar` over SSH |
| Old chats exist only in `conductor.db` | Claude deleted transcripts older than 30 days | Step 0, items 3 and 4 |
| "Open in Cursor" on a host path | Depends on Cursor's SSH remote mode | Short test |
| Xcode work on the laptop | Xcode cannot open a remote folder | Needs the later "run locally" sync or builds on the host |
| Path keys on a future Linux host | Git pointers and session keys change | Test `git worktree repair` and a key rename on a VM |
| Use of checkpoints, todos, queue and steer | The database has no clear count for them | Ask the owner |
| The pencil icon and two composer icons in the screenshots | Their meaning is a guess | Ask the owner |

## 5. What to prototype first

1. v0 spike: the host engine, the client, two terminals (one Local, one Home Mac). Close the laptop for an hour, open it, and check the replay. Then run `claude` in the host terminal.
2. One-workspace move (step 4): one repository, one open workspace, its Claude and Codex session files. Run all checks of step 6.
3. Account change in one chat: start a session on account a, stop it, run `CLAUDE_CONFIG_DIR=~/.claude-b claude --resume <id>` with the same stream-json flags, and send a message. Repeat at a real limit.
4. Usage without tokens: set a `statusLine` command for the sessions that the engine starts, save its JSON, and show `rate_limits` per account.
5. Chat display from stream-json for Claude and the matching mode for Codex, on one long session, with history loaded newest first.
6. Read the Conductor export and build the sidebar list with the five status groups and the chat titles.

## 6. Sources

Local, VERIFIED today:

- `~/conductor/` folder lists, counts and `du -sh`.
- `~/.conductor/settings.toml`.
- Schema and row counts of `~/Library/Application Support/com.conductor.app/conductor.db`, from a read-only clone in `/tmp`.
- `~/.local/bin/claude-lb`.
- `~/.claude/projects`, `~/.claude-b`, `~/.codex/sessions`: counts and dates only.
- `ps` flag names of the running `claude` processes, and the `CONDUCTOR_*` variable names of this session.
- The two screenshots in `.context/attachments/`.
- `AGENTS.md` of the workspace.
- The Conductor skill text for agents, through the Skill tool.
- `/usr/bin/log show` and `stat` for the incident.
- Tool versions on the laptop: git 2.54.0 (Apple Git-157), openrsync (protocol 29), OpenSSH 10.3p1, Claude Code 2.1.306, codex-cli 0.153.4, macOS 26.6.2.

Web, VERIFIED today:

- Conductor announcement: https://www.conductor.build/announcement
- Conductor changelog: https://www.conductor.build/changelog
- Remote control, 0.92.0: https://www.conductor.build/changelog/0.92.0-remote-control
- Conductor for iOS, 0.90.0: https://www.conductor.build/changelog/0.90.0-conductor-for-ios
- Workspaces and branches: https://www.conductor.build/docs/concepts/workspaces-and-branches
- Workflow: https://www.conductor.build/docs/concepts/workflow
- Review and merge: https://www.conductor.build/docs/guides/review-and-merge
- Checks: https://www.conductor.build/docs/reference/checks
- Diff viewer: https://www.conductor.build/docs/reference/diff-viewer
- Checkpoints: https://www.conductor.build/docs/reference/checkpoints
- Todos: https://www.conductor.build/docs/reference/todos
- MCP: https://www.conductor.build/docs/reference/mcp
- Agent behavior: https://www.conductor.build/docs/reference/agent-behavior
- Settings: https://www.conductor.build/docs/reference/settings and https://www.conductor.build/docs/reference/settings/reference
- Keyboard shortcuts: https://www.conductor.build/docs/reference/keyboard-shortcuts
- Claude Code status line data (`rate_limits`): https://code.claude.com/docs/en/statusline
- Claude Code transcript retention (30 days, `cleanupPeriodDays`): https://code.claude.com/docs/en/data-usage
- Claude Code settings and `CLAUDE_CONFIG_DIR`: https://code.claude.com/docs/en/settings
- git worktree manual (`repair`, `--relative-paths`): https://git-scm.com/docs/git-worktree

Web, UNVERIFIED (secondary sources only):

- Layout of Codex session files and `codex resume`: third-party articles, no official page found.
- Press on the acquisition: https://techcrunch.com/2026/11/04/meta-acquires-ai-coding-startup-conductor/ and https://www.infoworld.com/article/4245065/meta-acquires-conductor-as-ai-coding-shifts-toward-multi-agent-development.html (found by search, not opened).
