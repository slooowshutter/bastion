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

## 3. A devices page, any Mac as the server, and "set up this Mac"

Asked by the owner on 11 Nov, in his words:

> One thing that we should add also, I'm just writing this transcription, but we should have like the app running on like multiple computers maybe, and then we can see all the computers in the settings that are currently online on the same network, on the same thing, and then we can, for example, let's say I have the 14-inch at home, the local, the, the, the remote computer, computer that is down, and I want to use my phone to continue doing a thing, but I don't have my server on the 14-inch, well, I could just leave my 16-inch open for a couple hours, and then I could be able, I should be able to make it the server. Oh, fuck. I should be able to make it the server just with like the push of a button, and then when I see all the files, all the things that are connected yeah, in the setting you can see all the computer are connected and what their status, are they the server, who is the server, who is listening. The server is the one who emits, of course. And then the one maybe also like it would be nice to have like a button like synchronize CLI something. and then this button like synchronize CLI, so that for this ID, for example, it would need to, it would work, because otherwise like, you know, computer might not have the CLI and all the tool installed and everything. and so, since it doesn't have all the tools they, they need to make the execution, maybe like the other server, like the, the current server, should be able to copy and export all the login, all the tokens and all this thing, maybe as a script.

**What the design has already.** Every Mac of the owner runs the engine. A Mac is a server (a "host") when its engine also listens to his other devices. A screen can connect to several servers (ARCHITECTURE.md sections 1 and 19).

### 3.1 The devices page

One page in the settings. One row for each device of the owner that runs the engine.

| Column | Content |
|---|---|
| Name and kind | "14-inch", "16-inch", "work Air", the phone |
| Online | Yes or no, and since when |
| Role | Server (it holds workspaces and other devices can use it) or screen only |
| Used by | Which organization has it as its server |
| Work on it | The count of its workspaces and of its running agents |
| Connected now | Which devices look at it |
| Ready as a server | Yes or no: its tools and its logins (3.3) |
| Engine | Its version, and "update" if it is behind |

### 3.2 "Make this Mac a server"

- One button. The engine of that Mac starts to listen to the owner's other devices. The phone and the other Macs can then start and continue work on it.
- It takes seconds. It needs no install, because the engine is on every Mac already.
- The Mac must stay awake. The page says so.

**The limit.** A server holds only its own workspaces. When the 14-inch is down, its workspaces, its chats and its uncommitted work are on the 14-inch. The 16-inch as a server can start new workspaces from GitHub. It can continue a workspace of the 14-inch only if a copy arrived before the 14-inch went down.

**Proposal: a standby copy.** The main server sends each checkpoint and each chat file to one other Mac of the owner, while both are online. Only the changes travel. Then "Continue here" works on the 16-inch when the 14-inch is down.

- One rule stays: a workspace runs on one machine at a time (ARCHITECTURE.md section 22.10). After "Continue here", the 16-inch owns the workspace.
- When the 14-inch comes back, it stops the agents of that workspace and keeps its own last state as a checkpoint that the owner can look at. It does not continue by itself.
- This needs a design. It belongs to part 8, with the move of a workspace.

### 3.3 "Set up this Mac" (the owner's "synchronize CLI")

The goal: a Mac that becomes a server has what the agents need.

| What | How | Status |
|---|---|---|
| Tools: `claude`, `codex`, `opencode`, `gh`, `git`, Node, pnpm and the others | The page compares the Mac with the current server and installs what is missing, with one click | Proposed |
| Settings with no secret: agent settings, skills, plugins, the MCP list, git settings | Copied from the current server | Proposed |
| The `.env` files of a project | They travel with a workspace already (the copy list) | In the plan |
| Logins and tokens | Not copied. See below | The assistant advises against a copy |

**Why no copy of logins and tokens.**

1. The Claude and ChatGPT logins: the rule of this product is that it never reads or copies them (PLAN.md section 6). A copy to another machine is the pattern that Anthropic closes accounts for.
2. One script with every token is one file that opens everything. It ends in a shell history, a log or a backup.
3. Several logins are bound to the Keychain of one Mac. A copy does not work, or looks like a theft to the vendor.

**What the page does in its place.** A login list for each Mac: one row for each tool, "logged in" or "not", from the tool's own status command. One click opens the vendor's own login in a terminal on that Mac. It takes a few minutes, one time for each Mac. The owner does it before he needs the Mac, and "Ready as a server" then says yes.

