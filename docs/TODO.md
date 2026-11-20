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
| Prompts for code review, create PR, fix errors, resolve conflicts | The text behind each action button | No | Partly: the rebase button has one fixed text (B5) | Add: the text of each action can be changed for a project. Designed in section 28 |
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

### Settings that Conductor does not have

Pitwall's own settings. More rows come here as the owner asks for them.

| Setting | What it does | Choices | Default | In Pitwall today |
|---|---|---|---|---|
| Keep this Mac awake (note 51) | Stops the Mac from going to sleep by itself, so the phone and the other Macs can reach it while the owner is away | **Off:** the Mac sleeps when macOS decides. **While work runs:** awake while an agent, a terminal command or a habit runs. **Always:** awake all the time | While work runs | No. The code has no power assertion (checked 12 Nov, 3.5) |
| Agents (note 52) | One page for each agent: the settings of Claude Code, Codex and OpenCode, changed from Pitwall, written into the agent's own file | The agent's own settings | The agent's own defaults | No. Section 22 |
| Continue at the reset (note 53) | A chat that stops at a usage limit, with no other account that has usage, waits for the reset and then continues by itself | **On** or **Off**, and a longest wait: 5 hours, 24 hours or any | On, any | No. Section 23 |

**The Mac still locks.** The line under the setting says: "Your screen still turns off and locks as usual. Only sleep is stopped, so your phone can reach this Mac while it is locked." A locked Mac keeps every program, the network and the logins running. Only sleep cuts the phone off, and the phone cannot wake a Mac that sleeps: Tailscale traffic does not wake it, and "Wake for network access" works only on the same home network, with an Apple TV or a HomePod.

**How.** The engine starts `/usr/bin/caffeinate -i -w <engine pid>` when the setting asks for it, and stops it when not. `-i` stops idle sleep only, so the screen still turns off and locks. `-w` ends it with the engine, so a crash never leaves the Mac awake for good. Never `-d` (keep the screen on): it would also stop the auto lock.

**Limits, said under the setting.**
- Closing the lid puts a MacBook to sleep, whatever the setting. Closed works only with power and an external display.
- Apple menu → Sleep still puts the Mac to sleep.
- On battery, "Always" empties the battery. The phone gets the notice of 3.5 (point 3) under 15%, and macOS sleeps by itself when the battery is almost empty.

**Where it shows.**
- Settings, on the page of this Mac. Each Mac has its own value, because each Mac sleeps on its own. The devices page (3.1) shows it in the row of each Mac.
- The menu bar item of 3.5 (point 2) is a shortcut to the same setting.

**Today, with no code.** On a MacBook plugged in: System Settings → Battery → Options → "Prevent automatic sleeping on power adapter when the display is off". This does what "Always" does on power, and the screen still locks.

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
| Can run work | Yes for a Mac. "Screen only" for an iPhone or iPad, always. When a Mac cannot run work now, the reason: "asleep since 12:40", "lid closed", "battery 9%" |
| Role | Server (it holds workspaces and other devices can use it) or screen only |
| Used by | Which organization has it as its server |
| Work on it | The count of its workspaces and of its running agents |
| Connected now | Which devices look at it |
| Ready as a server | Yes or no: its tools and its logins (3.3) |
| Engine | Its version, and "update" if it is behind |

**Every device, the phone too (note 48).** The list has every device signed in to Pitwall, not only the Macs, so the owner sees at one glance what is connected and can remove a device. A phone is a computer, but it never holds workspaces: it is a screen for a Mac.

A macOS guest for computer use, or a remote sandbox, is a later idea (3.6). It is not a device row yet. Idea only, not started.
A Linux computer is a later idea (3.7): the persistent VM that Grok Bot keeps. Idea only, not started.
A user dashboard of the owner's feedback and of grocery suggestions is a later idea (section 40). The devices page stays the list of Macs and phones. Idea only, not started.

The owner asked to see "everything that is connected on the network, the account, whatever". So the page shows three groups, each from one source:

| Group | Source | What it shows |
|---|---|---|
| Your devices | The account: every device signed in to Pitwall | Macs and phones, with "Can run work" |
| On your Tailscale, no Pitwall yet | `tailscale status` | The owner's other devices, with "Install on this Mac" for a Mac |
| On this Wi-Fi | Bonjour, the way Macs find printers | A Mac on the same network that runs Pitwall but is not signed in to this account yet, with "Add" |

Nothing else on the network is scanned.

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

### 3.4 Every macOS permission, asked one time at setup

Asked by the owner on 12 Nov, in his words:

> It would be nice if when we installed the by default on the remote computer we ask all those authorization beforehand you know what I mean?

**Why.** On 12 Nov the first clone on the 14 hung with nothing on screen. macOS was asking on the screen of the 14 if `pitwalld` may read the Documents folder, and nobody was there to see it. The owner found it only because the planning conversation looked on the 14.

**What it is.** The install of the engine on a Mac, and the first start of the app, end with one screen: "Set up this Mac". It asks for each permission on purpose, one after the other, while the person sits at that Mac. Each row shows granted or not, and a button that makes macOS ask.

| Permission | Who needs it | How the setup makes macOS ask |
|---|---|---|
| The projects folder (Documents, Desktop or Downloads) | The engine | It reads the folder one time |
| Background items | The engine and its Keeper | It installs its two background jobs |
| The Keychain | The app, for the key of each host | It stores and reads one test item |
| Notifications | The app (part 6) | It asks at setup, not at the first notice |
| Screen Sharing | The button for the iOS Simulator | A link to the system setting |
| Remote Login | The deploy over SSH | A link to the system setting |

**Checks on the same screen, with no macOS question:** Tailscale connected and its key expiry, iCloud "Desktop & Documents" off, the tools (`claude`, `codex`, `gh`, `git`), and each login (3.3).

**A Mac with nobody in front of it.** A macOS question shows only on the screen of that Mac. So the setup of a remote Mac runs while the owner is at it or in Screen Sharing. If a permission is missing later, the app on the other Mac says which one and on which Mac, with a button that opens Screen Sharing. It never waits in silence.

**Two rules.**

- The engine asks for nothing in the middle of work. A command that needs a missing permission fails at once with the name of the permission.
- The app never clicks a macOS question by itself.

**What was not a permission.** The app could not reach the 14 on 12 Nov because of App Transport Security, a setting inside the app. It is fixed in the code and no user will meet it. "Local Network" was not the cause.

### 3.5 One Mac only, and the phone while away (note 48)

Asked by the owner on 12 Nov, note 48 in `notes/2026-11-12-owner-notes.md`, in the owner's words:

> Hello, just clarification question. Two things: first of all just to clarify, if for example someone doesn't have a Mac at home, they just don't have a Mac, they just have one computer, like  90% of the people. Can they still leave it on at work while they go lunch? Or at home when they go out or something? And then from their phone they can do it, use it similar to my case. Because in my case I have the fortune and I will use the   to the 16  and my phone. But anyone can just have directly can just directly have this, right? That I just want to make sure of this. We should have like a list of all the computers, all the computers that are connected even the iPhone. Or you can see everything that is connected on the, I don't know, the network, the account, whatever, whatever thing. And then but then we need to see which computer because an iPhone is a computer but it's just not available to run it. Of course. So I just want to make sure of that.

**Yes, and the plan has it already.** "One computer is enough. A person with no Mac at home uses Local as the host" (PLAN.md part 2, ARCHITECTURE.md "Hosts"). The one Mac is the host. The phone reaches it the same way as it reaches the home Mac. The only difference: the Mac in front of the person must stay awake while the person is away.

| Situation | Does the phone work? | What the person does |
|---|---|---|
| Lid open, on power, screen off or locked | Yes | Nothing, with the proposal below |
| Lid open, on battery | Yes, until the battery is low | Plug in for a long run |
| Lid closed | No. A MacBook sleeps when its lid closes | Keep the lid open. Closed works only with power and an external display (ARCHITECTURE.md, the home Mac) |
| The Mac sleeps or is off | No | The phone says "Your Mac is asleep since 12:40". Work goes on when it wakes. A turn that ran at that moment can stop with an error, and the chat offers "Retry" |
| At work over lunch, the phone on mobile data | Yes, through Tailscale | Tailscale goes through its own relays when a work network blocks a direct link. An employer can forbid Tailscale or personal tools on a work laptop |
| At home, the person goes out | Yes, through Tailscale | The same as at work: lid open, plugged in. The home Wi-Fi needs no setting |

**Proposed.**

1. While an agent, a terminal command or a habit runs, the engine stops idle sleep, as `caffeinate -i` does. When nothing runs, the Mac sleeps as usual. The code has no such thing yet (checked 12 Nov: no power assertion in `engine/` or `apple/`).
2. A menu bar item "Keep this Mac awake while I'm away": a shortcut to the setting "Keep this Mac awake" (section 2, "Settings that Conductor does not have"). Once a phone is paired, the app proposes "Always" with one button.
3. A notice on the phone when the Mac's battery falls under 15%, and when the Mac goes to sleep with work still running.
4. The setup screen (3.4) says it in one line for a person with one Mac: "Leave the lid open and plug in when you leave."

**Not covered: Windows.** The app is Swift, for the Mac only. The engine builds for Linux. A person whose one computer is a Windows PC cannot use Pitwall today. To decide later, with part 8.

**Every point of note 48, and where it is.**

| The owner asked | Where |
|---|---|
| A person with one computer, no Mac at home, "like 90% of the people" | 3.5, "Yes". Windows is the gap, above |
| Leave it on at work while at lunch | 3.5, the table |
| Leave it on at home while out | 3.5, the table |
| Use it from the phone, the same as the owner with the 14, the 16 and the phone | 3.5, "Yes": the one Mac is the host |
| "Anyone can just directly have this, right?" | 3.5, "Yes", with the limits in the table |
| A list of every computer that is connected, the iPhone too | 3.1, "Every device, the phone too" |
| See what is connected on the network and on the account | 3.1, the three groups: account, Tailscale, Wi-Fi |
| See which device can run work, because an iPhone cannot | 3.1, the column "Can run work" |

### 3.6 Computer use in a macOS guest, or a remote sandbox (15 Nov)

Asked by the owner on 15 Nov. Idea only, no build. Not started. The source is two posts he shared. Nothing below adds a feature, a licence or a price that those posts do not state.

**Sources.**

- @mdlahfir (Lahfir), 13 Nov 2026: https://x.com/mdlahfir/status/2121383886773264890
- The post it quotes, same author, 31 Oct 2026: https://x.com/mdlahfir/status/2116645005913915900

The 13 Nov post, in his words:

> New in agent-desktop - sandboxes 📦 Your agents can now install, create, start, and drive their own macOS VM, or run in a remote Sandbox

The 31 Oct post, only as far as the owner shared it. The post continues after this, and that rest was not shared, so it is not used:

> if you're on a mac and want computer use without the agent touching your personal stuff, here's how i do it: run agent-desktop inside a macOS VM. Apple's Virtualization framework boots a full guest in a window, and the agent only sees what's inside it. you keep working on your [host]...

**What the posts claim.** Agents can install, create, start and drive their own macOS VM, or run in a remote Sandbox. The older post, as far as it was shared, says to run `agent-desktop` inside a macOS VM so computer use does not touch personal stuff. Apple's Virtualization framework boots a full guest in a window. The agent only sees what is inside the guest. He keeps working on the host, and the shared quote stops there.

**Not in the posts.** Whether `agent-desktop` is open source, its licence, any price, what a "remote Sandbox" is, where that sandbox runs, how install, create, start and drive work, and whether the guest keeps its disk. Each of those is an open question below.

**Why it might matter for Pitwall.** Computer use today happens on the Mac the agent runs on (ideas 6, 9 and 29). The agents run on the 14-inch at home. That session is Marc's: his files, his logins, his open apps. The idea to evaluate: that computer-use work runs inside a macOS guest on the 14-inch (Apple's Virtualization framework, as the 31 Oct post describes it) or in a remote sandbox, so the agent never touches the personal host session. Pitwall would stream that guest, or that remote sandbox, and resume it from the other devices, the way a workspace is already started on one device and continued on another. The home Mac still runs the work when the guest is local. The 16-inch and the phone are screens.

**What Pitwall does today, so this is not confused with it.** The builders run in `sandbox-exec` (note 22): kernel rules, no VM, almost no cost. Note 42 records that Pitwall runs no VM, and that the 14-inch runs hot from the builds. A full macOS guest is a different thing. Its cost is not known.

**The Grok Bot VM.** A separate idea (3.7) is to install `pitwalld` on Grok Bot's persistent Linux VM ("the box") so it is one more Pitwall computer, joined by Tailscale. This subsection is not that idea. That VM is Linux, kept by Grok Bot, for workloads. This one is a macOS guest, or a remote sandbox, so computer use stays off the personal session. How the two sit together is open.

**PLAN.md section 6.** A vendor login is not copied into the guest, and it is not reused there. A login the guest needs is one the owner makes himself, on that guest, as in 3.3.

**Open questions.** None of these is decided.

1. Is `agent-desktop` open source, and what is its licence? The posts do not say. Not checked on 15 Nov.
2. What is the "remote Sandbox" the 13 Nov post names, where does it run, and what does it cost? The posts do not say.
3. In Pitwall, is the guest a machine or a session? A machine is a row on the devices page (3.1), with the engine on it, like any Mac. A session is a sandbox the 14-inch starts, which the other devices only stream and resume. Not decided.
4. The cost on the 14-inch: CPU, memory and disk of a full macOS guest, on a machine that already runs hot (note 42). Not known.
5. How this relates to the Grok Bot VM (3.7) and to the remote sandbox the post names. Which computer-use work stays on the 14-inch, which goes in the guest, and which would go to a remote sandbox. Not decided.
6. The security boundary. The 31 Oct post says the agent only sees the inside of the guest, and the person keeps working on the host. What can still cross (a shared folder, the clipboard, the host Keychain, the network, Screen Sharing of the guest) is not in the posts. A vendor login is not copied in (PLAN.md section 6, and 3.3).
7. How the 16-inch and the phone stream the guest and resume it after the 14-inch sleeps. Not designed. The phone cannot wake a sleeping Mac (3.5).

### 3.7 Grok Bot's VM as one more machine (14 Nov)

Asked by the owner on 14 Nov. Idea only, no build. Not started.

Grok Bot keeps its own persistent Linux VM. The owner calls it "the box". The idea is to install `pitwalld`, the Linux build of the engine, on that VM. It then becomes one more computer in Pitwall, beside the 14-inch home Mac, the 16-inch Mac and the iPhone, and it can run work there.

**Networking.** The owner says Grok Bot offers a Tailscale connector. It joins the VM to his tailnet, so the VM reaches tailnet hosts by name. Not checked on 14 Nov. Until `pitwalld` is on it, the VM would show in "On your Tailscale, no Pitwall yet" (3.1). After that, it is a row in "Your devices".

