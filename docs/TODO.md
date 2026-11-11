# To do: ideas that are not in the plan yet

Date: 11 Nov 2026. Each idea stays here until the owner puts it in a part of PLAN.md. Nothing here is designed in ARCHITECTURE.md yet, and no review agent checked this file.

## 1. An MCP page in the settings

Asked by the owner on 11 Nov (notes, note 24).

**What it is.** One page in the settings: a table of every MCP server that the owner has, and for each one, on which agents and editors it is on.

| Part | Content |
|---|---|
| Rows | One for each MCP server: its name, its kind (a local command or a remote address), its state (connected, needs a login, failed, with the last error) and its count of tools |
| Columns | One for each agent and editor on the host: Claude Code (one column for each account folder), Codex, OpenCode, and the editors that the engine finds, for example Cursor and VS Code |
| Cells | On, off, or not possible (the agent cannot use that kind of server) |
| A server that is on everywhere | The row shows one single block, "On everywhere", in place of one mark for each column |
| A server that is on for some | The row shows a mark in each column, so the gaps are visible |

**Where the rows come from.**

1. The tool hub of part 4. A server that the owner added to the hub is on for every agent, unless he turns it off for one.
2. The MCP settings of each agent and editor, read only. This shows what exists today, before anything moves to the hub. The exact files of each agent are not checked yet.

**Actions.**

- Turn a server on or off for one agent.
- "Move to the hub" for a server that only one agent has. It is then on everywhere, and the owner logs in one time.
- "Log in" for a server that needs it, and "Try again" for one that failed.

**Rules.**

- The page shows names and addresses only. It never shows a token, a header or the value of an environment variable.
- MCP servers belong to a host, because the agents run there. The page has the same machine chip as a workspace.
- It needs the tool hub (part 4). A read-only version of the table is possible before that.

## 2. Settings: what Conductor has, and what we want

Asked by the owner on 11 Nov (notes, note 24). The goal is a settings screen with the same reach. Nothing is copied: no text, no name and no file format.

**Sources.** Conductor's public settings reference, read on 11 Nov 2026 (5 pages under `conductor.build/docs/reference/settings`), and the names in the owner's own settings file. The descriptions below are in this project's words.

**The list is not complete.** The owner's file holds three settings that the reference does not list (marked "not in the reference" below). So the app has settings that only its settings window shows. The reference marks no setting as experimental. A list of the settings window itself is still to do (section 3).

"You use it" means that the owner's settings file sets it today.

### Scripts and actions

| Conductor setting | What it does | You use it | In Pitwall today | Proposal |
|---|---|---|---|---|
| Setup script | Runs when a workspace is created | No | Yes: the setup command of a project (B9) | Done |
| Archive script | Runs before a workspace is archived | No | No | Add: one archive command for each project. Small |
| Run actions: a command, arguments, a folder, an icon, a default, hidden or not, local or cloud | Named commands behind a Run button | No | No. PLAN.md leaves them out, because your data shows zero use | Later, only if you miss a Run button |
| Run mode | One run at a time, or several | No | No | With the Run button |

### Workspace behavior

| Conductor setting | What it does | You use it | In Pitwall today | Proposal |
|---|---|---|---|---|
| Files to copy, and a `.worktreeinclude` file | Which ignored files a new workspace gets | No | Yes: the copy list of a project, default `.env*` (B8) | Add: read `.worktreeinclude` when the project has one |
| Preview addresses | Named links that open from the terminal panel | No | Partly: a link for each listening port (B10) | Add: named links for a project. Small |
| Environment variables, for all agents or only for local ones | Variables that every agent of the project gets | No | No. Only the four `PITWALL_` variables and the `.env` files | Add: variables for a project and for an organization |
| "Spotlight" testing | Runs a project that must run from its main folder | No | No | Not needed: everything runs on the host |
| Enterprise data privacy | A privacy mode for companies | No | No | Not needed for one user |

### Prompts