## 4. An own model address for Codex and for Claude Code

Asked by the owner on 11 Nov, in his words:

> Et en also what about if someone wants to use the openAI compatible endpoint with Codex or with Claude Code? Can they change that also? put this in the to-do MD

PLAN.md has this for OpenCode only (part 5). The question is the same setting for the two other agents.

| Agent | An OpenAI-compatible address | How | Checked |
|---|---|---|---|
| OpenCode | Yes | A provider in its settings | In the plan, part 5 |
| Codex | Yes | A custom provider in its settings: a name, a base address, a key and the wire format | Seen on the laptop on 11 Nov: the owner's own Codex settings hold such a provider for OpenRouter, with the format `responses`. Not checked: if Codex 0.153 still takes an address that speaks only the older "chat" format |
| Claude Code | Not directly. It speaks Anthropic's format, not OpenAI's | It can use another address that speaks Anthropic's format. Some model providers offer one. An address that speaks only OpenAI's format needs a translator between the two | From the documentation of Claude Code. Not tested here |

**Proposal.**

- Each agent entry in the settings gets "Model address": the vendor with the owner's login (the default), or an own address with its key, its model names and its format.
- The app writes it in the way of each agent: a provider in the settings of Codex and of OpenCode, and the address variables of Claude Code.
- A chat shows which address it uses. The usage table already has a column for the account or the name of the key (ARCHITECTURE.md section 21).
- A key of an own address is an API key. The engine keeps it in the protected store of part 4. It is not a subscription login.
- No translator in the first version. For Claude Code, the owner gives an address that speaks Anthropic's format. A translator inside the engine is possible later, for API keys only. A subscription login never goes through it (PLAN.md section 6).

**Two limits to tell the user.**

- Claude Code and Codex are made for their own models. Another model can use their tools badly.
- With an own address, the agent uses the key of that address. The subscription is not used and its limits do not count.

**Where it goes:** part 5, beside the OpenAI-compatible address of OpenCode.

### 4.1 Any endpoint and any model, on any agent, at the same time

The owner's answer of 11 Nov, in his words:

> what is a model address? Yeah, we should be able to change any model  of any, if we can any endpoint and any model of any partner at the same time. You know what I mean?

"Model address" in this section means the endpoint: the web address that an agent sends its requests to, for example the one of OpenRouter. From here on this file says "endpoint".

**What he wants.** Every agent can use every endpoint and every model, and several of them at the same time. Example: one chat with Claude Code on Opus through his subscription, a second chat with Claude Code on a DeepSeek model through OpenRouter, and a third with Codex on a model of another provider.

**Design.**

- The settings hold a list of endpoints. An endpoint is a name, an address, a key and the format that it speaks. The owner adds one a single time. This is the same idea as the tool hub for MCP servers.
- Each agent can use each endpoint whose format it speaks.
- The model picker under the text box shows every model of every endpoint that the agent of the chat can use, grouped by endpoint. The choice is for one chat, so two chats can use two endpoints at the same time.
- The usage table tags each turn with its endpoint and its model.

**Which agent speaks which format.**

| Agent | Speaks | Reaches with no extra part |
|---|---|---|
| OpenCode | Many formats | Almost every endpoint |
| Codex | OpenAI's "responses" format | OpenAI, OpenRouter (seen in the owner's settings) and other endpoints with that format |
| Claude Code | Anthropic's format | Anthropic, and endpoints that offer Anthropic's format |

**To reach "any endpoint on any agent", two steps.**

1. **First: OpenRouter as the bridge.** OpenRouter has almost every model of every provider behind one key. It speaks the format of Codex. If it also offers Anthropic's format for Claude Code, all three agents reach every model with no translator of ours. This last point is not checked.
2. **Then: a translator in the engine**, for an endpoint that speaks only the plain OpenAI "chat" format, for example a model that the owner hosts himself. It is for API keys only. A subscription login never goes through it.

**Limit to tell the user.** A model that is not made for an agent can use that agent's tools badly. The picker can mark such a pair as "not tested".

## 5. Still to do for this list

- The settings window of Conductor has more than its reference. To list it, the owner sends a screenshot of each settings tab, or allows the assistant to read the window (this opens the settings over his chat for a moment).
- Check each "Add" above against the parts of PLAN.md, and give each one a part.