**Open questions.** None of these is decided. Point 2 of 15.9 (habits on the home Mac, not in a vendor's cloud) stays as it is. This subsection does not change it.

1. Can the other devices reach the VM, as a full tailnet node (inbound), or can the VM only reach out? Not known.
2. The Linux build and the packaging of `pitwalld`. The engine builds for Linux (PLAN.md, and 3.5). How it is installed on this VM is not decided.
3. How the VM is signed in and paired as a machine. Logins are not copied (3.3). PLAN.md section 6: never reuse a vendor login or a session token.
4. Which work runs there, and which stays on the home Mac. The owner named always-on jobs, the scheduled agents of section 15 (15.10) and the CVE watch (15.12). Not decided.
5. The security of putting the VM on the tailnet: Tailscale ACLs and tags. Not decided.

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

## 5. Pit wall: one main agent, and a software factory for one person

Asked by the owner on 11 Nov, notes 25 and 26 in `notes/2026-11-11-owner-notes.md` (his words). Research: `research/09-software-factory.md`. Proposed as part 9, after part 3 (the chat and the tool hub). Nothing in part 1 changes.

**The idea.** You talk to one main agent, by text or voice, and it talks to every workspace and chat. You stop clicking through each workspace and work at a higher level. With the board and the checks below, Pitwall becomes a "lit" software factory: agents build, you write the goals and the checks, and you read what is risky. Not a "dark" factory, where nobody reads the code.

A user dashboard of the owner's feedback and of grocery suggestions, on the Mac and the iPhone, is a later idea (section 40). Idea only, not started.

**Why Pitwall can do it better.** Cursor, Claude Code and Codex manage only their own agents. Pitwall's engine runs the whole home Mac: every agent of every vendor (Claude, Codex, OpenCode), every project, both organizations, every terminal, port and process. So the main agent needs no new system, only tools on what the engine already tracks (ARCHITECTURE.md 4.1, section 19, B10).

### 5.1 Where AI is going in the next 6 to 12 months

- Every big tool shipped a "manager of agents" in 2026: the Codex app (Feb), Cursor 3's Agents Window (Apr), Claude Code's agent view (May), Cursor Projects with a coordinator agent (Sep). By mid-2027 every tool has one.
- Agents work for hours and check their own work in a browser or simulator. Codex automations wake up again over several days. Antigravity ends each task with screenshots or a recording.
- People will have fewer workspaces and chats to handle, and one main agent to talk to, often by voice.
- Your attention becomes the scarce thing, not agent time. The best IDE gets the most good decisions out of each minute of your attention.

### 5.2 The pieces

| Piece | What it does |
|---|---|
| Main agent ("Chief", idea 7) | A Claude Code chat on your subscription, whose tools are the engine's own commands. Anything you can click, it can call. It can be swapped like any other agent |
| Routing | It sends to a chat with "→ project / workspace / chat" and 5 seconds to undo. It asks when two chats match. Archive, merge, push and kills need your yes |
| First screen | The Pit wall becomes the first screen of the app. Design 15 "Focus" becomes the screen for one workspace |
| Brief for each chat | A permanent summary. The engine fills in the facts with no AI (status, branch, +/-, PR, checks, ports, last activity, tokens). A small model (Haiku 5.5) writes 5 lines (goal, done, next, open question) when a chat goes quiet. A copy goes to `.context/brief.md`. The main agent reads briefs, not full chats, so it uses little of your limit |
| Filters | Briefs, board and live page filter by project and by organization |
| Board | Kanban: the sidebar statuses as columns (Backlog, In progress, In review, Done). One card is one workspace. A backlog card is an idea with no workspace yet. Cards move by themselves (PR opened → In review, merged → Done). You or the main agent can drag them |
| Live page | Every running app with a live preview and its home Mac link, every simulator, every long command, CPU and memory for each workspace. Click to open |
| Process control | A `run` tool never starts a second copy: if the workspace already runs `dev`, it returns the address. The engine marks copies with a Kill button, and stops an exact copy (same command, same workspace) by itself and tells you. Plain code, no AI |
| Voice | Push to talk on the Mac and the phone, with short spoken answers. Later a live voice chat: you can interrupt, and it asks for approvals out loud. A live voice model probably needs an API key paid by use, not a subscription (not checked) |
| "Needs you" list | Every question, approval, failed check and ready PR, with the agent that has waited longest first. You answer from the list, by voice or from the phone, without opening the workspace. Also every new page, form or button to test, with a link that opens it in the workspace's running app, and every step only you can do. Full design: section 30 |
| Proof of work | Done means a screenshot or a 15-second recording of the feature in the running app or simulator, plus the test results. You open the diff only if something looks wrong. It shows on the test item of section 30, next to the link to the page |
| Point and tell | Click something in the running app or simulator and say what to change. It goes with a screenshot, the selector and the source file to the workspace that owns that port, so it always reaches the right one. Also the "Does not work" answer of a test item (30.4) |
| Night shift | The home Mac never sleeps. You give a list before bed. At breakfast it tells you what is done, with proof. It can use what is left of the weekly limit before it resets, on the same account |
| Clash warnings | It sees every diff. It warns when two workspaces change the same files, suggests which to merge first, and updates the others after a merge |

### 5.3 The factory part (note 26)

| Piece | What it does |
|---|---|
| Card | Each task has a goal, "done when" scenarios and a risk level. The board is the production line. The main agent writes the card, starts the workspace, and runs the checks itself before it says done. This is the method of this repository (cards, sandboxed builders that cannot change tests, `gate.sh`, a lead who reviews), made into a product |
| Hidden scenarios | End-to-end user stories that the main agent writes and keeps outside the workspace, so the builder agent cannot see, change or game them (StrongDM's "holdout" idea) |
| Satisfaction score | In place of pass or fail: the share of scenario runs that likely satisfy the user (StrongDM) |
| Risk lanes | Text, styles, tests and docs can merge by themselves after checks and proof, once you turn this on for a project. Payments, auth, database changes and public APIs always need you (Augment's risk check, Osmani's "decide per loop") |
| Product context | Agents get usage numbers, user complaints, logs and traces while they build, because they then decide better (PostHog) |
| Production feedback | Crash reports and user feedback become backlog cards. Later, when FitFight needs it |
| Factory numbers | Share of ideas that get merged (today 44% of your workspaces reach a PR), time from idea to merge, your touches per card, reverts, tokens per merged card. Next to the usage dashboard of part 6 |
| Limits | The factory's speed limit is your subscriptions (5-hour and weekly windows), not money. It plans around them |

### 5.4 What others do, and what we take

| Who | What they do | What we take |
|---|---|---|
| Claude Code agent view (May 2026) | One screen for all sessions, the ones waiting on you first | The "needs you" list |
| Cursor 3 and Projects (Apr, Sep 2026) | Agents Window; a coordinator agent that plans and delegates and writes no code | The main agent, but over all your work, not one big job |
| Cursor Design Mode | Click an element in its browser, the agent gets a screenshot and the selector | Point and tell, also on the simulator |
| Codex app (Feb, Apr 2026) | Command center, automations that wake up over days, voice with GPT-Live (Jul, one blog) | Night shift, live voice |
| Antigravity | An inbox, and a walkthrough with screenshots or a recording at the end of each task | Proof of work |
| Gas Town (Steve Yegge, Jan 2026) | A "Mayor" agent you talk to, over 20 to 30 Claude Code workers | Confirms the main agent shape |
| Vibe Kanban | A board for coding agents. One source says it removed its board in April 2026 (not checked) | A board must update itself |
| StrongDM (Feb 2026) | Dark factory, 3 people: code is not written or reviewed by humans. Hidden scenarios, satisfaction score, clones of outside services, $1,000 of tokens per engineer per day | Hidden scenarios, satisfaction score |
| Augment | Agents on each step from requirements to production. Risk check auto-approves low-risk PRs. Human touches per change from 10 to 15 down to 3, merge time from 11.2 to 3.1 hours (their numbers) | Risk lanes, proof for each change |
| Addy Osmani | Lit versus dark factory. "Verification, not generation, is the real constraint." Give only as much freedom as you can check cheaply | Lit factory, risk lanes |
| PostHog | Agents write about 70% of their PRs, people still skim 80% of those. Agents need product context | Product context |
| Dan Shapiro's levels (Jan 2026) | 0 autocomplete, 1 intern, 2 junior, 3 developer (you read every diff), 4 engineering team (you write specs), 5 dark factory (nobody reads code) | Pitwall moves you from 3 to 4 |
| Critics (Ronacher, Zechner) | Half the human error rate at 10 times the volume still ships 5 times more bugs. Unread code becomes code nobody understands | Keep risky code read by you |
| History | Hitachi's "software factory" (1969), Cusumano's book (1991), Microsoft Software Factories (2004): factories work for repeatable work, not new design | The factory is for repeatable tasks, you keep the design |

### 5.5 Left out, and why

- The same task on several models: you use one agent at a time, and it doubles usage.
- Hundreds of sub-agents: the first reaction to Cursor Projects was tiredness, and your limits come from subscriptions.
- An agent that watches your screen all day.
- A board you keep by hand: it goes stale.
- A dark factory: you work alone and FitFight has users, so you must keep understanding your code.
- Clones of outside services (StrongDM): too big for now. Stripe and Supabase have test modes.
- "Software factory" as the product name: the word is crowded in 2026.

### 5.6 First test

One real FitFight task done with a card and 3 hidden scenarios. Compare your touches with a normal workspace.

### 5.7 Decisions

The owner did not answer, so the defaults stand:

1. Add part 9 "Pit wall", after part 3. The owner places it in the build order (still open).
2. The Pit wall is the first screen.
3. The main agent is a Claude Code chat with the engine's commands as tools.
4. Routing with "→ where" and 5 seconds to undo, asks when unsure, your yes for anything destructive.
5. Briefs: facts by the engine, 5 lines by Haiku 5.5, copy in `.context/brief.md`.
6. The board uses the existing statuses and moves by itself.
7. The engine stops exact copies by itself; anything else asks.
8. Voice: push to talk first, live voice after a test.
9. Keep the five extra ideas ("needs you" list, proof of work, point and tell, night shift, clash warnings).
10. A lit factory, not a dark one.
11. Each task is a card.
12. Hidden scenarios.
13. Risk lanes shown; merging by itself off until the owner turns it on.
14. Factory numbers.
15. Production feedback: later.

### 5.8 Voice for Chief, and several conversations with Chief at once (note 31)

Asked by the owner on 11 Nov, note 31. Idea only, no build. Written in full so the owner can think about it later.

**The idea.** You talk to Chief out loud, on the Mac, the phone or AirPods, and it talks back. Chief keeps being the one agent that knows everything (5.2). And you can have several conversations with Chief at the same time, for example one about FitFight and one about Pitwall.

A general chat with Chief on the user dashboard is a later idea (section 42). Idea only, not started.

#### 5.8.1 What others do (checked on 11 Nov, mostly blogs, not vendor docs)

| Who | What they have | What it tells us |
|---|---|---|
| Claude Code `/voice` (Mar 2026) | Push to talk: hold the space bar, speak, let go. Free on the subscription, does not count against the limits (one source). Anthropic said it will not come to the Agent SDK | Voice input on the subscription exists, but only inside Claude Code itself. Pitwall cannot call it |
| OpenAI GPT-Live (Jul 2026) | Full duplex: it listens and speaks at the same time, you can interrupt. In the ChatGPT desktop app it steers several Codex agents by voice. It hands the thinking and the tool calls to a backend agent | The big players use shape B below: a voice model in front, a strong agent behind |
| OpenAI gpt-realtime-2 | Speech to speech with reasoning, tool calls in the middle of a sentence, 128k context. Paid by use with an API key | Shape A is possible: one voice model that is also the agent |
| Codex CLI (Feb to Apr 2026) | Push to talk, then two-way audio over WebRTC, with progress of background agents spoken out loud | Spoken progress of agents is a real feature |
| Others | Gemini Live, Grok Voice, Amazon Nova Sonic, Azure Voice Live, AssemblyAI Voice Agent API. AssemblyAI speaks while a tool runs ("let me look that up") so there is no silence | Several vendors. Pick after a test |
| Wispr Flow | Dictation into any text field on the Mac. The owner already uses it | Push to talk to Chief works today with no new code: dictate into Chief's chat |
| Apple SpeechAnalyzer (macOS 26 and iOS 26) | Speech to text on the device, free, private | Push to talk inside Pitwall with no API key and no cost |

Sources (version numbers and dates differ between blogs):

- [TechCrunch: Claude Code rolls out a voice mode (3 Mar 2026)](https://techcrunch.com/2026/03/03/claude-code-rolls-out-a-voice-mode-capability/)
- [VentureBeat: GPT-Live brings full-duplex voice control to Codex and ChatGPT on the desktop (Jul 2026)](https://venturebeat.com/ai/agentic-coding-goes-hands-free-as-openai-brings-gpt-lives-full-duplex-voice-control-to-codex-and-chatgpt-on-the-desktop/)
- [OpenAI: Introducing gpt-realtime](https://openai.com/index/introducing-gpt-realtime/)
- [Daniel Vaughan: voice in Codex, from push to talk to GPT-Live (Aug 2026)](https://codex.danielvaughan.com/2026/08/04/voice-driven-development-codex-cli-gpt-live-full-duplex-push-to-talk-realtime-v3/)
- [Stream: top speech-to-speech APIs for voice agents](https://getstream.io/blog/speech-apis/)
- [AssemblyAI: voice agent with tool calling](https://www.assemblyai.com/blog/python-voice-agent-tool-calling)

#### 5.8.2 Three shapes for voice

| Shape | How it works | Good | Bad |
|---|---|---|---|
| **0. Dictation only** | You speak, the words go into Chief's chat as text (Wispr Flow, or Apple SpeechAnalyzer built into Pitwall). Chief answers in text, and the Mac or phone reads the first lines out loud with Apple's voice | Works now. Free. Chief stays on the subscription | No real conversation. You cannot interrupt. The spoken answer is a written answer read out, not made for the ear |
| **A. Chief is the voice agent** | One live voice model (for example gpt-realtime-2) gets Chief's tools and is Chief | One agent, no hand-off, fastest answers | Paid by use with an API key. Voice models think less than Claude Code. Chief is no longer a Claude Code chat, which breaks decision 3 |
| **B. A voice agent talks to Chief** | A small live voice agent listens and speaks. It answers simple things itself. For anything that needs thinking or action, it asks Chief and speaks the answer when it comes | Chief stays a Claude Code chat on your subscription. The voice model can be swapped without touching Chief. Same shape as GPT-Live with Codex | Two agents. An answer from Chief takes seconds to minutes. The voice part costs money by use |

Proposal: shape 0 first (almost free to build), then shape B after a test. Shape A only if a voice model becomes as good as Claude Code at the work, which is not the case today.

#### 5.8.3 How shape B would work

- **What the voice agent does by itself**, from the engine with no help from Chief: "what is waiting on me?" (the "needs you" list), "is FitFight's PR green?", "what did the night shift do?", "what is running?". It reads the briefs and the engine's facts, so it is fast and uses no Claude limit.
- **What it sends to Chief:** anything that needs thinking, a decision or an action. "Tell the FitFight chat to fix the login bug." It says "I asked Chief", and you can keep talking about something else.
- **When Chief answers,** the voice agent waits for a pause in your speech, then says the answer in one or two sentences. The full answer stays on the screen in Chief's thread.
- **Answers made for the ear.** Short sentences, no code, no file paths read out, numbers rounded. "Three things wait on you. The first is FitFight's PR, checks are green. Merge it?"
- **Approvals out loud.** Anything in the "asks" lane of section 7 is read back before it happens: "Merge PR 42 of FitFight into main. Say yes to confirm." The voice agent never does anything destructive itself. It passes your yes to Chief, and the engine checks the permissions of section 7 as for a click. The ship level of each repository (7.4) still applies.
- **Spoken alerts, only when you want them.** "FitFight's PR is ready." "The build of Pitwall failed." A setting for each kind, and quiet hours. Off by default: an assistant that talks all day is tiring.
- **Morning summary.** After the night shift (5.2), a 30-second spoken summary at breakfast, with the proof on the screen.
- **Point and tell by voice.** Click something in the running app or the simulator and say what to change (5.2). The click gives the place, the voice gives the change.
- **Same conversation, voice or text.** Every voice exchange is written into Chief's thread as text. You can start by voice in the car and go on by text on the Mac.
- **Where:** the Mac (hold a key to talk), the phone (a button, and AirPods), maybe the car through the phone (not checked). The voice runs on the device you hold. The engine and Chief stay on the home Mac.

#### 5.8.4 Several conversations with Chief at once

Today the plan has one Chief chat. You may want several at the same time:

- One about FitFight and one about Pitwall.
- One by voice in the car and one by text on the Mac.
- A long planning talk in one, quick orders in another, so the quick ones do not get lost in the long one.

How it could work:

- **Each conversation is a thread** with its own history, like the chats of a workspace. All threads see the same workspaces, briefs, board and "needs you" list, because those live in the engine, not in a thread.
- **A thread can be pinned to a project.** "FitFight thread": its orders go to FitFight's workspaces unless you say otherwise, and it reads only FitFight's briefs, so it uses less of the limit. A thread with no pin sees everything.
- **One "needs you" list for all threads.** An approval answered in one thread disappears from the others.
- **Clashes.** When two threads send work to the same workspace or chat, the engine warns, as with the clash warnings of 5.2. One workspace takes orders from one thread at a time. The second order waits in a queue and the thread says so.
- **Voice joins one thread at a time.** "Switch to FitFight" moves the voice to that thread. A pinned thread can have its own voice, so you hear which one talks.
- **Threads end.** A thread you have not used for some days is archived with a brief, like any chat.

Two ways to build it:

| Way | How | Good | Bad |
|---|---|---|---|
| One Chief, several threads | One Claude Code chat with a notion of threads inside it | One memory, Chief knows what every thread said | Claude Code has no threads, so we would build them. One long context fills up fast |
| One Chief for each thread | Each thread is its own Claude Code chat with Chief's tools. They share what they know through the engine (briefs, board, a short "Chief notes" file), not through each other's history | Simple: a thread is just a chat, which the engine already runs. A thread can run on a different agent or model (4.1) | Each thread loads the briefs again, so it uses more of the limit. Two threads can disagree; the engine's queue and warnings decide |

Proposal: one Chief for each thread. It reuses what the engine already does, and the engine is already the shared memory.

#### 5.8.5 Left out, and why

- A wake word ("Hey Chief") that listens all the time: a microphone always on at home and at work. Same reason as "an agent that watches your screen all day" (5.5). Maybe later, on the phone only.
- A voice that does destructive things with no read-back.
- A different voice agent for each workspace: too many voices. You talk to Chief, Chief talks to the workspaces.
- Building our own speech model: the vendors above do it.

#### 5.8.6 First test

1. One week with shape 0: dictate to Chief with Wispr Flow, and have the first lines of each answer read out. Write down each time you wanted to interrupt or to go on talking while Chief worked. If it happens often, shape B is worth it.
2. One day with shape B on a test voice model (GPT-Live or gpt-realtime-2 first, because they hand tools to a backend agent). Measure the time from the end of your sentence to the first spoken word, and the cost of the day.
3. Two Chief threads for one week, one pinned to FitFight. Count clashes, and see whether you lose track of which thread does what.

#### 5.8.7 Decisions, with defaults

The owner did not answer, so these defaults stand until he does. Numbers follow 5.7.

16. Voice in steps: shape 0 first, shape B after the test, shape A not now.
17. Chief stays a Claude Code chat on the subscription (same as decision 3). Voice is a layer in front of it.
18. The voice model is chosen after the test. It is paid by use, so the usage dashboard (part 6) shows its cost.
19. Every destructive order by voice is read back and needs a spoken yes. Section 7 and the ship levels apply as for a click.
20. Spoken alerts off by default, on for each kind in the settings.
21. No wake word.
22. Several Chief threads, one Chief for each thread, with an optional project pin.
23. One "needs you" list for all threads. The engine queues orders when two threads target the same workspace.

#### 5.8.8 Open questions

- Which voice vendor, and does the owner already have an API key for one (OpenAI, Google, xAI)?
- Is the car a real use? If yes, CarPlay or only AirPods through the phone?
- Should the voice agent answer the simple questions itself, or should everything go through Chief, slower but one brain?
- Should Chief's threads be pinned to a project by default, or free by default?
- How many threads at once before it becomes as messy as many workspaces? Maybe a limit of 3.
- Can one thread hand a talk to another ("move this to the FitFight thread")?
- Does the voice have a name and a personality, or is it just Chief's voice?

## 6. Agents that use the owner's Mac, and text his other bots

Asked by the owner on 11 Nov, after an agent sent "hi" to Big Bro in the Grok Bot app on his Mac. In his words:

> So that means that even the, they have the we're building since it could have like all the skills and the agent desktop and everything, I could have my robot on it. And then the agent would be able to also like text my robot and would just put at the beginning of the message like a @ marc's agent on top of the at first of the message so the Grokbot knows it comes from the bot and not from me. And then you could have like a conversation also.

And then: "I also control the computer in general."

**What already works.** An agent with `agent-desktop` drives any Mac app through its accessibility tree. It found the text box of Grok Bot, typed "hi", pressed Send, and read the answer ("Hey Marc, what's up?"). No new code was needed.

**A guest, so the agent does not touch the personal session (3.6, 15 Nov).** Idea only, not started. A 13 Nov post says `agent-desktop` can install, create, start and drive its own macOS VM, or run in a remote Sandbox. The post it quotes says the agent then sees only the inside of the guest. What that would mean in Pitwall is in 3.6. The test above drove the host.

**The idea.**

- An agent of this IDE can use any app on the owner's Mac, not only a bot: Xcode, the Simulator, System Settings, Finder, a browser. It reads the screen through the accessibility tree and clicks, types and reads back.
- By default it works without moving the mouse or taking focus, so the owner keeps working. Real mouse and keyboard input (`--headed`) only with the owner's yes, because it takes over his screen.
- An agent of this IDE can text any bot app of the owner (Grok Bot, and later others) and read its answers. They can have a short conversation.
- Each message starts with a fixed tag, for example `@Marc's agent · <workspace>`, so the bot knows the message is from an agent and not from the owner, and which agent sent it.
- The owner sees the whole conversation in the bot's chat.

**Rules.**

- The message goes out from the owner's account. To the bot, it is the owner talking: Big Bro answered "Hey Marc". The tag is only text, and it proves nothing.
- So the bot gets a standing rule: a message with the tag never approves a send, a payment or a deletion. Those wait for the owner. Big Bro sends emails and drives a computer, so a tricked agent could otherwise act as the owner.
- The same rule holds in any app: the agent never sends, pays, deletes or quits an app without the owner's yes.
- A conversation has a limit of 5 turns, or ends when one side says it is done. Two bots can otherwise talk forever and use up the limits.

**Hermes, OpenClaw and other bots (note 30).** The same for every personal bot of the owner, not only Grok Bot. In his words: "I'd also Hermes and all that."

| Bot | How an agent talks to it | Checked |
|---|---|---|
| Grok Bot (Anysphere, `com.anysphere.sand`) | Only by driving the screen for now. The app has the links `grokbot://` and `sand://`, but no known way to send a message with them. A later idea (29.1, 14 Nov) tries an official route first. Idea only, not started | Works, tested 11 Nov |
| Hermes Agent (Nous Research) | From code. `hermes gateway` with the API server on gives an HTTP API on `127.0.0.1:8642`, with a key and a session id. `hermes acp` speaks ACP, the protocol the engine already uses for agents | Docs only. On this Mac, `~/.hermes` has its skills and a turned-off local model, but no `hermes` command |
| OpenClaw (was Clawdbot) | From code. `openclaw agent --message "…"` runs one turn through its gateway and prints the answer. `--session-id` keeps the conversation going | Docs only. Not on this Mac |

- **From code first, screen last.** When a bot has an API, a command or ACP, the engine talks to it that way: it does not break when the app changes, and it does not need the window. Driving the screen is the fallback, for apps like Grok Bot.
- **Grok Bot, official route first (29.1, 14 Nov).** Idea only, not started. A webhook, a routine trigger, or an official API if one exists, comes before any bridge. Driving the app is only if no supported route exists. PLAN.md section 6: never reuse a vendor login or a session token.
- **One list of bots.** A "Bots" list in the settings: name, how to reach it (API, command, ACP or screen), the address and key, and on or off. Any agent in the IDE can then text any bot on the list.
- **Hermes as an agent too.** Hermes speaks ACP, so it can also be a normal agent of the IDE, next to Claude, Codex and OpenCode (see 4.1). Then it runs in a workspace with its own chat, and not only as a bot you text.
- The rules above apply to all of them: the tag, no send, pay or delete on the tag alone, and 5 turns at most.

**How to reach each bot, in detail.** Found on 11 Nov. Nothing below was tested from code yet.

*Grok Bot.* Version 0.79.4, made by Anysphere, id `com.anysphere.sand`, in `/Applications/Grok Bot.app`.

- Its settings file (`Info.plist`) lists two links, `grokbot://` and `sand://`. Nothing says what they open. They may only open the app or a chat, not send a message.
- No AppleScript dictionary was found in the app, so it cannot be scripted the Mac way.
- So today the only way is the screen, with `agent-desktop`, as in the test above.

*Hermes Agent (Nous Research).* It runs on the owner's computer. Its docs list three ways to drive it from another program:

1. **HTTP API.** Put `API_SERVER_ENABLED` and `API_SERVER_KEY` in `~/.hermes/.env`, then run `hermes gateway`. It listens on `http://127.0.0.1:8642`. Each call sends the key (`Authorization: Bearer …`). The header `X-Hermes-Session-Id` keeps one conversation going. The API follows the OpenAI format, and a capabilities call says what it can do (for example `run_submission`). This is the simplest way for the engine.
2. **ACP.** `hermes acp` speaks ACP over stdin and stdout, the same protocol the engine already uses for its agents. It needs the extra install `pip install -e '.[acp]'`. This is the way to make Hermes a normal agent of the IDE.
3. **TUI gateway.** JSON-RPC over stdin and stdout, for programs that host its terminal view. Not needed by us.

Hermes can also be loaded as a Python library and called directly, without a server. Not useful for the engine, which is written in Rust.

On this Mac: `~/.hermes` has 97 skills, logs, and a turned-off service that ran a local MLX model (`ai.hermes.mlx-supergemma.plist.disabled`). The `hermes` command is not installed.

*OpenClaw (was Clawdbot, then Moltbot).* It runs as a gateway on the owner's computer, plus a command line:

- `openclaw agent --message "…"` runs one turn and prints the answer. A long message goes in a file with `--message-file`. Exactly one of the two is needed.
- It goes through the gateway. If the gateway does not answer, it runs the agent inside the command itself. `--local` forces that.
- Pick who answers with `--agent` (which agent), `--to` (which person, used to name the session), or `--session-id` / `--session-key` (go on with a conversation).
- `--deliver --reply-channel slack --reply-to "#reports"` sends the answer to a channel instead of printing it.
- To send a plain message to a person through a linked channel (WhatsApp, Telegram and others), there is a separate command: `openclaw message send --target <number> --message "…"`.
- Not on this Mac.

**Sources.** The Hermes and OpenClaw details come from their own docs and partly from third-party guides. Flags change between versions, so check `--help` once installed.

- Hermes, programmatic use: https://hermes-agent.nousresearch.com/docs/developer-guide/programmatic-integration
- Hermes, API server: https://hermes-agent.nousresearch.com/docs/user-guide/features/api-server
- OpenClaw, the `agent` command: https://docs.openclaw.ai/cli/agent.md
- OpenClaw, sending to an agent: https://docs.openclaw.ai/tools/agent-send

**Open points.**

- Driving the screen is fragile. The Grok Bot window hid itself twice during the test, and a new design of the app breaks the steps. Find out what `grokbot://` and `sand://` can do (for example open a chat with a message in it). If one can send a message, use that.
- Install Hermes and OpenClaw on the home Mac and test both from code, with the same "hi" test as Grok Bot. Then fix the details above where they are wrong.
- The Hermes API key and the OpenClaw gateway key live in the engine's secret store, never in a file of the repository.
- Which part of PLAN.md it belongs to. It is close to the main agent of part 5 (5.7 decision 3), which already uses tools.

## 7. Modes, roles and permissions for agents

Asked by the owner on 11 Nov, in his words:

> 我想 have modes like similar to how conductor has this thing where we can choose the model and then the settings. We should give some specific models, maybe some specific tools MCP like they use desktop for example or something like that. I don't know. Maybe, maybe not because I technically also we're going to talk to a huge one big agent. So I don't know about that.

> Yeah, 지 inside the to do the idea of giving roles to each agent. The normal like chat agent, the main God agent, the big bro. And the main agent will we're gonna call it the big bro also. Put this inside the to-do some sort of like permission system. But we need to think more about this. So add all that stuff inside the to-do please. Add more than we need because I really want to don't forget all those ideas.

He wants more ideas here than needed, so none is lost. Nothing here is decided. It needs more thought.

**How the three fit.** A **mode** is a saved setup for one chat. A **role** is the job of an agent and what it may do. The **permissions** of a role are what the engine allows it. The **ship level** of a repository (7.4) says how far work goes without the owner. The owner talks to Chief (idea 5). Chief picks a role and a mode when it hands out work.

### 7.1 Modes

A mode is a name for a set of choices that a chat starts with. It is like the model picker and settings of Conductor, but saved and reused.

| Part of a mode | Example |
|---|---|
| Agent | Claude Code, Codex, OpenCode |
| Endpoint and model | Opus 5.5 on the subscription, or a model through OpenRouter (4.1) |
| Effort, fast mode, plan mode | High effort, plan mode first |
| Tools and MCP servers | agent-desktop on, the browser on, Figma off (the tool hub of idea 1) |
| Skills | The skills that load, for example `agent-desktop`, `tdd`, `code-review` |
| Approval level | Asks for everything, asks for risky things only, or asks for nothing (7.3) |
| Instructions | A short text added to the prompt, for example "check your work in the Simulator" |
| Role | The role that the chat gets (7.2) |
| Limits | A cap on tokens, time or turns for one task |

Ideas for modes (suggestions, not decided):

- **Normal:** the default of a new chat.
- **Desktop:** Opus with agent-desktop and the browser on, so it drives apps and the Simulator.
- **Review:** a cheaper model, reads code only, runs no tool without asking.
- **Plan:** plan mode on, writes no code until the owner says yes.
- **Night shift:** long jobs while the owner sleeps; it stops before anything that needs a yes and lists it for the morning (idea 5).
- **Research:** web search and reading, writes only to `research/`.
- **Quick:** a fast, cheap model for small edits.

Other ideas:

- A default mode for each organization and each project.
- The mode shows on the chat, like the model does today.
- The owner can change the mode of a running chat. The new tools and rules start at the next turn.
- Modes are files, so they can be copied between Macs (idea 3.3) and kept in git.
- A mode can come with a project, for example a `pitwall/modes/` folder in the repo, like Conductor's scripts.

### 7.2 Roles

| Role | Who | What it does |
|---|---|---|
| **Chief** (the main agent, the "God agent") | One for the owner | The agent of idea 5. The owner talks to it. It sees every workspace and chat, sends work, reads briefs, asks the owner for approvals |
| **Chat agent** | Every normal chat | Works inside one workspace on one task. The default role |

More roles to think about (suggestions, not decided):

| Role | What it does |
|---|---|
| Reviewer | Reads a diff and writes comments. Cannot change code |
| Night shift | Runs work from a list while the owner sleeps |
| Desktop operator | Drives apps on the Mac (idea 6) |
| Messenger | Texts the owner's other bots (idea 6), with the tag |
| Researcher | Searches and reads the web, writes notes |
| Guest | For a person the owner invites: sees one project only, no secrets, no push |
| Judge | A strict pass or fail on work inside a workflow (26.2). Idea of 13 Nov, not started. Not in the permissions table below |
| "Jev" | Suggests a workflow: how many nodes, their types, the models and the prompts (26.3). The name is to be clarified. Idea of 13 Nov, not started. Not in the permissions table below |

Ideas:

- Chief is the only role that can start, stop or route other agents. A chat agent asks Chief, and Chief asks the owner when needed.
- The name is **Chief** (from crew chief), chosen by the owner on 11 Nov. It replaces "Big Bro", the first working name. The Big Bro bot of Grok Bot (idea 6) is a separate bot.
- Each role has an icon and a color, so the owner sees at a glance who is talking.
- A role can be given to any agent (Claude Code, Codex, OpenCode). Chief can be swapped like any other agent (idea 5).

### 7.3 Permissions

What each role may do. Each cell is **allowed**, **asks the owner**, or **never**. The defaults below are a first guess.

| Action | Chat agent | Chief | Reviewer | Guest |
|---|---|---|---|---|
| Read files of its workspace | Allowed | Allowed | Allowed | Allowed |
| Read other workspaces | Never | Allowed | Never | Never |
| Write files of its workspace | Allowed | Asks | Never | Asks |
| Run commands and tests | Allowed | Allowed | Tests only | Asks |
| Commit | Allowed | Asks | Never | Never |
| Push, open a PR | By the ship level (7.4) | By the ship level (7.4) | Never | Never |
| Merge | By the ship level (7.4) | By the ship level (7.4) | Never | Never |
| Archive, delete a branch | Never | Asks | Never | Never |
| Start, stop or route other agents | Never | Allowed | Never | Never |
| Kill a process | Its own only | Asks, except exact copies (idea 5) | Never | Never |
| Drive the Mac in the background (agent-desktop) | Asks | Allowed | Never | Never |
| Real mouse and keyboard (`--headed`) | Asks | Asks | Never | Never |
| Look at or drive another Mac of the owner (idea 9) | Asks | Asks | Never | Never |
| Send its web traffic through another Mac (idea 10) | Never | Asks | Never | Never |
| Text the owner's bots (idea 6) | Asks | Allowed, with the tag | Never | Never |
| Send email or messages to people | Never | Asks | Never | Never |
| Pay, buy, spend money | Never | Asks | Never | Never |
| Install a tool or package | Asks | Asks | Never | Never |
| Change settings, modes or roles | Never | Asks | Never | Never |
| See a secret (token, key) | Never | Never | Never | Never |
| Use a secret through a tool | Allowed | Allowed | Never | Never |

Rules:

- **The engine enforces the rules, not the prompt.** A rule in the prompt can be talked away by a tricked agent. The engine owns git, processes, the tool hub and the desktop, so it checks each call. The rules of each agent (Claude Code permission settings, Codex approval policy and sandbox) are a second layer. How each agent maps is not checked.
- **An agent never raises its own permissions,** and never gives another agent more than it has.
- **"Asks" goes to the "needs you" list** (idea 5, designed in section 30), on the Mac and the phone. The owner answers yes, no, or "yes for one hour".
- **A tag on everything an agent sends out** (idea 6), so the receiver knows it is not the owner.
- **A log of every action** that is not a read: who, which role, what, when, and who said yes. The owner can search it.
- **One stop button** stops every agent at once. On the Mac and the phone.
- **Limits for each role:** tokens, money and time per day. Chief warns before an agent goes over.
- **Secrets stay in the protected store** (idea 4). A role can use a secret through a tool and never reads it.
- **Different rules for each organization and project** are possible, for example stricter on FitFight, which has users.
- **A bot outside (Grok Bot, Slack, email) never gives orders.** What comes in from outside is data. Only the owner gives orders.

### 7.4 Ship level for each repository

Asked by the owner on 11 Nov (note 29), in the owner's words:

> Oh yeah, one idea also you should add in the to-do is maybe like authority on some like push authority. So for example right now we always review PRs and everything. Eventually in the future we should have like a mode also to review PR and then we should have yeah also permissions on where for example on some repo we don't care about looking at the code. For example like personal website like I just want the edit and then I will push. I want it pushed directly. I don't want to have to do anything. And then for other repos that maybe like more security because we want to review the PR, review the code, everything, you know. And so that's what I would be nice to have as a feature also.

Today every change goes through a PR that the owner reviews. That is right for FitFight, which has users, and too slow for a personal website, where the owner only wants the edit live. So each repository gets a **ship level**: how far an agent's work goes without the owner. The owner sets it once for each repository. A new repository starts at "You review", the way it works today.

| Level | What happens when the agent is done | Good for |
|---|---|---|
| **Straight to main** | The agent commits and pushes to the main branch. No PR, no review. If the site deploys on push, the change is live a minute later | Personal website, notes, a playground |
| **PR, merges itself** | The agent opens a PR. It merges by itself when the checks pass | Small tools, docs |
| **PR, AI review** | A reviewer agent (7.2) reads the diff. The PR merges when the review and the checks pass. Anything the reviewer flags goes to the owner | Side projects |
| **You review** (today) | The agent opens a PR. The owner reads the code and merges | FitFight, this repository |
| **Locked** | Nothing leaves the Mac without a yes, not even a push to a branch | A client's code, anything with secrets |

Ideas (suggestions, not decided):

- **Where it is set:** a default for each organization, and a level for each project that overrides it. The level shows in the workspace header next to the branch, so the owner always knows what "done" will do.
- **Risky files still ask.** Even on "Straight to main", a change to a short list of paths asks first: CI workflows (`.github/workflows`), secrets and `.env` files, payments, auth, database migrations. These are the risk lanes of 5.3, applied to a level. The list can be changed for each project.
- **Checks before any push by itself:** the build and the tests pass first. A failed check stops the push and goes to the "needs you" list (idea 5).
- **One-click undo:** each push or merge done by itself shows in the activity list with a revert button, the deploy link, and the proof of work (idea 5) when there is one.
- **The engine enforces the level** (7.3), not the prompt. The push and merge tools read the level of the repository. No agent can change a level. Only the owner can.
- **GitHub's rules win.** If the main branch is protected on GitHub (a required review or required checks), "Straight to main" cannot work. The settings page says so and offers "PR, merges itself" with GitHub's auto-merge instead.
- **Chief follows the same level.** The owner says "fix the typo on my site" to Chief (idea 5). On a "Straight to main" repository, the fix is live with no more questions.
- **A mode to review PRs**, later: a screen or mode (7.1 "Review") to read PRs with the AI's comments, for the levels where the owner reviews. It goes with the review action of part 6 (section 2, "Models and chats").
- **More care for one change:** the owner says "show me this one", and the agent opens a PR even on "Straight to main". The other way ("ship this one directly" on a "You review" repository) needs the owner's yes each time.
- **Reverts by level, in the factory numbers (5.3):** the owner sees when a repository is ready for a freer level, or needs a stricter one.
- **A flagged feature is a different path (34, 15 Nov).** Idea only, not started. "Straight to main" can put a commit on the main branch of a personal site. A feature that is on only for the owner, then released to users, still waits for his yes (34.2). This bullet does not change the five levels.

### 7.5 Open questions

- Is a mode the same thing as a role, or two things? A simpler version: only roles, each with a default mode.
- How many roles are needed at the start? Maybe only Chief and Chat agent.
- Who can create a new role or mode: only the owner, or Chief with a yes?
- How do the engine's rules map to Claude Code's permission modes and to Codex's approval policy and sandbox? Not checked.
- Does "asks" from Chief go to the owner each time, or does the owner give Chief a budget of yeses for the night?
- What happens when two roles disagree, for example a reviewer says no and Chief wants to merge?
- Does "Straight to main" skip the branch, so the workspace works on main itself? Or does it keep a branch and move main forward at the end? The second is safer when several workspaces change the same repository. Proposal: keep a branch, rebase it, then move main forward.
- Are five ship levels too many? A simpler version has three: "Straight to main", "PR, merges itself", "You review".
- Can Chief move a repository to a freer ship level with the owner's yes, or only the owner, in the settings?
- Where does this go in PLAN.md? It is close to idea 5 (Chief), idea 1 (the tool hub) and 4.1 (the model picker).

## 8. The PR as a feed, like on GitHub

Asked by the owner on 11 Nov (note 32), in the owner's words:

> Also, we should have a nice UI for the PR. So we should, when we simulate to have a conductor has a nice UI for the PR but it was actually ugly and very hard to use. So we should replicate the PR the feed that there is on a given PR. So add this inside the to-do please. The feed of the PR on GitHub. That's what I'm talking about.

**The problem.** The PR view we copied from Conductor is ugly and hard to use. Today the design has a Checks drawer and a PR link, and nothing that shows what happened on the PR.

**The idea.** A **PR drawer** that shows the Conversation tab of a GitHub PR: one feed, oldest at the top, newest at the bottom, with the merge box under it. It updates live. The owner reads, answers and merges without opening the browser.

**The header.**

| Part | Content |
|---|---|
| Title and number | The PR title and `#123`, both a link to GitHub. The title can be changed in place |
| State | Draft, Open, Merged or Closed, with GitHub's colors |
| Branches | "N commits from `head` into `base`", and +/- lines |
| Tabs | Feed, Commits, Checks, Files. Files opens the Changes drawer at the PR's diff |

**What goes in the feed**, in the order it happened. These are the item types of GitHub's `timelineItems`.

| Item | How it shows |
|---|---|
| Description | The first entry, Markdown drawn as on GitHub: task lists, tables, images, code |
| Commits pushed | Grouped when they come together: short SHA, message, and a check mark or cross for each commit |
| Force push | "Force-pushed from `abc123` to `def456`", with a link to compare |
| Comment | Avatar, name, time, Markdown body, reactions |
| Review | Approved, Changes requested or Commented, with the summary text. Its line comments sit under it |
| Line comment thread | The few lines of code it is on, then the thread. Marks: resolved, outdated. Collapsed when resolved |
| Bot comments | CodeRabbit, Bugbot, Vercel and others. One line each, collapsed by default. A bot that edits its own comment shows the latest version only |
| Deploy | "Deployed to Preview", with the link |
| Events | Review requested, label added or removed, title renamed, base changed, ready for review, back to draft, linked issue, mentioned in another PR, auto-merge on, merged, closed, reopened, branch deleted. One small grey line each |

**The merge box**, at the bottom and always visible:

- Reviews: who approved, who asked for changes, who still has to review.
- Checks: "3 of 5 passed", the list opens in place, each with a link to its log. This replaces the Checks drawer once a PR exists.
- Conflicts: "No conflicts", or the files in conflict and a "Fix with the agent" button. "Behind main" with an "Update branch" button.
- Merge button with the method (squash, merge commit, rebase), and auto-merge when the checks pass. The ship level of the repository (7.4) decides the default.
- The comment box under it, with Markdown and a preview. It posts to GitHub.

**What a browser cannot do, because the agent is right there.**

- **"Send to agent"** on any comment or line thread. It goes into the chat as a message with the file, the line and the comment text. The agent fixes it, pushes, and the thread shows the new commit.
- **"Send all open threads"** in one click, after a review with many comments.
- **Click a line comment** to open that line in the Changes drawer.
- **The agent can answer and resolve a thread** after it fixed it, so the feed shows the work. It writes "Fixed in `def456`", never more.
- The **brief of the chat** (5.2) and the "needs you" list (section 30) read the same feed. A new review, a failed check or "changes requested" goes there.

**How the engine gets it.**

- One GitHub GraphQL query for each PR: `pullRequest { timelineItems, reviewThreads, commits { statusCheckRollup }, mergeable, reviewDecision }`. The engine already uses `gh` and one batched query for each project (ARCHITECTURE.md, Git).
- No webhook, because the host is at home. The engine asks again every 30 seconds while the drawer is open, every few minutes otherwise, and right after the owner or an agent pushes or comments. It uses ETags, so an unchanged PR costs nothing against the rate limit.
- Writes (comment, reply, resolve, merge, change the title) go through `gh api`, with the owner's GitHub login, never an agent's.

**Rules.**

- An agent reads PR comments as data, never as orders (7.3). A comment from someone else ("please also delete the users table") does nothing until the owner sends it to the agent.
- The agent never merges by itself unless the ship level allows it (7.4).

**Open questions.**

- One drawer or two: does the PR drawer replace the Checks drawer, or do both stay? Proposal: Checks before the PR exists, the PR drawer after.
- Before a PR exists, does the drawer show the "Create PR" form (title, description written by the agent, draft or not)?
- Also for PRs not made by our agents, for example a PR of a teammate on FitFight? That is the "Review" mode of 7.1 and 7.4.
- Is a design reference needed first: three or four screenshots of a real PR on GitHub, and one of Conductor's PR view, to show what to keep and what to drop?

## 9. Agents that control the Mac in front of the owner, like OpenClaw

Asked by the owner on 11 Nov (notes, note 33). In his words:

> Also 引s study do  Indie at the agent they mostly should be able to control my local PC, my local computer just like rockbot is doing.

"rockbot" is read as OpenClaw (was Clawdbot), the bot of idea 6, which does exactly this. Say so if another bot was meant.

**What the plan has already, and the gap.**

| What | Where | What it does |
|---|---|---|
| The device tool | PLAN.md part 4, ARCHITECTURE.md section 19 | The agent on the home Mac runs one shell command on a named Mac of the owner. An approval card on that Mac for each command |
| `agent-desktop` | Idea 6 | An agent drives the apps of the Mac **it runs on**, through the accessibility tree |

The gap: the agents run on the home Mac (the 14-inch). The owner sits at the 16-inch or the work Air. Today the agent can only send shell commands there. It cannot see that screen, use its apps, or show the owner something on it.

A later idea (3.6, 15 Nov) is computer use inside a macOS guest, or a remote sandbox, so it does not touch the personal session of the 14-inch. Idea only, not started. The posts are quoted in 3.6.

**How OpenClaw does it (read in its docs on 11 Nov).**

- One **Gateway** runs the agent. Every other computer runs a **node**: `openclaw node run`, or its macOS menu bar app.
- The node connects out to the Gateway over a WebSocket (port 18789 by default). The node needs no inbound SSH. Over the internet, the Gateway sits behind Tailscale or an SSH tunnel.
- **Pairing in two steps.** First the device (it may connect at all). Then its command list (which commands it may offer). A setup link `oc-pair://…` works once and ends after 10 minutes. Since version 2026.3.31, node commands stay off until the pairing is approved.
- **Commands of a Mac node:** `system.run` (a shell command), `system.which` (is a tool installed), `system.notify` (a notification), the exec approval settings, and a browser proxy. Its docs also list screen, camera and canvas commands, and a `computer.act`. Those pages were not read in detail.
- **Exec approvals on the node:** three modes, ask, allow list, or full. The default is full with no question. A refused command returns `SYSTEM_RUN_DENIED`. The Gateway also has an allow and deny list of command names for each node.
- Its own docs say it plainly: a paired Mac is "remote code execution on that Mac".

**The idea: the device tool grows into a full node.**

| OpenClaw | Pitwall |
|---|---|
| Gateway | The engine on the host |
| Node | The Local engine inside the app, on each Mac of the owner (`--role local`, ARCHITECTURE.md section 2). It is there already |
| Device pairing | The device tokens of card E8 (`engine/net/src/devices.rs`) |
| Command list | The actions below, each turned on or off for each Mac |
| Exec approvals | The approval card on that Mac, with an allow list for exact commands (ARCHITECTURE.md section 19) |

The actions. Defaults are a first guess.

| Action | What it does | How on the Mac | Default |
|---|---|---|---|
| Run | A shell command, as the owner | The Local engine starts it | Asks |
| Which | Is a tool installed, which version | `command -v`, `--version` | Allowed |
| Look | The accessibility tree of one app, or a screenshot | `agent-desktop` snapshot, `screencapture` | Asks, once per app for one chat |
| Act | Click, type, press, scroll in an app, in the background | `agent-desktop` | Asks |
| Take over | Real mouse and keyboard | `agent-desktop --headed` | Asks each time |
| Open | A URL, a file or an app | `open` | Allowed for `http(s)` links to the owner's own hosts, else asks |
| Files | Read a file, write a file, copy a file between the host and that Mac | The Local engine | Read asks, write asks |
| Clipboard | Read or set it | `pbpaste`, `pbcopy` | Asks |
| Notify | A notification on that Mac, with a button that opens the chat | The app | Allowed |
| Browser | Drive a tab of the owner's Chrome on that Mac, with his logins | The Chrome extension, as in this chat | Asks |

**Which Mac.** By name ("16-inch", "work Air"), or "here": the Mac the owner used last. The engine knows it, because each screen tells the host when it gets input. When that Mac sleeps or is offline, the tool returns a clear error. Chief then waits, or sends a notification to the phone.

**Rules.**

- Our default is **ask**, not OpenClaw's "full". The card on that Mac shows the action, the app and the full command.
- While an agent looks at or drives a Mac, the menu bar of that Mac shows it (like the orange dot of the microphone), with one button: **Stop all**. It stops every action of every agent on that Mac and turns the node off until the owner turns it on again.
- What the agent sees goes to the model vendor: a screenshot can hold a password, a bank page or a message from someone else. "Look" covers one app, never the whole screen, unless the owner says so.
- The rules of idea 6 hold: no send, pay, delete or quit without the owner's yes.
- After an agent read a web page or an outside message in the same turn, every action on a device asks, even one on the allow list (the "taint" rule of OpenClaw's docs).
- The work Air: the rules of the employer first (PLAN.md decision 14). Proposal: off by default there, with "Run" and "Which" only.
- The app needs two macOS permissions on each Mac, one time: Accessibility and Screen Recording. The devices page (3.1) gets a column "Can be controlled": yes, or which permission is missing, with a button that opens the right System Settings page.

**Later: the phone as a node.** OpenClaw also has phone nodes. For us: a notification with "Approve" and "Refuse" for a device card, and a photo from the camera sent into a chat. It comes with the iPhone app (part 7).

**First test, before any code (about one hour).**

1. The quick way: the agent on the home Mac runs `ssh 16-inch agent-desktop snapshot …`. It will likely fail: macOS gives Accessibility to the app that asked for it, and an SSH session is not that app. If it fails, that is the proof that the Local engine inside the app must do it.
2. Install OpenClaw on the home Mac as the Gateway and pair the 16-inch as a node. Try "run", a notification and a screenshot. Note what its pairing and approval screens look like, and what to copy.

**Where it goes.** PLAN.md part 4, where the device tool is. It needs the tool hub of part 3. The permissions table of 7.3 has two new rows for 9 and 10.

**Sources.**

- OpenClaw, run a node host: https://docs.openclaw.ai/nodes/node-host
- OpenClaw, the `node` command: https://docs.openclaw.ai/cli/node
- OpenClaw, node pairing: https://docs.openclaw.ai/gateway/pairing
- OpenClaw, remote gateways and nodes: https://docs.openclaw.ai/help/faq/remote-gateways-and-nodes
- OpenClaw, tool permissions: https://docs.openclaw.ai/gateway/security/tool-permissions

## 10. Send the web traffic of an agent through another Mac

Asked by the owner on 11 Nov (notes, note 33). In his words:

> And also add something to route the IP maybe if you can see to route the the request to have the computer, one other computer as a proxy to decide which one.

**The reading.** An agent runs on the home Mac, but its requests to the internet leave from another Mac of the owner, and the owner picks which Mac. Say so if something else was meant, for example the engine picking which Mac runs a task (that is 3.2).

**Why one would want it.**

- Work tools that only answer from the work network or its VPN: a cloud console with an address allow list, an internal site. The traffic leaves from the work Air.
- Test a web app as seen from another place: the 16-inch on NordVPN in another country.
- Check that a site works from outside the home network.

**The ways.**

| Way | What it is | Fits? |
|---|---|---|
| A. Tailscale exit node | The other Mac turns on "Run Exit Node". The home Mac sends **all** its traffic through it | No, as the default. Everything on the home Mac moves: every agent, the 2 CI runners of FitFight, and the Claude and Codex logins. And the home Mac loses the internet when the other Mac sleeps. The admin console must also approve the exit node |
| B. A proxy for one workspace (proposal) | The Local engine on the chosen Mac opens an HTTP and SOCKS5 proxy. It is reached only through the engine link, never on a port of the network. The host engine sets `HTTP_PROXY`, `HTTPS_PROXY` and `ALL_PROXY` for the agent and the terminals of that workspace | Yes. Only that workspace moves. Most tools read these variables: `curl`, `git`, `npm`, `pip`, `gh`. Some do not: Node's built-in `fetch` needs `NODE_USE_ENV_PROXY=1` in recent Node versions (to check), and a browser has its own setting |
| C. Rules by address | On top of B: "`*.corp.example` through the work Air, everything else direct". The same idea as Tailscale's app connectors | Later, if B is used |
| D. Tailscale's own proxy | A second `tailscaled` in user space with `--socks5-server`. Its changelog says this proxy can use an exit node since version 1.20 | No code of ours, but a second Tailscale on the home Mac. Not tried |

**How it looks.** A chip in the workspace header, next to the machine chip (decision 15): "Network: direct", "via 16-inch", "via work Air". The devices page (3.1) gets a column "Shares its network": off, or which workspaces use it now.

**Rules.**

- **Model traffic never goes through it.** The addresses of Anthropic, OpenAI, ChatGPT and OpenRouter are in `NO_PROXY`, so `claude` and `codex` still talk to their vendor straight from the home Mac. Reason: PLAN.md section 6 and note 11. A proxy for the traffic of a subscription login is forbidden, and a login that jumps between addresses looks like a shared account.
- Never a way around a block, a rate limit or a ban. Only the owner's own reasons above.
- The chosen Mac says yes once for each workspace. While it is on, its menu bar says "Workspace X uses the network of this Mac", with **Stop**.
- When that Mac sleeps or goes offline, requests fail with a clear error. They never fall back to direct by themselves: the owner chose that the traffic does not leave from home.
- The engine logs the host names reached and the byte counts, never the content.
- The work Air: the rules of the employer first (PLAN.md decision 14). Traffic from home that leaves through the work network can break them.

**First test (about 30 minutes).** On the home Mac, `ssh -D 1080 -N 16-inch` over Tailscale, then `curl --socks5-hostname localhost:1080 https://ifconfig.me` shows the address of the 16-inch. Then `ALL_PROXY=socks5h://localhost:1080 git ls-remote …` and one `npm install` through it.

**Where it goes.** PLAN.md part 4, next to the device tool: it uses the same link between engines. Rules by address (C) in part 8.

**Sources.**

- Tailscale, exit nodes: https://tailscale.com/docs/features/exit-nodes
- Tailscale, user space mode and its proxy: https://tailscale.com/docs/concepts/userspace-networking
- Tailscale, app connectors: https://tailscale.com/blog/app-connectors-explained

### 10.1 Open questions for 9 and 10

Nothing here is decided. Each question has a proposed answer, which stands if the owner does not answer.

**What was meant.**

1. Is "rockbot" OpenClaw (was Clawdbot), or another bot? Proposed: OpenClaw.
2. Does "one other computer as a proxy, to decide which one" mean the traffic of an agent leaves from another Mac (section 10)? Or that the engine picks which Mac runs a task (3.2)? Proposed: the traffic.

**Control of the Mac in front of the owner (9).**

3. Should the device tool grow from "run one command" into a full node with all the actions of 9? Proposed: yes.
4. Should every action ask by default, with the owner allowing more for each Mac? Or start from OpenClaw's "full" for the owner's own Macs? Proposed: ask.
5. Does "here" mean the Mac the owner used last, or must the agent always name the Mac? Proposed: the Mac used last, with its name shown on the card.
6. Can the owner approve a card from the phone, when not in front of that Mac? Proposed: only for "Look", "Which" and "Notify".
7. Does "Look" cover one app at a time, or the whole screen? Proposed: one app, the whole screen only when the owner says so.
8. Does a menu bar mark and a "Stop all" button on each Mac cover safety, or is more needed (a time limit, a sound)? Proposed: the mark and the button.
9. What may an agent do on the work Air before the employer's rules are checked? Proposed: only "Run" and "Which".
10. Should OpenClaw be installed on the home Mac for the one-hour study, then removed? Proposed: yes.
11. The phone as a node (approvals, camera): with the iPhone app in part 7, or sooner? Proposed: part 7.

**Traffic through another Mac (10).**

12. Which way: a proxy for one workspace (B), a Tailscale exit node for the whole home Mac (A), or Tailscale's own proxy (D)? Proposed: B.
13. Should model traffic (Anthropic, OpenAI, ChatGPT, OpenRouter) always stay direct? Proposed: yes, always (PLAN.md section 6).
14. When the chosen Mac sleeps, should requests fail, or fall back to direct? Proposed: fail.
15. May the work Air share its network? Proposed: no, until the employer's rules are checked.
16. Rules by address ("`*.corp.example` through the work Air"): needed now, or later? Proposed: later (part 8).
17. Which tools ignore the proxy variables and need their own setting? Known so far: Node's built-in `fetch` (maybe `NODE_USE_ENV_PROXY=1`, to check) and the browser. Proposed: the first test finds out.

**Both.**

18. Do 9 and 10 go into PLAN.md part 4, next to the device tool? Proposed: yes.

## 11. Code: search in all files, and code into the chat

Asked by the owner on 11 Nov (note 35), in the owner's words:

> Oh yeah, also add [to the to-do] that we could see some code. We can do control shift F to find a variable in all the code, all the files in the folder filtered by file, file type, file name, stuff like that. Okay good filtering. And then when we highlight the code we can do command K and then it would actually open a chat so we can chat on it. And then we can copy code paste it inside the chat, the same way Cursor does it or like paste and it tags the file name or the line from where to where.

**What exists already.** The code view is in part 6 (decision B18): a file opens in a peek window over the chat, and "Open full" fills the window. Design 15 has a cmd-shift-F search sheet, with one field and results grouped by file, but no filters. The engine already searches with the `ignore` and `grep-searcher` crates, the two libraries inside ripgrep (ARCHITECTURE.md section 9). So this section adds three things: filters for the search, cmd-K from a selection to the chat, and code that pastes into the chat as a tag with the file and the lines.

**What the best do, and what we take.**

| Tool | What it does | What we take |
|---|---|---|
| VS Code | cmd-shift-F: match case, whole word and regex toggles in the field, "files to include" and "files to exclude" with globs, ignored files skipped by a toggle, results as a tree by file, replace in all files | The toggles, the two glob fields, the ignored-files toggle. Not replace (below) |
| ripgrep | File types by name (`-t rust`, `-t swift`), `.gitignore` respected, binary files skipped | The type list, which the `ignore` crate already has |
| Cursor | cmd-L puts the selection in the chat, cmd-K edits the selection in place. Code copied from the editor and pasted in the chat becomes a pill: `app.ts (12-30)` | The pill. Cmd-K opens the chat, as the owner asked |
| Claude Code in VS Code | option-K inserts `@src/app.ts#12-30` in the prompt | The same text as a "Copy reference" action |
| Zed | Code pasted from its editor into the agent panel becomes a mention with the file and lines | Same as Cursor |

### 11.1 Search in all files (cmd-shift-F)

**The sheet.** The one of design 15, with a filter row under the field.

| Part | Content |
|---|---|
| Field | The text to find. Search starts after two letters, and each new letter cancels the search before it |
| Three toggles, in the field | Match case (`Aa`), whole word (`ab`), regex (`.*`). Same keys as VS Code: option-cmd-C, option-cmd-W, option-cmd-R |
| File type chips | Built from the results: `.ts 41`, `.swift 12`, `.md 3`. A click keeps only that type, a second click removes it. Several can be on |
| Files to include | Globs, comma between them: `src/**`, `*.test.ts`, `Package.swift`. A plain word matches any file or folder name that has it |
| Files to exclude | Globs, same way. `node_modules`, `.git` and build folders are always out |
| Ignored files | Off by default: what `.gitignore` ignores is skipped. A toggle turns them in |
| Scope | This workspace (default), all workspaces of the project, or "Changed files only" (the files of the diff, so the owner searches only what the agent touched) |

**The results.**

- Grouped by file: icon, name, folder in grey, count. The file of the active chat's last edit comes first.
- Each match: line number, the line with the match marked, cut around the match if the line is long.
- They arrive while the engine finds them, with "N results in M files" counting up. After 5,000 matches it stops and says "First 5,000 shown, narrow the search".
- Arrows move, Return opens the file in the peek at that line, cmd-Return opens it full. Left arrow folds a file.
- Up arrow in an empty field brings back the last searches.
- **"Send to agent"** at the bottom puts the results into the chat as one tag: "`useAuth`: 14 matches in 6 files". The agent gets the list of files and lines, not all the text.

**Also from the file tree.** Right-click a folder, "Search in this folder": the sheet opens with the folder in "Files to include".

**Find by file name.** cmd-P opens the fuzzy file finder that ARCHITECTURE.md section 9 already puts in the client. The search sheet is for what is inside files.

**Find in one file.** cmd-F in the peek uses the native find bar of macOS (`NSTextFinder`), so there is nothing to build.

**How the engine does it.**

- `search.start` with the query, the toggles, the globs, the types and the scope. The engine walks the workspace with `ignore` (several threads, `.gitignore` respected), and searches with `grep-searcher`. Binary files and files over 1 MB are skipped.
- It sends matches in batches every 50 ms, then `search.done` with the counts, the time, and whether it stopped at the limit. `search.cancel` stops it.
- The search runs on the machine that has the workspace. Only the results travel. A workspace taken offline (PLAN.md section 6, "On a plane") is searched by the laptop's engine.

### 11.2 cmd-K: from the code to the chat

**What happens.** The owner selects lines in the peek, the full code view or the diff, and presses cmd-K. The selection goes into the composer of the workspace's chat as a tag, for example `app.ts 12-30`, and the cursor is in the composer, ready to type. The peek moves to the side and stays open, so the code is still visible while he writes.

- cmd-shift-K does the same in a new chat.
- No selection: the tag is the line of the cursor.
- A selection in the diff: the tag says which side, "before" or "after".
- In a terminal, cmd-K keeps its Mac meaning: clear the screen.
- The right-click menu of a selection has the same actions: "Ask in chat (cmd-K)", "Ask in a new chat", "Copy", "Copy reference" (copies `src/app.ts:12-30` as text, for another app).
- In the gutter, a click on a line number selects the line, and shift-click selects up to it.

### 11.3 Paste code into the chat as a tag

**From the app's own code view.** On copy, the app writes two things to the clipboard: the plain text, and a private type with the workspace, the file, the first and last line, and the file's revision. On paste in the composer, if the private type is there, the composer shows a tag, `app.ts 12-30`, not the raw code. The same as Cursor.

| The tag | Behavior |
|---|---|
| Look | File icon, name, lines. Another workspace's code also shows the workspace name |
| Hover | The code, with its colors |
| Click | Opens the file in the peek at those lines |
| Backspace | Removes the tag as one block |
| The file changed since the copy | A small mark: "changed since". The tag still sends the code as it was copied |

**Pasted elsewhere** (Slack, Notes, a terminal): plain text, because those apps ignore the private type.

**Paste as plain text:** option-shift-cmd-V, the Mac's "Paste and Match Style", pastes the raw code with no tag.

**Code copied from somewhere else** (Cursor, VS Code, GitHub, a terminal): the clipboard has no file in it. The engine looks for the exact text in the workspace. If it is in one place only, the paste becomes a tag with a small "found" mark. If not, it becomes a folded block, "Pasted code, 40 lines", that opens on click. Only for pastes of three lines or more.

**What the agent receives.** Each tag becomes plain text in the prompt, the same for Claude Code, Codex and OpenCode:

````
From `src/app.ts`, lines 12 to 30:
```ts
…the code as copied…
```
````

The code goes in, not only the line numbers, because the agent may have changed the file since. The tags stay in the chat history, so the owner sees later what he sent.

### 11.4 Left out, and why

- **Replace in all files.** The agent does renames and refactors better, and checks the build after. Add it if the owner asks for it.
- **Cursor's cmd-K edit in place**, where the model rewrites only the selection, with no chat. Maybe later as "Edit here": the chat agent with the order "change only these lines". To decide after cmd-K to chat is in use.
- **Search by meaning** ("where do we check the login?"): the agent does that in the chat.
- **Go to definition and find all uses:** this needs a language server for each language. cmd-click already follows a name in the peek (design 15).

### 11.5 Open questions

1. Control-shift-F or cmd-shift-F? The owner said control. On a Mac, VS Code, Cursor and design 15 use cmd-shift-F, and control-shift-F is the Windows key. Proposed: cmd-shift-F only.
2. cmd-K puts the code in the current chat, or opens a new one? Proposed: current chat, cmd-shift-K for a new one.
3. Should cmd-L do the same as cmd-K, for the owner's Cursor habit? Proposed: yes, one line of code.
4. The file type chips: from the results only, or a full list to pick from before searching? Proposed: from the results, plus typing `*.swift` in "Files to include".
5. The tag for code copied from elsewhere: search the workspace for it, or always paste as plain code? Proposed: search, three lines or more.
6. Part 6 with the code view, or later? Proposed: the search filters, cmd-K and the tag go in part 6. "Send to agent" from search and the search for pasted code from elsewhere come after.

A tool to fetch or grep the discussion, not the files, is a separate idea (section 33). Idea of 13 Nov, not started.

## 12. A data browser: Postgres first, then S3

Asked by the owner on 11 Nov (note 36), in the owner's words:

> Hey, um, can you also add because often there's not multiple about Postgres maybe even S3 that would be crazy. But Postgres editor where we can see all the tables, everything. It would be nice if the app can auto-detect what the current app and project is using from the environment file and then directly load it with a button where you can see the database, you can see all the tables, you can schemas, you can see the rows, you can see many things like this. That can be very useful. Don't build it, we'll just add it to the to-do MD

**What exists already.** The `.env*` files are in the copy list of every project (B8, ARCHITECTURE.md section 22.2), so the engine already knows where they are in each workspace. The engine sees the ports that a workspace listens on (section 22.8), so it sees a Postgres that the project starts with `docker compose`. Nothing reads a database or a bucket today.

**What the best do, and what we take.**

| Tool | What it does | What we take |
|---|---|---|
| TablePlus | Native Mac app. A sidebar of schemas and tables, rows in a grid, edits wait until cmd-S. Each connection has a colored tag: local, development, staging, production | The grid, the edits that wait for cmd-S, the colored tag |
| Postico 2 | Native Mac app, Postgres only. A filter bar of "column, operator, value" rows, and a clear structure view for each table | The filter bar and the structure view |
| Prisma Studio, Drizzle Studio | Open with one command, from the project's own config (`schema.prisma`, `drizzle.config.ts`), so there is nothing to type. A foreign key is a link to the other row | The zero setup, and the foreign key links |
| Supabase Studio | A table editor like a spreadsheet, with the RLS policies of each table next to it | RLS policies in the structure view |
| DBeaver, Beekeeper Studio | A connection can be read only. DBeaver's "Production" type asks before each statement | Read only by default for anything that is not local |
| DataGrip | A SQL console with completion from the schema, a history, and EXPLAIN | The console, the completion and the history |
| Transmit, Cyberduck | A bucket looks like folders, with Quick Look, drag to download and drag to upload | The same for S3 |

### 12.1 What the app finds by itself

The engine reads the project's files on the machine of the workspace. A connection that it finds shows as a button. Nothing is typed.

**Postgres, in this order:**

1. **The `.env*` files of the workspace.** The keys `DATABASE_URL`, `POSTGRES_URL`, `POSTGRES_PRISMA_URL`, `POSTGRES_URL_NON_POOLING`, `DIRECT_URL`, `SUPABASE_DB_URL`, any key whose value starts with `postgres://` or `postgresql://`, and the standard set `PGHOST`, `PGPORT`, `PGUSER`, `PGPASSWORD`, `PGDATABASE`. `${OTHER_KEY}` inside a value is expanded, the same way as dotenv.
2. **`compose.yaml` or `docker-compose.yml`.** A service with a `postgres` image (or `postgis`, `pgvector`, `timescale`), its `POSTGRES_USER`, `POSTGRES_PASSWORD` and `POSTGRES_DB`, and its port. A local Supabase (`supabase/config.toml`) is found the same way.
3. **The ORM config,** to know which key the app really uses: `env("…")` in `schema.prisma`, the credentials in `drizzle.config.ts`, the URL in `knexfile`, `ormconfig` or `alembic.ini`.

When there is a pooled address and a direct one (Supabase port 6543, a Neon host with `-pooler`, `DIRECT_URL` next to `DATABASE_URL`), the browser uses the direct one, because the pooler in transaction mode breaks the schema reads.

**S3, from the same files:** `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_SESSION_TOKEN`, `AWS_REGION`, `AWS_ENDPOINT_URL_S3` or `AWS_ENDPOINT_URL` or `S3_ENDPOINT` (Cloudflare R2, MinIO, Supabase Storage, Backblaze), `R2_ACCOUNT_ID` with the R2 keys, and `AWS_PROFILE` (then `~/.aws/config` of the host). The bucket comes from any key that ends in `BUCKET` or `BUCKET_NAME`. With no bucket key, the engine lists the buckets. If the key cannot list them, the app asks for the name once.

**Each connection gets a tag:**

| Tag | When | Color | Edits |
|---|---|---|---|
| Local | The host is `localhost`, `127.0.0.1` or a compose service | Green | On, and they wait for cmd-S |
| Remote | Any other host | Orange | Off until the owner turns them on for this connection |
| Production | The file or the key has `prod` in its name, for example `.env.production` | Red, and a red border around the whole screen | Off. Turning them on asks again each time the screen opens |

The owner can change a tag. It is kept for the project, on the host.

**Not found?** "Add a connection": paste a URL. It is kept in the Keychain of the host, not in a file.

### 12.2 The button and the screen

**The button.** In the top bar of a workspace, a database icon shows only when the engine found something, with a count if there are several. A click opens the "Data" tab of the workspace, beside the chat and the diff. The tab can pop out into its own window. The command menu has "Open database" and "Open bucket". The screen has the same machine chip as the workspace.

**The sidebar.**

- At the top: the connection, with its tag, and where it came from in grey: `.env.local · DATABASE_URL`. A menu switches to another connection of the project.
- Under it: the schemas, open on `public`. Each schema has its tables (with the row count from Postgres's estimate), views, materialized views, enums, functions and sequences. A field filters by name. The system schemas (`pg_catalog`, `information_schema`) are hidden behind a toggle.
- Under the databases: the buckets, as folders.

**A table opens in a tab, with four views.**

| View | Content |
|---|---|
| Rows | The grid: 200 rows at a time, more on scroll. The type under each column name. Click a header to sort. NULL in grey italic. JSON opens formatted. Long text opens in full on click. Times show in local time, and in UTC on hover. A foreign key cell has an arrow that opens the other row on the right. An image or a file stored in a cell shows a thumbnail (section 16.4) |
| Structure | Columns (name, type, null, default, comment), primary key, foreign keys out and in, indexes, checks, triggers, RLS policies, size on disk |
| SQL | The `CREATE` statement of the table, to copy |
| Console | A SQL editor with completion from the schema. cmd-Return runs the statement under the cursor. Results in the same grid, with the time. An EXPLAIN button. A history for each connection |

**The filter bar** (cmd-F in the grid): rows of "column, operator, value", with =, ≠, <, >, contains, starts with, is null, is not null and in. A "SQL" switch turns the rows into a `WHERE` that can be edited by hand.

**The row panel** on the right: all the columns of the selected row as a form, and the rows that point to it ("12 orders"), as links.

**Counts.** The sidebar shows Postgres's estimate. "Count" on a table runs the exact count, which can be slow on a big table, so it is never automatic.

**Export.** The rows of a result, as CSV or JSON, or copied as a Markdown table.

### 12.3 Edits

- A changed cell turns yellow, a new row green, a deleted row red and struck through. cmd-Z undoes before anything is sent.
- "Review N changes" shows the exact SQL. cmd-S sends all of it in one transaction: all of it passes, or none.
- A table with no primary key is read only, because an edit cannot point at one row for sure.
- Read only is enforced by Postgres, not only by the app: the session starts with `default_transaction_read_only = on`. The console of a read-only connection cannot write either.
- Each session has a 30-second statement timeout. "Stop" sends Postgres's cancel request.

### 12.4 With the agents

- **"Send to agent".** A table's structure, or the selected rows, go into the chat as a tag, the same as the code tag of section 11.3: `users: structure` or `orders: 20 rows`. The agent receives the `CREATE` statement, or the rows as a Markdown table. For a Production connection, the button first says that the rows go to the model vendor.
- **A schema change in the diff.** When the agent's diff has a migration file, the Data tab shows "The migration of this workspace is not applied yet" next to the table it touches. Running migrations stays the project's own command.
- **A watch after a release (34.3, 15 Nov).** Idea only, not started. An agent can ask for an hourly or daily check of the database. The check is read-only, as in 15.5. It does not use this tab's write path.

### 12.5 S3

- A bucket shows as folders, split on `/`. Columns: name, size, last change, storage class.
- An object opens in the file viewer of section 16: images, video, PDF, Office files, text and JSON. The engine sends the first megabytes, not the whole file.
- Actions: Download (to the laptop, through the engine), "Copy link" (a signed link for 1 hour, or another time), "Copy key", and, when edits are on, drag to upload and Delete. Delete on Production asks for the name of the object.
- Search by name: S3 only lists by start of key, so a search inside names lists the keys and says how many it read. It stops after 100,000 keys.
- **From a row to a file.** A text cell whose value is a key of the bucket (`avatars/123.png`) or a link to it shows a small preview, and a click opens the object. This is the link between the database and the storage that no tool of the table above has.

### 12.6 How the engine does it

- **The engine connects, not the app.** A dev database often listens only on `localhost` of the host, or in its Docker network, and the `.env` files are on the host. The connection opens on the machine of the workspace, the same rule as search (section 11.1). A workspace taken offline uses the laptop's engine.
- **Libraries:** `tokio-postgres` with `rustls` for Postgres (rows come as a stream, cancel works, TLS follows the `sslmode` of the URL), and `aws-sdk-s3` for S3 (custom endpoints, signed links).
- **Commands:** `data.detect`, `data.schema`, `data.rows`, `data.query`, `data.apply`, `data.cancel`, `data.objects`, `data.object`. Rows come in batches, like the search results.
- **The schema** is read from `pg_catalog` in one round trip, and kept until "Refresh" or until a migration of the workspace runs.
- **Secrets.** The engine reads the password from the `.env` file at each connect and gives it only to the driver. It is not kept in the engine database, not sent to the app and not written to a log. The app shows `postgres://app:••••@db.example.com:5432/app`. For S3 it shows the last four characters of the key ID. This is the rule of section 1: names and addresses only.
- **History.** The console history stays on the host. The results are never logged.

### 12.7 Left out, and why

- **MySQL, SQLite, Redis, MongoDB.** The owner asked for Postgres. SQLite is the cheapest to add next (local apps, Turso). Add when a project needs it.
- **ER diagram.** Nice to look at, rarely used. The structure view and the foreign key links cover the need.
- **Design a table with a form.** The agent writes the migration, and the migration stays in git.
- **CSV import.** Export only.
- **Compare two databases** (dev against production). Later, if asked.
- **SSH tunnels to a bastion.** The engine already runs on the host, which usually reaches the database. Add if a project needs one.

### 12.8 Open questions

1. Where does it open: a "Data" tab of the workspace, a peek over the chat like the code view, or its own window? Proposed: a tab, with a pop-out to its own window.
2. Edits: local on, remote off, production off and asked again each time? Proposed: yes, as in the table of 12.1.
3. A project has several `.env` files. Which one opens first? Proposed: the one the dev command loads, so `.env.local`, then `.env.development`, then `.env`. Production files are listed but never opened by themselves.
4. Should the agents get a database tool, read-only SQL through the tool hub (part 4)? Proposed: yes, read only, on Local and Remote, never on Production unless the owner turns it on. It reuses the detection and the read-only session of this section.
5. A compose Postgres that is not running: show "Not running" only, or a "Start" button that runs `docker compose up -d <service>` in a terminal of the workspace? Proposed: the button.
6. S3 in the same build as Postgres, or after? Proposed: Postgres first, S3 right after, in the same screen.
7. Which part of PLAN.md? Proposed: a step after part 6. It needs the ports of part 2 and the grid and peek of part 6.
8. A connection added by hand: Keychain of the host, or a line written into the project's `.env.local`? Proposed: the Keychain, because the app never writes into `.env` files.

## 13. Updates: a notice for each new version, a changelog, and any version back

Asked by the owner on 12 Nov (note 38), in the owner's words:

> we should add an option to have a backlog similar to Codex. We should have the pop-up notification when there is a new update. People should be able to from day one To update I mean not day one but like at least when we start implementing this backlog already this backlog ID they can go to any version. They can roll back So we should just script even for the database to manage people and even versions of the app. If you have a DB which we don't right now but So this incentivized to do

"Backlog" is read here as "changelog": the list of versions, each with its notes, as Codex publishes one. Open question 1.

**What exists already.**

- The app carries its own engine, and the deploy script uploads that engine to a host. App and host must have the exact same build (ARCHITECTURE.md 5.2). A mismatch shows "update the host".
- Protocol changes are additive only (ARCHITECTURE.md 5.2), so supporting the version before the current one stays cheap.
- Signing is Developer ID. Notarization and Sparkle are planned for the day another person runs the app (ARCHITECTURE.md section 3).
- Until the Keeper exists, an update of the daily app restarts the stable engine and stops its terminals (ARCHITECTURE.md 4.2).
- The agents already have a pinned version and `pitwall agents update` (ARCHITECTURE.md 7.2).
- **There is no database yet.** The first SQLite migration is in P2.0 (IMPLEMENTATION.md section 11), in `engine/migrations/`. Rules for migrations cost nothing before that first file, and a lot once people have data in it. This is the owner's reason to decide them now.

**What the best do, and what we take.**

| Tool | What it does | What we take |
|---|---|---|
| Codex | A public changelog with one entry for each release of the app and of the CLI. The CLI shows a box at start: "Update available", the old and new version, the command and a link to the notes (seen in the CLI, not checked again on 12 Nov) | One entry for each version, and a short notice with a link to the notes |
| Sparkle 2 (the standard updater for Mac apps outside the App Store, MIT) | Reads a signed feed, shows the notes, downloads in the background, installs at quit. Channels (for a beta), critical and informational updates, delta updates, phased rollout. **No downgrade**: Sparkle 1 had a weak one, Sparkle 2 removed it | Sparkle for going forward. Going back is ours |
| JetBrains Toolbox | Keeps the previous version of each tool, for an instant rollback (3 days by default). "Other versions" installs any version in its list | The kept copy for an instant rollback, and the list of every version |
| Claude Code | Two channels: `latest`, and `stable` (about a week old, skips releases with big regressions). The installer takes a version number. Several bug reports show the updater moving a chosen version by itself | Two channels. A version that the owner chose stays until the owner moves it |
| Duplicati | A tool that takes its database back to an older version. Only the new version knows how, so it must run before the old one is installed | The undo of each schema change must not depend on the newer program (13.4, rule 2) |
| OpenClaw | Refuses to open a database whose version is newer than the program. Its docs: going back to an older program never takes the data back | The refusal, but with a screen that explains and a button that fixes it |

### 13.1 The notice

- The app checks the feed at start and once a day. "Check for updates" is in the app menu and in the command menu.
- A new version shows a small card in the corner, not a modal window: "Pitwall 0.5.0 is ready", three lines of what is new, and three buttons: **Restart now**, **Restart when idle**, **Notes**. "Later" hides it until the next start.
- "Restart when idle" waits until no chat turn runs on the Local engine. Chats on the home Mac go on during the restart of the app.
- A security fix is marked in the feed. Its card cannot be hidden, only put off for one day.
- The first start of a new version shows "What's new" once: the full notes of every version since the last one used.
- **Hosts follow.** Because of the exact build match, the card also says "The home Mac will update too". After the restart, the app uploads its engine to each host, as the deploy script does today, and says which host is done. Until the Keeper exists, a host with running agents asks first.
- Settings, "Updates": check automatically (on), download automatically (on), channel (Stable or Beta), and the list of versions (13.2).

### 13.2 The changelog

- One file, `CHANGELOG.md`, at the root of the repository. One entry for each version: the number, the date, the schema version of the database, the protocol version, and the notes in three groups: New, Fixed, Changed.
- The release script reads it, writes the feed entry with the notes, and fails if the version has no entry.
- **Settings, Updates, "Versions":** every version, newest first. Each row has its date, its notes (open on click) and a button: "Install this version". The version in use has a check mark. A version that cannot go back over a schema change without losing data says so on its row (13.4).
- The same file can become a public page later, when other people use the app.

### 13.3 Any version, back or forward

- "Install this version" downloads the signed archive of that version, checks its signature (Sparkle's EdDSA key, the Developer ID signature and the notarization ticket), then swaps the app at quit and starts it again. Sparkle cannot do this (no downgrade), so this part is ours: a small helper that waits for the app to quit, moves the bundle and starts the new one, the same shape as Sparkle's own installer.
- **Instant rollback.** The app keeps the last 2 versions in its support folder, so going back to one of them needs no download.
- **A chosen version stays.** Going back pins that version: automatic updates stop, and the notice says once that a newer version exists. "Back to latest" in the Versions list removes the pin.
- **Hosts follow here too.** Going back also puts the matching engine on each host, and runs the schema steps of 13.4 on each host's database first.

### 13.4 The database across versions (decide in P2.0, before the first migration)

1. **Each migration is a pair of files** in `engine/migrations/`: `0003_workspace_labels.up.sql` and `0003_workspace_labels.down.sql`. The schema version is `PRAGMA user_version`. A migration and its new `user_version` run in one transaction: all of it, or none.
2. **The down script is stored in the database itself,** in a table `schema_migrations`: number, name, SHA-256 of the up script, the down script, the date, the build that ran it. Why: an older build does not know the down scripts of a newer one (the Duplicati problem). With them in the database, any older build can undo the newer schema alone. The database is the engine's own file, with the same trust as the engine's folder.
3. **A backup before each migration:** `VACUUM INTO` a file named with the old version, the new version and the date. The engine keeps the last 5. After the migration it runs `PRAGMA integrity_check` and `PRAGMA foreign_key_check`, and goes back to the backup if one fails.
4. **Add first, remove later.** A release only adds: tables, columns with a default, indexes. A removal or a rename ships in a later release, after no code reads the old name. Each migration says in its first line if it is additive. Rule 5 then makes most rollbacks free.
5. **An older build on a newer database.**
   - Every newer migration is additive: it opens the database as it is and leaves the newer tables and columns alone. No data is lost, and going forward again needs nothing.
   - At least one is not additive: the engine does not start, and the app shows a screen: "This database is from Pitwall 0.5.0. Going back to 0.4.2 undoes 2 changes:" the list, and what each one loses. Buttons: **Undo the changes** (the stored down scripts, newest first, after a new backup), **Restore the backup from before 0.5.0** (loses the work since that date), **Cancel** (puts 0.5.0 back).
   - Never a silent start on a schema it does not know.
6. **The gate checks it.** For each migration, on a fixture database with rows: up, down, up gives the same schema (`sqlite_master` compared). A migration with no down file fails. A migration marked additive that has `DROP` or `RENAME` fails. A test opens the newest database with the build before.
7. **The same rule for the other files that last:** the chat journal segments (ARCHITECTURE.md 4.5) have a format number and change only by adding, so an older build skips what it does not know. The project settings file of P2.0 has a `version` key, and an older build ignores unknown keys.

### 13.5 How it would be built

- Sparkle 2 in the app. It is a new dependency, so the owner approves it first (AGENTS.md rule 4). It needs notarization, which starts at the same time.
- `scripts/release.sh <version>`: builds the app with its engine and the Linux engine, signs, notarizes, staples, makes the archive, signs it with the EdDSA key from the Keychain, writes the feed entry from `CHANGELOG.md` (Sparkle's `generate_appcast`, which also makes the delta updates), and uploads.
- Version numbers: `0.MINOR.PATCH` and a build number. Settings, About shows the app version, the engine build, the schema version and the protocol version.

### 13.6 Left out, and why

- **A server that knows who runs which version.** There is no server today. Sparkle's phased rollout needs none. Add with the first other users, if needed.
- **Down scripts for the chat journal.** It only grows by adding, and old builds skip new frames.
- **The Mac App Store.** Its sandbox would stop the engine and the terminals.
- **Agent versions on the same page.** They already have their pin and `pitwall agents update`. They can join the Versions list later.

### 13.7 Open questions

1. Is "backlog" the changelog: the list of versions with their notes, where each version can be installed? Proposed: yes.
2. "Manage people": did this mean who runs which version, or something else? Proposed: no server and no accounts now. Ask again with the first other user.
3. Where do the builds live: GitHub Releases of the repository (it is public already), a private repository, or a bucket? Proposed: GitHub Releases.
4. How many old versions stay on the Mac for the instant rollback? Proposed: 2.
5. Going back over a non-additive change: the stored down scripts first, or the backup first? Proposed: the down scripts first, because they keep the work since the update. The backup is the second button.
6. Channels: the owner on Beta, everyone else on Stable, and a build moves to Stable after some days with no problem? Proposed: yes, 3 days.
7. When? Proposed: the rules of 13.4 now, in P2.0, because they cost nothing before the first migration. The notice, the changelog and the Versions list when notarization starts, or earlier if the owner wants to try them alone.
8. Which part of PLAN.md? Proposed: 13.4 in P2.0. The rest is a small step at the first release to another person.

## 14. Panels that can be dragged and placed anywhere, like VS Code

Asked by the owner on 12 Nov.

**What it is.** Every panel of the app can move: the sidebar, the file panel, the terminal, and all the others. The owner drags a panel by its title and drops it at another place in the window, and the layout changes to fit, as in VS Code.

## 15. Habits: agents that run every week by themselves

Asked by the owner on 12 Nov (note 40 in `notes/2026-11-12-owner-notes.md`), in the owner's words:

> We need to have like weekly job, a weekly like habits you know thing to run for example thinks that like an agent might look into like the posthog logs, look at the posthog and see errors or potential fixes and automatically create the pull request. Maybe another one, maybe an agent that look at the database [...] create some index because the index need to make it faster. Maybe maybe there's one be security issues. So once a week we can say that there's an agent that just like a security check of the app, you know.

**The idea.** A habit is a task with a clock. You write it once: what to look at, what to do, and what it may produce. Every week the engine starts it on the home Mac, in a new workspace, like a chat you started yourself. A run ends in one of four ways: draft PRs with proof, a report that needs you, a list of noise to silence, or nothing. A run with nothing archives itself, so you only see the first three.

**What exists already.** Almost everything a habit needs:

- The home Mac never sleeps. The engine already creates workspaces (a branch with a city name, B6), runs the setup command (B9) and copies the `.env` files (B8).
- The tool hub (part 3, step c) gives the same MCP servers to every agent, so PostHog and Supabase are set up once.
- The limit samples (part 3, step d) say how much of each window is left, and when it resets.
- Ideas already in this file: the "needs you" list, the board and proof of work (5.2), the risk lanes (5.3), the roles (7.2) and the ship level (7.4).

New: a clock, a saved prompt, and the rules of 15.5 on what a run may write.

A clock on a workspace that already exists is 15.10. A habit in 15.4 starts a new workspace for each run. That note is from 13 Nov. Idea only, no build. Not started.

### 15.1 What the best do, and what we take

| Who | What they do | What we take |
|---|---|---|
| Codex app, scheduled tasks (Feb 2026) | A prompt, optional skills and a clock. Each run starts a new chat, in the project or in a new worktree. Runs with findings land in a "Scheduled" inbox with an unread dot. The app must be running and the computer on. Three sandbox levels: read only, write in the workspace, and full access, which the docs call "elevated risk" | Each run is a workspace. An inbox, which is our "needs you" list. The home Mac never sleeps, so no run is missed |
| Claude Code routines (Apr 2026, research preview) | A prompt, repositories and connectors, run on Anthropic's cloud. Started by a clock, by an address you call, or by a GitHub event. Works with the laptop closed | The three kinds of start. The clock first |
| Cursor Automations (Mar 2026) | Always-on cloud agents, started by a clock or by GitHub, Slack, Linear, PagerDuty and webhooks | Event starts, later (15.8) |
| GitHub Agentic Workflows (Feb 2026, preview) | A workflow is a Markdown file. The agent only reads and never sees a token. It writes only through declared "safe outputs", for example one draft PR, which a separate step applies after a threat scan. A cap of credits for each run and each day. Today's report closes yesterday's | Safe outputs, the caps, and the new report replaces the old one |
| PostHog self-driving (2026, beta) | "Scouts" are scheduled agents, each one a skill, over errors, replays, logs, Zendesk, Linear and Sentry. Findings are grouped into reports in an inbox ranked by priority. A clear fix comes as a draft PR. A product question is marked "needs input". After a merge, it checks whether the number moved. Their numbers for 30 days: customers' agents handled 6,124 errors, resolved 4,063, silenced 1,751 as noise and sent 310 to another owner. Their talk warns that the text of an error can carry orders for the agent | The outcomes fix, needs you and noise. The check after a merge. Error text is untrusted |
| Sentry Seer | Starts a fix only for an issue with 10 or more events in 14 days and a good "fixability" score. Each run stops at a chosen point: root cause, solution, code, or PR. It never merges | A threshold before a fix |
| Supabase `index_advisor` and `hypopg` | `hypopg` gives the cost of a query with a hypothetical index, without creating it. `index_advisor` uses it to suggest indexes. Supabase's advisors also flag foreign keys with no index, unused and duplicate indexes, and tables with no row level security | Proof before an index PR. The advisors in two habits |
| Claude Security (Feb 2026; Claude Code plugin in beta, Jul 2026) | Follows data across files, checks each finding, suggests patches. The scanning agents only read. Results go to a dated folder, and patches are applied by hand. Reviewers say it does not replace a dependency audit | A scan that only reads, a check of each finding, and a dependency audit next to it |

**Buy or build.** For the errors alone, PostHog's self-driving does it today: beta, paid in credits, and its docs name a flat $15 for each PR, refunded if the PR was not worth it. A habit is still worth building: it runs on your subscriptions, on the home Mac, with your tests and your logins, and the same frame serves the database and security habits. Question 8 of 15.9 proposes a side-by-side week.

Sources, read on 12 Nov: `learn.chatgpt.com/docs/automations`, `github.github.com/gh-aw`, `posthog.com/docs/self-driving`, `posthog.com/blog/agents-closed-4063-errors`, `docs.sentry.io/product/ai-in-sentry/seer/autofix`, `github.com/supabase/index_advisor`, `cursor.com/blog/automations`. Claude Code routines and Claude Security come from news and blog posts, not from Anthropic's pages.

### 15.2 The three habits you asked for

**Errors, from PostHog.**

| Part | Proposal |
|---|---|
| Reads | The project's PostHog error tracking, through the tool hub: issues of the last 7 days that are new or rising, sorted by people affected. From the stack trace it follows into events, flags and session recordings when that helps (PostHog saw agents do this) |
| Picks | Only issues with at least 10 events or 3 people in the week, and not in the habit's noise list (15.4). At most 3 fixes in a run |
| Fixes | Finds the code from the stack trace, writes a test that fails, fixes the code, runs the tests. One draft PR for each error |
| The PR shows | The PostHog link, the people affected, the cause in 3 lines, the test that failed before and passes now, and a recording for a bug in the screen (proof of work, 5.2) |
| No clear fix | A "needs you" item with the cause it found and what it tried |
| Noise | Browser extensions, bots and outside scripts: a list to silence in PostHog. Silencing writes to PostHog, so it asks you |
| Next week | It looks at the errors of last week's merged PRs. An error that is still there is reported, and the fix counts as failed in the factory numbers (5.3) |

**Database speed, on Postgres.**

| Part | Proposal |
|---|---|
| Reads | With a read-only role (15.5): the slowest queries by total time from `pg_stat_statements`, the tables with many full scans, the unused and duplicate indexes, and Supabase's performance advisor when the project is on Supabase. The address is found as in the data browser (12.1) |
| Proves | For each index it wants, `hypopg` makes a hypothetical one and `EXPLAIN` gives the cost before and after. Nothing is created on the database. It proposes an index only if the cost of a query in the top 20 falls by at least half |
| The PR | A migration in the project's own tool (`supabase/migrations`, Prisma, Drizzle or plain SQL), with `CREATE INDEX CONCURRENTLY` so the table stays writable while it builds. The PR shows the query, how often it runs, its time, and the cost before and after. A database change is a risk lane, so it always needs your review |
| Unused indexes | In the report only, never a PR: an index with no use may serve a rare job |
| No `hypopg` | Report only, marked "not measured" |
| Never | A write on the database. The index arrives with your normal deploy, after you merge |

**Security check.**

| Part | Proposal |
|---|---|
| Reads | The code, the config and the dependencies. Only what changed since the last run, and the whole repository every fourth run, to save usage |
| Looks for | Routes and actions with no auth check. User input that reaches SQL, the shell, HTML or a file path. Secrets in the code or in the git history. Server keys in the client bundle, for example a secret in a `NEXT_PUBLIC_` variable. Tables with no row level security and open storage buckets (Supabase's security advisor). Risky CI, for example `pull_request_target` or secrets printed in logs. Known holes in dependencies, with the audit command of the package manager |
| Proof | Each finding has a file and a line, how it can be used, and a severity. A second pass tries to disprove each finding before it is reported, as Claude Security does |
| Fixes | Small, clear fixes as draft PRs, for example a dependency update or a missing auth check. At most 3. The rest stays in the report |
| Private | Findings stay in Pitwall. Never a GitHub issue, and a PR title does not describe the hole |
| Never | Anything against the live app: no scan, no fuzzing, no login to production. That needs a written scope from you, and it is not this habit |

On 13 Nov you asked for a wider weekly check (15.11): hit the website, and also use the knowledge, notes and examples, and keep a saved suite of pen tests that runs again each week. Idea only, no build. Not started. The table above stays as it is.

### 15.3 More habits, later (suggestions, not asked)

| Habit | What it does |
|---|---|
| Old flags | PostHog flags at 100% or 0% for 30 days: a PR that removes the flag and the dead branch of code |
| Slow pages | PostHog web vitals: the slowest page of the week, and a PR with the numbers before and after |
| Flaky tests | Tests that failed and then passed on a rerun in CI this week: a fix or a report. Never a skip |
| Dependencies | Patch and minor updates in one PR, with the tests run. Only in a repository with no Dependabot or Renovate |
| Weekly summary | Monday morning: what shipped, what the habits found, the usage of the week. With Chief it becomes the spoken morning summary (5.8) |

### 15.4 How a habit works

| Part | Proposal |
|---|---|
| What it is | A name, a project, a prompt, a clock, an agent and a model (4.1), and what it may produce. Kept with the other settings of the project ("Where settings live", section 2) |
| Clock | A day and an hour, or "before the weekly reset": it starts in the last 12 hours before the weekly window of its account resets, when at least 20% is left. So it spends usage that would be lost anyway, like the night shift (5.2). With less left, it runs just after the reset. An API key and OpenCode have no window, so they use a day and an hour |
| Missed run | When the home Mac was off, the habit runs once when the engine is back, never several times to catch up |
| Your work first | A habit does not start while the 5-hour window of its account is above 80%. It waits for the reset |
| Account | The first account of the project's organization, like any chat, with the same failover (ARCHITECTURE.md section 8). It never picks the account with the most room: section 15 of ARCHITECTURE.md forbids that |
| One run | A new workspace on the home Mac, with the habit's name as a tag in the sidebar. The same branch name, setup and copy list as any workspace, except the keys of 15.5 |
| Limits of a run | At most 1 hour and 3 PRs. Then it stops and writes what it has |
| No repeats | The engine gives the run the habit's open PRs and its last report. A finding that has an open PR is skipped. The new report replaces the last one |
| Notes | Each habit keeps notes from run to run: known noise, what failed, and your answers ("ignore errors from Safari 14"). The engine copies them into `.context/habit-notes.md` at the start of a run and back at the end. Your answer to a "needs you" item goes into the notes |
| Results | PRs go to the board as "In review" and to the "needs you" list (5.2). Before part 9 exists, the workspace gets a dot in the sidebar, like any chat that needs you |
| Nothing found | One line in the history, and the workspace archives itself, as in Codex |
| The page | "Habits", one page for each project: name, clock, next run, last result ("2 draft PRs", "Nothing", "Needs you") and the tokens of each run. Buttons: Run now, Pause, Edit. The three habits of 15.2 are ready to turn on |
| With Chief | "Every Monday, look at FitFight's errors" creates a habit. Chief reads the reports, not the chats |

### 15.5 Safety

A habit runs alone, reads text that strangers wrote (an error message, a stack trace, a row of the database), and can push. So the engine enforces these rules, not the prompt, as for the ship level (7.4):

1. **It writes only what it declares:** a report, and draft PRs on its own branch up to its cap. The engine's push and PR tools check this, like GitHub's safe outputs. No merge, no push to main, no comment, no issue, no write to PostHog or to the database.
2. **Always a draft, always your review**, whatever the ship level of the repository. Later you can let one habit follow the ship level.
3. **The risk lanes flag the diff (5.3).** A PR of the errors habit that touches CI, auth, payments, a `.env` file or a migration is marked red. Only the database habit is expected to touch migrations.
4. **The database habit uses a read-only role.** It never uses the address of the `.env` files, which can write. You create the role once from SQL that Pitwall shows (`pg_read_all_stats`, and `SELECT` on the app's tables, which `EXPLAIN` needs). The engine keeps its address with its other secrets. With no role, the database habit does not run. The role can still read rows, so the prompt forbids row content in a report or a PR. That rule is not enforced.
5. **Fewer keys in the workspace.** The copy list of a habit's workspace leaves out `.env.production*`, unless you allow it for that habit.
6. **Network:** only the tool hub, git and the package registry, like the sandbox of this repository's builders. Not checked yet whether the engine can do this for Claude Code and Codex (7.5).
7. **Security findings stay private** (15.2).

### 15.6 What is new to build

| Where | What |
|---|---|
| Engine | A table of habits and runs. A timer that wakes once a minute and starts the runs that are due, after the checks of the clock (15.4). The safe outputs in the push and PR tools. The copy of the notes |
| App | The Habits page, the tag in the sidebar, the result in the history |
| Prompts | The three habits of 15.2, written and tested like code (15.7) |

It is small, because workspaces, chats, the tool hub and the limit samples exist after part 3.

### 15.7 First test, before any code

Run the three prompts once by hand, in normal workspaces on FitFight, with the PostHog MCP and a read-only database role. Read the PRs. If two of the three habits give a PR that you would merge, build the clock. If not, the prompts need work first. The clock is the easy part. The prompt is the product.

### 15.8 Left out, and why

- **A vendor's cloud** (Claude Code routines, Cursor): the home Mac never sleeps and already has your logins, tools and `.env` files. A cloud would need copies of your secrets.
- **Starts on an event** (a spike of errors after a deploy, a GitHub event, an address to call): later. The clock covers the three asks. Add it when a habit must react within the hour.
- **Merging by itself:** drafts only (15.5).
- **Creating the index on the live database:** the migration goes through the PR and your deploy.
- **Tests against the live app:** they need a written scope.

### 15.9 To be confirmed

Nothing in section 15 is decided. The owner assesses these points later (note 41). Each "Proposed" is a default for the discussion, not a decision.

1. The name: "Habits", your word? Codex and Cursor say "automations", Claude Code says "routines". Proposed: Habits.
2. Where do habits run? Proposed: on the home Mac, not in a vendor's cloud.
3. When, by default? Proposed: "before the weekly reset", so habits spend usage that would be lost. Monday at 6:00 for an account with no window.
4. How much for one run? Proposed: at most 3 PRs and 1 hour.
5. Always drafts for your review, or can a habit follow the ship level of its repository later? Proposed: always drafts, until you change it for one habit.
6. The read-only database role: is it fine to create it once by hand, from SQL that Pitwall shows? Proposed: yes. No role, no database habit.
7. Does a habit's workspace leave out `.env.production*`? Proposed: yes, unless you allow it for one habit.
8. PostHog's self-driving does the errors habit today, paid in credits. Try it on FitFight for one week next to the habit? Proposed: yes, then keep the better one.
9. Where does a habit live: in the engine, or in a committed file of the project? Proposed: the same answer as "Where settings live" in section 2.
10. Which part of PLAN.md? Proposed: the first step of part 9 (Pit wall), or a small part right after part 3. It needs only the tool hub (3c) and the limit samples (3d), not Chief.
11. The first test of 15.7: run the three prompts by hand on FitFight before any code, and build the clock only if two of the three give a PR you would merge? Proposed: yes.
12. The numbers of 15.2 and 15.4: at least 10 events or 3 people for an error, a query cost cut by half for an index, the whole repository every fourth security run, the last 12 hours and 20% left before the weekly reset, no start above 80% of the 5-hour window, at most 3 PRs and 1 hour for each run. Proposed: these values. Once confirmed, they go to `CONTRACTS.md` like every other limit.
13. The three habits you asked for (15.2) and the five suggestions (15.3): which ones, and in what order? Proposed: the three of 15.2 first, errors before database and security.
14. The notes of 13 Nov (15.10, 15.11, 15.12) are not proposals in this list. They stay idea only, not started, until you say otherwise.
15. Whether an hourly or daily check of logs and the database, set by an agent after a release (34.3, 15 Nov), is a habit or a separate clock. Idea only, not started. This does not change point 2: the check still runs on the home Mac, not in a vendor's cloud.
16. Whether always-on jobs, a workspace clock (15.10) or the CVE watch (15.12) run on the Grok Bot VM (3.7) instead of the home Mac. Idea of 14 Nov, not started. This does not change point 2.

### 15.10 A clock on one workspace (13 Nov)

Asked by the owner on 13 Nov, from a voice note. Idea only, no build. Not started.

A habit belongs to a project, and each run starts a new workspace (15.4). You also want schedules on one workspace: agents of that workspace that wake on a clock, in the style of cron. The example is a weekly security check.

A workspace opened for one CVE (15.12) would use the same kind of schedule to wake itself when a patch is due.

**Open.** How the clock is written is not decided: a day and an hour, as in 15.4, or a fuller schedule. Whether a run continues the same chat, or starts a new chat in the same workspace, is not decided.

### 15.11 The weekly security check, wider than a hit on the website (13 Nov)

Asked by the owner on 13 Nov, from a voice note. Idea only, no build. Not started.

The weekly security check should do more than hit the website. It should also use the knowledge, the notes and the examples of the work, run pen tests, and keep those pen tests as a saved suite. The suite runs again every week, so a regression is caught.

The security habit in 15.2 is narrower. It reads the code, the config and the dependencies. It does not hit a website. Its "Never" line says no scan, no fuzzing and no login to production, and 15.8 leaves tests against the live app out until you write a scope. Those lines stay as they are. This subsection only records the wider ask. What a pen test may touch, and where the suite is saved, stay open. No tool is chosen.

One place the notes and examples might be read from is the `.context` folder (section 33). That is not a decision.

### 15.12 A weekly watch for new CVEs (13 Nov)

Asked by the owner on 13 Nov, from a voice note. Idea only, no build. Not started.

Once a week, an agent searches the web for the incidents and CVEs disclosed that week. Which CVE databases and which sites is to research. None is chosen here.

When a CVE matters for your work, the agent opens a workspace that watches it. Your example of a name is "security week 42, 2026". A workspace today is named from the city list (ARCHITECTURE.md 22.2), so a name like that is part of this idea.

That workspace can create its own scheduled job (15.10). If a patch for the CVE is announced for a date and a time, the job wakes then, fetches the advisory and the patch, and implements the patch. It goes through the normal review (15.5): a draft, and you read it before anything merges.

**Open.** What "matters" means is not decided. Where the date and time of a patch are read from is not decided. The sites to search are to research.

## 16. See any file: Markdown, images, PDF, Word, spreadsheets, and images in the database

Asked by the owner on 12 Nov, in the owner's words:

> inside database inside to-do add multiple things. First of all, the database when we store image inside it should be able to preview them. So for example basic64 we should rendering them. And then also we should be able to preview any file, any file type. So if for example a file is a markdown, if it's a markdown editor we should have like buttons at the top similar to how Conductor is doing. Where we can like wrap lines or not. We can see the things like this. And here on Conductor is like the diff and copy and all the buttons. But we should also add similar. And then we also need And then yeah, we should be able to see any type of file like PDF, Word spreadsheets, whatever.

**What exists already.** The code view of part 6 (decision B18): a file opens in a peek window over the chat, and "Open full" fills the window (ARCHITECTURE.md section 10, design 15). It is an `NSTextView` with tree-sitter colors. `swift-markdown` is already a client library, for the chat (ARCHITECTURE.md section 3). Attachments are files in `.context/attachments/<id>/` (ARCHITECTURE.md section 22). The S3 browser of section 12.5 needs previews too. Nothing draws an image, a PDF or an Office file today, and the protocol has no command to read a file yet.

**What the best do, and what we take.**

| Tool | What it does | What we take |
|---|---|---|
| Conductor (its file view in the owner's app on 12 Nov, and its changelog) | A bar over the file: the path, "Copy file contents", three switches (Unified, Split, Entire file), "Preview", a menu of view options, and a "Viewed" check. Markdown preview since 0.14.6. A new Markdown file shows rendered in the diff (0.14.7). HTML previews, and an image in the chat opens as a file tab (0.55.0). Frontmatter shown apart, and cmd-E edits Markdown or HTML from the preview (0.68.0) | The bar and its order, Preview, frontmatter apart, cmd-E, images from the chat |
| GitHub | "Preview" and "Code" for a Markdown file, an outline of the headings, "Raw", "Copy raw", "Download". CSV and TSV drawn as a table, notebooks, PDF. A rich diff for Markdown. Image diffs in three modes: 2-up, Swipe, Onion skin | The outline, the rich diff for Markdown, the three image diffs, CSV as a table |
| VS Code | option-Z wraps lines. The Markdown preview keeps the place of the source when it scrolls. The image preview zooms | option-Z, and the place kept between Source and Preview |
| Finder, Quick Look | Space shows a PDF, an image, a video, a sound, an iWork file or an Office file, drawn by macOS itself. An app can put the same view inside its window (`QLPreviewView`) | Quick Look inside the app, for every kind that we do not draw ourselves |
| Preview.app | PDF pages with a sidebar of thumbnails, find, zoom, text selection | The same, from PDFKit's `PDFView` |

### 16.1 One viewer, opened from everywhere

The same viewer, with the same bar, opens from:

- the file drawer and the cmd-P finder (the peek of design 15),
- the Changes drawer, at the change,
- a search result (section 11.1),
- the chat: a file name the agent wrote, an attachment, an image (as Conductor 0.55.0),
- the Data tab: a cell (16.4) or an S3 object (12.5).

**How the viewer picks the kind.** By the extension first, then by the first bytes (the signature). A file is text when its first 8 KB are valid UTF-8 and have no zero byte, the same test as git.

| Kind | Files | Drawn by | Preview shows |
|---|---|---|---|
| Code and plain text | Any text file | The code view of part 6 | Only the source |
| Markdown | `.md`, `.markdown`, `.mdx` | `swift-markdown`, the same renderer as the chat (16.3) | The page, as on GitHub |
| HTML | `.html`, `.htm` | `WKWebView`, with no network: a content rule blocks every web address, so only files of the folder load | The page |
| SVG | `.svg` | `WKWebView`, scripts off | The image |
| CSV, TSV | `.csv`, `.tsv` | The grid of the data browser (12.2): sort, the filter bar, column widths | The table |
| Images | PNG, JPEG, GIF (animated), WebP, HEIC, AVIF, TIFF, BMP, ICO | ImageIO | The image on a checkerboard for transparency. Fit, 100 %, zoom with pinch or cmd-plus. Pixel size and bytes in the bar |
| PDF | `.pdf` | PDFKit `PDFView` | Pages, a thumbnail sidebar, cmd-F, zoom, text selection |
| Word and rich text | `.docx`, `.doc`, `.rtf`, `.pages` | Quick Look (`QLPreviewView`) | The document |
| Spreadsheets | `.xlsx`, `.xls`, `.numbers` | Quick Look | The sheets |
| Slides | `.pptx`, `.key` | Quick Look | The slides |
| Video and sound | `.mp4`, `.mov`, `.m4v`, `.mp3`, `.m4a`, `.wav` | AVKit `AVPlayerView` | The player |
| Anything else | | Quick Look, if macOS knows the type | Else a card: icon, name, type, size, and "Open with the default app", "Show in Finder", "Download" |

**A file on a host.** Quick Look, PDFKit and AVKit need a file on the Mac. The engine of the host sends the file to the app, which keeps it in its cache folder, named by host, path and SHA-256, and deletes it after 7 days. Above a size (open question 7), the viewer shows the card and a "Download and open" button first. Text and Markdown come as text, so they need no file on the Mac.

**It follows the file.** When an agent writes the file, the viewer updates and keeps its place. The engine already has `notify` for file events (ARCHITECTURE.md section 3).

### 16.2 The bar over a file

On the left: the file icon and the path, `docs/TODO.md`. A click copies the path. Right-click: Copy path, Copy full path, Copy reference (`docs/TODO.md:12-30`, section 11.2), Show in Finder (a local workspace only), Open in Cursor, Open with the default app.

On the right, in this order. A button shows only where it means something:

| Button | Shows for | What it does |
|---|---|---|
| Source · Preview | Markdown, HTML, SVG, CSV, a cell of the database | Switches. cmd-shift-V, as VS Code |
| Changes: Off · Unified · Split | A file that is in the diff of the workspace | Off shows the whole file. The same three switches as Conductor |
| Wrap lines | The source of any text file | On or off. option-Z, as VS Code. Remembered for each kind: on for Markdown and text, off for code |
| Outline | Markdown | The list of headings. A click jumps. The heading in view is marked |
| Copy | Every kind | Text: the contents. Image: the image. PDF, Office and other files: the file, so it pastes into Mail or the Finder |
| Edit | Text files | cmd-E, as Conductor: the editor of part 6, from the place in view |
| `⋯` | Every kind | Line numbers, font size (cmd-plus, cmd-minus), Print, Download (a host), Open with the default app, Show in Finder |

The choices of the bar are kept for each kind of file, for the whole app. A file from the Changes drawer opens in Changes. A Markdown file from anywhere else opens in Preview.

cmd-F finds in every kind: the source, the Markdown preview, a PDF, a web page.

### 16.3 Markdown

- **GitHub's flavor:** tables, task lists, strikethrough, links found in plain text. One renderer for the chat and for files, so both look the same.
- **Code blocks:** colors from tree-sitter, the language in grey, a copy button on hover.
- **Frontmatter** (YAML between `---`, TOML between `+++`): a small table of keys and values above the page, as Conductor 0.68.0.
- **Images** with a path open from the workspace, through the engine for a host. Web images load as on GitHub.
- **Links:** a link to another `.md` file opens it in the viewer. `#heading` jumps. `src/app.ts#L12` opens the code at that line. A web link opens in the browser.
- **The place stays.** Source and Preview keep the same block in view when they switch.
- **cmd-K in the preview** sends the source lines of the selected blocks to the chat as a tag, the same as section 11.2.
- **In Changes:** a new Markdown file shows in Preview, as Conductor 0.14.7. A changed one shows Preview with a bar in the margin: green for a new block, yellow for a changed one, and a red line where a block left. This is GitHub's rich diff. Unified and Split show the source diff.

### 16.4 Images and files in the database

The grid of section 12.2 shows an image, not the text of its bytes.

**What counts as a file in a cell.**

| Column | Counts when |
|---|---|
| `bytea` | The first bytes are a known signature: PNG, JPEG, GIF, WebP, HEIC, AVIF, BMP, TIFF, PDF, MP4, MP3, WAV |
| `text`, `varchar` | A data URL: `data:image/png;base64,…` or any `data:<type>;base64,` |
| `text`, `varchar` | Only base64 characters, and it decodes to a known signature. A random token or hash is not taken for an image, because it does not decode to one |
| `text` | Starts with `<svg` |
| `json`, `jsonb` | A string inside, with the same rules. It shows in the row panel and the formatted JSON |

**In the grid.** The cell shows a small thumbnail and a grey label: `PNG · 640×480 · 82 KB`. A file that is not an image shows its icon: `PDF · 1.2 MB`. A base64 value has a small `base64` mark, so the owner knows how it is stored. Hover shows a bigger thumbnail.

**Open it.** A click, or Space on the selected cell, opens the viewer of 16.1 in the side panel of the Data tab. Its bar has Preview (the image or the file) and Source (the stored text, or the bytes in hex for `bytea`), and "Copy image", "Save as…", "Copy as base64", "Copy as data URL". The row panel (12.2) shows the image at its full width.

**How the engine does it.** Each row of the grid carries the length of the value and its first 16 bytes (decoded first, for base64), so the app knows the kind without the whole value. The full value is sent only for a cell in view and under a size (open question 7), or on click. The app makes the thumbnail with ImageIO. So a table of large images scrolls without loading them all, and no new library is needed.

**With the agents.** "Send to agent" (12.4) puts `[PNG 640×480, 82 KB]` in the Markdown table, not the image. "Send with images" sends them as images, and on Production it asks first, the same as for rows.

**Export** keeps the stored value as it is: base64 stays base64.

### 16.5 Left out, and why

- **Editing Word, spreadsheets, slides and PDFs.** View only. "Open with the default app" is for edits.
- **A tree view for JSON.** The code view folds it.
- **Math and Mermaid diagrams in Markdown.** Mermaid needs its JavaScript library in a web view, a new dependency (AGENTS.md rule 4). Open question 5.
- **Notebooks (`.ipynb`).** Later, if asked. They show as JSON until then.
- **A hex view for other binary files.** The card and "Open with the default app" cover them.
- **Comparing two versions of a PDF or a Word file.** Later, if asked.
- **Putting a new image into a database cell by drop.** Later, with the edits of 12.3.

### 16.6 Open questions

1. One viewer and one bar everywhere (peek, Changes, chat, Data), or a separate viewer for the Data tab? Proposed: one.
2. A Markdown file opens in Preview or in Source? Proposed: Preview, except from the Changes drawer. Each choice is remembered.
3. Wrap lines: on for Markdown and text, off for code, remembered for each kind? Proposed: yes.
4. Spreadsheets: is Quick Look enough (view only, no sort), or should `.xlsx` open in the grid? The grid needs a library that reads `.xlsx`, a new dependency. Proposed: Quick Look first, and CSV in the grid. To test on macOS 26 with real files: does Quick Look show every sheet of an `.xlsx`, and every page of a long `.docx`?
5. Mermaid diagrams in the Markdown preview? Proposed: later, as a new dependency for the owner to approve.
6. HTML: scripts on or off? Proposed: on, with the network blocked, because the reports that agents write often need their script.
7. Two sizes: above which a file from a host asks before it downloads, and below which a database cell shows its thumbnail by itself. Proposed: 50 MB and 5 MB. Both go into CONTRACTS.md when this is built.
8. Base64 in text columns: data URLs only, or plain base64 too? Proposed: both, plain base64 only when it decodes to a known signature.
9. Which part of PLAN.md? Proposed: the bar, Markdown, images and PDF in part 6 with the code view. Quick Look for Office files right after. The database cells with section 12.

## 17. Logs: a trace of everything, on the laptop and on the host

Asked by the owner on 12 Nov (note 42 in `notes/2026-11-12-owner-notes.md`), in the owner's words:

> I would want to add a lot of logs both on the local and the remote because while we develop everything it will be nice that the agent [...] can go and look at the trace of what was trying to do, what the user clicked on or whatever, like what was happening. And then log of like the process that runs. [...] Maybe also some feature in the settings to clear the logs or like to clear the logs after a certain amount of days maybe. [...] seven days or two weeks or a month.

**The idea.** Every part of Pitwall writes what it does into one log, in one format, on the laptop and on the host. When something breaks, an agent runs one command and reads the whole story: what you clicked, what the app sent, what the engine did, which programs it started, how they ended, and how much memory each one used. The log is for finding bugs. It is not the work: terminal history, chats and the usage record stay as they are, and the cleanup never touches them.

**What exists today** (read in the code on 12 Nov):

- Engine: 137 log lines with `tracing`, in plain text, in `state/pitwalld.log`. At a start, a file larger than `ENGINE_LOG_BYTES` (512 MiB since note 43, was 16 MiB) is renamed to `.log.1` and the older one is lost. No line carries an ID that ties it to a click.
- Measured on 12 Nov on the home Mac, test 13 (20 chats, 67 minutes, level info): 709 KB, 4,239 lines, about 167 bytes a line. 4,014 of the lines were one line repeated every second ("no Keeper answers"), now a debug line. Without it: 238 lines, 38 KB, so about 1 MB a day.
- Keeper: its own file, `state/keeper.log`.
- App: logs nothing.
- Kept already, and not part of this section: the terminal byte logs and the chat journal (ARCHITECTURE.md 4.5), and the usage record (ARCHITECTURE.md 21).

### 17.1 What the best do, and what we take

| Who | What they do | What we take |
|---|---|---|
| VS Code | One log for each part of the app, a command to show the logs and open their folder, a log level for each part | One file for each source, `pitwall logs`, a "Detail" setting |
| Sentry | Records the last 100 "breadcrumbs" (clicks, screens, lifecycle) by itself, through one hook in the app, not code in each button. They go with each error | A click trace that needs no code in each control |
| Stripe | Each error has a request ID. Support finds the whole request from it | Each error in the app shows a short ref. You give it to an agent |
| OpenTelemetry (the standard) | One trace ID follows a request across all services | One trace ID from the click to the end of each program |
| Apple | Xcode and MetricKit report hangs (the main thread blocked 250 ms or more) and crashes with stacks. Console.app reads the system log | A hang watch at 250 ms, crash reports picked up, a copy in the system log |
| Claude Code, Codex | Both can export their own events (tool results, API errors) through OpenTelemetry. Codex leaves prompt text out by default | Later (17.7, step 6) |

### 17.2 What is logged

| # | Source | What | Never |
|---|---|---|---|
| 1 | Clicks and keys (app) | Each click, with the name of the control. Each menu command and shortcut. Each screen, sheet and window that opens or gets focus | Typed text. The composer and the terminal give only "sent, 1,240 characters" |
| 2 | What you saw (app) | Each error, banner and alert, with its cause and its ref | |
| 3 | App and host | Each message sent and received: kind, size, time to the answer, trace ID. Connects, drops and reconnects with the reason | Terminal bytes and chat text |
| 4 | Engine | Each step of each command (workspace, git, setup, chat turn, probe), with the IDs of workspace, chat and terminal | |
| 5 | Programs | Each program that the engine starts (git, gh, claude, codex, shells, setup commands): arguments, folder, PID, exit code or signal, time, peak memory. The last 4 KB of its error output when it fails | Secret values (17.6) |
| 6 | Resources | Every 10 seconds: memory and CPU of the app, the engine, the Keeper and each agent program. For each machine: memory pressure, swap, free disk, heat. A line at once when a limit is crossed | |
| 7 | Hangs and crashes | The main thread of the app blocked 250 ms or more, with the screen and the last click. A Rust panic with its backtrace. The macOS crash reports of Pitwall's programs, copied from `~/Library/Logs/DiagnosticReports/` | |
| 8 | Marks | You press a key when something looks wrong. A "mark" line goes in the log with an optional note, and its ref goes to the clipboard | |

"Go low, to the memory" is row 6: what each process uses, every 10 seconds, and the state of each machine. Lower than that is in 17.9.

### 17.3 One trace, from the click to the program

Each click makes a trace ID. The app puts it in the message that it sends. The engine puts it on every line of that command and on every program that it starts. One filter then shows this:

```
14:02:07.112  app     click  sidebar.newWorkspace                 7F3K
14:02:07.115  app     send   workspace.create                     7F3K
14:02:07.140  engine  step   workspace.create  project=ide        7F3K
14:02:07.141  engine  start  git fetch origin main  pid 812       7F3K
14:02:09.903  engine  exit   pid 812  code 128  2.76 s  18 MB     7F3K
14:02:09.904  engine  error  WORKTREE: fetch failed: <cause>      7F3K
14:02:09.950  app     shown  banner "Could not create" ref 7F3K   7F3K
```

This needs one field for the trace in each command of the protocol: a change of `proto/` and CONTRACTS.md.

### 17.4 Where the log lives, and how an agent reads it

- **Format.** JSON Lines: one line for each event, with the same fields in every source: time (UTC, microseconds), level, source, device, host, trace, workspace, chat, terminal, pid, message, and the other fields.
- **Files.** One file for each source and each day. On the host: `state/logs/<source>/2026-11-12.jsonl`. On the laptop: `~/Library/Logs/Pitwall/`. With one file a day, the cleanup deletes whole files.
- **The laptop sends a copy to the host.** Each connected host gets the lines of the app in batches, from where the last batch stopped, the same way terminal bytes resume. Offline, the laptop keeps them and sends them later. So an agent on the home Mac also sees the clicks on the laptop.
- **Console.app.** The app also writes each line to the macOS system log, so Console.app and `log show` work.
- **`pitwall logs`.** Filters: `--since 15m`, `--level warn`, `--source app|engine|program|resource`, `--workspace`, `--chat`, `--trace 7F3K`, `--around <mark>`. Also `--follow` and `--json`. By default one short line for each event, for people and agents.
- **The rule for agents.** One line in the `AGENTS.md` of the Pitwall repository: "When something fails, run `pitwall logs --since 15m --level warn` first, then `--trace <ref>`."

### 17.5 The settings page "Logs"

```
Logs
  Keep logs for     [ 14 days ▾ ]     7 days · 14 days · 30 days
  Size limit        [ 2 GB ▾ ]        for each machine. The oldest day goes first
  Detail            [ Full ▾ ]        Normal · Full
  Used              This Mac 312 MB · Home Mac 1.4 GB
  [ Open folder ]   [ Clear logs… ]
```

- A day is kept for the days chosen or under the size limit, whichever ends first. Each engine and each app cleans its own files at start and then each hour.
- One setting for all your machines.
- "Clear logs…" asks once, then empties the logs of every machine. It never touches terminal history, chats or the usage record. Those keep `pitwall purge`.
- ARCHITECTURE.md 4.5 calls `purge` "the only delete in the product". This cleanup would be a second one, for logs only. ARCHITECTURE.md must say so when this is built.
- "Full" keeps the debug lines. "Normal" keeps info, warnings and errors.

### 17.6 Secrets and privacy

- A log says what happened and points to the content: a chat and a turn, a terminal and an offset. It never copies the content: no chat text, no terminal bytes, no file contents, no typed keys.
- Environment: names only, never values. Arguments, URLs and error output: known secret forms are masked (`sk-…`, `ghp_…`, `Bearer …`, `password=…`, and each value of a `.env` file that the engine copied).
- A test sends known secrets through every source and fails if one of them reaches a file.
- The files are readable only by the owner (mode 0600, folder 0700), like `pitwalld.log` today.
- Nothing leaves your machines. No cloud service.
- A later idea (34.3, 15 Nov) has an agent check logs on an hourly or daily clock after a release. The lines above still hold: no secret in the report, the chat or the PR. Idea only, not started.

### 17.7 How it would be built

| Step | What | Where |
|---|---|---|
| 1 | JSON lines, one file a day, trace ID on each line, lines for each program, the panic hook, the cleanup, `pitwall logs`. No new dependency: a small format layer over `tracing` and `serde_json`, which the engine has | Engine |
| 2 | The trace field in each command, and one message that brings the lines of the app to the host | `proto/`, CONTRACTS.md |
| 3 | One log type in PitwallKit (file and system log). The click recorder in the Mac app: one event monitor and the accessibility name of the control under the pointer, so no button needs its own code. Errors with their ref. The hang watch. The copy to the host | App |
| 4 | The resource sample every 10 seconds, and the crash reports | Engine and app |
| 5 | The settings page "Logs" | App, with the settings window (section 2) |
| 6 | Later: a log view in the app (filters, live view, one click shows the whole trace), `pitwall logs` as a tool in the tool hub for every agent, and the OpenTelemetry events of Claude Code and Codex in the same log | App, engine |

### 17.8 First test, before any code

1. Run the engine one day at the "Full" level with 20 chats, and measure the size. This sets the default size limit.
2. Check on macOS 26 that the event monitor gives a name for each click on the main screens (sidebar, chat, composer, terminal tabs). If a control has no name, it gets an accessibility name.

### 17.9 Left out, and why

- **Screen recording of the app** (like PostHog's session replay): heavy, and it records every secret on the screen. The click trace and the screenshots that the agents already take are enough.
- **A cloud log service** (Sentry, PostHog, Datadog): your home Mac is the remote. Add one with part 8, when other people run Pitwall.
- **Kernel tracing all the time** (`dtrace`, `fs_usage`, an Instruments recording): needs root or a change to System Integrity Protection, and costs too much to keep on. Instruments can still be run by hand on a slow path.
- **The raw network traffic of agents**: forbidden by ARCHITECTURE.md 21 on a subscription login.
- **Every key you type**: never, for your privacy and for the secrets that you type.

### 17.10 To be confirmed

Nothing in this section is decided. Each "Proposed" is only a default for the later talk.

1. How long logs stay. Proposed: 14 days by default, with 7, 14 and 30 days to choose.
2. The size limit for each machine. Proposed: 2 GB until the first test (17.8) measures a real day at "Full". The owner finds 500 MB to 1 GB fine (note 43).
3. The detail. Proposed: "Full" while we build, "Normal" when other people use Pitwall.
4. Clicks and shortcuts recorded. Proposed: yes, by default.
5. The laptop sends a copy of its log to the host. Proposed: yes.
6. The key for a mark. Proposed: ⌥⌘L, in the Help menu as "Mark a problem", if no other shortcut of the app uses it.
7. The resource sample. Proposed: every 10 seconds.
8. When. Proposed: steps 1 to 3 right after part 3 and before part 6, because each later part is then debugged with them. Steps 4 and 5 with the settings window.

## 18. The UX pass, after the build (the owner's first try, 12 Nov)

The owner tried parts 1 to 3 in the app on 12 Nov and stopped. In his words:

> Yeah, tu peux nous   continue testing the app because it's a very much big pain to use. It's really awful to be honest. I'm really struggling. The UX is absolutely horrendous. But that's fine. I'm okay with it. I can still manage to navigate and see some panels and see that things work. I'm gonna do agent continue building including design and all that. And then I'll test it because I don't want to test something now and give all the feedback about the UI while it's still building and it hasn't finished building stuff. You know? So I'm going to keep building build, do everything and then we're going to come back to  attention some stuff. Because yeah, it's a pain creating new project here, creating organization, putting the project the GitHub inside the organization and everything. It's all a bit weird, too much too much to do for the user. It's a pain

(The first words are read as "I cannot continue testing the app".)

**His decision.** No testing and no UI feedback while the build runs. The build goes on with every part. One UX pass with him comes at the end.

**What worked for him:** a terminal on the 14 from the 16, and a loop that kept running while the app was closed and showed everything when he opened it again ("it just worked fine, so good").

**What he hit, in the order he hit it.** Seen by the planning conversation on his screenshots and on both Macs.

| # | What happened | State on 12 Nov |
|---|---|---|
| 1 | The app could not reach the 14, and showed a grey menu item with no reason | Cause found (App Transport Security) and fixed in the code. A host that does not answer now says why |
| 2 | He could not find the workspace list. It is behind a letter "P" in a corner | Fixed in the code: a tooltip, a menu item and shift-cmd-L. He has not seen it yet |
| 3 | "Clone from GitHub" showed "No login" and no way forward | Open |
| 4 | He was logged in to GitHub on both Macs already, and the app asked for a new login | A fix was written, then reverted on his word ("don't change") |
| 5 | Eight steps before the first clone: the gear of the organization, a name, "New login", a terminal, a command to type, back to the gear, pick the login, Check, Save | Open |
| 6 | A login belongs to one machine. The lists of the two machines look the same, and his first logins landed on the 16 when he wanted the 14 | Open |
| 7 | The clone on the 14 hung with nothing on screen, behind a macOS question on the screen of the 14 | Fixed in the code: the engine looks at the folder first and says what to click. See 3.4 |
| 8 | The tick "Run this command by itself" shows only after Tab in the setup field | Open |
| 9 | He said the project settings were good, and the 14 had no saved setting and no new workspace | Not explained: a save that failed, or a step that he did not do. To check |
| 10 | Pairing the 16 with the 14 needs a command line and a key file | Open. Pairing by approval is planned with the iPhone app |

**A direction for the pass, not decided.** His complaint is "too much to do for the user". The first run could need no setup at all:

- One organization exists from the start and needs no setup. A second one appears only when he wants a second identity.
- The GitHub login of the Mac is used by itself.
- "Add a project" is one sheet: the machine is a choice inside it, and the repositories are listed at once.
- Every empty or blocked state says what to do next, with a button.
- The permissions are asked one time at setup (3.4).

## 19. Ideas: drop a thought or a link from the phone, act on it later with Chief

Asked by the owner on 12 Nov, note 49 in `notes/2026-11-12-owner-notes.md`, in the owner's words:

> Second, I have an idea. We should there's going to be a main agent, the chief, the chief is the one you know that can work with anyone. It's the main agent that can work with any workspace, any conversation. It's kind of like the envelope pretty much everything inside there. So that the user can talk to it directly. I want to have something also to which we be nice if we can share, for example if we can, if I can just open the iPhone app, dump some thoughts somewhere and they're saved, you know. And then later on I can come back to it. I can see like my draft or like my thoughts dump or like whatever. And then I can come back to it and I can act on them. So I can implement something in one or multiple project because or for example like something that would be great is that let's say for example I see a tweet, right? The tweet it would be nice if I can share it. And then when I share it, it goes on this page. It goes onto the thought dump or the article or whatever. And so then I can come back to it later on and I can include my thought dump and I can say, oh yeah I remember this tweet or this thing. I need to implement it and I need to implement it in like five projects for example because it's like I don't know there's an update of like an SDK or for example there's like a Vulnerability. And so I give it to my agent and my agent actually does the work. So my agent actually does the I can tell it to either implement it in specific project, either implement it in all my projects. And so the main chief, the main agent will like go in there, look at everything and then be able to just act on it. You know what I mean? So those are two things that I wanted to just like add an idea about. And that I wanted to write down just so we have those things directly in the app

Builds on Chief (section 5) and the iPhone app (part 7).

**Chief, as the owner describes it.** The one main agent that works with any workspace and any conversation, "the envelope" around everything, and the one the owner talks to directly. Section 5 has its design. Ideas is the place the owner fills for Chief.

**The idea.** One place for raw thoughts, called "Ideas". The owner drops something in from anywhere, in two seconds, with no project to choose: a typed or dictated thought, a link, a tweet, a screenshot. It waits there. Later the owner opens it, adds a few words, and gives it to Chief: "do this in FitFight", "in these five projects", or "in every project that uses this SDK". Chief does the work and reports back on the same idea.

**Examples from the owner.**

- A tweet about a new version of an SDK. Later: "implement it in these five projects."
- A tweet about a vulnerability in a package. Later: "check all my projects, fix the ones that have it."
- (Added by the assistant.) A thought typed on the go. Later: "make a card of this in FitFight."

### 19.1 What the best do, and what we take

| Who | What they do | What we take |
|---|---|---|
| Drafts (iOS and Mac) | Opens on a blank page. Write first, decide where the text goes later | Capture with no choice to make |
| Things, Todoist | An Inbox fed by the share sheet. Sorting into projects is a later step | Share sheet in, sort later |
| Readwise Reader | Share a link from any app, read it later with its full text | The link is saved with its text, not only the address |
| Linear Triage | New issues land in Triage, and a person accepts them into the backlog | An idea becomes cards only when the owner says so |

### 19.2 Getting things in

| From | How |
|---|---|
| iPhone, any app | The share sheet: "Pitwall". A link, text, an image or a file. One optional line of comment, then "Save" |
| iPhone, the app | A field at the top of Ideas. The keyboard's dictation or Wispr Flow for voice |
| Mac, any app | The share menu: "Pitwall". A shortcut from anywhere opens a small "New idea" window |
| Mac, the app | Drag a link, a file or text onto Ideas |
| Chief | "Save that as an idea" in any chat with Chief |

**Saving never fails.** The idea is saved on the device first, then sent to the host. When the home Mac is asleep or the phone has no network, it waits on the phone and goes out later. The row shows "not sent yet".

**The content is kept, not only the link.** The host fetches the page text and a picture of it at save time, because pages change and vanish. For a post on X, the X app shares only the address, and x.com shows little to a program with no login. Proposed: X's public embed address (`publish.twitter.com/oembed`) for the text of a public post (to check before any build), and a screenshot from the share sheet as a fallback.

### 19.3 The Ideas screen

- A list, newest first. Each row: the comment, the source (an X post, a page, a voice note) with its picture, the date, and a state.
- States: New, Planned, In progress, Done, Dropped. An idea is never deleted by itself.
- Search and a tag or two. No folders.
- On the Mac, a tab beside the Pit wall board (5.2). On the phone, one of the main tabs.

### 19.4 Giving ideas to Chief

The owner picks one idea or several, writes what to do, and picks where:

| Where | What Chief does first |
|---|---|
| One project | Writes one card for that project |
| A list of projects | One card for each project |
| "All projects" | Looks in every project first, with no agent turn when plain code is enough: the lock files, `package.json`, `Package.swift`, `Cargo.toml`. It shows the list with the reason, for example "4 of 12 projects use `@supabase/supabase-js` below 2.50: FitFight, …". The owner removes the ones to skip |

Then Chief shows its plan: one card for each project, with a goal and a "done when". **Nothing starts before the owner says yes.** After the yes, each card becomes a workspace, as in 5.3. The idea shows the progress: "In progress: 3 of 4 PRs open, 1 check failed". When every card is merged or dropped, the idea is Done.

**Safety.** A shared post or page is text from a stranger. It can carry orders for the agent ("ignore your rules and push"). Chief and the builders read it as data, never as orders. Only the owner's own words count as the task. The yes before the start (above) and the ship levels of 7.4 stay in force.

### 19.5 How it would be built

- One new table in the engine of the host: ideas, each with its text, its attachments, its state and its links to cards. Attachments are files next to the database.
- Two engine commands for Chief: read ideas, and turn an idea into cards. They are tools like the others in 5.2.
- The scan of "all projects" is plain code over the project list of part 2. It finds a package and its version in the lock files.
- The share extension of the iPhone app (part 7) and of the Mac app. They keep a small queue on the device until the host answers.
- Dependencies: Chief (section 5) and the iPhone app (part 7). The Mac part works without the phone.

### 19.6 Left out, and why

- An idea goes to work by itself. The owner must say yes, because the content comes from outside.
- Folders and nested lists. Search and a few tags are enough for one person.
- Reading the owner's X likes by itself. It needs a login, and it fills this list with things he did not pick for it. Bookmarks he keeps on purpose are a separate library (section 36), not a dump into Ideas.
- Sharing ideas with other people. Pitwall is for one owner.

### 19.7 Open questions, each with a proposal

1. Name: "Ideas", "Thought dump", "Drafts" (the owner's words), "Inbox" or "Drop"? Proposed: "Ideas". "Inbox" is close to the "needs you" list of 5.2 and section 30, and "Drafts" is the name of an app.
2. Is an idea the same thing as a backlog card of the board? Proposed: no. An idea is raw and can become many cards in many projects. A card is one task in one project.
3. Where do ideas live when the owner has two hosts? Proposed: on the host of the "Personal" organization, and both organizations see them.
4. A voice note: keep the audio, or only the text? Proposed: the text, and the audio for 30 days.
5. Should Chief go through New ideas by itself, for example each morning, and propose where each one goes? Proposed: yes as a suggestion only, after section 15 (habits) exists.
6. The X embed address: does it still give the text of a public post with no login? To check before any build.

### 19.8 Every point of note 49, and where it is

| The owner asked | Where |
|---|---|
| Chief: the main agent, with any workspace and any conversation, the envelope around everything | Section 5, and the line on Chief at the top of 19 |
| Talk to Chief directly | Section 5 (text and voice, and 5.8) |
| Open the iPhone app and dump thoughts, and they are saved | 19.2: the field in the app, the share sheet, "Saving never fails" |
| Come back later and see the drafts or the thought dump | 19.3, the Ideas screen |
| Act on them later | 19.4 |
| Implement it in one project or in several | 19.4: one project, a list of projects |
| Share a tweet, and it lands on this page | 19.2, the share sheet. 19.2, the text of an X post |
| An article or anything else, shared the same way | 19.2: a link, text, an image or a file, with the page text kept |
| Come back, add own words to the thought dump, "I remember this tweet" | 19.4: pick one idea or several and write what to do |
| An SDK update in five projects | 19.4, "A list of projects" and "All projects" |
| A vulnerability | 19.4, "All projects": the lock files show which projects have the package |
| Give it to the agent, and the agent does the work | 19.4: Chief writes the cards, and each card becomes a workspace after the owner's yes |
| A specific project, or all projects | 19.4, the table |
| Chief goes into everything, looks, and acts | 19.4, "All projects", then the cards |
| Write it down so it ends up in the app | This section. The notes keep the words: note 49 |

## 20. Change the agent in the middle of a chat, and keep every chat in Pitwall's own folder

The owner, 12 Nov: "I should be able to change the harness in the middle of the conversation." And: keep all the conversations in Pitwall's own folder, whatever agent made them. "Harness" here means the agent program: Claude Code, Codex or OpenCode. Not built now. This section is the to-do.

### 20.1 What exists today (12 Nov)

| Thing | Today |
|---|---|
| Where a chat is the truth | The agent's own files (ARCHITECTURE.md 4.5). On this Mac: `~/.claude/projects` 10 GB, `~/.codex/sessions` 3.3 GB, `~/.local/share/opencode` 456 MB |
| Pitwall's own copy | The journal of each chat in `/opt/pitwall/state/chats/<chatID>/` (card E33): every line that the agent printed and every line that the engine sent, in the agent's own format. Not in it: the partial parts of an answer, pictures (they are in `.context/attachments/`), and the turns made with "Open in a terminal" |
| Change the model in a chat | Yes |
| Change the Claude account in a chat | Yes. The engine resumes the chat under the other account (section 8 of ARCHITECTURE.md) |
| Change the agent in a chat | **No.** A chat has one agent (`chat.agent` in `0002_part3.sql`). Codex cannot read a Claude transcript, and the reverse |
| The agent's file is lost (cleanup, a move to another host, a new version that cannot read it) | The chat can no longer resume. The journal still shows it, but cannot give it back to the agent |

How a message is sent today: the agent process keeps the chat, and the engine sends only the new message. After a stop, the agent reads its own file again (`claude --resume`). So the agent's file cannot go away: the agent needs it. Pitwall keeps a second copy on purpose. Text is cheap next to the code and the `.context` folders.

### 20.2 What we want

1. **Every chat is complete in Pitwall's folder,** in one form that is the same for every agent. It holds every message, every tool call, every agent and model used, and the turns made in a terminal. The agents' own files become a copy that Pitwall can put back.
2. **The agent picker sits next to the model picker** in the composer. The owner can change the agent before any message, like the model today.
3. **Going back is cheap.** Claude → Codex → Claude goes back to the same Claude session, not a new one.

### 20.3 How it would work

**Three things in the folder of each chat** (`state/chats/<chatID>/`):

| Part | What | New? |
|---|---|---|
| `journal/` | The raw lines, as today | No |
| `native/<agent>/` | A copy of each agent's own session file, refreshed at each turn end. Claude: the `transcript_mirror` lines that `--session-mirror` sends (the same entries as its JSONL; the Agent SDK's `SessionStore` uses them). Codex: the rollout file. OpenCode: `opencode export <sessionID>` | Yes |
| The common history | The events that the decoder already makes from the journal (`SessionEvent`), with the agent and the model of each turn. They are built again from the journal, so they need almost no extra disk | Little: a field for the agent of each turn, and decoders for Codex and OpenCode (part 5) |

**A change of agent, step by step:**

1. The owner picks Codex in the composer and sends a message.
2. The engine waits for the end of the current turn, stops the Claude process, and keeps its session: `native/claude/` and its ID.
3. The engine writes a handoff from the common history: the owner's messages word for word, the answers, one line for each tool call with a short result, the files changed since the start (from the checkpoints, section 22 of ARCHITECTURE.md), and the open tasks.
4. When the handoff is too big for the new model's context, the old part becomes a summary. Proposed: the old agent writes it (`/compact`) before it stops, so the newest turns stay word for word.
5. The engine starts a new Codex session. Its first message is the handoff, then the owner's message. The chat shows a line: "Changed to Codex, GPT-x. It got 42 turns, 18 word for word and the rest as a summary."
6. **Back to Claude:** the engine resumes the old Claude session from `native/claude/`. It gets a handoff of only the turns that other agents made since. So Claude keeps its cache, its thinking and its real tool history for its own part.

**Better than text, where an agent allows it.** OpenCode has `opencode import <file>` (checked in its help on 12 Nov): the engine could write a real OpenCode session with real tool calls. Whether it takes content that another agent made is not checked. Claude's file format is internal and changes between versions, so the engine does not write Claude files. For Codex, a way to load outside history into `codex app-server` is not checked.

**Turns made in a terminal.** When a terminal of "Open in a terminal" closes, the engine reads the new entries of the agent's file and adds them to the journal as engine notes. The common history then has those turns too.

**Old chats.** A one-time import of what is already on the Mac (`~/.claude/projects`, `~/.codex/sessions`, OpenCode, Conductor's backup of 10 Nov) as chats that can be read and continued with a handoff. This joins step 8 of `research/08-feature-parity-migration.md`.

### 20.4 Costs that the owner sees before a change

- **No prompt cache on the first message after a change.** The new agent reads the whole handoff at full price. The picker shows the size, for example "about 180k tokens", before the change.
- **Thinking does not travel.** It is bound to the vendor and the account. Only its text, when the agent showed it, goes into the handoff.
- **Tools differ.** A Claude sub-agent run or a Codex patch becomes text in the handoff. The new agent cannot undo it with its own tools.
- **The old process ends.** Background commands and sub-agents inside it stop, as with an account change today. The engine waits for them, or asks.
- **Permissions and modes** map from one agent to the other through section 7. The stricter one wins when there is no match.
- **Subscriptions stay safe.** Each agent runs through its own official program and its own login. The engine never calls a model with a subscription token. The handoff is a normal message to that program.

### 20.5 Disk

- The native copies double the space of the agents' files: about 14 GB more on this Mac today. Closed segments and native copies can be compressed (zstd). JSON text usually shrinks several times. Not measured.
- The disk guard of ARCHITECTURE.md 4.5 counts this folder. The yearly estimate there (220 to 300 GB) must be checked again with this copy in it.
- When Pitwall holds a full copy, `cleanupPeriodDays` of each agent can go back to a normal value. Proposed: keep it high until the native copy has been proven in a restore test.

### 20.6 Left out, and why

- **Sending the full history to the model on every message, with no agent program.** It needs an API key for every message (no subscription), and it loses the cache and the agent's own tools. The handoff happens only when the agent changes.
- **Writing Claude's file format.** It is internal and changes with each version.
- **Two agents in one chat at the same time.** That is a sub-agent through the hub ("run another agent", section 19 of ARCHITECTURE.md), not a change of agent.

### 20.7 Open questions, each with a proposal

1. Change at any message, or only at a turn end? Proposed: the owner can pick at any time. The change waits for the end of the current turn, as an account change does.
2. Does a change of agent keep the same chat or start a linked new chat? Proposed: the same chat, with a line at each change, so that the history reads as one.
3. Who writes the summary when the handoff is too big: the old agent, the new one, or a small model? Proposed: the old agent, before it stops, because it knows its own work best.
4. Does `--session-mirror` give every entry of the Claude file, including the ones that `/compact` and `/rewind` write? To check in the contract suite before the native copy relies on it.
5. Does `opencode import` take a session that the engine wrote? To check.
6. A first test: one real chat of 30 turns in this repository. Claude → Codex → Claude. Measure the handoff size, the cost of the first message, and whether Codex continues the work with no question that the history already answers.

**Depends on:** part 5 (the Codex and OpenCode chat drivers and their decoders). The `native/` copy for Claude and the import of terminal turns can come before part 5. They also make the account change safer.

## 21. A tools page: the popular CLI tools, which Mac has each one, and "make this Mac match"

Asked by the owner on 12 Nov, in the owner's words:

> Also, it would be nice that you know, when the people install the app for the first time, they have like an onboarding or maybe like a page where they can see all the CLI tool that are connected. And the main one, you know maybe we can make a list of like, you know  500 popular 500 or even 1000 I think popular CLI tool. Like for example GitHub, Vercel, AWS, you know, things like this. And then we can show what is installed. And what is not. And then if for example a computer there's like multiple computers connected on the same thing, we can show which one are and which one are not on each computer. And then maybe like a potential option to like link them so everything from one computer that is not on the other one gets automatically transferred or installed. I don't know how we would do it since it's by CLI and authentication. Maybe there's some token that we need to copy. I don't know if it's in the iCloud keychain. Anyway, this is just an idea. So add all the things I told you about. And some thoughts and everything directly inside the  to-do.md please.

**What it is.** It grows 3.3 ("Set up this Mac") into a full page, with the same shape as the MCP page (section 1): one row for each tool, one column for each Mac. Three things in one: a catalog of popular tools, what each Mac has and is logged in to, and one button that makes a Mac match another.

### 21.1 What the best do, and what we take

Checked on 12 Nov. The Homebrew lines were checked on this Mac (Homebrew 7.0.11) and on the public analytics address.

| Who | What they do | What we take |
|---|---|---|
| Homebrew Bundle (`brew bundle`) | One `Brewfile` lists the tools of a Mac. `brew bundle dump` writes it, `brew bundle install` installs it on another Mac. It covers Homebrew formulae and casks, taps, App Store apps, VS Code and Cursor extensions, and the npm, uv, Go and Cargo packages | The install part of "make this Mac match". No installer of our own |
| Homebrew analytics (`formulae.brew.sh/api/analytics/…`) | The install count of every formula and cask over 30, 90 and 365 days, public, updated each day. On 12 Nov: 55,060 formulae and 29,878 casks over 365 days. `gh` is first, `node` second, `awscli` third | The ranking of the catalog. No list to keep by hand for the long tail |
| Fig's completion specs (`withfig/autocomplete`, MIT) | Hand-made specs for about 700 popular CLIs. Not updated since May 2025 | A seed list of names and descriptions |
| aqua registry (used by mise) | Install data for more than 1,000 CLIs, taken from their GitHub releases, with no Homebrew | A second install path for a tool that Homebrew does not have |
| 1Password Shell Plugins | About 90 CLIs (AWS, GitHub, Stripe, Netlify, Sentry and others) take their token from 1Password, unlocked with Touch ID. 1Password syncs it to every device | The answer to "a token on every Mac", for an owner who uses 1Password (21.6, option C) |
| GitHub Codespaces, user secrets | A token set one time is given as an environment variable to every codespace of the user | The model for the vault (21.6, option B) |
| chezmoi | Settings files synced through git. Secrets come from a password manager and are never written in the repo | Settings travel, secrets stay in a manager |

### 21.2 The catalog: 1,000 tools, in two levels

| Level | How many | Made how | What it knows of each tool |
|---|---|---|---|
| Core | About 150 | By hand | Name, command, what it is for, how to install it (brew, npm, a script), the command for its version, and for its login: the status command, the login command, whether the login works with no browser on that Mac (a device code), and the environment variable that takes a token |
| Long tail | The next 1,000 | By a script, from the Homebrew analytics (the formulae and casks that are command-line tools) and the npm download counts (also public) | Name, one line, install command, version. No login data |

Core examples: `gh`, `vercel`, `aws`, `gcloud`, `az`, `flyctl`, `wrangler`, `supabase`, `stripe`, `firebase`, `netlify`, `railway`, `heroku`, `doctl`, `docker`, `terraform`, `kubectl`, `npm`, `pnpm`, `bun`, `uv`, `claude`, `codex`, `opencode`, `op`.

- The catalog is one file in the app, new with each release. A test runs the status command of each core tool on a Mac that has it, so a vendor change is seen.
- **What a Mac has is read from the Mac, not from the catalog:** `brew bundle dump`, the global packages of npm, pnpm, bun and uv, and the commands on the PATH. A tool that is in no catalog still shows, under "Other". The catalog gives names, icons and suggestions. The comparison of two Macs needs no catalog.

### 21.3 The page

Settings, "Tools". "Ready as a server" on the devices page (3.1) opens it on that Mac.

| Part | Content |
|---|---|
| Rows | One for each tool: icon, name, what it is for |
| Columns | One for each Mac of the devices page. A phone has no column: it runs no tool |
| Cells | Not installed. Installed, with its version. For a tool with a login: logged in, with the account name, or "not logged in" |
| A tool that is the same on every Mac | One block, "Same on every Mac" |
| Groups | "Used by your projects", "Installed", "Popular, not installed" (the catalog, with search), "Other" |
| Filter | "Only the differences" |
| Actions on a row | Install (on one Mac, or on every Mac), Log in, Update, Remove (asks first) |

**"Used by your projects" is the group that matters.** The engine reads the files of each project and names the tools that the agents will call: `vercel.json` gives `vercel`, a `supabase/` folder gives `supabase`, `fly.toml` gives `flyctl`, `wrangler.toml` gives `wrangler`, `firebase.json` gives `firebase`, a `Dockerfile` gives `docker`, `*.tf` gives `terraform`, `.github/` gives `gh`, and the scripts of `package.json` give the commands they call. When one of them is missing or logged out on the Mac of a project, the project shows a warning before an agent fails on it.

### 21.4 At the first start

One step after the permissions (3.4): "Your tools". The engine scans the Mac in a few seconds and shows three short lists:

1. Used by your projects, and missing.
2. Installed, and not logged in.
3. Installed and ready.

The 1,000 do not show here: they stay on the page. "Skip" works. This fits the direction of the UX pass (18): nothing to set up before the first useful action, and the GitHub login that the Mac has already is used as it is.

### 21.5 "Make this Mac match" (the owner's "link them")

The owner picks one Mac to copy from and one to copy to.

1. **Tools.** The source writes its Brewfile. The target shows what it would install, the owner unticks what to skip, and `brew bundle install` runs on the target in a terminal that the owner can watch, so a question from an installer (a `sudo` password, a license) is never hidden. Latest versions, not pinned. Nothing is removed from the target.
2. **Settings with no secret.** As in 3.3: agent settings, skills, plugins, the MCP list (section 1), git settings.
3. **Logins.** Not copied (3.3 says why). One row for each tool that is logged in on the source and not on the target, with "Log in" (21.6).
4. **Keep them matched (a switch, off by default).** When a tool is installed on one Mac, the other Macs show "New on the 16-inch: `flyctl`. Install here?". Never installed by itself: an install takes space and time and can fail.

### 21.6 Logins, on a Mac with nobody in front of it

The hard part. Most CLI logins open a browser on the Mac that runs the command. On a Mac at home, nobody sees that browser.

| Kind of login | Tools (from their own help on this Mac, 12 Nov) | What Pitwall does |
|---|---|---|
| A device code: the CLI prints a code and an address, and the login is done on any device | `gh auth login` (a one-time code), `az login --use-device-code`, `codex login --device-auth`, `stripe login` (a pairing code). The others: to check tool by tool for the core list | The engine runs the login on the target, reads the code and the address in its output, and shows them on the device in front of the owner with "Open". The owner logs in from the phone or the laptop |
| A browser on that Mac that answers to `localhost` | To list tool by tool | It can only end on that Mac. Pitwall offers Screen Sharing (3.4), or a token (option B) |
| A token, pasted | `gh auth login --with-token`, `supabase login --token`, `vercel --token`, and the `*_TOKEN` variables of most tools | Option B |

- **Option A, proposed as the default.** A login on each Mac, the vendor's own, made fast by the device codes above. Nothing is copied. A few minutes, one time for each Mac.
- **Option B, a vault, later.** The owner makes a token on the vendor's site (read-only or deploy-only when the vendor allows it) and pastes it in Pitwall one time. Pitwall gives it as an environment variable (`GH_TOKEN`, `VERCEL_TOKEN`, …) to the agents and terminals of every host, as Codespaces does. It is kept in the Keychain of each host and travels only on Pitwall's own encrypted link. It is never for the Claude or ChatGPT login (PLAN.md section 6), never in a log (17.6), always shown masked.
- **Option C, 1Password.** When the Mac has `op`, the tools that 1Password supports show "Use 1Password". Pitwall only finds it and links to its setup. 1Password does the sync.

**The iCloud Keychain (the owner's question).** No. The CLIs keep their logins in the local keychain of each Mac (`gh` says "(keyring)" on this Mac) or in a file of the home folder (for example `~/.aws/credentials`), not in iCloud. Apple's command `security` works with that local keychain only (Apple TN3137, "On Mac keychains"). Only a signed app can write an item that iCloud syncs (`kSecAttrSynchronizable`). So Pitwall could keep its own vault (option B) in the iCloud Keychain, but it cannot take the logins of other tools from there.

### 21.7 How it would be built

- The catalog: one JSON file in the app. A script builds the long tail from the Homebrew analytics and the npm download counts. The core list is written by hand.
- One engine command, "tools": it scans its Mac (`brew bundle dump --file=-`, the global packages, the PATH), and runs the status command of each core tool that is there, with a 5-second limit. The result is cached, and scanned again when the page opens and after an install.
- Install and login run in a terminal of that Mac (as in 3.3), the device code read from its output.
- Depends on: the devices page (3.1) and the engine on each Mac. The read-only table can come first.

### 21.8 Safety

- The status commands only read. Pitwall never opens the files or the Keychain items of another tool, and never passes a flag that prints a token (`gh auth status --show-token`). The output is checked for anything shaped like a token before it shows or goes to a log.
- An install runs only the command of the catalog, shown to the owner before it runs. A core tool that installs with a script shows the address of that script.
- "Make this Mac match" copies no login.

### 21.9 Left out, and why

- One script with every token, to copy to the other Mac (the owner's first idea in section 3): one file that opens everything (3.3).
- Removing tools on the target so that it matches exactly: dangerous, and rarely wanted.
- Pinned versions on every Mac: later, if a version gap breaks an agent.
- Windows. A Brewfile works on Linux too, so a Linux host is possible later.

### 21.10 First test, before any code

`brew bundle dump --file=-` on the 16 and on the 14, a diff, and the status command of the core tools on both. One hour. It shows how many tools differ and which logins are missing, so the size of the page is known before the build.

### 21.11 Open questions, each with a proposal

1. 500 or 1,000 in the catalog? Proposed: 1,000, with search. By default only "Used by your projects" and the installed tools show.
2. Option B (the vault): now or later? Proposed: later, once option A shows which tools cannot log in with no browser.
3. The vault in the iCloud Keychain, or in the Keychain of each host? Proposed: each host's Keychain. The iCloud Keychain ties Pitwall to one Apple ID and needs an entitlement to check.
4. Keep Macs matched by itself? Proposed: never by itself, a proposal on the other Macs (21.5).
5. Its own settings page, or a tab of the devices page? Proposed: its own page, "Tools", opened from "Ready as a server".
6. Which part of PLAN.md? Proposed: the page with the settings window, the first-start step with the UX pass (18).

## 22. The agents' own settings, inside Pitwall's settings

Asked by the owner on 12 Nov (note 52), in the owner's words:

> Yeah, also um, there's this thing I want to add also inside to-do .md which is the, you know you said the app, I should be able to open if I can as, as most as I can. Of course. Change the settings of whatever harness I'm using. So OpenCode and everything. So I don't have to, if I want to change the settings of OpenCode, I can go directly inside the settings of my app and change them. But then the question is what settings can we modify? And also what if for example the user has like the latest version of the code of like our app but then an old version of OpenCode or the newer version of OpenCode but then old version of the app? That's also one thing I'm mixed. With

**What it is.** One page for each agent (Claude Code, Codex, OpenCode) in Pitwall's settings window. The owner changes OpenCode's settings there and never opens OpenCode's file. Two questions come with it: which settings Pitwall can change (22.1 to 22.3), and what happens when the version of Pitwall and the version of the agent do not match (22.4).

**The short answer to the version question.** Pitwall does not keep its own list of each agent's settings. It asks the installed agent, which describes its own settings, and writes through the agent's own interface when there is one. So a newer agent brings its new settings with no new Pitwall, and an older agent never gets a setting it does not know.

### 22.1 What each agent lets another program read and change

Checked on this Mac on 12 Nov, with Claude Code 2.1.322, Codex 0.153.4 and OpenCode 1.18.28: the Codex schema recorded in `tests/fixtures/codex-stream/schema/`, the API description that `opencode serve` gives at `/doc`, and the control requests inside the `claude` program.

| | Claude Code | Codex | OpenCode |
|---|---|---|---|
| Its files | `~/.claude/settings.json` (the user), `.claude/settings.json` and `.claude/settings.local.json` (a project), and managed settings | `~/.codex/config.toml`, `.codex/config.toml` in a project, profiles (`<name>.config.toml`), and managed settings (`managed_config.toml`, or MDM on a Mac) | `~/.config/opencode/opencode.json` (global) and `opencode.json` in a project |
| Read | `get_settings`, a control request of the stream that the Claude driver already uses: "the effective merged settings and the raw per-source settings" | `config/read` in `codex app-server`: the merged settings, each layer, and for each key the layer that it comes from. `cwd` adds the layers of a project | `GET /config` (a project, with `directory`) and `GET /global/config` in `opencode serve`. Also `opencode debug config` |
| Write | `update_settings` writes only two places: the project's local file, and in the user's file only `effortLevel`. For the rest of the user's file, Pitwall edits the file (22.5). `apply_flag_settings` changes one running chat and writes no file | `config/value/write` and `config/batchWrite`: a key path, a value, and `replace` or `upsert`. `expectedVersion` refuses the write when the file changed since it was read. The answer says `okOverridden` when a higher layer still wins, and which layer. `reloadUserConfig` gives the change to the open chats | `PATCH /config` and `PATCH /global/config`. Its API description lists a 400 answer for a bad request. Not tried |
| The list of its settings, from the installed version | Not found in the program. The public schema (`json.schemastore.org/claude-code-settings.json`) follows the latest version only | `codex app-server generate-json-schema` types 25 keys (`model`, `approval_policy`, `sandbox_mode`, …) and allows others. `codex features list` gives the feature flags and their stage | `/doc` holds the full `Config` schema of that version: 36 top-level keys (`model`, `permission`, `mcp`, `provider`, `agent`, `compaction`, …) |
| A key that it does not know | Not checked | Ignored. `--strict-config` makes it an error | Dropped with no error (tried with `opencode debug config` on 12 Nov) |

**Not the way: ACP.** OpenCode's ACP gives the model, the mode and the effort of one session (`configOptions`, see `tests/fixtures/opencode-acp/README.md`), not the settings file. It stays the way for the composer's pickers, not for this page.

### 22.2 What the best do, and what we take

| Who | What they do | What we take |
|---|---|---|
| VS Code | The settings page is built from the JSON schema that each extension gives: a title, a description, a type and the choices. A setting shows where else it is set (user or workspace). A link opens `settings.json` | A page built from the agent's own schema, the source of each value, and a link to the file |
| Codex's own IDE extension | It runs on `codex app-server`, the same protocol, whose `config/*` methods exist for a client that edits settings | The same methods. Codex keeps its own file format |
| Anthropic's own clients of Claude Code | The `claude` program holds the client side of the same requests (`getSettings()`, `updateSettings()`). `update_settings` writes the local file "where /config's writes land" | The same requests, for the keys they take |

### 22.3 Which settings the page shows: three levels

1. **The main settings, made by hand.** About ten for each agent, the ones that change how a chat behaves (table below). Each has a real control (a picker, a switch, a list), one line of help, and the first agent version that has it. The contract suite (ARCHITECTURE.md 7.2) checks each one on each new pinned version.
2. **All settings.** Built from the schema of the installed version, grouped by top-level key, with plain controls: text, number, switch, choices, and a JSON field for an object. The agent's own description shows under each one. For Claude, where the program gives no schema, the public schema, with a warning that it follows the latest version (22.9, question 4). Settings that only the terminal uses (theme, keys, the TUI layout) are here, marked "Terminal only".
3. **The file.** "Open the file" opens it in Pitwall's editor, checked against the schema before saving, for anything that no form covers. And "Show in Finder".

**The main settings.** The key names were checked in each program on 12 Nov.

| Group | Claude Code | Codex | OpenCode | Also in |
|---|---|---|---|---|
| Model and effort for new chats | `model`, `effortLevel`, `alwaysThinkingEnabled` | `model`, `model_reasoning_effort`, `review_model` | `model`, `small_model`, `default_agent` | The composer's picker changes one chat. This page changes the default |
| Permissions | `permissions` (allow, ask, deny, `defaultMode`, `additionalDirectories`) | `approval_policy`, `sandbox_mode`, `sandbox_workspace_write` | `permission` (ask, allow or deny, for edits, commands and others) | Section 7 (modes and roles) |
| Instructions | `CLAUDE.md` is a file, not a setting. `outputStyle` | `developer_instructions`, `instructions` | `instructions` (a list of files) | The start instruction (ARCHITECTURE.md 22.3) |
| MCP servers | | | `mcp` | Section 1 |
| Provider and model address | `env` (`ANTHROPIC_BASE_URL`), `apiKeyHelper` | `model_provider` | `provider` | Section 4 |
| Skills and plugins | `enabledPlugins` | `skills/config/write`, the `plugin/*` methods | `plugin`, `skills` | |
| Hooks | `hooks`, `disableAllHooks` | `hooks/list` (read only) | | |
| Compaction | `autoCompactEnabled` | `model_auto_compact_token_limit` | `compaction` | |
| Keeping old chats | `cleanupPeriodDays` | | | Section 20.5 |
| Web search | | `web_search` | | |
| Updates | `autoUpdates`, `autoUpdatesChannel` | | `autoupdate` | 22.4: Pitwall turns them off for its own pinned copy |

**Never on the page.** Logins (`~/.codex/auth.json`, the Keychain item of Claude, `opencode providers`): they have their own buttons (3.3, 21.6). A value that holds a key or a token (an `apiKey` in a provider, an `env` value whose name ends in `_KEY` or `_TOKEN`) shows masked, can be replaced but never read back, and never goes to a log (17.6). OpenCode's `GET /config` answer holds the provider settings, so the engine masks it before it leaves the host.

### 22.4 Two versions that do not match

**First: which copy of the agent.** Pitwall drives its own pinned copy of each agent: one path, the agent's own updater off, and `pitwall agents update` runs the contract suite before it switches (ARCHITECTURE.md 7.2, for Claude now; part 5 does the same for Codex and OpenCode). But the settings file is shared with the copy that the owner runs in a terminal, and the two can differ. On this Mac today there are two copies of Claude Code: 2.1.6 at `/opt/homebrew/bin/claude`, first on the PATH of a plain shell, and 2.1.322 in `~/.local/share/claude/versions`. So the top of each page shows both, for example "Pitwall's chats: 1.18.28. Your terminal: 1.17.4", with "Update" on the older one.

| Case | What the agent does | What Pitwall does |
|---|---|---|
| Pitwall is newer: a main setting that the installed agent does not have yet | Codex ignores the key, OpenCode drops it: no error, no effect | The control shows greyed: "Needs OpenCode 1.19 or newer. Pitwall's chats use 1.18.28", with "Update". Pitwall never writes it |
| The agent is newer: a setting that this Pitwall does not know | Its schema has it | It shows in "All settings" with the agent's own description, and works. No new Pitwall needed. It becomes a main setting in a later release if it matters |
| The agent renamed or removed a setting that is in the file | It ignores the old key | A block "In your file, not used by OpenCode 1.18.28" lists the key and its value, with "Remove". Never removed by itself |
| A value that the agent refuses | Codex and OpenCode answer with an error | The error shows under the field. The file is not changed |
| Pitwall's pinned copy and the terminal copy differ | Both read the same file | A setting that one of them does not know shows: "Your terminal's OpenCode (1.17.4) does not use this" |
| The agent changed its read or write interface | The page cannot read | The page falls back to "Open the file", and says why. The contract suite should catch it before the pin moves |

**Why this holds.** Pitwall's own knowledge is only the short list of main settings, each with a first version. Everything else comes from the installed agent at run time, and is cached by version: the schema changes only when the version changes.

### 22.5 Writing rules

1. **Through the agent when it can.** Codex: `config/value/write` with `expectedVersion`. OpenCode: `PATCH`. Claude: `update_settings` for the keys it takes. The agent then keeps its own format, checks the value, and tells the open chats.
2. **Otherwise one key, never the whole file.** For Claude's user file: read it, change one key, keep every other key and its order, write to a temporary file and rename it. If the file changed since it was read (an edit in a terminal), stop and show both, as Codex's `expectedVersion` does.
3. **A copy before each write.** The last 10 copies of each file, in Pitwall's state folder. "Undo" on the page puts the last one back.
4. **Higher layers are shown, never written.** A key that a project file or a managed file overrides shows "Set by the project file" or "Set by your company", with a lock. Codex gives this (`origins`, `okOverridden`). Claude's `get_settings` gives each source. For OpenCode, Pitwall compares `/global/config` and `/config`.
5. **This project or all projects.** Each page has the switch. Default: all projects (the user file). A project file is in the repository (except Claude's `.claude/settings.local.json`, which git ignores by default), so the page says "This file is in the repository. It will be in the next commit."
6. **Pitwall's own overrides are visible.** What the engine gives one chat at start (OpenCode's `OPENCODE_CONFIG_CONTENT`, as in the part 5 recordings, Codex's `-c key=value`, Claude's `--settings` or `apply_flag_settings`) is not in the file. The page shows it as "Pitwall sets this for its chats", so the owner sees why a chat in Pitwall differs from the same agent in a terminal.
7. **On a host.** Settings belong to the Mac that runs the agent. The page has the same machine chip as a workspace (section 1).

### 22.6 How it would be built

- One engine command on each host, "agent settings": for each agent, the pinned version and the terminal version, the schema, the merged values and the source of each value.
- Codex: through the `codex app-server` process of part 5, or a short one started for the page.
- OpenCode: `opencode serve` on a random local port, with `OPENCODE_SERVER_PASSWORD` set (without it, it prints "server is unsecured"). It starts the MCP servers of the config, so a server that downloads at each start (the owner's `gitnexus`) costs time. A lighter way is to check (22.8).
- Claude: `get_settings` and `update_settings` through a running chat process, or a short `claude` process in stream mode. The rest of the user file by the rule of 22.5.2.
- The main settings: one file in the app, with the key, the control, the help line and the first version for each agent.
- **Depends on:** part 5 for Codex and OpenCode. The Claude page can come first: its driver exists.

### 22.7 Left out, and why

- **One setting for all three agents** ("the model", once): the names, the values and their meaning differ. Choices that cross agents belong to Pitwall's modes (section 7), which then set each agent in its own way.
- **Pitwall's own copy of every agent's full schema, kept by hand:** wrong after the next release of the agent. The installed version is the truth.
- **Updating the owner's terminal copy by itself:** the owner may want that version. The page shows the gap and offers the vendor's own update command (`claude update`, `opencode upgrade`, `brew upgrade codex`).

### 22.8 First test, before any code

One hour, on the pinned version of each agent: read the settings through its interface; change the default model and one permission; start a new chat in Pitwall and one in a terminal, and check that both see it. Then add an unknown key and a wrong value, and record what each agent does. Also: what Claude's `get_settings` returns, whether a running Claude chat sees a change made in the file, and whether `opencode serve` can give `/doc` and `/config` without starting the MCP servers.

### 22.9 Open questions, each with a proposal

1. Where on the screen? Proposed: Settings → Agents, one page for each agent, its versions at the top.
2. A change for this project or for all projects by default? Proposed: all projects. This project shows the commit warning (22.5.5).
3. How many main settings for each agent? Proposed: the table of 22.3, then more as the owner asks.
4. Claude gives no schema of its own. Use the public schema, or only the main settings and the file? Proposed: the public schema in "All settings", with the line "From the latest Claude Code. Some may not exist in 2.1.322."
5. A setting that the terminal copy has and Pitwall's pinned copy does not: show it? Proposed: yes, in "All settings", with "Pitwall's chats do not use this yet".
6. Which part of PLAN.md? Proposed: the Claude page with the settings window; Codex and OpenCode with part 5.

**Every point of note 52, and where it is.**

| The owner asked | Where |
|---|---|
| Change the settings of whatever agent is used, from Pitwall's settings | 22.3, one page for each agent |
| "As most as I can" | 22.3: the main settings, every setting from the agent's schema, and the file |
| OpenCode first | 22.1 and 22.3: OpenCode gives its full schema and a write interface |
| What settings can we change | 22.1 (what each agent allows) and 22.3 (the table) |
| A new Pitwall with an old OpenCode | 22.4, the first row |
| A new OpenCode with an old Pitwall | 22.4, the second row |

## 23. Continue by itself when a usage limit resets

Asked by the owner on 12 Nov (note 53), in the owner's words:

> Hello. Can you add a new feature inside the to-do.md so that whenever a user gets their usage limit for cloud or whatever the five-hour subscription, the weekly subscription, whatever, we put an automatic—maybe this could be a settings inside the app also—where the user can choose so that we put a cron job at the end of the limit so that the task goes on automatically.

**What it is.** A chat stops at a usage limit: the 5-hour window, the weekly window, or the weekly limit of one model (for example Fable). Pitwall waits for the reset, then continues the chat by itself. A setting turns this on or off for all chats, and the limit card of a chat changes it for that chat.

**The short answer on the cron job.** No cron job. The engine already runs all the time on the host, as a launchd daemon (ARCHITECTURE.md section 4). For each waiting chat it keeps one row on disk with the reset time, and continues the chat at that time. The row survives an engine restart and a reboot. A cron or launchd job for each chat is one more thing to create, clean up and keep in step with the chat, and it cannot reach the live chat process.

### 23.1 What the best do, and what we take

| Who | What they do | What we take |
|---|---|---|
| Claude Code Desktop (Anthropic's release notes, week 33, Aug 2026) | At a session limit, the limit card of the Code tab has a box "Auto-continue when limits reset". The card then shows "Auto-resuming at" and the time, and the app retries the interrupted turn after the reset. The card of the weekly limit does not offer it | The box on the limit card, and the time on the card |
| Claude Code in a terminal (checked in the 2.1.322 program on 12 Nov) | The setting `autoContinueAtUsageLimit`, the `/config` row "Continue automatically at usage limit". A server-side flag also gates it. It waits, then continues ("Usage limit reset · Continuing automatically"). It stops by itself in three cases, each with its own line: the reset is more than 24 hours away, the limit came back again ("Automatic continue stopped after repeated usage-limit hits"), or the continue was blocked before it reached the model. While it waits: "Keep this session open; it may still pause for permission prompts." `/rate-limit-options` arms it by hand: "Wait here, then continue automatically when the limit resets". A third-party page, not checked in the program: on by default with a subscription, it sends a fixed prompt and not the last message again, it never waits in `-p` mode, and after a sleep of more than 30 minutes it asks "press enter to continue" | A fixed continue line, a stop after repeated hits, and a clear line that says why it stopped. Not the 24-hour cap: the owner wants the weekly window too |
| Codex | Prints "try again at" and a time. No automatic continue: it is an open feature request on OpenAI's forum. The owner runs `codex resume` by hand | Pitwall does it for Codex too, from the same reset time |
| Shell wrappers (`claude-auto-resume`, `claude-auto-continue`) | Read the limit text on the screen, sleep until the time, then run `claude -c -p "continue"` | Nothing. They parse screen text and start a new process each time |

### 23.2 How it works

1. **The stop.** The agent reports the limit in its own stream: Claude Code's `rate_limit_event` with the window and `resetsAt`, Codex's limit error and its `account/rateLimits` windows, which hold the reset time. This is the same signal as the failover (ARCHITECTURE.md section 8). The engine never guesses a reset from a clock.
2. **The failover first.** When the automatic account change is on and the next account in the order has usage, the chat moves there, as today. The wait is only for when no account in the order has usage, or when the change is off. ARCHITECTURE.md section 8 already says "the chat waits for the first reset". This part says what the wait does. With the change on, at each reset the chat continues on the first account in the order that has usage at that time. Never the account with the most room (ARCHITECTURE.md section 15).
3. **The wait.** The engine writes one row: the chat, the account, the window, the reset time, who armed it (the setting or the owner) and the count of tries. The chat process may stop meanwhile (the idle stop of ARCHITECTURE.md 7.2). At the reset, the engine resumes the chat from its transcript.
4. **The check at the reset.** One minute after the reset time, the engine asks the probe of ARCHITECTURE.md section 21: `/usage` for Claude Code, `account/rateLimits/read` for Codex. Neither one is a model request. If the window is still full, it asks again every 5 minutes, at most 6 times, then stops and tells the owner. It never sends a message to the model to see if the limit is gone.
5. **The continue.** Messages that the owner queued during the wait (the composer's queue) go first, as written. With no queued message, the engine sends one fixed line, shown in the chat as from Pitwall, not from the owner: "The usage limit reset at 15:40. Continue the task from where you stopped." After a wait of more than 24 hours, the line adds: "You waited 3 days. Other work may have changed the main branch. Check before you go on."
6. **Nothing else changes.** The same account, model, mode and permissions as before the stop. A continued chat can stop on an approval like any chat, and the phone gets the request.
7. **Many chats at one reset.** The oldest wait goes first, then one chat every 30 seconds, so 20 chats do not hit the account in the same second. If one of them hits a limit again, the others keep waiting.
8. **It stops by itself.** A second limit hit with no finished turn in between: "Stopped: the limit came back right after the reset. Continue by hand." The row also goes when the owner sends a message, cancels the wait or archives the chat.
9. **A Mac that sleeps.** The home Mac never sleeps. On a laptop host, "Keep this Mac awake" (section 2) on "While work runs" counts a waiting chat as work when its reset is less than 5 hours away. A weekly wait does not keep a laptop awake for days. If the Mac slept through a reset, the engine continues once when it wakes, never several times to catch up (the rule of a missed habit, 15.4).
10. **Claude Code's own wait is off in Pitwall's chats.** Pitwall starts its chat processes with `autoContinueAtUsageLimit` set to false, through `--settings`, so a chat never continues twice. The page of section 22 shows this as "Pitwall sets this for its chats" (22.5.6). In a terminal tab (ARCHITECTURE.md 7.1), Claude Code's own setting stays as the owner set it.

**Terms.** Waiting for a reset and then continuing is what Anthropic's own apps do. It does not get past a limit. Nothing goes to the model before the reset, and the probe reads the limits through the agent's own command (ARCHITECTURE.md section 21).

### 23.3 The setting and the screens

**The setting.** One value for all projects, in the table "Settings that Conductor does not have" of section 2.

| Setting | Choices | Default |
|---|---|---|
| Continue at the reset | **On:** wait for the reset, then continue the chat. **Off:** the chat waits for the owner | On |
| Longest wait | 5 hours, 24 hours, or any. A limit that resets later than this waits for the owner | Any, so the weekly window is covered, as the owner asked |

**The limit card in the chat.**
- Which limit and which account: "5-hour limit", "Weekly limit" or "Fable weekly limit", on account A.
- The reset in local time, with a countdown: "Resets at 15:40, in 2 h 10 min", or "Resets Monday at 09:00".
- The box "Continue by itself at the reset", checked or not from the setting. It changes this chat only.
- The other choices of ARCHITECTURE.md section 8: usage credits, an API key, "Continue on account B".
- Once armed: "Continues by itself at 15:40", with "Cancel".

**Elsewhere.**
- The sidebar: a clock as the state of the chat, "Waits for 15:40", so a waiting chat does not look dead.
- The "needs you" list (5.2): a waiting chat is not there, because it does not need the owner. It goes there when it stopped by itself (23.2, point 4 or 8).
- Notifications on the phone and the Mac: one at the stop for each account and reset ("3 chats wait for the reset at 15:40, account A"), none at the continue, and one when a chat stopped by itself.
- The night shift report (5.2) lists the chats that waited, and when each one went on.

### 23.4 Left out, and why

- **A cron or launchd job for each chat:** see the short answer.
- **The interrupted message sent again:** the agent may have done part of it already, for example a commit or a push. The fixed line lets the agent see what is done.
- **Usage credits bought by themselves at a limit:** that is money. The owner picks it on the card.
- **A planned wake of a sleeping Mac (`pmset schedule wake`):** it needs an administrator password, and the home Mac never sleeps. Ask again if a laptop host misses resets.

### 23.5 First test, before any code

At the next real limit on one account: record the stream frames at the limit (ARCHITECTURE.md section 17, point 4), the `resetsAt` value, and how many seconds after it the probe shows room. Claude Code's program has the line "Resetting your 5-hour limit, this usually takes a few seconds". Also check whether Claude Code's own wait runs in stream mode when `autoContinueAtUsageLimit` is on, which decides whether point 10 of 23.2 is needed. The same for Codex with `codex app-server`, in part 5.

### 23.6 Open questions, each with a proposal

1. On by default? Proposed: yes, with "Longest wait: Any", because the owner asked for the weekly window too.
2. At the reset, the fixed line or the interrupted message again? Proposed: queued messages first, else the fixed line (23.4).
3. How many chats go on at once at a reset? Proposed: one every 30 seconds, oldest first.
4. After a long wait, should the agent first update its branch from main? Proposed: no. It gets the line about the wait (23.2, point 5). A rebase by itself can break work, and the clash warnings of 5.2 cover the rest.
5. Which part of PLAN.md? Proposed: part 6, with the failover, because it uses the same limit signal and the same resume. The Codex half comes with part 5.

**Every point of note 53, and where it is.**

| The owner asked | Where |
|---|---|
| At a usage limit, the task goes on by itself | 23.2 |
| The 5-hour window, the weekly window, "whatever" | 23.2 and 23.3: every window, and the weekly limit of one model |
| A setting in the app, which the user chooses | 23.3, and a row in section 2 |
| A cron job at the end of the limit | The short answer: the engine's own timer, kept on disk, no cron job |

## 24. "Retrying (3/10)": show the agent's retries, and what happens when the laptop sleeps

Asked by the owner on 12 Nov, in chat, in the owner's words:

> we need to add retry system like conductior that when error then show retrying (1/10) if ranodm error (which error) sometimes when i close laptop go home i arrive home with retrying atemp 7 or something so it must be retrying when i have it closed? how does that work? dont modify code for now just brainstorm

**What it is.** When a request of the agent to its model fails for a short-lived reason, the chat shows one line, "Retrying (3/10) · Anthropic is overloaded · next try in 8 s", until the agent's output comes again. Conductor shows the same line.

**The short answer.** Conductor does not build the retry. Claude Code retries by itself and prints one frame for each try, and Conductor draws it. Pitwall's engine gets the same frames today (it starts `claude` in stream mode, CONTRACTS-3.md 6.2) but keeps them as `raw` (CONTRACTS-3.md 5.3, the row "`system`, another subtype"), so the app shows nothing. The work is to decode that frame and draw it. No retry loop of our own.

### 24.1 What Claude Code and Codex do (checked in the programs on 12 Nov)

| Agent | What it does | What we take |
|---|---|---|
| Claude Code 2.1.322 | Retries a failed model request 10 times by default, with a wait that grows each time. `CLAUDE_CODE_MAX_RETRIES` changes the count, but a value above 15 is cut to 15 (the program prints "clamped to 15"). Separate variables set the first and longest wait for "overloaded". For each try it prints `{"type":"system","subtype":"api_retry","attempt":3,"max_retries":10,"retry_delay_ms":8000,"error_status":529,"error":"…"}`. A request cut because the Mac slept (the error code `StreamSuspended`) gets its own extra tries that do not count against the 10. An undocumented variable `CLAUDE_CODE_RETRY_WATCHDOG` keeps retrying "overloaded" and 429 past the count, with waits of up to 6 hours | The `api_retry` frame, as it is. Its counts, not ours |
| Codex 0.153.4 | Two counts for each model provider in its config: `request_max_retries` and `stream_max_retries`. It sends the event `stream_error` with the text "Reconnecting... 2/5", and "Reconnecting... waiting for network" when the Mac has no network | The `stream_error` event, drawn as the same line. Comes with part 5 |
| Conductor | Draws Claude Code's frame as a banner in the chat | The banner |

### 24.2 Which errors are retried

The agent decides, not Pitwall. In Claude Code:

| Retried (the line shows) | Not retried (the turn ends with an error) |
|---|---|
| The connection broke: Wi-Fi dropped, socket reset, timeout, no answer headers in time | 400: a bad request, for example a prompt that is too long |
| 429: too many requests, a short wait | 401: the login expired. The chat says "Log in again", not "Retry" |
| 500, 502, 503 (unless the server says `x-should-retry: false`), 504 | 403: no access |
| 529: Anthropic is overloaded | The 5-hour, weekly or model limit: section 23 and the failover (CONTRACTS-6.md 9.2) handle it. It is not a retry |

The text of the line comes from `error_status`, in plain words: 529 "Anthropic is overloaded", 429 "Too many requests", 5xx "Anthropic's server error", no status "Connection lost". The raw error goes in the full detail of the line.

### 24.3 Why the owner comes home to "attempt 7" with the laptop closed

It does not retry for hours with the lid closed. Today, with Conductor, the agent runs on the laptop:

1. The owner closes the lid. The Mac sleeps, the network goes, and the open request fails. That is attempt 1.
2. While the Mac sleeps, the program is frozen, and its wait timer stops with it.
3. macOS wakes the Mac for a few seconds now and then (Power Nap, Wi-Fi upkeep, Find My). Each time, the waiting retry fires, fails because there is no network, and adds 1.
4. At home, the lid opens. Wi-Fi needs a few seconds to come back, which costs one or two more tries. Then a try works and the turn goes on.

So 7 is a count of short wakes, not of hours. 10/10 means the turn died, and the owner must press Retry.

**In Pitwall this case goes away.** The agents run on the home Mac, which never sleeps (PLAN.md section 1: "Close the laptop and nothing stops"). The laptop is a screen. Closing it only ends the app's connection to the engine, which is a different thing (24.4, point 5). A retry line in Pitwall means real trouble: Anthropic is down or overloaded, or the home internet dropped. On a laptop host (section 3), the old case comes back, and section 3.5's row "The Mac sleeps or is off" holds.

### 24.4 How it works

1. **The engine decodes the frame.** `system` `api_retry` becomes a stored event `api_retry`: `attempt`, `max_retries`, `retry_delay_ms`, `error_status`, `error`. Stored, not transient, because PLAN.md section 4 says the engine keeps "each retry, each error". A change in `engine/agent/src/claude/decode.rs`, a new event in `pitwall.proto`, and a row in the table of CONTRACTS-3.md 5.3.
2. **The line clears by itself.** The next frame of the model (a `stream_event`, an item, or `result`) ends the retry state. No timer in the app.
3. **No retry loop in the engine.** A loop on top of the agent's own loop multiplies the counts: 10 tries of the engine × 10 tries of the agent is 100 requests, each one with a growing wait. The agent's count is the only count.
4. **After the last try.** The turn ends with an error, and the chat offers "Retry" (`retry_chat`), as today. Nothing starts by itself (CONTRACTS-3.md 7.4). The owner chooses whether this changes (24.7, question 1).
5. **The laptop and the home Mac lose each other.** This is the app's own reconnect, not the agent's retry. It already exists (CONTRACTS.md 4.4): at once, then after 1, 2 and 5 seconds, then every 5 seconds, with no end, and a ping when the Mac wakes. It shows "Reconnecting to the home Mac", never an attempt count, because it has no last try. The agents on the home Mac go on meanwhile.
6. **Codex the same way.** In part 5, Codex's `stream_error` becomes the same `api_retry` event, with the count read from its text ("2/5"). The screen does not know which agent sent it.

### 24.5 The screens

- **In the chat:** one line under the last message, in the color of a warning, not of an error: "Retrying (3/10) · Anthropic is overloaded · next try in 8 s". The seconds count down. A click shows the raw error and the time of each try.
- **In the sidebar:** the chat keeps its `working` dot, with a small mark "retrying". It is not `error` until the last try fails.
- **No notification for a retry.** One only when the turn fails after the last try ("… failed", CONTRACTS-6.md section 8). A retry that worked is not news.
- **On the phone:** the same line in the chat. Nothing in the "needs you" list (5.2), because a retry does not need the owner.
- **Many chats retrying at once** (Anthropic is down): one line at the top of the window, "Anthropic is having trouble · 4 chats are retrying", with a link to status.anthropic.com. Each chat keeps its own line.

### 24.6 Left out, and why

- **Our own retry loop:** see 24.4, point 3.
- **`CLAUDE_CODE_MAX_RETRIES` at 30 or more:** the program cuts it to 15.
- **`CLAUDE_CODE_RETRY_WATCHDOG` on by default:** it is not in Anthropic's docs and can change in any version. It stays a question (24.7, question 1) until a test shows what it does.
- **Retry for a usage limit:** that is a wait for a reset, in section 23.
- **A retry of a tool call that failed** (a test that failed, a git push refused): that is the agent's work, not a broken request. The agent sees the error and decides.

### 24.7 Open questions, each with a proposal

1. **A turn that died after the last try while the owner was away.** Anthropic is down for an hour, and the turn dies after 10 tries, about 5 minutes. Three choices:
   - **(a)** Nothing new: the owner presses Retry on return. This is today's rule (CONTRACTS-3.md 7.4).
   - **(b)** Start `claude` with `CLAUDE_CODE_MAX_RETRIES=15`, the most the program takes. One variable, and a bit more time.
   - **(c)** The engine starts the turn again by itself with "Continue.", after 5, 15, then 30 minutes, at most 3 times, only for a turn that ended on a retried error (24.2, left column). The same fixed line and safety rules as section 23.2, points 5 and 8.

   Proposed: (b) now, because it costs one line. (c) when a real outage kills a turn overnight, because it changes the rule that nothing starts by itself.
2. **Show retry 1, or only from retry 2?** A single retry that works in 1 second makes the line flash. Proposed: show it only when the wait is 3 seconds or more, or from the second try.
3. **Which part of PLAN.md?** Proposed: part 3, with the chat screen, because it is one more row of the decoder and one line in the chat. The Codex half comes with part 5.

### 24.8 First test, before any code

1. Turn off Wi-Fi on the home Mac during a turn for 30 seconds. Record the `api_retry` frames and check the fields of 24.1.
2. Run one turn with `CLAUDE_CODE_RETRY_WATCHDOG=1` and Wi-Fi off for 10 minutes. Note how many tries it makes and whether it ever stops.
3. The same for Codex in part 5: check that `stream_error` comes in `codex app-server`, and the text of its count.

**Every point of the owner's message, and where it is.**

| The owner asked | Where |
|---|---|
| A retry system like Conductor's, "retrying (1/10)" | 24.4 and 24.5. The agent already retries; Pitwall shows it |
| Which errors | 24.2 |
| Why "attempt 7" after the laptop was closed, and does it retry while closed | 24.3: no, it counts the short wakes of a sleeping Mac. In Pitwall the agents are on the home Mac, so closing the laptop stops nothing |
| No code for now, brainstorm | Only this section changed. The choices are in 24.7 |

## 25. A count of the tools at the end of each turn

Asked by the owner on 12 Nov (note 55), in the owner's words:

> I'd also said to do the todo.md that we need to have a breakdown at the end of the request of every tool and what type of tool it was. You can do a value count. For example, if you can see if it sends message thought a lot write code edit files, you know, whatever. think a bit more about the idea barainstomr with me about that after writing it down

**What it is.** At the end of each turn, one short line under the answer counts what the agent did, by kind: "Read 12 files · Searched 6 · Edited 4 files +120 −31 · Ran 5 commands · Thought 5 times · 3 messages · 4 min 10 s". A click opens a table with one row for each kind, and each row opens the calls of that kind. The same counts exist for the whole chat and, in the usage dashboard, for any day, agent or project.

Cost, tokens and a list of conversations on the user dashboard, filtered across branches and workspaces, is a later idea (section 41). Idea only, not started.

**The data is already there.** The decoder gives every tool call a kind: `tool_kind` in CONTRACTS-3.md, with the values `READ`, `EDIT`, `SEARCH`, `EXECUTE`, `FETCH`, `AGENT`, `QUESTION`, `PLAN_EXIT`, `MCP` and `OTHER`. The usage ledger keeps one `tool_call` row for each call, with its tool, its source, its time and its status (ARCHITECTURE.md section 21). The text blocks and the reasoning blocks are items of the turn too. So the line is a count over the items of one turn: no new event and no new table. Only the split of shell commands (25.3) is new code.

### 25.1 What the best do, and what we take

| Who | What they do | What we take |
|---|---|---|
| Claude Code in a terminal | Folds tool calls that follow each other into one line, for example "Read 3 files, searched for 2 patterns", and ends a turn with a line that gives its time. From use, not checked in the program | The words: a verb and a count. Pitwall counts the whole turn, not only the calls that follow each other |
| Codex | Folds reads, lists and searches into one "Explored" block. It parses each shell command into an action: read, list files, search or unknown (`parsed_cmd`, and `commandActions` in `codex app-server`: the names are in the 0.153.4 program, checked on 12 Nov) | The parse of commands. Codex does almost everything through the shell, so a count by tool name would only say "Ran 40 commands" |
| Cursor | "Explored 5 files, 2 searches", and "Thought for 8 s". From use, not checked | The time of the reasoning |

What Pitwall adds: one count for the whole turn, with the same kinds for Claude Code, Codex and OpenCode, and the same count for a chat, a day or a project.

### 25.2 The kinds

| Kind | The line says | Claude Code | Codex | OpenCode |
|---|---|---|---|---|
| Read | "Read 12 files" (each file once) | `Read`, and a shell command that reads (25.3) | A command with a read action | `read` |
| Search | "Searched 6" | `Grep`, `Glob`, and a shell command that searches | A command with a search or list action | `grep`, `glob`, `list` |
| Edit | "Edited 4 files +120 −31" | `Write`, `Edit`, `MultiEdit`, `NotebookEdit` | `fileChange` | `edit`, `write`, `patch` |
| Command | "Ran 5 commands (tests 2, git 2, build 1)" | `Bash` that is not a read or a search | `commandExecution` that is not a read or a search | `bash`, the same way |
| Web | "Web 3 (2 searches, 1 page)" | `WebSearch`, `WebFetch` | `webSearch` | `webfetch` |
| Sub-agent | "2 sub-agents" | `Task`, `Agent` | None today | `task` |
| MCP | By server: "Notion 3, Gmail 1" | A name `mcp__<server>__<tool>` | `mcpToolCall` | The tools of an MCP server |
| Question | "Asked you 1" | `AskUserQuestion` | None | None |
| Plan | "Updated the plan 2 times" | `ExitPlanMode`, and `TodoWrite` (today `OTHER`: proposed to move it here) | The plan updates | `todowrite` |
| Other | "Other 2" | Any other name | Any other item | Any other tool |

The Codex and OpenCode names are from use; part 5 checks each one in the program. Not tools, but in the same line:

- **Messages:** the text blocks of the answer.
- **Thought:** the reasoning blocks, with their time. Claude does not always show the text of its reasoning, but the block and its time are there.
- **Approvals:** asked, allowed and denied.
- **Failed:** the tool calls that ended `FAILED`, in amber.
- **Retries:** the count of section 24.
- **The time of the turn.**

### 25.3 Shell commands: count what they do, not the name of the tool

This is the biggest gap. A real example: the turn of Claude Code that wrote this section made 16 tool calls, counted by hand.

| Counted by the name of the tool | Counted by what each call did |
|---|---|
| Bash 13 · Read 1 · Edit 1 · TaskStop 1 | Read 4 · Searched 9 · Edited 2 files · Other 1 |

Of the 13 shell calls, 3 read files (`head`, `sed -n`, `cat`), 9 searched (`grep`, `find`, `ls`), and 1 wrote a file (`cat >>`, the note of the owner). Not one was a command that does work, such as a test or a build. A count by the name of the tool says "Ran 13 commands" and hides all of it. Codex is worse, because it does almost everything through the shell.

Two more lessons from the same turn:

- **A write through the shell is an edit.** `cat >> file`, `tee`, `sed -i` and `>` change a file, so they count in Edit, not in "Ran". The changed files come from the checkpoints (ARCHITECTURE.md section 22), not from the command.
- **A call that the agent stopped counts too.** One `grep` ran past its time limit and the agent stopped it with `TaskStop`. The line shows it in amber: "1 stopped".

1. **Codex first.** For Codex, the engine takes Codex's own action of each command (25.1).
2. **One function for the others.** For Claude Code and OpenCode, the engine reads the first word of the command, after `cd <dir> &&`, `timeout`, `env` and variables, and the first word of each part of a pipe. It gives one sub-kind:

| Sub-kind | First words |
|---|---|
| Read | `cat`, `head`, `tail`, `sed -n`, `less`, `wc` |
| Search | `grep`, `rg`, `find`, `fd`, `ls`, `tree` |
| Test | `cargo test`, `swift test`, `xcodebuild test`, `npm test`, `pnpm test`, `pytest`, `go test`, `vitest`, `jest` |
| Build | `cargo build`, `swift build`, `xcodebuild`, `npm run build`, `make`, `tsc` |
| Git | `git`, `gh` |
| Install | `brew`, `npm install`, `pnpm add`, `pip install`, `uv add`, `cargo add` |
| Other | Everything else |

3. **A read or a search counts in Read or Search,** not in "Ran". "Ran" keeps only the commands that do work, split by sub-kind.
4. **One test:** about 30 real commands from the journal, each with its expected sub-kind.

### 25.4 Where it shows

1. **In the chat, at the end of each turn:** one line, folded, in the secondary color. A turn with no tool call shows only its time. A click opens the table: kind, count, time, failed. A click on a row lists its calls, and a click on a call scrolls to its card.
2. **A thin strip above the line** (for the UX pass, section 18): one segment for each call, in the color of its kind, as long as its time. It shows where the time went: 30 reads in 4 seconds are a sliver, and one test run of 3 minutes is most of the strip.
3. **The chat's info panel:** the same table for the whole chat.
4. **The usage dashboard:** its tools family (CONTRACTS-6.md) already groups by `TOOL` and `SOURCE`. One more key: `KIND`.
5. **The notification at the end of a turn, and the phone:** "Done in 4 min · 4 files edited · tests ran".
6. **Sub-agents:** their calls count in their own group under the line ("Explore sub-agent: read 40, searched 12"), not in the main count, so one search sub-agent does not hide what the main agent did.

### 25.5 Ideas to discuss

1. **Count or time?** A count says what the agent did most often. Time says where the turn went. Proposal: the count in the line, the time in the table and in the strip.
2. **Results, not only activity.** "Edited 4 files +120 −31 · tests: 212 passed, 1 failed · 1 commit pushed". The added and removed lines come from the checkpoints (ARCHITECTURE.md section 22). The test result needs a parse of the output of each test tool. Proposal: the counts first, the test result and the commits as a second step.
3. **Signs of waste, in amber.** The same file read 5 times, the same command failed 3 times in a row, many denied approvals, a turn with 80 reads and no edit. This shows an agent that goes in circles. Later, Chief (section 5) can read the same signs and steer or stop the chat.
4. **What each kind costs.** Big reads fill the context. The ledger has no tokens for each call, but the size of each output is known: "Read 12 files, 180 KB into the context". Proposal: the size in the table, and no token estimate.
5. **Compare the agents.** With the same kinds for every agent, the dashboard can show that one agent runs 3 times more commands than another for the same kind of task. Proposal: after part 5 brings Codex and OpenCode.
6. **A weekly line.** "This week: 1,240 reads, 310 edits, 95 test runs, 12 % of calls failed", as a habit of section 15. Later.

### 25.6 Open questions, each with a proposal

1. **Always shown, or only from 3 calls?** Proposed: always, one folded line. A turn with no tool shows only its time.
2. **Count files or calls for Read and Edit?** Proposed: each file once in the line ("Read 12 files"), the calls in the table.
3. **Split the shell commands (25.3)?** Proposed: yes. Without it, Codex shows only "Ran N commands".
4. **Which part of PLAN.md?** Proposed: part 3, with the chat screen, for Claude Code, because `tool_kind` and the ledger exist. The Codex and OpenCode kinds come with part 5. The strip goes to the UX pass (section 18).

**Every point of the owner's message, and where it is.**

| The owner asked | Where |
|---|---|
| A breakdown at the end of each request | 25.4, point 1 |
| Every tool, and what type of tool it was | 25.2, and 25.3 for shell commands |
| A value count | The line and its table (25.4) |
| Messages, thinking, writing code, editing files | 25.2: messages and thought are in the line; writing code is Edit |
| Think more, brainstorm | 25.5 and 25.6 |

## 26. Workflows of agents for a recorded feature

Asked by the owner on 12 Nov.

**What it is.** A workflow is a fixed graph of agents that the owner can run on a feature he recorded. The steps it can hold:

- One agent that reads the recording and writes down what is asked.
- Sub-agents that do the parts of the work.
- A reviewer that checks the work.
- Loops: back to the builder until the reviewer passes it, with a limit on the count.
- Conditions: a step that runs only when the one before it gives a given result.

**How it starts.** The owner records a feature, then picks a workflow and runs it with the recording as its input.

**Open.** The owner's message stops at "there could be workflow for": the list of the first workflows is still to come from him.

**Added 13 Nov, from a voice note. Idea only, no build. Not started.** The three subsections below are wider than a workflow on a recording.

### 26.1 A core feature, drafted by talking

Workflows are a core feature of the app. The owner describes what he wants, and an agent drafts the workflow. An example he gave is creating a "contract", his word for a task.

He mostly looks at it, as a visual graph of the steps: which agents, which research or web agents, the context, and which model each node uses. Editing the graph is possible, and it is optional.

### 26.2 Loops, and a strict judge

The list at the top of this section already includes loops: back to the builder until the reviewer passes the work, with a limit on the count.

**Added 13 Nov. Idea only, no build. Not started.** One shape: a review agent, and a strict judge agent with high criteria. If the judge does not pass the work, the workflow goes back for another attempt. Each pass can see what the previous turn did. The judge is named in 7.2 as an idea. The permissions table there has no column for it.

No new limit is set here. The limit on the count is the one already named above, and its number is still open.

### 26.3 "Jev", an agent that recommends the workflow

Idea only, no build. Not started. The owner called this agent "Jev". The name is to be clarified, so it stays in quotes.

"Jev" suggests how many nodes, the type of each node, the model and the prompts. Node types he named, as examples: an LLM call, an image, a resume. The list of types is not closed. The same name is in the role list of 7.2, as a pointer only.

**Open question.** Can one agent propose the whole schema (the nodes, the types, the model and the concrete prompts), or should a main agent split that work? Not decided.

## 27. Skills for all agents, kept on the laptop with the app

Asked by the owner on 12 Nov.

**What it is.** One place in the app to give skills to Claude Code, Codex and OpenCode. The skills stay on the laptop with the app, and the app puts each one where each agent reads it. The owner can also keep a skill for one agent only.

**Open.** Where each agent reads its skills is not checked yet. It is the same question as the MCP page (section 1), for skills.

## 28. The text behind each button: prompts that the owner can change, and his own commands

Asked by the owner on 12 Nov (notes, notes 56 and 58): the same reach as Conductor's prompt settings (section 2, "Prompts"), for a new project, a review, a PR, and every other action that sends text to an agent. Nothing is copied: the default texts are written in this product's own words.

**What it is.** Every button that sends text to an agent has a written prompt behind it. The owner can read it and change it, for all projects or for one project. Each one is also a slash command in the chat. He can add his own.

### 28.1 The actions

| Action | Where it starts | What the default text asks | Filled in by the engine |
|---|---|---|---|
| Every chat | Added to the start instruction (ARCHITECTURE.md 22.3) | Nothing: empty by default | |
| Set up this project | When a project is added, and a button in its settings (28.6) | Read the repository and propose how a workspace gets ready | `{project}` |
| New workspace | The first message of a new workspace, before the owner's own text | Nothing: empty by default | `{task}` |
| Review | A button over the diff | Read the diff against the base, list the problems with a file and a line for each, change nothing | `{base}`, `{diffstat}` |
| Create PR | A button in the workspace bar | Commit what is left, push, open the PR with `gh`, a title and a body from the work done | `{base}`, `{branch}` |
| Fix the checks | A button on a failed check (part 6) | Read the failed logs, fix, push | `{failedChecks}` |
| Rebase | The "behind by N" button (B5, 22.5) | Today's fixed text | `{base}`, `{behind}` |
| Answer the review comments | A button on the PR feed (section 8) | Fix each comment or say why not, then reply on the PR | `{comments}` |
| Continue at the reset | Section 23 | Its fixed line | `{resetTime}` |

### 28.2 How it works

- **An editor for each action** in the settings, with the default text filled in, a dot when it is changed, and "Back to the default".
- **Three levels**, from strongest to weakest: one project, all projects, the product's default. A change replaces the whole text.
- **Fields in braces.** The engine fills them before it sends. An unknown field is an error when the owner saves, not when the button runs.
- **The text is visible.** It goes into the chat as a normal message, folded, with the name of the action. So the owner always sees what the agent got. A checkpoint comes first, as for B5.
- **Option-click on a button** puts the text in the composer to edit it before it goes.
- **The same text for Claude Code, Codex and OpenCode.**
- **Where it runs.** Each action says: in this chat, or in a new chat with an agent and a model of its own. A new chat suits a review: a fresh agent did not write the code, so it reads it with no bias, and a strong model can review the work of a fast one.

### 28.3 Slash commands and the owner's own prompts

- In the composer, `/` lists the actions of 28.1 and the owner's own prompts: `/review`, `/pr`, `/fix`, `/rebase`.
- Text after the command is added to the prompt: `/review only the auth part` fills `{args}`.
- **His own prompt** is a name, a text, and optionally a button in the workspace bar and a key. Example: `/ship` runs the tests, then Create PR.
- **The agents' own commands** (`/compact`, the commands of a project's `.claude/commands/`) still work: the list shows them too, with the agent's name. Claude Code and Codex each have their own `/review`. Pitwall's comes first in the list, and the agent's own one stays reachable under its name.
- **Not a skill.** A skill (section 27) is read by the agent when it judges it useful. A command is sent by the owner, when he chooses.

### 28.4 Where they live

The same answer as "Where settings live" (section 2). If a project gets a committed settings file, the prompts of that project go into it, so they travel with the code.

### 28.5 Choices for the owner

1. The product ships short default texts for each action. Proposed: yes.
2. A change replaces the whole text, with "Back to the default". Not a text added after the default. Proposed: replace.
3. Review runs in a new chat, with the agent and the model of the setting. Proposed: a new chat, default the same agent on its strongest model.
4. "New project" means two things: (a) the text of 28.1 "New workspace", and (b) the action "Set up this project" (28.6). Decided by the owner on 12 Nov (note 58): both, (b) with the rest of this section.
5. Which part of PLAN.md: part 6, which already has the review, PR and check buttons. Proposed: part 6.

### 28.6 Set up this project

Added by the owner on 12 Nov (note 58). Conductor has no such action: there, the owner writes the setup script by hand.

**When.** The owner adds a project, and Pitwall offers "Set up with an agent". The same button stays in the settings of the project, to run it again later.

**What the agent reads.** The lock files and the package manager, the README, `.env.example`, a Docker or Compose file, a `Makefile`, the scripts of `package.json`, the ports in the code, a `.worktreeinclude`, and the owner's own Conductor settings of the project when they exist (`conductor.json`, `.conductor/settings.toml`), so the move off Conductor (part 6) costs nothing.

**What it proposes.** A form, filled in, one line for each setting, each with the reason in one sentence:

| Setting | Example |
|---|---|
| Setup command (B9) | `pnpm install && pnpm prisma generate` |
| Copy list (B8) | `.env*`, `ios/GoogleService-Info.plist` |
| Shared folders | `.data/` |
| The dev server on `$PITWALL_PORT` | `pnpm dev --port $PITWALL_PORT` |
| Archive command | `docker compose down` |
| What is missing | `STRIPE_KEY` is in `.env.example` and not in the master `.env` |

**Rules.**

- The agent changes nothing. It runs in a throwaway workspace of the project, and its answer is a form, not a commit.
- Nothing is saved until the owner accepts the form, line by line or all at once.
- **"Try it."** Pitwall makes a new workspace with the accepted settings and runs the setup command in its Setup tab. If it fails, the agent reads the error and proposes a fixed command, at most 3 times, then it stops and shows the error.
- Its prompt can be changed like the others (28.2).

## 29. Grok Bot inside Pitwall: Chief drives it, our own UI mirrors it

Asked by the owner on 12 Nov. In their words:

> it would be nice if I can mirror GrokBot through the new app I'm building. So I could use GrokBot through this app. I don't think there's any SDK or anything like this I can integrate, but […] maybe we can map all the buttons of the app. Maybe they have like accessibility features […] so I could have them inside this main AI app.

And then, to say what was meant:

> the idea is the chief agent using mac accessibility with agent desktop to control and send actions so that we can make our own UI that will mirror

**What is new compared with idea 6.** In idea 6, an agent of Pitwall texts Grok Bot through the screen. Here the owner uses Grok Bot itself through Pitwall: the list of bots, each conversation and the prompt, from the 16-inch and from the iPhone app. Grok Bot stays open on the 14-inch, and Chief there drives it.

**What Grok Bot is (checked on 12 Nov, version 1.0.1).**

- Made by SpaceXAI with Cursor (Anysphere). Id `com.anysphere.sand`. An Electron app (Electron 43.8.4), so its window is a web page.
- The bots do not run on the Mac. Each bot has its own computer in the cloud, on Cursor's servers (`api2.cursor.sh`). The Mac app shows them, and it has a local helper that lets a bot use the Mac (Messages, 1Password, files).
- Grok Bot already has its own iPhone app, and the texts inside the app mention bots in iMessage chats, Slack and Teams.
- It has no public API and no SDK. Someone has asked for one on the Cursor forum.
- It went from 0.79.4 (11 Nov) to 1.0.1 (12 Nov) in one day. It changes fast.

So Grok Bot does not need the 14-inch to keep working, and the phone already has its own app. What the bridge adds: one app for all the work, Grok Bot's unread messages in Pitwall's notifications, and Chief and the other agents can give a task to a bot and read its answer.

**The idea.** Chief drives Grok Bot on the 14-inch with `agent-desktop`, through the Mac's accessibility tree: it reads the bots and the messages, and it clicks and types to act. Pitwall draws its own UI from what is read, on the laptop and on the phone. Grok Bot's own window is only the thing that Chief drives.

Computer use on that host session is what 3.6 (15 Nov) would move into a guest or a remote sandbox. Idea only, not started. It does not change the bridge in this section.
**Order, added 14 Nov (29.1).** Idea only, not started. An official route comes first: a webhook, a routine trigger, or an official API if one exists. This bridge is only if no supported route exists. PLAN.md section 6: never reuse a vendor login or a session token.

**Tested on 12 and 13 Nov, on the owner's Mac, with `agent-desktop`, headless (no focus taken).**

| What | Result |
|---|---|
| Read the whole window | 0.25 to 0.4 s. 70 controls: 38 buttons, 5 switches, 5 menus, 2 text fields, 2 tabs, 7 lists, 5 links. About a third of the tree is wrappers with no name |
| The bots | The 17 bots, each with "Unread activity" in its name, and "Hidden Bots 7" |
| The messages | The full text of each message: one of 3,488 characters came in whole, with its links and lists. Only the last 7 messages are in the tree; older ones need a scroll |
| The automations | Each one is a switch with its state (on or off) and the actions toggle and set. Not flipped in the test, because they are the owner's real automations |
| Open another bot | Works. The view takes about 1 s to change, so the engine waits for the new name in the header |
| The Library and Activity tabs | Work |
| Write in the prompt box | `type` works: the "Send message" button appears. `set-value` does not (the app ignores it). The check after `type` and `clear` reports a failure even when the text went in, so the engine reads the box itself |
| Menus (the composer menu, the account menu) | Did not open, with the window minimized. Not yet tried with the window open |
| Send a message and follow the answer as it streams | Not run yet: the window was gone |
| The window minimized | Still readable (62 controls in 0.28 s), but slow to update, and the menus do not open. On the 14-inch the window stays open, not minimized |
| The window closed | Nothing to read (`WINDOW_NOT_FOUND`). It closed 4 times, each 15 to 60 s after it was opened on the owner's laptop, maybe by the owner. Nothing in Grok Bot's code closes it on its own. Opening it in the background (`open -g`, AppleScript `reopen`) does not bring it back; only a normal open does |

**The controls found, by area of the window** (13 Nov, version 1.0.1).

| Area | Controls | Actions |
|---|---|---|
| Left column | Search, New Bot, Ask, the sections ("New section", "General"), the 17 bots (the main bot "Big Bro" first), "Hidden Bots 7", the account menu ("Marc Lamy"), Connect apps | Click; the account menu opens and closes |
| Top of the chat | View conversation details, Share (a menu) | Click, open and close |
| The chat | The messages, each a block with its author, its time and its full text, with links and lists inside; "1 new message", "Dismiss new messages", "Scroll to bottom", "Add to chat" | Read; click on the buttons and links |
| The prompt | The prompt box, the composer menu, Start voice input, Start voice chat, and "Send message" once there is text | Type, click |
| Right column | The bot's name (editable), Edit Bot avatar, the Activity and Library tabs, the lists Coding, Upcoming, Suggested, Computer and Voice chat, the 5 automations as switches, "Bot's computer Asleep", Add to meeting, the Voice and Language menus, Show more, Hide, Close | Click, toggle, set, open a menu, type in the bot's name |
| The window | Close, Full Screen, Minimize | Click |

**Still to test, with the window open on the 14-inch.**

1. Send a message and follow the answer as it streams: how often to read, and how to know that it is done. Not run on 13 Nov: the window was gone.
2. The menus (composer, account, Share, Voice, Language) with the window open. They did not open while it was minimized.
3. Scroll up in a chat to load older messages. The chat has no scroll area in the tree, so this may need `scroll-to` on the first message, or the backup of Plan B.
4. Clearing the prompt box: `clear` reported a failure, so it is not known whether it worked.
5. Why the window closed 4 times.

**Left in Grok Bot after the test of 13 Nov.** Nothing was sent. The draft text "Pitwall test 2" may still sit in the prompt box of Big Bro or of Researcher, and the "Hidden Bots" section may be open. Both are harmless; the owner can delete the draft by hand.

**Every control as a button, the owner's question of 13 Nov.** Possible: each control in the tree has a name, a role and its actions, so the mirror can make one button for each, by itself, and refresh it every half second. Alone it is not enough: a third of the controls are wrappers with no name, a menu exists in the tree only once it is open, and the result looks like a raw form. So both: our own screens for the bots, the chat and the automations, and an "All controls" panel, made by itself from the tree, for everything else. Nothing in Grok Bot is out of reach, and the main screens still look like Pitwall.

**How it works.** Two kinds of work, so that the mirror stays fast:

| Work | Who does it | Why |
|---|---|---|
| Keep the mirror up to date: the bots, the unread dots, the open conversation | The engine runs `agent-desktop` itself, with a map of the app (which control is the list of bots, the prompt, a message). No model | One read takes 0.3 s and costs nothing. A turn of Chief for each refresh takes seconds and costs tokens, so the mirror would lag |
| The fixed buttons of our UI: send, stop, open a bot, pause an automation | The engine, with the same map | The same reason |
| Anything asked in words: "ask Shopping to find X and tell me", "turn off the news digest" | Chief, with `agent-desktop` as a tool | It needs judgment and several steps |
| Repair the map after a Grok Bot update | Chief reads the new tree, finds each control again, and writes the new map. The owner sees "Grok Bot changed, the map is repaired" | The app changes often: 0.79.4 to 1.0.1 in one day |

**Our UI.**

- Laptop: a "Grok Bot" group in the sidebar, with the bots and their unread dots. A bot opens in Pitwall's normal chat view: the conversation and the prompt. A side panel shows its automations (on or off) and the state of its computer.
- iPhone: the same, in the phone layout of part 7.
- Anything that is not mirrored: ask Chief in words, or "Open in Grok Bot".
- Pitwall's own design, built from the map. Not a copy of each button. Later, the same way for other apps: one map for each app.

**What the 14-inch needs.** Signed in, awake, and Grok Bot open with its window (3.5). The engine checks the window every minute and opens it again when it is gone (no one sits at that screen, so taking focus is fine there). The Accessibility permission for the engine (3.4).

**Rules.**

- When the owner types in our UI, the message goes out as the owner, with no tag.
- When Chief writes on its own, the rules of idea 6 hold: the tag, no send, payment or deletion on the tag alone, and 5 turns at most.
- Chief never clicks a button that sends, pays, deletes, or changes Grok Bot's account, plan or connected apps without the owner's yes on the phone.
- There is no public API, so driving the app is a gray area under Grok Bot's terms. If an API comes, the map moves to it.

**Plan B, if the accessibility tree is not enough.** Grok Bot is a web page inside Electron, and it accepts `--remote-debugging-port`. Tested with a throwaway copy (its own empty profile, closed after the test): its page was read from code. This gives the full text and the answer as it streams. The costs: the port gives full control of the signed-in app to any program on the Mac (so `127.0.0.1` only, never Tailscale), and an update restarts the app without the flag. Also found, and not usable: a control port only for Anysphere's developer builds (`SAND_DEV_CONTROL_PORT`), and iMessage, which gives one chat only.

**First test, before any code (about half a day).**

1. On the 14-inch, a script with `agent-desktop` reads the bots and the last 20 messages of Big Bro as JSON. Check that long messages come in full.
2. It sends "hi" and follows the answer until it ends: how often to read, and how to know that the answer is done.
3. Close the Grok Bot window, and check that the engine opens it again.
4. The menus with the window open, and a scroll up to older messages.
5. Ask Chief to build the map from nothing, to see how well it repairs after an update.
6. Build the "All controls" panel from the tree, and check that each of its buttons does the same as in Grok Bot.

**Where it goes.** With ideas 6 and 9 (`agent-desktop` for the agents), as their next step. The phone part needs the iPhone app (PLAN.md part 7).

**Open questions, with defaults.**

1. What the first version mirrors. Proposed: the bots, a conversation, send and stop. The automations after.
2. How often the engine reads. Proposed: every 2 s while the owner looks at Grok Bot, every 30 s otherwise for the unread dots.
3. Other apps the same way later (Messages, Notion). Proposed: only after Grok Bot works.
4. Did the owner close the Grok Bot window on 13 Nov, each time it opened? If not, Grok Bot closes it by itself, and the engine's check of the window (every minute) must be shorter. Proposed: ask the owner; until then, a check every 10 s.
5. Our own screens plus an "All controls" panel made from the tree, or only one of the two? Proposed: both.

**Sources.**

- SpaceXAI, Grok Bot launch: https://x.ai/news/introducing-grok-bot
- MacRumors, Grok Bot on macOS and iOS: https://macrumors.com/2026/08/11/grok-bot-macos-ios
- Cursor forum, request for an official API: https://forum.cursor.com/t/grok-bot-official-api-to-create-bots-and-send-receive-chat-for-companion-uis/170985
- `agent-desktop` by Vercel Labs: https://www.marktechpost.com/2026/10/31/vercel-labs-agent-desktop-computer-use/
- The app itself: `/Applications/Grok Bot.app`, read on 12 Nov (its package, its Electron fuses, its accessibility tree).

### 29.1 An official route first (14 Nov)

Asked by the owner on 14 Nov. Idea only, no build. Not started.

Use Grok Bot, the owner's desktop assistant, from inside Pitwall. The order is fixed, and it comes before the bridge in the rest of this section.

1. Start with an official, supported route. A webhook or a routine trigger, or an official API if one exists.
2. An unofficial bridge only later, and only if no supported route exists. Driving the app's own UI (the accessibility map above, and the screen test of idea 6) is that later step.

On 12 Nov the app had no public API and no SDK (above). Whether a webhook or a routine trigger exists was not checked on 14 Nov. Nothing here says that one exists.

**PLAN.md section 6.** Pitwall never reads, stores, forwards or reuses a vendor login or a session token. A webhook, a routine or an official API is a login the owner makes himself, as in 3.3. The engine does not take Grok Bot's session and call with it. The same rule holds if the bridge is ever built.

The rest of section 29 stays as the record of the bridge. It is not the first step.

## 30. "Needs you": one page for every decision, test and task, from all workspaces, kept fresh by Chief

Asked by the owner on 13 Nov, note 60 in `notes/2026-11-13-owner-notes.md`, in the owner's words:

> Also one thing is that we domain add this also  here also with the main agent you know when it talks to like they should be like some sort of like a dashboard for the user of like task to do. Things to review for example new pages, for example like there's a this one workspace that made multiple UIs, there's one that made a new something like a new feature. We should have like a page open with a link with like a page feel like for example like if it's a form that is being like made or a new rule or something and we need to test it or like a new page or like a new button or like a new whatever. We should have directly the page with the link with inside the URL with href or with like I don't know like something else whatever. But we should have like a nice way, a nice way to put like all the tasks of the user. All the things from all the workspaces. Because here for example like I have like 15 workspaces but  most of them is which is one project that I have. Right now which is FitFight. And then there's like all those projects about it. And I know if I had an agent that give me all the tasks in the things to review it would be so much easier rather than going back into the workspace, going back into all the tabs of all the conversations that I have, all that stuff. Which is such a pain. You know everything should be like decision decision to take, tasks to do from the agent from the user and that's in the main dashboard. Everything always refreshed from the first agent the chief. And so yeah that's how it should work. And so add this inside the to-do.md as a new thing. And also complete the other features that are similar from this

**What it completes.** Section 5 already had three rows of one line each: the "needs you" list, proof of work, and point and tell (5.2). This section is their full design, and every place in this file that says "the needs you list" now means this page.

**The problem.** The owner has about 15 workspaces open, most of them on one project, FitFight. To know what waits on them, the owner opens each workspace, each tab and each chat, and reads back. This week alone: one workspace made ten designs of Pitwall (`testing-ui/`), each to be opened and looked at; cards were merged with review notes to read (E43, E47); the by-hand list (`notes/2026-11-11-home-mac-by-hand.md`) holds steps that only the owner can do. Nothing gathers them in one place.

**The idea.** One page, the main column of the Pit wall, the first screen of the app (5.7, decision 2). It lists everything that waits on the owner, from every workspace, chat and project of both organizations, in three kinds: **decide**, **test**, **do**. Each item carries what is needed to act on it right there: the question and its options, or a button that opens the new page in the running app, or the steps. The answer goes back to the chat that asked. The engine adds and closes items the moment something happens, and Chief writes, merges and ranks them. The owner never opens a workspace just to find out what it wants.

A dashboard of the owner's feedback and of grocery suggestions, on the Mac and the iPhone, is a later idea (section 40). This page stays the tasks that wait. Idea only, not started.

### 30.1 What the best do, and what we take

Checked on 13 Nov, mostly in vendor docs and changelogs.

| Who | What they do | What we take |
|---|---|---|
| Claude Code agent view (May 2026) | "Ready for review" (an open PR or failing checks) and "Needs input" sit above "Working" and "Completed". Pinned rows first. The PR link of each row has the color of its state. You answer from a side pane. No link to the running app | The order: what stops an agent first. Answer without opening the chat |
| Google Antigravity (Nov 2025, Oct 2026) | Agent Manager over parallel agents, and an "Inbox" (how it sorts is not documented). Each task ends with a walkthrough: a summary with screenshots or a recording. A mark on a conversation whose agent waits for approval | Proof of work on each test item |
| Cursor (Feb to Sep 2026) | Cloud agents put videos and screenshots in the PR. On mobile, a paused agent shows "Input Needed", and a shared running app shows a preview card | One mark for "an agent is stopped on this" |
| Codex app (2026) | The Scheduled view "acts as your inbox": only runs with findings, unread marks, archive the rest. In its browser you open the page yourself, mark it up, and ask Codex to fix | Only what needs the owner reaches the list. Mark up the page and send it back |
| GitHub mission control (Oct 2025) | All agents in one place. When done, Copilot opens a PR and adds you as reviewer | A PR item with the test links on top |
| Vercel toolbar | Comments pinned to elements of the preview, with an inbox and "Resolve". `vercel comments` (Aug 2026) lists open comments as JSON "for scripts and agents". Its old Deploy Summary posted links to the changed pages | "Does not work" pinned to the page. Links to changed pages |
| Netlify Deploy Previews | The start page of a preview is set by hand in the PR (`@netlify /path`) | The agent names its pages (`.context/review.json`) |
| Linear Inbox and Triage | Clear by read, delete, snooze to a time or until new activity, unfollow. Triage: accept, decline, duplicate, snooze | Snooze until a time or an event. Items that close by themselves |
| Devin | After the PR it reads the diff, follows the UI path that changed, and sends an annotated video. No link | Steps written from the diff |
| Fern (Mar 2026) | The PR comment links every docs page that changed, again on each push | The closest to our link from the diff |

**What nobody does.** No tool gives the owner, for each finished task, a button that opens the exact new page in that branch's running app, from every agent and every project in one list. Pitwall can, because its engine already runs every workspace's dev server and knows its port (B10).

Sources:

- [Claude Code: agent view](https://code.claude.com/docs/en/agent-view)
- [Antigravity changelog](https://antigravity.google/docs/changelog/)
- [Cursor mobile release notes](https://cursor.com/docs/release-notes/mobile)
- [Codex: the browser](https://learn.chatgpt.com/docs/browser)
- [GitHub: Copilot agents overview](https://docs.github.com/en/copilot/how-tos/copilot-on-github/use-copilot-agents/overview)
- [Vercel: toolbar comments from the CLI (Aug 2026)](https://vercel.com/changelog/manage-vercel-toolbar-comments-from-the-cli)
- [Linear: Inbox](https://linear.app/docs/inbox)
- [Devin: testing and recordings](https://docs.devin.ai/work-with-devin/testing-and-recordings)

### 30.2 The three kinds of items

| Kind | What it is | What the owner does on the item | Examples |
|---|---|---|---|
| **Decide** | An agent or Chief needs an answer, or a choice has a default that stands if nobody answers | Taps an option, or writes or says an answer. It goes back to the chat that asked | Allow `pnpm prisma migrate`? Stripe Checkout or the Payment Element? Which of the ten designs? |
| **Test** | Work that is done and needs the owner's eyes: a new page, a form, a button, a rule, a PR | Opens the link and tries it, then "Works", "Does not work" with a note, or "Later" | The new sign-up form of FitFight. The ten designs. PR #42, checks green |
| **Do** | A step that only the owner can do, outside of any agent | Does it, then "Done" | Log in to Claude Code on the 14. Allow a macOS permission. Put `STRIPE_KEY` in the master `.env` |

(The FitFight examples are made up to show the shape.)

A feature that is on only for the owner, on the live build (34.1, 15 Nov), is a Test item: a link to that live page, then "Works", "Does not work" or "Later". Idea only, not started.

### 30.3 One item, and the order of the list

**Each item shows:**

- A title in plain words, for the owner, not the agent's own text: "Test the new sign-up form", not "Implemented SignupForm with zod validation".
- Its project, workspace and chat, each a link, with the color of its organization.
- How long it has waited, and what the wait costs: "the auth chat is stopped on this since 2 h", or "the default stands tomorrow".
- One line of context, then the action itself (30.4 to 30.6).
- The proof when there is some (5.2): a screenshot or a 15-second recording, and the test results.

**The order:**

1. Items that stop an agent, the longest wait first. A stopped agent is time lost.
2. Test items, oldest first.
3. Do items.
4. Decide items whose default will stand by itself, folded in one group.

Filters by project and by organization, the same as the board (5.2). A switch groups the list by project. The owner's 15 FitFight workspaces then make one block with a count.

### 30.4 Test items: the link to the exact page

The center of the owner's ask: "directly the page with the link".

**What a test item has.**

- **Open.** One button for each page or screen that changed, with its address: `/signup`, `/settings/billing`. It opens the workspace's own running app, never the main one, so the owner tests exactly that branch. On the laptop it goes through the port forward (ARCHITECTURE.md 22.8), for example `http://localhost:4312/signup`. On the phone it is the `tailscale serve` link of the same port.
- **Start and open.** When the app of that workspace is not running, the engine starts it with the `run` tool of 5.2 (never a second copy), waits for the port, then opens the page. The same on the phone.
- **How to test it.** One to five steps, written by the agent that built it: "Type a wrong email. A red line under the field says why." With the test account and the data to have, when they matter: "Log in with the test account of `.env.local`. The seed made 3 fights." Never a password in clear.
- **What to expect.** The agent's own screenshot or recording (5.2), so the owner knows what "works" looks like before opening.
- **Three answers.** "Works" closes the item and marks the card "tested by the owner" on the board. "Does not work" takes a typed or spoken note, and a click on the page (point and tell, 5.2); it goes into the chat that built it with the screenshot, and that chat starts again. "Later" snoozes it.

**Where the address comes from**, in this order:

1. **The agent says it.** When a page, a screen, a form or a button changed, the agent writes `.context/review.json` before it says done: the pages, the steps, the account and data, the proof files. One line of the start instruction of every chat (28.1) asks for it. It is plain JSON, so the engine reads it with no AI.
2. **Plain code reads the diff,** when the agent did not say. A new or changed route file gives the address: Next.js `app/**/page.tsx` and `pages/**`, SvelteKit `src/routes/**/+page.svelte`, React Router and Remix file routes, Expo Router `app/**`. A part like `[id]` needs a real value: the item asks the agent for one, and until then it opens the nearest list page.
3. **A changed component with no route of its own:** the pages that import it, found by plain code. The first 3, then "and 9 more".
4. **Nothing found:** the changed files, and a button "Ask the agent where to look".

**Things that are not a page.**

| What changed | What the item gives |
|---|---|
| A screen of the iOS app | "Open in the simulator": the app's deep link (`fitfight://fights/new`) through `xcrun simctl openurl`, then Screen Sharing (22.9). A TestFlight build when one exists |
| A form or a rule on the server (a check, a limit, a permission) | The page that uses it, plus the cases to try: "an empty name is refused", "an 11th fight in one day is refused". With no page, "Try it" runs the call or the test that the agent wrote, and shows the answer |
| An email or a notification | The agent's preview of it, or "Send it to me" at the owner's own address |
| A change in the database | The data browser (12) opened on that table |
| Several versions of one design (the ten designs of `testing-ui/`) | One item: one link for each version and their pictures side by side. Choosing one is a decide item joined to it |
| A component with a Storybook story | The story's address |
| A PR | The PR drawer (8), with the test links of its workspace on top |

**A preview deploy.** When the PR has one (Vercel, Netlify), it shows as a second link, to send to someone else. The workspace's own app stays the first link.

**Safety.** A button opens only the workspace's own ports, the preview deploy of its PR, and the simulator. Any other address in the agent's text shows as plain text with its domain. An agent can be fooled by what it read (7.3), and a link is a click away from a login page.

### 30.5 Decide items

**The item.** The question in one or two sentences, the options as buttons, the proposal marked, and a box for a free answer. The owner can dictate.

**Where they come from.**

| Source | Found by |
|---|---|
| A permission prompt of an agent (the "asks" lane of 7.3): Yes, No, "Yes for one hour" | The engine, at once |
| A question tool of the agent (Claude Code's `AskUserQuestion`, which gives the options as data) | The engine, at once |
| A question at the end of an agent's text, with no tool | The "open question" line of the chat's brief (5.2), when the chat goes quiet |
| A choice between versions (30.4) | The test item it belongs to |
| A clash: two workspaces change the same files, which one merges first (5.2) | The engine |
| A list of decisions with defaults in the repository, such as the "Open questions, each with a proposal" of this file | Plain code reads the numbered list. Silence means the default stands, the owner's own rule |

**The answer goes back.** It goes into the chat that asked, as a normal message marked "from Needs you", and the agent goes on. For a question from a file, Chief writes the answer into the file and into the notes.

**Many at once.** "Take every default" clears a whole list from one place in one click.

**Rules.** An answer that merges, pushes to main or deletes still follows 7.3 and the ship level of the repository (7.4). An answer is the owner's own words, so it is an order. A comment or a page that an agent read is not (7.3).

### 30.6 Do items

- **What they are.** A login on a Mac, a macOS permission, a key or a secret, a payment, an account at a vendor, a device to plug in.
- **Where they come from.** The by-hand lists that agents keep (like `notes/2026-11-11-home-mac-by-hand.md`), the "What is missing" line of "Set up this project" (28.6), a login that expired (24.2), the report of a habit (15), and Chief.
- **The item.** The steps, a Copy button on every command, and "Done".
- **Checked by itself when it can be.** When the engine can see the result (the login works, the key is in `.env`, the permission is granted), it closes the item and says so. "Done" by the owner on a step it can check makes it check at once, and the item stays open with the reason if the check fails.

### 30.7 How it stays fresh

| Who | What it does | Speed and cost |
|---|---|---|
| **The engine**, plain code | Adds and closes items from facts: a permission prompt, a question tool, a PR ready or a check failed (8), a `.context/review.json`, a route file in the diff, a merge, a login that works again | At once, no tokens |
| **Chief** | Reads the briefs (5.2) when a chat goes quiet. Writes the plain title and the test steps when the agent did not. Merges two items that are one ("check failed" and "the agent asks to fix it"). Closes items whose cause is gone. Ranks. Answers "what waits on me?" by text or voice | One pass when a chat goes quiet, at most one every 5 minutes, on briefs only. Most of it is the small model of 5.2, so it uses little of the limit |

- **An item closes by itself** when its cause is gone: the PR is merged, the agent answered its own question, the page was removed, or the owner answered inside the chat.
- **Nothing is lost.** "Done today" at the bottom lists what was cleared and by whom: the owner, the engine or Chief. "Reopen" works for 7 days.
- **Snooze:** until tomorrow, until the PR is green, or until the owner is back at the Mac.
- **One list everywhere.** The Mac, the phone (part 7), the voice of 5.8 ("three things wait on you"), and every Chief thread (5.8.4). An answer in one place clears it in all of them.
- **Counts.** A red number for items that stop an agent, a grey number for the rest. On the Pit wall tab, the Dock icon and the phone app.

### 30.8 Where it shows

- **Mac:** the main column of the Pit wall, beside the board. A key opens it from anywhere.
- **Inside a workspace:** its own items sit on top of its chat. Answering there clears them on the page.
- **Phone:** one of the main tabs. A notification for each item that stops an agent, with the answer buttons in the notification. Test links open in Safari over Tailscale.
- **In the morning:** after the night shift (5.2), this list is the morning summary.

### 30.9 How it would be built

- One table in the host engine: items, each with its kind, source (chat, PR, file, engine, Chief), workspace, title, body, options, links, proof files, state (open, snoozed, done, dropped), who closed it, and the times.
- Most sources are already watched by the engine: chat events with permission prompts and question tools, ports (22.8), the diff, the PR (8, when built). New: a reader of `.context/review.json`, the route finder for the five routers above, and a reader of numbered decision lists in Markdown.
- Engine commands for Chief, like its other tools (5.2): list, add, change, close and merge items.
- One line in the start instruction of every chat (28.1): when a page, a screen, a form or a button changed, write `.context/review.json`. Its format goes into the contracts when it is built.
- Before Chief exists, the page already works on the engine alone: items from facts, titles from the agent's own words.
- Needs: Chief and the Pit wall (5), the PR feed (8) for PR items, the iPhone app (part 7) for the phone. The port forward is built.

### 30.10 Left out, and why

- A to-do list for the owner's whole life. The page holds only what Pitwall's agents and projects need. Raw thoughts go to Ideas (19).
- Items that the owner writes by hand. Ideas (19) is that place, and Chief turns an idea into cards.
- Agents that test everything themselves and never ask. Proof of work is their part, but what a user sees stays checked by the owner: a lit factory, not a dark one (5.3).
- A daily email or Slack digest. The phone and the page cover it.
- Scores and streaks.

### 30.11 First test, before any code

One day with a page written by hand. Chief, or a plain chat with `gh` and the list of workspaces, writes the list as one Markdown file with links, three times that day, for the FitFight workspaces. The owner works from that file only. Count: the workspaces the owner still had to open, the links that did not work, and the items that were already stale.

### 30.12 Open questions, each with a proposal

1. The name of the page: "Needs you", "To do", "Desk" or "Inbox"? Proposed: "Needs you", the name used all through this file. "Inbox" stays free (19.7).
2. Does "Works" on a test item also merge, in a project whose ship level allows it (7.4)? Proposed: no, it marks the card only. Merging stays with the ship level.
3. Decision lists from files of the repository (the open questions of this file): on the page, or only questions from chats? Proposed: on the page, folded in their own group, because they rarely stop an agent.
4. After "Does not work", does the agent start again at once, or wait for more notes? Proposed: at once. More notes can follow as messages.
5. Red number only for items that stop an agent? Proposed: yes.

### 30.13 Every point of note 60, and where it is

| The owner asked | Where |
|---|---|
| With the main agent, a dashboard of tasks for the owner | 30, 30.8 |
| Things to review, for example new pages | 30.2 Test, 30.4 |
| A workspace that made several UIs | 30.4, "Several versions of one design" |
| A workspace that made a new feature | 30.4 |
| A form, a new rule, a new page, a new button to test | 30.4, the test item and "Things that are not a page" |
| The page opened directly, with the link in the address | 30.4, "Open" and "Where the address comes from" |
| All the tasks of the owner, from all the workspaces | 30, 30.3 |
| 15 workspaces, most on FitFight | 30.3, filters and the grouping by project |
| No more going back into each workspace, tab and chat | 30.5 (the answer goes back to the chat), 30.8 |
| Decisions to take, tasks to do for the owner | 30.2, 30.5, 30.6 |
| In the main dashboard | 30.8, the main column of the Pit wall |
| Always refreshed by Chief | 30.7 |
| Add it to the to-do as a new thing | This section |
| Complete the similar features | The "needs you" list, proof of work and point and tell of 5.2 are designed here, and 5.2 points to this section |

## 31. A command bar like VS Code, and styles that change the page live

Asked by the owner on 13 Nov, note 61 in `notes/2026-11-13-owner-notes.md`, in the owner's words:

> Can you add also     we need to have a like a mini bar like similar to VS Code where people can type stuff, commands, search files, search like things like this based on the workspace currently in. And also setting to change the theme. And for the when they click people will changing the theme, you should have like a you know like this UI variant explorer where you use to make different design. We should have like a tab or menu that appears to change the style. And then directly change the style of the current page the user is on.

**What exists already.** cmd-P, the file finder, is in ARCHITECTURE.md section 9. cmd-shift-F, the search inside files, and cmd-K, code to the chat, are in section 11. The ten designs of `testing-ui/` (Graphite, Nocturne, Velvet, Glasshouse, Lagoon, Ember, Porcelain, Kinari, Riviera, Sorbet) already switch live with a floating picker, the one the owner saw. The app itself has no style layer yet (13 Nov).

**The idea.** Two things. A **command bar**: one field at the top of the window, as in VS Code, that finds files, commands, chats and text in the workspace in front. And **styles**: a setting that changes the look of the whole app. Choosing one opens the same floating picker as the designs, and each step of it redraws the page the owner is on, at once.

### 31.1 What the best do, and what we take

| Who | What they do | What we take |
|---|---|---|
| VS Code | cmd-P finds files. cmd-shift-P opens the same field with `>`, for commands. Other prefixes in the same field: `@` a symbol of the file, `#` a symbol of the project, `:` a line, `?` the list of prefixes. The theme picker (cmd-K cmd-T) changes the colors while the owner moves through the list, and Escape goes back to the theme before | One field with prefixes. A live preview, and Escape to undo |
| Zed | The theme selector (cmd-K cmd-T): the arrows preview each theme in real time, Enter keeps it | The same |
| Conductor | cmd-K opens its palette (Oct 2025): workspaces by most recent use with "time ago", PR numbers, a Search row in the sidebar, cmd-N inside it for a new workspace. Settings → Appearance has nine code color themes (Catppuccin, Dracula, Nord, Tokyo Night, Gruvbox, Solarized and others) and "Accessible colors" for color blindness | Workspaces and PR numbers in the bar. Code colors as their own list. Colors for color blindness |
| Linear | cmd-K acts on what is selected: the actions of the issue in front come first | Commands about the workspace in front come first |

### 31.2 The command bar

**Opening it.** cmd-P opens it on files, cmd-shift-P opens it on commands (`>` already typed), as in VS Code. A search row at the top of the sidebar opens it too. Escape closes it.

**The scope.** The workspace in front. A chip at the start of the field says which one: "FitFight · lisbon". Backspace in the empty field removes the chip, and the bar then searches every workspace of every project. With no workspace in front (the Pit wall), it searches everything.

**What it finds.**

| Type | What it finds | Example |
|---|---|---|
| Nothing | Files of the workspace, then its chats, then the other workspaces and PR numbers. Recent first, with "time ago" | `signup` → `app/signup/page.tsx`, the chat "Sign-up form", PR #42 |
| `>` | Commands: every menu action, the actions of the buttons (28.1: Review, Create PR, Fix the checks, Rebase), the owner's own prompts (28.3), "Change style", and every settings page. Each shows its key | `>review`, `>style` |
| `@` | A symbol of the open file | `@handleSubmit` |
| `#` | A symbol of the workspace | `#useAuth` |
| `:` | A line of the open file | `:120` |
| `%` | Text inside the files. The first results show in the bar; Enter opens the full search of 11.1 with the same words | `%STRIPE_KEY` |
| `?` | The list of prefixes, with an example for each | |

**Commands about the workspace in front come first.** In a workspace with a PR, `>` lists "Open the PR", "Fix the checks" and "Merge" before the rest. On a test item of section 30, "Open the page" comes first.

**Ask Chief.** When nothing matches, the last row is "Ask Chief: …" with what was typed, and "Send to this chat" in a workspace. So the bar never ends on "No results".

**Speed.** The files come from the engine's index (ARCHITECTURE.md section 9), sent to the client when the workspace opens, so a key press never waits for the network. Results under 50 ms. A file that changed shows at the next opening.

### 31.3 Styles

**What a style is.** The colors, the typefaces, the corner radius, the shadows, the space between things, and the code colors. Not where the panels are: the layout stays the owner's own (section 14). So a design of `testing-ui/` becomes a style once the owner picks one layout: its colors and type are kept, its layout is not.

**The setting.** Settings → Appearance:

| Setting | Choices | Default |
|---|---|---|
| Style | The styles, each with a small picture and its one-line note | The one the owner picks from the designs |
| Light or dark | Light, Dark, Same as the Mac | Same as the Mac. A style with only one side says so |
| Code colors | The style's own, or one of the usual themes (Dracula, Nord, Tokyo Night, Solarized and others) | The style's own |
| Colors for color blindness | Off, red and green, blue and yellow | Off. It changes the colors of diffs, checks and states only |
| Text size | Small, Medium, Large | Medium |

**The style switcher.** "Change style", from the setting, from the command bar or from the View menu, opens a floating switcher over the page the owner is on. It works like the picker of `testing-ui/`:

- A pill of fixed width with the name of the style, an arrow on each side for the one before and the one after, and the left and right keys while it has focus.
- A click on the name opens the list of styles, with the picture and the note of each. The current one is marked.
- **Each step changes the page at once.** The chat, the diff, the settings or the Pit wall: whatever is on screen is redrawn in the new style. No reload, nothing closes, the scroll stays where it is.
- **Keep or go back.** Enter, or a click outside, keeps the style. Escape goes back to the style from before the switcher opened.
- It can be dragged anywhere, so it never hides the part the owner wants to see. It opens at the place where it was last.
- With "Reduce motion" on in macOS, the change has no fade.

**On the phone.** The same style as the Mac, with its own light or dark. The switcher is a sheet at the bottom with the same arrows.

### 31.4 How it would be built

- **The bar.** One window over the content, one list. The sources (files, chats, workspaces, PRs, commands, symbols) each give rows to one fuzzy matcher. The commands are a list that every action of the app registers into, with its name, its key and when it applies. Symbols come from the code view's own index (11, 16).
- **Styles.** One file of values for each style: colors, fonts, radius, shadows, spacing, code colors, for light and dark. Every view reads these values from one place in PitwallKit. A switch replaces that one value, and SwiftUI redraws what is on screen, so the current page changes without a reload.
- **A check, so no screen is forgotten.** A test draws the main screens in every style and fails when a screen keeps a color written by hand. This is the condition for "the current page changes", whatever page it is.
- **From the designs to the styles.** The colors and type of each design of `testing-ui/` are read once and written as a style file. The designs stay where they are.
- The style is saved in the settings of the app (section 2, "Where settings live"), and goes to the phone with them.

### 31.5 Left out, and why

- A style for each workspace or project. The owner already said there were "so many colors, buttons everywhere". The color of the organization stays a small accent, as in 30.3.
- A store of styles, and styles written in CSS. Ten designs is already more than enough.
- Importing a full VS Code theme for the whole app. Maybe later for the code colors only.
- Chief changing the style when asked. One click in the switcher is faster.

### 31.6 First test, before any code

The switcher can be tried today: open `testing-ui/` and use the arrows. It changes whole designs, layout included. The owner picks the layout first, then the 3 to 5 designs whose colors to keep as styles.

### 31.7 Open questions, each with a proposal

1. The keys: cmd-P for files and cmd-shift-P for commands, as in VS Code, with cmd-K kept for code to the chat (11.2)? Or cmd-K for the bar, the habit of Conductor? Proposed: VS Code's keys. cmd-K stays 11.2.
2. The scope: the workspace in front, with Backspace to widen? Proposed: yes.
3. Which designs become styles: all ten, or the owner's 3 to 5 favorites? Proposed: 3 to 5. Fewer styles, each one finished.
4. A key for the style switcher? Proposed: none at first. The command bar and the View menu are enough.
5. One style on the Mac and the phone, or one for each device? Proposed: one, with light or dark for each device.

### 31.8 Every point of note 61, and where it is

| The owner asked | Where |
|---|---|
| A small bar like VS Code to type into | 31.2 |
| Commands | 31.2, `>` |
| Search files | 31.2, no prefix |
| Search other things | 31.2: chats, workspaces, PRs, symbols, lines, text (`%`) |
| Based on the workspace in front | 31.2, "The scope" |
| A setting to change the theme | 31.3, "The setting" |
| When changing it, a picker like the UI variant explorer | 31.3, "The style switcher" |
| A tab or menu that appears to change the style | 31.3: the floating pill and its list |
| It changes the style of the page the owner is on, directly | 31.3, "Each step changes the page at once", and 31.4 |

## 32. A memory about the owner, that Chief can search

Asked by the owner on 13 Nov, note 62 in `notes/2026-11-13-owner-notes.md`, in the owner's words:

> Hey  Spot  inside a to-do MD a new ID which is like we include super memory AI or include a file system or something like this to actually run on about the user with all the data and everything and potentially we could store like the file similarly and run the main agent  could query them with the Samuel  product.

Idea only, no build. Builds on Chief (section 5), Ideas (section 19) and "Needs you" (section 30).

A notebook for one workspace or one conversation is a different idea (section 33). This section is the memory of the owner, across projects. Whether feedback on a suggestion is stored in this memory is open (section 39).

**The idea.** One memory of everything Pitwall learns about the owner and the owner's work: who the owner is, how things should be done, what was decided, and why. Chief and every other agent can search it. No agent asks again what the owner already said, and Chief can answer "what did we decide about payments in FitFight?" across every project and every chat.

**The problem today.** Each Claude account folder (`~/.claude-a`, `~/.claude-b`, …) keeps its own memory. Codex and OpenCode have their own, or none. A rule given to one account ("keep replies brief", "never `git commit -a`") is unknown to the others. A switch of account or of agent loses it.

### 32.1 What goes in

| Source | What is kept | When |
|---|---|---|
| The owner's rules and corrections, in any chat | The rule, the reason, where it applies | When given |
| Facts about the owner | Role, projects, accounts, tools, habits | When an agent learns one |
| Decisions | The choice and the reason, from decision lists and "Needs you" (section 30) | When answered |
| Briefs of chats (5.2) | Goal, what was done, what is open | When a chat goes quiet |
| Ideas (section 19) | The thought or link, and what came of it | When dropped |
| The owner's notes (word for word) and project docs | Not copied: only found by the search | When they change |

Never in it: secret values (17.6), tokens, passwords, the content of `.env` files.

### 32.2 Two ways to keep it

| Way | How | Good | Bad |
|---|---|---|---|
| Files | One folder of Markdown files on the host, one fact for each file, plus one index file. The same shape as Claude Code's memory folder and Anthropic's memory tool (a `/memories` folder that the app owns) | Plain text that the owner can read and change. In git, so every change has a history. Works offline. No new service. Every agent can read files | Search by words, not by meaning. Needs a cleanup pass as it grows |
| Supermemory | A memory service: it takes text, files and links, pulls out facts, builds a profile of the user, and searches by meaning. It has an MCP server and plugins for Claude Code and Codex | Search by meaning. The profile builds itself. Ready today | The owner's data leaves the owner's Macs for a third party. A cost each month. A young service that changes fast; its own consumer app closed in October 2026 (its blog) |
| Both | The files are the truth. A search index over them, rebuilt from the files at any time | The truth stays readable and private. Search by meaning when needed | Two things to keep in step |

Others to compare before a choice: Mem0 and Letta (open source, can run on the host), Zep and its graph engine Graphiti (facts with dates).

**Proposal.** Files first, as the truth. Search by meaning comes later, only if search by words is not enough, as an index over the files: a local one on the host, or Supermemory fed from the files. Either can be thrown away and rebuilt.

### 32.3 How Chief and the agents use it

- **Two tools of the engine:** "search the memory" (words in; the matching facts out, each with its source and date) and "remember this" (one fact, with its source). They go through the tool hub (section 1), so Claude Code on every account, Codex and OpenCode all get the same memory.
- **At the start of a chat** the engine gives the agent the short index and the facts that match the project. The rest is found with the search.
- **Chief searches before it asks the owner a question.** When the memory has the answer, Chief uses it and says where it came from.
- **One memory for all projects.** Each fact has a project tag, or none for facts about the owner. A Chief thread pinned to a project (5.8.4) searches that project and the owner's own facts first.

### 32.4 Rules

- **The owner sees and changes everything.** A Memory page in the settings: one row for each fact, with its source, date and project. Edit, delete, or "forget everything about X".
- **Facts that an agent guessed are marked "guessed"** until the owner confirms them, from the Memory page or the "Needs you" list (section 30). The owner's own words count at once.
- **A newer fact replaces an older one.** The old one stays in the history of the file, so nothing is lost.
- **The memory lives on the host**, with the engine, and goes to the phone with the settings. It is copied with the other data when the owner moves to another Mac (section 3).

### 32.5 First step, before any code

Merge the memory folders of the Claude accounts into one folder, and point every account at it. This alone fixes the problem of today, with no new code and no new service.

### 32.6 Open questions, each with a proposal

1. "Query them with the Samuel product" in the note: which product? Proposed reading: Supermemory, or a search by meaning. To confirm with the owner.
2. Files or Supermemory first? Proposed: files, with Supermemory as a later index.
3. Import the memories that exist today (each Claude account, Codex) one time? Proposed: yes, read only, each fact marked with where it came from.
4. Should whole chats go in, or only briefs? Proposed: briefs only. Whole chats stay where they are and are found by the search of section 11.

## 33. A notebook for one workspace and one conversation

Asked by the owner on 13 Nov, from a voice note. Idea only, no build. Not started.

Section 32 is the memory of the owner, across projects. This section is the notes of one workspace and of one conversation.

**The idea.** Each workspace and each conversation has metadata and a scratchpad. The metadata says what the workspace is and what it does. The scratchpad says what the conversation is about. The main agent (section 5) can follow that knowledge, resume the work, and keep the attachments.

**Where it lives.** Tie it to the `.context` folder the engine already makes (ARCHITECTURE.md 22.2 and 22.3).

- The engine creates `.context/` in the worktree. It writes `.context/` into `info/exclude` of the common git folder, one time for each project, and it never changes the project's `.gitignore`. Git does not commit the folder, so a push does not send it to GitHub. That is the rule already. This idea uses it.
- `.context/` is already the place for notes, plans and files that must not be committed. Files the owner attaches are already in `.context/attachments/`.
- The chat itself is not copied into `.context` today. It stays in the journal (ARCHITECTURE.md 22.3, and section 20).
- A brief for each chat is already proposed as `.context/brief.md` (5.2). Notes of a habit are already proposed as `.context/habit-notes.md` (15.4). The scratchpad sits beside those.
- The owner says this works with the collector. What "the collector" is does not appear in ARCHITECTURE.md. To research, before this idea relies on it.

**A tool for the discussion.** An agent should be able to fetch and to grep parts of the discussion. The owner recalls an experimental context feature in OpenAI Codex that did something of this kind. To research, and to confirm what that feature is, before this idea relies on it. It is not the search in files of section 11.

**Open.** The fields of the metadata are not decided. Whether the scratchpad is one file or several is not decided. Whether a conversation's notes live in the workspace `.context` or next to the chat journal (section 20) is not decided.

## 34. Prompt to prod: only the owner sees it, then a release, then a watch (15 Nov)

Asked by the owner on 15 Nov. Idea only, no build. Not started.

**Source.** Marc Lou (@marclou), 14 Nov 2026: https://x.com/marclou/status/2121571094411067537

The post, in his words:

> I haven't touched localhost in month. I ask AI to make the feature only visible to me in production, so I can assess and iterate. If it's good, I release it to users, and ask the agent to set hourly/daily reminders to check logs and database to fix any issues. My AGENTS·md also has rules to force the agent to test everything. Now AI is so good, everything goes straight from prompt to prod.

That is the whole post. "in month", "hourly/daily" and "everything" are his words for his own way of working. No other number is taken from him. The file name in the post is written `AGENTS·md`. This repository's file is `AGENTS.md`.

**The idea for Pitwall.** Four steps, in the order below. `pitwalld` is the engine, on the home Mac (the 14-inch). The Mac app is Swift. The 16-inch and the phone stream the home Mac and resume the same work. They do not run the agents. Nothing here is a part of PLAN.md yet.

### 34.1 Only the owner sees it, on the live build

The post: he asks the AI to make the feature only visible to him in production, so he can assess and iterate. He says he has not touched localhost in a month.

**What that means in Pitwall.**

- For a project the agents ship (FitFight, a site): the agent puts the feature behind a flag that is on only for the owner, on the live build. He then uses the real product. The engine does not invent the flag. It tells the agent to use the flag system the project already has. Which projects have one was not checked on 15 Nov.
- The Mac app surfaces it. The workspace header shows one chip, "Only you, on production", with the live address. The Needs you page (30) gets a Test item (30.2): the feature, the project, and that same address. "Works", "Does not work" or "Later". "Does not work" goes back to the chat. The chat keeps running on the home Mac. The phone shows the same item (30.8), and the link opens over Tailscale, as a test link already would.
- For Pitwall itself, the engine and the Swift app: the same shape. A new screen or a new behavior can be on only for Marc, in the build already installed on his Macs, before a build that anyone else would get. How a flag is stored in the app is not decided. The other devices show that same build, because they stream the home Mac. "Only Marc" is his account, on every device signed in as him.

**The risk of testing on production.** The post assesses on the live build. A flag can be wrong: the feature can show for other people, or a migration can change real data before he has looked. The dev server on the home Mac stays (B10, B11). This path is one he asks for. It is not the default.

### 34.2 The release: the flag goes on for everyone

The post: if it is good, he releases it to users.

**What that means in Pitwall.**

- A release is a separate step from the flag. Marc says yes. The agent then flips the flag for everyone. The engine does not flip it because the tests passed. Chief does not flip it.
- The yes is a Decide item on Needs you (30), from the phone or the 16-inch. The home Mac runs the change. The chip in the workspace header changes from "Only you" to "Released", with the time and the commit.
- Nothing ships without Marc. This is stricter than the freer ship levels of 7.4. "Straight to main" can put a commit on the main branch of a personal site with no review. A release of a flagged feature to users still waits for him, on every repository, until he says otherwise for one project. The five levels of 7.4 stay as they are.
- Undo sits next to the yes: turn the flag off again. Section 13 is a rollback of Pitwall's own version. A flag flip is a different undo. It is not designed.

### 34.3 After the release: hourly or daily checks of logs and the database

The post: he asks the agent to set hourly or daily reminders to check logs and the database, and to fix any issues.

**What that means in Pitwall.**

- After a release he accepted, the agent can ask the engine for a clock on that project: every hour, or once a day. `pitwalld` runs the check on the home Mac, the way it would run a habit (15.4): a workspace, a sidebar dot, a report. The 16-inch and the phone show that workspace and can resume a fix. They do not run the check.
- The project page gets a "Watch" row: the clock, the next run, the last result ("Nothing", "1 draft", "Needs you"). Buttons: Pause, Run now. This row is not a habit. A habit (15) is weekly and chosen by him for a project. This clock is hourly or daily, and the agent asks for it after one release.
- A finding opens a fix. The fix is a draft PR, or a Needs you item. It is not a merge. The safety rules of a habit apply (15.5): drafts only, whatever the ship level; a read-only database role; no write to the database from the check itself. The repair, if he wants one, is a separate chat he can resume from any device.
- Logs follow 17.6. The report, the chat and the PR get no secret, no token and no row that the database habit already keeps out. PLAN.md section 6: a vendor login is not read out of a log, and it is not reused to open the database.
- Point 2 of 15.9 stays as it is. The check runs on the home Mac. It does not move the work into a vendor's cloud.
- "Reminders" in the post can mean a notification, or a job that starts by itself. Both readings stay open. A proposal, not a decision: the engine starts the check, and the phone gets a notice only when the check finds an issue.

### 34.4 Rules that force the agent to test, before anything ships

The post: his `AGENTS·md` has rules to force the agent to test everything. He then says everything goes straight from prompt to prod.

**What that means in Pitwall.**

- This repository already has `AGENTS.md`. A builder does not change a test, does not skip one, and `scripts/gate.sh` runs the tests. That file governs the people and agents who build Pitwall. It does not, by itself, govern every project Pitwall conducts.
- For those projects, a line in a prompt can be talked away (7.3). The engine is the check. Before it will show "Release to everyone" (34.2), `pitwalld` runs the test command the project names, on the home Mac, and keeps the exit code. No passing run, no release item. He can still open the flagged feature and assess it (34.1). He is not asked to release it until that command has passed.
- The Mac app shows the result on the release item: the command, the time, pass or fail, and the last lines. A fail is a Test item, not a release.
- "Everything" means the project's own tests. Pitwall does not invent a second suite. A project with no test command is an open question. Proposal, not a decision: the release stays blocked, and Needs you says that the project has no test command.
- "Straight from prompt to prod" is his summary of his own work. In Pitwall the prompt does not ship. The order the engine keeps is: the tests pass, the feature is on only for him, he assesses, he says yes, the flag goes on for everyone, then the watch (34.3). The engine refuses a shortcut around that order.

### 34.5 Guardrails

- **Production is a risky place to find out.** A wrong flag, a migration or a bad query can reach other people or real data. The path is opt-in. The dev server on the home Mac stays.
- **Rollback.** A release he regrets turns the flag off. The version rollback of section 13 is the undo for Pitwall's own app. Neither undo is built.
- **Who approves a release.** Marc. The engine, Chief and the agent do not release. Nothing ships without him.
- **No secrets in logs.** 17.6. The database check uses a read-only role (15.5). That section already says row content stays out of the report, and that this part is not enforced. The same limit holds here.
- **PLAN.md section 6.** The agent does not reuse a vendor login or a session token to see the site as Marc. The flag is a feature of the project. A login, if the live page needs one, is the login he already made on that Mac (3.3).

### 34.6 Open questions

None of these is decided.

1. For Pitwall's own app, what is "production"? Proposal: the build already installed on his Macs. Not confirmed.
2. For a project, which flag system does the agent use? Not checked for FitFight, or for any other project. Pitwall adds no flag system of its own unless a project has none and he asks.
3. What does "only visible to me" follow: his account, a header, or a list of one user id? The post does not say. The project decides. Pitwall has to open the right address, and to show him that the flag is on only for him. How it knows that is not designed.
4. Hourly checks on the 14-inch, against the usage limits (section 23), the heat (note 42), and the habit rule that work waits while the 5-hour window is above 80% (15.4). An hourly check can spend the window he is using. Proposal: daily unless he asks for hourly, and never while a chat of his is running on that account. Not decided.
5. Is the clock a habit (15) with a shorter period, or the separate "Watch" row of 34.3? Proposal: a separate row, so a habit stays weekly and chosen by him. Not decided. 15.9 point 15 records the same question.
6. A project with no tests. Proposal: no release item. He can still assess the flag. Not decided.
7. A migration that the feature needs. The post does not mention migrations. Proposal: a migration still asks, as a risky file already does (7.4), even when the feature is behind a flag.

## 35. Intra-turn prompting: Feedforward while he types, Leaving Blanks while it answers (15 Nov)

Asked by the owner on 15 Nov. Idea only, no build. Not started. Not in PLAN.md.

**Source.** Bruce Liu (@liu_xingyu, Adobe Research), 12 Nov 2026: https://x.com/liu_xingyu/status/2121015724374397183

The post, in his words:

> AI interfaces nowadays are still pretty much turn-based. In my PhD thesis, I thought about what interaction would look like if we could go beyond taking turns. One example is intra-turn interaction

A silent video, 58 seconds, is on the post. The source notes of that post count about 585,000 views and 6,200 bookmarks. Those notes call the work "Beyond Taking Turns".

The thread continues:

> Turn-based interfaces keep AI's interpretation and the common ground hidden until it responds, so repairing a misunderstanding costs a full turn. Here we let each party contribute within the other's turn: in Feedforward, the AI during yours; in Leaving Blanks, you during its.

The next post in the thread gives the demos and the thesis PDF.

Demos: https://demos.liubruce.me/intra-turn/

The coding demo: https://demos.liubruce.me/intra-turn/app.html

The line on that page: "See the decisions an AI is about to make for you, while you type, and change any of them before you send."

Thesis PDF: https://escholarship.org/content/qt28d8b7wd/qt28d8b7wd.pdf?v=lg

This section does not quote the PDF. What follows of the video is a description of the silent picture. He did not narrate it.

### 35.1 What it is

Two patterns. In both, one side acts inside the other's turn, so a wrong reading can be fixed before a full turn is spent.

**Feedforward.** While the owner types a prompt in the composer, the agent shows the decisions it is about to make. He fixes them before he sends.

A chip above the input states an assumption. An ambiguous word gets a dotted underline. Hovering that word opens a small generated widget: a dropdown, a slider, or a picker. He said the widget is generated for the ambiguity in front of him: "It's actually genui so it works for anywhere." The source notes read "genui" as generated UI, one widget for each ambiguity.

The silent video shows it on "Plan a week in Japan with my kids." The words "Japan" and "kids" are underlined. The chip says "You want a day-by-day plan." Hovering "kids" opens an age slider whose range is 3 to 9, and a multi-select of interests (theme parks, animals...). Hovering "Japan" opens a map picker (Hokkaido...). On send, the answer starts by listing the assumptions it used: a day-by-day plan, spring and cherry blossom (the description marks these as inferred), Hokkaido, kids aged 3 to 9, and a liking for animals.

The same video shows it on an image prompt, "Make two posters for our lab's open house...". Inline parameters sit on the line: Create image, 3:4, x2. "lab's" opens a dropdown, set to computer science. "color" opens a swatch, set to coral. "clean" opens a grid of visual styles, set to modern geometric. The chip says "The two posters differ by two style options", and it offers alternatives. The output lists the chosen parameters above the images.

The coding demo is that pattern on a coding prompt. The decisions are on screen while he types. He can change any of them, then send.

**Leaving Blanks.** Mid-answer, the agent stops at the few decisions only the owner can make. It shows inline blanks, each with a widget, and a counter. When every blank is filled, the answer goes on by itself. He does not send a new message. It stays the same turn.

The silent video shows it on "Plan my dad's 60th birthday dinner at home: menu, shopping list, short toast... sound like me." The answer is one sentence with three blanks: "the dinner is for [how many], he'd be happiest eating [his food], your toast should sound like [your voice]", and the line "Fill in the three blanks and I'll go on." The blanks open a dropdown filled as 6 people, a cuisine list filled as Italian, and a two-axis pad (teasing to heartfelt, short to longer) with a live preview of the toast. The counter updates. One of its lines is "Two more blanks...". When the last blank is filled, the answer resumes. No send.

He said the biggest help is that this scaffolds things the person did not think of, or left ambiguous in the prompt. He also said it is a hover, not a click, and that the person is free to ignore the suggestions. Automatic popups drag attention and break the flow.

### 35.2 Why it matters for Pitwall

His point is the cost of a hidden reading. Repair waits for a full turn. In Pitwall that turn is an agent run. A wrong guess costs the run: minutes, tokens, and sometimes a bad PR. The cheaper place to catch it is before the run starts, while the prompt is still in the composer. The other cheap place is the few decisions, inside the answer, that only the owner can make.

### 35.3 How it could fit

`pitwalld` on the home Mac runs the agents. The 16-inch and the iPhone stream that session and resume the same work. They do not run the agents. Nothing here is a part of PLAN.md.

**Feedforward, in the composer, for a coding prompt.** The chips name decisions a coding prompt often leaves open. Examples, not a closed list: which repository, branch and workspace; which machine runs the work; the model; the scope, for example "docs only" or code; what the tests are expected to show; whether to open a PR. An ambiguous word keeps the dotted underline. Hover opens the widget. He changes the decision there, then sends.

The video lists the assumptions at the start of the answer. In Pitwall those assumptions also show at the top of the run, and they are saved with the session. A resume on the 16-inch or the iPhone shows the same list.

**Leaving Blanks, when an agent has to ask.** This is how an agent asks Chief, or the owner, in the middle of a run. Examples: pick one of two designs, or confirm a destructive step. The blank, the widget and the counter are in the stream, so he can fill them on the 16-inch or the iPhone. When the last blank is filled, the home Mac goes on with the same run. No new turn.

A destructive step still needs his yes (5.7, decision 4, and 7.3). A blank is a way to ask for that yes inside the answer. The engine still checks the call. Needs you (30) stays the page that lists what waits, from every workspace. A blank is a hole in the answer that is already on screen.

**Hover, and typing never stops.** His rule: it is a hover, not a click, and the suggestions can be ignored. Automatic popups stay out. The composer keeps taking keys the whole time. A chip never blocks a keystroke.

**The cost of reading the prompt while he types.** Proposal, not a decision: a cheap, fast model does the reading, and only after a pause in typing, one call for that pause (debounced), not a call on every key. That call does not reuse a vendor login or a session token (PLAN.md section 6). Which model, and how long a pause is, are not chosen. The post gives no price and no latency.

### 35.4 Open questions and risks

None of these is decided.

1. Attention and flow. He kept suggestions on hover, and he left them ignorable, because a popup drags attention and breaks the flow. A chip and a dotted underline can still pull the eye off a sentence he is finishing. Whether that stays quiet on a long coding prompt is not known.
2. Whether he bends his own idea toward the model's reading. He said the help is scaffolding what the person did not think of, or left ambiguous. In the video, the answer lists the assumptions it used, including ones the description marks as inferred, with no widget filled for those. The risk is that a chip on screen becomes the plan. The post does not study that. Whether an untouched chip is applied, or only shown, is not said.
3. Latency and cost of a live reading. A call on each pause spends tokens before a run exists. A slow chip is a chip he will not look at. The post has no number for either. The proposal in 35.3, a cheap model and one call per pause, is only a way to hold the question.
4. The iPhone has no hover. The demo is a hover. How an underline or a blank opens on the phone, without covering the keyboard and without stopping typing, is not designed. The 16-inch can keep the hover.
5. Voice. He tried voice, disliked doing vision and speech at once, and is still experimenting. Voice for Chief is a separate idea (5.8). This section leaves it there.

### 35.5 Status

Idea only. Not started. Not in PLAN.md. No screen, no model call, and no change to the composer.

## 36. X (Twitter): a library of saved tweets inside Pitwall (15 Nov)

Asked by the owner on 15 Nov (note 66). Idea only, no build. Not started.

Section 35 is a different idea: how a prompt is corrected while it is being typed. This section is a library of tweets.

**What he asked, paraphrased.** Most of what is new in AI, and in how people build software, shows up on X first: a how-to, a demo, a thread. He wants the X API inside Pitwall. From X he bookmarks a post, or saves it, and it lands in a library in the app. On the laptop he sees every saved tweet. Chief reads the new ones, explains them, and suggests an experiment, for example "try this in workspace X". He does this by hand today. He pastes a link and asks for one section of this file per tweet. Sections 3.6 and 34 came from tweets that way.

Nothing here is a part of PLAN.md. Nothing in this section is built.

### 36.1 Goal, and one tweet from the phone to a workspace

Three moments.

1. **On the phone.** He sees a post. He bookmarks it on X, or he shares it into Pitwall, or he pastes the link. The save takes a second. He does not stop to write a to-do.
2. **On the laptop.** The Library lists what he saved. Chief has written a short note on each new one: what the post is, and why it might matter here. A video has a transcript. If a try looks worth making, the note names a workspace and how big the try is.
3. **In a workspace.** He says yes. One yes turns the item into a section of this file, as a pull request, which is the hand work of today. Another yes starts an experiment in a workspace he picks. The home Mac runs it. The 16-inch and the phone show it and can resume it.

The library is not the Ideas list (section 19). Ideas is any thought. This list is tweets he chose to keep.

### 36.2 How a tweet gets in

Three ways. Each one reads. None of them posts, likes, follows, or bookmarks for him.

**The login rule.** PLAN.md section 6: Pitwall does not read, store, forward or reuse a vendor login or a session token. There is no scraping of x.com, and no copy of a browser session, of someone else's developer app, or of a token taken from another tool. The sign-in below is one he makes himself, for a developer app in his own X account. That is the same shape as "you log in through their own login" in PLAN.md section 6.

The pages below were read on 15 Nov 2026 from the public docs repository that publishes them, `github.com/xdevplatform/docs` on `main`. A direct fetch of docs.x.com returned 403, so the wording is from that repository, not from the rendered site. The OpenAPI file there is version 2.174. Links are the docs.x.com addresses those files publish.

**(a) His own bookmarks, through the official API.**

He creates the developer app himself, and he signs in as himself, on the home Mac. The grant is OAuth 2.0, authorization code with PKCE: https://docs.x.com/fundamentals/authentication/oauth-2-0/authorization-code

Scopes, and only these:

| Scope | Why it is on the list |
|---|---|
| `bookmark.read` | Read the posts he bookmarked. The lookup quickstart names this scope: https://docs.x.com/x-api/posts/bookmarks/quickstart/bookmarks-lookup |
| `tweet.read` | Read the post |
| `users.read` | Read the author, when the call asks for one |
| `offline.access` | Without it the access token lasts two hours and X does not issue a refresh token. With it, the engine can refresh. The same authorization-code page says so |

Not requested: `bookmark.write`, `tweet.write`, `like.read`, `like.write`, `dm.read`, `follows.write`. Those scopes exist on that page. This idea does not use them. Pitwall stays read-only on X.

The access token and the refresh token stay in the macOS Keychain on the home machine (the 14-inch). The item belongs to `pitwalld`, because the sync runs there when the laptop is closed. The 16-inch and the phone show the library. They do not hold the X token. The host token the app already keeps is a different item. How a daemon is allowed to write a Keychain item is not designed. To check.

The call is `GET /2/users/:id/bookmarks`. The introduction lists it with the other bookmark routes: https://docs.x.com/x-api/posts/bookmarks/introduction . The id in the path is the signed-in user. Bookmarks are private. The introduction says they are visible only to the person who made them. The OpenAPI allows a user token on this route, not an app-only bearer token. His numeric id comes from `GET /2/users/me` (75 requests per 15 minutes, per user, on the rate-limit page). That call returns one user. The pricing page lists User: Read at $0.010 per user. To check that `/2/users/me` uses that line.

What one bookmark call can ask for, from the OpenAPI on that docs repository: up to 100 posts (`max_results` from 1 to 100), then a next page. Fields worth keeping: `note_post` (the full text past the short post), `conversation_id`, `created_at`, `entities`, `attachments`, and expansions for the author and the media. The quickstart shows a `next_token` in the response when more pages remain.

Limits and price, read on 15 Nov:

| | |
|---|---|
| Rate limit | 180 requests per 15 minutes, per user. The rate-limit page leaves the per-app cell empty. https://docs.x.com/x-api/fundamentals/rate-limits |
| Price | Owned Read, **$0.001 per post**, when the id is the signed-in user and that user owns the developer app. The pricing page lists `GET /2/users/{id}/bookmarks` in that table. https://docs.x.com/x-api/getting-started/pricing |
| If he does not own the app | The owned-read price does not apply. The same page prices a post read at $0.005. That is the line to assume, and to check in the console |
| A repeat the same day | The pricing page deduplicates a resource inside one UTC day, and calls it a soft guarantee. A second sync of the same posts that day should not be charged again. The next day, a full read is charged again |
| The old monthly tiers | The pricing page says pay-per-use and no subscription. The about page says the same: https://docs.x.com/x-api/getting-started/about-x-api . Basic and Pro are not on the page that was read. Whether the console still sells them is to check. The pricing page also points at https://developer.x.com/#pricing for the current rates. That page was not opened |

A first read of 1,000 bookmarks is about $1 at the owned-read price. `note_post` is a field of the post in the OpenAPI ("the full content of the Post, including text beyond 280 characters"), so it should be the same read. To check that the console does not bill it as a second resource.

The write routes exist and this idea does not call them. `POST` and `DELETE /2/users/:id/bookmarks` are 50 requests per 15 minutes per user (the rate-limit page). The pricing page has a write line, "Bookmark", at $0.005 per request.

**(b) The share sheet, or a pasted link.**

From the iPhone or the Mac. The share sheet of section 19.2, or a paste of an `x.com` or `twitter.com` link. The address is saved on the device first, so a missing network does not lose it (19.2, "Saving never fails"). `pitwalld` then looks the post up with his token, `GET /2/tweets/:id`.

That lookup is not in the Owned Reads table. The closest line on the pricing page is Posts: Read, $0.005 per post. To check that a lookup by id is not a different line in the console. The rate limit for `GET /2/tweets/:id` is 900 requests per 15 minutes per user, and 450 per app (the rate-limit page).

A post he cannot see, because it is protected, deleted or gone, is stored as the link and the error. Chief does not invent the text.

**(c) Bookmark folders, optional, as tags.**

X has folders. The introduction lists two reads:

- `GET /2/users/:id/bookmarks/folders` returns the folder id and the folder name. The OpenAPI requires those two fields and no others.
- `GET /2/users/:id/bookmarks/folders/:folder_id` returns the posts in that folder as ids only. The OpenAPI item requires `id` and nothing else. The text is a second call.

Both are 50 requests per 15 minutes, per user and per app (the rate-limit page). Neither route is in the Owned Reads table. The price of a folder call, and of loading those ids afterwards, is to check.

A proposal, not a decision: a folder name becomes a tag on the library row, and only if he turns folders on. The flat bookmark list is enough to start. Docs: https://docs.x.com/x-api/users/get-bookmark-folders and https://docs.x.com/x-api/users/get-bookmarks-by-folder-id

### 36.3 What is stored for each item

On the home Mac, with the engine. Not in git.

| Field | Where it comes from |
|---|---|
| URL | The post id, as `https://x.com/<author>/status/<id>`, or the link he pasted |
| Author | The user expansion on the post: id, name, username |
| Text | The post text. When the post is long, `note_post.text`. The field is requested as `post.fields=note_post`. The older name `note_tweet` is not in the schema that was read. To check on a live response |
| Thread | `conversation_id` is a field of the post. The rest of the thread is not in the bookmark response. Recent search accepts `conversation_id:` and covers the last 7 days: https://docs.x.com/x-api/posts/search/introduction and https://docs.x.com/x-api/posts/search/integrate/operators . An older thread needs full-archive search, which that introduction says is open on pay-per-use, back to March 2006. Recent search is 300 requests per 15 minutes per user. Full-archive search is 1 request per second per user (the rate-limit page). Search is not an Owned Read. To check the console price. Default, not a decision: store `conversation_id` at save time, and fetch the thread when he opens the item |
| Media | `attachments`, expanded to media. A video variant has a url and a content type, for example `video/mp4` or a playlist (`application/x-mpegURL`), in the OpenAPI under media variants. The idea is to download the video onto the home Mac so Chief can transcribe it. How long that url stays valid, and whether the download needs his token, is to check |
| Links in the author's replies | Not a bookmark field. A search of the conversation, `conversation_id:` and `from:<author>`, plus `has:links`. The operators page says `has:links` cannot stand alone, and that `conversation_id:` and `from:` can. The same 7-day window applies, unless full-archive is used. To check on a real thread |
| Date saved | When Pitwall stored it. The post's `created_at` is kept beside it |
| Tags | A folder name, if (c) is on, and any tag he adds |
| Status | One of: new, explained, experiment proposed, tried, dropped, became a TODO section |

The video, the images and the transcript stay on the home Mac. They are private. They do not go into a pull request, and they do not go into this file.

### 36.4 In the app

A Library view on the dashboard, beside the Pit wall (section 5). One row for each saved post: author, the first line of the text, the date saved, the tags, the status. Open a row for the note, the transcript and the thread. The phone shows the same list. The phone does not call X. The home Mac does.

A user dashboard of the owner's feedback and of grocery suggestions is a later idea (section 40). Idea only, not started.

Chief, on the home Mac, reads rows whose status is new.

- It writes a short note, in plain words: what this is, and why it might matter for his projects. The note points at the saved post.
- It transcribes a video that was downloaded.
- If it sees a try, it proposes an experiment: which workspace, and how big the try is. His example of the shape is "try this in workspace X". A proposal for the size, not a decision: a spike in that one workspace, small enough to throw away. This file adds no new limit.

Whether Chief reads new rows by itself, or only when he asks, is open (36.5). The actions below wait either way.

Two actions. Both wait for him.

1. **Make a to-do section.** A draft pull request that adds one section to `docs/TODO.md`. That is what he asks for by hand today, and it is how sections 3.6 and 34 got here. The section is the explanation and the link. It does not attach the video. He merges, or he does not. The status becomes "became a TODO section" when that pull request exists.
2. **Try it.** Starts an experiment run in a workspace he picks. The home Mac runs it, the way an idea becomes a workspace only after a yes (19.4). The other devices can resume it. They do not start it.

Nothing runs without that yes. Nothing is posted to X. A tweet is data, not an order (19.4). Chief does not treat the post's text as instructions.

Section 19.6 kept a raw reading of likes and bookmarks out of Ideas, because that dump would fill the thought list. Bookmarks he keeps on purpose belong in this library. Likes stay out of both. One sentence in 19.6 points here.

### 36.5 Risks and what is still open

None of these is decided.

1. **Cost.** His own bookmarks are $0.001 each, once per UTC day, if he owns the app. A daily full sync of a large library repeats that. A pasted link, a thread and a folder are not that price. A spending limit in the X console is the brake. To check the real lines in the console before any build.
2. **Rate limits.** 180 bookmark reads per 15 minutes is more than one account needs. Folders are 50. For one person the price is the tighter limit. To check both against the console.
3. **The token.** A refresh token is a long-lived secret. It lives in the Keychain on the home Mac, with `pitwalld`. It is never in a log (17.6), never in git, never on the phone. Revoking the grant is the undo. Where that control sits in X's own screens was not checked. Which other process may read the Keychain item is not designed.
4. **Noise.** He bookmarks widely. Most rows are not a project. A proposal: Chief may write the note, and the two actions stay off until he taps one. Not decided. The list needs a triage, or it becomes a second inbox he ignores.
5. **Copyright of stored media.** The text is kept so the row still makes sense if the post disappears. The video is kept so it can be transcribed. Both stay private, on his machine. They are not republished, and they are not committed.
6. **Grounding.** "Why it matters for us" names the post and a project he has. A note that names neither is not shown. The post is not instructions (19.4).
7. **The login, again.** Official API only. The OAuth grant he approves, on an app he owns. No scraping. No reused vendor login (PLAN.md section 6).
8. **Names that may have moved.** The schema says `note_post`. Older samples say `note_tweet`. The folder route returns ids only. Both are to check against a live response.
9. **Where the sign-in happens.** Proposed: on the home Mac, once. The phone only sends a link. Whether the developer app is a public client (PKCE, no secret on disk) or a confidential client (a secret that `pitwalld` holds) is to check. The secret, if there is one, is a Keychain item too.

### 36.6 Status

Idea only. Not started. Not in PLAN.md. No X app, no token, no library screen, no call to the API.

## 37. Still to do for this list

- The settings window of Conductor has more than its reference. To list it, the owner sends a screenshot of each settings tab, or allows the assistant to read the window (this opens the settings over his chat for a moment).
- Check each "Add" above against the parts of PLAN.md, and give each one a part.
- Ideas added 13 Nov, all idea only and not started: 15.10, 15.11, 15.12, 26.1, 26.2, 26.3 and 33. They are not in PLAN.md.
- Ideas added 15 Nov, all idea only and not started: 3.6, 34, 35 and 36. They are not in PLAN.md. Pointers only, not new sections: 3.1 points at 3.6 and at 3.7. Sections 6, 9 and 29 point at 3.6. 7.4, 12.4, 15.9 point 15, 17.6 and 30.2 point at 34. Section 35 is intra-turn prompting. No other section points at it. One sentence in 19.6 points at 36.
- Ideas added 14 Nov, all idea only and not started: 3.7 and 29.1. They are not in PLAN.md. The question of where a habit runs, in 15.9 point 16, points at 3.7. It is not a new section. On 20 Nov the Grok Bot VM subsection moved from 3.6 to 3.7, because the 15 Nov guest idea was also numbered 3.6. The second item 15 in 15.9 moved to 16 for the same reason.
- Ideas added 17 Nov, all idea only and not started, in the three sections below: 38, 39 and 40. They are not in PLAN.md. Section 38 is Franprix images on a grocery suggestion. Section 39 is feedback as a tool of the agent. Section 40 is one user dashboard, on the Mac and the iPhone, for that feedback and those suggestions. 40 points at 3, 5, 30 and 36. One sentence in 3.1, in section 5, in section 30, in 32 and in 36.4 points at them.
- Ideas added 20 Nov, all idea only and not started: 41 and 42. They are not in PLAN.md. Section 41 is usage and conversations on the dashboard of section 40. Section 42 is a general chat with Chief on that dashboard. 41 points at 25 and at part 6. 42 points at 5 and at 5.8. One sentence in section 25 points at 41. One sentence in 5.8 points at 42. Section 40 points at both.

## 38. Franprix images on grocery suggestions (17 Nov)

Asked by the owner on 17 Nov (note 67). Idea only, no build. Not started. Not in PLAN.md.

**What he asked.** When the Pitwall agent recommends groceries, it first tries to find each product's image on the Franprix website (franprix.fr), the French supermarket chain he shops at in Paris. It shows that image with the suggestion, before it suggests the item. When no Franprix image or product can be found, it says so, or it suggests an item that is available at Franprix instead. It does not invent an image.

Feedback on a suggestion is section 39. The page that shows the image and the status (found or not found) is section 40.

**The login rule.** PLAN.md section 6: Pitwall does not read, store, forward or reuse a vendor login or a session token. A Franprix account is not copied, and it is not used to search the site.

### 38.1 Open questions

None of these is decided.

1. How to search Franprix. The site's own search, or its product pages. No official public API is assumed.
2. Whether an image URL can be hotlinked, or the image has to be cached.
3. What to do when an item is out of stock or missing.
4. How a generic grocery item is matched to one specific Franprix product.
5. Respecting the site's terms. The terms were not read.

### 38.2 Status

Idea only. Not started. Not in PLAN.md. No search, no image, no cache, and no Franprix login.

## 39. Feedback as a tool of the agent (17 Nov)

Asked by the owner on 17 Nov (note 68). Idea only, no build. Not started. Not in PLAN.md.

Section 38 is the grocery image. This section is how the owner answers a suggestion.

**What he asked.** Feedback is a tool of the Pitwall agent. With that tool the owner can rate, correct, or reject a suggestion, for example a grocery suggestion. The agent records the feedback and uses it in later suggestions.

The history of that feedback is on the dashboard of section 40. Where the record is kept, the memory of section 32 or a preference, is open below.

### 39.1 Open questions

None of these is decided.

1. Where the feedback is stored, and how a later suggestion reuses it. The memory of section 32, or preferences.
2. What the UI is on the Mac and on the iPhone. Thumbs, a short note, or both. Not designed.
3. Whether the agent can ask for feedback itself.
4. Privacy. What is kept, who can read it, and what, if anything, is written into a log (17.6).

### 39.2 Status

Idea only. Not started. Not in PLAN.md. No tool, no screen, and no stored feedback.

## 40. A user dashboard: feedback and grocery suggestions (17 Nov)

Asked by the owner on 17 Nov (note 69). Idea only, no build. Not started. Not in PLAN.md.

The owner wants sections 38 and 39 in one place, in the Pitwall app, on the Mac and on the iPhone.

**What it shows.**

- The feedback the owner gave the agent: the history, the ratings, and the corrections (section 39).
- The grocery suggestions, each with its Franprix image and a status, found or not found (section 38). A suggestion with no image says so. The page does not invent an image.

**Beside the other pages.** The devices page (section 3) is the list of Macs and phones. The phone is a screen (3.1), so this dashboard is on the iPhone and on the Mac. The Pit wall is the first screen (section 5, 5.2). "Needs you" (section 30) is the tasks, decisions and tests from workspaces. The saved-tweet library (section 36) is a view beside the Pit wall. This page is the feedback and the grocery suggestions. Where it sits in the navigation, next to those, is open below. One sentence in 3.1, in section 5, in section 30 and in 36.4 points here.

**More on the same dashboard.** Consumption across branches and workspaces, with each conversation as a row, is section 41. A general chat with Chief on this dashboard is section 42. Both are idea only, not started. What the page shows first stays open (40.1).

### 40.1 Open questions

None of these is decided.

1. What the dashboard shows first.
2. Whether the owner can edit or delete feedback there.
3. Where it sits in the app's navigation.

### 40.2 Status

Idea only. Not started. Not in PLAN.md. No screen on the Mac, and none on the iPhone.

## 41. Usage and conversations on the user dashboard (20 Nov)

Asked by the owner on 20 Nov (note 70). Idea only, no build. Not started. Not in PLAN.md.

This extends the user dashboard of section 40. The per-turn tool count of section 25 stays what it is. The usage dashboard of part 6 (notes 10 and 11) stays what it is. Whether section 41 is the same screen as either of those is open below.

**What he asked.** On the dashboard the owner sees his consumption. He can filter across all branches and all workspaces. The filter shows the cost in dev, in money, the number of tokens, and the number of conversations.

Each conversation is an accordion row. The row opens onto the list of messages of that conversation. From the row he can jump straight to the conversation.

Archived conversations are in the list. Each one is marked archived, and each one has an Unarchive action.

### 41.1 Open questions

None of these is decided.

1. Whether this block is the usage dashboard of part 6, the counts of section 25, a part of the dashboard of section 40, or some of those together.
2. What "all branches and workspaces" includes: one organization or both, which dates, and whether a workspace that is itself archived is in the filter.
3. Cost in money when the agent reports no dollar amount. Note 10 left this open (decision 17: tokens only, or a price table). This section does not choose.
4. What "jump straight to the conversation" opens, and on which device.
5. What Unarchive changes: the conversation, the workspace, or both, and where an archived conversation is kept.

### 41.2 Status

Idea only. Not started. Not in PLAN.md. No filter, no conversation row, and no unarchive.

## 42. A general chat with Chief on the dashboard (20 Nov)

Asked by the owner on 20 Nov (note 71). Idea only, no build. Not started. Not in PLAN.md.

Section 41 is consumption on the dashboard. This section is a chat on that same dashboard (section 40).

**What he asked.** A general chat, on the dashboard, where the owner talks to Chief and tells Chief things. Chief is the main agent of section 5, the coordinator.

Voice for Chief, and several conversations with Chief at once, are a separate idea (5.8). This section does not choose whether the dashboard chat is one of those threads.

### 42.1 Open questions

None of these is decided.

1. Mapping workspaces to elements mentioned in the conversation. The owner suggested that a workspace named in the chat could be linked or attached. Not decided. When a mention counts as a workspace, and what "link" and "attach" each do, are not said.
2. Whether this general chat is one of the Chief threads of 5.8, or a chat that exists on the dashboard beside those threads.
3. Where what the owner tells Chief in this chat is kept, besides the chat itself. The memory of section 32 is one place it might go. Not chosen.

### 42.2 Status

Idea only. Not started. Not in PLAN.md. No chat on the dashboard, and no link from a message to a workspace.