| Conductor setting | What it does | You use it | In Pitwall today | Proposal |
|---|---|---|---|---|
| General prompt | A text added to every chat of the project | No | Partly: the start instruction of section 22.3 has fixed content | Add: one own text for each project, added to the start instruction |
| Prompts for code review, create PR, fix errors, resolve conflicts | The text behind each action button | No | Partly: the rebase button has one fixed text (B5) | Add: the text of each action can be changed for a project |
| Prompt for the branch name | How an LLM names the branch | No | No, by your decision: a random city and no LLM (B6) | Not needed |

### Agents and model addresses

| Conductor setting | What it does | You use it | In Pitwall today | Proposal |
|---|---|---|---|---|
| Path of the Claude Code program | Which `claude` runs | Yes: your `claude-lb` script | Yes: the command of an agent entry (ARCHITECTURE.md section 19). The account order replaces the script | Done |
| Path of the Codex program | Which `codex` runs | No | Yes, the same way | Done |
| Provider behind Claude and behind Codex, Bedrock region, Vertex project | A cloud provider in place of the vendor | No | Partly: the model address is a setting of the agent (part 5) | Later, only if you use Bedrock or Vertex |
| SSH key for cloud workspaces | The key of a cloud machine | No | Partly: one SSH key for each organization (section 22.7) | Done |

### Git

| Conductor setting | What it does | You use it | In Pitwall today | Proposal |
|---|---|---|---|---|
| Branch prefix, and its kind | A prefix for new branches | Yes: "none" | Yes: no prefix by default, one can be set for a team (B6) | Done |
| Delete the branch at archive | Removes the branch with the workspace | No | No. Archive keeps the branch (B13) | Add as a setting, off by default, and only for a merged local branch |
| Archive when the PR merges | Archives the workspace by itself | No | No | Add. You archived 1,210 of 1,262 workspaces by hand |
| Set the upstream at the first push | Makes `git push` work with no extra step | No | Yes, always | Done |

### Models and chats

| Conductor setting | What it does | You use it | In Pitwall today | Proposal |
|---|---|---|---|---|
| Default model | The model of a new chat | Yes | Yes: the picker remembers the last one | Add: a default for each organization |
| Review model | The model of the review action | Yes | No | Add, with the review action of part 6 |
| Default effort for Claude Code, default thinking for Codex | How hard a new chat thinks | Yes: "max" and "xhigh" | Partly: the picker under the text box | Add: a default for each agent |
| Review effort for Claude Code, review thinking for Codex | The same, for the review action | Yes | No | Add, with the review action |
| Plan mode by default | A new chat starts in plan mode | Set to off | No | Add |
| Fast mode by default | A new chat starts in fast mode | Set to off | No | Add, for agents that have it |
| Fast mode for reviews (not in the reference) | The same, for the review action | Set to off | No | With the review action |
| Personality, for Claude Code (not in the reference) and for Codex | The tone of the answers | Yes: "concise" for Claude Code | No | Add: it is an option that the app passes to the agent |
| Visible models for each provider (not in the reference) | Which models the picker lists | Yes, for OpenCode | No | Add: hide and show models in the picker |
| Tool approvals on or off, and the approval policy of Codex | If the agent asks before it runs a tool | No | Yes: permission prompts as buttons (part 3) | Add: a default approval mode for each agent |

### Managed settings

| Conductor setting | What it does | You use it | In Pitwall today | Proposal |
|---|---|---|---|---|
| A settings file that a company controls, with its own environment variables | Company rules above the user's settings | No | No | Not needed for one user |

### Where settings live

Conductor reads four files, from strongest to weakest: a company file, a private file in the project, a shared file in the project that is committed, and a user file.

Pitwall today: the engine keeps the settings of a project in its database, and the app edits them. Nothing is in the repository.

**Open question for the owner:** should a project also have a settings file that is committed, so its setup command, copy list and shared folders travel with the code to another host and to another person? Proposal: yes, one file in the project, and the app edits it. A private setting stays in the engine.

## 3. Still to do for this list

- The settings window of Conductor has more than its reference. To list it, the owner sends a screenshot of each settings tab, or allows the assistant to read the window (this opens the settings over his chat for a moment).
- Check each "Add" above against the parts of PLAN.md, and give each one a part.
