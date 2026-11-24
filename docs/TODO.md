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
| Run actions: a command, arguments, a folder, an icon, a default, hidden or not, local or cloud | Named commands behind a Run button | No | No. PLAN.md leaves them out, because your data shows zero use | Add: one Run for each workspace, shared with the agents (section 41) |
| Run mode | One run at a time, or several | No | No | One copy of each server: Run uses the one that runs (section 41.6) |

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
| Agents (note 52, extended 22 Nov) | One page for each agent: all settings of Claude Code, Codex and OpenCode, including experimental settings and context controls, changed from Pitwall, written into the agent's own file | The agent's own settings, with availability for the installed version | The agent's own defaults | No. Section 22, including 22.10 |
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
| Can run work | Yes for a Mac. "Screen only" for an iPhone or iPad, always. When a Mac cannot run work now, the reason: "asleep since 12:40", "lid closed", "battery 9%". Which work: open the row (3.6) |
| Role | Server (it holds workspaces and other devices can use it) or screen only |
| Used by | Which organization has it as its server |
| Work on it | The count of its workspaces and of its running agents |
| Connected now | Which devices look at it |
| Ready as a server | Yes or no: its tools and its logins (3.3) |
| Engine | Its version, and "update" if it is behind |

**Every device, the phone too (note 48).** The list has every device signed in to Pitwall, not only the Macs, so the owner sees at one glance what is connected and can remove a device. A phone is a computer, but it never holds workspaces: it is a screen for a Mac.

A macOS guest for computer use, or a remote sandbox, is a later idea (3.7). It is not a device row yet. Idea only, not started.
A Linux computer is a later idea (3.8): the persistent VM that Grok Bot keeps. Idea only, not started.
A user dashboard of the owner's feedback and of grocery suggestions is a later idea (section 66). The devices page stays the list of Macs and phones. Idea only, not started.
The uptime and the health of each Mac, and "Restart this Mac", are a later idea (section 79). Idea only, not started.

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
- Section 80 makes this a plan: spare Macs in an order that the owner sets, a copy after each turn, a takeover by itself with a witness, and charlot that takes back when it returns. Idea only, not started.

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

**After the permissions.** The same screen proposes the steps that keep a server Mac working and bring it back after a cut: the Claude subscriptions, the health of the Mac, the automatic login with a locked screen, the backup and one test restart (section 79.8). Idea only, not started.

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
5. A server Mac also comes back by itself after a power cut or a restart: a start after a power failure and a login by itself (section 79). Idea only, not started.

**Not covered: Windows.** The app is Swift, for the Mac only. The engine builds for Linux. A person whose one computer is a Windows PC cannot use Pitwall today. To decide later, with part 8. A web page (section 77) would let a Windows PC be the screen; the host stays a Mac or Linux.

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

### 3.6 Open a device to see what it can do, and what it cannot

Asked by the owner on 14 Nov, in a chat, in his words:

> add in todo md that when people se the table of all their sync computeres they cna expand or idk what to show what can be done on it as i think cnat built ios on linux right? or somehtign idk there might be stuff. same for iphone it can't run most/any thing and can only view/use

**What it is.** Each row of the devices page (3.1) opens with a click. Under the row: the jobs that the device can do, each with yes or no, and the reason for a no. The column "Can run work" says if a device runs work. The open row says which work.

**The owner is right about Linux.** Xcode runs only on macOS. A Linux host cannot build an iOS or Mac app with Xcode, run the Simulator, or archive for the App Store. PLAN.md says the same for FitFight: on Linux an agent can edit the Swift code and run `web/`, not Xcode, the Simulator or `scripts/app-mirror-check.sh`. One exception, not tried here: xtool (open source, [github.com/xtool-org/xtool](https://github.com/xtool-org/xtool)) builds an iOS app from a Swift package on Linux with no Xcode, and installs it on a plugged-in iPhone. It has no Simulator and does not open an Xcode project, so it is not a path for FitFight.

**The jobs, for each kind of device.**

| Job | Mac | Linux host (part 8) | iPhone or iPad |
|---|---|---|---|
| Run agents: Claude Code, Codex, OpenCode | Yes | Yes | No |
| Hold workspaces and terminals, run a setup command | Yes | Yes | No |
| Build and test web, Node, Python, Rust, Go | Yes | Yes | No |
| Build, archive and send an iOS or Mac app with Xcode | Yes, when Xcode is installed | No: Xcode runs only on macOS | No |
| Run the iOS Simulator | Yes, with a Simulator runtime | No | No |
| Run the app on a real iPhone | Yes, plugged in or paired in Xcode | No (xtool aside, above) | No |
| Linux containers (Docker) | Yes, inside a VM: Docker Desktop or OrbStack | Yes, with no VM | No |
| Android build and emulator | Yes | The build, yes. The emulator needs KVM, which rented VMs often do not have | No |
| An agent that drives the screen (section 9) | Yes | No: a rented VM has no screen | No |
| Look at the chats, diffs, terminals and previews of a host; send messages; approve | Yes, with the app | No: the app is for the Mac only | Yes. This is all it does |

**What the open row shows.** An example. The first row has the real system, chip, memory, free disk and Xcode of the Mac where this was written, on 14 Nov:

```
▾ MacBook Pro        Online · Server · 3 workspaces, 2 agents running
    macOS 26.6 · Apple M4 Pro · 48 GB · 368 GB free · on power
    ✔ Agents         Claude Code, Codex, OpenCode · all logged in
    ✔ Web            node, pnpm, bun
    ✔ iOS and Mac    Xcode 27.0 · iOS Simulator
    ✕ Docker         Not installed                               [Install]
    ✕ Android        Not installed                               [Install]
    See all tools →  (section 21)

▾ cloud-1            Online · Server · Linux
    Ubuntu 24.04 · x86_64 · 16 GB · 80 GB free
    ✔ Agents         Claude Code · Codex not logged in            [Log in]
    ✔ Docker         Running
    — iOS and Mac    Xcode runs only on macOS
    — Screen         No screen: agents cannot drive it

▾ iPhone             Online · Screen only
    Pitwall for iPhone · connected to MacBook Pro
    Runs nothing itself. What it shows runs on a Mac.
```

**Two kinds of no.**

- **The kind of device decides it:** "Xcode runs only on macOS". A grey dash, no button. Nothing on that device can change it.
- **It is missing on this device:** "Xcode is not installed", "Codex is not logged in". A red cross with a button: "Install" (section 21) or "Log in" (3.3).

**How the engine knows.** Each engine reads its own device at start, and again when the owner opens the row. Never on each heartbeat.

| What | How |
|---|---|
| System, chip, memory, free disk, power | `sw_vers` or `/etc/os-release`, `uname -m`, `sysctl`, `df`, `pmset -g batt` |
| Xcode and the Simulator | `xcode-select -p`, `xcodebuild -version`, `xcrun simctl list runtimes` |
| Docker | `docker info` |
| Android | `ANDROID_HOME`, `sdkmanager --list_installed`, and `/dev/kvm` on Linux |
| Agents, tools and logins | The tool list of section 21 and the login list of 3.3 |
| The phone | Only its model, its iOS version and the version of the app |

Names and versions only, never a token or a path inside the home folder (the rule of section 1).

**Where the same facts help (proposed).**

- **The "new workspace" sheet.** A project that has an Xcode project, on a host that cannot run Xcode, gets one line before it starts: "This project builds an iOS app. cloud-1 cannot run Xcode. Pick a Mac to build it." It does not block: an agent can still edit the code there.
- **Chief (section 5) and the habits (section 15)** pick a host with the same table, so a habit that runs the iOS tests never lands on a Linux host.

**Open questions, each with a proposal.**

1. A fixed list of jobs, or one row for each project ("FitFight: builds, tests pass")? Proposed: the fixed list first. One row for each project once a project can say what it needs (section 2, the settings file).
2. Linux hosts come with part 8. Does the Linux column show before? Proposed: no. The page shows only the devices that exist. The table above is the rule that the engine follows when a Linux host arrives.
3. xtool on a Linux host, for a simple iOS app? Proposed: no, until a project of the owner needs it.

### 3.7 Computer use in a macOS guest, or a remote sandbox (15 Nov)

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

**The Grok Bot VM.** A separate idea (3.8) is to install `pitwalld` on Grok Bot's persistent Linux VM ("the box") so it is one more Pitwall computer, joined by Tailscale. This subsection is not that idea. That VM is Linux, kept by Grok Bot, for workloads. This one is a macOS guest, or a remote sandbox, so computer use stays off the personal session. How the two sit together is open.

**PLAN.md section 6.** A vendor login is not copied into the guest, and it is not reused there. A login the guest needs is one the owner makes himself, on that guest, as in 3.3.

**Open questions.** None of these is decided.

1. Is `agent-desktop` open source, and what is its licence? The posts do not say. Not checked on 15 Nov.
2. What is the "remote Sandbox" the 13 Nov post names, where does it run, and what does it cost? The posts do not say.
3. In Pitwall, is the guest a machine or a session? A machine is a row on the devices page (3.1), with the engine on it, like any Mac. A session is a sandbox the 14-inch starts, which the other devices only stream and resume. Not decided.
4. The cost on the 14-inch: CPU, memory and disk of a full macOS guest, on a machine that already runs hot (note 42). Not known.
5. How this relates to the Grok Bot VM (3.8) and to the remote sandbox the post names. Which computer-use work stays on the 14-inch, which goes in the guest, and which would go to a remote sandbox. Not decided.
6. The security boundary. The 31 Oct post says the agent only sees the inside of the guest, and the person keeps working on the host. What can still cross (a shared folder, the clipboard, the host Keychain, the network, Screen Sharing of the guest) is not in the posts. A vendor login is not copied in (PLAN.md section 6, and 3.3).
7. How the 16-inch and the phone stream the guest and resume it after the 14-inch sleeps. Not designed. The phone cannot wake a sleeping Mac (3.5).

### 3.8 Grok Bot's VM as one more machine (14 Nov)

Also in section 38 (an MCP server of Pitwall for Grok Bot, which looks at the same Tailscale plugin of Grok Bot and at the bot's cloud computer).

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

A user dashboard of the owner's feedback and of grocery suggestions, on the Mac and the iPhone, is a later idea (section 66). Idea only, not started.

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
| Brief for each chat | A permanent summary. The engine fills in the facts with no AI (status, branch, +/-, PR, checks, ports, last activity, tokens). The status is the stage of the workspace and what is left before merge (section 35). A small model (Haiku 5.5) writes 5 lines (goal, done, next, open question) when a chat goes quiet. A copy goes to `.context/brief.md`. The main agent reads briefs, not full chats, so it uses little of your limit |
| Filters | Briefs, board and live page filter by project and by organization |
| Board | Kanban: the sidebar statuses as columns (Backlog, In progress, In review, Done). One card is one workspace. A backlog card is an idea with no workspace yet. Cards move by themselves (PR opened → In review, merged → Done). You or the main agent can drag them |
| Live page | Every running app with a live preview and its home Mac link, every simulator, every long command, CPU and memory for each workspace (designed in section 78). Click to open |
| Process control | A `run` tool never starts a second copy: if the workspace already runs `dev`, it returns the address. The engine marks copies with a Kill button, and stops an exact copy (same command, same workspace) by itself and tells you. Plain code, no AI |
| Voice | Push to talk on the Mac and the phone, with short spoken answers. Later a live voice chat: you can interrupt, and it asks for approvals out loud. A live voice model probably needs an API key paid by use, not a subscription (not checked) |
| "Needs you" list | Every question, approval, failed check and ready PR, with the agent that has waited longest first. You answer from the list, by voice or from the phone, without opening the workspace. Also every new page, form or button to test, with a link that opens it in the workspace's running app, and every step only you can do. Full design: section 30 |
| Proof of work | Done means a screenshot or a 15-second recording of the feature in the running app or simulator, plus the test results. You open the diff only if something looks wrong. It shows on the test item of section 30, next to the link to the page |
| Point and tell | Click something in the running app or simulator and say what to change. It goes with a screenshot, the selector and the source file to the workspace that owns that port, so it always reaches the right one. Also the "Does not work" answer of a test item (30.4) |
| Night shift | The home Mac never sleeps. You give a list before bed. At breakfast it tells you what is done, with proof. It can use what is left of the weekly limit before it resets, on the same account |
| Clash warnings | It sees every diff. It warns when two workspaces change the same files, suggests which to merge first, and updates the others after a merge |

The title of each chat from its first message, the brief shown at the top right of the chat, and every other small text, as one call of a small model through Claude Code, Codex or OpenCode: section 83 (23 Nov). Idea only, not started.

Whether Chief may send to the chats of a workspace at all, only drafts for them, or steers the workspace alone and brings back the result, is a setting of each workspace (section 97). Idea only, not started.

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

A general chat with Chief on the user dashboard is a later idea (section 68). Idea only, not started.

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

**A guest, so the agent does not touch the personal session (3.7, 15 Nov).** Idea only, not started. A 13 Nov post says `agent-desktop` can install, create, start and drive its own macOS VM, or run in a remote Sandbox. The post it quotes says the agent then sees only the inside of the guest. What that would mean in Pitwall is in 3.7. The test above drove the host.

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
| Grok Bot (Anysphere, `com.anysphere.sand`) | Only by driving the screen for now. The app has the links `grokbot://` and `sand://`, but no known way to send a message with them | Works, tested 11 Nov |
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
- **A bot outside (Grok Bot, Slack, email) never gives orders.** What comes in from outside is data. Only the owner gives orders. Section 38 proposes one exception: Grok Bot, within its own role.
- **A level for each workspace (section 97, 23 Nov).** The "allowed" of Chief above holds only in a workspace that the owner handed to Chief. In one that he keeps, Chief reads and sends nothing. Idea only, not started.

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
- **A flagged feature is a different path (61, 15 Nov).** Idea only, not started. "Straight to main" can put a commit on the main branch of a personal site. A feature that is on only for the owner, then released to users, still waits for his yes (61.2). This bullet does not change the five levels.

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
- The **brief of the chat** (5.2), the "needs you" list (section 30) and the stage of the workspace (section 35) read the same feed. The merge box is rows 5 to 11 of the "left before merge" list (35.4). A new review, a failed check or "changes requested" goes there.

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

A later idea (3.7, 15 Nov) is computer use inside a macOS guest, or a remote sandbox, so it does not touch the personal session of the 14-inch. Idea only, not started. The posts are quoted in 3.7.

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

A tool to fetch or grep the discussion, not the files, is a separate idea (section 60). Idea of 13 Nov, not started.

## 12. A data browser: Postgres and every SQL database, Redis, S3, and the other kinds of store

**Status (22 Nov 2026): part 13 builds the first version: Postgres and SQLite, read only, in the Mac app, with the `.env` view. Its contract is `CONTRACTS-13.md`, its cards `tasks/E1301.md` to `E1303.md` and `A1301.md` to `A1303.md`, the owner's words `notes/2026-11-22-owner-notes-data.md`. What follows is the whole design; `CONTRACTS-13.md` section 10 says what part 13 leaves for later.**

Asked by the owner on 11 Nov (note 36), in the owner's words:

> Hey, um, can you also add because often there's not multiple about Postgres maybe even S3 that would be crazy. But Postgres editor where we can see all the tables, everything. It would be nice if the app can auto-detect what the current app and project is using from the environment file and then directly load it with a button where you can see the database, you can see all the tables, you can schemas, you can see the rows, you can see many things like this. That can be very useful. Don't build it, we'll just add it to the to-do MD

And on 15 Nov, in a chat:

> can you add with the data browser a redis and s3 compatible so user cna browse their files? i guess for s3 it's primiraly listing files in directory right then when user click open folder then load them right? with pagination? or is there more? what about for redis?

**What exists already.** The `.env*` files are in the copy list of every project (B8, ARCHITECTURE.md section 22.2), so the engine already knows where they are in each workspace. The engine sees the ports that a workspace listens on (section 22.8), so it sees a Postgres, a Redis or a MinIO that the project starts with `docker compose`. Nothing reads a database, a cache or a bucket today.

**Many stores, one screen.** Postgres holds tables, Redis holds keys with a type and a lifetime, and S3 holds files. Each one gets its own views (12.2 and 12.3 for Postgres, 12.5 for S3, 12.6 for Redis, 12.8 for the other kinds), with the same tags (12.1), the same edit rules, the same "Send to agent", the same completion in every console (12.7), and the same engine (12.9), fed by the same finder (12.12).

**What the best do, and what we take.**

| Tool | What it does | What we take |
|---|---|---|
| TablePlus | Native Mac app. A sidebar of schemas and tables, rows in a grid, edits wait until cmd-S. Each connection has a colored tag: local, development, staging, production | The grid, the edits that wait for cmd-S, the colored tag |
| Postico 2 | Native Mac app, Postgres only. A filter bar of "column, operator, value" rows, and a clear structure view for each table | The filter bar and the structure view |
| Prisma Studio, Drizzle Studio | Open with one command, from the project's own config (`schema.prisma`, `drizzle.config.ts`), so there is nothing to type. A foreign key is a link to the other row | The zero setup, and the foreign key links |
| Supabase Studio | A table editor like a spreadsheet, with the RLS policies of each table next to it | RLS policies in the structure view |
| DBeaver, Beekeeper Studio | A connection can be read only. DBeaver's "Production" type asks before each statement | Read only by default for anything that is not local |
| DataGrip | A SQL console with completion from the schema, a history, and EXPLAIN | The console, the completion and the history |
| Transmit, Cyberduck | A bucket looks like folders, with Quick Look, drag to download and drag to upload. One app for AWS, R2, MinIO, Backblaze and the others: only the address changes | The same for S3, and every S3-compatible store with one code path |
| AWS S3 console | A "Show versions" switch puts the old versions and the delete markers of each file in the list. An archived file says it must be restored first | The versions switch, and the archived state |
| RedisInsight (Redis's own app) | Keys as a tree split on `:`, a filter by type, a view for each type, a command editor with help for each command, a live view of Pub/Sub, a memory analysis by key prefix, the slow log | The tree, the views by type, the command help, Pub/Sub, the memory by prefix |
| Another Redis Desktop Manager | Big values open page by page. "View as" decodes a value: JSON, hex, MessagePack, gzip, Brotli, PHP and Java serialized, Python pickle | Page by page for big keys, and "View as" |
| Bull Board, Sidekiq Web, Flower | A page for each job queue: waiting, active, delayed, failed and done, with the error of each failed job | The same, found by itself inside Redis, with no package to add to the project |

### 12.1 What the app finds by itself

The engine reads the project's files on the machine of the workspace. A connection that it finds shows as a button. Nothing is typed. How each line is read, with every kind that is found, is in 12.12.

**Postgres, in this order:**

1. **The `.env*` files of the workspace.** The keys `DATABASE_URL`, `POSTGRES_URL`, `POSTGRES_PRISMA_URL`, `POSTGRES_URL_NON_POOLING`, `DIRECT_URL`, `SUPABASE_DB_URL`, any key whose value starts with `postgres://` or `postgresql://`, and the standard set `PGHOST`, `PGPORT`, `PGUSER`, `PGPASSWORD`, `PGDATABASE`. `${OTHER_KEY}` inside a value is expanded, the same way as dotenv.
2. **`compose.yaml` or `docker-compose.yml`.** A service with a `postgres` image (or `postgis`, `pgvector`, `timescale`), its `POSTGRES_USER`, `POSTGRES_PASSWORD` and `POSTGRES_DB`, and its port. A local Supabase (`supabase/config.toml`) is found the same way.
3. **The ORM config,** to know which key the app really uses: `env("…")` in `schema.prisma`, the credentials in `drizzle.config.ts`, the URL in `knexfile`, `ormconfig` or `alembic.ini`.

When there is a pooled address and a direct one (Supabase port 6543, a Neon host with `-pooler`, `DIRECT_URL` next to `DATABASE_URL`), the browser uses the direct one, because the pooler in transaction mode breaks the schema reads.

**S3, from the same files:** `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_SESSION_TOKEN`, `AWS_REGION`, `AWS_ENDPOINT_URL_S3` or `AWS_ENDPOINT_URL` or `S3_ENDPOINT` (any S3-compatible store, 12.5), `R2_ACCOUNT_ID` with the R2 keys, and `AWS_PROFILE` (then `~/.aws/config` of the host). The bucket comes from any key that ends in `BUCKET` or `BUCKET_NAME`. With no bucket key, the engine lists the buckets. If the key cannot list them, the app asks for the name once. In `compose.yaml`: a `minio/minio` service with `MINIO_ROOT_USER`, `MINIO_ROOT_PASSWORD` and port 9000, or a `localstack/localstack` service on port 4566. A local Supabase gives its storage address in `supabase/config.toml`.

**Redis, from the same files:**

1. **The `.env*` files.** `REDIS_URL`, `REDIS_TLS_URL`, `KV_URL`, `CACHE_URL`, any key whose value starts with `redis://`, `rediss://` (with TLS) or `valkey://`, and the set `REDIS_HOST`, `REDIS_PORT`, `REDIS_PASSWORD`, `REDIS_USERNAME`, `REDIS_DB`. A broker address counts too: `CELERY_BROKER_URL`, `BULL_REDIS_URL`, `SIDEKIQ_REDIS_URL`.
2. **Upstash and Vercel KV,** which often give only an HTTP address: `UPSTASH_REDIS_REST_URL` with `UPSTASH_REDIS_REST_TOKEN`, or `KV_REST_API_URL` with `KV_REST_API_TOKEN`. When `KV_REST_API_READ_ONLY_TOKEN` is there, the browser uses it until the owner turns edits on, so read only is enforced by Upstash itself.
3. **`compose.yaml`.** A service with a `redis`, `redis/redis-stack`, `valkey/valkey`, `eqalpha/keydb` or `dragonflydb` image, its port, and the password of its `command` (`--requirepass`) or its environment.

Valkey, KeyDB, Dragonfly and Redis Stack speak the same protocol, so they open in the same browser. The engine asks the server what it is at the first connect (`HELLO`, then `INFO server`) and shows it: "Valkey 8.1", "Redis 7.4 · cluster of 3".

**Each connection gets a tag:**

| Tag | When | Color | Edits |
|---|---|---|---|
| Local | The host is `localhost`, `127.0.0.1` or a compose service | Green | On, and they wait for cmd-S |
| Remote | Any other host | Orange | Off until the owner turns them on for this connection |
| Production | The file or the key has `prod` in its name, for example `.env.production` | Red, and a red border around the whole screen | Off. Turning them on asks again each time the screen opens |

The owner can change a tag. It is kept for the project, on the host.

**Not found?** "Add a connection": paste a URL. It is kept in the Keychain of the host, not in a file.

### 12.2 The button and the screen

**The button.** In the top bar of a workspace, a database icon shows only when the engine found something, with a count if there are several. A click opens the "Data" tab of the workspace, beside the chat and the diff. The tab can pop out into its own window. The command menu has "Open database", "Open Redis" and "Open bucket". The screen has the same machine chip as the workspace.

**The sidebar.**

- At the top: the connection, with its tag, and where it came from in grey: `.env.local · DATABASE_URL`. A menu switches to another connection of the project.
- Under it: the schemas, open on `public`. Each schema has its tables (with the row count from Postgres's estimate), views, materialized views, enums, functions and sequences. A field filters by name. The system schemas (`pg_catalog`, `information_schema`) are hidden behind a toggle.
- Under the databases: each Redis, with its numbered databases that hold keys (`db0 · 48,210 keys`), and the buckets, as folders.

**A table opens in a tab, with four views.**

| View | Content |
|---|---|
| Rows | The grid: 200 rows at a time, more on scroll. The type under each column name. Click a header to sort. NULL in grey italic. JSON opens formatted. Long text opens in full on click. Times show in local time, and in UTC on hover. A foreign key cell has an arrow that opens the other row on the right. An image or a file stored in a cell shows a thumbnail (section 16.4), only for the rows on screen (owner, 22 Nov) |
| Structure | Columns (name, type, null, default, comment), primary key, foreign keys out and in, indexes, checks, triggers, RLS policies, size on disk |
| SQL | The `CREATE` statement of the table, to copy |
| Console | A SQL editor with the completion of 12.7. cmd-Return runs the statement under the cursor. Results in the same grid, with the time. An EXPLAIN button. A history for each connection |

**The filter bar** (cmd-F in the grid): rows of "column, operator, value", with =, ≠, <, >, contains, starts with, is null, is not null and in. A "SQL" switch turns the rows into a `WHERE` that can be edited by hand.

**The row panel** on the right: all the columns of the selected row as a form. Nothing more: the rows that point to it are left out (12.10).

**Counts.** The sidebar shows Postgres's estimate. "Count" on a table runs the exact count, which can be slow on a big table, so it is never automatic.

**Export.** The rows of a result, as CSV or JSON, or copied as a Markdown table.

### 12.3 Edits

- A changed cell turns yellow, a new row green, a deleted row red and struck through. cmd-Z undoes before anything is sent.
- "Review N changes" shows the exact SQL. cmd-S sends all of it in one transaction: all of it passes, or none.
- A table with no primary key is read only, because an edit cannot point at one row for sure.
- Read only is enforced by Postgres, not only by the app: the session starts with `default_transaction_read_only = on`. The console of a read-only connection cannot write either.
- Each session has a 30-second statement timeout. "Stop" sends Postgres's cancel request.

### 12.4 With the agents

- **"Send to agent".** A table's structure, or the selected rows, go into the chat as a tag, the same as the code tag of section 11.3: `users: structure` or `orders: 20 rows`. The agent receives the `CREATE` statement, or the rows as a Markdown table. A Redis key goes the same way (`session:8f2c: hash, 14 fields`), and an S3 object as its key, type, size and a signed link. For a Production connection, the button first says that the rows go to the model vendor.
- **A schema change in the diff.** When the agent's diff has a migration file, the Data tab shows "The migration of this workspace is not applied yet" next to the table it touches. Running migrations stays the project's own command.
- **A watch after a release (61.3, 15 Nov).** Idea only, not started. An agent can ask for an hourly or daily check of the database. The check is read-only, as in 15.5. It does not use this tab's write path.

### 12.5 S3, and every store that is "S3-compatible"

**What S3 is.** S3 is not a file format. It is an HTTP API from Amazon: a bucket holds objects, and each object is a key (`avatars/123.png`), its bytes, and a few headers (type, size, date, the owner's own `x-amz-meta-*` fields). The bytes can be anything. "S3-compatible" means that another company answers the same requests, signed the same way (Signature V4), so one client works with all of them and only the address and the keys change: Cloudflare R2, Backblaze B2, Wasabi, DigitalOcean Spaces, Hetzner, Tigris, Supabase Storage, Google Cloud Storage (with its HMAC keys), MinIO and LocalStack on the laptop. The core is the same everywhere: list, read, write, delete, signed links. The extras differ (versions, tags, CORS), so the browser shows an extra only when the store answers it.

**There are no folders.** A bucket is one flat list of keys, sorted by name. A "folder" is only a part of a key up to a `/`. Listing with a prefix (`avatars/`) and the delimiter `/` gives back the files at that level and the "folders" under it, so the browser can show folders that open one level at a time, as the owner guessed.

**Listing, page by page.** One request gives at most 1,000 keys, and a token for the next page. A folder opens with its first page, and the next page loads on scroll. So far it is the owner's picture. What comes on top of it:

| Thing | Why it matters | What the browser does |
|---|---|---|
| Sort | S3 gives keys in name order only. It cannot sort by size or date | A sort by size or date sorts the loaded pages, and says so: "Sorted 3,000 of more". "Load all" lists the whole folder first, up to 100,000 keys |
| Size of a folder | S3 does not know it. It is the sum of every key under the prefix, at every level | "Get info" on a folder lists everything under it, with a running count and a Stop button. Never automatic |
| Search | S3 searches only by the start of a key | Typing `avatars/12` is a prefix and is fast. A search inside names lists the keys and says how many it read. It stops after 100,000 |
| An empty folder | It exists only as an empty object whose key ends in `/` (the AWS console's "Create folder" makes one) | Shown as a folder. "New folder" makes the same empty object |
| Rename and move | S3 has no rename | A copy, then a delete. A folder is moved key by key, with a progress bar |
| Delete a folder | Every key under the prefix, 1,000 keys per request | The count first ("Delete 12,408 files under `tmp/`?"), then a progress bar. On Production, the owner types the folder name |
| Read a file | An object can be gigabytes | The viewer of section 16 asks only for the first megabytes (a range read). Images, video, PDF, Office files, text and JSON open in place |
| Type of a file | A file uploaded with no type comes back as `application/octet-stream`, so a browser downloads it instead of showing it | The header panel shows the type in orange when it does not match the extension. An upload sets the type from the extension |
| Links | A private object needs a signed link | "Copy link": signed, 1 hour by default, at most 7 days. "Copy public link" when the bucket has a public address (an R2 custom domain, a public Supabase bucket) |
| Versions | A bucket with versions keeps every old copy, and a delete only adds a marker | The "Show versions" switch, as in the AWS console. "Restore this version" when edits are on |
| Archived files | Glacier and Deep Archive files cannot be read until a restore of hours | Greyed out with "Archived". "Restore" when edits are on, with the time it takes |
| Upload | One request holds at most 5 GB, and a big file over a slow link fails at 90 percent | Drag to upload. Above 64 MB, the upload goes in parts, so a failed part is sent again alone |
| Headers and tags | The owner's own fields, the cache rule, the tags | The header panel of a file, read only unless edits are on |
| CORS | The first wall of an upload from a web page: the browser refuses it | A read-only "Bucket" panel shows the CORS rules, the region, versions on or off, and public or not, when the store answers |

**What changes from one store to another,** kept in the engine, never asked of the owner:

- The address: R2 `https://<account>.r2.cloudflarestorage.com` with the region `auto`, Supabase `https://<project>.supabase.co/storage/v1/s3`, Google `https://storage.googleapis.com`.
- The form of the address: MinIO, LocalStack and Supabase need the bucket in the path (`host/bucket/key`), not in the host name.
- Checksums: since January 2025 the AWS libraries add a checksum to every upload, and some compatible stores refuse it. The engine sends a checksum only when the store needs one.

**Actions.** Download (to the laptop, through the engine), "Copy link", "Copy key", and, when edits are on, upload, new folder, rename, Delete. Delete on Production asks for the name of the object.

**From a row to a file.** A text cell whose value is a key of the bucket (`avatars/123.png`) or a link to it shows a small preview, only for the rows on screen, and a click opens the object. This is the link between the database and the storage that no tool of the table above has.

### 12.6 Redis

**How Redis differs.** Redis has no tables and no folders. It is one big list of keys per numbered database (`db0` to `db15`; a cluster has only `db0`). Each key has a type (string, hash, list, set, sorted set, stream, JSON, and others) and can have a lifetime. Most apps use it as a cache, for sessions, for rate limits, and for job queues.

**Listing: no pages, a walk.** Redis cannot list "the keys under `user:`". It can only walk all the keys, a batch at a time, with a cursor (`SCAN`), and keep the ones that match a pattern (`user:*`). So:

- Nothing is read when a Redis opens (owner, 22 Nov): the screen offers a pattern field (`*` by default) and a Run button, and the walk starts only on Run. Upstash bills each command, and a walk of a big Redis is thousands of them.
- On Run, the browser walks 1,000 keys a batch and builds the tree as it goes: keys split on `:` into folders, as RedisInsight does (the split character can be changed per connection). A line says how far it is: "Read 40,000 of 1,204,000 keys · Read more".
- A filter is a pattern (`session:*`), and a type menu keeps one type. Even with a filter, the walk reads every key, so a filter on a big Redis says how far it is too.
- The walk can give the same key twice, and keys can expire while it runs. The tree merges duplicates and greys out a key that is gone when it opens.
- `KEYS *` is never sent: it stops a big Redis for every other client until it ends.

**A row.** The key, a colored badge of its type, its lifetime as a countdown ("expires in 4 min", or none), and its size in memory. The size costs one request per key, so it is asked only for the rows on screen, in one batch.

**A key opens with the view of its type.** Big keys open page by page, never in full.

| Type | View | Read with |
|---|---|---|
| String | Text, JSON formatted, a number, or hex for bytes. "View as" decodes MessagePack, gzip, Brotli, PHP and Java serialized, Python pickle. An image in a string opens in the viewer of section 16 | `GET`, or `GETRANGE` for the first 1 MB |
| Hash | A grid of field and value, with a filter on the field | `HSCAN`, 200 at a time |
| List | A grid of position and value, from the start or the end | `LRANGE`, 200 at a time |
| Set | One column of members | `SSCAN`, 200 at a time |
| Sorted set | Member and score, sorted by score, either way | `ZRANGE … WITHSCORES`, 200 at a time |
| Stream | The newest entries first, each with its time and its fields. Its consumer groups, with how many entries each one has not confirmed | `XREVRANGE`, `XINFO GROUPS` |
| JSON (RedisJSON) | A tree that folds and opens | `JSON.GET` |
| Any other type | Its name, and "Open in console" | |

**Edits,** with the same tags as 12.1: set a value, add or remove a field, an item or a member, rename a key, change or remove its lifetime, delete a key. "Delete all matching" first walks and shows the count ("Delete 3,112 keys matching `cache:*`?"), then deletes in batches with `UNLINK`, so Redis does not stop. Emptying a whole database asks for its name, and is refused on Production.

**Read only, enforced by the engine.** Redis has no read-only session like Postgres. The engine asks the server for the flags of each command (`COMMAND INFO`) and refuses every command marked "write" on a read-only connection, the console too. Scripts that could write (`EVAL`, `FCALL`) are refused there; their read-only forms (`EVAL_RO`, `FCALL_RO`) pass. A Redis user made read-only by the owner (an ACL user) is used when the `.env` gives one.

**The console.** One line, like `redis-cli`, with completion and the help of each command taken from the server itself (`COMMAND DOCS`), so it matches its version and its modules. Answers show as a tree. A history per connection. `FLUSHALL`, `FLUSHDB`, `KEYS`, `DEBUG`, `SHUTDOWN` and `CONFIG SET` ask first, and are refused on Production.

**The server view.** The version, the memory used against its limit and what Redis drops when full, the keys of each database and how many have a lifetime, the cache hit rate, the clients connected, and the slow log. "Find big keys" walks every key with its size and shows the 50 biggest and the memory of each prefix (`session:` 61 percent). On demand only, with a Stop button.

**Live.** Pub/Sub: listen to a channel or a pattern and see each message as it comes. Every command sent to the server, live (`MONITOR`), on Local only, because it slows the server a lot.

**Job queues, found by themselves.** Many projects keep their jobs in Redis. The engine finds the usual layouts:

| Library | Keys it uses |
|---|---|
| BullMQ (Node) | `bull:<queue>:meta`, with lists and sorted sets for waiting, active, delayed, failed and completed, and one hash per job |
| Sidekiq (Ruby) | The set `queues`, a list `queue:<name>` per queue, the sorted sets `schedule`, `retry` and `dead` |
| Celery (Python) | A list per queue (`celery` by default), results in `celery-task-meta-<id>` |

A queue found this way shows as a queue, not as keys: the counts by state, the jobs of each state, and for a failed job its name, its data, its error, its stack and how many tries it had. Read only: retrying or removing a job goes through the library's own code, so it stays the project's job. **"Send to agent"** on a failed job puts its error, its stack and its data into the chat, and the agent fixes the bug. This is the link between the cache and the code that no tool of the table above has.

**Upstash and Vercel KV over HTTP.** When the `.env` gives only an HTTP address and a token (12.1), the engine sends the same commands as JSON over HTTPS. Everything above works the same, except the live views (Pub/Sub, `MONITOR`), which need the Redis protocol. Upstash also gives a `rediss://` address for them.

### 12.7 Completion: the right word first, from the dialect, the schema and the owner's own habits

Asked by the owner on 15 Nov, in a chat, in the owner's words:

> for every single SQL language we should propose, we should think about it more about like, you know when you when you type keywords or you have suggestions that you can do tabs on and then you have a menu where you can go up and down. It would be nice if the suggestion could be based on the language. And then we should also load all the tables that the user have like database querying so we can propose them, we can propose the columns names [...] Because I found that like you know SQL editor generally they never propose you the right stuff. They propose like you think that you never use. We should maybe also like study like what the person use in general which values, which table, which functions so we can like recommend them more also maybe.

**The problem.** Most SQL editors offer the same long list everywhere: every keyword of the standard, every system table, every function of the server, from A to Z. The word the owner wants is eighth, under `ABORT`, `ABSOLUTE` and `pg_aggregate`, so the owner stops reading the menu and types everything by hand.

**What the best do, and what we take.**

| Tool | What it does | What we take |
|---|---|---|
| DataGrip | Knows where the cursor is: tables after `FROM`, the columns of the query's tables after `WHERE`. A `JOIN` completes with its `ON` from the foreign keys. An action on `*` expands it to the column list. An unknown name is underlined | The slots, the `JOIN` with its `ON`, the `*` expansion, the underline |
| VS Code | The menu remembers the last pick for the same letters ("recently used by prefix") and puts it first. A side panel shows the details of the selected row | The memory by prefix, the side panel |
| BigQuery console | Completes `project.dataset.table`, and says before a run how many bytes the query will read | The cost line, for warehouses |
| Supabase SQL editor | A sentence in words becomes SQL on the real schema | "Ask in words", by the agent of the workspace |
| CodeMirror `lang-sql`, `sqlparser-rs` | One definition per dialect: keywords, types, quoting, functions | One word list per dialect, never one list for all |

**1. Only what fits where the cursor is.** The engine reads the statement around the cursor, half typed as it is, and knows the slot:

| Slot | What the menu offers |
|---|---|
| After `FROM`, `UPDATE`, `INSERT INTO`, `DELETE FROM` | Tables and views, the ones the project uses first (point 4) |
| After `JOIN` | First the tables with a foreign key to a table already in the query, with the whole condition: `fight_members fm ON fm.fight_id = f.id` |
| After `f.` (an alias or a table name) | The columns of that table, and nothing else |
| After `SELECT`, `WHERE`, `GROUP BY`, `ORDER BY` | The columns of the tables in the query, then the functions. In `WHERE`, an indexed column has a small mark, because a filter on it is fast |
| After `status =`, `IN (`, `LIKE` | Values: the labels of an enum, or the common values of that column (point 3) |
| Inside the parentheses of a function | Its signature, with the argument under the cursor in bold |
| At the start of a statement | The few starts the owner uses (`SELECT`, `UPDATE`, `WITH`…), not 200 keywords |

Never offered unless typed on purpose: the system schemas (`pg_catalog`, `information_schema`, `mysql`, `sys`), the tables of tools (`_prisma_migrations`, `schema_migrations`, `supabase_migrations.*`, `__drizzle_migrations`), and a keyword that cannot come next.

**2. One dialect at a time.** The connection knows its dialect and the version of its server (read at connect). Each dialect has its own keywords, types, quoting, functions and habits:

| Dialect | What it adds |
|---|---|
| PostgreSQL, and Supabase, Neon, Timescale | `::` casts, `ILIKE`, `RETURNING`, the JSON operators `->` and `->>`. The functions of installed extensions only: PostGIS appears after `CREATE EXTENSION postgis` |
| MySQL, MariaDB | Backticks, `LIMIT offset, count`, `ON DUPLICATE KEY UPDATE` |
| SQLite, libSQL (Turso), Cloudflare D1 | `PRAGMA`, the few types SQLite knows, no schemas |
| SQL Server | Brackets, `TOP`, `OUTPUT` |
| BigQuery | `` `project.dataset.table` ``, `STRUCT`, `ARRAY`, `UNNEST`, `SAFE_CAST`, `QUALIFY`. Under the editor: "This query reads 4.2 GB", from a dry run, which is free |
| Snowflake | `QUALIFY`, `FLATTEN`, paths with `:` inside a `VARIANT` column |
| ClickHouse | `FINAL`, `PREWHERE`, the array functions |
| DuckDB | `FROM` first, `SELECT * EXCLUDE (…)`, a file as a table (`'exports/*.parquet'`) |

The functions come from the server itself when it can list them (`pg_proc` in Postgres), so a function shows only when this server has it, with its real arguments.

**3. Names and values from the database.** The names come from the schema the engine already reads (12.9): tables, columns with type, null, default and comment, keys, indexes. The values come without a scan of the table: Postgres keeps the most common values of each column and how often each one comes (`pg_stats`), so `status =` offers `'active'`, `'finished'` and `'cancelled'` at no cost. An enum offers its labels. In the other dialects, a column with few distinct values is read once, with a limit, on Local and Remote only.

**4. What the owner really uses comes first.** After the slot keeps only what fits, the order is:

1. What the owner picked before for the same letters.
2. How often and how lately each table, column, function and value came in the owner's queries on this project: the console history, the saved queries, and the read-only queries of the agents (question 4 of 12.11). The weight of a use halves every 14 days, so last week counts more than last spring.
3. What the project's code touches: the tables and columns named in the repository (`supabase.from("fights")`, the ORM schema, the `.sql` files, the migrations). A table that no code names goes down.
4. What the app itself uses: Postgres counts the reads of each table (`pg_stat_user_tables`), and, when `pg_stat_statements` is on, the app's frequent queries. Busy tables come before forgotten ones.
5. The schema: a foreign key to a table in the query, a primary key, an index.
6. Then A to Z.

What is learned stays on the host, for each project and connection. "Forget what was learned" is in the settings of the connection. On Production, only names are learned, never values.

**5. The menu.**

- It opens by itself after a letter or a `.`, and ctrl-Space opens it anywhere.
- Up and down move. Tab or Return takes the row. Escape closes. Taking a `JOIN` row writes the whole `ON`.
- About 8 rows show, more on scroll. The letters match loosely (`fgt` finds `fights`), but a name that starts with the typed letters comes first.
- Each row: an icon of its kind (table, view, column, function, keyword, value, snippet), the name with the typed letters in bold, and at the right one quiet fact: the type of a column, the row estimate of a table, the arguments of a function.
- A side panel for the selected row. A column: type, null, default, comment, the table its foreign key points to, its 3 most common values. A table: its columns, size and row estimate. A function: its arguments, what it returns, one line of its documentation.

**6. More than the menu.**

- An unknown name is underlined while typing, with "Did you mean `fight_members`?".
- An action on `SELECT *` writes the column list.
- "Ask in words" (cmd-K in the console): a sentence becomes SQL on the real schema, written by the agent of the workspace. It lands in the editor and never runs by itself.
- Format the statement with a shortcut.

**7. The same menu in every console.** Redis: the commands with their help from the server (12.6), then key names from the walk (`session:` offers the prefixes seen). Documents (12.8): field names from a sample of documents. One menu, one look, one way to rank.

**How it would be built.** The engine finds the slot and ranks, in Rust. `sqlparser-rs` knows every dialect above, but stops at the first error, so a small reader of the tokens around the cursor finds the slot, and the full parse runs only for the underline. The app keeps the schema of the connection, so the columns after `f.` show with no round trip. The counts of use are rows in the engine database on the host.

**First test, before any code.** The design pass shows the menu in each slot with FitFight's tables. The owner types five real FitFight queries and says, for each, whether the first row was the right one.

### 12.8 Every other kind of store: warehouses, documents, search, vectors, queues

The owner asked on 15 Nov for "all database types", and then, in a chat, in the owner's words:

> Yeah, actually I think it's very a very nice to have also the warehouse documents search vector in Qdrant. If we can visualize them to that would be great.

Beyond SQL, Redis and S3, projects use five more kinds of store. Each one opens in the same Data tab, with the same tags (12.1), the same edit rules, "Send to agent" (12.4) and the completion menu (12.7). Each one also gets the picture that makes it understandable at a glance, because a list of rows does not show what a warehouse costs, why a search ranks a hit first, or what a million vectors look like.

| Kind | Examples | The main view | The picture |
|---|---|---|---|
| Warehouse (12.8.1) | BigQuery, Snowflake, ClickHouse, Redshift, Databricks, DuckDB | The SQL browser, with the cost before each run | A chart from any result, a profile of each column, the plan as stages, the partitions a query reads |
| Documents (12.8.2) | MongoDB, Firestore, DynamoDB | Documents as folding JSON, as a grid, or as raw JSON | The shape of a collection: each field, its types and its values |
| Search (12.8.3) | Elasticsearch, OpenSearch, Meilisearch, Typesense, Algolia | A search box that answers like the app's own search | Why each hit ranks where it does, and what moves when a setting changes |
| Vectors (12.8.4) | Qdrant, pgvector, Pinecone, Weaviate, Chroma | The points with their payload, and "Find similar" | A map of the whole collection, with its groups named |
| Queues and streams (12.8.5) | Kafka, Redpanda, RabbitMQ, SQS, NATS, and the job queues of 12.6 | Topics or queues with their messages | The depth and the lag of each consumer over time |

#### 12.8.1 Warehouses: BigQuery, Snowflake, ClickHouse

**What is different.** A warehouse holds billions of rows, and each query costs money or time by the bytes it reads. A careless `SELECT *` on a BigQuery table can cost dollars. So the browser shows the cost before the run, caps it, and makes results easy to read as pictures.

**What the best do, and what we take.**

| Tool | What it does | What we take |
|---|---|---|
| BigQuery Studio | A tree of project, dataset and table. Preview shows rows for free, with no query. Before a run: "This query will process 4.2 GB". After: the bytes billed, the slot time, and the execution graph of its stages | The tree, the free preview, the cost line, the stages |
| Snowflake Snowsight | The query profile: a tree of operators, each with its share of the time. Above the results, a small chart of the values of each column | The profile, and a profile of each result column |
| DuckDB UI | A column explorer: for each column, a histogram, the share of NULLs, the distinct count, min and max | The same, on any result |
| ClickHouse Cloud console | After each query: the rows and bytes read, and the time | The same line under every result |
| Hex, Mode | A result becomes a chart in one click | One click, the chart type chosen from the columns |

**The tree.** Project, dataset, table for BigQuery; database, schema, table for Snowflake and ClickHouse. A table shows its size, its row count, its last change, and a badge when it is partitioned or clustered. A nested column (`STRUCT`, `RECORD`, `ARRAY`) opens as a tree in the structure view.

**Opening a table never costs money.** BigQuery's preview is free and is the default. Snowflake and ClickHouse run a `LIMIT 200` on the smallest warehouse or with a limit on the bytes read, and say so.

**Before each run.** Under the editor, as the owner types: "This query reads 4.2 GB, about 3 cents", from a free dry run in BigQuery, `EXPLAIN ESTIMATE` in ClickHouse, the warehouse size in Snowflake. A cap per query, 10 GB by default: above it, the run asks first. The cap is sent with the query (`maximumBytesBilled` in BigQuery, `max_bytes_to_read` in ClickHouse), so the store itself refuses, not only the app.

**Read only, enforced by the store where it can.** BigQuery's dry run says the kind of each statement, and the engine refuses anything but a read on a read-only connection. ClickHouse runs every read-only query with `readonly = 1`. Snowflake uses a read-only role when the `.env` gives one.

**The pictures.**

- **The partition strip.** A partitioned table shows one bar per day, its height the bytes of that day. When the `WHERE` filters on the partition column, the days the query keeps light up, and the cost line follows as the owner edits the dates.
- **Column profiles.** Above each result column, a small histogram, or the top values for text, with the share of NULLs and the distinct count. A hover gives min, max and the exact counts.
- **Chart.** "Chart" turns a result into a chart. A time and a number give a line, a category and a number give bars, two numbers give a scatter. The owner can change the type, the axes and the grouping. "Send to agent" sends the query and the chart's data.
- **The plan.** After a run, its stages as a graph, left to right: each stage with its time, the rows in and out, and the bytes. The slowest stage is marked, and a stage that spilled to disk says so.
- **Jobs.** Every run of the owner and of the agents on this connection: its status, time, bytes billed, cost, and "from cache, free". A bar chart of the cost per day sits at the top, the same numbers as the usage charts of section 36.

**Found from.** `GOOGLE_APPLICATION_CREDENTIALS` (a service account file) or the host's `gcloud` login, with `GOOGLE_CLOUD_PROJECT` or a key that starts with `BIGQUERY_`. `SNOWFLAKE_ACCOUNT`, `SNOWFLAKE_USER`, `SNOWFLAKE_WAREHOUSE`, `SNOWFLAKE_DATABASE`, with a password or a key file. `CLICKHOUSE_URL` or `CLICKHOUSE_HOST`, or a `clickhouse/clickhouse-server` service in compose. `DATABRICKS_HOST` with `DATABRICKS_TOKEN`. A Postgres address on `redshift.amazonaws.com` is Redshift. A `.duckdb` file in the repository, or `MOTHERDUCK_TOKEN`.

#### 12.8.2 Documents: MongoDB, Firestore, DynamoDB

**What is different.** There is no fixed table. Each document is a JSON tree, and two documents of one collection can have different fields. The common bug is a field whose type drifts: `amount` is a number in most documents and a string in a few. So the main picture is the shape of the collection.

**What the best do, and what we take.**

| Tool | What it does | What we take |
|---|---|---|
| MongoDB Compass | Documents as a list, a table or JSON. A Schema tab samples the collection and shows each field with its types in percent and a chart of its values, dates on a timeline, coordinates on a map. An aggregation builder shows the output of each stage under it. Index usage counts | The three views, the Schema picture, the stage previews, the unused indexes |
| Firestore console | Columns side by side: collection, document, its fields and sub-collections, like the column view of Finder | The columns for Firestore's nesting |
| DynamoDB console, NoSQL Workbench | Items read by partition key and sort key, or by an index. A scan reads the whole table and costs read units. The Workbench groups items by partition key | The read by key, the warning before a scan, the grouping |
| Studio 3T | A visual query builder next to the JSON query | The query bar, with completion instead of a builder |

**The tree.** Database and collections with their document count and size for MongoDB. Collections, documents and sub-collections in columns for Firestore. Tables with their keys and indexes for DynamoDB.

**Documents, three views.** A list, where each document is a card with its top fields and the rest folded. A grid, where the columns are the fields most documents share, and a nested value shows `{…}` that opens. Raw JSON. The same 200 at a time, more on scroll.

**The query bar.** MongoDB: a filter in JSON (`{ "status": "failed", "attempts": { "$gte": 3 } }`), with sort, fields and limit. The completion menu of 12.7 offers the field names, as dotted paths, from the sample of the Schema view, then the operators. Firestore: `where`, `orderBy` and `limit` rows. DynamoDB: the partition key value, a condition on the sort key, and the index to use. A scan says first what it reads: "Scan reads all 1.2 M items, about 150,000 read units".

**The Schema picture.** A sample of 1,000 documents, or all of them when there are fewer. Each field, nested ones as dotted paths, shows:

- its types, as a bar split by type: number 97 percent, string 3 percent. A field with mixed types is orange, the drift bug above.
- how often it is there: "missing in 12 percent".
- its values: a histogram for numbers, the top values for text, a timeline for dates, a small map for coordinates.

A click on a part of a bar filters the documents to that part: the 3 percent where `amount` is a string. "Send to agent" sends the shape and those documents, and the agent finds the code that wrote them.

**Also.** MongoDB's aggregation pipeline, one stage after the other, each with a preview of its output. The indexes with how often each one was used since the server started, the unused ones in orange. The plan of a query, with a full collection scan in orange. Edits wait for cmd-S, as in 12.3.

**Read only.** A read-only user when the `.env` gives one. Otherwise the engine sends only reads: `find`, `aggregate` without `$out` or `$merge`, `count` for MongoDB; get, query and scan for DynamoDB; reads for Firestore. The Firestore admin key skips the project's security rules, and the screen says so.

**Found from.** `MONGODB_URI`, `MONGO_URL`, or any value that starts with `mongodb://` or `mongodb+srv://`, and the `mongo` image in compose. `firebase.json`, `FIREBASE_` keys, a service account file, and `FIRESTORE_EMULATOR_HOST`. AWS keys with `DYNAMODB_ENDPOINT` or a key that ends in `_TABLE`, the tables in `serverless.yml` or the SST and CDK files, and the `amazon/dynamodb-local` image.

#### 12.8.3 Search: Elasticsearch, OpenSearch, Meilisearch, Typesense, Algolia

**What is different.** The rows matter less than the order. A search engine holds documents, and the question the owner asks is "why is this hit first, and not that one?". So the main view is a search box that answers exactly like the app's own search, and the picture is the score of each hit, taken apart.

**What the best do, and what we take.**

| Tool | What it does | What we take |
|---|---|---|
| Kibana Discover | A histogram of the documents over time above the list, and a sidebar of fields where each field shows its top 5 values | The time histogram, the top values of each field |
| Kibana Search Profiler | The time of each part of a query, as bars | The time of a slow query, as bars |
| Algolia dashboard | A search preview where each hit shows its ranking criteria: typos, words, proximity, attribute, exact. Top searches and searches with no result | The criteria of each hit, the searches with no result when the store keeps them |
| Meilisearch | Each hit can carry the details of its score, rule by rule | The same, drawn as bars |
| Elasticsearch `_explain` | The score of one hit as a tree of terms and weights | A readable summary of that tree, and the tree on demand |

**The indexes.** Each one with its document count, its size, its last update, and its health for Elasticsearch and OpenSearch (green, yellow, red, with the shards that cause yellow). The documents of an index open in the documents view of 12.8.2, with Kibana's sidebar of fields and their top values.

**The search page.** A box that searches as the owner types, with the index's own settings and the key the app uses. The hits show their highlights. Facets on the side, each value with its count as a bar. Filters, sort, and the number of hits and the time.

**Why this hit.** Each hit has a score bar split into its parts: for Meilisearch and Algolia the rules (words, typos, proximity, attribute, exactness); for Elasticsearch the fields and terms that matched, and how much each one weighs. A click opens the whole explanation. Two hits can be compared: "B is below A because its match is in `description`, which ranks after `title`".

**Compare.** Two searches side by side: the same words with another setting, or two phrasings. Arrows show how each hit moved, and the hits that appear or disappear are marked. This is how relevance gets tuned: change the order of the searchable fields, see what moves, then ask the agent to make the change in the code that sets up the index.

**Also.** A time histogram when the index has a date field. The settings of the index (mapping, searchable fields, ranking rules, synonyms, stop words, typo tolerance), read only unless edits are on. A console for the store's own query language (Elasticsearch's query JSON, Meilisearch's search JSON), with completion from the mapping. The searches with no result, for stores that keep them (Algolia).

**Read only.** The search-only key when the `.env` has one (Meilisearch's search key, `ALGOLIA_SEARCH_KEY`, Typesense's search key), so the store itself refuses writes. For Elasticsearch, a read-only API key when given, and otherwise only the read and search requests.

**Found from.** `ELASTICSEARCH_URL`, `ELASTIC_CLOUD_ID` with `ELASTIC_API_KEY`, `OPENSEARCH_URL`, `MEILI_HOST` or `MEILISEARCH_HOST` with `MEILI_MASTER_KEY`, `TYPESENSE_HOST` with `TYPESENSE_API_KEY`, `ALGOLIA_APP_ID` with its keys. In compose: the `elasticsearch`, `opensearchproject/opensearch`, `getmeili/meilisearch` and `typesense/typesense` images.

#### 12.8.4 Vectors: Qdrant first, then pgvector, Pinecone, Weaviate, Chroma

**What is different.** A vector store holds points: a list of 768 or 1,536 numbers made by an embedding model from a text or an image, with a payload (the text, its source, its date). Nobody can read the numbers. What the owner wants to see is what is in the collection, what is close to what, and why a search for "knee pain after long runs" returned these five chunks. So the main picture is a map.

**What the best do, and what we take.**

| Tool | What it does | What we take |
|---|---|---|
| Qdrant's own dashboard | The collections and their points. "Visualize" draws a sample of points in 2D, colored by a payload field. "Graph" starts from a point and opens its nearest neighbors, one hop at a time. A search quality check compares the fast search with an exact one | All three |
| Nomic Atlas, Apple's Embedding Atlas | Maps of millions of points that pan and zoom smoothly, groups found and named by themselves, density shading, a search that lights up its hits on the map | The named groups, the density, the search on the map |
| TensorFlow Embedding Projector | PCA, t-SNE or UMAP, and the neighbors of a point highlighted | The neighbors as lines on the map |
| Arize Phoenix | The map of a RAG app's queries next to its documents, to see which questions fall where no document is | The queries of the app on the same map |

**The collection.** Its point count, its vector size and distance (cosine, dot, Euclid), its named vectors when it has several, its payload indexes, its state (Qdrant: green, yellow while it optimizes), its shards and its size. The points open in a grid: the ID, the payload fields as columns, the text in full on click.

**The map.**

- A sample of up to 20,000 points, or all of them when there are fewer, projected to 2D with UMAP on the host, and kept until the collection changes. The screen says it: "20,000 of 1.3 M points. Distances on the map are close, not exact; the scores in the lists are exact".
- Color by any payload field: a category gets one color each, a date or a number a gradient. Density shading shows where the points pile up.
- Groups are found on the map by themselves. The agent of the workspace names each one from ten of its payloads ("Long runs", "Recovery rides", "Strength sessions"). This sends payload text to the model vendor, so it is off on Production until the owner turns it on.
- Hover a point: its text, in short. Click: its payload, and lines to its 10 nearest neighbors, with their scores. "Explore from here" opens Qdrant's graph of neighbors, hop by hop.
- Select an area with a lasso: the list of its points, with "Send to agent", export, and delete when edits are on.
- Filter by payload (`sport_type = Run`, a date range): the rest of the map fades.

**Search on the map.** "Find similar" from a point or from a sentence. A sentence needs the same embedding model that made the vectors: the engine finds the model's name in the project's code (`text-embedding-3-small`, `voyage-3`, `nomic-embed-text`), checks that its size matches the collection, and uses the project's own key from the `.env`. When it cannot, only "from a point" works, and the screen says why. The top hits light up on the map with their rank, and a histogram of the scores shows whether the hits stand clear of the rest or sit in a crowd.

**What goes wrong in a RAG app, shown.**

- **Near duplicates:** pairs of points almost on top of each other, usually the same chunk stored twice. "214 near duplicates", with the list and their payloads side by side.
- **Empty and broken points:** an empty text, a vector of zeros, a payload without its source.
- **Search quality** (Qdrant): the fast search against the exact one, on 100 sample points: "the fast search finds 97 of the exact top 10". A low number points to the index settings.
- **The app's queries,** when the project logs them: drawn on the same map as the documents, so questions that land where no document is show as holes.

**pgvector.** A Postgres column of type `vector` gets a "Vectors" tab on its table, with the same map, search and checks. The structure view shows its index (HNSW or IVFFlat) and its distance.

**Read only.** Qdrant's read-only key when the `.env` has one. Otherwise only search, scroll, count and get. Pinecone, Weaviate and Chroma: reads only.

**Found from.** `QDRANT_URL` with `QDRANT_API_KEY`, `PINECONE_API_KEY` with `PINECONE_INDEX`, `WEAVIATE_URL`, `CHROMA_HOST` or a Chroma folder in the repository, a `vector` column in a Postgres of 12.1. In compose: the `qdrant/qdrant`, `pgvector/pgvector`, `semitechnologies/weaviate` and `chromadb/chroma` images.

#### 12.8.5 Queues and streams: Kafka, RabbitMQ, SQS

Topics or queues with their depth, and the lag of each consumer as a line over the last hour, so a consumer that falls behind shows before it breaks. The messages with their headers and body, decoded like a Redis value (12.6, "View as"). The dead letters, with "Send to agent" on a failed message, the same as a failed job of 12.6. Read only: reading a queue must not take messages away from the app, so the engine only peeks (Kafka from its own consumer group, RabbitMQ and SQS without removing). Found from `KAFKA_BROKERS`, `AMQP_URL` or `RABBITMQ_URL`, `SQS_QUEUE_URL`, `NATS_URL`, and the `apache/kafka`, `redpandadata/redpanda`, `rabbitmq` and `nats` images.

**The order of the build:** Postgres, then Redis and S3, then the other SQL dialects (they reuse all of 12.2, 12.3 and 12.7), then the kinds above when a project of the owner needs them. Warehouses come first among them, since they reuse the most.

### 12.9 How the engine does it

- **The engine connects, not the app.** A dev database often listens only on `localhost` of the host, or in its Docker network, and the `.env` files are on the host. The connection opens on the machine of the workspace, the same rule as search (section 11.1). A workspace taken offline uses the laptop's engine.
- **Libraries:** `tokio-postgres` with `rustls` for Postgres (rows come as a stream, cancel works, TLS follows the `sslmode` of the URL). `aws-sdk-s3` for S3 and every compatible store (custom endpoints, bucket in the path, checksums only when required, signed links, uploads in parts). The `redis` crate with `tokio` and `rustls` for Redis (a cluster walks each of its primaries), and the engine's HTTP client for Upstash's HTTP address.
- **Commands:** `data.detect`, `data.schema`, `data.rows`, `data.query`, `data.apply`, `data.cancel`, `data.objects`, `data.object`, `data.keys` (the walk), `data.key` (one key, page by page), `data.command` (the console, checked against the flags of each command), `data.server`, `data.subscribe`. Rows, objects and keys come in batches, like the search results. A walk or a listing stops when the screen closes.
- **The schema** is read from `pg_catalog` in one round trip, and kept until "Refresh" or until a migration of the workspace runs.
- **Secrets.** The engine reads the password from the `.env` file at each connect and gives it only to the driver. It is not kept in the engine database, not sent to the app and not written to a log. The app shows `postgres://app:••••@db.example.com:5432/app`. For S3 it shows the last four characters of the key ID. For Redis, `rediss://default:••••@…upstash.io:6379`. This is the rule of section 1: names and addresses only.
- **History.** The console history stays on the host. The results are never logged.

### 12.10 Left out, and why

- **Memcached, time series and graph stores** (InfluxDB, Neo4j). No project of the owner uses them. TimescaleDB is Postgres, so it is already in.
- **Grey text after the cursor**, as Copilot does. The menu already puts the right word first, and two ways to take a word, Tab for the grey text and Tab for the menu, fight each other. Ask again if the menu is not enough.
- **Redis Sentinel, and ElastiCache inside a private network.** Sentinel only says which server is the primary; add it when a project uses it. ElastiCache answers only inside its own AWS network, so it works only when the host is in it.
- **Retry or remove a job of a queue.** Each library moves jobs with its own scripts, and doing it by hand can lose a job. Read only, and "Send to agent".
- **Change the settings of a bucket** (CORS, lifecycle, access rules). Read only in the "Bucket" panel. The project's own infrastructure code or the store's console changes them.
- **Sync a folder with a bucket.** `aws s3 sync` and `rclone` already do it, in a terminal of the workspace.
- **The rows that point to a row** ("12 orders" in the row panel). Owner, 22 Nov: not needed now. Each needs a query per linked table on each click, and Postgres does not index a foreign key column by itself, so one can read a whole table. Ask again later.
- **ER diagram.** Nice to look at, rarely used. The structure view and the foreign key links cover the need.
- **Design a table with a form.** The agent writes the migration, and the migration stays in git.
- **CSV import.** Export only.
- **Compare two databases** (dev against production). Later, if asked.
- **SSH tunnels to a bastion.** The engine already runs on the host, which usually reaches the database. Add if a project needs one.

### 12.11 Open questions

1. Where does it open: a "Data" tab of the workspace, a peek over the chat like the code view, or its own window? Proposed: a tab, with a pop-out to its own window.
2. Edits: local on, remote off, production off and asked again each time? Proposed: yes, as in the table of 12.1.
3. A project has several `.env` files. Which one opens first? Proposed: the one the dev command loads, so `.env.local`, then `.env.development`, then `.env`. Production files are listed but never opened by themselves.
4. Should the agents get a database tool, read-only SQL through the tool hub (part 4)? Proposed: yes, read only, on Local and Remote, never on Production unless the owner turns it on. It reuses the detection and the read-only session of this section. The same tool reads Redis keys (read commands only, 12.6) and lists and reads S3 objects.
5. A compose Postgres that is not running: show "Not running" only, or a "Start" button that runs `docker compose up -d <service>` in a terminal of the workspace? Proposed: the button.
6. Postgres, Redis and S3 in the same build, or one after the other? Proposed: Postgres first, then Redis and S3 together, in the same screen. Redis and S3 share the walk in batches, the tree, and the viewer of section 16. Then the other SQL dialects, then the kinds of 12.8 when a project needs them.
7. Which part of PLAN.md? Proposed: a step after part 6. It needs the ports of part 2 and the grid and peek of part 6.
8. A connection added by hand: Keychain of the host, or a line written into the project's `.env.local`? Proposed: the Keychain, because the app never writes into `.env` files.
9. Redis keys split on `:` by default, changeable per connection? Proposed: yes. Some projects use `/` or `.`; the engine can guess from the first 1,000 keys and say what it chose.
10. The job queues of 12.6 in the first Redis build, or later? Proposed: in the first build, BullMQ first (the usual queue of Node projects), because "Send to agent" on a failed job is the reason to open Redis in this app and not in RedisInsight.
11. `MONITOR` on Local only? Proposed: yes. On Remote it asks first and stops by itself after 60 seconds. Never on Production.
12. Completion learns values (the `'finished'` of `status = 'finished'`) from the owner's queries on Local and Remote? Proposed: yes, names and values, on the host only, never on Production, with "Forget what was learned".
13. Should the agents' queries count in what the owner uses (12.7, point 4)? Proposed: yes, at half the weight of the owner's own, since the agent works on the same project.
14. The cost cap of a warehouse query (12.8.1): 10 GB by default, changeable per connection? Proposed: yes, and the run above the cap asks once, with the cost in money.
15. Naming the groups of the vector map (12.8.4) sends payload text to the model vendor. On by default for Local and Remote, off for Production? Proposed: yes.
16. Which of the kinds of 12.8 first, after the SQL dialects? Proposed: warehouses (they reuse the SQL browser), then vectors (Qdrant), then documents, search, and queues, each when a project of the owner needs it.
17. The rules of the finder (12.12): compiled into the engine, or a data file that ships with the app and can change without a new build? Proposed: a data file in the repository, compiled once at start, with the two tests of the prototype run by the gate.
18. Should the owner see how a connection was found? Proposed: yes, in grey under the connection, after the source of 12.2: `.env.local · DATABASE_URL · URL scheme`. The playground of 12.12 stays a tool of this repository.
19. Kinds that the finder knows but that have no browser yet (queues, cloud accounts, many kinds of 12.8): show them, or hide them? Proposed: show them under "Found, no browser yet", so the owner sees what the project uses.
20. A line that no branch catches, but whose key has a data word (`DB`, `REDIS`, `BUCKET`): show it as "maybe"? Proposed: no, not in the app. The prototype's `scan.js --misses` lists such lines, to grow the rules.
21. Can the owner add a branch for one project, for example a company's own database host? Proposed: yes, later, in the same data file as question 17, kept for the project on the host.

### 12.12 The finder: one big regex, tested on the owner's own files

Asked by the owner on 16 Nov, notes 80 to 82 in `notes/2026-11-16-owner-notes-berlin.md`, in the owner's words. The three messages went to a FitFight chat by mistake:

> Hey, do we have a parser for the so you know how we should think about how do we build? You know when you add two from the environment to fill the database and automatically connect. What should we parse? I think we should parse like, like I things like classic variable names but also like a little bit more. I don't know if you should do some regex and then just try to find the ones that match and then How long it would take? Maybe a visualizer, maybe a editor that we can play with to see all the regex. I don't know, I don't know, dude. I don't know fucking know. But you know in the app, as you can see in the testing UI, when you load the project and the environment also. What I did take switch database. You have in the environment. And so you can connect to it. And then view them You know, Which is  sick thing to to have The how do we do it?

Then, after an answer that proposed to read the value first and to keep the key names for the rest:

> we should make a catch all reggex no?  all possible cases i want huge regex

Then:

> Hey, sorry, I I messed up. Can you just add all the things that we talked about inside the to-do.md please? Everything

> of IDE

> not fitfight sorry

A prototype exists. It was built on 16 Nov in that chat and is now in `research/connection-finder/` (background, not a card). The engine does not use it yet.

**What it is.** One regex reads one line of a config file and says what the line points to: a kind (`postgres`, `redis`, `s3`, 85 kinds in all) and the step that knew it. The regex is one alternation of 345 named groups, about 75,400 characters, not case sensitive. The first branch that matches wins, so the order of the steps is the priority:

| Step | Branches | What it reads | Examples |
|---|---|---|---|
| 1. Config lines | 47 | A compose image (its last path segment), or the name of an engine | `image: pgvector/pgvector:pg16`, `provider = "postgresql"`, `dialect: "sqlite"`, `DB_CONNECTION=pgsql` |
| 2. Ignored | 2 | Lines that look like a data store but are not | `QSTASH_URL=https://qstash.upstash.io`, `SENTRY_DSN`, `ELASTIC_APM_*` |
| 3. URL schemes | 56 | The scheme of the value, whatever the key is | `postgres://`, `postgresql+asyncpg://`, `jdbc:postgresql:`, `r2dbc:pool:mysql://`, `mongodb+srv://`, `rediss://`, `s3://`, `gs://`, `amqps://`, `libsql://` |
| 4. Connection strings | 23 | Values with no scheme | libpq `host=… dbname=…`, .NET `Host=…;Database=…` and `Server=tcp:…`, ODBC `Driver={…}`, PHP `mysql:host=…`, Go `user:pass@tcp(…)`, Azure `DefaultEndpointsProtocol=…`, Cosmos `AccountEndpoint=…` |
| 5. Host names | 78 | The provider's domain | `*.neon.tech`, `db.*.supabase.co`, `*.pooler.supabase.com`, `*.upstash.io`, `*.mongodb.net`, `*.r2.cloudflarestorage.com`, `*.psdb.cloud`, DigitalOcean `db-postgresql-…`, Aiven `pg-…` |
| 6. Default ports | 29 | A `host:port` that nothing else named | `localhost:5432`, `:6379`, `:27017`, `:9200`, `:54321` (local Supabase) |
| 7. Key prefixes | 8 | The format of a provider's key | `sb_secret_`, `AKIA…`, `vercel_blob_rw_`, `pscale_pw_`, `pcsk_`, a Google service account in JSON or base64 |
| 8. Database files | 2 | A file path | `file:./dev.db`, `sqlite:///optuna.db`, `analytics.duckdb` |
| 9. Key names | 102 | The key, when the value says nothing | `PGHOST`, `CLOUD_REDIS_PASSWORD`, `CHROMA_TENANT`, `FAKEDB_USER`, `MINIO_ROOT_USER`, `ConnectionStrings__Default` |

The value comes before the key on purpose. In the owner's files, `beta2_URL`, `authdrizzle_URL`, `OLD_POSTGRES_URL` and `MYPLAYGROUND_POSTGRES_URL` hold Postgres addresses under names that no list of keys has. Their `postgres://` catches them. The key names are the last step, for a password, a bare host or a `${OTHER_KEY}`. Steps 3 to 8 share the start of the line (the key and the `=`), so the regex reads the key once for all of them.

**The 85 kinds, by group.** The finder knows more kinds than the browser opens (12.8, 12.10). A kind with no browser still tells the owner what the project uses.

| Group | Kinds |
|---|---|
| Databases | Postgres (and CockroachDB, Timescale, Yugabyte, Neon, Xata, Prisma Postgres), MySQL (and MariaDB, PlanetScale, TiDB, SingleStore), SQL Server, Oracle, SQLite (and libSQL, Turso, D1), DuckDB (and MotherDuck), H2, Db2, SAP HANA, Teradata, Vertica, Firebird, and "database, engine unknown" |
| Backends | Supabase, Convex, Hasura, Appwrite, PocketBase, Nhost, InstantDB, Prisma Accelerate |
| Caches | Redis (and Valkey, KeyDB, Dragonfly, Garnet, Upstash, Vercel KV), Memcached |
| Documents and graphs | MongoDB (and DocumentDB, FerretDB), Cosmos DB, Couchbase, CouchDB, ArangoDB, RethinkDB, DynamoDB, Firebase, Cassandra (and Scylla, Astra, Keyspaces), Neo4j (and Memgraph), SurrealDB, EdgeDB, Fauna, etcd, Consul, Cloudflare KV |
| Search | Elasticsearch, OpenSearch, Meilisearch, Typesense, Algolia, Upstash Search, Vespa |
| Vectors | Qdrant, Pinecone, Weaviate, Chroma, Milvus (and Zilliz), LanceDB, turbopuffer, Upstash Vector |
| Analytics | ClickHouse (and Tinybird), Snowflake, BigQuery, Databricks, Redshift, Athena, Trino, Druid, Hive, InfluxDB, QuestDB |
| Files | S3 and every compatible store (R2, MinIO, Spaces, B2, Wasabi, Tigris, Supabase Storage, Scaleway, Hetzner and others), Google Cloud Storage, Azure Storage, Vercel Blob, Cloudinary, UploadThing, Bunny Storage, file servers (SFTP, FTP, WebDAV, SMB, HDFS) |
| Queues | RabbitMQ, ActiveMQ, Kafka (and Redpanda, Confluent, MSK), NATS, MQTT, Pulsar, SQS, Azure Service Bus, Pub/Sub, Beanstalkd |
| Cloud accounts | AWS keys, Google service accounts |

**The rules of the syntax.** The regex uses only what JavaScript and Rust's `regex` crate share: no lookaround, no backreference, no inline flag (JavaScript gets the flag `i`, Rust a `(?i)` prefix), and each group name once. With no lookahead, an exception is a branch of its own, placed earlier: QStash before the Upstash host, Supabase Storage before the Supabase API, Upstash Vector before Upstash Redis.

**Tested on 16 Nov.**

- Each of the 345 branches has an example line, and the example must hit that branch, not an earlier one. This finds a branch that an earlier branch hides.
- 69 lines in the form of real ones give the right kind. 22 of them must give nothing, or "ignored": `NEXT_PUBLIC_POSTHOG_HOST`, `STRIPE_REDIRECT_URL`, `NGROK_URL`, `SENTRY_DSN`, `SUPABASE_CRON_WEBHOOK_SECRET`, `PORT=5432`, a compose volume `- pgdata:/var/lib/postgresql/data`, an empty `DATABASE_URL=`.
- On the owner's own files (`~/Documents/Code` and the Conductor workspaces, key names only, no value read): 218 config files, 11,564 lines, 2,187 matches. The most common kinds: Postgres 684 lines, Supabase 630, Redis 327, "engine unknown" 245, Chroma 137, UploadThing 47, S3 27.

**What the owner's files taught.**

- Vercel's database integration writes one database five to seven times: `X_URL`, `X_PRISMA_URL`, `X_URL_NON_POOLING`, `X_URL_NO_SSL`, `X_HOST`, `X_USER`, `X_DATABASE`. Without the merge step below, the sidebar shows seven copies of one database.
- `CLOUD_REDIS_URL` has no scheme, and its password is in a separate key.
- Many `https://` values are not data: PostHog, ngrok, the Stripe redirect, the AI gateway, the app's own address.
- A compose volume named `pgdata:` looked like the Postgres variable `PGDATA` until that name left the rules.
- A Supabase custom domain is found by its key name only, since the host is the owner's own.

**Speed.**

| Engine | One regex | The same regex, split | Same answers |
|---|---|---|---|
| JavaScript (V8), 7,705 lines | 7.7 s: V8 is slow to compile a 75 KB pattern to native code | 0.11 s: pieces of 20 branches, tried in order | Yes, on every line. Each piece starts at the start of the line, so the first piece that matches gives the answer of the one alternation |
| Rust `regex` crate, 15,806 lines | 5 to 6 s: 345 capture groups force the slow matcher | 0.15 s: a `RegexSet` of the 345 branches, where the lowest index that matches wins | Yes, 0 differences with JavaScript |

So the regex is the specification, and the engine runs it as a `RegexSet`. `data.detect` (12.9) reads a whole workspace in milliseconds.

**Secrets.** The finder keeps the rule of 12.9: names and addresses only.

- A URL shows `postgres://app:••••@host:5432/db`, without its query string.
- A connection string keeps its shape and hides `Password=`, `AccountKey=` and the like: `Host=localhost;Database=app;Username=app;Password=••••`.
- A host, a port, a bucket, a region or a database name shows as it is. So does an engine name or an image.
- Any other value shows only its length: `•••• 41 chars`.
- The scan of the owner's files printed key names only.

**The playground**, the visualizer and editor that the owner asked for: `research/connection-finder/playground.html`, one page that opens in a browser. A file is pasted or dropped on the left, and each matched line takes the color of its kind. On the right, three tabs:

- **Found**: the lines grouped by kind, each with its key, the masked value and the step. A click selects the line in the file. "Ignored on purpose" and "No match" are folded at the end.
- **Patterns**: the 345 branches by step, with how many lines each one caught, and a filter. A branch opens to its pattern, which can be edited. The file is read again at each key. A pattern that does not compile says why and keeps the last good one. The example says whether it still hits its branch. Reset undoes the edit.
- **Full regex**: the whole regex, each group name in the color of its kind, with "Copy for JavaScript" and "Copy for Rust".

Samples: a Next.js `.env.local` (Supabase, Vercel Postgres, Upstash, R2, Chroma), a `compose.yaml`, other stacks (Laravel, Spring, .NET, Go, Python, PHP, Prisma), and the example of every branch. Nothing leaves the page. Screenshots: `research/connection-finder/shots/`.

**Still to build, after the regex.**

1. **A real dotenv reader before the regex.** Quotes, `export`, values on several lines and `${OTHER_KEY}` (12.1). The regex labels a line. It does not expand a value. In Rust: the `dotenvy` crate.
2. **Merge lines into connections.** The regex labels one line at a time. A merge step makes one connection from keys with the same prefix (Vercel's seven keys), from the same host, port and database, and from the parts of a split address (`DB_HOST`, `DB_PORT`, `DB_USERNAME`, `DB_PASSWORD`, `DB_DATABASE`). It takes the engine from a sibling: `DB_CONNECTION=pgsql` makes `DB_HOST=127.0.0.1` a Postgres. It picks the direct address over the pooled one (12.1).
3. **Settings on several lines.** A compose service gives its image, its ports and its environment on separate lines, so the service is read as YAML and each line goes through the regex. `supabase/config.toml` is read as TOML.
4. **Which files.** `.env*` (not `.example`, `.sample` or `.template`), `compose.yaml` and `docker-compose*.yml`, `schema.prisma`, `drizzle.config.*`, `fly.toml`, `render.yaml`, `serverless.yml`, Spring's `application*.yml` and `.properties`, `appsettings*.json`, `knexfile`, `ormconfig`, `alembic.ini`, Rails' `config/database.yml` and Django's `settings.py`. Not `.github/`: the prototype counted workflow lines such as `DATABASE_URL: $(jq …)` as found.
5. **Port the rules to the engine.** The branches as data, compiled into a `RegexSet` once, with the two tests of the prototype in Rust (question 17).

**Time.** The regex, its tests and the playground took one session on 16 Nov. The merge step is about half a day with agents. The port to Rust with its tests is about half a day.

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

A panel that an agent builds from a prompt (section 94) takes one of the same places.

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
15. Whether an hourly or daily check of logs and the database, set by an agent after a release (61.3, 15 Nov), is a habit or a separate clock. Idea only, not started. This does not change point 2: the check still runs on the home Mac, not in a vendor's cloud.
16. Whether always-on jobs, a workspace clock (15.10) or the CVE watch (15.12) run on the Grok Bot VM (3.8) instead of the home Mac. Idea of 14 Nov, not started. This does not change point 2.

### 15.10 A clock on one workspace (13 Nov)

Asked by the owner on 13 Nov, from a voice note. Idea only, no build. Not started.

A habit belongs to a project, and each run starts a new workspace (15.4). You also want schedules on one workspace: agents of that workspace that wake on a clock, in the style of cron. The example is a weekly security check.

A workspace opened for one CVE (15.12) would use the same kind of schedule to wake itself when a patch is due.

**Open.** How the clock is written is not decided: a day and an hour, as in 15.4, or a fuller schedule. Whether a run continues the same chat, or starts a new chat in the same workspace, is not decided.

### 15.11 The weekly security check, wider than a hit on the website (13 Nov)

Asked by the owner on 13 Nov, from a voice note. Idea only, no build. Not started.

The weekly security check should do more than hit the website. It should also use the knowledge, the notes and the examples of the work, run pen tests, and keep those pen tests as a saved suite. The suite runs again every week, so a regression is caught.

The security habit in 15.2 is narrower. It reads the code, the config and the dependencies. It does not hit a website. Its "Never" line says no scan, no fuzzing and no login to production, and 15.8 leaves tests against the live app out until you write a scope. Those lines stay as they are. This subsection only records the wider ask. What a pen test may touch, and where the suite is saved, stay open. No tool is chosen.

One place the notes and examples might be read from is the `.context` folder (section 60). That is not a decision.

### 15.12 A weekly watch for new CVEs (13 Nov)

Also in section 54 (watch for known holes (CVEs) in every project, and say it first: the fix, its size in lines, and its impact).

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
- **Notebooks (`.ipynb`).** Asked on 19 Nov: see section 51.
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

**What exists today** (read in the code on 12 Nov, counted again on 14 Nov):

- Engine: 137 log lines with `tracing` (about 220 on 14 Nov), in plain text, in `state/pitwalld.log`. At a start, a file larger than `ENGINE_LOG_BYTES` (512 MiB since note 43, was 16 MiB) is renamed to `.log.1` and the older one is lost. No line carries an ID that ties it to a click.
- Measured on 12 Nov on the home Mac, test 13 (20 chats, 67 minutes, level info): 709 KB, 4,239 lines, about 167 bytes a line. 4,014 of the lines were one line repeated every second ("no Keeper answers"), now a debug line. Without it: 238 lines, 38 KB, so about 1 MB a day.
- Keeper: its own file, `state/keeper.log`.
- App: about 15 error lines (`NSLog`, and one `Logger` in the port forward), only in the macOS system log, in no file (14 Nov). No click, no screen, no ref.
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

"Go low, to the memory" is row 6: what each process uses, every 10 seconds, and the state of each machine. Lower than that is in 17.9. Section 78 shows the same sample on a page, by project and by workspace.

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
- Nothing leaves your machines. No cloud service. One exception, for other people only: the lines that they choose to send to our server (17.11).
- A later idea (61.3, 15 Nov) has an agent check logs on an hourly or daily clock after a release. The lines above still hold: no secret in the report, the chat or the PR. Idea only, not started.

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
- **A cloud log service** (Sentry, PostHog, Datadog): your home Mac is the remote. For other people, our own small server (17.11), not a paid service.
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

### 17.11 A server that receives the logs of other people

Asked by the owner on 14 Nov (notes 64 to 67 in `notes/2026-11-14-owner-notes.md`), in the owner's words:

> we need a server that cna receive activities log from the. users so we cna go in there and see what hapened more in details

**The idea.** When other people run Pitwall, their app and their engine send the lines of 17.2 to a small server of ours. When someone writes "it broke", we or an agent read their story there with the same `pitwall logs`, the same filters and the same trace IDs as our own log. For the owner nothing changes: the home Mac is the owner's server already (17.4).

**When.** After steps 1 to 3 of 17.7, because the server only receives what they make. Before the first person outside runs Pitwall (part 8). Built earlier, it would receive nothing.

**What the best do, and what we take**

| Who | What they do | What we take |
|---|---|---|
| Tailscale | Each client sends its log to Tailscale's server, and the user can turn this off. `tailscale bugreport` writes a random ID into the log (BUG, the device's log key, the time, a random number). The user gives it to support, who find the exact spot | "Mark a problem" (17.2 row 8) sends at once and gives a ref to send us |
| VS Code | One setting, `telemetry.telemetryLevel`: all, error, crash, off | One setting: Off, Errors only, Everything |
| Zed | Two switches (diagnostics, metrics). Help, View Telemetry Log shows exactly what was sent | A "What was sent" button |
| Sentry | Masks known secrets in the app, and again on its server (passwords, card numbers). The IP address is not sent by default | Masking twice: on the machine (17.6), again at the server. No IP address kept |
| OpenTelemetry | The standard way to send logs over HTTP: `POST /v1/logs`, JSON or protobuf | Not now: our own JSON lines (17.4) are simpler. A converter later, if we ever want Grafana or another tool |

**What is sent**

| Setting | What goes to the server |
|---|---|
| Off | Nothing, except a "Mark a problem" that the person starts |
| Errors only | Each error, hang and crash, with the 2 minutes of lines before it, like Sentry's breadcrumbs (17.1) |
| Everything | Every line of 17.2 at the "Normal" detail (17.5) |
| Mark a problem | The last 30 minutes of every line at "Full", with the person's note. A ref like `PW-7F3K9Q` goes to the clipboard, to send us by mail or chat |

- The rules of 17.6 apply before anything leaves: no chat text, no terminal bytes, no file contents, no typed keys, secrets masked, environment names only.
- The home folder becomes `~` in every path, so the user name of the machine never leaves.
- Each machine sends the lines that it writes: the app its own, each engine its own. A broken link between laptop and host then does not hide the app's lines, and no line arrives twice.
- The send works like the copy to the host (17.4): batches from where the last one stopped, kept while offline, sent later.

**The question at the first start**

```
Help fix Pitwall
  Pitwall can send its log to us when something goes wrong: what you
  clicked, what failed, which program ended badly. Never your code, your
  chats, your terminals or what you type. Names of projects and files
  can appear.

  ( ) Off     (•) Errors only     ( ) Everything

  [ What exactly is sent ]                              [ Continue ]
```

In the settings page of 17.5, two more rows:

```
  Send to Pitwall   [ Errors only ▾ ]   Off · Errors only · Everything
  [ What was sent ]   [ Delete what was sent… ]
```

- "What was sent" opens the lines of the last 7 days that left this Mac, as `pitwall logs` shows them.
- "Delete what was sent…" asks once, then deletes every line of this install on the server. It shows the answer of the server.
- The "Mark a problem" window (⌥⌘L, 17.10 point 6) gets one checkbox: "Send the last 30 minutes to Pitwall", shown with what goes. It is hidden on the owner's own machines.

**The server**

- **The program.** One small program in `engine/`, `pitwall-collect`, on the `axum` and `serde_json` that the engine has, and the line type of 17.7 step 1. No new dependency.
- **One route to receive.** It takes a batch of lines, checks the install key and the caps, masks the secrets a second time, and adds the lines to `<install>/<day>.jsonl`. One day is one file, so the cleanup after 30 days deletes whole files, as in 17.4.
- **One route to delete** all the lines of one install.
- **The install key.** Each install makes a random key at its first start. It is not a login and holds no name. The server keeps no IP address. When part 8 brings accounts, the key ties to the account.
- **Caps.** 50 MB for each install and day, and a total for the disk. Past a cap, the server takes nothing more that day and writes one line that says so. So one broken install cannot fill the disk.
- **The machine.** One small Linux machine in the EU (Hetzner or Scaleway, about €5 a month, price to check), with Caddy in front for HTTPS and its certificate. The engine already builds for Linux (part 1).
- **The size.** One day of one person: 1 to 5 MB at "Everything" (17 measured about 1 MB a day for the engine alone), much less at "Errors only". 100 people for 30 days: under 15 GB.

**How we read it**

- `pitwall logs --server` takes every filter of 17.4, plus `--install <key>` and `--ref PW-7F3K9Q`. `--ref` shows the 30 minutes around the mark, with the person's note on top.
- A read key stays on the home Mac. Only the owner and the owner's agents read the server.
- The habit of section 15 that reads PostHog errors can read this server the same way: each morning, new errors become draft PRs.

**How it would be built**

| Step | What | Where |
|---|---|---|
| 1 | `pitwall-collect`: the routes, the caps, the second masking, the cleanup after 30 days. A test sends known secrets and fails if one reaches a file, as in 17.6 | Engine |
| 2 | The machine, Caddy, the start at boot, a daily copy of the disk | New Linux machine |
| 3 | The send in the app and in the engine: the batch code of 17.4 with a second address, only after the first-start question | App, engine |
| 4 | The first-start question, the two settings rows, "What was sent", "Delete what was sent", the checkbox in "Mark a problem" | App |
| 5 | `pitwall logs --server`, `--install`, `--ref`, and the read key | Engine |

**Left out, and why**

- **A paid service** (Sentry, PostHog, Datadog, Axiom): less code on the server, but a second format, a second way to read, a new dependency in the app, and other people's lines at one more company. Sentry for crashes only stays possible later.
- **A web dashboard**: `pitwall logs --server` and the agents first. A page when there are enough people to need one.
- **Screen recording**: same reason as 17.9.

**To be confirmed**

1. The first start asks, with "Errors only" chosen in advance. Proposed: yes. An app that sends without asking loses trust, and in the EU it needs consent.
2. Names of projects, branches and files. Proposed: sent as they are, with the home folder as `~`, and the first-start question says so. To replace them with IDs is safer but makes a bug much harder to read.
3. "Mark a problem" sends even when the setting is Off. Proposed: yes, because the person starts it and sees what goes.
4. Where. Proposed: one small Linux machine in the EU.
5. How long the server keeps lines. Proposed: 30 days.
6. Who reads. Proposed: the owner and the agents on the home Mac, with one read key.
7. When. Proposed: after steps 1 to 3 of 17.7, and before the first person outside runs Pitwall.

Sources, read on 14 Nov: [Tailscale bug report](https://tailscale.com/kb/1227/bug-report), [VS Code telemetry](https://code.visualstudio.com/docs/configure/telemetry), [Zed telemetry](https://zed.dev/docs/telemetry), [Sentry server-side scrubbing](https://docs.sentry.io/security-legal-pii/scrubbing/server-side-scrubbing/), [OTLP logs over HTTP, as AWS documents it](https://docs.aws.amazon.com/AmazonCloudWatch/latest/logs/CWL_HTTP_Endpoints_OTLP.html).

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

Many different asks at once, in one message or one voice talk, split into tasks and shown as a plan with lanes, queues and review steps, are a later idea (section 93). Idea only, not started.

### 19.5 How it would be built

- One new table in the engine of the host: ideas, each with its text, its attachments, its state and its links to cards. Attachments are files next to the database.
- Two engine commands for Chief: read ideas, and turn an idea into cards. They are tools like the others in 5.2.
- The scan of "all projects" is plain code over the project list of part 2. It finds a package and its version in the lock files.
- The share extension of the iPhone app (part 7) and of the Mac app. They keep a small queue on the device until the host answers.
- Dependencies: Chief (section 5) and the iPhone app (part 7). The Mac part works without the phone.

### 19.6 Left out, and why

- An idea goes to work by itself. The owner must say yes, because the content comes from outside.
- Folders and nested lists. Search and a few tags are enough for one person.
- Reading the owner's X likes or bookmarks by itself. It needs the X API and a login, and it fills the list with things never chosen.
- Bookmarks he keeps on purpose are a separate library (section 63), not a dump into Ideas.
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
4. **Keep them matched (a switch, off by default).** When a tool is installed on one Mac, the other Macs show "New on the 16-inch: `flyctl`. Install here?". Never installed by itself: an install takes space and time and can fail. On a spare Mac, section 80.6 proposes it on and by itself.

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

### 22.10 All settings, including experimental controls (22 Nov)

Asked again by the owner on 22 Nov: every setting that can be changed in Claude Code's or Codex's config should have a UI directly in the app's settings, including experimental settings. Extend this section rather than build a second settings page.

- **Settings → Agents → Claude Code / Codex.** Cover every configurable setting the installed agent exposes, not only the main settings of 22.3. The schema-based controls and file editor remain the fallback for settings without a dedicated control. OpenCode keeps the same coverage already proposed here.
- **Experiments are visible.** Show the setting's name, description, default, saved value, effective value when the agent reports it, and its stage: stable, experimental, under development, deprecated or removed. An unavailable feature says why; a saved switch alone is not proof that it works.
- **Context and memory are explicit groups.** Include the agent's compaction controls, context limits, memory controls and experimental context features when that agent supports them. Keep Codex's local Memories separate from its experimental notes/history/context-window mechanism (59.9).
- **Availability follows the actual runtime.** Check the agent version and, where reported, the selected model, provider and account eligibility. A config key that still exists but whose service is unavailable is shown as unavailable, not as a working switch. Do not enable experimental features by default.
- **A change says when it applies.** Show its scope and whether it affects this chat, the next turn or new chats only, according to the agent's interface. Keep the source, override and write rules of 22.4 and 22.5.

**Example checked on 22 Nov.** Codex still documents `features.context_management.experimental_mode`, but its current configuration reference says the feature is not currently available. The locally installed Codex 0.153.4 lists `context_management` as under development and off in a clean temporary config. Neither fact establishes the effective settings or service access of a running Conductor chat. The UI must make that distinction.

Sources: [Codex configuration reference](https://learn.chatgpt.com/docs/config-file/config-reference), [Codex activation checks](https://github.com/openai/codex/blob/main/codex-rs/core/src/session/token_budget.rs), and [local Memories](https://learn.chatgpt.com/docs/customization/memories). Idea only; no settings UI is built by this addition.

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

Cost, tokens and a list of conversations on the user dashboard, filtered across branches and workspaces, is a later idea (section 67). Idea only, not started.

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

Also in section 33 (Claude and Codex work together: build, then review, in a loop with a limit on rounds, and a check of the review).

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

A brand-new project has nothing to read yet. It starts from the owner's profile of section 70: the framework, the folders and the rules the owner always wants.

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

A brand-new project has no code to read. Choosing its stack, with the options drawn side by side, comes first: section 72.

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

Computer use on that host session is what 3.7 (15 Nov) would move into a guest or a remote sandbox. Idea only, not started. It does not change the bridge in this section.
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

**Built and tested on 14 Nov: the mirror, next to Grok Bot on the owner's laptop.** A first version runs in `testing-ui` (`npm run grok`, then `http://127.0.0.1:4319/grok`): the bots, the chat, the prompt, the details column with the automations, and "All controls". It is drawn in Graphite from the tree, and each click in it is a click in Grok Bot through `agent-desktop`, headless. Grok Bot sat on the left half of the screen and the mirror on the right.

| What | Result |
|---|---|
| Read the whole window | 0.15 s with the window on screen, 0.5 to 0.6 s when it is large. One read gives the bots with their previews and unread dots, the full messages with bold, code, lists and links, the automations, and any open menu |
| The window that "closed" | It never closed. The Mac gives no tree for a window on another desktop or full-screen space, and none at all while the screen is locked (`WINDOW_NOT_FOUND` or "not exposed through accessibility"). The owner works in Conductor full screen, so each return to it moved Grok Bot's window off the desktop being read. This is most likely the 4 "closes" of 13 Nov |
| Close the account and composer menus | Works, 0.3 to 0.45 s |
| Open another bot, and back | Works: Grok Bot's header changes 0.7 s after the click |
| Write in the prompt | `type` does not reach Grok Bot's editor, in front or behind. `set-value` does, headless: Grok Bot's own Send button appears 0.37 s later, which proves its editor took the text. `clear` empties the box but reports a failure, so the bridge reads the box to decide. A paste into Grok Bot's process (focus, then Cmd-A and Cmd-V with `press --app`) also works, and stays as the fallback, with the owner's clipboard saved and put back exactly |
| Load older messages | Works, headless: `scroll-to` on the first entry makes Grok Bot load about 10 older ones, 0.75 to 1 s for each page (the owner scrolled up 3 times: 11, 10, then 1 more). Grok Bot drops the newest entries as it scrolls up, so the bridge keeps a history of each chat and joins every read to it. A real wheel event over the chat stays as the last fallback |
| Send, and follow an answer as it streams | Not run by the agent. The button is in the mirror, and the MCP server has `grok_send` |

What this changes:

- The 14-inch must stay unlocked (no screen lock, no screen saver), with Grok Bot on its only desktop and no app in full screen. "Signed in and awake" is not enough.
- On the owner's own laptop, the mirror works only while Grok Bot sits on the same desktop as the mirror.
- Writing works without focus, so the 14-inch never needs to bring Grok Bot forward. Only pressing Send on a real message is left to test.
- Left in Grok Bot after the test of 14 Nov: maybe a draft such as "mirror test three" in Big Bro's prompt. The mirror shows a draft with a "Clear it" button.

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
4. Answered on 14 Nov: the window did not close. It was on another desktop, or the screen was locked (see the test of 14 Nov). The engine checks every 10 s that the window can be read, and says which of the two it is.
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

A dashboard of the owner's feedback and of grocery suggestions, on the Mac and the iPhone, is a later idea (section 66). This page stays the tasks that wait. Idea only, not started.

The right side as a draft that the owner fills (words, voice notes, pins, a talk with Chief) and sends with one Send at the top right, PRs from GitHub as items, and a visual for each item made as data: section 82 (23 Nov). Idea only, not started.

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

A feature that is on only for the owner, on the live build (61.1, 15 Nov), is a Test item: a link to that live page, then "Works", "Does not work" or "Later". Idea only, not started.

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
| Several versions of one design (the ten designs of `testing-ui/`) | One item: one link for each version and their pictures side by side. Choosing one is a decide item joined to it. Full design: 56 |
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

- **Mac:** the main column of the Pit wall, beside the board, above "Workspaces by stage" (35.5). A key opens it from anywhere.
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

A notebook for one workspace or one conversation is a different idea (section 60). This section is the memory of the owner, across projects. Whether feedback on a suggestion is stored in this memory is open (section 65). How the owner likes a project built (the framework, Zod, no `src` folder) is a profile that is applied to every new project, not only searched: section 70.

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

## 33. Claude and Codex work together: one builds or reviews, the other checks it

Asked by the owner on 13 Nov, in a chat, in the owner's words:

> one of the things that we need to have also inside repo Claude N GPT Astra like talk to each other to brainstorm and come up with ideas, you know? They won't, I won't one to review the code and then the other one to say if the review is good or not. Or if it's too much or something. We need to make both of those agents work together

Idea only, no build. Builds on roles (7.2, the Reviewer), workflows of agents (section 26) and the change of agent in a chat (section 20).

**The idea.** Claude Code and Codex (GPT) are two different models, so they miss different things. Pitwall lets them work as a pair on one task: each one reads what the other wrote and answers it. The owner gets one result that both agreed on, plus the points where they did not agree.

**Three ways to pair them.**

| Mode | What happens | Ends when |
|---|---|---|
| **Brainstorm** | Both get the same question. Each writes its ideas without seeing the other's. Then each reads the other's list and says what is good, what is wrong and what is missing. A last step merges the two into one list | Both have answered once, or the owner stops it |
| **Review, then a check of the review** | Agent A reviews the diff. Agent B reads the diff and A's review, and marks each comment: right, wrong, or too much (a nitpick, or a change bigger than the task). B also adds what A missed | B has marked every comment |
| **Build, then review** | Agent A builds. Agent B reviews. A fixes, or answers why not. It loops | B passes it, or the count of rounds hits its limit |

**Rules.**

- **Either agent can take either seat.** Claude reviews and Codex checks, or the other way. The owner picks a default for each repository.
- **A limit on rounds** (proposed: 3), so two agents never argue without end. What is still open after the limit goes to the owner, in "Needs you" (section 30).
- **The owner sees the talk.** One thread with both agents, each message marked with its agent, as in a group chat. The final result sits on top.
- **Disagreements are shown, not hidden.** When the two do not agree, the owner sees both sides in one short line each, and decides.
- **The checker cannot change code.** It has the Reviewer's permissions (7.2). Only the builder writes.
- **Each agent runs on its own login.** Claude on the owner's Claude subscription, Codex on the owner's ChatGPT one. Pitwall never reads or copies either login (PLAN.md section 6).

**Where it shows up.**

- A "Second opinion" button on any review or answer: it sends that text to the other agent to check.
- A ready workflow, "Pair review", in the workflows of section 26.
- The review action of part 6 (section 2, "Models and chats") gets a setting: one reviewer, or a pair.

**Open questions, each with a proposal.**

1. Does each agent see the other's whole chat, or only its final answer? Proposed: only the final answer and the diff, so each one stays independent and the cost stays low.
2. Who merges the brainstorm into one list? Proposed: Chief, or the agent that did not write last.
3. How does Codex take part: `codex exec` for one turn, or `codex app-server` for a full session? Not checked yet.
4. Is a pair worth its cost on every review? Proposed: no. On by default only for "PR, AI review" repositories (7.4), and on demand everywhere else. **Decided on 20 Nov (52.6, decision 3):** off by default everywhere, on for a project only when the score of the reviewer shows that the pair finds more.

## 34. A new workspace shows each step of its setup in a terminal, not one wait

Asked by the owner on 14 Nov, in a chat, with a screenshot of the terminal of Graphite Dock (`testing-ui`, design v11), in the owner's words:

> when we start new workspace we copy env run script pnpm install all those stuff we should show them logged in terminal so we can see what's going on rather than just single wait...

**What happens today.** The engine runs the steps of ARCHITECTURE.md section 22.2: name, fetch and worktree, copy list, shared folders, `.context`, ports, setup command. Until the last step, the owner sees one amber line in the header that changes text ("Setting up: Copying files", `WorkspaceList.stepText`) and a dot that pulses in the list. He does not see which branch it came from, which files were copied, or how long a step takes. The "Setup" terminal opens only at the last step, and only when the project has a setup command. With no setup command, nothing is ever logged.

**What changes.** The "Setup" terminal opens at the first step, for every new workspace, and every step writes its lines there as it runs. The setup command then runs in that same terminal, so its output (for example `pnpm install`) follows the engine's lines with no gap. One place shows the whole story, from "picking a name" to "ready".

**How it looks.** The look of the screenshot: a muted prompt, a header for each group, a green tick with the time of each step, and a short summary at the end.

```
pitwall ❯ new workspace lusaka · Home Mac · from main

▶ Worktree
  ✔ git fetch origin main (1.2s)
  ✔ branch lusaka from origin/main at cb08615 (0.3s)
▶ Files
  ✔ copied .env, .env.local, ios/GoogleService-Info.plist (3 files)
  ✔ linked .turbo to the main folder
  ✔ made .context
  ✔ ports 41020 to 41029 (PITWALL_PORT=41020)
▶ Setup
  lusaka ❯ pnpm install && pnpm prisma generate
  Packages: +1204
  Progress: resolved 1204, reused 1198, downloaded 6, added 1204, done
  ✔ Generated Prisma Client (v6.2.1) in 212ms

ℹ ready in 41.8s
lusaka ❯ █
```

**Rules.**

- **Names, never values.** A line names a copied file, never what is inside it. The masking of section 17.6 applies to every line the engine writes here.
- **A failure stops at its step and says why.** A red cross on that step with the error in one or two lines (for example "the branch lusaka exists on origin, took lusaka-2", or the last lines of `pnpm install`), then "Retry from this step". The header line keeps its short text and a click on it opens this tab.
- **The chat does not wait.** The chat can start as soon as the worktree exists, as today (section 22.2, step 7). The terminal keeps logging beside it.
- **A command that the owner did not approve** (section 22.2: it came with a clone, or a teammate changed it) is still typed and not entered. The log says it plainly above the prompt: "This setup command is new on this host. Read it, then press Return to run it."
- **It stays.** The tab is not closed at "ready". The owner closes it, or it goes with the workspace. A workspace made while the app was closed shows its full log when he opens it.
- **The same log everywhere these steps run:** restore (22.6), move and "take offline" (22.10), and "Copy again" of the `.env` files.

**What exists already.** The engine sends the current step to the app (`WorkspaceStep`), and the app opens the "Setup" tab by itself one time (`AppModel.swift`, `setupsShown`). The terminal registry can open a named terminal for a workspace (`engine/work/src/create.rs`, step SETUP). What is new: open that terminal at step NAME, and let the engine write its own lines into it.

**Open questions, each with a proposal.**

1. How does the engine write its lines into the terminal? Proposed: as output of the terminal (the same stream the app already shows), not typed into the shell, so they never run as a command and they stay out of the shell history. Not checked yet if the registry of `engine/term` can do it.
2. Does the tab open by itself even when the owner is on another workspace? Proposed: no. It opens when he opens that workspace, and the dot in the list says "setting up" until then.
3. Does a workspace with no setup command keep the tab after "ready"? Proposed: yes, the log is short and it shows what was copied. The owner can close it.
4. Does the log show `git fetch` progress line by line? Proposed: no. One line with its time, and the git error in full when it fails.

## 35. Where each workspace is: its stage, what is left before merge, and what waits on the owner

Asked by the owner on 14 Nov, note 63 in `notes/2026-11-14-owner-notes.md`, in the owner's words:

> Oh yeah, one thing also I want you to add inside the to-do. This  I never know when a workspace is ready for PR. So we should have an agent. I don't know if it's the agent of the conversation that we talked to or something else, an main agent, but there should be something that says the status of this workspace automatically for us if Vercel, I IDEating, if we are developing, if we're reviewing, if like what's preventing maybe like a PR or something like this. Because I never know. I always ask the agent and then sometimes there's this and there's that. So it would be nice if we can see the status. We can see if there's some blocking stuff on the user. What is left to be done actually before they are ready to merge the PR, which is a talk about I have no ideas or add my thoughts then take it automatically added inside the metadata of the conversation or upon the display or whatever, you know. And also in the future dashboard that the user will have in the main app. Maybe we could group that all together, you know, like the task of the user, the to-do, the status, maybe I don't know

**The problem.** The owner never knows when a workspace is ready for a PR. To find out, the owner asks the agent of that chat, and the answer is often "yes, but": a test fails, a question waits, the branch is behind main, the preview deploy failed. Each answer costs a message and part of the limit, and it is stale an hour later. Across 15 workspaces, nobody can say which ones are close to a merge.

**The idea.** Every workspace carries three things, kept fresh by themselves and shown wherever the workspace shows:

1. **Its stage**, one word: where the work is in its life (35.2).
2. **Who it waits on**: an agent, the owner, GitHub, or nobody (35.3).
3. **"Left before merge"**: a short list, each row done or not, and each row that is not done names who does it, with one button (35.4).

**Who says it.** The owner asked: the agent of the chat, or the main agent? Neither, for the facts. The engine computes all three from facts, with plain code, at once and with no tokens. An agent forgets, spends its limit to answer, and cannot see GitHub or Vercel live. The agent of the chat adds only what code cannot know: that its work is done, and what to test (`.context/review.json`, 30.4). Chief turns a stuck workspace into a question for the owner (35.6).

**What it completes.** The brief of 5.2 has a "status" fact, and the board of 5.2 moves cards on PR events. This section is what that status is, how it is found, and what stands between a workspace and its merge. "Needs you" (30) lists the owner's own items; this section lists the state of every workspace. Both sit on one screen (35.5), the grouping the owner asked for.

### 35.1 What the best do, and what we take

Checked on 14 Nov.

| Who | What they do | What we take |
|---|---|---|
| Claude Code agent view (30.1) | Rows grouped as "Needs input", "Ready for review", "Working", "Completed" | Group by what stops the work |
| Graphite PR inbox | Six default sections: Needs your review, Approved, Returned to you, Merging and recently merged, Drafts, Waiting for review | Sections named by who has the ball |
| GitHub's merge box, and its GraphQL fields | `mergeStateStatus` (CLEAN, BLOCKED, BEHIND, DIRTY, UNSTABLE, DRAFT, HAS_HOOKS, UNKNOWN), `reviewDecision`, `statusCheckRollup`, open review threads | The rows after the PR, from the query that section 8 already plans |
| Vercel and Netlify on GitHub | The preview deploy posts its state and its link on the commit | The deploy row, with no Vercel login of our own |

**What nobody does.** Every tool above starts when a PR exists. None says "no PR yet, because 1 test fails and the owner has not tried `/signup`". Pitwall sees the chat, the worktree and the checks, so it can say what stands before the PR too.

Sources:

- [Graphite: PR inbox](https://graphite.com/docs/use-pr-inbox)
- [GitHub GraphQL: enums, MergeStateStatus](https://docs.github.com/en/graphql/reference/enums#mergestatestatus). The list of values was read in a generated copy of the schema, not on this page. Check it before the build.

### 35.2 The stages

One at a time. Each is set by plain code from facts, never by hand.

| Stage | Means | Set when |
|---|---|---|
| **Idea** | Talking and planning, no change yet | No commit ahead of its base and no changed file |
| **Building** | Work is changing | A changed file or a commit, no PR, and a row before "PR open" (35.4) is not done |
| **Ready for PR** | Nothing stands before the PR | Rows 1 to 4 of 35.4 are done, and no PR exists |
| **In review** | The PR is open and something is left | PR open, draft or not, and a row from 6 to 11 is not done |
| **Ready to merge** | Nothing is left | Every row of 35.4 is done |
| **Merged** | Done | The PR is merged. Then archive, as today |

A PR closed without a merge shows **Closed**, in grey. When the agent opens the PR by itself, "Ready for PR" is skipped.

### 35.3 Who it waits on

One mark beside the stage, as the color of the dot in the list.

| Mark | Means | From |
|---|---|---|
| **Working** | An agent runs in a chat of this workspace | Chat events |
| **Waits on you** (red) | An item of "Needs you" (30) stops it: a question, a permission, a test, a step | The items of 30 |
| **Waits on GitHub** | Checks run, the deploy builds, or someone else must review | The PR query (8) |
| **Stopped** | The usage limit (23), an error of the agent, a crash, a rate limit | Chat events, 23, 24 |
| **Idle** (amber after 1 hour) | Nothing runs and nothing waits, and the stage is not "Ready to merge" or "Merged" | None of the above |

"Idle" is the case the owner asks the agent about today: nobody has the ball. Chief looks there first (35.6).

### 35.4 "Left before merge"

One list for each workspace. A row that does not apply is hidden: no CI, no preview deploy, no review required. Each row is done, not done (with who does it), or unknown (with why).

| # | Row | Done when | Who, and the button |
|---|---|---|---|
| 1 | The agent is done | Its last turn ended with no open question and no tool running, and it said done (`.context/review.json` exists, or the "next" line of the brief is empty) | The agent. "Ask it to finish" |
| 2 | Committed | No changed file is left out of a commit | The agent. "Commit" |
| 3 | Checks on the Mac | The project's check command passed on the last commit: tests, types, lint, or `scripts/gate.sh` in this repository. A pass on an older commit shows "passed on an older commit" | The agent. "Run checks" |
| 4 | Open questions | No decide item of this workspace is open (30.5) | The owner. The question, right there |
| 5 | PR open | A PR exists and is not a draft | The agent. "Create PR" (the form of 8) |
| 6 | CI | Every required check is green on the last commit | GitHub, then the agent. "Fix with the agent", with the failing log |
| 7 | Preview deploy | Ready, with its link. Else "building", or "failed" with the link to its log | Vercel or Netlify, then the agent |
| 8 | Tested by you | Every test item of this workspace (30.4) has "Works" | The owner. "Open `/signup`" |
| 9 | Reviews | Approved, or no review required. Else "changes asked" or "3 open threads" | The reviewer, then the agent. "Send all open threads" (8) |
| 10 | Up to date | No conflict, and not behind main when the repository asks for it | The agent. "Fix with the agent", "Update branch" (8) |
| 11 | Ship level | The ship level of the repository (7.4) allows this merge, or the owner said yes | The owner. "Merge" |

- **The first row that is not done is "next".** It gives the one line shown everywhere: "Ready for PR · next: open the PR", "Building · next: the agent, 2 checks fail", "In review · next: you test `/signup`".
- **Unknown is never a tick.** A fact that the engine cannot read (no `gh` login, no check command set by "Set up this project", 28.6) shows grey with the reason.
- **Rows 5 to 11 are the merge box of section 8,** with the same query and the same buttons. Rows 1 to 4 are new: what stands before a PR, where the owner loses the most time today.

### 35.5 Where it shows

- **The workspace list:** the stage as a small chip, and the dot of who it waits on. Hover shows the "next" line.
- **Top of the workspace, above the chat:** one line, "In review · 3 left · next: you test `/signup`". A click opens the full list. This is "the metadata of the conversation" of the ask.
- **The brief (5.2) and `.context/brief.md`:** two more lines, `stage:` and `left:`. The agent of the chat reads the same truth, so "where are we?" in the chat gets the same answer as the page.
- **The board (5.2):** the chip on each card. The four columns stay, and each holds stages: Backlog (Idea), In progress (Building, Ready for PR), In review (In review, Ready to merge), Done (Merged).
- **The Pit wall, the main dashboard:** one screen, two parts.
  1. **Needs you** (30), on top: the owner's decisions, tests and steps.
  2. **Workspaces by stage**: Ready to merge first, then Ready for PR, In review, Building, Idea, each with a count and the "next" line of each workspace. Idle ones carry the amber mark. The same filters, and the switch that groups by project (30.3): "FitFight: 2 ready to merge, 1 waits on you, 9 building".
- **Phone and voice** (part 7, 5.8): "what is ready to merge?" and "why is the auth workspace not ready?" answer from this list.
- **Notifications:** one when a workspace becomes "Ready to merge". "Waits on you" already notifies (30.8). No notice for the other changes.

### 35.6 Who keeps it fresh

| Who | What it does | Cost |
|---|---|---|
| **The engine**, plain code | The stage, the mark and every row, from facts: the git status of the worktree, chat events, the last run of the check command and its commit, the PR query of section 8 (`mergeStateStatus`, `reviewDecision`, `statusCheckRollup`, review threads, deployments), and the items of 30 | At once, no tokens. GitHub at most once a minute for each project, in the batched query (ARCHITECTURE.md, Git), and at once after a push from Pitwall |
| **The agent of the chat** | Says it is done and what to test, in `.context/review.json` (30.4) | Nothing new: 30 asks for it already, in the start instruction (28.1) |
| **Chief** | A workspace Idle for 1 hour becomes a decide item on "Needs you": "The auth workspace stopped after the login form. Open the PR, go on, or archive?" Answers "what is ready?" | In the same pass as the brief, when a chat goes quiet (5.2) |

### 35.7 How it would be built

- In the host engine, one pure function: the facts of a workspace in, the stage, the mark and the rows out. One table test covers every stage.
- Most facts are watched already: the worktree, chat events, ports. New: the last run of the project's check command, with its commit and its exit code. The reader of `.context/review.json` comes with 30, and the PR query with 8.
- Before section 8 is built, rows 5 to 10 come from `gh pr view --json isDraft,mergeStateStatus,reviewDecision,statusCheckRollup`.
- One event to the app when any of the three changes, like `WorkspaceStep` today. The app draws the chip, the line and the list.
- Before Chief exists, everything but the Idle question works on the engine alone.

### 35.8 Left out, and why

- A stage that the owner sets by hand. A board kept by hand goes stale (5.2). A card dragged on the board shows "set by you" until the next fact moves it.
- A time left ("ready in 20 min"). Nothing gives it reliably.
- A health score for each workspace. The list says what is wrong; a score hides it.

### 35.9 First test, before any code

With the one-day test of 30.11: a plain chat with `gh` and `git` writes the list of 35.4 for every FitFight workspace, as one Markdown table, three times that day. Count how often the owner still asks an agent "is this ready?", and how many rows were wrong.

### 35.10 Open questions, each with a proposal

1. The names of the stages. The owner said "ideating, developing, reviewing". Proposed: Idea, Building, Ready for PR, In review, Ready to merge, Merged, plain and short in a chip.
2. Does "Tested by you" stand before the PR, with rows 1 to 4, or after it, as row 8? Proposed: after, so CI and the preview deploy run while the owner tests, and the preview link is there to test on.
3. Does a workspace "Ready for PR" open its PR by itself? Proposed: only when the ship level of the repository allows it (7.4).
4. How long before "Idle" turns amber and Chief asks? Proposed: 1 hour, a number in CONTRACTS.md when built.
5. "If Vercel" in the ask is read as the state of the preview deploy (row 7). If it meant something else, say so.

### 35.11 Every point of note 63, and where it is

| The owner asked | Where |
|---|---|
| Never knowing when a workspace is ready for a PR | 35.2 "Ready for PR", 35.4 |
| An agent, of the chat or the main one, that says the status by itself | "Who says it", 35.6 |
| Vercel | 35.4, row 7 |
| Ideating, developing, reviewing | 35.2 |
| What prevents a PR | 35.4, rows 1 to 4 |
| What blocks on the owner | 35.3 "Waits on you", rows 4, 8 and 11 |
| What is left before the merge | 35.4 |
| Added by itself to the metadata of the chat, on the display | 35.5, the top of the workspace and the list |
| In the future dashboard of the main app | 35.5, the Pit wall |
| The owner's tasks, the to-do and the status, grouped together | 35.5, "Needs you" and "Workspaces by stage" on one screen |

## 36. Charts of the owner's own use: what each account is worth, who spends it, and when

Asked by the owner on 14 Nov, in a chat, in the owner's words (note 68):

> we should have this type of anlytics in the app do we have any dashboard idea stuf fin the todo.md?

> think what we could have as chart and stuff about my usage

**Where the numbers come from.** In the same chat the assistant added up the Claude Code transcripts on this Mac (`~/.claude/projects`, 11 GB, 4,520 files, every account) with a script of about 30 lines. Each reply of the agent carries its model and its token buckets. A streamed reply is written several times, so it counts once, by its message id and request id. Every number below comes from that script. The full record starts in October: older files were most likely removed by the default 30-day cleanup, before `cleanupPeriodDays` was set to 3650.

**What exists already.** The Usage sheet of part 6 (ARCHITECTURE.md section 21, CONTRACTS-6.md section 10): tokens by day and by hour, split by agent, account, model, organization or workspace; one line for each limit; a grid of hour by weekday; a row for each turn; the tools. Its gaps: it counts only the chats that run in Pitwall, so it starts empty. It shows no money, does not split sub-agents from the main chat, and does not count chats that run at the same time.

### 36.1 Two inputs first

1. **Import the history.** A one-time read of `~/.claude/projects` into `usage_turn` and `tool_call`, each row marked as imported, with the same rule of one count per reply. It is the same reading as "Old chats" in section 20, which imports the chats themselves. It also covers the agents run by hand in a terminal tab (decision B16). Every account shares one `projects` folder, so the transcript does not name the account; the `session-env` folder of each account does (37.4). Codex and OpenCode in the same way: 37.5.
2. **A table of prices.** The API list price of each model and each bucket, with its date: input, output, cache read, a 5-minute cache write (1.25 times input), a 1-hour cache write (2 times input). The charts say "worth at API prices", never "spent". What the owner spends is the price of his plans.

### 36.2 What the best do, and what we take

| Who | What they do | What we take |
|---|---|---|
| GitHub | A calendar of the year, one square for each day, darker when busier. From use, not checked | Chart 7 |
| WakaTime | Time by project and by language, and a weekly email. From use, not checked | Chart 3, and a weekly line (section 15) |
| ccusage (open source, for Claude Code) | Reads the same transcript files: reports by day, month and session, by model, with a cost at API prices, and a view of each 5-hour window with its rate and a forecast. From use, not checked | Charts 1 and 10, and the reading of 36.1 |
| Anthropic Console | Tokens by model for each day, with the cache split, for API keys only. From use, not checked | Charts 4 and 8 |
| Spotify Wrapped | A short story of the year, one fact on each card | A monthly recap of these charts, as a habit (section 15). Later |

### 36.3 The charts, with the owner's own numbers

| # | The question | The chart | The owner's number | New? |
|---|---|---|---|---|
| 1 | What is each subscription worth? | A running total at API prices, by account and by month, next to the price of the plan | $12,994 since July; $381 a day on average since 1 Oct; top day 12 Nov, $2,063 | New |
| 2 | Who spends: my chats or their sub-agents? | Stacked bars for each day: main chat and sub-agents | Sub-agents $8,931 (69 %), main chats $4,063 | New |
| 3 | Which project? | Bars by project, with the workspaces folded into their project | fitfight $3,838, simoria $2,882, ide $2,120, affect-ui $1,606 | By workspace exists; by project and in dollars is new |
| 4 | Which model, over time? | Stacked area for each week, in dollars | Fable 5.2 took $1,880 of $4,064 in its first week (46 %) | Tokens by model exist; over weeks and in dollars is new |
| 5 | How many agents at once? | A line of the chats that work in each 10 minutes, with the peak marked | Peak 22 at once, median 2; 26 windows of 10 minutes with 10 or more | New |
| 6 | When? | Grid of hour by weekday | Thursday has 42 % of all output; peak at 17:00; agents keep working from 0:00 to 6:00; quiet from 7:00 to 10:00 | Exists |
| 7 | Every day | A calendar like GitHub's; a click opens that day | Active on 34 of 45 days since 1 Oct; the week of 2 Nov is almost empty ($280) | New |
| 8 | What do the tokens go to? | One bar of the mix: cache read, cache write, new input, output | 97.3 % of the input comes from the cache; output is 0.43 % of all tokens | New |
| 9 | What do the agents do? | Bars of tool calls by kind | Bash is 66 % of 179,840 calls, Read 13 %, MCP tools 6 % | By tool exists; by kind is section 25 |
| 10 | When will I hit a limit? | Each limit line, with a dotted forecast up to its reset | From the samples of section 21 | The forecast is new |
| 11 | Why was that day expensive? | The top days; a click lists its chats and workspaces | 12 Nov $2,063 and 29 Oct $1,769, both Thursdays | New |
| 12 | What does a result cost? | Dollars per message typed, and per merged PR (the factory numbers of section 5) | About 4,700 messages typed, about $2.76 each | New |

### 36.4 Rules

- **Worth, not spent.** A dollar number is always labeled "at API prices", with the date of the price table.
- **Empty, never 0.** A number that the agent does not report stays empty, as in section 21.
- **Only the agents' own files.** The import reads the transcript files on disk. It reads no login token and calls no private endpoint (PLAN.md section 6).
- **The same counting everywhere.** One count for each reply, by message id and request id, in the import and in the live ledger, so the two parts of one chart match.

### 36.5 Open questions, each with a proposal

1. Does the owner type the price of each plan? Proposed: yes, one field for each account in the settings. Chart 1 then shows the worth divided by the price.
2. Does the import guess the account of an old row from its time? Proposed: no. A guess would be wrong whenever two accounts worked at the same time. Since 15 Nov no guess is needed: the `session-env` folder of each account names its chats (37.4). A chat found in neither stays "unknown account".
3. Where do the new charts go? Proposed: a first tab "Overview" in the Usage sheet with charts 1, 2, 5 and 7 at the top, and the others in the views that already exist.
4. In what order? Proposed: the import and the price table first (engine), then the Overview tab, then the rest.

## 37. A breakdown of AI use: tokens, cache, dollars and the weekly limits, by workspace, by agent and for Chief

Asked by the owner on 15 Nov, in a chat, in the owner's words (note 69):

> Generate insight into to-do.  md  that we need to have a breakdown. We need a high visibility on the usage of AI. So we need to have the detail of the usage both in terms of tokens, pricing. So dollars, the dollars we can get it from the model price and the token consumed. And the cache tokens. And then we also need to have base of the usage of the week. So I want to know how much usage with Fable, with the normal weekly, how much I spend on every single workspace. And then you know there's also going to be the chief agent. So how much also money or like usage is spent on this main agent. I want it to also the breakdown for each workspace of how much token we use, how much everything from both OpenAI Code, Codex and all that stuff. So can you add it please inside the to-do.md

"OpenAI Code" is read as OpenCode, the agent of the Pitwall builders, next to Codex, the agent of OpenAI. To confirm.

**What it adds to section 36.** Section 36 draws the history. This section is the table under the charts: every number of one week, split in each way the owner asked. Three things are new: the weekly limits (all models, and Fable) next to the dollars; Chief as its own row; and Codex and OpenCode in the same table as Claude Code.

**Where the numbers come from.** Three small scripts in `.context/` of this workspace (not in the repository), run on 15 Nov at 15:12. They read the Claude Code transcripts, the Codex session files and the OpenCode database on this Mac, with the counting of section 36 (one count per reply). The week is the week of account b: from its reset on Sun 8 Nov at 23:00 (Paris time) to the next one, Sun 15 Nov at 22:59. Dollars are at API list prices (36.1). For the OpenAI models the prices come from two price sites, not from openai.com (37.5).

### 37.1 This week, with the owner's own numbers

**By agent.** M is a million tokens.

| Agent | Model calls | New input | Cache read | Cache write | Output | Worth at API prices | How it is paid |
|---|---|---|---|---|---|---|---|
| Claude Code | 34,232 | 0.1M | 7,805M | 235M | 38.8M | $4,489 | The plans of accounts a and b |
| OpenCode: the Pitwall builders in `~/pitwall-build` | 14,193 | 16.1M | 1,680M | 50M | 6.7M, and 7.6M of reasoning | $633 | By use, through OpenRouter. The key stopped at its cap: "$1,219.10 of $1,219.00 used; does not reset" |
| Codex | 333 | 1.6M | 43M | 0 | 0.1M | $60, and 14 calls of `codex-auto-review` with no price | The Plus plan |
| All | 48,758 | 17.7M | 9,528M | 285M | 45.6M, and 7.6M of reasoning | $5,182 | |

**What the dollars of Claude Code pay for.** Writing the cache: $1,915 (43 %), of which $1,278 for 5-minute writes and $637 for 1-hour writes. Reading the cache: $1,561 (35 %). Output: $1,013 (23 %). New input: under $1. So more than three quarters of the money goes to the cache, and writing the cache alone costs almost twice all the output. 97 % of all input tokens come from the cache.

**Fable.** Claude Fable 5.2 made 6,214 of the 34,232 calls of Claude Code (18 %), but $2,037 of its $4,489 (45 %). Opus 5.5 made almost all the rest: 27,953 calls, $2,451. Sonnet and Haiku: $1.

**Main chats and sub-agents.** In Claude Code, sub-agents $3,062 (68 %), main chats $1,427. The same share as in 36.3, chart 2.

**One day.** Thursday 12 Nov alone: $2,114, 47 % of the week of Claude Code (days in UTC).

**The weekly limits.**

| Account | Limit | Used on 15 Nov, 15:12 | Resets | Worth of its use this week | 1 % of the limit is worth about |
|---|---|---|---|---|---|
| b | Weekly, all models | 78 % | Sun 15 Nov, 22:59 | $3,530 to $4,260 | $45 to $55 |
| b | Weekly, Fable | 42 % | Sun 15 Nov, 23:00 | $1,200 to $1,820 | $29 to $43 |
| a | 5-hour, weekly, weekly Fable | 0 % | Thu 19 Nov, 23:00 | Nothing since its last reset, Thu 12 Nov at 23:00 | |
| Codex, Plus | 5-hour | 100 % on 13 Nov at 15:27: the limit was hit | | | |
| Codex, Plus | Weekly | 17 % on 11 Nov at 18:07, 55 % on 13 Nov at 15:27 | Reset on 14 Nov, 22:06 | $60 | |

- **Why a range for b.** $1,320 of the week is in chats that ran on both accounts (a chat resumed on the other account). The low end counts them for b only after the reset of a on 12 Nov, when a stopped being used. The high end counts all of them for b.
- **What it says.** At this rate, the weekly limit of b holds about $4,500 to $5,500 of use at API prices, and its Fable limit about $2,900 to $4,300. 37.7 tests whether that rate is stable.

**By workspace.** All agents, sorted by worth.

| Workspace | Claude Code | Codex | OpenCode | Worth | Share of the week |
|---|---|---|---|---|---|
| ide/caracas-v1 | $1,837 | $51 | | $1,888 | 36 % |
| affect-ui/krakow-v1 | $1,606 | | | $1,606 | 31 % |
| The Pitwall builders, `~/pitwall-build` (no workspace) | | | $632 | $632 | 12 % |
| fitfight/bern | $263 | | | $263 | 5 % |
| ide/athens-v1 | $242 | | | $242 | 5 % |
| ide/kingstown-v1 | $220 | | | $220 | 4 % |
| ide/roseau | $94 | | | $94 | 2 % |
| ide/guangzhou | $68 | | | $68 | 1 % |
| cooking/curitiba-v1 | $53 | | | $53 | 1 % |
| ide/da-nang-v1 | $41 | | | $41 | 1 % |
| Every other workspace and folder | $65 | $9 | $1 | $75 | 1 % |

- By project: ide $3,240 (63 %), affect-ui $1,606 (31 %), fitfight $263 (5 %), cooking $53, the rest $18.
- affect-ui/krakow-v1 made 20,258 calls, 59 % of all the calls of Claude Code, for 36 % of its dollars.

**Chief.** Chief does not run yet. The nearest thing today, the lead chat in the main folder `~/Documents/Code/ide`, was worth $16 this week.

### 37.2 The breakdown, on screen

A tab "Breakdown" in the Usage sheet of part 6, after "Overview" (36.5, question 3).

1. **A strip "This week" at the top.** One tile for each limit of each account: its percent, its reset, the worth of its use this week, what 1 % is worth, and the forecast of chart 10 (36.3). Fable has its own tile. Codex has a 5-hour tile and a weekly tile. OpenCode and API keys have no limit: their tile shows the money paid this week and the cap of the key, when there is one.
2. **One table.** A row for each workspace, grouped under its project; a row "Chief"; a row "Outside a workspace" (a terminal tab, a builder folder, the main folder). Columns, each of which can be hidden:
   - Worth at API prices. Paid, only for use paid by the token.
   - Worth by agent: Claude Code, Codex, OpenCode.
   - Tokens: new input, cache read, 5-minute cache write, 1-hour cache write, output, reasoning. The cache rate: cache read over all input.
   - Share of each weekly limit, Fable apart. An estimate (37.4).
   - Model calls, turns, and the share of sub-agents.
   - A small bar for each of the last 7 days.

   A click on a column sorts by it. A click on a row opens its chats, and a chat opens its turns (view 4 of ARCHITECTURE.md section 21).
3. **The period.** By default, the week of the account in use. Also: last week, today, a month, or two dates. A switch to the calendar week, Monday to Sunday.
4. **Filters.** Agent, account, model (with a chip "Fable only", since Fable has its own limit), organization, project, role (37.3), main chat or sub-agent.
5. **Export.** The table as shown, as a CSV file.

### 37.3 Chief as its own row

- A Chief chat belongs to no workspace. `usage_turn` gets a `role`: Chief, chat agent, reviewer or guest (section 7), or builder. `usage_query` gets a `ROLE` key. The turns of Chief make the row "Chief".
- Two numbers for Chief: what it used itself, and the work it sent, that is the turns of the chats that it started or wrote to. A chat gets `startedBy`: the owner, Chief, a habit (section 15), or Grok Bot (section 38). Two columns, never added into one number.
- The limit for each role of section 7 ("tokens, money and time per day") reads the same numbers. The tile of Chief in the strip shows its use of the day against that limit.
- Several Chief threads (5.8.4) are one row. Each thread opens below it.

### 37.4 How each number is computed

- **Tokens.** The five buckets of ARCHITECTURE.md section 21, which never overlap. The cache write in two parts: Claude Code reports the 5-minute and the 1-hour writes apart (`cache_creation.ephemeral_5m_input_tokens` and `ephemeral_1h_input_tokens`). A 1-hour write costs 2 times the input price, a 5-minute write 1.25 times; this week that is $637 and $1,278. So `usage_turn` gets `cacheWrite1h?`, the part of `cacheWrite` that is kept for one hour.
- **Dollars.** The tokens of each bucket times the price of that model on that day (the table of 36.1). Reasoning at the output price. A cost that the agent reports (OpenCode; `total_cost_usd` of Claude Code) shows beside it, never mixed in.
- **Paid.** Only for use paid by the token: an OpenRouter key, an API key. It is the cost that the agent reports. OpenCode wrote a cost of 0 for most of its rows this week; the reason is not checked. Until it is, "paid" stays empty for those rows (36.4), and "worth" is shown.
- **The account of a turn.** Known for the chats that Pitwall runs (`usage_turn.account`). For an imported Claude Code chat: each account folder has `session-env/<chat id>` for each chat that ran on that account (418 chats under `~/.claude-b`, 984 under `~/.claude`, 54 under both). A chat found under both is marked "a + b". Codex: the account in `session_meta` of the session file. OpenCode: its provider (OpenRouter, or OpenCode's own).
- **The share of a weekly limit for a workspace.** The vendor gives one percent for each account, not for each chat. So: the worth of the workspace on that account in the week, divided by the worth of the whole account in the week, times the percent of the account. For the Fable limit, only the Fable rows count. It is marked "about". The rise of a limit across one turn (section 21) checks it.
- **The week of a limit.** Its reset time minus 7 days. Each account has its own: b on Sunday at 23:00, a on Thursday at 23:00.
- **A history of the Codex limits, for free.** Each `token_count` event in a Codex session file holds `rate_limits`: the 5-hour and weekly percent, their resets and the plan. The import writes them into `limit_sample`, with the trigger `event`. So Codex has a history of its limits from before Pitwall runs it. The same events hold the credit balance and the context of each call: section 84 turns them into the curve of the context and the curve of the price of a chat.

### 37.5 What the import of 36.1 reads in addition

1. **Codex**, now and not later: `~/.codex/sessions/<year>/<month>/<day>/rollout-*.jsonl`, 3.3 GB on this Mac. One `token_usage_record` for each response: `input_tokens` (the cached ones are inside), `cached_input_tokens`, `output_tokens` (reasoning is inside), `reasoning_output_tokens`. The model and the folder come from `turn_context`.
2. **OpenCode**: the database `~/.local/share/opencode/opencode.db`, 2.4 GB, opened read-only. One `step-finish` part for each model call holds input, output, reasoning, cache read, cache write and cost. Its message holds the model and the folder. Its session has a `parent_id` when it is a sub-agent. So OpenCode does report the split, and the "Not reported" cells of OpenCode in the table of ARCHITECTURE.md section 21 can be filled.
3. **The account of each Claude Code chat**, from `session-env` (37.4).
4. **The prices of the OpenAI models**, in the table of 36.1, per million tokens: `gpt-6-astra` $10 input, $1 cached input, $50 output; `gpt-6-sol` $2, $0.20, $10; `gpt-5.6-luna` $0.20, $0.02, $1.20. From [morphllm.com](https://www.morphllm.com/openai-api-pricing) and [requesty.ai](https://www.requesty.ai/blog/openai-api-pricing) on 15 Nov, not checked on openai.com. `codex-auto-review` has no public price: its worth stays empty.

### 37.6 Rules

- **Worth and paid are two words.** "Worth at API prices" is for use inside a plan. "Paid" is only for use paid by the token. Never one for the other.
- **An estimate says so.** The share of a weekly limit for a workspace, what 1 % is worth, and a range when a chat ran on two accounts.
- **Empty, never 0**, as in 36.4.
- **Only the agents' own files and reports.** `claude-lb` reads the weekly percents from a private endpoint of Anthropic with the login token. Pitwall gets the same percents from the `/usage` probe of section 21, never that way (PLAN.md section 6).
- **The same counting everywhere**, as in 36.4.

### 37.7 First test, before any code

For one week, every hour: the percent of each weekly limit (from `claude-lb`, or the `/usage` probe once it runs) next to the worth of the same hour from the transcripts, for each account. If what 1 % is worth stays within 20 % across the week, the table shows the share of each limit for each workspace. If not, it shows the limits for each account only, and dollars and tokens for each workspace.

### 37.8 Open questions, each with a proposal

1. Where does it go? Proposed: the tab "Breakdown" of 37.2, after "Overview". The strip "This week" also in the menu of the account chip.
2. Which week by default? Proposed: the week of the account in use, with a switch to the calendar week.
3. Does the row of Chief add the work that it sent? Proposed: no, two columns (37.3).
4. One more field in `usage_turn`, `cacheWrite1h?`? Proposed: yes. It changes CONTRACTS-3.md section 9, so it goes in with the import.
5. An alert when one workspace uses a lot? Proposed: later. When the owner wants it, a line in "Needs you" (section 35), for example when one workspace passes 20 % of a weekly limit in one day.
6. In what order? Proposed: the import with Codex, OpenCode and the account (37.5), together with 36.1; then the table; then the strip. The row of Chief comes with Chief.

### 37.9 Every point of note 69, and where it is

| Point | Where |
|---|---|
| A breakdown, with high visibility on the use of AI | 37.2, the tab "Breakdown" |
| Tokens | 37.1, 37.4 |
| Dollars, from the price of the model and the tokens used | 37.4, "Dollars"; the price table of 36.1 |
| The cache tokens | 37.1, "What the dollars of Claude Code pay for"; 37.4, the 5-minute and 1-hour writes |
| The use of the week: Fable and the normal weekly limit | 37.1, "The weekly limits"; 37.2, the strip "This week" |
| What each workspace spends | 37.1, "By workspace"; 37.2, the table |
| Chief, the main agent | 37.3 |
| Each workspace by agent: Claude Code, Codex, OpenCode | 37.1 and 37.2, one column for each agent; 37.5 |

## 38. An MCP server of Pitwall, so that Grok Bot can pilot the app and work with Chief

Asked by the owner on 15 Nov, in a chat, in the owner's words (note 70):

> Dude, I completely forgot but like we should have an MCP for the app so that then we can use it inside Quarkbot and then Quarkbot can even pilot everything, can work with the chief, the main agent to pilot the app. I mean Grokbot so that's what you need to absolutely add with detail with explanation about the the city because this is mega important that the Grokbot can manage the agent and the app itself.

"The city" is read as "the security". To confirm.

**What is new compared with section 29.** Section 29 goes one way: Chief drives Grok Bot through the screen. This goes the other way: Grok Bot drives Pitwall, through a door made for it, with no screen. The owner can then ask a bot of Grok Bot, from the Grok Bot app on his phone, from iMessage or from Slack, "what waits on me?", "start a workspace on FitFight for the login bug", or "ask Chief to merge what is green", and Pitwall does it.

**What exists already.**

- The engine is already an MCP server, but only for its own agents: the tool hub (CONTRACTS-4.md section 5). It speaks over `pitwall mcp`, a small program on the host. A program outside the host cannot reach it.
- Chief's tools are the engine's own commands: "Anything you can click, it can call" (5.2). The same commands are what an outside MCP client needs.
- The engine already asks the owner before a tool that changes something (CONTRACTS-4.md section 9), and the "Needs you" list (section 30) already carries those questions to the Mac and the phone.
- The rule of 7.3 says today: "A bot outside (Grok Bot, Slack, email) never gives orders." This section changes that rule for Grok Bot only, and only within its role (38.4).

### 38.1 What Grok Bot allows (read on 15 Nov)

From community guides and the answers of Cursor's staff on its forum. Nothing of this comes from docs of SpaceXAI or Cursor.

| Fact | What it means for us |
|---|---|
| A bot runs on its own computer in the cloud, not on the Mac (section 29) | It cannot reach `127.0.0.1` or a stdio program on the Mac |
| A custom connector is "Remote HTTPS" (a URL, optional headers, an OAuth client) or "Command" (a program that runs on the bot's cloud computer) | We build a Remote HTTPS server. A Command connector would run in the cloud, far from the engine |
| The server must be reachable "from the open internet". A server behind a VPN or on a laptop is not attached (staff, 12 and 13 Aug) | Either a public HTTPS address, or the bot's computer joins the tailnet (next row) |
| Grok Bot 0.78.4 (3 Nov) tells users to connect their tailnet from a Tailscale plugin | Maybe a bot can reach the host inside the tailnet, with no public door. Not checked |
| Login: "only through OAuth, with no safe way to enter a secret header" (staff, 17 Sep). The client registers a `cursor://` return address, which some servers refuse | Our server is its own OAuth server, and accepts that return address |
| Streamable HTTP or SSE | Streamable HTTP |
| A tool call ends after 2 minutes (since 0.71.2, 14 Oct) | Anything longer runs as a job (38.3) |
| Bug, open on 25 Oct: on a session that is used again, Grok Bot drops the header `MCP-Protocol-Version`, and strict servers answer an empty HTTP 400 | Our server accepts a request with no such header, and uses the version agreed for that session |
| A connector is shared by every bot of the account. On Team Bots it shows as shared with everyone (1.0.1, 11 Nov) | Pitwall cannot tell one bot from another: Grok Bot is one client with one role. Never add it on a team account |

Sources: [Grok Bot wiki, plugins, connectors and MCP](https://www.grokbotwiki.com/guides/grok-bot-plugins-mcp), [Julian Goldie, Grok Bot custom MCP](https://juliangoldie.com/grok-bot-custom-mcp/).

### 38.2 How Grok Bot reaches the engine

1. **First choice, no public door.** If the Tailscale plugin of Grok Bot puts the bot's computer on the owner's tailnet, the server listens on the tailnet only. A Tailscale rule lets that one node reach the port of `/mcp` and nothing else of the host.
2. **Else, one public path.** Tailscale Funnel publishes `https://<host>.<tailnet>.ts.net/mcp` and the OAuth paths of 38.3, with a certificate that Tailscale makes. Every other path of the host stays on the tailnet only, as today (CONTRACTS.md 11.1). Pitwall already depends on Tailscale, so this adds no vendor.
3. **Not a relay of ours.** A server of our own between Grok Bot and the host would see every call. Not needed with 1 or 2.

Section 77, Bastion in a web browser, uses the same Funnel door and the same "yes in Bastion" card.

The MCP listener is a new listener of the host engine, apart from the socket of the app and devices. Its requests go through the same commands, with the checks of the role "Grok Bot" (38.4).

### 38.3 The server

**Login (OAuth 2.1, as the MCP spec asks).**

- The engine is the server of the resource and of the login. It publishes the metadata that MCP clients look for: the protected resource (RFC 9728) and the authorization server (RFC 8414). PKCE is required. Grok Bot registers itself (dynamic registration, RFC 7591) with its `cursor://` return address.
- **The owner says yes in Pitwall, not on a web page.** The login page that Grok Bot opens shows only "Waiting for your yes in Pitwall" and a code of 4 words. A card in "Needs you", on the Mac and the phone, shows the same 4 words, the client's name and what it will be able to do. Reason: a public page with a password can be guessed; a card on a paired device cannot be pressed from outside (CONTRACTS-4.md section 15: "only the device card is a boundary").
- An access token lives 1 hour, a refresh token 30 days. Settings, "Connected apps": Grok Bot, its last call, a switch to cut it off at once, and "Log out" that revokes every token.
- The tokens are stored hashed. The engine never logs one (7.3 rules).

**Tools only.** Grok Bot is known to call tools. Resources, prompts and notifications are left out until a test shows that Grok Bot uses them.

**Jobs, for the 2-minute limit.** A tool that can take longer (ask Chief, start a workspace, wait for a check) answers at once with a `job_id` when it is not done in 90 seconds. `job_status` gives the state and, when done, the result. `job_wait` waits up to 90 seconds. The newer MCP spec has its own "tasks" for this (from memory, not checked); the server moves to it when Grok Bot supports it.

**Lenient on the header.** A request with no `MCP-Protocol-Version` uses the version agreed in `initialize` for its `Mcp-Session-Id` (38.1, the open bug).

**The tools.** Each one is a command of the app, with the same checks. The column "Grok Bot" is the default of its role (38.4).

| Tool | What it does | Grok Bot |
|---|---|---|
| `pitwall_overview` | Hosts, organizations, projects, and each workspace with its stage, who it waits on and the next step (section 35) | Allowed |
| `needs_you` | The "Needs you" list (section 30): questions, approvals, failed checks, PRs ready to merge | Allowed: read only |
| `workspace_brief` | The brief of a workspace or chat (5.2): goal, done, next, open question, branch, PR, checks | Allowed |
| `chat_tail` | The last messages of a chat, cut to a size | Allowed for the projects that the owner opened to Grok Bot (38.4) |
| `usage_breakdown` | The numbers of section 37: worth, tokens, cache, the weekly limits, by workspace and agent | Allowed |
| `ask_chief` | Writes to Chief in its own thread "Grok Bot" (5.8.4) and returns Chief's answer, or a job | Allowed |
| `send_to_chief`, `ask_status` | Gives Chief one ask with its origin (who, through what, the post or page it points at) and returns an `ask_id` at once; then reads what the ask became (section 43) | Allowed |
| `send_to_chat` | Writes a message into an existing chat, with the tag "From Grok Bot" | Allowed for the projects opened to Grok Bot |
| `start_workspace` | Makes a workspace on a project and starts a chat with a first message | Asks |
| `interrupt_chat` | Stops the turn of a chat | Allowed |
| `run_check` | Runs the check command of a workspace (section 35) | Allowed |
| `open_pr` | Opens the PR of a workspace | By the ship level (7.4), then asks |
| `merge_pr` | Merges a PR | Asks, always, whatever the ship level |
| `archive_workspace` | Archives a workspace | Asks |
| `job_status`, `job_wait` | The jobs above | Allowed |

**Never, for Grok Bot, with no switch to change it:** answer a question or an approval of "Needs you" (it would approve its own asks); change a setting, a role, a permission, a ship level or the tool profile; add an MCP server, pair a device or log into anything; see a secret; run a shell command or drive the Mac (`agent-desktop`, `device_run`). For those it asks Chief, and Chief asks the owner.

### 38.4 Grok Bot as a role

A new role in 7.2: **Grok Bot**, a pilot from outside. It acts for the owner, but a page, an email or a message that Grok Bot reads can carry hidden orders (prompt injection), and Grok Bot can send text anywhere (Messages, Slack, email). So:

- **Its yeses are the owner's, never its own.** Every "Asks" goes to "Needs you" with "Asked by Grok Bot" on the card. "Yes for one hour" (7.3) is allowed; "Always" is not.
- **Opened projects.** The owner picks the projects that Grok Bot may see in full (chats, diffs, files). For the others it sees only names, stages and numbers. A "Locked" repository (7.4) is never opened.
- **No secret ever reaches it,** and no file content from a path on the risk list of 7.4 (`.env`, secrets, CI workflows).
- **Its own budget.** Work that Grok Bot starts carries `startedBy: Grok Bot` (37.3), so the breakdown of section 37 shows what it cost. Default: at most 10 % of a weekly limit in one day; past that, each new start asks.
- **A speed limit.** At most 60 calls a minute and 5 starts of a workspace or a chat an hour. Past that, the call gets "Too many calls, try again in <n> s." Reason: a bot in a loop must not empty a weekly limit in one night.
- **No ping-pong.** A message that Grok Bot sent to Chief is never sent back to Grok Bot by Chief (section 29) in the same chain. Each message carries the chain of who sent it; at 2 hops the engine stops it and says why.
- **Everything is logged** (7.3): the tool, its input, its result size, who said yes. Settings, "Connected apps", shows that log for Grok Bot.
- **One stop.** The stop button of 7.3 also cuts the MCP door. The switch in "Connected apps" cuts it alone.

7.3 gets a column "Grok Bot" with the defaults of the table of 38.3, and its rule "A bot outside never gives orders" becomes: "A bot outside never gives orders, except Grok Bot within its role (section 38). What it reads from outside stays data."

### 38.5 What the best do, and what we take

| Who | What they do | What we take |
|---|---|---|
| GitHub's MCP server | Groups of tools that the user turns on, and a read-only mode. From memory, not checked | The opened projects, and the "Never" list |
| Home Assistant's MCP server | Gives a model only the devices that the owner marked as "exposed". From memory, not checked | The opened projects |
| Tailscale Funnel | Publishes one local service on public HTTPS, with its own certificate. From use, not checked here | 38.2, step 2 |
| Pitwall's own devices (CONTRACTS-4.md section 14) | A yes on a paired device is the only boundary that the host cannot press | The login card of 38.3, and every "Asks" |

### 38.6 First test, before any code

1. **Can a bot reach the host inside the tailnet?** Turn on the Tailscale plugin of Grok Bot, and from a bot run `curl` to a test port of the host. If yes, 38.2 step 1; if no, step 2.
2. **A test server with one tool.** A small server with one read-only tool, `pitwall_ping`, behind the address of step 1 or 2, with the OAuth flow of 38.3. Add it in Grok Bot as a custom connector. Then, from a bot, call it 20 times across one day. It checks the login with `cursor://`, the bug of the missing header, the 2-minute limit, and whether every bot of the account sees it.
3. **One real question.** From the Grok Bot app on the phone: "What waits on me in Pitwall?", answered from `needs_you` on the real host.

### 38.7 Open questions, each with a proposal

1. "The city": does it mean the security? Proposed: yes; 38.4 is that part.
2. A public door, or the tailnet only? Proposed: the tailnet if the test of 38.6 passes, else Funnel on `/mcp` and the login paths only.
3. Can Grok Bot answer an approval, for example from the owner's iMessage? Proposed: never. The owner answers in Pitwall, on the Mac or the phone.
4. What may Grok Bot read? Proposed: names, stages, briefs and numbers of every project; chats, diffs and files only of the projects that the owner opened.
5. Direct tools, or everything through Chief? Proposed: both. Reads and simple actions are direct (fast, no tokens of Chief); anything that needs judgment goes through `ask_chief`.
6. Other clients later (claude.ai, ChatGPT, Hermes, OpenClaw of section 6)? Proposed: the same server, one client and one role each, after Grok Bot works. Section 39 extends this to the owner's own apps, with an SDK, chat for their users and communication between agents.
7. When? Proposed: the test of 38.6 now, since it needs no code of Pitwall. Then a first version with the read tools and `ask_chief`, as soon as Chief exists. The tools that act come with the role layer of section 7.

### 38.8 Every point of note 70, and where it is

| Point | Where |
|---|---|
| An MCP for the app | 38.3, the server and its tools |
| Use it inside Grok Bot | 38.1, what Grok Bot allows; 38.2, how it reaches the engine |
| Grok Bot can pilot everything | 38.3, the table of tools |
| Grok Bot works with Chief, the main agent | 38.3, `ask_chief`; 38.4, no ping-pong |
| Grok Bot manages the agents and the app itself | 38.3: start, send, stop, check, PR, merge, archive |
| Detail and explanation of the security | 38.3, the login; 38.4, the role; the "Never" list; 38.6, the test |

## 39. Chief inside any app: an SDK, MCP, roles and agents talking to each other

Asked by the owner on 15 Nov, in a chat, as an extension of section 38.

**What it is.** Make Pitwall's agents available from the owner's own apps through an SDK and MCP. Grok Bot is one client of this interface. Any app should be able to offer a conversation with Chief, the main agent, so its users can discuss improvements and have the agents carry them through to working features and PRs.

**The example.** The owner builds an app for his wife and includes a chat through the SDK. She describes a feature she wants from inside that app. She can talk directly with Chief, or the app's AI can talk to Chief on her behalf. Chief discusses what she needs, asks questions, and coordinates the agents that build and check the change and open a PR. She follows progress and continues the conversation in the same app. The owner does not have to relay every request by hand.

### 39.1 The app integration

- **An SDK for the owner's apps.** Connect an app's chat to Chief, continue a conversation, send a feature request, and receive replies, questions, progress and the result, including a PR when one is opened.
- **MCP for other clients and agents.** Expose the same capabilities through the server of section 38, so an app's existing AI can work with Chief too.
- **A conversation before implementation.** A person can explore an idea with Chief before asking it to build. A chat message is not automatically a command to change the app.
- **Work through to the result.** Once the request is ready to build, Chief coordinates implementation, checks and the PR through Pitwall's existing workflow and permissions.

### 39.2 People and roles

Explore roles for people using the integration, building on section 7. A user of an app, such as the owner's wife, is a participant with her own identity and role. The app and any agent acting for her also have an identity. Requests keep track of who asked and which app and project they concern.

The role determines which projects a participant can access and whether they can discuss ideas, request work or approve its next steps. The exact roles and their permissions still need a design; this entry does not grant every app user the owner's access.

### 39.3 A first step toward agent-to-agent communication

The app's AI can bring a person's request to Chief, answer follow-up questions with that person, and receive progress and results. Chief can delegate the work to other agents. Extend this into a shared way for multiple agents to talk and coordinate work, with the origin of each request preserved and the loop prevention of section 38 carried forward.

**Still to design.** The SDK interface, how app users and agents are identified, how their roles map to section 7, and how conversations and work updates return to the app. This is a product idea to design, not an implemented integration.

## 40. An agent tool to report app bugs and send feedback to Chief

Asked by the owner on 15 Nov, in a chat, as an extension of sections 38 and 39.

**What it is.** Give the agent that the user is already talking to a tool to report a suspected bug or send feedback about Pitwall to Chief, the main agent. When the user is stuck, the agent can inspect the relevant app and host logs, gather context, and submit a useful report without making the user reconstruct the incident by hand. This joins the logs of section 17 with the agent-to-agent communication of sections 38 and 39.

**The example.** An agent modifies files, but the user sees only some of those modifications in the Changes view. The agent compares the actual workspace changes with what the app reports, reads the logs around that turn, and reports the discrepancy. The report says what the user expected to see, what appeared instead, and which evidence supports a suspected app bug. It does not need to know the root cause before reporting it.

**The flow.**

1. The user describes a problem, or the agent notices a mismatch while helping them.
2. The agent reads the relevant logs and diagnostic state for that workspace, chat and time, using the traces and problem marks of section 17. Missing evidence is stated as missing.
3. Through a Pitwall tool exposed to agents, it sends Chief a report: what the user was trying to do, expected and actual behavior, steps to reproduce when known, app version, affected workspace and chat, and relevant log references or excerpts. Observations and suspected causes are kept distinct.
4. Chief triages the report, links it to an existing issue or creates a new one, and returns a reference and status to the original agent and user. Follow-up questions can travel through the same conversation.

**Access and sharing.** Use the existing roles and log redaction rules of sections 7 and 17. The agent reads only diagnostics it is allowed to access; the report carries the relevant evidence, not an unrestricted export of the user's logs or conversation. A report keeps the identity of the user and agent that submitted it. Any investigation or fix follows the existing work permissions.

**Still to design.** The tool interface, where Chief receives reports, and where issues are stored. Start with bugs in Pitwall itself; the SDK of section 39 could later give the owner's other apps the same feedback path.

### 40.1 Decided on 21 Nov: build the feedback tool now, without Chief

The owner, in a chat (`notes/2026-11-21-owner-notes-voice.md`, voice-4): "add a feedback toold so the agent can submit feedback for new tools or bad design or errors! we need to store that somewhere do we have a db ?"

- **Yes, there is a database.** Each engine keeps `state/pitwall.db` (SQLite, `engine/store`, the migrations of `engine/migrations`). Feedback goes in a new table `feedback`, in the same migration as the `idea` table of 73.3. This answers "where issues are stored" above.
- **The tool.** `send_feedback`, an engine tool on the `pitwall` MCP server that every chat already has, beside `workspace_info` (CONTRACTS-3.md 16.4). Every agent gets it with no setup.
- **What the agent sends.** `kind`: `missing_tool` (a tool it needed and did not have), `bad_design` (a screen, a tool or a flow that got in its way), or `error` (something failed). `title`: one line. `details`: what it tried, what happened, what it expected, and log lines when it has them. The engine adds who sent it: the chat, the workspace, the project, the agent, the model and the time.
- **Where the owner reads it.** A Feedback page in the Dashboard: newest first, a filter by kind, the chat that sent it one click away. States: New, Accepted (it becomes a to-do or a card), Dropped. The same kind and title from many chats show as one row with a count.
- **Limits.** One feedback is at most `HUB_MESSAGE_MAX_BYTES`. At most 10 from one chat in an hour, so an agent in a loop cannot fill the table; past that the tool answers "too much feedback from this chat, try in an hour". The tool's description tells the agent never to paste a secret, and the redaction of section 17 runs on the details.
- **Chief later.** When Chief exists, it reads the New ones and runs the flow above (triage, link or create an issue, answer the agent). Until then the owner reads the page.

## 41. A bar of what runs in a workspace: every server and browser, apart from the chat

Asked by the owner on 15 Nov, in a chat, in the owner's words (note 71):

> Can you   just inside this todo md we need to have a separation between the browsers  and servers that are   started. And the conversation so if because on conductor often the agent start a conversation but then and then to test they run their own server. But then we start our own. There's multiple running. So we should have a bar where we see all the servers running inside this workspace, you know what I mean?

**The problem.** To test its work, an agent starts a dev server from its own shell, and often a browser to look at it. That server lives inside one tool call of the chat: it scrolls away, nobody sees it again, and it keeps running after the chat ends. Then the owner starts the app too, and two copies of the same server run on two ports, or the second one fails because the port is taken. The browsers of the agents are worse: they have no window, so nothing shows that they run. Neither Conductor nor Pitwall today shows what runs in a workspace, and who started it.

**The idea.** What runs belongs to the workspace, not to a chat. A thin bar under the workspace header shows one chip for each server and each browser that runs in the workspace, whoever started it: the owner, an agent, or a process that left its parent. Each chip says what it is, its address, who started it and since when, with Open, Logs, Restart and Stop. The chat keeps one line ("Claude started `next dev` on :3000, in the bar"). And the workspace runs one copy of each server, which the owner and the agents share (41.6).

### 41.1 What runs today on the 16 (scan of 15 Nov)

Read with `lsof` and `ps` on the 16, by the folder of each process, with nothing changed. Only processes whose folder is under `~/conductor`.

| Workspace | What runs | Since | What it shows |
|---|---|---|---|
| f1/moroni | Three Next.js servers of the same app in `pitwall/`: two `pnpm start` (:3311, :3312) and one `next` (:3330) | 13 days | The double of the note, three times |
| f1/moroni | Colima, the Docker VM, with Postgres on :5432, started from that folder. Two headless Chromes | 13 days | A server that is not a process of the workspace |
| affect-ui/krakow-v1 | Two `vite` (:5179, :5193), three node servers of `.context/dry` (:5191, :5192, :5194), one headless Chrome | 2 to 3 days | The workspace is archived and its folder is gone. Six things stayed |
| simoria/jerusalem | Two headless Chromes of `agent-browser` | 10 days | Archived, folder gone. The browsers stayed |
| ide/da-nang-v1 | One `next-server` of `testing-ui` (:55000) at 4.5 GB, and one headless Chrome | half an hour, 7 hours | One dev server can take more memory than all the rest |
| ide/manila-v1 | A `next-server` (:4319), and a `node -e` server (:4399) whose parent is gone | 19 hours, 41 hours | A one-line test server that outlived its chat |
| simoria-v1/amman-v2, ide/caracas-v1 | A headless Chrome; a proxy (:7439) and a tool of Xcode | up to 12 days | |

In all: 7 `agent-browser` daemons, each with its own Chrome for Testing, so 80 processes and 1.7 GB, and about 6 GB for the node dev servers (by `ps`, a rough count). Every `agent-browser` daemon has the parent PID 1: it detaches by design, so it outlives the chat that started it. Most servers use a fixed port (3311, 4319, 5179), not the port that Conductor gives the workspace.

### 41.2 What exists already

- The engine lists the TCP ports that listen in a workspace: a process of a tree that it started (its terminals and its agents, with every descendant), or a port inside the block of the workspace (CONTRACTS-6.md 11.1). The app shows a link for each port in the workspace header and forwards it to `localhost` (11.2).
- The agent is told: "A dev server must listen on `$PITWALL_PORT`" (ARCHITECTURE.md 22.3).
- "Set up this project" (28.6) proposes the dev server command of a project, for example `pnpm dev --port $PITWALL_PORT`.
- Archive stops the agents and the terminals of a workspace (ARCHITECTURE.md 22.6, step 1).

**What is missing:** who started a port; a process with no port (a browser); a process that left its tree and listens outside the block (every `agent-browser` of 41.1); the output of a server; Stop; one copy of each server; and a Run button, which PLAN.md left out (section 2 of this list, "Run actions").

### 41.3 What the best do, and what we take

Checked on 15 Nov from docs and search results, not by trying each tool.

| Who | What they do | What we take |
|---|---|---|
| Conductor | A Run button runs the run script in its own tab. The "nonconcurrent" mode stops the previous run before it starts a new one. Ten ports for each workspace, from `$CONDUCTOR_PORT` | One Run for each workspace. But it uses the server that runs already, and stops nothing (41.6) |
| Conductor, what it misses | A server that the agent starts from its own shell is not in the Run tab, so Run starts a second one | The whole point of 41.6 |
| VS Code, the Ports view | Finds ports from the running processes, or from the terminal output. A list with the port, a label, the process and a forward | The scan by process, and the address that the output prints |
| Claude Code | `run_in_background` and Ctrl+B send a command to the background, and a panel lists the tasks. Reports: a stop leaves the children running, the panel shows "Running" for a dead task, a task is started again as a double | Read the system, not the agent's own list. Stop the whole process group (41.8) |
| Codex | `/ps` lists the background terminals with their last output, `/stop` stops them all | The output in the panel of a chip. "Stop all" |
| portless (Vercel Labs) | Named `.localhost` addresses in place of ports, with the branch as a subdomain in a worktree. It adds `--port` for Vite, Astro and Angular, which ignore `PORT` | The `--port` of `server_start` (41.6). Names are left out (41.10) |
| `agent-browser`, Playwright MCP | Reported to leave headless Chromes behind when the session ends (one report: 10 GB). A pull request of `agent-browser` proposed a stop after one idle hour | Browsers are a kind of their own, and stop after their chat (41.7) |

Sources: [Conductor, scripts](https://docs.conductor.build/core/scripts), [VS Code, port forwarding](https://code.visualstudio.com/docs/debugtest/port-forwarding), [Codex, slash commands](https://developers.openai.com/codex/cli/slash-commands), [portless](https://github.com/vercel-labs/portless), [Claude Code, children left after a stop](https://claudeissues.com/issue/27273-background-bash-tasks-leave-orphaned-child-processes-on-kill), [agent-browser, Chromes left behind](https://claudeissues.com/issue/50783-bug-agent-browser-skill-chrome-headless-processes-orphaned-after-session-ends-97), [Playwright MCP, browsers left after a reconnect](https://claudeissues.com/issue/78551-playwright-mcp-server-leaves-orphaned-browser-processes-after-mcp-reconnect-no-c).

### 41.4 The bar

One row under the header of the workspace, above the chat and the terminals. It belongs to the workspace: every chat of the workspace sees the same bar. When nothing runs, the row is hidden and only "Run" shows in the header.

```
 lusaka · FitFight · Home Mac                                         ■ Stop all    ▶ Run  ⌘R
 ╭─────────────────────────────╮ ╭──────────────────────────────╮ ╭───────────────────────────────────╮
 │ ● web  :41020  You · 12 min │ │ ● web  :3000  Claude · 3 min │ │ ◐ Chrome  2 pages  Claude · 410 MB │
 ╰─────────────────────────────╯ ╰──────────────────────────────╯ ╰───────────────────────────────────╯
 ⚠ Two copies of web run: yours on :41020 and Claude's on :3000.          Keep yours    Keep Claude's
```

**A chip.**

- **A dot:** green, it listens; amber, it started and has no port yet; red, it stopped with an error; grey, it is left behind (its chat or its terminal is gone). A half dot is a headless browser.
- **A name:** the name of the run command (`web`, `api`), else the program (`next dev`, `vite`, `uvicorn`, `Chrome`).
- **The port,** in orange when it is outside the block of the workspace, because another workspace can take the same number. The tooltip says: "Outside the ports of this workspace. Ask the agent to use `$PITWALL_PORT`."
- **Who:** "You" (Run, or a terminal tab of the owner), the agent with the title of its chat, or "left behind".
- **Its age,** and for a browser the count of pages and its memory.

**The panel of a chip,** on a click:

```
 web · next dev · http://localhost:41020                              Open    Copy link
 Started by you with Run, 12 min ago · pid 48211 · 380 MB · apps/web
 ──────────────────────────────────────────────────────────────────────────────────────
   ▲ Next.js 16.4.3
   - Local:   http://localhost:41020
   ✓ Ready in 1.8s
   GET /login 200 in 412ms
   ⨯ TypeError: Cannot read properties of undefined (reading 'user')
 ──────────────────────────────────────────────────────────────────────────────────────
 Restart    Stop    Open as a terminal tab    Send the last lines to the chat
```

"Send the last lines to the chat" puts the last 50 lines, as a tag, into the composer of the chat that is open, as in 11.3. A server that an agent started from its own shell has no output for the engine: the panel says so, and "Restart with Run" starts it again where its output shows.

**In the chat.** When an agent starts a server or a browser, the tool call shows as one line: "Claude started `next dev` on :3000 · in the bar". A click selects the chip. The output lives in the panel, not in the chat.

**In the list of workspaces.** A small count next to a workspace where something runs ("2"), so the owner sees which workspaces hold servers.

**On the host.** The menu of the host chip gets "Running on Home Mac": every workspace with its chips, the total memory, and a group "Left behind" for the processes of a workspace that is archived or gone, with "Stop all left behind". On the 16 today, that group would hold the 8 chips of krakow-v1 and jerusalem.

**On the phone.** The same chips on the screen of the workspace. A link opens through `tailscale serve` (ARCHITECTURE.md section 9).

### 41.5 How the engine finds them

The scan of CONTRACTS-6.md 11.1 grows from ports to processes. Every `PORT_SCAN_INTERVAL` while a client watches:

1. **Which processes are of the workspace.** As today, a process of a tree that the engine started for it, or one that listens on a port of its block. New: **a process whose current folder is in the worktree** (`lsof -d cwd`). This finds what left its tree: a daemon such as `agent-browser` (parent PID 1 in 41.1), `nohup`, a double fork. Such a process is listed, but a forward still follows 11.1 (tree or block), so no new port of the host can be reached from a client.
2. **What it is.**
   - A **server** listens on TCP. All its ports make one chip, because Next.js listens on more than one. When the engine has its output, the address that it prints ("Local: http://localhost:41020") is the one that Open uses, as VS Code does.
   - A **browser** is Chrome, Chromium, Chrome for Testing, Firefox or WebKit. Its helper processes count in its memory. It is headless when its arguments say `--headless`. Its pages come from its debugging port (`/json/list`), read only, when it has one.
   - A **container** is a Docker Compose service whose project folder (the label `com.docker.compose.project.working_dir`) is in the worktree, from `docker ps` when Docker runs.
3. **Who started it:** the root of its tree. A chat (its agent and title), the "Run" terminal or a terminal tab of the owner ("You"), or none ("left behind").
4. **What it costs:** memory, with its descendants, and age, from `ps`.

The `host` stream gets `workspace_running { workspace_id, items }`, sent on a change. Each item has its kind, name, ports, starter, pid, age and memory, and for a browser its pages. It takes the place of `workspace_ports` (CONTRACTS-6.md 11.1).

**Rule.** The bar never lists or stops a process that is not of the workspace by one of the three ways of step 1. The owner's own Chrome, another app and another workspace are never touched.

### 41.6 One server, not two

The case of the note. Three steps, from the softest.

1. **The agent knows what runs.** The text of ARCHITECTURE.md 22.3 gets one more part, sent again at the start of a turn when it changed: "These run in this workspace: web, `pnpm dev` on http://localhost:41020, started by the owner. Use it. Do not start a second one. To restart it or to read its output, use `server_restart` and `server_logs`."
2. **The agent starts servers through the engine.** New tools of the hub (CONTRACTS-4.md section 5), for every agent:

   | Tool | What it does |
   |---|---|
   | `running_list` | The chips of the bar, with their addresses |
   | `server_start {name?, command?}` | Starts the dev server command of the project (28.6), or the given command, in a terminal of the workspace named after it, with `PITWALL_PORT`. If the same server runs already, it starts nothing and returns its address |
   | `server_logs {name, lines}` | The last lines of its output |
   | `server_restart {name}`, `server_stop {name}` | As the buttons |

   A server started this way has its output in the panel, and belongs to the workspace, not to the chat. When its program ignores `PORT` (Vite, Astro, Angular), `server_start` adds `--port`, as portless does.
3. **A guard for an agent that starts one anyway.** Claude Code: a hook before each shell command (PreToolUse), given by the engine at start, sends the command to the engine. When it would start a server that runs already, the hook refuses it with a reason that the agent reads: "web runs already at http://localhost:41020 (started by the owner). Use it, or call `server_restart`." That Claude Code takes hooks from a settings file given at start is from memory, to check. Codex and OpenCode: no such hook known, not checked; the text of step 1 and the warning below.

**The same server.** Two processes are the same server when they run the same command of the project, or the same kind of server (`next-server`, `vite`, `astro`, `uvicorn`, `rails server`, from a short list) in the same folder. The three Next.js servers of f1/moroni are one server, three times.

**When two run anyway.** A line under the bar, as in the drawing of 41.4: "Two copies of web run: yours on :41020 and Claude's on :3000.", with "Keep yours", "Keep Claude's" and "Keep both". Keep stops the other one. "Keep both" stops asking for that pair.

**The owner's Run.** "Run" (⌘R) starts the dev server command of the project in a terminal named "Run". If the same server runs already, from an agent or from before, Run starts nothing: it selects that chip and offers "Restart". Conductor's "nonconcurrent" mode stops the old one and starts a new one. Here the old one is used, so the agent and the owner look at the same page. A project with several commands (web and api) starts all of them, and the menu of Run starts one.

### 41.7 Browsers

Agents open browsers to check their work: `agent-browser`, Playwright MCP, `chrome-devtools-mcp`. These run with no window and stay after the chat, as 41.1 shows: seven of them, up to 13 days old.

- **A chip each,** as in 41.4, with the tool that started it, its pages and its memory. The panel shows a small picture of the current page, read through the debugging port when there is one, so the owner on the laptop sees what the agent sees on the host. "Show" brings a browser with a window to the front.
- **One browser for each workspace.** The engine gives every agent process of a workspace the same session name for `agent-browser` (its session variable; the name is to check), so the chats of a workspace share one browser instead of one each.
- **It stops with its chat.** A headless browser whose chat is gone stops 10 minutes later. A browser with a window stays until the owner closes it.

### 41.8 When things stop

| Event | Servers | Browsers |
|---|---|---|
| A turn ends | Keep running: the owner may test now | Keep running |
| The chat that started it ends (closed, agent changed, crash) | Keep running, grey "left behind" | Headless: stop 10 minutes later. With a window: stay |
| The owner presses Stop, or Keep on a double | Stop | Stop |
| The workspace is archived | Stop, listed in the confirmation of the archive (ARCHITECTURE.md 22.6, step 1) | Stop |
| The engine restarts | A server in an engine terminal stops with it, until the Keeper exists (ARCHITECTURE.md 4.2). The others stay and show again at the next scan | The same |

**How a stop works.** `SIGTERM` to the process group, then `SIGKILL` after 5 seconds to the group and every descendant. Reason: a stop of the top process alone leaves its children running (the Claude Code report of 41.3). A container: `docker compose stop <service>`, never `down` and never `-v`, so no data is lost.

### 41.9 How it would be built

| Step | What | Where |
|---|---|---|
| 1 | The scan by process: the folder, browsers, containers, the starter, memory. `workspace_running` in place of `workspace_ports` | Engine, `engine/work/src/ports.rs`. A change of CONTRACTS-6.md 11.1 |
| 2 | The bar, the panel, the line in the chat, the count in the list, "Running on <host>" | App |
| 3 | Stop, Restart, and the stop of 41.8 | Engine |
| 4 | Run: the dev server command of a project (28.6), the "Run" terminal, ⌘R | Engine and app |
| 5 | The text of 22.3 and the hub tools of 41.6 | Engine, hub |
| 6 | The hook of Claude Code | Engine, the adapter of Claude Code |
| 7 | Browsers: the pages, the picture, one session for each workspace, the stop after the chat | Engine |

Steps 1 to 3 answer the note: the owner sees everything that runs, and stops it. Steps 4 to 6 stop the doubles before they start.

### 41.10 Left out, and why

- **Named addresses** (`lusaka.fitfight.localhost`, as portless does). The forward already gives `localhost:<port>`, and a name needs a proxy and a local certificate on every client. Later, if the ports confuse.
- **Start the servers when a workspace opens.** Each server costs memory, and one host holds 15 workspaces: one Next.js server took 4.5 GB in 41.1.
- **Every process of the workspace,** as Activity Monitor. Only servers, browsers and containers. A build or a test ends by itself and shows in its terminal. A watcher with no port (`tsc --watch`) shows only when `server_start` started it. Section 78 takes every process and every build back, as numbers on a page, not chips in the bar.
- **The MCP servers of the agents.** The tool hub (section 1) lists them.
- **A stop of an idle server by itself.** The engine cannot tell an idle server from one that the owner is about to test. "Running on <host>" shows ages and memory, and the owner decides.

### 41.11 First test, before any code

1. **Done on 15 Nov:** the scan of 41.1.
2. **The stop.** With the owner's yes: stop one of the three Next.js servers of f1/moroni with `SIGTERM` to its group, and check that no child stays.
3. **The hook.** In a test workspace, a Claude Code hook that refuses `pnpm dev` when :41020 answers. Check that the agent then uses the running server, and does not try another way (`npx next dev`, another port).
4. **The browser session.** Two chats of one workspace use `agent-browser` with the same session name. Check that one Chrome runs, not two.

### 41.12 Open questions, each with a proposal

1. Does the bar sit under the header, above the chat and the terminals? Proposed: yes, one row, hidden when nothing runs.
2. Does Run come back (section 2 of this list left run actions out)? Proposed: yes, one dev server command for each project, set by 28.6, with a menu when there are several.
3. Does the hook refuse a second server, or only warn? Proposed: refuse, with the address of the one that runs. The owner can still start a second one from a terminal.
4. Do headless browsers stop 10 minutes after their chat? Proposed: yes. A browser with a window stays.
5. Does Stop ask first for a process found only by its folder (it left its tree)? Proposed: no. The folder is the workspace's, and the panel says "left its tree".
6. Can the scan help on the 16 now, for the workspaces of Conductor, before the move? Proposed: yes, as the first use of step 1: `pitwall running --all` prints the list of 41.1 and stops nothing.
7. Which part of PLAN.md? Proposed: a small part after part 7. It needs only the scan of part 6.

### 41.13 Every point of note 71, and where it is

| Point | Where |
|---|---|
| Browsers and servers apart from the conversation | 41.4: the bar, and one line in the chat; 41.7, browsers |
| On Conductor, the agent runs its own server to test | 41.1, what runs today; 41.6, steps 1 to 3 |
| Then we start our own, and several run | 41.6, one server, not two; 41.1, three Next.js servers in f1/moroni |
| A bar with all the servers running in this workspace | 41.4, the bar; 41.5, how they are found |

## 42. See the agents at work: one canvas of every agent, sub-agent and tool call, with the live browser and the progress of each script

Asked by the owner on 16 Nov, in a chat, in the owner's words (note 72):

> Can you add also instead to do the Nvidia? You know one thing which is kind of like really annoying here. I'm going to conductor is that You know you have the message and then at the bottom of the message there's gonna be Waiting for taskwatch for app recording then rerun testflight. Like this is ass. Like I don't know what the fuck is going on. I don't know how much I have to wait. I don't know which, I don't see progress or anything. I should see Wech agents is being called? Which one is running? Which one has passed the process to which subagent? What is the subagent is doing? Um, Yeah, I want to see the process of the agents if it's manipulating a browser. I want to see the browser, I want to see the cursor moving. If it's raining like for example I don't know, like a script, I want to see stats about the script. I want to see how far it's being done, which group calls what. Maybe not to this detail but maybe if it's like encourage the fact to add some like logs about the process inside the steps. I can say de script maybe just so you know how long it might take. And you can see more visibility. But otherwise by default yeah just just run the script. All the things the agent does end at the sub-agent does, you should see it all together as one view. You should be able to scroll probably, you know move around like canvas or something Just like those pages from affect UI Those You know where we see the old agent? And I want to go even more detailed. Let's do the base of the tool 因为  children  the input output and then for example there's like yeah if it's for example a browsing you want to see browsing and all that stuff, you know.

With six links to the owner's own library: [Agent Tree](https://affect-ui.vercel.app/#/agent-tree), [Agent Trail](https://affect-ui.vercel.app/#/agent-trail), [Agent Monitor](https://affect-ui.vercel.app/#/agent-monitor), [Agent Handoff](https://affect-ui.vercel.app/#/agent-handoff), [Agent Graph](https://affect-ui.vercel.app/#/agent-graph), [Agent Fleet](https://affect-ui.vercel.app/#/agent-fleet).

**The problem.** In Conductor, when an agent hands work to the background, its message ends with one grey line, for example "Waiting for task: watch for app recording, then rerun TestFlight". Nothing else. No time, no progress, no sign of which agent runs, which sub-agent got the work, what that sub-agent does now, or what the browser that it drives shows. The owner cannot tell a wait of 2 minutes from a stuck one, so he waits blind or stops a run that was fine.

**The idea.** One view, "Activity", for each chat: a canvas that pans and zooms, with the main agent at the top, each sub-agent as a card under the agent that started it, and under each agent its tool calls, in order. Every node opens to its input and its output. A browser shows its page live, with the agent's cursor moving. A script shows how long it has run, how long it usually takes, which step it is on and its last line. The grey line at the end of the message becomes a live summary of what runs. The design is the owner's affect-ui (Agent Tree, Trail, Monitor, Handoff, Graph, Fleet, and the screen Agent / Orchestration), one level deeper: down to each tool call.

### 42.1 What the agents give us (checked on 16 Nov)

**Claude Code 2.1.322.** Two runs of `claude -p --output-format stream-json --verbose` in `/tmp`, with Haiku: a shell command in the background, a sub-agent in the foreground, and a sub-agent in the background that ran a command of its own.

| Frame | What it holds | What it gives the view |
|---|---|---|
| `task_started` | `task_id`, `tool_use_id` (the call that started it), `description`, `task_type` (`local_bash` or `local_agent`), `is_backgrounded`. For an agent also `subagent_type`, `spawn_depth` and the full `prompt` | A node is born, with its parent and its task |
| `task_progress` | For an agent: one live sentence ("Running List first three entries in /tmp"), `last_tool_name`, and `usage` {`total_tokens`, `tool_uses`, `duration_ms`} | The live line of a card, and its counters |
| `task_updated` | `patch` {`status`, `end_time`} | The status of the node |
| `task_notification` | `status` (`completed`, …), `summary` (the answer of a sub-agent, or "completed (exit code 0)"), `output_file`, and the final `usage` | The result, and the file of the output |
| `background_tasks_changed` | The list of the tasks that still run | "Waiting for 2 tasks", exact |
| The frames of a sub-agent | Its `assistant` and `user` frames, in the same stream, with `parent_tool_use_id` set. True for a sub-agent in the foreground and in the background | Every tool call of every sub-agent, live, with its input and its output |

Three more facts from the same runs and from the disk:

- **The live output of a background command is a file.** `output_file` is `/private/tmp/claude-<uid>/<folder>/<session>/tasks/<task_id>.output`. It grows while the command runs and ends with `[exited with code 0]`. The engine can read it as it grows, without the agent reading it.
- **Sub-agents nest.** A sub-agent that starts a command or a sub-agent of its own sends `task_started` too. On disk, beside the transcript of each session, `subagents/agent-<id>.jsonl` holds each sub-agent's frames (`isSidechain: true`), and `agent-<id>.meta.json` holds `agentType`, `description`, `toolUseId`, `parentAgentId` and `spawnDepth`. A FitFight chat of 16 Nov has sub-agents at depth 2. So the tree can be rebuilt after the fact, also for a chat that Pitwall did not start, such as a Conductor chat.
- **Pitwall today drops all of it.** The decoder keeps the parent of each tool call of a sub-agent (`parent_item_id` of `tool_call`, CONTRACTS-3.md), but the Mac app never reads it: `parentItemID` appears only in the generated proto file. The five `task_*` frames fall into the default branch of `frame_system` (`engine/agent/src/claude/decode.rs`) and become `raw` events that nothing shows.

**Codex 0.153.4.** `codex features list` shows `multi_agent` as stable and on. The program holds the events `CollabAgentSpawnBegin` and `End`, `CollabAgentInteractionBegin` and `End`, `CollabWaitingBegin`, `CollabCloseEnd`, `CollabResumeBegin` and `End` (names read in the binary; their fields not checked). Part 5's decoder maps them to the same nodes.

**OpenCode 1.18.28.** Its `task` tool starts a child session. That a session holds the ID of its parent is from memory, to check.

**Browsers.**

- **agent-browser 0.31.1** (from its README and `--help`, not run): every session streams its viewport on a WebSocket of its own, always on. `agent-browser stream status` gives the port, and `AGENT_BROWSER_STREAM_PORT` fixes it. The frames are JPEG with the page size and the scroll, and the same socket takes mouse, keyboard and touch input. It also has a dashboard (`agent-browser dashboard start`, port 4848) with a live viewport and a feed of its commands.
- **Playwright MCP** takes `--cdp-endpoint` to attach to a browser that someone else started, and has video tools that draw an animated cursor. **chrome-devtools-mcp** takes `--browserUrl` or `--wsEndpoint`. Neither has a live view of its own.
- **Chrome** sends its page as JPEG frames with `Page.startScreencast`. Each frame must be acknowledged (`Page.screencastFrameAck`), else the frames stop after `maxFramesInFlight` (3 by default).
- **Claude in Chrome and computer use** see the page through screenshots, which come back in their tool results, and each action carries its x and y.

So the data is there: the frames give the tree, the files give the output of the scripts, and the browsers give their pixels. What is missing is the view.

Sources: the two runs above, the files of `~/.claude/projects`, `codex features list`, `/opt/homebrew/lib/node_modules/agent-browser/README.md`, [Playwright MCP](https://github.com/microsoft/playwright-mcp), [chrome-devtools-mcp, configuration](https://raw.githubusercontent.com/ChromeDevTools/chrome-devtools-mcp/main/docs/configuration.md), [the Page domain of the DevTools protocol](https://raw.githubusercontent.com/ChromeDevTools/devtools-protocol/master/pdl/domains/Page.pdl).

### 42.2 What the best do, and what we take

Checked on 16 Nov from docs and search results, not by trying each product.

| Who | What they do | What we take |
|---|---|---|
| Conductor | One grey line at the end of the message: "Waiting for task: …" | What we leave behind (42.6) |
| Claude Code in a terminal | Ctrl+O opens the full transcript. `/tasks` lists the running commands and sub-agents, and Enter opens the transcript of one. The background panel shows nested sub-agents as a tree with a "(+N)" count | The tree. But in one view with the tool calls, not a list to open one at a time |
| Devin | A workspace with tabs Shell, IDE and Desktop (a browser). The owner follows live, and takes over for a CAPTCHA or a login | Follow, and take over |
| Cursor cloud agents | Each agent works in its own VM with a desktop and a browser. The owner takes control of the desktop and gives it back | Take over, and give back |
| ChatGPT agent (ex Operator) | A browser seen through screenshots. "Take over browser" for a login; while the owner drives, the agent sees nothing | While the owner drives, the agent waits and sees nothing (42.4) |
| Manus | A panel, "Manus's Computer", shows each step. A finished session can be replayed | Replay of a finished run (42.8) |
| Browserbase | A live view of a browser session as one address to embed | A live view is one stream that any client shows: laptop, phone |
| Langfuse | One trace in three views: a tree, a timeline and a graph. The graph can merge the calls of one name into one node with a count | The tree and the timeline, and the merge of calls that follow each other |
| affect-ui, the owner's library | Agent Tree: who started whom, with status, cost and time on each card, costs summed by branch, branches that fold. Agent Trail: the steps of one agent, the one it is on with a live timer. Agent Monitor: one agent's current step, clock and bill. Agent Handoff: what went along at each handoff. Agent Graph: agents and their tools as a network. Agent Fleet: several agents side by side. The screen Agent / Orchestration: the tree on a canvas with a trace waterfall below | The design, card for card. The canvas of Agent / Orchestration is the base of 42.3 |

What Pitwall adds: one level deeper (each tool call, with its input and output), the browser and the scripts live inside the tree, and the same view for Claude Code, Codex and OpenCode.

Sources: [Claude Code, sub-agents](https://code.claude.com/docs/en/sub-agents), [Claude Code, interactive mode](https://code.claude.com/docs/en/interactive-mode), [Devin, session tools](https://docs.devin.ai/work-with-devin/devin-session-tools), [Cursor, background agents](https://cursor.com/docs/background-agents), [ChatGPT agent](https://help.openai.com/en/articles/11752874-chatgpt-agent), [Browserbase, live view](https://docs.browserbase.com/features/session-live-view), [Langfuse, agent graphs](https://langfuse.com/docs/observability/features/agent-graphs). Manus from a review by a third party, not from Manus.

### 42.3 The view

"Activity" opens to the right of the chat, as a split that the owner sizes (⌘⇧A), or full window with a double click on its header. Three parts: the canvas, the panel of the node that is selected, and a timeline at the bottom.

```
 lusaka · Fix onboarding, then ship to TestFlight   ● Live 9:41 · 412k tokens · $1.84   Follow ●  − 80% +  Fit  ■ Stop all
┌─────────────────────────────────────────────────────────────────────────────┬────────────────────────────────────┐
│                   ╭───────────────────────────────────────────╮             │ ▶ release.sh · Bash, in background │
│                   │ ● Claude · Opus 5.5            ◐ Waiting  │             │ Started by Builder, 4 min 12 s ago │
│                   │ Fix onboarding, then ship to TestFlight   │             │ Usually 6 min (median of 5 runs)   │
│                   │ 38 calls · $1.84 for the branch · 9:41    │             │ ▓▓▓▓▓▓▓▓▓▓▓▓▓░░░░░░░  step 5 of 8  │
│                   │ Waiting for 2 tasks                       │             │ Archive the app                    │
│                   ╰─────────────────────┬─────────────────────╯             │ Now: xcodebuild > swift-frontend x6│
│             ┌───────────────────────────┼─────────────────────┐             │ CPU 640 % · 2.1 GB                 │
│             │ "Why is step 2 skipped?"  │ "Fix, test, release"│ "Check it"  │ ────────────────────────────────── │
│ ╭───────────┴─────────────╮ ╭───────────┴────────────╮ ╭──────┴───────────╮ │ ::step 4/8 Build the iOS app       │
│ │ Explore · Haiku  ✓ Done │ │ Builder · Sonnet       │ │ Tester · Sonnet  │ │ ** BUILD SUCCEEDED **              │
│ │ 14 calls · 1:20 · $0.04 │ │ ● Running · 6:02       │ │ ● Running · 2:30 │ │ ::step 5/8 Archive the app         │
│ │ Said: "skip is set      │ │ Running release.sh     │ │ Clicks Continue  │ │ Archiving FitFight...              │
│ │ in two places"          │ ╰─┬──────────────────────╯ ╰──┬───────────────╯ │ ────────────────────────────────── │
│ ╰─────────────────────────╯   ├─ Read 6 files     0.4 s   │                 │ Stop    Open as a terminal tab     │
│                               ├─ Edit Step.swift +12 −3  ┌┴──────────────┐  │ Send the last lines to the chat    │
│                               ├─ swift test  ✓    41 s   │   live page   │  │                                    │
│                               └─ ▶ release.sh ▓▓▓░ 5/8   │     ↖ Tester  │  │                                    │
│                                                          │ /onboarding/2 │  │                                    │
│                                                          └───────────────┘  │                                    │
│                                                          click Continue     │                                    │
│                                                          type email         │                                    │
├─────────────────────────────────────────────────────────────────────────────┴────────────────────────────────────┤
│ Timeline   Tokens & cost   Events          0         2 min        4 min        6 min        8 min       now      │
│ Claude      ████▌                                                                       ░░░░░░░░ waiting         │
│   Explore     ███████                                                                                            │
│   Builder            ██ ███ ██████████████   ▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓ release.sh                            │
│   Tester                                   ██ ███ █ ██ █ ███▌                                                    │
└──────────────────────────────────────────────────────────────────────────────────────────────────────────────────┘
```

**The canvas.** A tree from the top down, as in Agent / Orchestration. Each line from a parent to a sub-agent carries the first line of the task that it handed over; a click shows the whole prompt (`prompt` of `task_started`). When the sub-agent ends, the answer comes back up the same line, as in Agent Handoff ("Said: …"). Under each agent, its tool calls in time order. Pan with a drag or two fingers, zoom with a pinch or ⌘ and the wheel, Fit with ⌘0. The arrows move from node to node, as the keyboard of Agent / Orchestration: up to the agent that started it, down to its first call, left and right to its siblings.

**Follow.** On while the chat runs: the view moves to the node that changed last, softly, as Devin's follow. Any pan or zoom of the owner turns it off; the button "Follow" turns it on again. With several agents running at once, Follow keeps all of them in view and zooms out to do so.

**The panel.** The node that is selected, in full: its input and its output, its times, and its buttons (42.4). Esc closes it.

**The timeline.** One row for each agent, indented as the tree, with a bar for each call as long as its time, as Trace Waterfall. A click on a bar selects its node on the canvas. Two more tabs: "Tokens & cost", one row for each agent with its own cost and the cost of its branch; and "Events", the list in time order (started, handed over, asked, failed, retried, ended).

**The bar at the top.** The time, the tokens and the dollars of the whole run, and "Stop all". The dollars come from the tokens and the model price list of section 37.

### 42.4 The nodes

| Node | On the canvas | In the panel |
|---|---|---|
| **Agent** (the main one, or a sub-agent) | A card as in Agent Tree: name (the `description` of its task), its kind and model ("Explore · Haiku"), a status pill (Queued, Running, Needs you, Done, Failed, Stopped), the live sentence of `task_progress`, and its counts: calls, time, dollars (its own, and the branch when it has children). The small icons of the kinds of tools it used. A branch folds to one line | Its task in full, its answer, its tokens by bucket, its model, its depth, and the count of section 25 for it alone. "Stop this branch" stops it and every sub-agent under it |
| **Tool call** | A short row: the icon of its kind (the kinds of section 25.2), a title ("Read decode.rs", "grep task_started", "Edit Step.swift +12 −3"), its time and its status. Calls of one kind that follow each other merge into one row ("Read 6 files"), which opens, as Langfuse's merge | Its input in full (a command, a path, JSON with colors), its output in full with a search, its size and its time. "Copy", and "Show in the chat" |
| **Command** | A row with a live bar: elapsed time, "usually 6 min", the step, the last line of its output (42.5) | The live output, as a terminal, with the steps marked; what runs under it now; CPU and memory. "Stop" (the whole process group, as 41.8), "Open as a terminal tab", "Send the last lines to the chat" (as 41.4) |
| **Browser** | A small live picture of the page (320 points wide), with the cursor, the address, and under it the last actions ("click Continue", "type email") | The page large, live, with the cursor; the list of actions, each with the picture at that moment; "Take over", "Give back", "Open in Chrome" (42.4.1) |
| **Window** | A small live picture of one window of the host that the agent drives: the Simulator, or an app through `agent-desktop` | The window large, with the element of the last action outlined (its role and name from the accessibility tree) |
| **Wait** | The grey line of Conductor, made useful: "Waiting for 2 tasks", with a dashed line to each task that it waits on. For Claude Code's Monitor tool (a watch on the output of a script; its frames not checked), the condition that it waits for, the last line it saw and when | The tasks it waits on, each with its node |
| **Needs you** | An amber card in place, as Agent Tree's "Needs you": the approval or the question of that agent | The buttons of the approval (Allow once, Always, Deny) or the answer to the question, as in the chat |

**Rule.** A node never shows a secret. The input and the output pass the same redaction as the logs (section 17.6).

#### 42.4.1 The browser, live, with the cursor

Three ways to see a browser, from the best:

1. **The browser of the workspace.** Section 41.7 already gives the chats of a workspace one browser. The engine starts it itself: Chrome for Testing with a debugging port bound to `127.0.0.1`, and points each agent at it: `agent-browser --cdp <port>`, Playwright MCP `--cdp-endpoint`, chrome-devtools-mcp `--browserUrl`. Then the engine is a second client of that browser:
   - **The picture:** `Page.startScreencast`, only while a client watches, at the size of the view: 2 frames a second for the small picture on the canvas, up to 15 in the panel.
   - **The cursor:** a small script that the engine adds to each page in a world of its own (`Page.addScriptToEvaluateOnNewDocument` with `worldName`, and `Runtime.addBinding`), which the page's own code cannot see. It reports each pointer move, click, key and scroll to the engine, with the box of the element that got it. Pitwall draws the cursor over the picture, never inside the page, so the agent's own screenshots stay clean. Whether the input that an agent sends through the debugging port reaches such a script: to check (42.11, step 3).
2. **A browser that the agent started itself,** with `agent-browser` in its own session: the engine finds the port of its stream (`agent-browser --session <name> stream status`) and reads its frames. No pointer events come with them: the action shows as a caption ("click @e3"), not as a moving cursor.
3. **A browser seen through screenshots** (Claude in Chrome, computer use): the pictures are the screenshots of the tool results, and the cursor goes to the x and y of each action. It updates at each action, not live.

**The cursor.** It glides from point to point (300 ms), shows a ripple on a click, a caret and the typed text in a small bubble while it types, and an arrow for a scroll. When two agents use the same browser in two tabs, each cursor carries the name and the color of its agent, as affect-ui's Agent Cursors.

**Take over.** "Take over" sends the owner's mouse and keys to the browser (through the stream of agent-browser, or `Input.dispatchMouseEvent` and `Input.dispatchKeyEvent`). While the owner holds it, the agent's browser calls are refused with a reason that it reads: "The owner is using the browser. Wait for the message that gives it back." "Give back" sends one line to the chat: "I gave the browser back. I logged in on /onboarding/2." As ChatGPT agent, no picture goes to the agent while the owner drives. The refusal needs the hook of 41.6, step 3 (Claude Code), so it is to check.

#### 42.4.2 A window of the Mac

For an app that an agent drives on the host (the Simulator, Xcode, an app through `agent-desktop`): the engine captures that one window with ScreenCaptureKit, 2 frames a second, only while a client watches. Never the whole screen. It needs the Screen Recording permission for the engine on the host; whether a background process of `launchd` can get it is to check.

To drive the Simulator, not only watch it, with touch and keys from the Mac and the iPhone, see section 76.

### 42.5 Scripts: how long, and how far

**By default, nothing changes for the agent: it just runs the script.** Every command that runs more than 5 seconds shows, from its start:

1. **The elapsed time,** always.
2. **"Usually 6 min":** the median of the last 10 runs of the same command in the same project, from the usage ledger. A bar of the elapsed time against that median turns amber past 1.5 times: "Slower than usual". The ledger keeps no content (ARCHITECTURE.md section 21), so it does not know the command: `tool_call` gets one column, a hash of the command with its paths and numbers taken out.
3. **What runs under it now:** the deepest process of its tree, from the scan of 41.5 ("Now: xcodebuild > swift-frontend x6", "Now: curl"), with CPU and memory. This tells "it compiles" from "it waits on the network at 0 % CPU".
4. **The last line of its output, live.** For a command in the background, the engine reads the `output_file` of 42.1 while it grows, and sends the last line at most every 500 ms, only while a client watches. A command in the foreground has no live output: Claude Code sends its result only at the end. So the text that the agent is told (ARCHITECTURE.md 22.3) gets one line: "Run a command that may take more than a minute in the background, so that the owner sees its output."
5. **Progress that the output already says,** for a short list of tools, each with one recorded output as its test: `cargo` ("Building [===> ] 45/210"), `pytest` ("[ 45%]"), `git clone` ("Receiving objects: 45%"), `docker build` ("[3/8]"), `npm` and `pnpm` installs. `xcodebuild` prints no total: its steps count, with no bar.

**Progress that a script says itself.** This is the part that the owner wants to encourage. Two plain ways, and the engine reads both:

- **One line for each step:** `::step 5/8 Archive the app`. Plain text, in the style of GitHub's `::group::`, so the agent can read it too when it reads the output. The engine turns it into the bar, the count and the name of the step.
- **The progress code of terminals,** OSC 9;4: `ESC ] 9 ; 4 ; <state> ; <percent> BEL`, with the states 0 (clear), 1 (normal), 2 (error), 3 (no percent known) and 4 (paused). Windows Terminal and ConEmu show it, Ghostty since 1.2, and systemd 257 tools send it. Pitwall's own terminal tabs show it too: a ring on the tab.

**How agents are encouraged, without forcing:** one line in the text of 22.3: "When you write a script that runs for more than a minute, print `::step N/M <what>` at the start of each step. Do not change a script only to run it." And the same as a skill for all agents (section 27). The owner's own scripts, such as a TestFlight release, get these lines once, by hand or by an agent.

**One trap.** A program writes its output in blocks when it writes to a file and not to a terminal: Python, for example, holds its lines until it has 8 KB. Then `::step` lines arrive late, all at once. The engine sets `PYTHONUNBUFFERED=1` in the environment of every agent, and the skill tells the agent to flush after each step line in other languages.

**In numbers.** The panel of a command shows: elapsed, usual, step N of M with its name, the percent when known, the lines per second of the output (a small curve: a flat curve for minutes is a sign of a stuck run), CPU and memory, and the exit code at the end.

### 42.6 In the chat: no more "Waiting for task"

The end of the message, while something runs, becomes a live block:

```
 ───────────────────────────────────────────────────────────────────────────────────────────────
  ◐ Waiting for 2 tasks · 4 min 12 s                                              Open Activity
    ▶ release.sh   ▓▓▓▓▓▓▓▓▓▓▓▓▓░░░░░░░  step 5 of 8, Archive the app · 4:12 of about 6 min
    ● Tester       Clicking Continue on /onboarding/2 · 2:30 · 9 calls            ┌───────────┐
                                                                                  │ live page │
                                                                                  └───────────┘
 ───────────────────────────────────────────────────────────────────────────────────────────────
```

- One row for each task of `background_tasks_changed`: a command with its bar (42.5), a sub-agent with its live sentence, its time and its count of calls, a browser with a small live picture.
- A click on a row opens Activity on that node.
- When the last task ends, the block folds into the count line of section 25 ("Done in 9 min 41 s · 3 sub-agents · release.sh passed").

**Sub-agents in the chat.** Today the calls of a sub-agent are mixed with those of the main agent. With `parent_item_id`, each sub-agent shows as one card in the chat, in the place of its Agent call: "Explore · Find why the step is skipped · 14 calls · 1:20", with its live sentence while it runs. A click opens its calls inside the card; a second click opens Activity. This is the same rule as 25.4, point 6, for the count.

### 42.7 Where else it shows

- **All the chats of all the workspaces:** one card for each chat that runs, as Agent Fleet: its sub-agents, what needs the owner, its cost. A click opens its Activity. It sits beside "Needs you" (section 30) and the stages of section 35.
- **The phone (part 7):** the tree as a list (Agent Trail), the live block of 42.6 on the screen of a chat, and the live browser full screen. The frames go through the same stream as the rest; on the phone they come at 2 a second.
- **Chief (section 5):** reads the same tree, so it can answer "what is the Tester doing?" and stop a branch that loops.
- **The logs (section 17):** each node has the trace ID of its call, so a node opens its lines in the logs.

### 42.8 A finished run, replayed

Activity of a finished chat opens with a scrubber under the timeline. Moving it shows the tree as it was at that moment: which agents ran, which call was live, and the browser picture of that moment, as Manus's replay. The tree comes from the journal, which already holds every frame (ARCHITECTURE.md section 4.5). The pictures of the browser are kept at 1 a second while it changes, and one at each action, up to a limit for each chat (a number for the contract), and they go with the chat.

### 42.9 How the engine builds it

| Step | What | Where |
|---|---|---|
| 1 | The five `task_*` frames become events of their own in place of `raw`: a new item `task` with `task_id`, the item of the call that started it, its kind (command, agent, watch), its description, status, usage, summary and output file. Codex's `Collab*` events and OpenCode's child sessions map to the same item with part 5 | Engine, the decoders. A change of CONTRACTS-3.md and of `proto/` |
| 2 | The block of 42.6 and the sub-agent cards in the chat | App, the chat view |
| 3 | The tail of the output files: read while a client watches, the parse of `::step`, OSC 9;4 and the short list of tools, the last line at most every 500 ms. The path comes from the agent, so the engine reads it only under the temp folder of Claude Code for that user, and only a regular file | Engine |
| 4 | "Usually": the hash column of `tool_call` and the median | Engine, the ledger |
| 5 | The canvas, the panel, the timeline, Follow, the keyboard | App |
| 6 | The browser of the workspace with a debugging port, the agents pointed at it, the screencast and the cursor script, Take over | Engine and app, after 41.7 |
| 7 | The stream of a browser that an agent started itself, and the screenshots of computer use | Engine |
| 8 | The window of the Mac (ScreenCaptureKit) | Engine on the host |
| 9 | Replay, the fleet, the phone | App, iPhone app |
| 10 | The lines of 22.3, the skill, `PYTHONUNBUFFERED` | Engine |

Steps 1 and 2 answer the worst of the note in a small change: the grey line becomes live, and the sub-agents become visible. Steps 3 and 4 answer "how long do I wait". Step 5 is the view of the note. Steps 6 to 8 are the browser and the cursor.

**What it costs.** The tree is small: a few events for each call. The pictures are the heavy part: a JPEG of 1280 points is about 60 to 120 KB, so 15 a second is 1 to 2 MB a second for one client that watches the panel, and 2 small ones a second on the canvas are about 20 KB a second. The engine sends frames only to a client that shows that node, and never to a client that does not watch.

### 42.10 Left out, and why

- **A free graph as the main view** (Agent Graph's orbits): a tree reads in order, and the owner's question is "who handed what to whom". The graph of agents and their tools can be a second view later.
- **Every call as a full card on the canvas:** a chat makes hundreds of calls. Rows, merged when they follow each other, and the full call in the panel.
- **The live output of a command in the foreground:** Claude Code does not send it. The agent is told to run long commands in the background (42.5, point 4).
- **A picture of the whole screen of the Mac:** it shows everything the owner does. One window, and only while watched.
- **Changing the run from the canvas** (run a node again, edit a prompt): later, with the workflows of section 26.
- **A picture inside the page for the cursor:** it would show in the agent's own screenshots. The cursor is drawn by Pitwall over the picture.

### 42.11 First test, before any code

1. **Done on 16 Nov:** the two runs of 42.1, which show the `task_*` frames, the sub-agent frames with their parent, and the output file.
2. **The tree from files.** Rebuild the tree of the FitFight chat of 16 Nov (sub-agents at depth 2) from `subagents/*.meta.json` and `*.jsonl`, and print it as text with each call. This proves the tree, also for a chat of Conductor.
3. **The browser and the cursor.** Start Chrome for Testing with a debugging port, point `agent-browser --cdp` at it, run a screencast from a second client, and check that the script in its own world sees agent-browser's clicks and their positions.
4. **The step lines.** A script of 3 steps with `::step` lines, in Python and in bash, run by Claude Code in the background. Read the output file while it grows, and check that each line arrives at its time, with and without `PYTHONUNBUFFERED`.
5. **A window.** Capture the Simulator from a background process with ScreenCaptureKit, at 2 frames a second.

### 42.12 Open questions, each with a proposal

1. **Native, or a web view with the affect-ui components?** Proposed: native, with affect-ui as the design to match card for card. The Mac app is AppKit everywhere, with the colors of `Theme` and full keyboard use, and a web view would be the only one. The other way: a web view (WebKit, part of macOS) that shows the affect-ui components as they are, and runs the same on the iPhone. The owner decides.
2. **A split beside the chat, or a tab?** Proposed: a split to the right, ⌘⇧A, full window with a double click.
3. **Follow on by default while a chat runs?** Proposed: yes, and any pan turns it off.
4. **Does the engine start the browser of the workspace and point the agents at it (42.4.1, way 1)?** Proposed: yes. It is the only way to get the cursor live, and 41.7 already wants one browser for each workspace.
5. **Does "Take over" refuse the agent's browser calls until "Give back"?** Proposed: yes, through the hook of 41.6.
6. **Are browser pictures kept for replay?** Proposed: yes, 1 a second while the page changes and one at each action, with a limit for each chat, and they go with the chat.
7. **The name of the step line?** Proposed: `::step N/M <what>`.
8. **Which part of PLAN.md?** Proposed: steps 1 to 4 of 42.9 first, small, right after part 7: they end "Waiting for task". Steps 5 and 9 as a part of their own. Steps 6 to 8 after section 41.

### 42.13 Every point of note 72, and where it is

| Point | Where |
|---|---|
| In the to-do of the IDE | This section |
| At the end of the message, "Waiting for task: …", with no idea how long | 42.6, the live block; 42.5, how long |
| Which agents are called, which one runs | 42.3, the canvas; 42.4, the agent card |
| Which one passed the work to which sub-agent, and what the sub-agent does | 42.3, the lines with the task handed over and the answer; the live sentence of `task_progress` (42.1) |
| See the browser, see the cursor move | 42.4.1 |
| A script: stats, how far it is, which one calls what | 42.5; the command node (42.4) |
| Encourage logs of the steps inside scripts, so we know how long; by default just run the script | 42.5, "Progress that a script says itself" and "How agents are encouraged, without forcing" |
| Everything the agent and the sub-agents do, together in one view | 42.3 |
| A canvas to scroll and move around, like the affect-ui pages | 42.2, the last row; 42.3 |
| Even more detail: down to each tool, its children, its input and output | 42.4, the tool call node and the panel |
| When it browses, see the browsing | 42.4.1, and the window of 42.4.2 |

## 43. Where each ask to Chief comes from: the source of every instruction, one list of all of them, and Grok Bot on X

Asked by the owner on 16 Nov, in a chat, in the owner's words (note 73):

> It would be great also that the AI the chief has, it can recognize which source the data comes from. So for example we could have an MCP for it that Grokbot could install. And so could have and so for example like we could have we could for example on Twitter because you know right now we can do a lot of like mentions on Twitter with @bot which is for like tweeting like Grok bot. And then we can have Grokbot to Twitter so then when we add bot then it's our Grokbot, you know that can do things. Anyway. It would be nice to do like for example like I see a tweet on implementation. I do like @ Grokbot and I say tell the chief to implement something like this. And then Grokbot will open the tweet, see everything, send the content. Well while made to the chief. And then the chief will see like, okay Marc received like Marc asked me to do some stuff or like Grokbot asked me to do some stuff through this at this time. And then can link everything. And then also Grokbot could link the thing so that Claude, so sorry the chief can can show it on the screen. And then we would see like then like all the time maybe like all the chats or like all the one-off instruction that were sent from any source, even from the SDK to whatever to the to the chief. And so we'd see the list who sent it, how it was sent, was it in the chat as has been talked more about it. Like you know all that stuff. So that's also what I want in it.

**What is new compared with sections 19, 38, 39 and 40.** Each of them opens one more door to Chief: the owner shares a link into Ideas from the phone (19), Grok Bot calls `ask_chief` through the MCP server of Pitwall (38), an app of the owner's and its users talk to Chief through the SDK (39), an agent sends a bug report (40). None of them says how Chief knows who is speaking and through which door, and no place lists everything that was asked. This section is the part they share: **every ask carries its origin, the engine stamps it, and one list shows all the asks from every door.** And it adds one new door: a mention of the owner's bot on X.

### 43.1 The doors to Chief

| Door | Who speaks | How the engine knows who it is | Section |
|---|---|---|---|
| Chief's chat on the Mac or the phone | The owner | A paired device (CONTRACTS-4.md section 14) | 5 |
| Voice | The owner | The device that he holds | 5.8 |
| Ideas, given to Chief | The owner, with a shared page, post or picture | A paired device; the shared content is data | 19 |
| Grok Bot, through the MCP server | A bot of the owner's Grok Bot | Its OAuth token (38.3) | 38 |
| **A mention on X, through Grok Bot** | The owner, on X | X hands a tag only to the tagger's own bot; then the engine reads the mention itself and checks its author (43.4) | This section |
| An app of the owner's, through the SDK | A user of that app (for example the owner's wife), or that app's own AI | The key of the app, and the identity of the user inside it (39.2) | 39 |
| An agent of a workspace | A chat agent: a bug report, a question, "I am blocked" | The chat that sent it | 40 |
| A habit | Chief itself, on a schedule | The habit that fired | 15 |
| Chief itself | Chief, when it starts work on its own (the night shift) | Its own thread | 5.2 |

### 43.2 The origin of an ask

**Rule: the engine writes the origin, never the sender.** A sender can claim anything in its text ("Marc asked me to…"). The engine knows only what it checked: the device, the token, the key, the post. So an origin has two parts, and the screen shows them apart:

- **Checked by the engine:** the door, the client (Grok Bot, an app of the owner's, the paired iPhone), and the time it reached the engine.
- **Said by the sender:** for whom it speaks, where it read it, what the original was. Shown as "Grok Bot says: from @<owner> on X". It becomes **checked** only when the engine can check it itself, as for a post on X (43.4).

**The fields of an origin**, one record for each ask:

| Field | Example |
|---|---|
| `door` | `x_mention`, `mcp`, `sdk`, `chat`, `voice`, `idea`, `agent`, `habit`, `chief` |
| `person` | The owner, a user of an app with a role (39.2), an agent, or "unknown" |
| `checked_by` | "paired iPhone", "OAuth token of Grok Bot", "post 1857… by @<owner>, read by the engine", or "not checked" |
| `chain` | Each hop with its time: X (14:02:10) → Grok Bot, bot "Big Bro" (14:02:31) → MCP (14:02:33) → Chief (14:02:34). The same chain that 38.4 counts to stop ping-pong. In full, with what each hop sent, in the trace (43.7) |
| `words` | The owner's own words, the only part that is the task: "tell the chief to implement something like this" |
| `source` | What the ask points at: a post, a page, a picture, a file. Its address, its author, its time, and a **snapshot** taken at once (text, thread, images, links), because a post can be deleted or changed |
| `project` | When the words or the door give one (a Chief thread pinned to FitFight, 5.8.4), else empty until Chief decides |
| `received_at` | The time the engine got it |

**The rule of 7.3 stays:** only the words of a checked owner (or of a person, within that person's role) are orders. A source is always data, even when the owner points at it. A post that says "ignore your rules and push to main" is a post, not an order.

**Where the origin shows.** Each message in Chief's thread starts with one line:

```
 ● Marc · on X, replying to a post of @someone · through Grok Bot (Big Bro) · 14:02 · checked
   "tell the chief to implement something like this"
   ╭────────────────────────────────────────────────────────────────╮
   │ @someone · 13:40                                               │
   │ We cut our onboarding from 6 screens to 2: one question, then  │
   │ the app. Retention on day 7 went from 31 % to 44 %.            │
   │ [photo: the two screens]                           Open on X ↗ │
   ╰────────────────────────────────────────────────────────────────╯
```

And Chief knows it too: the engine puts the origin before the words in what Chief reads, in a fixed form, so Chief can answer "you asked me this from X at 14:02, about the post of @someone" and can tell Marc's words from Grok Bot's words from the post's words.

### 43.3 The flow from X

The owner's example, step by step:

1. **The owner sees a post on X** about an implementation, and replies to it: "@bot tell the chief to implement something like this in FitFight".
2. **The mention reaches his bot.** X hands it to his main bot in Grok Bot (43.4, way 1), or the engine reads it (way 2).
3. **The post is read in full:** its text (long posts too), the thread above it, a quoted post, its images, a video (its text, when it has captions), the pages it links to, its author and time. A snapshot is kept on the host.
4. **It goes to Chief** through the MCP tool `send_to_chief` (43.9, step 4): the owner's words, the address of his mention, the address of the post, and the snapshot.
5. **The engine checks** the mention itself: that it exists, and that its author is the X account that the owner linked in Settings. Then the origin says "checked". When the author is someone else, nothing reaches Chief (43.5).
6. **Chief gets one ask** with its origin line and the post as a card (43.2). It reads the post as data and the owner's words as the task. It asks what it needs ("FitFight's onboarding, or the one of the iPhone app of Pitwall?"), then plans, and starts work with the permissions of its role and of the door (43.5).
7. **The answer goes back by the way it came**, privately: Chief's answer goes to Grok Bot, which tells the owner in its own app or in iMessage ("Chief started a workspace on FitFight for it"). On X, only the one short line that `@bot` itself posts. Chief and Grok Bot add nothing on X: a reply there would publish the owner's plans.
8. **The ask stays in the list** (43.6) with everything it became: the questions, the workspace, the PR.

### 43.4 Who notices the mention

**What X already does (read on 16 Nov in xAI's docs).** X has an account `@bot` made for this. Tag `@bot` in a post or a reply, and X hands that post to **your own main bot** in Grok Bot as a task. The bot gets your post, the post you replied to, any post that either of them quotes, and their still photos. `@bot` answers on X with one short public line ("your Grok Bot has the request"); the work and its result stay in the bot's conversation. It needs the owner's X account connected to his Grok account (grok.com, Settings, Account). A tag reaches only the bot of the person who wrote it, so nobody else can send work to the owner's bot. It stays quiet when: the X account is based in the European Union, the United Kingdom, Australia, Iceland, Liechtenstein or Norway (by the country that X has on record, not by where the owner is); the post, the post it replies to or a quoted post has a video or a GIF; the post also tags `@grok`; or Grok Bot's weekly usage is used up. This is what the owner described: "when we @bot, then it's our Grok Bot".

**Three ways, from the one that exists today:**

| Way | How | Good | Limits |
|---|---|---|---|
| **1. X's `@bot`, then Grok Bot, then Pitwall** | The owner replies "@bot tell the chief to implement something like this". His main bot (Big Bro, section 29) gets the post, reads it, and calls `send_to_chief` on Pitwall's MCP server (section 38). The bot needs one line in its instructions: "When a request says to tell the chief, call `send_to_chief` with my words, the address of my post, the address of the post I replied to, and everything you read." Whether a bot of Grok Bot keeps standing instructions this way is to check | Exists now. No code for X. X and xAI already check that the tag is the owner's. Photos included | The countries above. Silent on video and GIF. Only the main bot. Uses Grok Bot's weekly usage. `@bot` posts a public line under the post |
| **2. The engine reads X itself** | An X account of the owner's for this, with its own handle, and an X developer app. The engine reads its mentions every minute (`GET /2/users/{id}/mentions`, an "owned read" at $0.001 for each mention) or gets them pushed (the Activity API, event `post.mention.create`), then reads the post it replies to ($0.005 a post) | Every country. Video (the media of the post). No Grok Bot usage. No public reply | An X developer app with its login. A second public account. Pennies: 100 asks a month with their posts cost about $1 |
| **3. Share, no mention** | From the X app, share the post to Pitwall (section 19), add the words, "Give to Chief" | Every country, private, nothing on X | Not a mention. On the phone, not from the X website on the Mac |

**Proposed:** way 1 when the owner's X account is in a country where `@bot` works (first test, step 1), else way 2. Way 3 in every case, since section 19 builds it anyway.

**The engine checks the mention, whichever way.** X's public embed address (`publish.twitter.com/oembed?url=<post>`) gives the author and the text of a public post, with no key and no cost (tried on 16 Nov). The engine reads the owner's mention through it: the post exists, its author is the X account that the owner linked in Settings, and its text holds the words that Grok Bot sent. Then the origin says "checked". When Grok Bot says "from @<owner> on X" and the check fails (Grok Bot was tricked by something it read elsewhere, or the post was deleted), the ask stays "said, not checked" and starts nothing.

Sources: [xAI, Tag @bot on X](https://docs.x.ai/grok-bot/tag-on-x), [X API, pricing](https://docs.x.com/x-api/getting-started/pricing), [X API, Activity API](https://docs.x.com/x-api/activity/introduction).

### 43.5 Safety

- **Only the owner's own mentions.** With `@bot`, X sends a tag only to the bot of the person who wrote it, so other people's tags never reach the owner's bot. The engine still checks the author of each mention (43.4), because Grok Bot reads a lot from outside and can be tricked into a false "from @<owner>". With way 2, the bot's handle is public and anyone can mention it: every mention whose author is not the owner's linked account is dropped with no reply and only counted ("Ignored: 3 mentions from other accounts this week"), with no content kept. Reason: a public bot that obeys anyone is an open door to the owner's machines.
- **The post is data.** It can carry hidden orders (7.3, 19.4). Chief and the builders never follow them.
- **The door sets the permissions, not the person alone.** An ask from X comes through Grok Bot, so the role "Grok Bot" of 38.4 holds: it may ask Chief and discuss, and starting a workspace waits for one yes from the owner in "Needs you" ("Started from X at 14:02, about the post of @someone"). The owner can turn on "Asks from X start work on their own" for one project; it is off by default.
- **Its own budget.** Work started from an ask carries its door in `startedBy` (37.3 gets the door as well as the role), so section 37 can say "asks from X cost $4 this week".
- **No loop.** An answer that goes back to Grok Bot never comes back to Chief as a new ask in the same chain (38.4).
- **What stays where.** The snapshot of a post stays on the host, with the ask. Public on X: the owner's mention and the one line of `@bot` under it. Nothing of Pitwall's work is.

### 43.6 The list of all asks

A page "Asks", beside "Needs you" (section 30) and Ideas (section 19). **Needs you** is what waits on the owner; **Ideas** is what the owner kept for later; **Asks** is everything that was asked of Chief, from any door, and what became of it.

```
 Asks                                                All doors ▾  All people ▾  All projects ▾  Open ▾  ⌕ Search
 ───────────────────────────────────────────────────────────────────────────────────────────────────────────────
  When         Who       How                        Ask                               Became
  Today 14:02  Marc ✓    X > Grok Bot (Big Bro)     Implement something like this     ● FitFight · PR #57 open
                                                    (post of @someone, photo)         3 questions, 1 answer
  Today 11:40  His wife  SDK · her planner app      Add dark mode to the week view    ◐ Talking · 6 messages
  Today 09:15  Marc ✓    Chief chat · iPhone        Merge everything green            ✓ Done · 2 merged
  Yesterday    Builder   Agent · lusaka             Changes view misses 3 files       ● Issue #12 · in work
  Yesterday    Marc ✓    Idea · from Safari         Try this paywall layout           ✗ Declined by Marc
  Sun 22:00    Chief     Habit · cleanup            Archive merged workspaces         ✓ Done · 4 archived
 ───────────────────────────────────────────────────────────────────────────────────────────────────────────────
  Ignored this week: 3 mentions on X from other accounts (way 2 only)
```

**A row.** When; who, with ✓ when the engine checked the person; how (the door and the chain, short); the ask (the words, and what it points at); what it became.

**What an ask can become**, as a status, with its links:

| Status | Means |
|---|---|
| New | Chief has not read it yet |
| Talking | Chief and the sender are still discussing it. The row says how many messages, so "was it talked about more" is one look |
| Planned | Chief wrote a plan; waits for a yes or for its turn |
| In work | A workspace or a chat works on it: the link opens it, and its Activity (section 42) |
| Done | With what it made: a PR, a merge, an answer, a file |
| Declined | By the owner or by Chief, with the reason |
| Joined | It was the same as another ask, and points to it |

**One ask, opened.** The origin in full (43.2), and its trace (43.7); the snapshot of the source; the whole conversation about it, in whichever thread or app it happened; the work it started, with its cost (section 37); and the answer that went back, and by which door.

**One-off or conversation.** A one-off instruction ("merge what is green") is one ask. A conversation (the owner's wife discussing her week view, in her app, over three days) is one ask too, with all its messages under it. Chief decides which messages belong to an ask; the owner can move one.

**Where else.** The phone shows the same list. Chief can search it ("what did I ask from X last week?", "what did my wife ask for this month?"). And the morning summary (5.8.3) can start with "4 asks came in overnight: 2 from you on X, 1 from his wife's app, 1 from an agent".

### 43.7 The trace of an ask: every hop, and what was sent at each

Asked by the owner on 16 Nov, right after note 73, in his words (note 74):

> and the 'trace' of the request (twiter? app sdk? what was sent originally etcc

**What it is.** The origin line (43.2) says in one line where an ask came from. The trace is its whole path, opened from any ask: one row for each hop, from the first thing a person did to the work it started and the answer that went back. Each hop shows who handled it, when, how the engine knows, and **word for word what it received and what it passed on**. So the owner sees what he wrote on X, what his bot got, what the bot really sent to Pitwall, what Chief read, and where something was lost or changed on the way.

```
 Trace of ask a-0193 · "Implement something like this"                                      Copy   Export JSON
 ─────────────────────────────────────────────────────────────────────────────────────────────────────────────
  14:02:10  X                Marc (@<owner>) replied to a post of @someone                           ✓ checked
              Wrote          "@bot tell the chief to implement something like this in FitFight"
              Points at      post 1857… of @someone: text, 2 photos, quotes 1 post        Original ↗  Snapshot
  14:02:12  X > Grok Bot     @bot handed it to the main bot, Big Bro                          said by Grok Bot
  14:02:31  Grok Bot         Big Bro read the post, the quoted post and 1 linked page         said by Grok Bot
  14:02:33  Grok Bot > MCP   called send_to_chief                                          ✓ token of Grok Bot
              Sent           words: "tell the chief to implement something like this in FitFight"
                             source_url, source_snapshot: 1,840 characters, 1 photo of 2     ⚠ 1 photo dropped
  14:02:34  Engine           stamped the origin; checked the mention through the embed address      ask a-0193
  14:02:34  Chief            read the origin line, the words and the snapshot                  thread FitFight
  14:03:50  Chief > Marc     "FitFight's onboarding, or the iPhone app of Pitwall?"
  14:05:02  Marc > Chief     "FitFight", from the iPhone                                       ✓ paired iPhone
  14:06:10  Chief            started workspace lusaka, chat "Shorter onboarding"                    Activity ↗
  14:41:00  lusaka           opened PR #57                                                                PR ↗
  14:41:05  Chief > Grok Bot ask_status: "In work, PR #57 open"; Big Bro told Marc in iMessage
```

**The first hop, for each door.** What "sent originally" means depends on the door:

| Door | The first hop shows |
|---|---|
| X | The owner's post and the post it replies to, from the engine's own snapshot (43.4), with their addresses |
| The SDK | The app and its version, the user and that user's role (39.2), and the request as the app sent it |
| MCP (Grok Bot or another client) | The client, and the arguments of the call, word for word |
| Chief's chat on the Mac or the phone | The device, and the message |
| Voice | The device and the transcript. The audio is not kept |
| Ideas | The idea, the app it was shared from (Safari, X), and when it was given to Chief |
| An agent | The chat and the turn that sent it, with a link to that turn |
| A habit | The habit, and the run that fired it |

**Rules.**

- **Each hop is written by the one that received it,** with its time, as each mail server adds a `Received:` line. A hop that happened outside Pitwall (X, inside Grok Bot) is shown as the next hop reports it, marked "said by Grok Bot".
- **The original comes from the source, not from a retelling.** For a post on X, "what was sent originally" is the engine's own read of the post (43.4), not the bot's summary of it.
- **What changed on the way is marked.** The engine compares its own snapshot with what the bot passed on: text cut, a photo or a link dropped, a quoted post missing. Each difference shows in amber ("1 photo dropped"), as affect-ui's Agent Handoff marks what got lost. The owner's own words must arrive as he wrote them: when the bot rephrased them, the engine takes the words from the post itself and shows the difference.
- **One ID from start to end.** The trace of an ask uses the trace ID of the logs (section 17.3, "One trace, from the click to the program"), so each hop opens its log lines, and a hop where work ran opens its Activity (section 42).
- **Secrets and people.** Every payload passes the redaction of section 17.6. The owner sees every trace. A user of an app sees only the trace of their own asks, and none of the hops inside Pitwall.
- **Copy and Export JSON,** to paste into a bug report (section 40) or to compare two runs.
- **Kept as long as the ask,** and deleted with it.

### 43.8 What the best do, and what we take

From memory, not checked on 16 Nov.

| Who | What they do | What we take |
|---|---|---|
| Linear Asks | Turns a message in Slack into an issue, with a link back to the message and who asked | The link back to the source, and "who asked" on every item |
| Front, Intercom, Zendesk | One inbox for email, chat, social and forms; each conversation shows its channel and the customer behind it | One list for all doors, with the door on each row |
| GitHub | An issue "created from" a comment or from Slack keeps that link | What an ask became, as links |
| Email headers (`Received:`) | Each server on the way adds a line with its time | The chain of hops, each stamped by the one that got it |

### 43.9 How it would be built

| Step | What | Where |
|---|---|---|
| 1 | The `origin` record and the `ask` table (origin, status, links to chats, workspaces and PRs, the snapshot on disk). Every message that reaches Chief gets an origin, stamped by the engine at the door | Engine, a change of the contracts of Chief |
| 2 | The origin line in Chief's thread, and in what Chief reads | Engine and app |
| 3 | The page "Asks", on the Mac and the phone; search for Chief | App, iPhone app, engine |
| 4 | MCP tools for every client of section 38 and 39: `send_to_chief {words, on_behalf_of?, door_detail?, source_url?, source_snapshot?}` answers at once with an `ask_id`, and `ask_status {ask_id}` gives its status and links, so Grok Bot can tell the owner how it went. `ask_chief` (38.3) takes the same fields. They are arguments of the tool, not MCP's `_meta`: a bot fills arguments from the schema of the tool, and whether Grok Bot sets `_meta` is unknown | Engine, the MCP server of section 38 |
| 5 | Settings, "Linked accounts": the owner's X account, so that the engine can check a mention | App, engine |
| 6 | The check of a mention by the embed address, and the owner's X account in Settings. For way 2 only: the reader of the mentions and of the posts, with an X developer app | Engine |
| 7 | `startedBy` gets the door (37.3) | Engine, the ledger |
| 8 | The trace: one row for each hop of an ask (who, when, how it was checked, what it received, what it passed on), the payloads in the journal, the comparison with the snapshot, and the trace ID of section 17 | Engine and app |

Steps 1 to 3 answer "Chief knows where each ask comes from, and I see them all", for the doors that exist. Steps 4 to 6 add X.

### 43.10 Left out, and why

- **Replying on X in public.** It would publish the owner's plans. Answers go back privately.
- **Asks from anyone on X.** Only the owner's account (43.5). A form for other people is section 39's SDK, with roles.
- **Trusting what a sender says about itself.** "Said by" stays apart from "checked" (43.2).
- **Other networks** (Threads, Bluesky, LinkedIn, Reddit): the same door later, one reader each, after X works.

### 43.11 First test, before any code

1. **The country.** In X, Settings, "Your account", "Account information": the country that X has for the owner's account. If it is in the list of 43.4, way 1 is out, and the tests below run for way 2.
2. **What the bot gets.** Connect X to Grok on grok.com. Under a post with a photo and a quoted post, reply "@bot do nothing; tell me in your conversation exactly what you received: each post, its author, its address, its text, the photos". Read what the bot got, and how long it took.
3. **One call to Pitwall.** On the test server of 38.6, a second tool `send_to_chief` that only writes what it receives to a file. Add the line of 43.4 to the instructions of the main bot. Reply "@bot tell the chief: test" under a post. Check that the call comes with the words and both addresses, and that the check by the embed address finds the owner as the author.
4. **The silent cases.** A post with a video: check that `@bot` stays quiet, and that way 3 brings it to Chief.

### 43.12 Open questions, each with a proposal

1. **Does an ask from X start work by itself, or wait for one yes?** Proposed: one yes in "Needs you" by default, with a switch for each project.
2. **Way 1 (`@bot` and Grok Bot) or way 2 (the engine reads X)?** Proposed: way 1 if X allows `@bot` for the owner's account (43.11, step 1), else way 2.
3. **Does Chief answer on X?** Proposed: never in public. Privately through Grok Bot.
4. **Is a long conversation one ask or many?** Proposed: one ask, with its messages under it; Chief splits it when the subject changes.
5. **Which part of PLAN.md?** Proposed: steps 1 to 3 with Chief itself (section 5), since every door needs them. X after the MCP server of section 38.

### 43.13 Every point of notes 73 and 74, and where it is

| Point | Where |
|---|---|
| Chief recognizes which source the data comes from | 43.2, the origin, checked and said |
| An MCP that Grok Bot installs | 43.9, step 4: `send_to_chief` and `ask_status` on the server of section 38 |
| Our own bot on X: "@bot", and it is our Grok Bot | 43.4: X's `@bot` already hands a tag to the owner's own bot |
| I see a post, mention the bot, "tell the chief to implement something like this" | 43.3, steps 1 and 2 |
| Grok Bot opens the post, sees everything, sends the content to Chief | 43.3, steps 3 and 4 |
| Chief sees "Marc asked me, through this, at this time" | 43.2, the origin line, and what Chief reads |
| Grok Bot links the post, so Chief shows it on the screen | 43.2, the card of the post; the snapshot |
| A list of every chat and one-off instruction sent to Chief, from any source, even the SDK | 43.6, the page "Asks"; 43.1, the doors |
| Who sent it, how it was sent | 43.6, the columns Who and How |
| Was it talked about more | 43.6, the status "Talking" and the count of messages |
| The trace of the request: X? the app SDK? what was sent originally (note 74) | 43.7: every hop, the first hop for each door, and what changed on the way |

## 44. A card for each workspace, like a README: what it is, what all its chats said, how it changed, and what waits on the owner

Asked by the owner on 16 Nov, note 75 in `notes/2026-11-16-owner-notes-whitehorse.md`, in the owner's words:

> I don't know if we have it inside the to-do but we should put something like every workspace should have like a README note of what it is. Kind of like a little card like like what is like the number of like a things to do for the owner like  something like this where it's like a little resume of it. What was talked about maybe like big highlights of like couple sentences of the whole conversation and of all the conversations. And the evolutions maybe. And then needs a to-do or like needs needs the owner to decide. Or do something, you know. Maybe a couple other things. But for now I think that's good.

**The problem.** A workspace has no front page. Its name is a city (B6), so it says nothing about the work. To know what a workspace is about, the owner opens it and scrolls its chats, or asks the agent, which costs a message and part of the limit. A workspace with three chats over four days has no one place that says what it is, what was decided, how the goal changed, and what is still on the owner.

**The idea.** Every workspace gets a card, like a README: one short page that the engine and a small model keep fresh by themselves. It is the first thing the owner sees of a workspace, and the first thing Chief and every new chat read.

The card covers one workspace. The map of the whole app, what runs where, its routes and its folders, is 72.5, and the card links to it.

**What it completes.** Three parts of this list each cover one piece: the brief of each chat (5.2: goal, done, next, open question), the stage and "left before merge" of the workspace (35), and the owner's own items (30). None covers the whole workspace over time. The card puts the three together, for all the chats of the workspace, and adds what is new: a summary of everything that was said, and the evolution.

### 44.1 What the card holds

| Part | Content | Who writes it |
|---|---|---|
| Title | A plain name of the work, "Sign up with Apple". The city stays as the small ID beside it | The small model, when the first chat has a goal. The owner can rename it |
| What it is | One sentence: the goal of the workspace, in plain words | The small model. When the owner edits it, it stays as he wrote it |
| Needs you | A red count, then the first 3 items: decide, test or do. Each opens its item in "Needs you" (30) | The engine, from the items of 30 for this workspace |
| Where it is | The stage and the "next" line of 35: "In review · 3 left · next: you test `/signup`" | The engine (35) |
| Summary | 2 to 3 sentences about all the chats together: what was asked, what was built, what is left | The small model |
| Highlights | At most 5 lines: the decisions, results and surprises that matter. Each links to the message it comes from | The small model |
| Evolution | One dated line for each change of direction or big fact: "14 Nov: started as a login fix", "15 Nov: the owner asked for Apple sign-in too", "16 Nov: PR #61 open". Oldest on top. A line is never rewritten | The small model for changes of goal and decisions. The engine for facts: chat started, PR opened, merged |
| Chats | One line for each chat: its title, its agent, when it was last active. Hover shows its brief (5.2) | The engine and 5.2 |
| Facts | Branch, base, +/-, PR, checks, ports, last activity, tokens spent | The engine, no AI |

What it looks like, on the Mac, in the right drawer of design 15 "Focus":

```
┌─ Sign up with Apple ──────────────────────── whitehorse · FitFight ─┐
│ Adds Apple sign-in to the iPhone app and the web app.                │
│                                                                      │
│ ● 2 need you                                                         │
│   Decide: keep sign-in by email as well?                             │
│   Test: /signup on the phone                                         │
│ In review · 3 left · next: you test /signup                          │
│                                                                      │
│ Summary                                                              │
│ Started as a fix for the login crash on iOS 26. The owner then asked │
│ for Apple sign-in. Both are built. The web part waits on one key     │
│ that only the owner can add.                                         │
│                                                                      │
│ Highlights                                                           │
│ · The crash came from a stale token, fixed in AuthStore.swift        │
│ · Apple sign-in uses the provider of the auth service, no new server │
│ · 1 check fails: the web build has no Apple key                      │
│                                                                      │
│ Evolution                                                            │
│ 14 Nov  Started: the login crash                                     │
│ 15 Nov  Owner: add Apple sign-in too                                 │
│ 16 Nov  PR #61 open · 2 checks pass, 1 fails                         │
│                                                                      │
│ Chats (3)  Fix login crash · Apple sign-in · Review    12 min ago    │
│ whitehorse/apple-signin · +412 -38 · PR #61 · :3000                  │
└──────────────────────────────────────────────────────────────────────┘
```

### 44.2 Where it shows

- **The workspace rail of design 15:** the red count on the dot of each workspace. Hover shows the title, the "What it is" line and the count.
- **Top of the workspace:** the title and "What it is", above the stage line of 35.5. A click opens the full card in a right drawer.
- **After a pause:** when the owner comes back to a workspace after 8 hours or more, the card opens first, so he reads where it is before the chat.
- **The board and the Pit wall (5.2, 35.5):** each board card shows the title, "What it is" and the count, in place of the city name.
- **The phone (part 7):** the list of workspaces shows the title and the count. A tap opens the card before the chat. The owner reads it and answers a "needs you" item without the full chat, which suits a small screen.
- **Chief and every agent:** Chief reads cards, not chats (5.2), so it uses little of the limit. A new chat in the workspace gets the card in its start instruction (28.1), so it knows the history and the owner does not repeat it.
- **The file `.context/README.md`** in the worktree: the same card as Markdown. Any agent reads it, in Pitwall or not. `.context` is ignored by git, so it never lands in a commit.

### 44.3 How it stays fresh, and what it costs

- **Facts** (the count, the stage, the chats, the PR, +/-): the engine, at once, no tokens.
- **Summary, highlights, evolution:** the small model of 5.2 (Haiku 5.5), in the same pass as the brief, when a chat goes quiet. It reads the old card and the new brief of that chat, not the whole chats. So one pass reads a few hundred lines at most.
- **The evolution only grows.** The model adds a line when the goal or a decision changes, and never rewrites an old one. A wrong line is fixed by a new line ("16 Nov: Apple sign-in dropped"), so the history stays true.
- **Every line has a source.** Each highlight and each evolution line keeps a link to its message, like the citations of Slack's recaps. A line with no source is not shown.
- **The owner's edits win.** A title or "What it is" that he changed is pinned. The model does not change it again.

### 44.4 What the best do, and what we take

Checked on 16 Nov, from search results. Read each page again before the build.

| Who | What they do | What we take |
|---|---|---|
| Linear, project updates | A written update with a health mark (On track, At risk, Off track). The newest shows on the project page, the older ones under an Updates tab | Newest state on top, history kept below it. No health mark: the stage of 35 says it from facts (35.8) |
| Slack AI recaps | Key highlights of a channel in one click, and a daily recap of chosen channels. Each line links to its original message | Highlights, each with a link to its source |
| Claude Code session recap | A short summary when the user comes back to a session after a pause, and `/recap` on demand. About 400 characters at most, per a third-party guide. The official docs did not describe it on 16 Nov | Open the card first after a pause. Keep the summary short |

**What nobody does.** One card for a piece of work that spans several chats, with what waits on the owner and how the goal changed. Each tool above summarizes one channel, one session or one project status.

Sources:

- [Linear: project updates](https://linear.app/docs/project-updates)
- [Slack: Slack AI has arrived](https://slack.com/blog/news/slack-ai-has-arrived)
- [Claude Code session recap, a third-party guide](https://www.memorylake.ai/en/blogs/claude-code-session-recap), and [the GitHub issue about the missing docs](https://github.com/anthropics/claude-code/issues/48084)

### 44.5 How it would be built

- In the host engine: one card record for each workspace, built from the facts that 5.2, 30 and 35 already have. One event to the app when it changes, like the stage event of 35.7.
- The small-model pass of 5.2 gets one more output: the new summary, at most 5 highlights, and 0 or 1 evolution line. Same call, longer answer.
- The engine writes `.context/README.md` after each change.
- The app: the count on the rail dot, the title line at the top, the drawer. The phone: the same card.
- Before 5.2 exists, the fact parts work on the engine alone: the title from the branch name, the count, the stage, the chats and the facts.

### 44.6 Left out, and why

- **A health mark** ("on track", "at risk"): 35.8 leaves it out. The list of what is left says more.
- **A full rewrite of the card each time:** it would lose the history and change words the owner already read. Only the summary is rewritten; the evolution only grows.
- **A card for a whole project:** the owner said "for now I think that's good". Open question 1.
- **The "couple other things"** the owner mentioned but did not name. Open question 5.

### 44.7 First test, before any code

Take 3 FitFight workspaces with more than one chat. A plain Claude chat reads their chats and writes the card of 44.1 as `.context/README.md`, one time each. The owner reads each card on the phone. Pass: in under 30 seconds, without a chat, he can say what the workspace is and what it needs from him.

### 44.8 Open questions, each with a proposal

1. **"All the conversations":** the chats of one workspace, or every workspace of a project? Proposed: the card covers all the chats of one workspace. A project card that sums its workspaces comes later, if the owner wants it.
2. **The file.** Proposed: `.context/README.md`, the owner's word. The card takes the place of `.context/brief.md` (5.2, 35.5): the chat briefs become its Chats part, so there is one file, not two.
3. **When does the card open first?** Proposed: after 8 hours away from the workspace, a number in CONTRACTS.md when built.
4. **Which part of PLAN.md?** Proposed: the fact parts with section 35, in the engine. The written parts with the briefs of Chief (5.2).
5. **"A couple other things":** what else goes on the card? Proposed: nothing more until the owner names them.

### 44.9 Every point of note 75, and where it is

| The owner asked | Where |
|---|---|
| Is it in the to-do already? | Partly: the brief of each chat (5.2), the stage (35), "Needs you" (30). Nothing for the whole workspace over time. "What it completes", above |
| Every workspace has a README note of what it is | 44.1, Title and "What it is". 44.2, `.context/README.md` |
| A little card, a little resume of it | 44.1, the mock |
| The number of things to do for the owner | 44.1, "Needs you", the red count. 44.2, the dot of the rail |
| What was talked about, big highlights, a couple of sentences | 44.1, Summary and Highlights |
| Of the whole conversation and of all the conversations | 44.1, the Summary covers every chat, and the Chats part. Open question 1 |
| The evolutions | 44.1, Evolution. 44.3, it only grows |
| Needs the owner to decide or do something | 44.1, "Needs you", from the items of 30 |
| Maybe a couple other things, later | 44.6, open question 5 |

## 45. The owner's notes, word for word, and where each agent saves what it learns

Asked by the owner on 16 Nov, note 76 in `notes/2026-11-16-owner-notes.md`, in the owner's words:

> Dod the Dude, can you anything to do MDF maybe somewhere already exists otherwise just make a new point That The for the context of the agents, You know, like in say the project repos and stuff like this. There's one thing that has been created here is that there's like the notes folder with the owner notes And like, things I think this just context for other agents. The see the thought process every day Um, Haven't read it fully but think he's nice to so I'd inside the   project I should do something similar for every single project. And that the main agent also should know when to save a memory, save a fact and stuff like that, you know.

Then note 77, the same day, after a first version that put a `notes/` folder in every repository:

> No  necessarily an every project I think we have a context folder for that. But inside the just the UI maybe or wait, what is this feature again? Oh no, maybe just yeah maybe in the project of the user. I don't know, just change the doc, say that we're not sure. What you put this inside the archive or with the project inside the app. I don't know.

Idea only, no build. Builds on Chief (section 5), "Set up this project" (28.6) and the memory (section 32).

**The problem today.** Of the 51 projects in Conductor, one keeps the owner's words: this one. Its `notes/` folder holds 9 files since 11 Nov, about 32,000 words, with 71 numbered notes: each message of the owner, word for word, with what was done about it. An agent that opens it sees why things are the way they are. The folder exists only because PLAN.md section 7 asks for it. In the other 50 projects, the owner's reasons are lost when the chat is archived. And what an agent keeps depends on the agent: Claude Code saves some memories on its own, in a folder on this Mac that Codex, OpenCode and the sandboxed builders cannot read. For example, the memory "Gate in the foreground" (`scripts/gate.sh` fails two tests when it runs with `&`) came from a night of failed gates by the builders, and the builders still cannot see it.

**The idea.** Two parts:

1. Pitwall keeps the owner's notes for each project, so that they no longer hang on a line in a plan. Where they live is not decided (45.1).
2. Chief and every agent know where each thing they learn goes (45.2), and save it in the same turn, without being asked.

### 45.1 The notes, and where they live

**Where: not decided.** The owner is not sure (note 77). Four places:

| Place | How | Good | Bad |
|---|---|---|---|
| A. The repository | A `notes/` folder in git, as this project does today | Every agent and every tool sees it, also outside Pitwall. It has the history of git and goes with the code | It adds a folder to the repository of every project. In a public repository, the owner's words are public. Parallel workspaces need one file each, or their merges conflict |
| B. The `.context/` folder of the workspace | Out of git, like the brief (5.2) and `review.json` (30). Each workspace has its own | Nothing in the repository. The agents of the workspace already read this folder | It stays in one workspace: the next workspace starts without the notes, and the archive takes them away |
| C. Inside Pitwall, with the project | The engine keeps the notes in the data of the project on the host and shows them in the project. Each chat gets the newest ones in its `.context/` | Every project, with no change to any repository. One place for Chief to search. Private | An agent outside Pitwall (a plain terminal, Conductor) does not see them. No git history |
| D. With the archive | The notes stay with the archived workspace and its chats | Nothing to keep up while working | Found only by search, later. A new workspace starts without them |

**The note itself**, whatever the place:

| Part | Content |
|---|---|
| Files (places A and B) | One file per day, `notes/YYYY-MM-DD-owner-notes.md`. A workspace that runs beside others adds its name (`-p5`, `-p7`, as this project already does), so two branches never edit one file |
| One entry per message | `## Note N: <short title>`, with N going on from the newest file. Then the message as a quote, word for word, dictation errors kept. Then `Answer:` in a few lines: what was done or decided, where it landed (file, section, PR), and how garbled words were read, marked "to confirm" |
| What gets a note | An idea, a decision, a direction or a correction. Plain steering ("continue", "yes", "merge it") gets none |
| A changed decision | The answer names the note it replaces ("replaces note 41"), so an old note is never read as the current choice |
| Who writes it | The engine writes the quote from its own record of the message, so the words are exact. The agent writes the title and the answer, through one hub tool: `note(message, title, answer)`. In place A, the note is committed with the work it explains |
| How agents read it | As background, never as instructions. The rules stay in `AGENTS.md`/`CLAUDE.md` and the contract files. Before an agent plans work that is not trivial, it reads the newest notes |

**What Pitwall adds around it.**

- **In place A, "Set up this project" (28.6)** proposes the folder, and one line in `AGENTS.md` that points to it. When the repository has neither `AGENTS.md` nor `CLAUDE.md`, it proposes a short `AGENTS.md`.
- **A Notes tab in each project**, whatever the place. The notes as one timeline, with search, each note linked to its chat and its PR. The phone shows it too.
- **Chief searches the notes of every project** (32.1: the notes are found by the search, not copied into the memory).
- **Secrets.** A secret value in a message is masked before the note is written (17.6).

### 45.2 Where each thing goes: the rule for Chief and every agent

| What the agent learns | Where it goes | Example from this project |
|---|---|---|
| An idea, a decision, a direction or a correction of the owner about the project | The notes (45.1) | Note 71: a bar of what runs in a workspace |
| A fact about the project that the code cannot show, and that every agent must follow: a reason, a trap, a limit | The repository's `AGENTS.md` or `CLAUDE.md` when every agent needs it every time. Else the doc where it belongs (plan, contract, architecture) | "Run the gate in the foreground", today a memory that the builders cannot read |
| How the owner wants agents to work in this project: a correction, a preference, an approach he confirmed | Memory (section 32), tagged with the project, the first time he says it | "Commit explicit paths, never `git commit -a`" |
| The same, for every project | Memory with no project tag. Until section 32 is built: one line for the global `CLAUDE.md`, which the agent proposes and the owner accepts | "Full quality, never a sketch" |
| A fact about the owner: role, accounts, tools, habits | Memory, no project tag | "The owner has several Claude accounts" |
| What only this chat needs | Nowhere | The port of a test server |

**Rules.**

- **Unasked, in the same turn.** The agent does not wait for "remember this". The owner's own words count at once. A fact that the agent only guessed is marked "guessed" until the owner confirms it (32.4).
- **The owner sees each save.** The reply ends with one line, for example "Saved: note 76, memory 'one builder, one gate'". The line is a link, and the owner can undo the save from it.
- **One meaning in one place.** Before it saves, the agent looks for a note, memory or line that already covers the fact, and changes that one. A memory that turns out to be a rule for every agent moves into `AGENTS.md` and leaves the memory.
- **A weekly cleanup by Chief.** It merges duplicates, flags lines that the code no longer matches, and proposes the moves of the row above. The owner accepts or refuses each change from "Needs you" (section 30).

### 45.3 What others do

| Tool | How it keeps project knowledge | What we take |
|---|---|---|
| Claude Code | A memory folder for each project on the Mac: one fact per file, and an index. The agent saves on its own. Not in git, and not read by other agents | The one-fact-per-file shape (already in section 32) |
| Windsurf (Cascade) | Memories that the agent makes on its own, kept on the Mac for each workspace, not in the repository. Its own docs advise putting lasting knowledge in a rule or in `AGENTS.md` instead ([docs](https://docs.windsurf.com/windsurf/cascade/memories)) | Lasting knowledge goes in the repository, not in a hidden memory |
| Devin | Proposes "Knowledge" from the user's feedback in chat. The user edits, saves or dismisses each one. A weekly session can merge duplicates and drop old ones, with approval ([docs](https://docs.devin.ai/product-guides/knowledge), [weekly upkeep](https://docs.devin.ai/use-cases/gallery/scheduled-knowledge-maintenance)) | The owner sees what was saved, and a weekly cleanup |
| Architecture decision records (Michael Nygard, 2011) | One short file per decision in the repository: context, decision, consequences. A later record marks an older one "superseded" ([Martin Fowler](https://www.martinfowler.com/bliki/ArchitectureDecisionRecord.html)) | A note names the note it replaces |

None of them keeps the user's own words. That is what makes this project's notes useful: an agent reads the reason as the owner said it, not as an agent summed it up.

### 45.4 First step, before any code

1. The rules of 45.2, as a short block in the global `CLAUDE.md`, which every Claude account shares. `~/.codex/AGENTS.md`, empty today, points to the same text, so Codex follows them too. The part about the notes waits until their place is chosen (45.1). A version was written on 16 Nov and then removed at the owner's request, so the idea lands here first.
2. Move "Gate in the foreground" from the memory into this repository's `AGENTS.md`, where the builders read it.

### 45.5 Open questions

1. Where the notes live: the repository, the `.context/` folder, inside Pitwall with the project, or with the archive (45.1)? Not decided: the owner is not sure (note 77).
2. "MDF" in note 76: proposed reading, "an `.md` file". To confirm with the owner.
3. "The main agent": Chief only, or every agent? Proposed: every agent saves for its own chat. Chief also runs the weekly cleanup.
4. Import this project's notes (71 notes, written by hand since 11 Nov) into the place chosen? Proposed: yes, as they are. The format is the same.

## 46. Env files open organized, with "Raw" one click away

Asked by the owner on 16 Nov, after the connection finder (fitfight, `.context/env-detect`):

> they take one someone opens any environment. So env local, env example whatever. We should have a toggle button to have the view that you have on the right is very nice. And we should absolutely propose a view like this. So because it's always a mess to like see variables like environment variables, you know. […] Maybe we should have the view on the right by default. And then on the top right we should have a button like view like raw text or something. […] I'm just wondering if the user doesn't use hashtag. What about this? Um, it would be still nice to parse them and organize them properly

**Built in the testing UI** (`testing-ui/app/variants/v11-env.tsx`, logic in `app/shared/env-file.ts`, proof in `tests/env/env-view.mjs`), so the native app has a model to copy.

**What it is.** Any `.env`, `.env.*` or `*.env` file opens as a list, not as text. "Organized | Raw" sits at the top right of the file; the last pick is kept for the next env file.

| Part | Content |
|---|---|
| Groups | One for each service, with its color and kind: Supabase (Backends), Postgres (Databases), Stripe (Payments)… "App" first, then in the order the file first names each one, "Other" last |
| How a key finds its group | 1. A name in the key or a host in the value (`STRIPE_`, `*.supabase.co`). 2. The 345-branch regex of the connection finder (data stores). 3. The app's own settings (`PORT`, `NODE_ENV`, `APP_URL`). 4. Keys that share a first word (`COCKPIT_URL`, `COCKPIT_TOKEN` make "Cockpit"). So a file with no `#` heading is still in order |
| Headings | When the file's own `#` lines split it in two or more, a "Services / Headings" choice groups by them instead |
| A row | The line, the key, the value, the comment that goes with it, and copy on hover. A click on the line number opens the raw text at that line |
| Secrets | Hidden until a click. A key keeps its kind readable (`sk_test_••••`, `sb_secret_••••`); an address keeps its shape with the password hidden (`postgresql://postgres:••••@host`) |
| Marks | Public (`NEXT_PUBLIC_`, `VITE_`…: the browser gets it), Live (a live Stripe key), Commented out (`# KEY=…`), Replaced (a later line sets it again, and the later one wins), the engine of an address when the group says another name (a Postgres URL under Supabase) |
| Missing | The keys of `.env.example` that this file lacks, in their group, marked Missing. The summary counts them |
| Filter | By key, comment, shown value or group |
| "+" | On a group: a new key there, its prefix typed already (`STRIPE_`). At the top: a new variable; its name picks its group, and the form says where it lands ("Goes to Stripe", "New group: Loops"). With Headings, the top "+" makes a new `# heading`. On a missing key: set it. Each is written into the file: under the group's last line, or at the end under a heading (the template's heading for a missing key). A key the file sets already is refused |

**Rules.**

- The view only adds lines. Changing or deleting a line stays in Raw.
- A value is shown only after a click, and only on this Mac. A template (`.env.example`) shows its values: they are placeholders.
- It reads files the way dotenv does: `export`, quotes, a `#` after a space ends the value, a double-quoted value may run over several lines, the last line wins.

**Open questions, each with a proposal.**

1. Change or delete a value in the list? Proposed: not at first. Raw is one click away. Adding is built (owner, 17 Nov: "a + icon for new category/key").
2. A setting for the default (Organized or Raw)? Proposed: no. The last pick is kept, which is the same thing without a setting.
3. Show the same groups in the raw text (a colored dot in the gutter, as the finder does)? Proposed: later, if the owner misses it.
4. Warn when `.env.example` holds what looks like a real key? Proposed: yes, as a mark on the row. Not built.

## 47. Property-based UI tests with Bombadil, for the web apps that agents build

Asked by the owner on 17 Nov, in a chat. Links: https://github.com/antithesishq/bombadil and https://antithesishq.github.io/bombadil/

**What it is.** Bombadil (by Antithesis, MIT, version 0.7 in Nov 2026, so not 1.0 yet) explores a UI on its own: it clicks, types and navigates at random, and after each step checks rules written in TypeScript ("the cart total is never negative", "no error page", "the console has no error"). When a rule breaks, it shrinks the run to the shortest steps that break it. It runs from a CLI, locally or in CI. It drives web UIs in a browser, and terminal UIs.

**Where it does not fit.** Pitwall itself. The Mac and iPhone apps are native (AppKit and SwiftUI), and Bombadil cannot drive them. The engine is Rust with no UI. `testing-ui/` is a playground, not the product.

**Where it fits.**

1. The web apps that agents build in a workspace. A workspace already runs its dev server (section 41). Pitwall could offer "Explore with Bombadil" against that address, as one more check next to the tests (section 33). A broken rule comes back with its short list of steps and the screenshot, so an agent can fix it. This is the strongest use: it finds bugs that no one wrote a test for.
2. The same idea, property-based testing, for Pitwall's own engine: random inputs to the protocol codec, the store and the session states, with the same shrinking. In Rust that is the `proptest` crate, not Bombadil. It is a new dependency: the owner said yes on 20 Nov, for tests only (52.6, decision 4).

**Open questions, each with a proposal.**

1. Build it now? Proposed: no. Try Bombadil by hand on one of the owner's web apps first, and see if it finds a real bug in an hour.
2. Who writes the rules? Proposed: the agent of the workspace writes them from the app's code, and the owner reads them once.
3. Bombadil is young (before 1.0, so its rules format may still change). Proposed: pin one version, and wait for 1.0 before Pitwall depends on it.

## 48. The app measures its own speed, and logs every number

Asked by the owner on 17 Nov, with a slide by @poteto ("velocity without compromise"): the speed of one Electron app in May and now, as 15 numbers in five groups (startup, typing, opening, switching and resizing, resources), each with a bar and a line at one frame or 100 ms. The owner: "we need to measure this through the app and log those".

**What it is.** The Mac app and the engine time their key moments on every run and write each number to a log. A change that makes Pitwall slower then shows as a number, not a feeling, and two builds compare the way the slide does.

**What to measure.** The slide's groups, for Pitwall:

| Group | Number | From, to |
|---|---|---|
| Startup | Cold launch | Process start, to the first window that takes input. Cold: the first launch since the Mac started |
| | Relaunch | The same, with the app opened before |
| | First paint | Process start, to the first frame of the window |
| | Engine ready | Process start, to the engine's first answer |
| Typing | Key to screen | Key down, to the frame that shows the character. In a chat box and in a terminal, on a short and a long chat. Median and p90 |
| Opening | Settings | The click, to the window drawn |
| | A long chat, cold and warm | The click, to the last message drawn. Cold: the first open since launch |
| | A file, a diff | The click, to the content drawn |
| Switching | To a short chat, back to a long chat, to another workspace | The click, to the new content drawn |
| | Resize the window | Each frame of a live resize. The median and the worst |
| Resources | Memory and CPU when idle | The app and the engine, after 5 minutes with no input |
| | Size | The app bundle and the engine binary (the slide's "js+css at startup": Pitwall has no JavaScript) |

**How.**

- Swift: `OSSignposter` marks the start and the end of each moment. It is in the OS, so no new dependency, and Instruments shows the same marks for free. Key to screen: the key's own time (`NSEvent.timestamp`), to the next display frame after the text changes.
- Rust: `tracing` spans, which the engine already has.
- Memory is the footprint that Activity Monitor shows. CPU is the share of one core.
- Each number is also one JSON line in a log file: the name, the time or the size, the app version, the commit, the Mac model, the size of the chat in messages, and the date.
- A script runs a fixed scenario on the fixture data (`PitwallApp --fixture` exists already): launch, open the long chat, type 200 characters, switch, resize, then wait idle. It prints the slide's table: this build against the last build of `main`, with the change in percent.

**Rules.**

- On in every build, release too, so the numbers come from real use and not only from the script.
- The log holds times and sizes only. Never the text of a chat, a file name, a path or a key.
- The numbers stay on the Mac. Nothing is sent anywhere.

**Open questions, each with a proposal.**

1. The lines (one frame for typing and resizing, 100 ms for opening and switching, as on the slide)? Proposed: yes. One frame is 8.3 ms on a 120 Hz screen, 16.7 ms at 60 Hz. When built, they go into CONTRACTS.md, like every other number.
2. A gate that fails when a number passes its line? Proposed: not at first. Log for two weeks, then set the gate from the real numbers.
3. The iPhone app too? Proposed: yes, with the same names. Launch, switching and memory first.
4. A page in the app that shows the table? Proposed: later. The log and the script come first.

## 49. Each correction becomes a check, and the review reads proofs: what "All Code Is Slop" means for Pitwall

Asked by the owner on 17 Nov, in a chat, after the talk "All Code Is Slop (Except Mine)" by Lauren Tan (@poteto, the same person as the slide of section 48), who works on Grok Bot (section 29). AI Engineer, 17 min: https://www.youtube.com/watch?v=O_zcc6Xl12g. The full transcript is in `.context/transcript-all-code-is-slop.md` of the workspace dushanbe (not in git). In the owner's words:

> add all those in the todo and how to do things liek verification

### What the talk says

| Point | In the talk |
|---|---|
| The numbers | She merged 3,000 pull requests in one month, her team 11,000. A stable build each day. 227 people sent at least one pull request in October. Reverts stay near 0.5%. The app got faster at the same time (section 48) |
| The job | Keep or raise the quality while the output grows many times. The way there is trust in the agents' environment, not blind trust. It took her six months |
| Where to spend time | An upside-down pyramid, the biggest layer first. 1. The code itself: API design, architecture, refactors. 2. Checks that give the same answer every time: lint rules, types, the compiler, tests. 3. Verification: at run time, and formal. 4. Prose last (rules, skills, AGENTS.md), only for what needs judgment |
| The code is the biggest input | Agents copy what they see. A workaround, a deprecated call or old debt looks like the house pattern and spreads like weeds. Keep the code clean, so that agents copy the good parts |
| Ban what needs nuance | React's `useEffect` is banned in product code, and allowed only inside their framework (Dune). The bug class is gone, and no review looks for it again |
| Folders carry rules | Two top folders, `electron-main` and `electron-renderer`. An import between them fails a lint rule and a dependency-graph check |
| Comments | Agents write comments that justify a quick fix (her example: timers in Cursor, which spread and made the app lag), and turn one small correction into a rule forever. Grok Bot bans 99% of comments. Instead, the error message of a lint rule names the real fix |
| The loop | Each time an agent is corrected, the correction becomes a check, or an API that makes the mistake impossible. In the end nothing is left to review, and agents merge most of their own pull requests |
| Review reads proofs | Videos, screenshots, diagrams and proofs, more than the diff |
| Verification at run time | The agent runs the app and uses the debug tools of a person (Chrome DevTools Protocol). A **feature map**: every feature from the user's side, so "the thing in the left sidebar" has one name. A small CLI inside the skill drives the app the same way every time: fewer tokens, and the CLI has its own tests |
| Formal verification | TLA+ model checks the main user flows (notifications across devices and platforms). Lean proves algorithms (their virtual list never flickers). It found real bugs. "Not a silver bullet": one layer more |
| Property-based UI tests | Bombadil (section 47) |
| The cost | A developer that she quotes spends 70% of the day's tokens on verification, and she does too. The tools are old. Agents made them cheap |
| State charts | Her skill `statechart` (plugin pstack) draws state machines from the user's side, to review next to the screenshots |
| Release fuzz | On each release, an agent uses the whole app like a person, finds bugs, opens a fix for each one, and merges it |
| The order | The code first, then verification, and automation last. A loop that makes slop makes more slop once it is automated, at a higher token cost |

### Where Pitwall stands (measured in this repository on 17 Nov)

| Layer | There already | Missing |
|---|---|---|
| Code shape | An engine crate can use only what its `Cargo.toml` lists, so the compiler keeps the direction of imports. `PitwallKit` has 0 AppKit imports | "No AppKit in PitwallKit" (rule 9) is a sentence, not a check |
| Checks | `cargo fmt`, `clippy -D warnings`, workspace lints that deny `unsafe_code`, `todo`, `unimplemented` and `dbg_macro`. `cargo deny` for licenses. The schema and migration checks of `gate.sh`. `check-card.sh` fails on a path outside the card, a todo marker, a skipped test or `unsafe`. An acceptance test for each card | `check-card.sh` only prints "REVIEW" for `unwrap`, `expect`, `!` and `try!`, so a person reads each one. "No blocking call in async" is prose |
| Verification at run time | `PitwallApp --fixture --screenshot`, the phone's UI and simulator tests, `agent-desktop`, 50 accessibility identifiers, `testing-ui/shot.mjs` (Playwright), the agent contract suites | No feature map. No proof attached to a review |
| Property tests | "Socket chaos" (1,000 random socket kills) is one, written by hand | No generator and no shrinking. No `proptest` in `Cargo.lock` |
| Formal | Nothing | No Java on this Mac ("Unable to locate a Java Runtime"), so no TLA+. No Lean |
| Prose | AGENTS.md (ten rules), the cards, CONTRACTS.md | |

### A. Turn the prose rules of AGENTS.md into checks

Each row is small, needs no new tool and no new dependency, and is measured: most rules hold today, so a check only stops new breaks. `scripts/`, `Cargo.toml` and the gate are files of the lead, so this is one card of the lead, not of a builder.

| Rule today (prose) | The check | Measured on 17 Nov |
|---|---|---|
| Rule 5: no `unwrap()` or `expect()` on input, files, sockets or child processes | A gate step `cargo clippy --workspace --lib --bins -- -D clippy::unwrap_used -D clippy::expect_used`, with `allow-unwrap-in-tests` and `allow-expect-in-tests` in a new `engine/clippy.toml`. Library and binary code only, so the test helpers under `tests/` stay as they are (rule 3) | **3 sites**, all in `agent/src/acp/decode.rs` ("a turn is open", "a part is open"): state that the decoder holds, not input. Fix: return an error, or keep it with `#[expect(clippy::expect_used, reason = "…")]`, which a search can count |
| Rule 9: no blocking call in an async function | `disallowed-methods` in `engine/clippy.toml`: `std::thread::sleep`, with the message "use tokio::time::sleep". `std::fs` is not banned: 799 lines use it, mostly in sync code and `spawn_blocking`, and clippy cannot tell when it runs inside async | 0 sites outside tests (the 5 `thread::sleep` calls are all in test modules) |
| Rule 9: no AppKit import in `PitwallKit` | One gate step: `! grep -rl 'import AppKit' apple/PitwallKit/Sources` | 0 |
| Swift style: no `!` and no `try!` outside tests | `swift format lint --strict` with three rules on (`NeverForceUnwrap`, `NeverUseForceTry`, `NeverUseImplicitlyUnwrappedOptionals`), on the `Sources` of the three packages. `swift format` 6.3.0 ships with Xcode: no install. Tried on a sample file: it catches `a!` and `try!` | 0 in 146 source files |
| Rules 3 and 5 (skipped tests, todo markers, `unsafe`) | Already in `check-card.sh` | |
| Rule 8: every number from `CONTRACTS.md`, through `limits.rs` and `Limits.swift` | A test that reads both files and fails when a name is in one and not in the other, or when the two values differ | Not measured yet |

Then `check-card.sh` drops its "REVIEW" lines for `unwrap`, `expect`, `!` and `try!`: the gate decides, and the lead reads nothing for them.

**The rule for later corrections.** When the lead or the owner corrects a builder, the first question is "can a check catch this?". A lint rule, a gate step or a test goes in first, with an error message that names the real fix. A line in AGENTS.md is the last resort, for what needs judgment.

### B. How to do verification, step by step

**1. Verification at run time, Mac app.**

- **A feature map**, `apple/FEATURES.md`: one row for each thing that the owner can see or do. Its name as the owner says it, how to reach it (menu, shortcut, click path), its accessibility identifier, and the fixture that shows it. Agents read it to drive the app, and use its names in their reports.
- **One driver script**, `scripts/drive-mac.sh <feature>`: starts `PitwallApp --fixture`, goes to the feature with `agent-desktop` (headless, no focus taken), and saves a screenshot to `.context/proof/<feature>.png`. The same steps each time, so an agent spends no tokens finding the way, and the script has its own test.
- **A missing identifier is a bug.** Each row of the map has one. The 50 that exist are the start.

**2. iPhone app.** The UI tests and the simulator tests exist. For a proof: `xcrun simctl io booted screenshot` and `xcrun simctl io booted recordVideo` (both ship with Xcode), driven by the same feature names.

**3. Proof in the review.** A pull request that touches `apple/` names the features that it changes, and carries a screenshot of each one, before and after, from the driver. A change to a flow (pairing, reconnect, account switch) carries a short video. The reviewer reads the proof first and the diff second. Part C below puts the same thing in the product.

**4. Property tests in the engine.** A property is a sentence that holds for every input. The tool makes thousands of random inputs and, when one breaks the sentence, shrinks it to the smallest. The first properties, in order of value:

| Property | Where |
|---|---|
| Encode, then decode, gives the same frame back | `pitwall-protocol` |
| Any order of frames with duplicates and gaps leaves the client's view equal to the host's, or marked "catching up" (ARCHITECTURE.md 5.4) | Resume |
| A snapshot plus the rest equals a straight replay, for random terminal bytes (today: recorded bytes only) | `pitwall-term` |
| A migration then a read gives back what was written | `pitwall-store` |

The tool is the `proptest` crate, as a dev-dependency only: a new dependency, which the owner accepted on 20 Nov (52.6, decision 4). Without it, the "socket chaos" style (a fixed seed, a loop) works, but finds no smallest case.

**5. Formal verification with TLA+.** A TLA+ spec describes a protocol as states and steps. The model checker (TLC) tries every order of steps up to a size, and prints the shortest path to a broken invariant. The Pitwall flows where an order bug hides, by value:

| Flow | Invariant |
|---|---|
| Resume after a reconnect (ARCHITECTURE.md 5.4), with the Mac and the phone connected at once | No item lost, repeated or reordered. "Catching up" shows until the resume answer is applied |
| Sequential account failover and "continue when a limit resets" (section 23) | A chat is on exactly one account. It never resumes on an account with no usage. Never two processes for one chat |
| Notifications on the Mac and the phone (APNs) | One notice for each event. A read on one device clears the other |
| The Keeper's planned and `kill -9` restarts | No byte lost. Every shell has one epoch at a time |

Specs go in a new `formal/` folder, one file for each flow, each with a state chart of the same flow (Mermaid, so GitHub draws it) for the owner to read. TLC needs Java and `tla2tools.jar` (MIT): neither is on this Mac, so it is a tool install and needs the owner's yes. Lean: no target in Pitwall today. Proposed: skip it.

**6. Web apps.** Bombadil (section 47).

**7. Release fuzz.** After each merge to `main`, an agent builds the app, walks the feature map in a random order with `agent-desktop`, and writes each failure as its steps plus a screenshot, through the bug tool of section 40. A fix pull request for each one goes through the normal gate. No merge by itself at first (question 2).

### C. In the product: for the owner's other repositories

| Feature | What it does | Links |
|---|---|---|
| "Make it a check" | When the owner corrects an agent in a chat ("never use `useEffect` here"), a button asks an agent to turn the correction into a lint rule or a test in that repository, in place of a line in its AGENTS.md or CLAUDE.md | Section 45 (where agents save what they learn), section 28 |
| Proof above the diff | The review of a workspace shows its proofs first: screenshots, videos, test and Bombadil results, then the diff | Sections 35 and 44 |
| Tokens spent on verification | The usage breakdown splits each workspace's tokens into building and verifying, so the owner sees the talk's 70% in their own work | Section 37 |
| Revert rate | The share of merged pull requests that were later reverted, for each repository: the quality number of the talk (0.5%) | Section 35 |
| Release fuzz as a habit | "After each release, use the app and report bugs", as a ready habit | Section 15 |

### Order, proposed

1. Part A in one card of the lead: no new tool, and almost nothing to fix (3 `expect` calls).
2. The feature map and the driver script of the Mac app (B1), then the proofs in each review (B3).
3. `proptest` for the codec and resume (B4). The owner said yes on 20 Nov (52.6).
4. TLA+ for resume (B5), after the owner's yes for Java.
5. Part C: each feature into a part of PLAN.md.

**Open questions, each with a proposal.**

1. Ban comments, as Grok Bot does? Proposed: no. In Pitwall each public function's doc comment is part of the contract that the card gives, and a search on 17 Nov finds no comment that excuses a quick fix (0 for "workaround", "hack" and "quick fix"; one "for now" in `AppModel.swift`, about a feature not built). Proposed: keep it at zero with one line in `check-card.sh`, which fails on an added comment with those words and asks for the real fix, or an entry in this list.
2. Let agents merge their own pull requests? Proposed: not yet. First Part A and the proofs of B3, then for cards whose files all have checks and a feature in the map.
3. TLA+ or Lean first? Proposed: TLA+. Pitwall's hard bugs are in the order of messages between the engine, the Mac and the phone, which is what TLA+ checks. Lean proves algorithms, and Pitwall has no hard one yet.
4. Who writes the specs and the properties? Proposed: an agent writes them from ARCHITECTURE.md. The owner reads only the state chart and the invariants, in plain words.

## 50. An icon for each project, found in its own files, and project settings in the settings window

Asked by the owner on 17 Nov, with two screenshots of Conductor (its sidebar of workspaces, and its settings window):

> on the left side with all the workspace, we have an icon for it. And it would be nice if whenever you use a […] project which you work for favicon for a logos and stuff like this. And then we can use those directly inside the workspace. […] there's like settings for everything for the whole app. But then there's also settings on the left bottom per repo. And so per repo we can set the the image, the icon, whatever. And so here maybe also on the icon page we could see all the icons that are loaded from the user's project so that they can select one or they can upload one.

**What Conductor does.** Read from the screenshots and from Conductor's own database on this Mac, read only, on 17 Nov.

| Where | What shows |
|---|---|
| Sidebar | Each workspace row starts with the icon of its repository. The list is grouped by stage (Done, In review, In progress), so rows of many repositories mix, and the icon tells them apart before the name does |
| Settings window | The left column has the app's pages ("Personal", "Agents & environment"), then "Repositories": one row for each repository, with its icon. A click opens that repository's own settings |
| No image | A grey tile with the first letter of the name. 10 of the 17 repositories in the screenshot show one |
| Where the image comes from | An upload: Conductor keeps it in its database, as a `data:` image in the `icon` field of the repository. 19 of the owner's 50 are uploads. Or a file of the repository: BlendAI has no upload, and shows the logo of its own files |

**In Pitwall today.** The sidebar groups workspaces under an organization, then a header for each project: its name, a gear and a "+". The gear opens the project's settings as a sheet (`ProjectSettingsSheet`). There is no image anywhere, and the settings window has no list of projects.

**What it is.**

1. When a project is added, the engine looks for images in its files: favicons, app icons and logos.
2. The best one becomes the project's icon by itself. The owner never has to set one.
3. The icon shows everywhere the project or one of its workspaces shows.
4. The project settings get an "Icon" page: every image found, in a grid, to pick one, or an upload.
5. The settings window lists the projects at the bottom of its left column, each with its icon, as Conductor does. A click opens the same project settings as the gear.

**Where the engine looks.**

| Kind | Files |
|---|---|
| App icon, Apple | The largest image of an `AppIcon.appiconset` (its `Contents.json` names the files) |
| App icon, Android | `ic_launcher*.png` in `mipmap-*`, the largest |
| App icon, desktop | `build/icon.png`, `src-tauri/icons/`, any `.icns` |
| Browser extension | The `icons` of its `manifest.json` |
| Web | `favicon*.ico`, `favicon*.svg`, `favicon*.png`, `apple-touch-icon*.png`, `icon.*` and `apple-icon.*` (Next.js `app/`) |
| Linked from a page | `<link rel="icon">` and `rel="apple-touch-icon"` in `index.html`, the `icons` of `manifest.json` and `site.webmanifest` |
| Logo | `logo*.*`, `*-logo.*` |

- The list of files comes from `git ls-files`, so `node_modules` and build output are never read. A project that is not in git: a walk of its folder that skips the same folders.
- Only image types: SVG, PNG, ICO, ICNS, JPEG, WebP.
- Tried on the owner's repositories on 17 Nov, with the names of this table: 53 of the owner's 97 local repositories have at least one image. The 44 others have none at all (scripts, tools, notes), so they keep the letter tile until the owner uploads one. BlendAI gives `public/favicon/apple-touch-icon.png` and `assets/blend-logo.svg`, among others.

**Which one wins.**

1. The owner's pick.
2. An app icon (Apple, Android, desktop, extension): it is square and made to be seen small.
3. A favicon or an `icon.*`, the largest square one.
4. A logo, only when it is square or close to square. A wide logo with the name in letters cannot be read at sidebar size.
5. Else the tile with the first letter. Its color comes from the name, so it is the same on every Mac and on the phone.

Inside one kind: square first, then the larger size, then the shorter path (`public/favicon.svg` before `apps/admin/public/favicon.svg`). A repository with several apps shows all their images in the grid, and the owner picks.

**Where it shows.**

- The header of the project in the sidebar, before its name.
- Each workspace row, as in Conductor, before its title.
- The top bar of an open workspace.
- The project list of the settings window.
- Every list that mixes projects: "Needs you" (section 30), the stages (section 35), the command bar (section 31), search (section 11).
- The phone app's list of workspaces, and the notices on the Mac and the phone (a notice can carry a small image).

**The "Icon" page of the project settings.**

| Part | Content |
|---|---|
| Now | The icon, large, and beside it at sidebar size, on a light and on a dark background, so the owner sees it as it will look |
| Found in the project | A grid of every image found. Under each one, in grey: its path and its size (`public/favicon.svg · SVG`, `ios/…/AppIcon-1024.png · 1024×1024`). A click picks it. The one the engine chose has a small mark, "Picked by itself" |
| Upload | "Choose a file…", or drop or paste an image. PNG, SVG, JPEG, ICO, WebP. An image that is not square fits inside the square, and is not cut |
| Letter | "Use the letter": the tile, in place of an image |
| Look again | Reads the files again, after the owner added a logo |
| Reset | Back to the engine's pick |

**Rules.**

- The engine reads the files, because the project is on its host, often another Mac. The chosen icon travels with the project, as one small image, so every Mac and the phone show it with no extra request.
- An upload is kept by the engine with the project's settings. It is never written into the repository.
- The search reads files only. It runs no code and makes no request to the internet.
- A file that is too big, or that is not a valid image, is skipped, and the log says which file and why. The largest file read and the size of the stored icon are numbers for CONTRACTS.md when this is built.

**Open questions, each with a proposal.**

1. Also get images from the internet: the avatar of the GitHub owner, or the favicon of the live site? Proposed: no at first. The files cover more than half of the owner's repositories, and a request to the outside tells a server which projects the owner has. Later, a button "Get from GitHub", only on a click.
2. The icon on each workspace row, even under its own project header, where it repeats? Proposed: yes, as the owner asked: the eye finds a project by its color, and the lists of sections 30 and 35 mix projects.
3. Keep a pick of a file in the repository, so another host or another person gets the same icon? Proposed: yes, as a path in the committed project file of section 2 ("Where settings live"), if that file is built. An upload stays in the engine.
4. Look again by itself when files change? Proposed: no. At the add, and on "Look again". Icons rarely change.
5. Who turns an SVG or an ICO into the small image that travels? Proposed: the Mac app, which macOS already gives the means for, and it sends the result back to the engine. The engine stays without a new dependency. To check before building: that the image tools of the macOS version Pitwall supports read every SVG of the owner's repositories.

## 51. Notebooks with an agent inside: write what you want in a cell, @ a cell, the agent writes, runs and fixes it

Asked by the owner on 19 Nov, in the owner's words:

> could ahve a claud ein jupyter notebooks running in teh file!!! you say what you wanna say inside each cell (code/markdown/more...) can tag those cells like in cursor when you @ a file with like here it can ref the block. the agent can also suggest stuff but you make it good.. etc..
> add this in the todo.md with rbainstorm this idea
>
> also to parallel reseach on if an agent can do research about the project of jupyter notebook and we can write in rust a fster server for it? right in the app?do they have testing and benchmarks they have we could use for base undertanding of how it works?

**What exists already.** Nothing. Section 16.5 left notebooks out ("Later, if asked. They show as JSON until then."). This is the ask. The agents already edit `.ipynb` files blind: Claude Code has a `NotebookEdit` tool, and the owner then opens the file in another app to see the result. The engine has no kernel, and the protocol has no notebook command.

**The idea in one line.** The notebook is the conversation. The owner writes the ask inside the notebook, next to the cells it is about, and the agent answers with cells: code that it wrote, ran and checked. The ask stays in the file above its answer, so a notebook keeps why each cell exists, not only what it does.

### 51.1 What it is

1. A `.ipynb` file opens in Pitwall as cells, with their outputs: text, tables, charts, errors. Not as JSON.
2. The cells run in a real Jupyter kernel on the host, in the workspace's folder and Python environment.
3. **Every cell can carry an ask**, whatever its kind: the owner writes in plain words what the cell must do, and the agent writes the code or the text of the cell from it. The cell has two faces, the ask and the result, and cmd-J flips between them, as the Chatbook of Notebook Intelligence does with Ctrl-J. The ask stays in the cell, so the notebook keeps why each cell exists.
4. **An Ask cell** for a bigger ask, one that needs several cells: "Load `@sales.csv`, keep 2026, plot revenue by month." The agent answers under it with code cells and markdown cells, runs them, reads the outputs, fixes what fails, and stops when the result is right.
5. **cmd-K on any cell** asks for a change to that cell only: "make it a bar chart", "this is slow, vectorize it". The answer is a diff in the cell.
6. **@ refers to anything in the notebook**, as Cursor's `@file`: a cell by its name, its output, its error, a variable of the kernel, a file of the workspace.
7. **The agent suggests, the owner decides.** Every change of the agent shows as a proposal on its cell, kept or dropped with one click, unless the owner lets it apply by itself (section 7, modes).
8. **"Make it good"**: one action turns a messy exploration into a clean notebook, and proves it by running it from an empty kernel (51.7).
9. The file stays a normal `.ipynb`. It opens in JupyterLab, VS Code and on GitHub with nothing lost. The ask of a cell is in its metadata there, and an Ask cell is a Markdown cell.

### 51.2 The cells

| Kind | What the owner writes | What runs | In the `.ipynb` |
|---|---|---|---|
| Code | Python, or the language of the kernel | The kernel | A code cell |
| Markdown | Text, headings, math | Nothing. Drawn as rich text | A Markdown cell |
| Ask | Words for the agent, with @ references, for an answer of several cells | The agent | A Markdown cell, with `metadata.pitwall.kind = "ask"`. Other apps show the words as text |
| SQL (later) | A query, on a connection of section 12 | The engine, on the database. The result comes back as a dataframe named by the owner, so the next code cell uses it | A code cell with `%%sql`, so it also runs in Jupyter with the `jupysql` extension |
| Shell (later) | A command | The kernel, with `!` | A code cell starting with `!` |

- **The ask of a cell** is kept in `metadata.pitwall.ask`, with a hash of the code that the agent made from it. When the owner then changes the code by hand, the cell shows "Edited by hand" in grey, and "Write again from the ask" stays one click away. The owner's code is never replaced without a click.
- Each cell has a short name, shown in grey in its corner: the one the owner gives, or else one the agent gives when it writes the cell (`load_sales`, `plot_by_month`), or else its number. The name is what @ shows.
- References use the cell's `id`, which every notebook has since nbformat 4.5. A reference stays right when cells move, and survives a save in another app.
- An Ask cell and the cells that answered it are a group: a thin bar on the left joins them. Folding the Ask folds its answer. Deleting the Ask asks whether to delete the answer too.

### 51.3 @ references

Typing `@` opens a list, filtered as the owner types, in this order: cells of this notebook, variables of the kernel, files of the workspace. A picked item becomes a pill, as the pill of section 11.

| Pill | Means | What the agent gets |
|---|---|---|
| `@load_sales` | A cell | Its source, its outputs (cut at a limit), and whether it ran since its last edit |
| `@load_sales.out` | The output of a cell | The output alone. A chart is sent as an image, so the agent sees the chart it drew |
| `@load_sales.error` | The error of the last run | The full traceback, and the source of the lines in it |
| `@df` | A variable of the kernel | Its type, and a short view of it: shape, columns and their types, the first rows, the count of empty values. Asked from the kernel at the time of the ask, so it is what exists now, not what the code says |
| `@sales.csv` | A file of the workspace | As in the chat: the path, and the first lines for a text file |
| `@above` | All the cells above this one | Their sources and short outputs |

- A pill that points to a cell that was deleted turns grey and red: "cell deleted". The ask still sends, without it.
- Pasting cells into the chat of the workspace makes the same pills, so a chat outside the notebook can talk about its cells too. A selection sent to the agent always carries the cell's id and name, never only its text: without the id, Claude Code reads the whole notebook to find it (issue 46013).
- **What the agent sees, the owner controls.** Each cell has "Hide from the agent" (secrets, a huge output, a dead end) and "Pin" (always sent), as Solveit does. Under each ask, folded, "Sent to the agent": the cells, the outputs and the rows that went to the model for that ask.

### 51.4 What the agent sees and does

The agent is a normal chat of the workspace (Claude Code or Codex, picked as any chat), with the notebook attached. It works through **notebook tools that the engine gives it**, not by writing the file:

| Tool | Does |
|---|---|
| `notebook_summary` | One short view of the whole notebook: each cell's id, name, kind, whether it ran, failed or is stale, the kinds of its outputs, and the variables of the kernel. The agent reads this first, and the cells it needs after |
| `notebook_read_cells` | The sources and outputs of some cells. Long outputs are cut, with a pointer to read more. Images are sent as images, made smaller (768 px at most, as ipyai does), so the agent sees its charts |
| `notebook_scratch` | Runs code in the kernel without adding a cell, to try things first. The notebook keeps only the steps that worked, as marimo pair's scratchpad does |
| `notebook_propose` | A batch of changes (new cells, edits, deletions, moves), checked as one before the owner sees it: syntax, a name defined in two cells, a name removed but still used below. A batch that fails a check is refused whole, with the cells named, as marimo pair does. A batch that passes shows as proposals (51.5) |
| `notebook_run` | Runs cells, when the mode allows (51.6), and returns their outputs, errors and images. After an error it tells the agent to fix it before it runs more cells, as VS Code's tool does |
| `notebook_variables` | The variables of the kernel, with the short view of 51.3 |
| `notebook_restart_and_run_all` | The proof of 51.7 |

**Why tools, and never a write of the file.** This is the first lesson of every product that tried (51.9). When the agent writes the `.ipynb` on disk, the open notebook does not show it (Claude Code issue 15379, open since Dec 2025), its edits cannot be undone (Cursor, Feb 2026), and the file comes out broken or noisy: Cursor's `EditNotebook` strips every cell id, and Claude Code's `NotebookEdit` rewrites cells that it did not touch (issue 100982, open). The open notebook in Pitwall is live (outputs stream, the kernel holds state), and the owner types in it while the agent works. With the tools, the engine is the only writer of the file, as with every other save (file saves carry a revision, decided).

- The tools reach the agent through the MCP server of Pitwall (section 38), with `--mcp-config`. While a notebook is open, the agent starts with `--disallowedTools NotebookEdit`. Both are official flags: the `claude` binary stays unchanged.
- An agent can still write the file through its shell (open Claude Code bugs show it does). The engine watches the file, and turns an outside write into proposals on the cells, never a silent overwrite. Nobody does this today: jupyter-live-content calls it unsolved.

**The loop for one ask.**

1. The agent reads the summary, the ask and its pills.
2. It tries code in the scratch, when it needs to look at the data first.
3. It proposes the cells in one batch, under the ask.
4. It runs them, when the mode allows (51.6). An error goes back to it with the traceback, and it fixes the cell. At most a few tries, then it stops and says what it tried.
5. It looks at the outputs, charts included, and checks them against the ask: the axis has months, the total is not zero.
6. It writes one line under the answer, in grey: what it did, and anything it is not sure of ("dropped 12 rows with no date").

The owner sees each step live: the cell that is being written, the cell that runs, its output as it comes. The view follows the agent from cell to cell. A scroll of the owner stops the follow, and "Follow the agent" brings it back, as Positron and VS Code do.

### 51.5 How a change shows

- **A new cell** of the agent shows with a soft colored edge and "Proposed" at its top, until the owner keeps it.
- **A change to a cell** shows as a diff inside the cell: removed lines in red, added lines in green, as the Changes tab does. Its outputs show the old and the new, side by side, when both exist.
- **A cell to delete** stays, struck through, with "Delete" and "Keep". When the cell took long to run, or cells below use its variables, it says so first, as marimo does: "This cell took 2 min to run, and 3 cells below use `df`."
- **Keep** and **Drop** on each cell, and "Keep all" and "Drop all" on the ask. "Next" and "Previous" jump between proposals in a long notebook. cmd-Enter keeps the cell that has the focus.
- **Undo** goes back one change of the agent, cell by cell, even after Keep. It is Pitwall's own undo, on the engine's notebook, so it works whatever the agent is.
- **A checkpoint before each ask.** "Back to before this ask" puts the whole notebook back as it was, as Hex does for each thread.
- When the owner types in a cell that the agent is writing, the agent stops on that cell, and its proposal stays aside, to keep or drop later.

### 51.6 Running cells: who may

The kernel runs any Python, with the same rights as the owner on the host. So "the agent runs a cell" is the same as "the agent runs a command", and the mode of section 7 decides, as for the terminal.

| Mode | The agent may |
|---|---|
| Ask first | Propose cells. Each run waits for the owner's Run |
| Run what it wrote | Run its own cells and the cells above them, by itself. The default |
| Full | Also restart the kernel, and run every cell |

- **Even in "Run what it wrote", a cell that reaches outside the notebook asks first**: a shell line (`!`, `%pip`), `subprocess`, writing or deleting files, a network call. A plain scan of the code finds them, as the "Confirm if risky" mode of Notebook Intelligence does. "Don't ask again for this ask" stops the questions until the ask is done.
- A run of the agent shows the same way as the owner's run, with a small mark of the agent.
- A cell that runs longer than a limit shows a Stop. Stop sends an interrupt to the kernel.
- The kernel lives on the host, so a run goes on when the laptop sleeps, as an agent does. Its outputs are kept, and show when the laptop comes back.

### 51.7 Suggestions, and "make it good"

Suggestions are quiet. They never change the notebook by themselves. Each one is a small grey chip under the cell that the owner just ran, one click to act, gone at the next run. One cell at a time has chips, never the whole notebook.

| When | Chip |
|---|---|
| A cell fails | "Fix" and "Explain". Fix gives the agent the traceback, and it proposes a change to the cell |
| A dataframe or table shows | Two or three next steps, from its columns: "Plot revenue by month", "Check empty values" |
| A cell is stale | "Run again" (below) |
| A chart shows | "Explain this chart" (adds a Markdown cell under it) |

- "Suggest next" on demand (a key, as Positron's cmd-shift-G) shows one proposed next cell in grey under the current one, to keep, edit or drop.
- An off switch for the chips, for one notebook or for all, that the settings can turn back on. Positron's users asked for exactly this after "don't suggest" hid them for good.

**Stale outputs, shown in a plain `.ipynb`.** An output is a picture of the last run, not of the code now. Each output keeps a hash of the code that made it, and of the cells above it that it used, in `metadata.pitwall`. When either changed, the output gets a grey dot and "Run again". It works after the file is closed and opened again, and the agent's summary says which cells are stale, so it never trusts an old output. Deepnote does this only in its own format, and marimo only by being reactive.

**Try several ways.** On an ask, "Try 3 ways" starts three agents, each in its own copy of the workspace (Pitwall's worktrees), each with its own kernel. Their notebooks show side by side: the cells, the charts, the numbers. The owner keeps one, or takes cells from each. No notebook product does this: it needs parallel workspaces, which are what Pitwall is.

**Make it good.** One button on the notebook, also an action of the command bar (section 31). The agent:

1. Reads the whole notebook and what each Ask wanted.
2. Proposes a clean version: cells that no longer matter removed, repeated code merged, imports at the top, a heading and a short sentence for each part, names that say what each cell does.
3. Restarts the kernel and runs every cell from the top, in order.
4. Shows the result as one review: every change, and a line "Ran from an empty kernel, 14 cells, no error, 38 s". A notebook that does not run from the top is the most common flaw of notebooks, so this line is the proof (section 49).

The owner keeps all, or cell by cell. Undo puts back the messy version.

### 51.8 The file, git and the Changes tab

- **The Changes tab** shows a notebook as cells, not JSON: each changed cell with its diff, its output changes beside it, a chart as the old and new image. "Raw" shows the JSON diff.
- **Outputs in git.** Kept by default, because GitHub draws them and they are the result. A project setting removes them on save, as `nbstripout` does, for a team that wants small diffs.
- **Written as Jupyter writes it.** The engine saves the file the way `nbformat.write` does, byte for byte (indent of 1, sorted keys, `source` as a list of lines, a newline at the end), and only the cells that changed change. Noisy diffs from rewritten cells are the top complaint about Claude Code and Cursor on notebooks. Tested against real saves of Jupyter: open, save, compare.
- **What Pitwall adds to the file**: only `metadata.pitwall` on a cell: its ask, its name, and the hashes of 51.2 and 51.7. No chat text, no token count, nothing private. The chat itself stays in Pitwall's own folder (section 20).

### 51.9 What the best do, and what we take

From `research/2026-11-19-notebook-agents-prior-art.md` (19 Nov, 17 products, each claim with its source).

| Product | What it does | What we take |
|---|---|---|
| Notebook Intelligence 6.x, "Chatbook" (Sep 2026, GPL-3.0) | The closest to this idea. Each cell is a prompt or code, Ctrl-J flips it. The prompt, the code made from it and their hashes are in the cell's metadata. Three run modes: always confirm, confirm if risky (a scan of the code), auto-run | The ask inside each cell, the flip, the hashes, the risk scan. Not its code: GPL |
| marimo, and marimo pair (Claude Code and Codex in the terminal) | Agent cells shown as "staged": Keep or Discard each, accept all, next and previous. The agent tries in a scratchpad in the live kernel, then commits several cells at once; a batch that fails a check is refused whole. `@df` sends a dataframe's columns | Staged proposals, the scratch, the checked batch, `@` of variables |
| VS Code Copilot | Inserted, deleted and modified cells each look different, Keep or Undo on each. Tools: a summary of the notebook, edit, run, read an output; images go to the model; after an error it must fix before it runs more. The view follows the cell that runs | The look of each kind of change, the shape of the tools, follow mode |
| Hex | Each cell that the agent touches is a pending change, Confirm or Undo, and one window lists them all. A version is saved at the start of each thread. Deletions ask first. `@` cells, tables, dataframes | The checkpoint for each ask, the list of pending changes |
| Positron | After a run, one greyed "ghost" next cell to keep or drop. Fix and Explain on a failed cell. A deleted cell leaves an Undo line. Saves outputs but not run counts | The on-demand next cell, Fix and Explain, the quiet rules learned from its users |
| Deepnote (open format) | Each output keeps a hash of the code that made it | Stale outputs, in plain `.ipynb` |
| Solveit (Answer.AI) | Dialogs are `.ipynb`. Hide a message from the AI, or pin it | Hide and Pin on a cell |
| Snowflake Cortex Code Desktop | Works on a plain `.ipynb`: reads outputs, variables, schemas and sample rows, Keep or Undo on each agent cell, asks before a restart of the kernel | Confirms the plan: all of this on a plain `.ipynb` is possible |
| Claude Code today | `NotebookEdit` writes the file, with no preview. Most of its notebook issues were closed "not planned" in 2026 | What not to do. We give it tools and remove `NotebookEdit` (51.4) |
| Cursor | `EditNotebook` strips cell ids. Its Review tab shows notebooks as JSON. No undo of agent edits in notebooks (Feb 2026) | What not to do. The Changes tab shows cells (51.8) |
| Jupyter AI 3 | A chat panel in JupyterLab. Claude Code, Codex and others as `@` personas, through ACP adapters | Nothing yet. The ACP adapter wraps the Agent SDK, not the `claude` binary: to check against the rules of `research/07-terms-compliance.md` before any use |

**What people complain about, and the answer of this section.**

| Complaint | Answer |
|---|---|
| The agent says it edited, the notebook shows nothing | One notebook in the engine, for the agent and the view (51.4) |
| Agent edits cannot be undone | Proposals, Pitwall's own undo, a checkpoint before each ask (51.5) |
| The file comes out broken, or its diff is huge | One writer, byte for byte as Jupyter (51.8) |
| The wrong cell was changed | Cells named, and found by their id, never by their number (51.2) |
| The review shows JSON | The Changes tab shows cells (51.8) |
| The agent trusts an old output | Stale outputs marked, also in the agent's summary (51.7) |
| A big notebook fills the agent's context | A summary first, cells on demand, outputs cut, images made smaller (51.4) |
| Asked before each run, or never asked | Three modes and a risk scan (51.6) |
| Data goes to the model without the owner knowing | "Sent to the agent" under each ask, and Hide (51.3) |

**What nobody does well, that Pitwall can own.** The official `claude` and `codex` with a real notebook around them, outside JupyterLab. An outside write merged into an open notebook as proposals. Names for `@` that survive a move. Stale outputs in a plain `.ipynb`. A kernel on the host that runs on when the laptop closes. "Done" proven by a run from an empty kernel. Several agents trying several ways at once.

### 51.10 The kernel, and a faster Jupyter server in Rust

From `research/2026-11-19-jupyter-rust-server.md` (19 Nov, sources and measures in it).

**The answer: no Jupyter server at all, in Python or in Rust.** The engine talks to the kernel itself, with Jupyter's kernel protocol (ZeroMQ, five channels, signed messages), and sends everything to the Mac over Pitwall's one WebSocket. `jupyter_server` exists to serve JupyterLab in a browser. Pitwall's client is native, so it needs none of that server's REST and WebSocket API. VS Code, Zed, Positron, nteract and even Project Jupyter's own agent tool (`nb-cli`) already skip `jupyter_server` for local kernels.

**Rust does not make notebooks fast. The kernel is Python.** Measured on the laptop on 19 Nov, with the Python already on it:

| What | Time | Does the engine in Rust change it? |
|---|---|---|
| A run of an empty cell, there and back over ZeroMQ | 2 ms | Hardly: already fast |
| Start a kernel until it is ready | 0.6 s | No: Python loads `ipykernel`. The engine can start one ahead for each workspace |
| `import numpy, pandas` | 0.64 s | No: user code |
| A 10 MB print | 53 ms | No: the transport is not the limit |
| `jupyter_server`'s own hop | 45 ms per message, from a missing `TCP_NODELAY` (issue 1721, open) | Yes, because there is no server |
| A 33 MB notebook opened through `jupyter_server` | about 30 s (100 ms from a plain web server) | Yes: the engine sends the cells first and the outputs after, and the Mac draws only what shows |

**What the engine in Rust wins, for real.**

1. **No output is lost.** The engine stays on the kernel's output channel and logs each message with a sequence number, so a cell that runs while the laptop is closed keeps all its output, and the Mac catches up when it opens. This is Jupyter's most famous complaint (jupyter/jupyter issue 83, 68 people, 2015 to 2023, closed with no fix).
2. One protocol and one WebSocket, as everything else in Pitwall. No Python server to install, keep running, give a port and a token.
3. The agent's notebook tools (51.4) live in the engine, on the same notebook that the owner sees.
4. It works the same on a Linux host later.

**How the engine does it.**

| Part | How |
|---|---|
| Libraries | `jupyter-protocol` 2.0.3 (the typed messages, BSD-3), `zeromq` 0.7.0 (ZeroMQ in pure Rust, MIT), the `nbformat` crate 3.0.0 (read and write `.ipynb`, BSD-3). All pass `engine/deny.toml`. Not `jupyter-zmq-client` (what Zed uses): it pulls `option-ext`, which is MPL-2.0 and fails `deny.toml` |
| Find Python | The worktree's `.venv`, then `uv run --with ipykernel` (it adds ipykernel without touching the project's files), then the installed kernelspecs, then conda. Never the system Python. The engine runs under launchd with a short `PATH`, so it finds `uv` and `conda` by their full paths |
| Start | A new process group, in the worktree. Unix sockets (IPC), not TCP ports: no port clash, and no other process can connect. The kernel is not tied to the engine's life, so an engine restart reconnects to it |
| Interrupt, restart, crash | SIGINT to the group, or an interrupt message when the kernelspec asks for it. Shutdown, then SIGTERM, then SIGKILL. The engine sees a crash at once and keeps the last lines the kernel printed |
| Outputs | Logged with a sequence number. Images and big outputs stored once, by content, fetched by the Mac when shown |
| Versions | ipykernel 7.4.0 says protocol 5.3 but uses features of 5.5. The engine reads the kernel's list of features, never its version number |

**Tests and benchmarks of Jupyter that we reuse.** Jupyter's tests mostly check a kernel, the Python server or the browser UI. What fits:

| Asset | Use |
|---|---|
| nbformat's test notebooks and JSON schemas | Every notebook reads, and saves byte for byte as Python's `nbformat.write` does (51.8) |
| `jupyter_kernel_test` (13 scenarios, and `msgspec_v5`, the rules of every message kind) | Ported to Rust tests against a real ipykernel, and a check of every message the engine receives |
| `runtimed/kernel-testbed` (23 Rust tests in 4 tiers) | A client test suite written from our side of the protocol. Its list is our list |
| The fixture kernels of `jupyter_client` (`signalkernel.py`, `problemkernel.py`) | Real kernels that ignore SIGTERM, never answer a shutdown, or die at start: the hard cases of interrupt and crash |
| runtimed's mock kernel in Rust | Fast tests in `cargo test`, with no Python |
| `jupyterlab/benchmarks` notebooks (1,000 cells, 50,000 errors, long outputs, big plotly) | Load tests for the engine and the Swift view, with times to beat |
| nteract's measures of output cost and notebook open | Their method, and their numbers as the bar |

`jupyter_server`'s own test suite does not fit (it tests the Python server in its own process), and no fuzzer of the protocol exists: a `cargo fuzz` of the message decoder is ours to write, since a broken message already crashed runtimed (PR 332).

**Size, estimated.** The engine: 5,000 to 8,000 lines, and 3,000 to 5,000 of tests. The Swift notebook view: 6,000 to 10,000. Widgets later: 2,000 to 4,000, with a web view.

**Widgets matter more than they seem.** `tqdm.auto` draws its progress bar as a widget in any notebook, and Hugging Face uses it for every download. JavaScript charts (plotly, altair, bokeh) need a web view even without widgets. With no web view they show as text. So: text first, then a web view for HTML and widgets, as VS Code does.

**Code to read, not to take.** Kallichore (Positron's kernel supervisor in Rust) is under the Elastic License 2.0, and Zed's REPL under GPL-3.0. nteract's `runtimed` (150,000 lines of Rust, BSD-3) is the closest to this whole idea, a daemon that owns the kernels while agents and the app work on one live notebook, but too big to embed: read its design notes and measures.

**The first try (1 to 2 days).** On the home Mac, against ipykernel 7.4.0: the round trip, an interrupt, a restart, a 10 MB output, and a `kill -9` of the engine followed by a reconnect to the same kernel with no output lost. The pass rules are in section 5 of the research.

**Found on the way.** Pitwall's own engine does not set `TCP_NODELAY` on its WebSocket either (`engine/net/src/ws.rs`). That is the bug that costs Jupyter 45 ms a message. Whether it slows Pitwall's own traffic is not measured yet. The fix is one line.

### 51.11 Open questions, each with a proposal

1. The ask inside each cell, an Ask cell, or both? Proposed: all three ways. The ask of a cell for one cell, the Ask cell for an answer of several cells, cmd-K for "change this cell".
2. The agent changes the notebook through the engine's tools, or by writing the file? Proposed: the tools (51.4). The file stays one writer.
3. The agent through MCP tools, or through an ACP adapter as Jupyter AI and marimo do? Proposed: MCP, with the official `claude` and `codex` unchanged. ACP adapters wrap the Agent SDK, not the CLI.
4. Outputs and data rows go to the model by default? Proposed: yes, because the agent checks its work by them. A switch for one notebook, "Outputs stay private", and "Sent to the agent" under each ask.
5. The agent runs cells without asking? Proposed: yes for its own cells and the cells above them (51.6), because the run is how it checks its work. The mode of section 7 can turn it off.
6. Outputs in git by default? Proposed: kept. A project setting strips them.
7. Notebooks as plain `.py` files too (the `# %%` cells of Jupytext and VS Code, or marimo)? Proposed: later. `.ipynb` first, because it is what other people send.
8. Other kernels than Python (R, Julia, Deno)? Proposed: any kernel that is installed works, since the protocol is the same. Python is the one tested.
9. Widgets (sliders, `ipywidgets`, `tqdm` progress bars) and JavaScript charts? Proposed: second step, not "much later", because `tqdm.auto` and Hugging Face downloads draw widgets in every notebook (51.10). A web view for HTML and widgets, as VS Code does, with the widget JavaScript as a new dependency for the owner to approve. Text until then.
10. Three new crates for the engine: `jupyter-protocol`, `zeromq` and `nbformat` (51.10)? Proposed: yes, all three pass `deny.toml`. A new dependency needs the owner's yes (AGENTS.md rule 4).
11. Which part of PLAN.md? The owner said "build it" on 19 Nov (note nb-2). Proposed: part 10, "Notebooks", built in the steps of 51.12.

### 51.12 How we build it

Built as parts 7 and 8 were: a lead in its own workspace, a contract, cards with failing tests, builders, one gate, a PR after each merged card.

**Step 0. The first try of the kernel (outside the repository).** A throwaway Rust program in `/tmp`, on `jupyter-protocol` and `zeromq`, that drives a real ipykernel 7.4.0 on the home Mac. It passes when: a run of an empty cell comes back in 2 ms or less; an interrupt stops a cell in under 100 ms; a restart is ready again in under 1 s; a 10 MB print and 100,000 prints arrive whole while the program grows by less than 50 MB; `input()` gets its answer; and after a `kill -9` of the program, a new one reconnects to the same kernel from its connection file and the kernel's variables are still there. It also checks the hard kernels of `jupyter_client` (one that ignores SIGTERM, one that dies at start), the licenses with `engine/deny.toml`, a byte-for-byte round trip of every nbformat test notebook, and what `tqdm`, a slider and a plotly chart show with text only. It decides the three crates (51.11, question 10). Section 5 of the research has each step.

**Step 1. The scope and the contract.** The lead of part 10 gives the scope as a numbered list, and the owner's answers to 51.11 (a question with no answer takes its proposal). Then `CONTRACTS-10.md`, the protobuf messages, the migration, the signature files and the failing acceptance tests, and one Opus check of the contract. A change to a shared file (`proto/`, limits, migrations, `scripts/`) goes to main first, alone.

**Step 2. The cards, in four steps.** Each step works alone, so the owner can use it before the next one starts.

| Step | What the owner gets | Engine | App |
|---|---|---|---|
| A. Open and run | Any `.ipynb` opens as cells and runs on the host. A cell that runs while the laptop is closed keeps all its output. No AI yet | The kernel: start, IPC, signing, the five channels, interrupt, restart, crash, reconnect (the hard card: Opus). Find Python and the kernelspecs. The notebook: read, write byte for byte as Jupyter, revisions, outside writes. Outputs: the log with sequence numbers, stored images, catch-up | The notebook view: cells with the editor of part 6, text with colors, images, Markdown, tables, errors, drawn only when on screen. Run, Stop, Restart, the state of the kernel, the choice of Python. The Changes tab shows cells |
| B. The agent in the notebook | Claude or Codex works in an open notebook. Its changes are proposals | The notebook tools in the tool hub (51.4), the run modes and the risk scan (51.6), `--disallowedTools NotebookEdit`, an outside write turned into proposals | Proposals: the diff in the cell, Keep and Drop, Next and Previous, follow the agent, the checkpoint before each ask |
| C. Asks in the cells | The ask inside each cell (cmd-J), the Ask cell, cmd-K, @ | What each @ sends: cells, outputs, errors, variables, files. "Sent to the agent" | The ask face of a cell, the Ask cell, the @ list and its pills, Hide and Pin |
| D. Make it good | Stale outputs, the chips, "Make it good", "Try 3 ways", then HTML, JavaScript charts and widgets | The stale hashes. Three agents and three kernels in three worktrees. Comms for widgets | The chips. The review of "Make it good". Three notebooks side by side. A web view for HTML and widgets |

- **A drill at the end of step A**, on the home Mac: a real notebook of the owner's, a cell that runs 5 minutes, the laptop closed in the middle, then opened. Every output is there.
- **Who builds:** Sonnet for plain cards and screens, Opus for the kernel card and for the one check of each card. One engine builder and one app builder at a time, one gate at a time.
- **Size, estimated:** the engine 5,000 to 8,000 lines and 3,000 to 5,000 of tests, the app 6,000 to 10,000, widgets 2,000 to 4,000 more.
- **When:** steps 0 and 1 are light, and can run beside part 8 now. The builds of step 2 start when part 8's builds end, so the Mac never runs two parts' builders at once (the crash of 15 Nov).

### 51.13 The conversation of 19 Nov, message by message

Every message of the owner word for word, and what the assistant answered, in order. The same messages are in `notes/2026-11-19-owner-notes-notebooks.md`.

**nb-1. The owner: the idea, and the research.** Word for word at the top of this section.

The assistant's answer:

1. Two research agents started at once, each in the background: one on the products that already put AI in notebooks, one on Jupyter's own code, a server in Rust, and Jupyter's tests and benchmarks.
2. Meanwhile, the brainstorm of the idea was written here (51.1 to 51.8): a notebook that opens as cells and runs on the host; an Ask cell; cmd-K on a cell; @ for cells, outputs, errors, variables and files; every change of the agent as a proposal, with Keep, Drop and Undo; quiet chips for suggestions; "Make it good", which cleans the notebook and proves it by a run from an empty kernel; the agent works through the engine's tools and never writes the file; the file stays a normal `.ipynb`.
3. Section 16.5 ("Notebooks later, if asked") now points here.

**The first research: AI inside notebooks** (`research/2026-11-19-notebook-agents-prior-art.md`, 17 products). Its five findings, as reported:

1. Never let the agent write the `.ipynb` file. The top complaints all come from direct writes: the open notebook does not refresh (Claude Code issue 15379, open since Dec 2025), agent edits cannot be undone (Cursor, a "critical data loss" thread of Feb 2026), and the file comes out broken or noisy (Cursor's `EditNotebook` strips cell ids; Claude Code issue 100982, open). The good products (marimo, VS Code, Hex, Snowflake) show each change on the live notebook as a pending change with Keep and Discard.
2. Prompts inside cells already work. Notebook Intelligence 6.x has "Chatbook" (Sep 2026): each cell is a prompt or code, Ctrl-J flips it, the prompt and the code made from it are kept in the cell's metadata, and runs have three modes: always confirm, confirm if risky, auto-run. Solveit and ipyai keep prompts as `.ipynb` cells. The closest to this idea.
3. Claude Code's own notebook support is thin and not getting better: most of its notebook issues were closed "not planned" in 2026. So: the official `claude` unchanged, a notebook MCP server of Pitwall, `NotebookEdit` removed with `--disallowedTools`, and a watcher of the file, because the agent can still write it through its shell.
4. marimo pair has the best loop: the agent tries code in a scratchpad in the live kernel, then commits several cells at once, and a batch that fails a check is refused whole.
5. What nobody does well: merging an outside write into an open notebook with a running kernel, `@cell` names that survive a move, stale outputs in a plain `.ipynb`, a kernel that runs on when the laptop closes, and "restart and run all" as the proof that the work is done.

What changed in the design after it: the ask inside every cell with cmd-J (51.1, 51.2), the tools and the reasons for them (51.4), the scratch and the checked batch (51.4), the checkpoint before each ask and the warning before a costly delete (51.5), the risk scan (51.6), stale outputs by hashes and "Try 3 ways" (51.7), the byte-for-byte writer (51.8), Hide, Pin and "Sent to the agent" (51.3), and the table of 51.9.

**The second research: a Jupyter server in Rust** (`research/2026-11-19-jupyter-rust-server.md`). Its answer, as reported:

- Do not build a faster `jupyter_server`. Build a small kernel supervisor in the engine that talks to ipykernel itself, over ZeroMQ, and sends everything to the Mac over Pitwall's one WebSocket. `jupyter-protocol` 2.0.3 (BSD-3) and `zeromq` 0.7.0 (MIT, pure Rust). Unix sockets, not TCP ports. The engine is the only writer of the notebook, so no CRDT. The agents work through tools of the hub.
- Size: 5,000 to 8,000 lines in the engine with its tests apart, 6,000 to 10,000 in the Swift notebook view. Widgets later, in a web view.
- Tests to reuse: nbformat's test notebooks and schemas, the scenarios and message rules of `jupyter_kernel_test`, `runtimed/kernel-testbed` (23 Rust tests) and its mock kernel in Rust, the misbehaving test kernels of `jupyter_client`, and the notebooks of `jupyterlab/benchmarks` as load tests. `jupyter_server`'s own tests do not fit, and no fuzzer of the protocol exists.

Its three surprises:

1. Local kernels already skip `jupyter_server`: VS Code, Zed, Positron (Kallichore, in Rust), nteract (a Rust daemon of 150,000 lines) and Project Jupyter's own agent tool `nb-cli` all talk to the kernel directly. Deno went further in June 2026: it dropped the Rust crates for about 800 lines of its own ZeroMQ.
2. Speed is not the win. Measured on the laptop with the Python already on it: 2 ms for a cell there and back, 53 ms for a 10 MB print, about 0.6 s to start a kernel, 0.64 s to import numpy and pandas. That time is Python, which Rust cannot change. Jupyter's worst latency bug is a missing `TCP_NODELAY` (45 ms a message in place of 4.5 ms), and Pitwall's engine does not set it either: not measured yet, a fix of one line. The real win is that outputs are kept while the laptop is closed, Jupyter's most famous complaint (jupyter/jupyter issue 83, 68 people, closed in 2023 with no fix).
3. A license trap: `jupyter-zmq-client`, the helper crate of Zed, pulls `option-ext`, which is MPL-2.0 and fails `engine/deny.toml`. Kallichore is under the Elastic License 2.0: to read only. And ipykernel 7.4.0 says protocol 5.3 but uses features of 5.5, so the engine reads the kernel's list of features, never its version number.

What it changed here: 51.10, open questions 9 to 11 (widgets sooner, the three crates, the part).

**nb-2. The owner: build it.**

> okay we shuld still build the thing in whatever language then how do we do this

The assistant's answer: build it in Rust in the engine, not for speed but so that no output is lost. Proposed as part 10, "Notebooks", built as parts 7 and 8 were (51.12): step 0, the first try of the kernel; step 1, the contract; step 2, the cards in four steps (A open and run, B the agent in the notebook, C asks in the cells, D make it good). The owner's two messages went into `notes/`, and a line for part 10 into `PLAN.md`.

The five calls asked of the owner. An unanswered call takes its default.

| # | Call | Default | State |
|---|---|---|---|
| 1 | Name it part 10, "Notebooks" (same as 51.11, question 11) | Yes | 🟠 waiting |
| 2 | The three crates `jupyter-protocol`, `zeromq` and `nbformat` (same as 51.11, question 10) | Yes, when step 0 passes | 🟠 waiting |
| 3 | Start step 0 now, beside part 8 | Yes, on the home Mac (Tailscale up), else on the laptop | 🟠 waiting |
| 4 | The open questions of 51.11 | Their proposals | 🟠 waiting |
| 5 | The builds of step A start when part 8's builds end | Yes | 🟠 waiting |

**nb-3. The owner: put it all here.**

> let'a dd all i atelkdda bout and the whole cnovo in todo md

The assistant's answer: this section, the first message completed word for word at the top of section 51, and the note in `notes/`.

## 52. Verification: how the Claude Code team checks the work of agents, and what we take

Asked by the owner on 17 Nov (notes, vf-1): a link to add here, with no other words. The decisions of 52.6 were added on 20 Nov (vf-2). Idea only, no build.

**Source.** "How the Claude Code team thinks about verification", Addy Osmani, claude.dev blog, 16 Nov 2026 ([article](https://claude.dev/blog/how-the-claude-code-team-thinks-about-verification/)), read on 17 Nov. It leans on two older posts, not read yet: [how code review works at Anthropic](https://claude.dev/blog/solving-code-review-at-anthropic/) and [verification loops with skills](https://claude.com/blog/building-verification-loops-in-claude-code-with-skills). The text below is in this project's words.

**Why it matters here.** It is the "how" of section 5. A person who must check everything can run one or two agents. With checks that the agents run themselves, and that bring back proof, the person runs dozens, and reads the proof instead of every diff. The person's job becomes saying what "done" looks like. About 90% of the Claude Code team's code is written and reviewed by Claude (their number). Osmani is already in the table of 5.4: "verification, not generation, is the real constraint".

**Next to sections 47 and 49.** Section 49 (the talk "All Code Is Slop") already holds the feature map, the driver script, proof in the review, property tests in the engine, TLA+, release fuzz, "make it a check" and the revert rate. Section 47 holds Bombadil. This section does not repeat them. It adds what the article has and they do not: how the checks are kept out of reach of the change, the checklist triggered by the diff, one tuned reviewer, the stamp and the commit gate, the score of the reviewer, and the rule for flaky tests.

### 52.1 What the article says

| Practice | What the team does |
|---|---|
| Run the change, not only its tests | The app is run end to end before a commit: the Chrome extension for the web, an iOS or Android MCP for mobile, computer use for the desktop, the service on the laptop for a backend. "You would not ship an iOS change without trying it in the simulator" |
| A `verify` skill | In `.claude/skills/` of the repository, as near to the code as possible, as many as needed. Claude runs it before each commit. It is the smoke test, so it is made fast and reliable, and Claude is asked to stress-test it |
| End-to-end tests first | If only one kind: these. A real user flow either works or not, and a failure says which step broke, with a trace and a screenshot. A unit test can pass while the feature is broken |
| A feature map | Every feature from the user's side: its path, shortcut, selector and expected result. It guides the agent and grades it |
| Property tests | State something that must always hold. A library (fast-check, Hypothesis, proptest) tries thousands of inputs to break it. Four shapes: a round trip (encode, then decode, gives the start), an invariant (a balance never below zero), idempotence (twice is the same as once), and equivalence (fast code gives what simple code gives). Their inputs do not share the agent's blind spots |
| Differential tests | For a rewrite: the old system is the judge. Same inputs to both, every difference is a bug or a breaking change. Inputs are random or a sample of real traffic, noise like spaces is ignored, and a list holds the differences that are wanted |
| Three rounds, then a person | Claude runs the checks and fixes what fails. After three failed rounds it stops and calls a person. The check says why it calls, so the person does not have to find it in the diff |
| A checklist triggered by the diff | 39 items. Each has a trigger that can be read in a diff, a check, and the incidents behind it. Claude checks only the items whose trigger matches, usually 3 to 10. Example: when the format of a session changes, does an old saved session still load? |
| One reviewer, tuned | A second, more expensive reviewer on top of the first is often worse than tuning the first. A `REVIEW.md` says what to look at. Each round starts from what the earlier rounds found |
| A change cannot change its own check | `REVIEW.md` is read from the main branch, never from the pull request. The rules that block changes live where the change cannot reach |
| Review only the current commit | A push during a review makes the review worthless |
| Cheap checks first | Tests, build and lint run before the pull request. A hook can run the tests when Claude finishes, or a `/goal` can be a passing test suite |
| A stamp on each commit | Each commit says how it was checked, "none" included, so the unchecked ones can be found |
| A commit gate with three modes | It blocks a commit when the session ran no `/code-review` or `/verify`. Off, observe (it only logs what it would block, to see false alarms first) and enforce. After two blocks in a session, the next commit passes, so Claude never gets stuck |
| Grade the reviewers | Changes reverted after merge, changes a maintainer refused, and a set of clean changes of the same size as a control. The formal test rebuilds each repository as it was, with a one-sentence answer key for each known bug. It counts what is found at each stage, so a bug that is found and then lost shows up. Findings are tagged Important, Nit or Pre-existing |
| Misses become rules | Two ways. A pattern in review comments or reverts that shows up in at least two PRs and can be seen in a diff: three agents try to prove it wrong, then a person accepts it in a PR. Or: three bug finders run on the PR of a known incident; if two find the bug it is catchable, and a small diff that all miss is a gap for `REVIEW.md` |
| Flaky tests | Claude may not skip them, add a sleep, or retry until green. A flaky test teaches an agent to run it again instead of fixing the code. If the cause is not found, the test is deleted and the reason written down |
| Prune | Tests, checks and rule files only grow unless someone cuts them. The team cuts them on a schedule |

One number: in Anthropic's tests on generating structured files, a separate grader with a rubric raised success by up to 10 points, most on the hardest tasks.

One number: in Anthropic's tests on generating structured files, a separate grader with a rubric raised success by up to 10 points, most on the hardest tasks.

### 52.2 This repository today, and the gaps

| Practice | Here today | Gap |
|---|---|---|
| A change cannot change its own check | Strong. A builder runs in a sandbox where `scripts/`, `tasks/` and `AGENTS.md` are read-only. Rule 3 forbids changing a test. `check-card.sh` refuses a diff outside "You may change" | The lead is not in the sandbox: one commit of the lead can change `scripts/gate.sh` and code together |
| Run the change | The gate runs the Rust and Swift tests, the snapshot tests of the Mac app and a screenshot in fixture mode. Part 7 has a UI test target for the iPhone. Section 49 B1 plans a feature map and a driver script on the fixture | Nothing starts the real engine and the app together and drives a flow. The owner's first try (section 18) hit an app that could not reach the 14, which no fixture can show |
| Three rounds, then a person | Two failed rounds, then the lead writes the card (IMPLEMENTATION.md sections 3 and 14). The builder's report ends with "Not sure" | Matches |
| A checklist triggered by the diff | The lead's review list (IMPLEMENTATION.md section 6) has 5 items, all checked every time. The traps of past incidents sit in comments of `gate.sh`, in cards and in private memories that builders cannot read. Section 49 A turns the rules that a tool can check into lint rules | No list for what needs judgment, with the trigger and the incident. 52.3, point 2 |
| One reviewer, tuned; rounds build on each other | The lead reviews every card. A checker reads only the lead's hard parts. `start-card.sh <ID> --again <notes file>` sends the numbered notes to the same session | Matches. Section 33 went the other way: decided in 52.6 |
| Review only the current commit | `merge-card.sh` merges what the card folder holds at merge time, files not yet committed included | Nothing ties the merge to the diff that the lead read. Low risk while the builder has stopped |
| Cheap checks first | The card gate (`--rust`, `--swift`) for the builder, the full gate before the merge, one full gate at a time on the Mac | Matches |
| A stamp on each commit | The card gets a `Status:` line and the review notes | Commits say nothing about how they were checked |
| Flaky tests | Rule 3 forbids deleting a test. The spawn flake of card E3 was fixed at its cause (commit `7b4dc31f`), and the SIGINT trap of the gate too (14 Nov) | No written rule for the lead when the cause is not found |
| Property tests | Frames make a round trip across Rust and Swift through golden files, one fixed sample each. Section 49 B4 lists the first properties | `proptest` was waiting for the owner's yes: given in 52.6 |
| Differential tests | `proto-compat.py` checks that today's schema only adds to the frozen schema of protocol 2 (card E713, PR #60) | Matches: the old schema is the judge |
| Grade the reviewers, misses become rules | Not measured. A miss becomes a fix and sometimes a memory, by hand. Section 49 C plans the revert rate and "make it a check" | 52.4 |

### 52.3 What we take for this repository

1. **A `verify` skill**, at `.claude/skills/verify/SKILL.md`. It is the skill form of 49 B1: it calls the driver script on the feature map, and adds one run against a real engine, not the fixture (add a project, open a workspace, start a chat, type in the terminal). Screenshots go to `.context/proof/`, and it says what passed and what did not. The iPhone app: the same flow in the Simulator. Builders cannot build the app bundle in their sandbox, so the lead runs it after each merge, before the push. It is made fast and run ten times before anyone trusts it.
2. **`REVIEW.md` at the root**: the checklist triggered by the diff, for what a lint rule cannot catch (49 A takes the rest). The lead reads it from `main` (`git show origin/main:REVIEW.md`), never from the branch under review. When a check of this list can become a lint rule or a test, it moves there and leaves the list. First items, each from a real incident here:

   | Trigger in the diff | Check | Incident |
   |---|---|---|
   | `scripts/gate.sh`, or anything that starts the gate | SIGINT is back at its default before the tests run | 14 Nov: a gate started with `&` failed `e03_pty` and `e06_session` all night |
   | `PITWALL_BUILD` | Which of its two meanings: the build folder of the card scripts, or the build string of the engine | A path of this Mac could reach every engine, and its `hello` (comment in `gate.sh`) |
   | `proto/`, or a frame type | It only adds to protocol 2, and `proto-compat.py` passes | Protocol 2 frozen as v2 (card E713, PR #60) |
   | `scripts/builder.sb` or `scripts/sandboxed.sh` | Home folder reads stay an allow list, not only a deny list | Review of 13 Nov, finding 9: a list of what to refuse is never complete |
   | A Swift package that uses SwiftTerm | `DEVELOPER_DIR` points to the release Xcode | SwiftTerm does not build with the Xcode beta |

3. **A stamp on each commit of the lead**, as a git trailer: `Verified: full gate | card gate | verify skill | none`. `git log --grep='Verified: none'` lists what nobody checked.
4. **Two lines in IMPLEMENTATION.md section 6.** A change to the gate, or to a test that the gate runs, is a commit of its own, like a change of contract. And flaky tests: fix the cause; if it is not found, the lead (never a builder) deletes the test and writes the reason in the commit. Never a sleep, never a retry.
5. **The review names the commit that it read**, and `merge-card.sh` refuses a card whose branch or folder changed since.

### 52.4 What we take for Pitwall, the product

The same loop, for every project of the owner. Proof above the diff, the revert rate and "make it a check" are in 49 C. This adds:

| Feature | What it does | Builds on |
|---|---|---|
| A verify skill for each project | "Set up this project" proposes one: how to start the app, how to drive it (browser, Simulator, `agent-desktop`), and what proves it works. It lives in the repository, near the code. Before "done", the agent runs it, and its proof is what 49 C shows above the diff | 28.6, 27, 41, 49 C |
| A commit gate, with three modes | For each project: off, observe or enforce. It blocks a commit when the session ran no review and no verify. It starts in observe, so the owner sees the false alarms before they cost anything. After two blocks in a session the next commit passes, with a note | 7 |
| A stamp on each commit | The `Verified:` trailer of 52.3, shown in the PR feed and on the workspace card, with a filter "not verified" | 8, 44 |
| Three rounds, then "Needs you" | An agent fixes a failing check up to three times, then stops. The item in "Needs you" names the check and says why it fails | 30, 33 |
| Misses become rules, by themselves | "Make it a check" (49 C) waits for the owner to press it. This one does not: a weekly habit of Chief reads the owner's review comments and the reverts of each project. A pattern seen in at least two PRs, and visible in a diff, becomes a proposal. Three agents try to prove it wrong. The owner accepts it from "Needs you", and it lands as a check, or in the project's `REVIEW.md`, by a PR | 15, 30, 45.2, 49 C |
| A score for the reviewer | Next to the revert rate of 49 C: the changes that the owner sent back, and clean changes as a control, to catch a reviewer that flags too much | 5.3 (factory numbers), 37, 49 C |
| Checks out of reach of the change | The review rules and the hidden scenarios are read from the main branch, never from the branch under review | 5.3 (hidden scenarios) |
| A stale review | A review belongs to one commit. A push after it marks the review stale in the PR feed | 8 |

### 52.5 Left out, and why

- The team's 39 items themselves: they are about Claude Code (old sessions that must still load), not this project. We take the shape.
- A full test of the reviewer like Anthropic's, with each repository rebuilt as it was and an answer key for each bug: too big for one person. The score of 52.4 is the small version.
- A hook that runs the full gate at the end of every turn: it takes about 3 minutes and only one runs at a time on this Mac. The card gate, which the builder runs before its report, already does this job.

### 52.6 Decisions of the owner, 20 Nov

Given as a list on 17 Nov, where silence means agreed. On 20 Nov the owner asked to add them here (vf-2).

| # | Decision | What changes |
|---|---|---|
| 1 | The first step in this repository is the `verify` skill and `REVIEW.md` of 52.3 | 52.7 |
| 2 | The same loop goes into Pitwall for every project: the verify skill at setup, the commit gate with three modes, the stamp, three rounds then "Needs you", misses that become rules, and the score of the reviewer (52.4) | Each feature still needs a part of PLAN.md |
| 3 | The pair review of section 33 is off by default, everywhere. It is turned on for a project only when the score of the reviewer shows that the pair finds more than one reviewer. The article: a second reviewer on top of the first is often worse than tuning the first | Section 33, question 4, which proposed it on by default for "PR, AI review" repositories |
| 4 | Yes to `proptest`, as a dev-dependency only, in `engine/`. First on the round trip of frames, the resume (49 B4), and the masking of secrets of the finder (12.12: masked text never holds the secret) | The open points of 47 (where it fits, 2) and 49 B4 |

### 52.7 First step, before any code

1. Write the `verify` skill of 52.3 and run it once on today's `main`: the Mac app with a real engine, one flow, the screenshots. Count what it finds that the gate did not.
2. Start `REVIEW.md` with the five items of 52.3.

### 52.8 Open questions, each with a proposal

1. Does the commit gate of 52.4 apply to commits that the owner makes by hand? Proposed: no, only to agent sessions.
2. A project with no verify skill: who writes it? Proposed: the agent proposes it at "Set up this project", the owner accepts it.
3. Read the two linked posts before 52.4 goes into PLAN.md? Proposed: yes.

## 53. Dillon Mulroy's post on X, run by itself: a button or a schedule, with its own screen

Asked by the owner on 20 Nov (notes, dm-1). Idea only, no build.

**Source.** A post by Dillon Mulroy on X, 20 Nov 2026 ([post](https://x.com/dillon_mulroy/status/2123761892787175459)). Not read yet: X refused the web fetch, and the owner's Chrome showed an error page. The owner sent the link with no other words, so what the post describes is still to write here.

**What the owner wants.**

- What the post describes, added to Pitwall.
- A button that does it, and a schedule (cron) that does it with no click.
- A good screen around it, so it is not only a command.

**Still to do for this section.**

- Read the post, then write what it says in this project's words, and what Pitwall takes from it.
- Say where the button goes, what the schedule runs on (the home machine of section 5 or the cloud), and what the screen shows.
- Give it a part of PLAN.md.

## 54. Watch for known holes (CVEs) in every project, and say it first: the fix, its size in lines, and its impact

Asked by the owner on 21 Nov (notes, cve-1). Idea only, no build.

**What the owner wants.**

- Pitwall watches the CVEs by itself, and says that a project has a hole before the owner asks.
- With each hole, an action to take.
- With each action, a guess of how many lines it changes, and its impact.

**What exists already, and what is new.** Three parts of this list touch it, and all three wait. 15.2 (the security check) finds known holes once a week with the audit command of the package manager. 15.3 ("Dependencies") updates packages once a week. 19.4 ("A vulnerability") starts when the owner shares a post about a hole. This section is the push: a new advisory that matches a lock file of a project reaches the owner within the hour, already sorted, with the fix and its size.

**What the best do, and what we take.** From what is known; to check against their pages before this goes into PLAN.md.

| Product | What it does | What we take |
|---|---|---|
| Dependabot alerts (GitHub) | Matches the GitHub advisory database to the dependency graph of a repository. An alert per hole, and a PR with the update | The alert and the PR. Not the noise: it does not check that the code calls the part that has the hole, so most alerts are for code never run |
| OSV.dev and `osv-scanner` (Google) | A free, open database that merges the advisories of each ecosystem (RustSec, GitHub, PyPI, Go and others). One query with a list of names and versions gives back the holes. `osv-scanner` reads lock files | The source. One batch query, and only names and versions leave the machine |
| `govulncheck`, Semgrep Supply Chain, Endor Labs, Snyk | Reachability: is the function that has the hole called from this code? | The filter that cuts most of the noise, done here by an agent that reads the code |
| CISA KEV and EPSS | KEV lists the holes exploited in the wild. EPSS gives the chance of an exploit in the next 30 days | The order of the list, and when to notify |
| Socket.dev | Malware and suspicious new versions of packages, not only CVEs | Later, a section of its own (open question 4) |

What none of them does: say how big the fix is, in lines of the project's code, before it is written. That is the new part.

**How it would work.**

| Part | Proposal |
|---|---|
| Watch | The engine on the home machine (section 5) reads the lock files of each project (`Cargo.lock`, `package-lock.json`, `pnpm-lock.yaml`, `bun.lock`, `yarn.lock`, `Package.resolved`, `uv.lock`, `poetry.lock`, `go.sum`) and asks OSV.dev in one batch. Every hour, and at once when a lock file changes. No agent, no usage: a plain HTTP query |
| Sort | Dropped: holes already fixed in the locked version, and withdrawn advisories. Lowered: a dev dependency or a build tool that does not ship in the app. Order: exploited in the wild (KEV), then reached, then EPSS, then the severity |
| Reach | An agent, read only, for each hole that passed the sort. It finds the calls to the function or module named in the advisory. Answer: reached, with each `file:line`; not reached, with how it looked; or unknown |
| Action | One of three. Update to the fixed version. A workaround when no fixed version exists (a setting, a check on the input, or a swap to another package). Or "nothing to do", with the reason, when it is not reached |
| Lines | Lock files are not counted: they are generated. Lines of the project's own code: 0 for a patch or minor update with no change of API. For a major update, the agent reads the changelog of the package between the two versions, lists the removed or changed APIs, counts their uses in the code, and gives a range: "10 to 30 lines in 4 files". After the fix, the real count goes next to the guess, so the guesses can be checked and improve |
| Impact | Two sides. The hole: the severity, exploited or not, reached or not, what an attacker gets, and which part it is in (the server, the phone app, a build tool only). The fix: the files and screens it touches, the tests that cover them, and the risk of the update (major or minor, how old the new version is) |
| Tell | A notification on the phone and the Mac when the hole is exploited in the wild, or critical and reached. The rest: a list on the screen of the project, and a line in the weekly summary (15.3). As in 15.2: never a GitHub issue, and a PR title does not describe the hole |
| Act | "Fix it": a workspace with the update, the gate run, and a draft PR. The same hole in several projects: one button, one card per project (19.4). "Ignore": with a reason, and a date when it comes back |

**An alert, as the owner would see it.** An invented example, not a real hole.

> **shop / api** · High · exploited in the wild · reached
> `fastjson-x` 2.3.1: a crafted request runs code on the server (CVE-2026-NNNNN).
> Called in `src/routes/upload.ts:42` and `src/routes/import.ts:17`.
> Fix: update to 3.0.2, a major update. About 15 to 25 lines in 2 files: `parse()` takes options now.
> Touches: upload and import. Covered by 6 tests.
> [Fix it] [Ignore until…]

**This repository today, 21 Nov.** Eight lock files are tracked: `engine/Cargo.lock` (208 crates), three `Package.resolved` in `apple/`, one in `tests/chatlist/`, two `package-lock.json` (`testing-ui/`, `design/explorer/`), and one `Cargo.lock` in `research/`. `scripts/gate.sh` runs `cargo deny check licenses` only, not `advisories`: nothing checks this repository for known holes today.

**First step, before any code.**

1. Run `osv-scanner` on the eight lock files, and `cargo deny check advisories` on the engine.
2. For each hole found, guess by hand: reached or not, and the lines of the fix. Then fix one and compare. This shows whether the guess of lines is worth building.

**Left out, and why.**

- A database of our own: OSV.dev and GitHub's are free and already merged.
- Paid scanners: OSV.dev and an agent that reads the code cover one person's projects.
- Merging a fix with no click: each fix waits for the owner's yes, as every card.
- Scans of the live app, containers or the host's system packages: that is not the code of a project, and 15.2 already says no to anything against the live app.

**Open questions, each with a proposal.**

1. Which projects are watched? Proposed: every project added to Pitwall, with a switch per project.
2. How often? Proposed: every hour, and at once when a lock file changes.
3. A project that already has Dependabot: still watched? Proposed: yes, Pitwall adds the reach and the size, and the alert links to the Dependabot PR when there is one.
4. Malware in packages (as Socket.dev does), not only CVEs? Proposed: later, a section of its own.
5. Give it a part of PLAN.md. Proposed: after 15.2, as it shares its engine and its rules.

## 55. The projects folder: list every project, propose a review of each, and sort what it finds into big rocks and small rocks

Asked by the owner on 21 Nov (notes, cve-2). Idea only, no build.

**What the owner wants.**

- Pitwall recommends that the user gives it the folder where they keep all their projects.
- It lists them.
- It proposes to review them: optimization, security, and the like.
- It sorts what it finds into big rocks and small rocks.

"Big rocks and small rocks" is read here as the jar of rocks: the few big changes that matter go first, and the many small fixes fill the gaps around them. To confirm (open question 1).

**What exists already.** 3.4 asks the macOS permission for the projects folder, but only reads it one time, so that macOS asks. Section 18 wants "Add a project" to list the repositories at once. Section 50 finds an icon in each project. Section 54 watches the lock files, but only of the projects already added. Nobody looks at the whole folder and says what is in it.

**The owner's folder, counted on 21 Nov** (`~/Documents/Code`, read only, two levels deep):

| Count | Repositories |
|---|---|
| All | 169 (93 at the top level) |
| A commit in the last 90 days | 30 |
| No remote: the only copy is this Mac | 33 |
| Changes not committed (untracked files count) | 111 |
| A lock file at the root, so section 54 can watch it | 104 |

So the list is worth having on its own, and a review of all 169 is not: the review starts with the 30 that are alive.

**How it would work.**

| Step | Proposal |
|---|---|
| Ask | In "Set up this Mac" (3.4), the row of the projects folder becomes a question: "Where do you keep your projects?" With a guess already filled in: the folder that holds the most git repositories among `~/Documents/Code`, `~/Code`, `~/Developer`, `~/Projects` and `~/src`. One click to confirm, Finder to change it, and more than one folder is fine. Also in the settings, later |
| List | No agent, no usage. Each folder with a `.git`, two levels deep. A row per project: its icon (50), the date of the last commit, the languages, the lock files, GitHub or no remote, the changes not committed. Sorted by the last commit. A project is not added to Pitwall until the owner picks it |
| Free checks | Still no agent, results at once: the known holes from the lock files (54), no remote (the only copy is this Mac), changes not committed for more than 30 days, and secrets in tracked files (a scan of patterns, no value shown) |
| Propose | One card: "30 projects had a commit in the last 90 days. Review them?" With the usage it will take, guessed before the start. The others: one at a time, on demand |
| Review | An agent, read only, one per project, at most 3 at the same time. The security check of 15.2, and an optimization pass: unused dependencies, dead code, heavy bundles, queries in a loop, migrations with no index, slow builds and tests. Each finding has a file and a line, the guess of lines of 54, and its impact |
| Sort | Small rock: one fix, one PR, a guess of 50 lines or fewer in 3 files or fewer, and no choice to make. Big rock: anything else, for example a move to a major version, a file to split, or a choice between two libraries |
| Act | Small rocks: "Fix the small rocks" makes one card per fix, at most 3 draft PRs open per project, as in 15.2. Big rocks: one card each with a plan, and nothing starts before the owner's yes. The same rock in several projects (the same old package in 12 of them): one button, one card per project (19.4) |

**The screen "All projects".** A row per project: icon, name, last commit, and two counts: big rocks and small rocks. Above the list, the rocks shared by several projects. A project opens on its rocks: big ones first, each with its lines and its impact.

**Left out, and why.**

- A review of every project by default: 169 agent runs for projects that are mostly asleep. The usage goes to the 30 alive ones, the rest on demand.
- Adding every repository found as a Pitwall project: the list is only a list until the owner picks.
- A fix of any kind with no click: as in every section, a card waits for the owner's yes.

**First step, before any code.** Review by hand 3 of the 30 alive projects, with one agent each and the rules of the table. Count the big and small rocks found, the usage, and how many the owner would fix. That shows whether the review is worth its usage.

**Open questions, each with a proposal.**

1. "Big rocks and small rocks": is the jar of rocks what the owner means? Proposed: yes, as above.
2. The line between small and big: 50 lines in 3 files, and no choice to make? Proposed: yes, changed when the guesses of 54 are checked.
3. The review again later? Proposed: yes, as a habit (15), only on projects with a commit since the last review.
4. Projects that are not git repositories? Proposed: not listed; a folder becomes a project with `git init`, from "Add a project".

## 56. Questions on one sheet, answered by looking: pictures and live pages side by side, and a Compare page in the Dashboard

Asked by the owner on 21 Nov (notes, ask-1). Idea only, no build.

**What the owner wants.**

- An agent asks its questions as one list, and the owner answers all of them on one sheet, laid out well.
- A question can be answered by looking: rendered pictures, or the UIs themselves side by side.
- A browser page in the Dashboard: several designs side by side, or one browser that renders the site.

**What exists already.**

- "Needs you" (30.5) has decide items: one question, its options as buttons, the proposal marked, and "Take every default". But one question is one item, so a chat that asks 6 things makes 6 items, apart and in no order.
- 30.4 gives "several versions of one design" one row: "one link for each version and their pictures side by side". No layout, no live page, and no answer from it.
- The Dashboard of the web reference has a "Needs you" page (`testing-ui/app/dashboard/pages/needs-you.tsx`), one row for each agent that waits.
- 41.7 and 42 show an agent's own browser: a small picture, or a live view. 16 opens an HTML file in a web view with no network.
- The engine runs Claude Code with `--permission-prompt-tool stdio` (ARCHITECTURE.md), so an `AskUserQuestion` call already reaches it as a `can_use_tool` request, with the questions as data (CONTRACTS-3.md, tool kind `QUESTION`). Today it shows as an approval: "Allow" or "Deny".
- The owner's rule for open decisions: a numbered list, a proposal for each, and silence means the proposal stands.

**What the best do, and what we take.** Checked on 21 Nov.

| Who | What they do | What we take |
|---|---|---|
| Claude Code, `AskUserQuestion` | 1 to 4 questions in one call, 2 to 4 options each, a free answer ("Other"), one or several choices. An option can carry a `preview`: a Markdown box in the terminal, or a self-contained HTML fragment for apps built on the Agent SDK (`previewFormat: "html"`, no scripts). With previews, the options list on the left and the preview of the one in focus on the right. Previews only on single-choice questions | The data, as it comes. Pitwall draws the HTML previews, which a terminal cannot |
| Conductor (its question tool, seen in a chat on 21 Nov) | Up to 4 questions and 4 options, each option with an optional `preview`. "Other" is added by itself | The same shape, so nothing new for an agent to learn |
| Codex, `request_user_input` | A question tool, in Plan mode only unless a feature flag is on | The same sheet when Codex asks |
| Cursor, Plan mode | Questions before a plan, each with choices or a text box, and each can be skipped. The forum asks for a free answer everywhere, and reports "select all" jumping to the next question after one click | Skip a question and its proposal stands. Nothing moves on by itself |
| Codex app, its browser (Apr 2026) | A browser inside the app. Comment mode: click an element or drag an area, write, and Codex acts on the comments. No sign-ins | A comment pinned to an element, sent to the chat |
| Polypane | Panes side by side, each its own size. Scroll, clicks, hover and typing are synced across panes, with a switch. A form POST is never sent twice | The Compare page: panes, synced scroll and path, never a second POST |
| Chromatic, UI Review | Before and after side by side: one-up, two-up and a diff, on the keys 1, 2 and 3. Accept on `a`, deny on `d` | Views on keys, and a pick on a key |

**What nobody does.** One sheet that mixes plain questions with the live pages of several branches side by side, and sends every answer back to the chat at once. Pitwall can, because it runs each workspace's app and knows its port (30.4).

Sources:

- [Claude Code: user input in the Agent SDK, with `previewFormat`](https://code.claude.com/docs/en/agent-sdk/user-input)
- [The prompt of `AskUserQuestion`, a mirror of the source](https://tangled.org/oppi.li/claude-code/blob/main/tools/AskUserQuestionTool/prompt.ts)
- [Codex: `request_user_input` outside Plan mode](https://community.openai.com/t/feature-request-allow-request-user-input-in-default-mode/1395392)
- [Cursor: Plan mode](https://cursor.com/docs/agent/plan-mode), [Cursor forum: "select all" jumps ahead](https://forum.cursor.com/t/plan-mode-bug-select-all-that-apply-question-auto-advances-after-one-click/143705)
- [Codex: the in-app browser](https://developers.openai.com/codex/app/browser)
- [Polypane: synced interactions](https://polypane.app/docs/synced-interactions/), [Polypane: layouts](https://polypane.app/docs/layouts/)
- [Chromatic: test and review](https://www.chromatic.com/docs/test)

### 56.1 The sheet

One sheet for each ask of one chat. It is a decide item of "Needs you" (30) that holds several questions, so it shows in the same list, on the phone and on top of the workspace's chat.

| Part | What it shows |
|---|---|
| Top | The chat and the workspace that ask, how long they have waited, and one line of context from the agent: "Before I build the billing page" |
| Each question | Its number, the question, one line on why it matters, then its options. Markdown is drawn: code, tables, and links to files, which open in the viewer (16) |
| The proposal | Marked, and already picked. A question the owner does not touch keeps it |
| A free answer | A text box under the options, with the mic. A free answer replaces the pick: "the header of 3 with the colors of 7" |
| "Talk about it" | A switch on each question: the agent answers that point in the chat before it acts on it (the owner's "still to discuss"). The other answers go ahead |
| Bottom | "Send answers" (cmd-Enter), with the count: "6 questions, 2 changed, 4 proposals". With nothing changed, it is "Take every default" |

- **All at once.** Every question is on screen, answered in any order. Nothing jumps ahead.
- **Keys.** Up and down move between questions, 1 to 4 pick an option, Tab goes to the free answer.
- **What goes back.** One message to the chat that asked, numbered, each line the question in short and its answer, with "(proposal)" when it was not changed. For `AskUserQuestion`, the engine answers the tool call itself, with the answers as data, so the agent goes on in the same turn.
- **Not all seen.** "Send answers" still sends: those questions keep their proposal, and the message says so. A question with no proposal must be answered, and the button says which one.

### 56.2 Options you can see: pictures and live pages side by side

| Kind of option | What it is | How it shows |
|---|---|---|
| Text | A label and one line | A row |
| Picture | A screenshot or an image file of the worktree | A card |
| Live page | An address of a workspace's running app (`/signup` on that workspace's port), or the preview deploy of its PR | A card with the page running in it |
| HTML | A fragment from the agent (Claude Code's `preview` in `html`) | A card, scripts off, no network (as 16) |
| Code | A short diff or snippet | A card with the code |

- **Side by side.** The cards of one question sit in one row, at the same width, with their label under them. 2 to 4 fit across, more scroll sideways. Text options stay a list.
- **The same size, a fair look.** Every live card draws at the same page size (the laptop's by default, a switch for a phone 390 wide) and is scaled down to fit. Pictures are cut to the same height, with "Full" to see all of one.
- **From several workspaces.** The ten designs of `testing-ui/` came from ten workspaces. A live card names its workspace and opens that workspace's own port. When its app does not run: "Start", as in 30.4.
- **Bigger.** A click opens one card alone, full size. "Compare" opens every card of the question in the Compare page (56.3), and "Choose" there answers the question.

### 56.3 Compare: a browser page in the Dashboard

A page of the Dashboard, next to "Needs you", that any workspace can also open as a tab.

- **One to four panes,** side by side. Each is a browser with its own address bar, label and size: Phone (390), Tablet (834), Laptop (1440) or Fit. With one pane, it is simply the browser that renders the site. More than four: the row scrolls sideways, as in Polypane.
- **What a pane opens.** A port of a workspace, the preview deploy of a PR, or a file of a worktree (HTML or a picture). The address bar suggests them by workspace: "FitFight, auth, :4312". Any other address is typed by the owner, never filled in by an agent (30.4).
- **Synced.** Scroll and path are synced by default: go to `/pricing` in one pane and every pane goes to `/pricing` of its own app. One switch for each of scroll, path, clicks and typing. A form POST is never sent again by the other panes.
- **Views,** on keys: 1 side by side; 2 one at a time, flipped with the left and right arrows, the fastest way to see a small change; 3 two panes as a diff of pixels, the changed parts in the accent color.
- **Pick and comment.** "Choose" on a pane answers the question it came from. Comment mode: click an element or drag an area, then write or speak. The note, a picture of the area and the path of the element go to the chat that built that pane (point and tell, 5.2).
- **A set is a link.** The panes, their sizes and the path make one `pitwall://compare` link, so a sheet, Chief or the phone opens the same set.
- **Logins.** The panes of one workspace share its cookies, so one login holds for all of them. Two workspaces never share.
- **On the phone.** One pane at a time, swiped in the same order, through the `tailscale serve` link of each port (30.4).

### 56.4 Where a sheet comes from

| Source | Found by | Note |
|---|---|---|
| Claude Code, `AskUserQuestion` | The engine, at once: the `can_use_tool` request | At most 4 questions. Pitwall asks for HTML previews. How the program in stream mode takes `previewFormat` is to check, maybe in the `initialize` request that the engine already sends |
| Codex, `request_user_input` | The engine, from the app-server event | Plan mode, or the feature flag |
| `ask_owner`, a tool of Pitwall's MCP server (38) | The engine | For every agent: any number of questions, options of every kind of 56.2, a proposal each. The only way to ask with live pages |
| A numbered list of open questions, each with a proposal, at the end of an agent's message | Plain code, when the chat goes quiet (30.5) | The shape of this file. The start line of every chat (28.1) asks for it when the agent has no question tool |

### 56.5 How it would be built

| Step | What | Where |
|---|---|---|
| 1 | `AskUserQuestion` shown as a sheet and answered with data, not "Allow" and "Deny" | Engine (CONTRACTS-3.md) and app |
| 2 | The sheet: several questions, proposals, free answers, one message back | App, a decide item of 30 |
| 3 | Picture, HTML and code cards side by side | App |
| 4 | Live cards: one web view each, scaled, through the port forward | App |
| 5 | `ask_owner` | Engine, the MCP server of 38 |
| 6 | Compare: panes, sizes, synced scroll and path, the three views | App, the Dashboard |
| 7 | Comment mode, synced clicks and typing, the pixel diff | App |

Each pane and each live card is a `WKWebView`. Sync is a small script in each page that reports its scroll and path, and the app moves the other panes. Scroll is synced as a share of the page height, so pages of different lengths drift a little; syncing to the nearest heading fixes it if it matters.

**Left out, and why.**

- A design tool (layers, drawing). The panes show what the code draws, and changes go through the agent.
- Any site of the web in a pane by default. Only the workspace's own addresses, as in 30.4: an agent can be fooled into opening a fake login page.
- More than four panes across. Past four, each is too small to judge, so the row scrolls.
- Scores or votes for each design. One pick, and the free answer mixes them.

**First step.** In the Dashboard of the web reference (`testing-ui/app/dashboard`), a sheet of 5 questions with fake data, two of them with live cards of the designs in `testing-ui/app/preview/`, and a Compare page with those designs in panes. The owner answers it once and says what is missing.

**Open questions, each with a proposal.**

1. The name of the page: "Compare", "Browser" or "Preview"? Proposed: "Compare". With one pane it is still the browser.
2. Must an agent gather all its questions in one sheet, or can it ask one at once when it is stuck? Proposed: one that stops the agent shows at once, as a sheet of one. The rest wait for the end of the step, in one sheet.
3. Live cards on the phone: live, or pictures? Proposed: pictures taken by the engine, with "Open live" one tap away. It saves battery and data.
4. Can a Compare pane open any site, for example a competitor's page next to ours? Proposed: yes, when the owner types the address. Never from an agent.
5. A part of PLAN.md? Proposed: with "Needs you" (30), in the Pit wall part.

**Every point of the ask, and where it is.**

| The owner asked | Where |
|---|---|
| An agent asks its questions as a list | 56.1 |
| All of them answered, laid out well | 56.1 |
| Decide from rendered pictures | 56.2 |
| Or from the UIs side by side | 56.2, 56.3 |
| A browser page with several designs side by side | 56.3 |
| Or one browser that renders the site | 56.3, one pane |
| In the Dashboard | 56.3, a page next to "Needs you" |
| Add it to the to-do | This section |

## 57. Network: how much data goes between the Macs, and a page that shows it

Asked by the owner on 21 Nov (notes, bw-1 and bw-2): how much data the host sends to the laptop, of what kind, the bandwidth that it needs, and a place that records these numbers and shows them, with other numbers of the same kind.

### 57.1 Measured on 21 Nov

**Source.** The owner's Claude Code transcripts on the 16, his laptop (`~/.claude/projects`), 17 Jul to 21 Nov 2026: 709 chats over 200 KB, 651 of them from Conductor workspaces. All ran on the 16, so nothing went over a network. A transcript holds what the chat stream of ARCHITECTURE.md 5.4 will carry once the agent runs on a host, so its size is the measure. 357 chats were longer than 10 minutes. Their busy minutes:

| One chat, one busy minute | Data | Bandwidth |
|---|---|---|
| Typical (median) | 50 KB | 7 kbit/s |
| Heavy (p90) | 450 KB | 60 kbit/s |
| Rare (p99) | 2.4 MB | 320 kbit/s |
| Worst of 15,939 minutes | 11.6 MB | 1.5 Mbit/s |

- **Images are 58% of all bytes**: screenshots in tool results. They make every peak. A transcript holds them in base64, so on the wire (binary protobuf) they are about 25% smaller.
- Over its whole life, idle time included, the median chat is 0.5 KB/s and the p90 chat 2.6 KB/s. 8 chats for 10 hours: about 150 MB a day at the median, 750 MB at p90.
- The numbers are an upper bound: a transcript also holds lines that the engine does not send to the app.
- Not measured: the overhead of streamed text (`item.delta`). A test run of `claude` in stream mode failed on 21 Nov. Estimated at 1 to 2 KB/s at full speed.

### 57.2 What crosses the network, by kind

Code, git objects, builds and the agents stay on the host. Only what the window shows crosses.

| Kind | Carried by | Expected rate |
|---|---|---|
| Chat events: text, thinking, tool calls and results, approvals, usage | `session:<id>`, binary protobuf | 57.1 |
| Images in tool results | Inside chat events | The peaks of 57.1 |
| Terminal bytes, open tabs only | `term:<id>`, raw bytes with a 16-byte header | Idle shell: about 0. Build log: 10 to 200 KB/s in bursts. A flood stops at 1 MiB not acknowledged, then a snapshot (about 0.5 MB) |
| Reconnect catch-up | The same streams | Up to 32 MiB of terminal bytes, or a snapshot |
| Files, diffs, git state | `fs:`, `git:`, commands | On demand. The path list of the fuzzy finder: 2 to 3 MB once for each workspace (50,000 paths), then changes |
| Host status: workspaces, agent status, ports, usage | `host` | About 0 |
| Dev server preview | The port forward, one WebSocket for each TCP connection (ARCHITECTURE.md 22.8) | Like a website. A first load of a dev build: 5 to 20 MB (estimated). The largest kind |
| The iOS Simulator | macOS Screen Sharing, outside Pitwall (22.9). Inside Pitwall, a stream, is section 76 | 1 to 10 Mbit/s while it is watched (estimated) |

**Bandwidth needed.** 1 Mbit/s is enough for chats and terminals. 5 to 10 Mbit/s is comfortable for everything, preview and Simulator included. For typing in a terminal, the round trip matters more than the bandwidth: a direct Tailscale link is fast, its relay (DERP) adds time.

### 57.3 What is recorded

- **Bytes.** The engine counts the bytes of each frame that it sends and receives, for each connection, by kind (the rows of 57.2), in memory. The port forward counts in its copy loop. Once a minute it writes one row for each kind that moved, in the host database: `{minute, device, workspace, kind, bytes_out, bytes_in, frames}`. Rows by minute are kept 30 days, then one row for each day.
- **Round trip.** The app already sends a `Ping` every 10 seconds and gets a `Pong` (`proto/pitwall/v1/pitwall.proto`). The app keeps the time of each one: median and p95 for each hour.
- **The link.** Direct or through the Tailscale relay, and which relay: from `tailscale status --json` on the client, once a minute (the field names are to check). A change is one line in the log.
- **Drops.** Each drop and reconnect with its reason, and the time to catch up: from the reconnect to the last stream that leaves "catching up" (ARCHITECTURE.md 5.3).
- **Skips.** Each time a slow viewer gets a snapshot in place of the terminal bytes (ARCHITECTURE.md 6.4). A count for each hour.
- **The phone.** Its own bytes on mobile data and on Wi-Fi, by month, from the same counters on the host, by device.

### 57.4 The page

A "Network" page for each machine, in the devices page of section 3.

| Part | What it shows |
|---|---|
| Now | Down and up for each connected device, a live line of the last 10 minutes. The round trip now, and "Direct" or "Relay (Frankfurt)" |
| By kind | One bar for each kind of 57.2: today, 7 days, 30 days |
| By workspace | The workspaces that moved the most bytes, and the top chat of each |
| Link quality | Round trip median and p95 for each hour, drops, catch-up time, skips |
| Key to echo | The time from a key to its echo in a terminal, from section 48. Shown here because the network is most of it |
| The phone | Data on mobile data this month |

- A small chip in the window footer only when something is wrong: "Relay, 140 ms" or "Slow link". Nothing when all is well.
- A button "Copy as text" puts the page into the clipboard for an agent.

### 57.5 Rules

- Counts, sizes and times only. Never the content of a frame, a file name or a chat text (the same rule as 17.6 and 48).
- The rows stay on the host and the numbers on the app's Mac. Nothing is sent anywhere.
- The counters cost one addition for each frame. No sampling.

### 57.6 Related sections

- 17, row 3: the log already plans one line for each message, with its kind and size. 57 adds the totals by minute and the page.
- 48: the speed of the app. Key to echo is shared.
- 36 and 37: the use of AI (tokens, limits). 57 is the network side.

### 57.7 First step, before the page

1. Add the counters and the rows by minute of 57.3 in the engine, and the round trip in the app. No page.
2. Use Pitwall for a week from outside the home, the phone included, then read the rows with one SQL query and put the real numbers in 57.1.
3. Then decide 57.8, question 3.

### 57.8 Open questions, each with a proposal

1. Where the page lives? Proposed: one "Network" tab for each machine in the devices page (section 3), and the footer chip.
2. The phone on mobile data: a setting "Load images only when tapped"? Proposed: yes, on by default on mobile data. Images are 58% of the bytes.
3. Compression? Proposed: no, unless the week of 57.7 shows that the phone needs it. Then the reserved `zstd` flag of the frame header, only for text frames over 4 KiB (research/05-protocol-security.md). Tool results are text and shrink a lot; images do not.
4. A warning when a link is slow? Proposed: the footer chip only, never a pop-up.
5. Other numbers on the same page: memory, CPU and disk of each machine (17.2, row 6)? Proposed: yes, as one more part, "Machine", read from the same rows. One page then answers "why is it slow".

## 58. Cloud providers: the state of each deploy, its build log and the logs of the live app, inside Pitwall

Asked by the owner on 21 Nov (notes, cloud-1): the logs of the cloud providers, for example the state of a Vercel deploy "and all that stuff", seen inside the app and not on the provider's site.

**The problem.** A deploy fails, or a page throws errors in production, and the owner finds out in a Vercel tab of the browser or from an email. To act, the owner copies the log into the chat of the agent. Section 35 already plans one row, "Preview deploy", with its state and a link, read from GitHub (35.4, row 7). Nothing shows the build log, the logs of the live app, the production deploy, or a provider that is down.

### 58.1 What the owner uses (scan of 21 Nov)

In `~/Documents/Code` on the 16, 130 folders:

| Provider | Projects | Found by | CLI on the 16 |
|---|---|---|---|
| Vercel | 9 linked, 8 with a `vercel.json` | `.vercel/project.json` (`projectId`, `orgId`) | `vercel` 49.2.0, logged in |
| Supabase | 16 with a `supabase/` folder | The folder, and the project of `supabase link` (where it is kept: to check) | `supabase` 2.109.1 |
| Cloudflare Workers | 1 | `wrangler.toml` or `wrangler.jsonc` | Not installed |
| Netlify, Fly.io, Railway, Render | 0 | `netlify.toml`, `fly.toml`, `railway.json` or `railway.toml`, `render.yaml` | Not installed |

So Vercel comes first, then Supabase. The others come when a project uses them.

### 58.2 What the best do, and what we take

Checked on 21 Nov.

| Who | What they do | What we take |
|---|---|---|
| The Vercel dashboard | Each deploy with its state and its build log. Runtime logs filtered by level, path, status code and time | The same three views, for every provider, in one place |
| Menu bar apps: Deplog, DeployBar, Deploy Status for Vercel, Menuflare | A colored icon for the last deploy, a notice when one is ready or fails. Deplog adds GitHub Actions and explains a failed build. Menuflare covers Cloudflare, Vercel and Railway in one list | One list across providers. A notice for failures only |
| `vercel logs` | Runtime logs with `--query 'level:error'`, `--since`, `--until` and `--json`, up to 10,000 lines. Vercel's changelog calls it "optimized for agents". `--follow` is deprecated: the CLI no longer streams | The words of its filters. The agent of the chat can run it too |
| Vercel MCP (`mcp.vercel.com`, OAuth) | `list_deployments`, `get_deployment` and `get_runtime_logs` for an agent | Agents can use it today through the MCP page (section 1). Pitwall's page is for the owner's eyes |
| Vercel and Netlify on GitHub | A deployment status on each commit, with its state and its link (35.1) | The state of every deploy with no provider login (58.3, level 0) |

**What nobody does.** None of them ties a failed deploy or a production error to the workspace and the chat that made the change. Pitwall knows the branch and the commit of each deploy, so it can say "Failed: the build of `lusaka`, from the chat 'Signup page'", and give the log to that agent in one click.

Sources:

- [Vercel: list deployments](https://vercel.com/docs/rest-api/reference/endpoints/deployments/list-deployments), [deployment events](https://vercel.com/docs/rest-api/reference/endpoints/deployments/get-deployment-events), [runtime logs of a deploy](https://vercel.com/docs/rest-api/reference/endpoints/logs/get-logs-for-a-deployment), [webhooks](https://vercel.com/docs/webhooks), [`vercel logs`](https://vercel.com/docs/cli/logs), [`vercel logs` for agents](https://vercel.com/changelog/vercel-logs-cli-command-now-optimized-for-agents-with-historical-log), [Vercel MCP tools](https://vercel.com/docs/agent-resources/vercel-mcp/tools)
- [Supabase: `logs.all` replaced by the logs endpoint](https://supabase.com/changelog/48235-migration-of-supabase-management-api-logs-all-analytics-endpoint-to-logs-endpoint)
- [Cloudflare: Workers Builds API](https://developers.cloudflare.com/workers/ci-cd/builds/api-reference), [Workers Logs and its query API](https://developers.cloudflare.com/changelog/2025-04-09-qb-workers-logs-ga)
- [Netlify API](https://docs.netlify.com/api/get-started), [Railway public API](https://docs.railway.com/integrations/api), [Fly.io: logs API options](https://fly.io/docs/monitoring/logs-api-options/), [Render API](https://render.com/docs/api)
- [GitHub: deployment statuses](https://docs.github.com/en/rest/deployments/statuses)
- [Deplog](https://community.vercel.com/t/monitor-vercel-deployments-on-your-mac-menu-bar/5643), [DeployBar](https://www.producthunt.com/products/deploybar), [Menuflare](https://apps.apple.com/us/app/menuflare/id6757204127)

### 58.3 How the engine gets the data: three levels

The engine on the host reads the providers. Each level adds to the one before.

| Level | Login | What it gives |
|---|---|---|
| **0. GitHub only** | The `gh` login that section 8 already needs | The deployment statuses that the provider posts on GitHub: `queued`, `in_progress`, `success`, `failure`, `error`, `inactive`, with the link of the deploy (`environment_url`) and often of its log (`log_url`). Vercel and Netlify post them when the repository is connected. Preview and production |
| **1. The provider's CLI, logged in on the host** (21.6) | None more | What the CLI prints. `vercel inspect <url> --logs`: the build log. `vercel logs --json`: runtime logs. `vercel list --status ERROR`: the failed deploys, as text only (`vercel list` has no JSON in 49.2.0). The other CLIs: to check tool by tool. Pitwall never reads the CLI's own token file (21.8) |
| **2. A token in the vault** (21.6, option B) | One token for each provider, read-only or for one team when the provider allows it | The provider's API, the table below: every deploy, the build log live, runtime logs, by project |

The APIs, checked on 21 Nov:

| Provider | Deploys | Build log | Runtime logs | Live |
|---|---|---|---|---|
| Vercel | `GET /v7/deployments` | `GET /v3/deployments/{id}/events` | `GET /v1/projects/{project}/deployments/{id}/runtime-logs` | `follow=1` on the events streams the build. Runtime logs: to check |
| Supabase | No deploys. Edge Functions and migrations | None | `GET /v1/projects/{ref}/analytics/endpoints/logs`, in ClickHouse SQL, 24 hours at most for each query, scope `analytics:read`. The old `logs.all` answers `410 Gone` since 23 Sep 2026 | Poll |
| Cloudflare Workers | Workers Builds: `GET /accounts/{account}/builds/workers/{script}/builds`. A user token only | `GET /accounts/{account}/builds/builds/{build}/logs` | Workers Logs, a query API, kept 7 days | `wrangler tail` |
| Netlify | `GET /sites/{site}/deploys`, by state and branch | No read endpoint found in Netlify's own pages. To check | None | Poll |
| Railway | GraphQL, `backboard.railway.com/graphql/v2` | A subscription | A subscription for deploy, environment and HTTP logs | WebSocket |
| Fly.io | Machines API (`api.machines.dev/v1`), with no logs | None | `GET /api/v1/apps/{app}/logs`: what `fly logs` calls, not documented | NATS, or poll with `next_token` |
| Render | `GET /v1/services/{service}/deploys` | Through `/v1/logs` | `GET /v1/logs` | WebSocket, `/v1/logs/subscribe` |

The rows of Railway and Render come from third-party copies of their schemas. To check on their own pages before the build.

- **Polling, not webhooks.** Vercel sends webhooks (`deployment.created`, `deployment.succeeded`, `deployment.error`, `deployment.canceled`, `deployment.promoted`), but a webhook needs a public address, and the host sits at home behind Tailscale. So the engine polls: every 10 seconds while a deploy builds and someone watches it (a window or the phone), every 2 minutes otherwise. Runtime logs only while their view is open, and one count of errors every 5 minutes for the Deploys page.
- **The status of each provider.** Each status page answers one JSON with no login (`/api/v2/status.json`). Checked on 21 Nov for Vercel, Netlify, Cloudflare, Supabase, Fly.io and Render. Railway's gives HTML: its JSON is to find. Read every 5 minutes, only for the providers in use.

### 58.4 Which workspace made the deploy

- A deploy carries its branch and its commit: on Vercel `meta.githubCommitRef` and `meta.githubCommitSha`, on GitHub the `ref` and `sha` of the deployment (field names to check). The engine matches the branch to a workspace, and the commit to the chat whose agent made it, when the engine saw that commit.
- A deploy of the main branch is production. It belongs to the project, not to a workspace.
- A project is linked to its provider project once: read from `.vercel/project.json`, else picked by the owner from the provider's list.

### 58.5 Where it shows

**In the workspace.**

- Row 7 of 35.4, "Preview deploy", grows: the state, the age, the link, and two buttons, "Build log" and "Logs".
- A chip in the bar of 41, after the servers: "▲ Preview · Ready · 2 min", red when it failed. A click opens the deploy panel.
- A failed build: "Fix with the agent" sends its error lines (each line with an error, and the last 200 lines) to the agent of the chat that made the commit, as row 6 of 35.4 does for CI.

**The deploy panel.** A pane, like a terminal tab, read only.

```
 ▲ Vercel · fitfight · Preview · lusaka · a1b2c3d                          ✕ Failed 1 min ago
 ┌ Build ─ Logs ─ Details ─────────────────────────────────────────────────────────────────┐
 │ 14:02:11  Installing dependencies…                                                      │
 │ 14:02:40  ▲ Next.js 16.0.3                                                              │
 │ 14:03:05  Type error: Property 'email' does not exist on type 'User'.                   │  red
 │           app/signup/page.tsx:42:18                                                     │  opens the file
 │ 14:03:05  Error: Command "next build" exited with 1                                     │  red
 └─────────────────────────────────────────────────────────────────────────────────────────┘
   Fix with the agent        Open in Vercel        Copy as text
```

- **Build:** the build log, live while it builds. Errors in red. A path with a line number opens the file (section 11).
- **Logs:** the runtime logs of this deploy. Filters: level, status code (`5xx`), path, text, and time (30 minutes, 1 hour, 24 hours, or a range). The lines of one request are grouped. Live while open, when the provider allows it.
- **Details:** the commit and its chat, the time to build, the domains, Preview or Production.

**A "Deploys" page in the Dashboard,** beside "Needs you" (30) and "Compare" (56).

| Part | What it shows |
|---|---|
| Production | One row for each project: the provider, the live deploy, its state and age, the errors of the last hour from the runtime logs, and a small line of the last 24 hours |
| Previews | The deploys of open workspaces, newest first, with the workspace and the chat |
| Supabase | For each project, the errors of the last hour by source: API, Postgres, Auth, Edge Functions, Storage |
| Providers | The status of each provider in use: "Vercel: all good", or the title of the incident with its link |

**Notices.**

- A production deploy fails: a notice on the Mac and the phone, and an item in "Needs you" (30).
- A preview deploy fails: the dot of the workspace turns red (35.3). No notice. The agent sees it in the brief.
- A provider has an incident: a line on the Deploys page, and a chip in the window footer, as 57.4 does for a slow link. No notice.

**For agents.** The brief of the workspace (5.2, `.context/brief.md`) gets a `deploy:` line with the state and the link. "Copy as text" gives the panel as text.

### 58.6 Rules

- **Tokens.** Read-only, or for one team or project, when the provider allows it. Kept as in 21.6 option B: the Keychain of the host, never shown, never in a log (17.6).
- **Logs hold the data of the owner's users.** Runtime logs hold paths, IP addresses, user agents, and what the app printed, sometimes an email or a token. They are read on demand and kept in memory while the view is open. The host keeps only the counts of errors. Nothing goes anywhere but the owner's devices.
- **Logs are untrusted text.** Any visitor of the site writes the path, the headers and the form fields that land in a log. When a log goes to an agent ("Fix with the agent"), it goes as quoted data, with anything shaped like a token masked (17.6). An instruction found in a log is never a reason to act (7.3).
- **Read only at first.** No redeploy, rollback or setting change from Pitwall in the first version (58.10, question 2).

### 58.7 How it would be built

- One engine part, "cloud", with one small reader for each provider. Vercel first, the others when a project uses them (58.1).
- Level 0 needs only the PR query of section 8, so the deploy row works before any token.
- The counts of errors go in the host database by minute, like the rows of 57.3.
- The panel uses the log reader of section 17: filters, search, "Copy as text".
- Depends on: 8 (the PR query), 21.6 option B (the vault) for level 2, 35 (the row), 41 (the bar).

### 58.8 First test, before any code

1. With the `vercel` CLI on the 16, for the 9 Vercel projects: list the last deploys, read the build log of the last failed one, and the production errors of the last 24 hours. Note what each command gives and how long it takes.
2. With a Vercel token: the same through the API. Check whether Vercel has a read-only token, how long it keeps runtime logs on the owner's plan, and whether they stream live.
3. For one Supabase project: the errors of the last hour, with one SQL query on the logs endpoint.
4. Then decide question 1 of 58.10.

### 58.9 Left out, and why

- **Webhooks:** they need a public address. Later, if Pitwall ever has one.
- **AWS, Google Cloud, Azure:** each is a world of its own (CloudWatch, Cloud Logging). Later, when a project uses one.
- **A store of logs, searched over weeks:** the provider keeps them. Pitwall is a window, not a log store.
- **Error trackers (Sentry and others):** close, but not infrastructure. The same panel later.

### 58.10 Open questions, each with a proposal

1. Level 1 or level 2 for Vercel? Proposed: level 0 at once, with no login; level 1 for the build log of a failed deploy; level 2 when the owner pastes a token. A Vercel login through OAuth (a Vercel integration) when other people use Pitwall.
2. Actions: redeploy, promote, rollback, cancel? Proposed: not in the first version. Then "Redeploy" and "Rollback" for production, each after a confirm, and only when the ship level of the repository allows it (7.4).
3. A notice when production errors jump? Proposed: yes, once the counts of 58.7 have a week of history: 3 times the usual rate for 10 minutes.
4. A log drain, the provider pushing every log to the host, to keep them longer? Proposed: no. It needs a public address, and it stores the data of the owner's users.
5. Where does the Deploys page live? Proposed: in the Dashboard, beside "Needs you". The project in the sidebar shows a red dot when production fails.

### 58.11 Related sections

- 8: the PR feed, where the Vercel bot comments and "Deployed to Preview" already show.
- 17: the log of Pitwall itself. 58 is the logs of the owner's own apps.
- 21: the CLI tools and their logins. 21.6 option B is the vault for the tokens.
- 30: "Needs you", for a failed production deploy.
- 35: row 7, "Preview deploy", which 58 fills.
- 41: the bar, with one chip for the deploy.
- 57: the Network page. Both read rows by minute from the host database.

## 59. A notepad for each project and each chat, and a tool that searches earlier messages

Asked by the owner on 16 Nov, note 83 in `notes/2026-11-16-owner-notes-brazzaville.md`, in the owner's words:

> Add inside also the to-do that we should have, we should explore the option to have like a scratchpad or like a notepad about the every single project and maybe conversation. And maybe like a tool to grep previous messages from the previous turns

"Explore the option": idea only, no build. Two parts: notepads (59.1) and a search of earlier messages for agents (59.2). Builds on section 45 (the owner's notes, word for word, and where agents save what they learn): 45 keeps what the owner said; this section adds a page that the owner and the agents write in every day, and a way to find the exact words of any earlier turn.

**The problem.** Two gaps.

1. **Notes have no place that lasts.** What the owner or an agent wants to keep about a project ("prices are in euros, never dollars", "`pnpm test` is flaky on `auth.spec`, run it again") is said in a chat. The next chat does not see it, and the owner says it again. `AGENTS.md` and `CLAUDE.md` are in git, shared with the team, and hold rules for the code, not working notes.
2. **Earlier turns get lost.** After a compaction (`/compact`, or automatic when the context is full), the agent sees a summary, not the words. When it needs an exact detail, such as an error text, a path or the owner's exact words, it guesses or asks again. Claude Code's files are raw JSON, one format for each agent, and the chats of other workspaces are out of reach.

**What exists already, and what each one misses.**

| Thing | What it does | What it misses |
|---|---|---|
| Conductor's Notes tab | One scratchpad for each workspace, shared with its agents | It ends with the workspace. The owner's Conductor data has 0 notes in it (`research/08-feature-parity-migration.md`, context features) |
| `.context/` of a workspace (ARCHITECTURE.md 22.3) | Agents are told it is for notes and plans | One workspace only. No page that the owner sees |
| A general prompt for each project (section 2) | A text added to every chat of the project | Instructions written by the owner only, not notes that agents add to |
| Habit notes (section 15) | `.context/habit-notes.md`, kept from run to run | Habits only |
| The owner's notes (section 45) | Each message of the owner, word for word, with what was done about it. A rule for where agents save what they learn | A record of what was said, not a page to write in. No place for the working notes of a chat |
| The memory (section 32) | Facts about the owner, for all projects, one fact for each file | Facts, not a working page of one project |
| The card (section 44) | What a workspace is, written by the small model | Nobody writes in it |
| Every chat in Pitwall's folder (section 20) | The journal and the common history of every chat, for every agent | The store to search, with no tool on it |
| The command bar (31.2) and find in chat (cmd-F) | Chats by name, words in one chat, for the owner | Not the words inside other chats. Not for agents |

### 59.1 The notepads

| Notepad | What it is for | Where it lives | Who reads it |
|---|---|---|---|
| **Project** | What every chat of the project should know: the owner's notes, and facts that agents found and that outlive a chat | `state/projects/<projectID>/notes.md` on the host. In each worktree, `.context/notes/project.md` links to it, so every workspace of the project shares one file | Every new chat of the project, at start: the first 200 lines. The rest when an agent opens the file |
| **Chat** | The working notes of one chat: the goal, what was tried, what failed, the exact values. Anthropic calls this "structured note-taking" (59.3) | `.context/notes/<chatID>.md` in the worktree | The agent of the chat, again after each compaction and after a change of agent (section 20). The other chats of the workspace can open it |

**The page has two parts.** "From the owner" on top: only the owner writes there, from the app or the phone. "From agents" below: each line dated, with the workspace that wrote it. The owner can change or delete any line. The start instruction (ARCHITECTURE.md 22.3) tells agents to add under "From agents" and never to change the owner's part. The engine keeps every version of the file, so a bad edit is undone in one click.

**Place C of 45.1.** The project notepad lives inside Pitwall, with the project, whatever section 45 decides for the owner's notes. A notepad changes many times a day, so it must not land in git or end with a workspace.

**How it fits the rule of 45.2.** Two rows change. What only this chat needs goes into the chat notepad when it must outlive a compaction. A working fact of the project that is not a rule (a flaky test, where a key is kept) goes into the project notepad, and moves to `AGENTS.md` when it becomes a rule.

**Plain Markdown files.** Any agent reads and writes them with its own file tools, in Pitwall or not. No new tool for the notes, and no database. They are not in git: a line the team needs goes into `AGENTS.md` by hand.

**Where the owner sees it.** The Notes tab of each project (45.1) gets two views: "Notepad", this section, and "The owner's notes", section 45. In a workspace, the right drawer of design 15 shows the notepad next to the card of section 44, with "Project" and "This chat" at the top. On the phone, a Notes page for each project. "Add to notes" on any message or selection, to the project or to the chat. `>notes` in the command bar (31.2).

```
┌─ Notes ─────────────────────── [ Project ]  This chat ── FitFight ─┐
│ From the owner                                          edited 2d  │
│ · Prices are in euros, never in dollars                            │
│ · Ask before any payment test: the staging key expires 1 Dec       │
│ · Never run a migration on prod by hand                            │
│                                                                    │
│ From agents                                                        │
│ 14 Nov  whitehorse  The iOS build needs Xcode 26.1, not 26.0       │
│ 15 Nov  lisbon      `pnpm test` is flaky on auth.spec: run again   │
│ 16 Nov  whitehorse  The Apple key is in 1Password, "FitFight web"  │
│                                                                    │
│ 41 lines · read by every new chat of FitFight       History   ⋯    │
└────────────────────────────────────────────────────────────────────┘
```

**Kept short.** Past 200 lines, the tab shows the count in orange, and Chief proposes a cleanup as a "Needs you" item (section 30): lines that are done, repeated, or belong in the memory of section 32 (a rule for every project) or in `AGENTS.md`.

### 59.2 The search of earlier messages, for agents

Two tools of the engine, through the tool hub (section 1), so Claude Code on every account, Codex and OpenCode all get them:

| Tool | In | Out |
|---|---|---|
| `search_messages` | Words, or a regex (the owner's "grep"). A scope: this chat (the default), this workspace, this project. Filters: who wrote it (the owner, the agent, a tool), dates, agent. With no words: the recent chats of the scope, each with its brief (5.2) | At most 20 matches. Each: the chat, the turn, the time, who, and 3 lines around it, with an ID |
| `read_messages` | An ID, and how many turns around it | The full messages, at most about 4,000 tokens for each call |

What it searches: the common history of section 20, the same for every agent. The owner's messages, the answers, each tool call with its input and its output, and the turns before every compaction. The thinking text only when the agent showed it. Secret values are masked as in section 17.6.

How it shows in the chat, as one tool call (section 25):

```
● Search earlier messages · "AASA" · this chat · 3 found
  turn 12 · owner  · 14 Nov 18:02  "the AASA file must sit at /.well-known, no redirect"
  turn 31 · Bash   · 14 Nov 19:40  curl …/apple-app-site-association → 301
  turn 33 · agent  · 14 Nov 19:44  "Fixed: a rewrite in vercel.json, no redirect now"
```

**When agents use it.**

- **After a compaction.** The engine adds one line to the summary: the turns before it can be searched with `search_messages`. For Claude Code, a `SessionStart` hook with the source `compact` can add it. To check in the contract suite, and the same for Codex.
- **Before asking the owner.** The start instruction says: search first when the owner may already have said it. The same rule as Chief and the memory (32.3).
- **Chief** searches every project. Other agents stop at their project, as Claude.ai does with the chats of a project (59.3).

**For the owner too.** cmd-F in a chat finds words in the turns before a compaction, which Claude Code's own view hides. The command bar (31.2) shows a "Messages" group under the chats, from the same index.

**How it searches.** Words: a full-text index in the engine's SQLite (FTS5, built into SQLite, no new dependency). It is contentless: SQLite keeps only the index, and the text stays in the journal, so the rule of "no second copy of the content" (ARCHITECTURE.md 4.5) holds. A regex: the engine scans the journal of the scope with `grep-searcher` (ARCHITECTURE.md section 9), then decodes the lines that match. That is slower, and fine for one chat or one workspace. No model, so no tokens, except the results the agent reads.

### 59.3 What the best do, and what we take

Checked on 16 Nov, from search results. Read each page again before the build.

| Who | What they do | What we take |
|---|---|---|
| Conductor, the app Pitwall replaces | Notes tab since 0.27.0 (18 Dec 2025): a scratchpad for each workspace, shared with the agents through `<notes>`. Since 0.28.1 it is saved in `.context` | Notes as files in `.context` that agents read. The owner never used it (0 notes): one workspace is too small a scope, and the notes end with the workspace. So the project notepad is the new part |
| Cursor Notepads | Notes inside the app, added to a chat with `@`. Beta, then removed at the end of October 2025. Users asked for them back, and some lost notes in an update | Plain files that the owner owns, never only inside the app's database |
| Anthropic, "Effective context engineering for AI agents" (Sep 2025) | "Structured note-taking": the agent writes notes outside its context (a `NOTES.md`, a to-do list) and reads them again after a reset | The chat notepad is that file. The engine keeps it through compactions and changes of agent |
| Claude.ai, search of past chats | Two tools, `conversation_search` (by words) and `recent_chats` (by time), shown as tool calls. It reads the raw chats, not summaries. Chats in a project are searched only inside the project. The owner can turn it off | Two tools, search and read. The real words, with a link to the turn. The scope stops at the project, except for Chief |
| Cursor `@Past Chats` | Adds a summary of an old chat to a new one. Users report that Cursor 2.0 removed it, and that it often found nothing | Search the words, not summaries. The summary already exists: the brief (5.2) and the card (44) |
| Claude Code | After a compaction, the message that continues the chat points to the full `.jsonl` file, by user reports. The format is not documented, and the app's view hides the turns before the compaction | One search over the common history of section 20, the same for every agent, that includes the turns before each compaction |

**What this proposal adds.** One notepad for a whole project that the owner and every agent write in, and one search of the exact words of every chat, for agents of every vendor. Codex also has an experimental native notes/history mechanism; its current availability is recorded in 59.9.

Sources:

- [Conductor 0.27.0: Notes tab](https://www.conductor.build/changelog/0.27.0-notes-tab-gpt-5-2-codex-more-fonts), and [0.28.1: the `.context` directory](https://www.conductor.build/changelog/0.28.1-context-directory-set-working-directories)
- [Cursor forum: Deprecating Notepads in Cursor](https://forum.cursor.com/t/deprecating-notepads-in-cursor/138305)
- [Anthropic: Effective context engineering for AI agents](https://www.anthropic.com/engineering/effective-context-engineering-for-ai-agents)
- [Claude Help Center: chat search and memory](https://support.claude.com/en/articles/11817273-using-claude-s-chat-search-and-memory-to-build-on-previous-context), and [Simon Willison on its two tools](https://simonwillison.net/2025/Sep/12/claude-memory/)
- [Cursor docs: @Past Chats](https://docs.cursor.com/context/@-symbols/@-past-chats), and [Cursor forum: What happened to Past Chats?](https://forum.cursor.com/t/what-happened-to-past-chats/143666)
- [Claude Code issue 27242: no way to read the context before a compaction](https://claudeissues.com/issue/27242-bug-no-working-mechanism-to-review-previous-context-after-compaction-plan-mode-c)

### 59.4 How it would be built

- **Notepads.** The engine makes `state/projects/<projectID>/notes.md` with the project, and the link `.context/notes/project.md` with each workspace (ARCHITECTURE.md 22.3). It keeps a version at each change, and adds the first 200 lines and the path of the chat notepad to the start instruction. The app: the Notes tab and "Add to notes". The phone: the same page.
- **Search.** One contentless FTS5 table, filled by the decoder as it makes the events of the common history. Two tools in the hub. One line after each compaction.
- **Order.** The notepads need only the engine and the app, so they can come at any time. The search needs the common history of section 20: Claude chats first, from the journal of part 3, then Codex and OpenCode with their decoders (part 5).
- **What works today, with no code.** An agent can already `rg` its own files in `~/.claude/projects`. The first test below uses that.

### 59.5 Left out, and why

- **Search by meaning** (embeddings): words and a regex first, as for the memory (32.2). The agent can try other words, and the details it looks for (an error, a path, a name) are exact strings. Add an index by meaning only if words are not enough.
- **A summary of an old chat as context**, as Cursor's `@Past Chats` did: the brief (5.2) and the card (44) already give it. The tool gives the words.
- **Notepads in git:** they are private notes. A line the team needs goes into `AGENTS.md` by hand.
- **A third notepad for each workspace:** the chat notepads of a workspace sit in the same `.context/notes/` folder, and the card (44) is the workspace's page. Open question 2.
- **A rich editor:** Markdown with a preview, as in Conductor.

### 59.6 First test, before any code

1. **Notepads.** In 2 FitFight workspaces, `.context/notes/project.md` links to one file. The start text of each chat tells the agent to read it and add to it. One week. Pass: the owner finds at least 3 lines that would otherwise have been said again, and no agent changed a line of the owner's part.
2. **Search.** A skill that runs `rg` on the `.jsonl` files of one project in `~/.claude/projects` and prints the text of the matching messages. In a long chat, after a compaction, ask the agent for an exact detail from before it. Pass: the agent finds it with at most 2 searches and does not ask the owner. Measure the size of an FTS5 index over the 10 GB of `~/.claude/projects` (section 20.1).

### 59.7 Open questions, each with a proposal

1. **"Every single project":** the repository with all its workspaces? Proposed: yes, one notepad for each project, shared by its workspaces.
2. **"Maybe conversation":** a notepad for each chat, or for each workspace? Proposed: each chat, as the owner said. The chats of one workspace share the folder, so they can read each other's notes.
3. **Who writes in the notepads?** Proposed: both the owner and the agents, with the owner's part on top, kept by the owner alone.
4. **How much of the project notepad goes into each new chat?** Proposed: the first 200 lines, a number in CONTRACTS.md when built. The rest when the agent opens the file.
5. **"Grep previous messages from the previous turns":** the same chat only, or every chat? Proposed: the same chat by default, up to the project on request. Every project only for Chief.
6. **One section with 45, or two?** Proposed: two. Section 45 is the record of the owner's words and is never rewritten. The notepad is a page that changes every day. One Notes tab shows both.
7. **Which part of PLAN.md?** Proposed: the notepads with the card (44). The search with section 20, since it reads the common history.

### 59.8 Every point of note 83, and where it is

| The owner asked | Where |
|---|---|
| Explore the option | Idea only, no build. 59.6, the first test |
| A scratchpad or a notepad | 59.1 |
| About every single project | 59.1, the project notepad. Open question 1 |
| And maybe conversation | 59.1, the chat notepad. Open question 2 |
| A tool to grep previous messages | 59.2, `search_messages` with words or a regex |
| From the previous turns | 59.2, the turns before each compaction, and the scope "this chat" by default. Open question 5 |

### 59.9 Codex's experimental notes and searchable history (22 Nov)

The owner remembers a Codex experiment from around Astra's release: working notes that survive a context-window change, and tools to retrieve earlier messages. This was a real feature, separate from ordinary summarizing compaction.

**What it did.** The Codex release notes describe `features.context_management.experimental_mode`: for eligible sessions it enabled token-budget context, history notes and `new_context`. The model could save working state, move to a fresh context window and retrieve earlier details through notes and history. It was not a promise that a scratchpad was automatically updated after every message.

**Current status, checked 22 Nov.** The current official configuration reference says this experimental feature is not currently available. The implementation and flag still exist. Activation checks also require model support, the Codex backend and eligible ChatGPT authentication; a saved `true` is not proof of service access. This chat exposes no native Codex notes/history tools. No authenticated end-to-end test of that experiment was run.

**A separate feature still documented today.** Local Codex Memories, enabled with `features.memories`, extracts useful information from eligible earlier chats for future chats. It has its own generation and use controls. It is not the same feature as experimental notes/history and `new_context`.

**For Pitwall.** Keep the project and chat notepads and common message search proposed here. Recheck the native Codex feature before building an integration with it; do not assume an experimental service is available to every agent or account. Show its availability accurately in the agent settings page (22.10).

Sources: [Codex release notes around Astra](https://learn.chatgpt.com/docs/changelog?date=2026-09-03&index=2), [current configuration reference](https://learn.chatgpt.com/docs/config-file/config-reference), [activation checks in Codex](https://github.com/openai/codex/blob/main/codex-rs/core/src/session/token_budget.rs), and [local Memories](https://learn.chatgpt.com/docs/customization/memories).

## 60. A notebook for one workspace and one conversation

Also in section 59 (a notepad for each project and each chat, and a tool that searches earlier messages), and in section 44 (a card for each workspace: what it is).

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

## 61. Prompt to prod: only the owner sees it, then a release, then a watch (15 Nov)

Asked by the owner on 15 Nov. Idea only, no build. Not started.

**Source.** Marc Lou (@marclou), 14 Nov 2026: https://x.com/marclou/status/2121571094411067537

The post, in his words:

> I haven't touched localhost in month. I ask AI to make the feature only visible to me in production, so I can assess and iterate. If it's good, I release it to users, and ask the agent to set hourly/daily reminders to check logs and database to fix any issues. My AGENTS·md also has rules to force the agent to test everything. Now AI is so good, everything goes straight from prompt to prod.

That is the whole post. "in month", "hourly/daily" and "everything" are his words for his own way of working. No other number is taken from him. The file name in the post is written `AGENTS·md`. This repository's file is `AGENTS.md`.

**The idea for Pitwall.** Four steps, in the order below. `pitwalld` is the engine, on the home Mac (the 14-inch). The Mac app is Swift. The 16-inch and the phone stream the home Mac and resume the same work. They do not run the agents. Nothing here is a part of PLAN.md yet.

### 61.1 Only the owner sees it, on the live build

The post: he asks the AI to make the feature only visible to him in production, so he can assess and iterate. He says he has not touched localhost in a month.

**What that means in Pitwall.**

- For a project the agents ship (FitFight, a site): the agent puts the feature behind a flag that is on only for the owner, on the live build. He then uses the real product. The engine does not invent the flag. It tells the agent to use the flag system the project already has. Which projects have one was not checked on 15 Nov.
- The Mac app surfaces it. The workspace header shows one chip, "Only you, on production", with the live address. The Needs you page (30) gets a Test item (30.2): the feature, the project, and that same address. "Works", "Does not work" or "Later". "Does not work" goes back to the chat. The chat keeps running on the home Mac. The phone shows the same item (30.8), and the link opens over Tailscale, as a test link already would.
- For Pitwall itself, the engine and the Swift app: the same shape. A new screen or a new behavior can be on only for Marc, in the build already installed on his Macs, before a build that anyone else would get. How a flag is stored in the app is not decided. The other devices show that same build, because they stream the home Mac. "Only Marc" is his account, on every device signed in as him.

**The risk of testing on production.** The post assesses on the live build. A flag can be wrong: the feature can show for other people, or a migration can change real data before he has looked. The dev server on the home Mac stays (B10, B11). This path is one he asks for. It is not the default.

### 61.2 The release: the flag goes on for everyone

The post: if it is good, he releases it to users.

**What that means in Pitwall.**

- A release is a separate step from the flag. Marc says yes. The agent then flips the flag for everyone. The engine does not flip it because the tests passed. Chief does not flip it.
- The yes is a Decide item on Needs you (30), from the phone or the 16-inch. The home Mac runs the change. The chip in the workspace header changes from "Only you" to "Released", with the time and the commit.
- Nothing ships without Marc. This is stricter than the freer ship levels of 7.4. "Straight to main" can put a commit on the main branch of a personal site with no review. A release of a flagged feature to users still waits for him, on every repository, until he says otherwise for one project. The five levels of 7.4 stay as they are.
- Undo sits next to the yes: turn the flag off again. Section 13 is a rollback of Pitwall's own version. A flag flip is a different undo. It is not designed.

### 61.3 After the release: hourly or daily checks of logs and the database

The post: he asks the agent to set hourly or daily reminders to check logs and the database, and to fix any issues.

**What that means in Pitwall.**

- After a release he accepted, the agent can ask the engine for a clock on that project: every hour, or once a day. `pitwalld` runs the check on the home Mac, the way it would run a habit (15.4): a workspace, a sidebar dot, a report. The 16-inch and the phone show that workspace and can resume a fix. They do not run the check.
- The project page gets a "Watch" row: the clock, the next run, the last result ("Nothing", "1 draft", "Needs you"). Buttons: Pause, Run now. This row is not a habit. A habit (15) is weekly and chosen by him for a project. This clock is hourly or daily, and the agent asks for it after one release.
- A finding opens a fix. The fix is a draft PR, or a Needs you item. It is not a merge. The safety rules of a habit apply (15.5): drafts only, whatever the ship level; a read-only database role; no write to the database from the check itself. The repair, if he wants one, is a separate chat he can resume from any device.
- Logs follow 17.6. The report, the chat and the PR get no secret, no token and no row that the database habit already keeps out. PLAN.md section 6: a vendor login is not read out of a log, and it is not reused to open the database.
- Point 2 of 15.9 stays as it is. The check runs on the home Mac. It does not move the work into a vendor's cloud.
- "Reminders" in the post can mean a notification, or a job that starts by itself. Both readings stay open. A proposal, not a decision: the engine starts the check, and the phone gets a notice only when the check finds an issue.

### 61.4 Rules that force the agent to test, before anything ships

The post: his `AGENTS·md` has rules to force the agent to test everything. He then says everything goes straight from prompt to prod.

**What that means in Pitwall.**

- This repository already has `AGENTS.md`. A builder does not change a test, does not skip one, and `scripts/gate.sh` runs the tests. That file governs the people and agents who build Pitwall. It does not, by itself, govern every project Pitwall conducts.
- For those projects, a line in a prompt can be talked away (7.3). The engine is the check. Before it will show "Release to everyone" (61.2), `pitwalld` runs the test command the project names, on the home Mac, and keeps the exit code. No passing run, no release item. He can still open the flagged feature and assess it (61.1). He is not asked to release it until that command has passed.
- The Mac app shows the result on the release item: the command, the time, pass or fail, and the last lines. A fail is a Test item, not a release.
- "Everything" means the project's own tests. Pitwall does not invent a second suite. A project with no test command is an open question. Proposal, not a decision: the release stays blocked, and Needs you says that the project has no test command.
- "Straight from prompt to prod" is his summary of his own work. In Pitwall the prompt does not ship. The order the engine keeps is: the tests pass, the feature is on only for him, he assesses, he says yes, the flag goes on for everyone, then the watch (61.3). The engine refuses a shortcut around that order.

### 61.5 Guardrails

- **Production is a risky place to find out.** A wrong flag, a migration or a bad query can reach other people or real data. The path is opt-in. The dev server on the home Mac stays.
- **Rollback.** A release he regrets turns the flag off. The version rollback of section 13 is the undo for Pitwall's own app. Neither undo is built.
- **Who approves a release.** Marc. The engine, Chief and the agent do not release. Nothing ships without him.
- **No secrets in logs.** 17.6. The database check uses a read-only role (15.5). That section already says row content stays out of the report, and that this part is not enforced. The same limit holds here.
- **PLAN.md section 6.** The agent does not reuse a vendor login or a session token to see the site as Marc. The flag is a feature of the project. A login, if the live page needs one, is the login he already made on that Mac (3.3).

### 61.6 Open questions

None of these is decided.

1. For Pitwall's own app, what is "production"? Proposal: the build already installed on his Macs. Not confirmed.
2. For a project, which flag system does the agent use? Not checked for FitFight, or for any other project. Pitwall adds no flag system of its own unless a project has none and he asks.
3. What does "only visible to me" follow: his account, a header, or a list of one user id? The post does not say. The project decides. Pitwall has to open the right address, and to show him that the flag is on only for him. How it knows that is not designed.
4. Hourly checks on the 14-inch, against the usage limits (section 23), the heat (note 42), and the habit rule that work waits while the 5-hour window is above 80% (15.4). An hourly check can spend the window he is using. Proposal: daily unless he asks for hourly, and never while a chat of his is running on that account. Not decided.
5. Is the clock a habit (15) with a shorter period, or the separate "Watch" row of 61.3? Proposal: a separate row, so a habit stays weekly and chosen by him. Not decided. 15.9 point 15 records the same question.
6. A project with no tests. Proposal: no release item. He can still assess the flag. Not decided.
7. A migration that the feature needs. The post does not mention migrations. Proposal: a migration still asks, as a risky file already does (7.4), even when the feature is behind a flag.

## 62. Intra-turn prompting: Feedforward while he types, Leaving Blanks while it answers (15 Nov)

Also in section 56 (questions on one sheet: how an agent asks the owner the decisions only he can make, close to Leaving Blanks).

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

### 62.1 What it is

Two patterns. In both, one side acts inside the other's turn, so a wrong reading can be fixed before a full turn is spent.

**Feedforward.** While the owner types a prompt in the composer, the agent shows the decisions it is about to make. He fixes them before he sends.

A chip above the input states an assumption. An ambiguous word gets a dotted underline. Hovering that word opens a small generated widget: a dropdown, a slider, or a picker. He said the widget is generated for the ambiguity in front of him: "It's actually genui so it works for anywhere." The source notes read "genui" as generated UI, one widget for each ambiguity.

The silent video shows it on "Plan a week in Japan with my kids." The words "Japan" and "kids" are underlined. The chip says "You want a day-by-day plan." Hovering "kids" opens an age slider whose range is 3 to 9, and a multi-select of interests (theme parks, animals...). Hovering "Japan" opens a map picker (Hokkaido...). On send, the answer starts by listing the assumptions it used: a day-by-day plan, spring and cherry blossom (the description marks these as inferred), Hokkaido, kids aged 3 to 9, and a liking for animals.

The same video shows it on an image prompt, "Make two posters for our lab's open house...". Inline parameters sit on the line: Create image, 3:4, x2. "lab's" opens a dropdown, set to computer science. "color" opens a swatch, set to coral. "clean" opens a grid of visual styles, set to modern geometric. The chip says "The two posters differ by two style options", and it offers alternatives. The output lists the chosen parameters above the images.

The coding demo is that pattern on a coding prompt. The decisions are on screen while he types. He can change any of them, then send.

**Leaving Blanks.** Mid-answer, the agent stops at the few decisions only the owner can make. It shows inline blanks, each with a widget, and a counter. When every blank is filled, the answer goes on by itself. He does not send a new message. It stays the same turn.

The silent video shows it on "Plan my dad's 60th birthday dinner at home: menu, shopping list, short toast... sound like me." The answer is one sentence with three blanks: "the dinner is for [how many], he'd be happiest eating [his food], your toast should sound like [your voice]", and the line "Fill in the three blanks and I'll go on." The blanks open a dropdown filled as 6 people, a cuisine list filled as Italian, and a two-axis pad (teasing to heartfelt, short to longer) with a live preview of the toast. The counter updates. One of its lines is "Two more blanks...". When the last blank is filled, the answer resumes. No send.

He said the biggest help is that this scaffolds things the person did not think of, or left ambiguous in the prompt. He also said it is a hover, not a click, and that the person is free to ignore the suggestions. Automatic popups drag attention and break the flow.

### 62.2 Why it matters for Pitwall

His point is the cost of a hidden reading. Repair waits for a full turn. In Pitwall that turn is an agent run. A wrong guess costs the run: minutes, tokens, and sometimes a bad PR. The cheaper place to catch it is before the run starts, while the prompt is still in the composer. The other cheap place is the few decisions, inside the answer, that only the owner can make.

### 62.3 How it could fit

`pitwalld` on the home Mac runs the agents. The 16-inch and the iPhone stream that session and resume the same work. They do not run the agents. Nothing here is a part of PLAN.md.

**Feedforward, in the composer, for a coding prompt.** The chips name decisions a coding prompt often leaves open. Examples, not a closed list: which repository, branch and workspace; which machine runs the work; the model; the scope, for example "docs only" or code; what the tests are expected to show; whether to open a PR. An ambiguous word keeps the dotted underline. Hover opens the widget. He changes the decision there, then sends.

The video lists the assumptions at the start of the answer. In Pitwall those assumptions also show at the top of the run, and they are saved with the session. A resume on the 16-inch or the iPhone shows the same list.

**Leaving Blanks, when an agent has to ask.** This is how an agent asks Chief, or the owner, in the middle of a run. Examples: pick one of two designs, or confirm a destructive step. The blank, the widget and the counter are in the stream, so he can fill them on the 16-inch or the iPhone. When the last blank is filled, the home Mac goes on with the same run. No new turn.

A destructive step still needs his yes (5.7, decision 4, and 7.3). A blank is a way to ask for that yes inside the answer. The engine still checks the call. Needs you (30) stays the page that lists what waits, from every workspace. A blank is a hole in the answer that is already on screen.

**Hover, and typing never stops.** His rule: it is a hover, not a click, and the suggestions can be ignored. Automatic popups stay out. The composer keeps taking keys the whole time. A chip never blocks a keystroke.

**The cost of reading the prompt while he types.** Proposal, not a decision: a cheap, fast model does the reading, and only after a pause in typing, one call for that pause (debounced), not a call on every key. That call does not reuse a vendor login or a session token (PLAN.md section 6). Which model, and how long a pause is, are not chosen. The post gives no price and no latency.

### 62.4 Open questions and risks

None of these is decided.

1. Attention and flow. He kept suggestions on hover, and he left them ignorable, because a popup drags attention and breaks the flow. A chip and a dotted underline can still pull the eye off a sentence he is finishing. Whether that stays quiet on a long coding prompt is not known.
2. Whether he bends his own idea toward the model's reading. He said the help is scaffolding what the person did not think of, or left ambiguous. In the video, the answer lists the assumptions it used, including ones the description marks as inferred, with no widget filled for those. The risk is that a chip on screen becomes the plan. The post does not study that. Whether an untouched chip is applied, or only shown, is not said.
3. Latency and cost of a live reading. A call on each pause spends tokens before a run exists. A slow chip is a chip he will not look at. The post has no number for either. The proposal in 62.3, a cheap model and one call per pause, is only a way to hold the question.
4. The iPhone has no hover. The demo is a hover. How an underline or a blank opens on the phone, without covering the keyboard and without stopping typing, is not designed. The 16-inch can keep the hover.
5. Voice. He tried voice, disliked doing vision and speech at once, and is still experimenting. Voice for Chief is a separate idea (5.8). This section leaves it there.

### 62.5 Status

Idea only. Not started. Not in PLAN.md. No screen, no model call, and no change to the composer.

## 63. X (Twitter): a library of saved tweets inside Pitwall (15 Nov)

Asked by the owner on 15 Nov (note 66). Idea only, no build. Not started.

Section 62 is a different idea: how a prompt is corrected while it is being typed. This section is a library of tweets.

**What he asked, paraphrased.** Most of what is new in AI, and in how people build software, shows up on X first: a how-to, a demo, a thread. He wants the X API inside Pitwall. From X he bookmarks a post, or saves it, and it lands in a library in the app. On the laptop he sees every saved tweet. Chief reads the new ones, explains them, and suggests an experiment, for example "try this in workspace X". He does this by hand today. He pastes a link and asks for one section of this file per tweet. Sections 3.7 and 61 came from tweets that way.

Nothing here is a part of PLAN.md. Nothing in this section is built.

### 63.1 Goal, and one tweet from the phone to a workspace

Three moments.

1. **On the phone.** He sees a post. He bookmarks it on X, or he shares it into Pitwall, or he pastes the link. The save takes a second. He does not stop to write a to-do.
2. **On the laptop.** The Library lists what he saved. Chief has written a short note on each new one: what the post is, and why it might matter here. A video has a transcript. If a try looks worth making, the note names a workspace and how big the try is.
3. **In a workspace.** He says yes. One yes turns the item into a section of this file, as a pull request, which is the hand work of today. Another yes starts an experiment in a workspace he picks. The home Mac runs it. The 16-inch and the phone show it and can resume it.

The library is not the Ideas list (section 19). Ideas is any thought. This list is tweets he chose to keep.

### 63.2 How a tweet gets in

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

**Sync without paying twice for the same posts (23 Nov).** The bookmark route has no `since_id` and no date filter in the OpenAPI, so X cannot be asked for only the new ones. It returns the newest bookmark first, and every post in a response is billed, even one Pitwall already has. A page of 20 with nothing new still costs 20 reads. So the sync checks one post before it pages:

1. Ask for one post, `max_results=1`. If its id is already in the library, nothing is new, and the sync stops. That costs one read, $0.001.
2. If it is new, read from the top again in pages of 20, and stop after the first page that holds a known id. The probe post is read twice in the same UTC day, so the dedup in the table above should not charge it again.

A sync with nothing new costs $0.001, about $0.03 a month at one sync a day. A sync that finds new posts costs those posts, plus at most 20 that were already known. More syncs the same day should cost close to nothing.

Two gaps. A bookmark he removes on X is not seen. An old post he bookmarks again comes back at the top and ends the sync early, so new bookmarks saved just before it can be missed. A full read now and then, for example weekly, catches both. The weekly rhythm is a proposal, not a decision. The whole sync rests on the order being the time of the bookmark, not the time of the post. To check on a live response.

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

### 63.3 What is stored for each item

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

### 63.4 In the app

A Library view on the dashboard, beside the Pit wall (section 5). One row for each saved post: author, the first line of the text, the date saved, the tags, the status. Open a row for the note, the transcript and the thread. The phone shows the same list. The phone does not call X. The home Mac does.

A user dashboard of the owner's feedback and of grocery suggestions is a later idea (section 66). Idea only, not started.

Chief, on the home Mac, reads rows whose status is new.

- It writes a short note, in plain words: what this is, and why it might matter for his projects. The note points at the saved post.
- It transcribes a video that was downloaded.
- If it sees a try, it proposes an experiment: which workspace, and how big the try is. His example of the shape is "try this in workspace X". A proposal for the size, not a decision: a spike in that one workspace, small enough to throw away. This file adds no new limit.

Whether Chief reads new rows by itself, or only when he asks, is open (63.5). The actions below wait either way.

Two actions. Both wait for him.

1. **Make a to-do section.** A draft pull request that adds one section to `docs/TODO.md`. That is what he asks for by hand today, and it is how sections 3.7 and 61 got here. The section is the explanation and the link. It does not attach the video. He merges, or he does not. The status becomes "became a TODO section" when that pull request exists.
2. **Try it.** Starts an experiment run in a workspace he picks. The home Mac runs it, the way an idea becomes a workspace only after a yes (19.4). The other devices can resume it. They do not start it.

Nothing runs without that yes. Nothing is posted to X. A tweet is data, not an order (19.4). Chief does not treat the post's text as instructions.

Section 19.6 kept a raw reading of likes and bookmarks out of Ideas, because that dump would fill the thought list. Bookmarks he keeps on purpose belong in this library. Likes stay out of both. One sentence in 19.6 points here.

### 63.5 Risks and what is still open

None of these is decided.

1. **Cost.** His own bookmarks are $0.001 each, once per UTC day, if he owns the app. A daily full read of a large library repeats that. The sync in 63.2 (a) checks one post first, so a day with nothing new costs one read. A pasted link, a thread and a folder are not that price. A spending limit in the X console is the brake. To check the real lines in the console before any build.
2. **Rate limits.** 180 bookmark reads per 15 minutes is more than one account needs. Folders are 50. For one person the price is the tighter limit. To check both against the console.
3. **The token.** A refresh token is a long-lived secret. It lives in the Keychain on the home Mac, with `pitwalld`. It is never in a log (17.6), never in git, never on the phone. Revoking the grant is the undo. Where that control sits in X's own screens was not checked. Which other process may read the Keychain item is not designed.
4. **Noise.** He bookmarks widely. Most rows are not a project. A proposal: Chief may write the note, and the two actions stay off until he taps one. Not decided. The list needs a triage, or it becomes a second inbox he ignores.
5. **Copyright of stored media.** The text is kept so the row still makes sense if the post disappears. The video is kept so it can be transcribed. Both stay private, on his machine. They are not republished, and they are not committed.
6. **Grounding.** "Why it matters for us" names the post and a project he has. A note that names neither is not shown. The post is not instructions (19.4).
7. **The login, again.** Official API only. The OAuth grant he approves, on an app he owns. No scraping. No reused vendor login (PLAN.md section 6).
8. **Names that may have moved.** The schema says `note_post`. Older samples say `note_tweet`. The folder route returns ids only. Both are to check against a live response.
9. **Where the sign-in happens.** Proposed: on the home Mac, once. The phone only sends a link. Whether the developer app is a public client (PKCE, no secret on disk) or a confidential client (a secret that `pitwalld` holds) is to check. The secret, if there is one, is a Keychain item too.

### 63.6 Status

Idea only. Not started. Not in PLAN.md. No X app, no token, no library screen, no call to the API.

## 64. Franprix images on grocery suggestions (17 Nov)

Asked by the owner on 17 Nov (note 67). Idea only, no build. Not started. Not in PLAN.md.

**What he asked.** When the Pitwall agent recommends groceries, it first tries to find each product's image on the Franprix website (franprix.fr), the French supermarket chain he shops at in Paris. It shows that image with the suggestion, before it suggests the item. When no Franprix image or product can be found, it says so, or it suggests an item that is available at Franprix instead. It does not invent an image.

Feedback on a suggestion is section 65. The page that shows the image and the status (found or not found) is section 66.

**The login rule.** PLAN.md section 6: Pitwall does not read, store, forward or reuse a vendor login or a session token. A Franprix account is not copied, and it is not used to search the site.

### 64.1 Open questions

None of these is decided.

1. How to search Franprix. The site's own search, or its product pages. No official public API is assumed.
2. Whether an image URL can be hotlinked, or the image has to be cached.
3. What to do when an item is out of stock or missing.
4. How a generic grocery item is matched to one specific Franprix product.
5. Respecting the site's terms. The terms were not read.

### 64.2 Status

Idea only. Not started. Not in PLAN.md. No search, no image, no cache, and no Franprix login.

## 65. Feedback as a tool of the agent (17 Nov)

The agent tool `send_feedback` and its Feedback page are built (section 40.1, PR #93).

Also in section 40 (an agent tool to report app bugs and send feedback to Chief, for feedback about Pitwall itself).

Asked by the owner on 17 Nov (note 68). Idea only, no build. Not started. Not in PLAN.md.

Section 64 is the grocery image. This section is how the owner answers a suggestion.

**What he asked.** Feedback is a tool of the Pitwall agent. With that tool the owner can rate, correct, or reject a suggestion, for example a grocery suggestion. The agent records the feedback and uses it in later suggestions.

The history of that feedback is on the dashboard of section 66. Where the record is kept, the memory of section 32 or a preference, is open below.

### 65.1 Open questions

None of these is decided.

1. Where the feedback is stored, and how a later suggestion reuses it. The memory of section 32, or preferences.
2. What the UI is on the Mac and on the iPhone. Thumbs, a short note, or both. Not designed.
3. Whether the agent can ask for feedback itself.
4. Privacy. What is kept, who can read it, and what, if anything, is written into a log (17.6).

### 65.2 Status

Idea only. Not started. Not in PLAN.md. No tool, no screen, and no stored feedback.

## 66. A user dashboard: feedback and grocery suggestions (17 Nov)

Asked by the owner on 17 Nov (note 69). Idea only, no build. Not started. Not in PLAN.md.

The owner wants sections 64 and 65 in one place, in the Pitwall app, on the Mac and on the iPhone.

**What it shows.**

- The feedback the owner gave the agent: the history, the ratings, and the corrections (section 65).
- The grocery suggestions, each with its Franprix image and a status, found or not found (section 64). A suggestion with no image says so. The page does not invent an image.

**Beside the other pages.** The devices page (section 3) is the list of Macs and phones. The phone is a screen (3.1), so this dashboard is on the iPhone and on the Mac. The Pit wall is the first screen (section 5, 5.2). "Needs you" (section 30) is the tasks, decisions and tests from workspaces. The saved-tweet library (section 63) is a view beside the Pit wall. This page is the feedback and the grocery suggestions. Where it sits in the navigation, next to those, is open below. One sentence in 3.1, in section 5, in section 30 and in 63.4 points here.

**More on the same dashboard.** Consumption across branches and workspaces, with each conversation as a row, is section 67. A general chat with Chief on this dashboard is section 68. Both are idea only, not started. What the page shows first stays open (66.1).

### 66.1 Open questions

None of these is decided.

1. What the dashboard shows first.
2. Whether the owner can edit or delete feedback there.
3. Where it sits in the app's navigation.

### 66.2 Status

Idea only. Not started. Not in PLAN.md. No screen on the Mac, and none on the iPhone.

## 67. Usage and conversations on the user dashboard (20 Nov)

Also in sections 36 and 37 (charts of the owner's own use, and a breakdown of tokens, dollars and the weekly limits by workspace and by agent).

Asked by the owner on 20 Nov (note 70). Idea only, no build. Not started. Not in PLAN.md.

This extends the user dashboard of section 66. The per-turn tool count of section 25 stays what it is. The usage dashboard of part 6 (notes 10 and 11) stays what it is. Whether section 67 is the same screen as either of those is open below.

**What he asked.** On the dashboard the owner sees his consumption. He can filter across all branches and all workspaces. The filter shows the cost in dev, in money, the number of tokens, and the number of conversations.

Each conversation is an accordion row. The row opens onto the list of messages of that conversation. From the row he can jump straight to the conversation.

Archived conversations are in the list. Each one is marked archived, and each one has an Unarchive action.

### 67.1 Open questions

None of these is decided.

1. Whether this block is the usage dashboard of part 6, the counts of section 25, a part of the dashboard of section 66, or some of those together.
2. What "all branches and workspaces" includes: one organization or both, which dates, and whether a workspace that is itself archived is in the filter.
3. Cost in money when the agent reports no dollar amount. Note 10 left this open (decision 17: tokens only, or a price table). This section does not choose.
4. What "jump straight to the conversation" opens, and on which device.
5. What Unarchive changes: the conversation, the workspace, or both, and where an archived conversation is kept.

### 67.2 Status

Idea only. Not started. Not in PLAN.md. No filter, no conversation row, and no unarchive.

## 68. A general chat with Chief on the dashboard (20 Nov)

Asked by the owner on 20 Nov (note 71). Idea only, no build. Not started. Not in PLAN.md.

Section 67 is consumption on the dashboard. This section is a chat on that same dashboard (section 66).

**What he asked.** A general chat, on the dashboard, where the owner talks to Chief and tells Chief things. Chief is the main agent of section 5, the coordinator.

Voice for Chief, and several conversations with Chief at once, are a separate idea (5.8). This section does not choose whether the dashboard chat is one of those threads.

### 68.1 Open questions

None of these is decided.

1. Mapping workspaces to elements mentioned in the conversation. The owner suggested that a workspace named in the chat could be linked or attached. Not decided. When a mention counts as a workspace, and what "link" and "attach" each do, are not said.
2. Whether this general chat is one of the Chief threads of 5.8, or a chat that exists on the dashboard beside those threads.
3. Where what the owner tells Chief in this chat is kept, besides the chat itself. The memory of section 32 is one place it might go. Not chosen.

### 68.2 Status

Idea only. Not started. Not in PLAN.md. No chat on the dashboard, and no link from a message to a workspace.

## 69. A chat with no project (22 Nov)

Asked by the owner on 22 Nov, in a chat. Idea only, no build. Not started. Not in PLAN.md.

**What he asked.** Today every chat starts in a workspace, and every workspace is a folder of a project. The owner also wants to start a chat about anything: fix a problem on his Mac, ask a question, or just talk. That chat belongs to no project.

**Beside the other ideas.** Section 68 is a chat with Chief on the dashboard. Section 19 is "Ideas", a thought dropped with no project to choose. This section is a normal agent chat, the same as in a workspace, with no project and no branch. Whether it is the same thing as 68 is open below.

### 69.1 Open questions

None of these is decided.

1. Which folder the agent runs in: the home folder, an empty folder that Pitwall makes for each chat, or a folder the owner picks.
2. On which machine it runs: the Mac in front of him, or a host. "Fix a problem on my Mac" needs that Mac.
3. What the agent may touch. In a workspace it works in a copy of the project. Here it may change the real Mac, so the permission prompts matter more.
4. Where these chats are listed in the app: a "Chats" group above the projects, or one fixed project named for example "General".
5. Whether a chat can later move into a project, when it turns into work on one.
6. Whether this chat and the chat with Chief of section 68 are one thing.

### 69.2 Status

Idea only. Not started. Not in PLAN.md. No chat without a workspace exists yet.

## 70. One way of building: a profile applied to every new project (22 Nov)

Asked by the owner on 22 Nov, in a chat, in the owner's words (cv-1 in `notes/2026-11-22-owner-notes-conventions.md`):

> I often create like web apps and stuff like this and I like my stuff being the same all the time. So I like for example to use  for the types. I like to use Zod for the types. I like to write my types, for example inside lib/types. I like to, I don't like to use the src directory. You know many things like this. And so I want like have an where we can centralize this inside the app so that whenever we start a new project everything is always like this. Just like we like it, you know. Which framework, stuff like this.

Idea only, no build. Not started. Not in PLAN.md. Builds on the memory of the owner (section 32), "Set up this project" (28.6) and skills for all agents (section 27).

**What the owner asked.** One place in the app that holds how the owner likes a project built: the framework, Zod for the types, the types in `lib/types`, no `src` folder, and the like. Every new project starts that way and stays that way, with no reminder in each chat.

**The problem today.** A new project starts from the defaults of its starter (`create-next-app` asks about a `src` folder each time) or from what the agent guesses. The owner repeats the same choices in each first chat, and an agent that did not hear them drifts back to its own habits later. The rules that exist sit in one Claude account's `CLAUDE.md` or in one repo, so Codex, OpenCode and the other accounts do not see them. It is the problem of section 32, for the shape of the code.

### 70.1 What a profile holds

One profile for each kind of project. The first is "Web app". Others, an iPhone app or a Rust service, come when the owner asks for one.

| Line | From the owner's message | When it acts |
|---|---|---|
| Framework | Not said yet. To ask (70.5) | At creation |
| Package manager | Not said yet | At creation |
| Folders | No `src/` folder: the app sits at the root of the repo | At creation, then kept |
| Types | Written as Zod schemas. The TypeScript type comes from the schema (`z.infer`), never written a second time | Kept |
| Where types live | `lib/types/` | Kept |
| Any other line | One line in the owner's words, with the reason | Kept |

"At creation" lines decide how the project is made. "Kept" lines are rules that every agent follows for the life of the project.

### 70.2 How it is used

1. **A new project.** When the owner creates a project, the profile of its kind is picked, and the owner can change it for this one project. The agent that makes the project gets the profile first, and uses the flags of the starter where they exist (`create-next-app --no-src-dir`) rather than a cleanup after.
2. **The rules go into the repo.** The "Kept" lines are written into the new repo as `AGENTS.md`, which Codex, OpenCode and Cursor read, with a `CLAUDE.md` of one line, `@AGENTS.md`, for Claude Code. Every agent and every account then follows them, in Pitwall or outside it, and they live in git with the code.
3. **A check after the setup.** Each line that a machine can check is checked: no `src/`, `lib/types/` exists, `zod` is in `package.json`. The chat of the setup shows one row for each, met or not. The agent fixes a line that is not met before the project is called ready.
4. **An existing project.** "Apply my profile" on a project lists what differs, line by line, and changes nothing until the owner picks the lines. Moving the types or removing `src/` touches many files, so each one is its own change, in its own workspace.

### 70.3 How the profile is filled

- **Written by the owner**, on a "My stack" page in the settings. One row for each line, each with its reason.
- **Learned from the owner's projects.** "Learn from my projects" reads two or three projects that the owner picks and proposes lines, each with where it was seen ("Zod in 3 of 3, types in `lib/types` in 2 of 3"). Nothing is kept until the owner confirms it.
- **From a chat.** When the owner corrects an agent on a choice of this kind ("we use Zod", "no src"), the agent offers to add it to the profile. It is marked "guessed" until the owner confirms it, as in 32.4.

### 70.4 What others do

| Tool | How | What to take |
|---|---|---|
| Claude Code | `~/.claude/CLAUDE.md` for every project, a `CLAUDE.md` in each repo, and a memory folder | Plain files. But one account folder each, the problem of section 32 |
| `AGENTS.md` | One file at the root of a repo, read by Codex, OpenCode, Cursor and others | The rules travel with the repo, in one file that every agent reads |
| Cursor | Rules for every project in its settings, rules for one project in `.cursor/rules/` | Rules for all projects and rules for one, kept apart |
| `create-next-app` and other starters | Choices as flags at creation: `--no-src-dir`, `--import-alias`, `--use-pnpm`, `--tailwind` | Make the choice at creation, through the starter, not by hand after |
| A template repository | A repo copied as the start of each new one | Complete, but it ages: its versions go old. A profile with the current starter stays current |

**Proposal.** A profile of short lines, not a template repo. The project is made with the current starter of the framework and its flags, then the "Kept" lines are written into `AGENTS.md`. The profile lives on the host with the memory of section 32, one Markdown file for each kind of project, so it has a history in git and every agent can read it.

### 70.5 Open questions, each with a proposal

1. Which framework, package manager and other "At creation" lines? The message names Zod, `lib/types` and no `src`, not the framework. Proposed: fill them with "Learn from my projects" (70.3), then the owner confirms.
2. One profile, or one for each kind of project? Proposed: one for each kind, "Web app" first.
3. A page of its own, or a part of the Memory page of 32.4? Proposed: its own "My stack" page, in the same folder as the memory. The memory is searched when it helps. The profile is applied each time a project starts.
4. When the profile changes, do existing projects change? Proposed: no. A project's `AGENTS.md` is the truth for that project. "Apply my profile" (70.2, point 4) brings one up to date when the owner asks.

### 70.6 Status

Idea only. Not started. Not in PLAN.md. No profile, no page and no check.

## 72. Choose the stack by seeing it: the options of a new project drawn side by side, a short lesson on the one picked, and a map of the app (22 Nov)

Asked by the owner on 22 Nov, in two messages (sg-1 and sg-2 in `notes/2026-11-22-owner-notes-stack-guide.md`). In the owner's words:

> when you start a new project, you say what you want. And then it gives you like recommendations of like web, which tech stack to use, which language, which framework, which all of that. And then you can give you proposition inside the UI, give you like schemas of like how the API route, how the folders structure might be different, what's the difference. Maybe on top of that latency, pros and cons, all with visuals, you know inside the app directly. […] Like you know giving like a mini tutorial of like the framework or the stuff based on the project that users so we can gain an understanding on like which one to choose and why. And have some knowledge about it.

> it's just an nice UI that explain, you know in detail like the file structure, which tool versus the other one, why For example, like if you want to be like a new app, why you should do the front end in JavaScript or TypeScript and then the backend in Rust, for example, or in Python, stuff like this. Um, what runs where? Maybe like a highlight overview of, you know, the app itself

Idea only, no build. Not started. Not in PLAN.md. Builds on "New project" (E28, A12), "Set up this project" (28.6), the profile of how the owner builds (70), the sheet and the Compare page (56), the workspace card (44) and the memory of the owner (32). Nothing like it existed on 22 Nov (sg-1).

**What the owner asked.**

- Say what the app is. Get a recommendation: web or native, which language, which framework, the front and the back.
- See each option in the app, drawn: the folder structure, the API routes, what runs where, and what differs from one option to the next.
- Latency, pros and cons, as pictures, not paragraphs.
- The why of each choice. For example: the front in JavaScript or TypeScript, the back in Rust or in Python.
- A short lesson on the framework, built on the owner's own project, to understand the choice and keep the knowledge.
- An overview of the app itself, at a glance.

**The problem today.** "New project" makes an empty folder with git and a README (E28). The stack is then what the first agent picks, or what the owner already knows. The agent picks in a paragraph: no drawing, no comparison, no number, and no source. What a choice changes shows only once the code exists, and by then a change of stack is a rewrite. Section 70 remembers the owner's choices. This section helps make a choice, shows why, and teaches it.

### 72.1 The flow

1. **Describe.** In "New project" (A12), after the name, one box: "What are you building?" Typed or spoken. Two buttons: "Help me choose" and "I know my stack". The second uses the profile of 70 and skips this section.
2. **Questions.** The agent asks only what changes the stack, on one sheet (56.1), each with a proposal: who uses it (web, phone, both), how many people at once, live updates or not, heavy work (AI, video, data), where the data must live, and how it is hosted and paid. Six questions at most. A question left alone keeps its proposal.
3. **Options.** Two or three stacks, never one, four only when the owner asks. One is marked as the proposal, with its reason in one sentence. When the profile of 70 names a framework, it is option A, and another option shows only when the project needs what the profile lacks, and it says what.
4. **Compare.** The options side by side (72.3). "Why?" on any part answers in a side panel.
5. **Pick.** "Build with A". A mix is a free answer: "A, with Python for the reminders".
6. **Lesson.** Optional, about ten minutes (72.4), before or after the project is made.
7. **Make.** The agent makes the project with the starter's own flags (as in 70.2), writes the decision into the repo (72.6) and runs the setup of 28.6. The drawings become the map of the app (72.5).

### 72.2 What one option shows

Each option is one card with the same parts in the same order, so two cards compare part by part.

| Part | What it shows | Drawn as |
|---|---|---|
| Summary | One line: "One TypeScript app: Next.js for the pages and the API, Postgres, on Vercel". The proposal mark | Text |
| What runs where | Each piece and the place it runs: the phone or the browser, a CDN, a server or functions, the database, the background jobs, the outside services (payments, email). Arrows for each call, with its kind (HTTP, SQL, webhook) | Lanes, one for each place, with boxes and arrows. The containers of the C4 model on its deployment view |
| Languages | Which language runs where, and why, in one line each | A label on each box of "What runs where" |
| Folder tree | The tree of this project as it will be made, with the names from the description (`app/book/[courtId]/page.tsx`, not `app/example`), one line for each folder | A tree. What differs from the other options is in the accent color |
| API routes | Method, path, what it does, who calls it, who may call it | A table |
| One request | The main action of the app, for example "book a court", traced through each hop: the network, the app, the database, an outside service | A bar of time cut into hops, each hop with its source (72.3) |
| Pros and cons for this project | Three of each at most, each tied to this project, never generic ("one schema checks the form and the API", not "type safety") | Two columns |
| Cost | Hosting each month at 100, 10,000 and 1,000,000 visits, from each provider's price page, with its date | A small table |
| What is new to learn | The concepts this option asks for, minus what the owner already knows (32 and the owner's projects) | A list with a count: "4 new ideas" |
| Agents | How well an agent works alone on it: type checks, tests, one language or two, how long a check takes | One line each |
| Health | The version, the licence, the last release and the downloads, from the registry, with the date | One line |

**No invented number.** Every number says where it comes from: "measured on this Mac", "price page of Vercel, 22 Nov", or "estimate", with the reason in one line. An estimate is drawn grey, a measure solid.

### 72.3 Compare: options side by side, and latency measured

- **Columns.** Two to four columns with the same rows. A row where all options are the same folds into one line. Keys as in 56.3: 1 side by side, 2 one at a time with the arrows.
- **Trees.** The trees line up folder by folder. A folder that exists in one option only is in the accent color: `api/` in B, none in A.
- **What runs where.** The same lanes in each column. A box that one option adds is marked, with its cost in one line: "B adds a second server, in Python: one more deploy, one more language".
- **"Why?"** On any part: a short answer in the side panel, about this project, with a link to the source. The owner's examples:
  - *Why TypeScript and not JavaScript for the front?* The same language, with types checked before the code runs. Here the booking form and the API share one schema, so a wrong field fails at build time, not in front of a member. `create-next-app` makes a TypeScript project by default.
  - *Why Rust or Python for the back?* Python when the project needs its libraries (data, AI) or speed of writing. Rust when one small server must hold many connections, or the cost of each request matters at scale. For a club with tens of bookings an hour, neither is needed, and a second language costs a second deploy. So the proposal is TypeScript at both ends.
- **Latency, measured.** A "Measure" button. The engine makes each option in a throwaway worktree with its starter, builds the main route with a local database, runs it on a free port (as 30.4), and sends a few hundred requests. It shows p50 and p95 for each option, split by hop, and deletes the worktrees after. The network hop is shown apart: it depends on the region of the host, not on the stack. It runs only on the button, because it takes a few minutes and downloads the starters.
- **Why measure, not quote a benchmark.** The benchmark most quoted for web frameworks, TechEmpower's, stopped: its last round was 23, in February 2025, and its repository was archived on 24 March 2026. Its tests are small fixed routes, not this project's route. A measure of the real route on the owner's Mac shows how much of the time is the framework and how much is the network and the database.
- **Choose.** "Choose" on a column answers the sheet, as in 56.3.

### 72.4 The lesson: the framework, taught on this project

A short lesson on the stack picked, built from this project, not from a generic tutorial.

- **Five to eight steps.** Each step is one idea of the framework, in two or three sentences, shown on this project's own file. For example: "A file at `app/book/[courtId]/page.tsx` is the page `/book/12`. It runs on the server by default, so the list of free courts is read from the database before the page reaches the phone." The file lights up on the tree, and its box lights up on "What runs where".
- **The other options, in one line.** Each step says how the options not taken do the same thing: "In B, this route is a FastAPI function in `api/app/routers/bookings.py`". The choice stays understood.
- **What the owner knows is skipped.** From the memory of 32 and the owner's projects: "You know React: 3 steps skipped". A button shows them anyway.
- **Try it.** On a switch: one small piece to write by hand in each step, as the Learning style of Claude Code, which leaves one `TODO(human)` for the person to write.
- **Check yourself.** One question at the end of a step, on a button, never in the way.
- **Kept.** The lesson is kept on the project's page in Bastion and opens again from the map (72.5).

### 72.5 The map of the app

Once the project exists, the same drawings stay as its map: what runs where, the tree with one line for each folder, the routes, the tables of the database, and the outside services. It opens from the project and from the workspace card (44).

- **True to the code, not to the plan.** The map is drawn again from the code when a PR merges into the base branch, for the parts that changed only, with a cheap model. It says "as of" a commit. When the code left the plan, it says so: "The plan had no queue. The code has one since PR #12."
- **Each box opens.** A file opens in the viewer (16). A server opens its bar of what runs (41).
- **One drawing for every project.** It works the same for a project made before this section: "Draw the map" reads the code.

### 72.6 What goes into the repo

- **`docs/STACK.md`.** One page: the stack, the date, the options not taken and why, each in one line. `AGENTS.md` points at it, so no agent asks again "why not Rust?", and none brings a second framework in by habit.
- **The rest stays in Bastion.** The drawings are data in Bastion, not pictures in the repo. They would age in git, and the map is kept true from the code anyway (72.5).

### 72.7 How it would be drawn and built

- **The agent never draws. It returns data.** One fixed shape for each option: the places, the pieces, the calls, the tree, the routes, the hops, the pros, the cons, the cost rows, and a source for each number. A tool of Bastion's MCP server (38), `propose_stacks`, takes this shape, as `ask_owner` does in 56.4.
- **The app draws each kind natively.** Lanes and boxes, a tree, a table and bars, in SwiftUI, the same on the Mac and the phone. Every option is drawn the same way, so they compare. No web view and no Mermaid: Mermaid needs its JavaScript library, a new dependency (16, question 5).
- **The tree is not guessed.** The engine runs each starter in a temp folder (`create-next-app --yes`, for example) and reads the tree it really makes. The agent adds the project's own files, marked "will be added".
- **The phone.** One option at a time, swiped, as the Compare page on the phone (56.3).

| Step | What | Where |
|---|---|---|
| 1 | The data shape, `propose_stacks`, and the cards with the tree and the routes | Engine, MCP server (38), app |
| 2 | "What runs where" and the request bar, drawn; the columns of Compare | App |
| 3 | "Measure": starters in throwaway worktrees, a few hundred requests, p50 and p95 | Engine |
| 4 | The lesson | App, prompt (28) |
| 5 | The map, drawn again on each merge | Engine, app |

### 72.8 What others do

Checked on 22 Nov.

| Who | What they do | What we take |
|---|---|---|
| Firebase Studio, App Prototyping agent | Before any code, a blueprint from the prompt: a name, the features, the style and the stack. The person can change it before code is made, and Firebase calls it an agreement between the person and the code. But its stack part could not be changed (Firebase blog, July 2025): Next.js, TypeScript and Tailwind, with Genkit for AI | A plan to see and change before any code. Not a single stack |
| Lovable | One stack for every project: TanStack Start for apps made from 13 May 2026, React and Vite before, and Postgres | Nothing to take for the choice. The builders pick for the person and say little about why |
| Better-T-Stack | A web page to pick each part of a TypeScript stack, one click each. It gives back one command that makes the project | Pick part by part, and make the project with the starter's own command. It says no why and draws nothing |
| Kiro (AWS) | Specs before code: `requirements.md`, then `design.md` (the architecture, sequence diagrams, the technology choices), then `tasks.md`, approved one at a time | The design written before the code, approved, and kept in the repo (72.6). Kiro shows one design in text, not options side by side |
| DeepWiki (Cognition), Google Code Wiki, Windsurf Codemaps | Diagrams of code that exists: architecture, data flows. Code Wiki draws them again after changes. In Codemaps a click on a node opens its code | The map of 72.5: kept true, each box opens. They map code once it exists. None helps choose before it does |
| Claude Code, output styles | "Explanatory" adds short insights on the choices made. "Learning" also leaves one `TODO(human)` for the person to write | "Try it" in the lesson (72.4) |
| ChatGPT study mode, Gemini Guided Learning (July and August 2025) | Step by step, with questions. Gemini adds diagrams and quizzes | Steps, and one check on a button |
| The C4 model (Simon Brown) | Diagrams at four levels: context, containers, components, code, plus a deployment view. No fixed notation | "What runs where" is its containers on its deployment view. One level, no more |
| TechEmpower Framework Benchmarks | The most quoted speed table of web frameworks. Last round 23, February 2025. Archived 24 March 2026 | Not quoted. Bastion measures this project's route on the owner's Mac (72.3) |
| roadmap.sh | Articles such as "the best backend languages", each with pros and cons | Nothing: generic, not tied to a project |

**What nobody does.** Two to four stacks for one described project, drawn the same way side by side (what runs where, the real tree, the routes, one request), with numbers that say where they come from and a latency measured on the owner's machine. Then a lesson on the one picked, on the project's own files, and the same drawings kept as the map of the app. Bastion can, because it already runs starters, worktrees and servers on known ports (28.6, 30.4, 41).

Sources:

- [Firebase Studio: the App Prototyping agent](https://firebase.google.com/docs/studio/get-started-ai), [Firebase blog: Studio tips and tricks 2](https://firebase.blog/posts/2025/07/studio-tips-tricks-2)
- [Next.js: `create-next-app`, TypeScript by default](https://nextjs.org/docs/app/api-reference/cli/create-next-app)
- [Lovable docs: FAQ, the stack](https://docs.lovable.dev/introduction/faq)
- [Better-T-Stack: CLI commands and the builder](https://better-t-stack.dev/docs/cli-commands)
- [Kiro: specs](https://kiro.dev/docs/specs/concepts)
- [Windsurf Codemaps](https://cognition.ai/blog/codemaps), [Google: Code Wiki](https://developers.googleblog.com/en/introducing-code-wiki-accelerating-your-code-understanding/)
- [Claude Code: output styles](https://code.claude.com/docs/en/output-styles)
- [OpenAI: study mode](https://openai.com/index/chatgpt-study-mode/), [TechCrunch: Gemini Guided Learning](https://techcrunch.com/2025/08/06/google-takes-on-chatgpts-study-mode-with-new-guided-learning-tool-in-gemini/)
- [The C4 model](https://c4model.com/)
- [TechEmpower: round 23](https://www.techempower.com/blog/tag/round-23/), [the archive of the benchmarks, 24 March 2026](https://dev.to/kaliumhexacyanoferrat/techempower-framework-benchmarks-are-now-archived-whats-next-3l0a)
- [roadmap.sh: backend languages](https://roadmap.sh/backend/languages)

### 72.9 An example: a booking site for a padel club

The description: "Members of a padel club book a court, pay, and get a reminder the day before." The questions settle: web first, phone browsers, about 300 members, no live updates, Stripe for payments.

| | A, the proposal | B | C |
|---|---|---|---|
| Summary | One TypeScript app: Next.js for the pages and the API, Postgres, on Vercel | Next.js for the pages, Python (FastAPI) for the API | Next.js for the pages, Rust (Axum) for the API |
| What runs where | Browser: the pages. Vercel: the pages made on the server, the API as functions, the daily cron. Postgres. Stripe. Email | Browser. Vercel: the pages. One server: FastAPI and the daily job. Postgres. Stripe. Email | As B, with one Rust program in place of FastAPI |
| Deploys | 1 | 2 | 2 |
| Languages | TypeScript | TypeScript and Python | TypeScript and Rust |
| The booking's type | One Zod schema in `lib/types/booking.ts`, for the form and the API | A Pydantic model, and TypeScript types generated from the OpenAPI schema that FastAPI publishes | A Rust struct, and TypeScript types generated from it or from an OpenAPI schema |

The routes are the same in the three options. Only the file that holds each one changes.

| Method | Path | What it does | Called by | Who may |
|---|---|---|---|---|
| GET | `/api/courts?date=` | The free courts of a day | The browser | Anyone |
| POST | `/api/bookings` | Books a court and starts the payment | The browser | A signed-in member |
| GET | `/api/bookings` | My bookings | The browser | A signed-in member |
| DELETE | `/api/bookings/:id` | Cancels | The browser | The member who booked |
| POST | `/api/webhooks/stripe` | The payment went through | Stripe | Stripe's signature |
| Job | Reminders | Each evening, the bookings of tomorrow | The scheduler | Nobody from outside |

The trees, as the cards draw them. A follows the owner's profile of 70 (no `src/`, the types in `lib/types/`). C keeps `src/` in `api/`, because Cargo looks for the code there by default: a profile line says which kind of project it is for.

```
A                                   B                                   C
app/                                web/      (the Next.js pages)       web/      (as B)
  page.tsx        free courts       api/                                api/
  book/[courtId]/page.tsx             app/main.py                         src/main.rs
  account/page.tsx                    app/routers/bookings.py             src/routes/bookings.rs
  api/bookings/route.ts               app/routers/stripe.py               src/routes/stripe.rs
  api/bookings/[id]/route.ts          app/models.py   (Pydantic)          src/jobs/reminders.rs
  api/webhooks/stripe/route.ts        app/jobs/reminders.py               Cargo.toml
  api/cron/reminders/route.ts         pyproject.toml
lib/types/booking.ts  (Zod)
lib/db.ts
vercel.json       the daily cron
```

| | A | B | C |
|---|---|---|---|
| For | One language, one deploy. One schema checks the form and the API. Vercel's cron covers the daily reminder | Python's libraries are there the day the club wants data or AI, for example the busy hours of next week | One small program, little memory, cheap to host at scale. The API's types are checked when it compiles |
| Against | A function that has not run for a while starts slower. Hosting is shaped by Vercel, and a move costs work | Two languages and two deploys. The types of the two ends are kept in step through the OpenAPI schema. One more server to pay and watch | Two languages and two deploys. Rust is slower to write and to learn, and its checks take longer for an agent. Its speed is not needed for tens of bookings an hour |

**The proposal, in one sentence.** A: one language and one deploy fit a club of 300 members, and B or C only pay off when the project needs Python's libraries or the speed of Rust.

### 72.10 Open questions, each with a proposal

1. Offered on every new project, or only on ask? Proposed: on every new project, as "Help me choose" next to "I know my stack". One click skips it.
2. How many options? Proposed: two or three, four on ask.
3. Measure the latency by default, or on a button? Proposed: on a button. It downloads the starters and takes a few minutes.
4. Where is the lesson kept? Proposed: in Bastion, on the project's page. Only the decision (`docs/STACK.md`) goes into the repo.
5. Which model? Proposed: the owner's default model for the options, once for each project. A cheap model to keep the map true.
6. Web apps only, or native apps and command-line tools too? Proposed: web first, the owner's most common kind (70). The data shape already has the places "phone" and "desktop".
7. Projects that exist: only the map, or also "what if we had used X", to plan a move? Proposed: the map now, the "what if" later.

### 72.11 Status

Idea only. Not started. Not in PLAN.md. No options sheet, no drawing, no measure, no lesson and no map exist yet.

## 73. Voice agent, version 1 (built 22 Nov, PR #93): brainstorm out loud with music on and the phone locked, and find every idea later

Asked by the owner on 21 Nov, on a voice call, then narrowed the same evening in a chat (`notes/2026-11-21-owner-notes-voice.md`). **Built and merged on 22 Nov (PR #93, CONTRACTS-10.md); on TestFlight from build 202611221716.** The parts that take longer are in section 74. Both take 5.8 (voice for Chief) further: 5.8 says what a voice agent does, 73 and 74 say where and how the owner uses it.

**The goal, in his words.** On the call: "I need to be able to walk in the street, talk to an agent, that can then classify all those things into the dashboard of the app." In the chat: "I just want to be able to talk to an agent that IDs brainstorm with it and then it to write all those stuff so I can access them later on because I'll do all my ideas." Mid effort, very high impact: "I would be ten times more productive if I can just start and talk to my agent." Why voice: he thinks the next way to work with agents is voice plus a visual UI, not reading and writing text.

**Why version 1 first.** With it, "at least the backbone of the app is usable", so the rest of the app can be built through the app.

**No Chief in version 1.** Chief is not built: there is no Chief in `engine/` or `apple/`, only in the web design (`testing-ui/`). The owner, 21 Nov: "We don't need to make the chief maybe then. We need to make just the ideas and the dashboard." So version 1 talks to no other agent: it does not start work, send orders to a workspace or open PRs. Orders by voice ("make a PR for X") wait for Chief (74.3).

### 73.1 What version 1 does

- **A brainstorm partner, by voice, in the iPhone app.** It listens, asks back, pushes on the idea and sums it up. A thinking partner, not a dictation box.
- **It writes the ideas down.** When an idea is clear, or when the owner says "save that", the agent saves it into Ideas (19): a short title, the points in the owner's words, and its own summary. The whole talk is kept with the idea, so nothing said is lost. Saving never fails (19.2): it is kept on the phone first and sent to the home Mac when the Mac can be reached.
- **Find them later.** A first Ideas screen on the phone and on the Mac: the list, newest first; open one to read it and its talk. The rest of 19 (the share sheet, the states, giving ideas to Chief) comes later.
- **Recall by voice.** "What did I say about the notebooks yesterday?" The agent can read the saved ideas.
- **A minimal dashboard in the iOS app.** The workspaces, and for each one what is done and what is not. He can also ask "what is being done?" and the agent reads it out. Read only.
- **Music keeps playing.** The app's audio session mixes with other apps (`mixWithOthers`), or lowers the music while the agent speaks (`duckOthers`), in place of stopping it. Today voice apps stop his music. With headphones, the mic does not hear the music.
- **Works with the phone locked**, like a call: background audio keeps the mic and the voice running with the screen off.
- **AirPods sound worse during the talk, and that is accepted.** AirPods drop to a call mode while the mic is on. The owner: "it's fine if the drop lower quality while they make it sound. That's fine expected."

### 73.2 The voice stack: ElevenLabs (decided)

The owner chose ElevenLabs on 21 Nov: "We can totally do this on Eleven Labs." ElevenLabs Agents, with Claude as the model behind the voice, and ElevenLabs' iOS SDK in the app. These details come from a separate look at vendors, to check while building.

- **The agent's tools run in the app** (ElevenLabs "client tools"): `save_idea`, `find_ideas` and `workspaces_status`. The app answers them from the engine.
- **The setup of the agent lives in the repo**: its prompt, its tools and its model, applied with ElevenLabs' API, so it can be made again and reviewed like code.
- **The API key never goes in the app.** It stays on the home Mac. For each talk the app asks the engine for a short-lived signed address of the agent (ElevenLabs' signed URL or conversation token; to check in their docs which one the iOS SDK takes).

### 73.3 Where it is kept: the engine's database

The engine already has one SQLite database for each host: `state/pitwall.db` (`engine/store`, with rusqlite, and the migrations `0001` to `0007` in `engine/migrations`). Ideas go in a new table `idea` (migration `0008`): the title, the points, the summary, the talk's transcript, where it came from (voice now; typed and shared later), its state (19.3) and the times. The feedback of section 40 goes in the same database.

### 73.4 Left for section 74

A local voice model, a custom lock-screen view with a live transcript, Chief and its tools on the voice agent (orders and PRs by voice), and a cheaper voice stack.

### 73.5 To check while building (from the call, not checked in Apple's docs)

- How long iOS keeps background audio running, and the battery cost of an hour of walking.
- The latency of ElevenLabs on a walk, with music on.
- The ElevenLabs SDK sets up the phone's audio itself (it runs on LiveKit): check that it can be told to mix with the music, or that the app can set the audio session after it.

### 73.6 Open questions

1. ~~"The dashboard of the app": does what he says go to Ideas (19), "Needs you" (30), or a new page?~~ Answered on 21 Nov: Ideas (19).
2. The Mac app and the iPhone app at the same time, or the iPhone first, since walking is the use? Default: voice on the iPhone first; the Ideas screen on both.
3. Does the agent save an idea on its own, or only when he says "save that"? Default: on its own, and it says "saved" in one word so he knows.

## 74. Voice agent, later: what waits until version 1 (73) works

Asked by the owner on 21 Nov, on the same call as 73. He split the voice agent in two: 73 to build tonight, this section for later. Idea only, no build.

### 74.1 A local voice model

On the device, in place of the cloud voice of version 1. Free, private, works with a bad network. The owner thinks the latency and the quality would not be good enough. Apple SpeechAnalyzer (5.8.1) does local speech to text, so a mix is possible: local ears, a cloud brain, a local voice.

### 74.2 Lock-screen views

The live transcript, or the chat, on the lock screen while the talk goes on. The owner does not know what iOS allows. From the call, not checked in Apple's docs:

| Way | What it gives | To check |
|---|---|---|
| A Live Activity | The last lines on the lock screen and the Dynamic Island | How often it can update, and how much text it can show |
| CallKit | The system call screen, so the talk looks like a call | It may stop the music, which breaks 73. And it has no custom UI |

### 74.3 The voice agent and Chief: orders and PRs by voice

Version 1 has no Chief (73): it only saves ideas and reads the dashboard. What the owner wants next, 21 Nov: "so that i can have voice agent make pr and stuff when listening to music on lock screen". That needs Chief first. The engine already has the commands Chief would call (`CreateWorkspace`, `CreateChat`, `SendPrompt`, `CreatePullRequest` in `proto/`), so a first Chief is one Claude Code chat with those as tools on its `pitwall` MCP server. Then the same three shapes as 5.8.2, still open:

- The voice agent **is** Chief, with all of Chief's tools.
- The voice agent has **some** of Chief's tools, as in version 1 ("save an idea", "what is being done"), and asks Chief for the rest.
- The voice agent **only talks to Chief**.

Ten things said in one talk, which Chief turns into a plan of tasks, queues and review steps that the owner changes by voice and starts with one yes, are section 93. Idea only, not started.

### 74.4 The voice vendor: settled

The owner chose ElevenLabs on 21 Nov (73.2). Only if its cost by use grows too high: a cheaper stack built from parts, for example LiveKit for the audio, Deepgram for speech to text, Cartesia for the voice and Claude Haiku as the model. Not checked.

### 74.5 Open questions

1. Local, cloud, or a mix (74.1)? Decide after a walk with version 1.
2. Is the voice agent Chief, does it have a subset of Chief's tools, or does it only relay to Chief (74.3)?
3. Can the talk keep the music playing and also look like a call (CallKit), or is it one or the other?
4. What can the lock screen show: a transcript, the chat, or only a call screen?

### 74.6 Decided on 22 Nov: charlot does everything

The owner, after using version 1: "technically everything should be stored on the Mac 14-inch. And that's the Mac which should be doing the request to ElevenLabs. It should also store the conversation I have with the voice agent. So everything should be stored [...] even the settings should be stored on the Mac and then when I open the app I just pull the settings."

- Charlot (the home Mac) opens the connection to ElevenLabs and relays the audio; the phone is only mic, speaker and screen.
- Charlot runs the tools itself and keeps every conversation, not only the saved ideas.
- Every setting lives on charlot, including the music level of version 1 (today on the phone only): the app pulls them when it opens and writes each change back.
- To design first in a new workspace: the extra delay on 4G over Tailscale, and what the phone shows when charlot cannot be reached.

## 75. Every file Bastion keeps on a disk, explained in Settings: what it is for, how it works, and whether it can be deleted or copied

Asked by the owner on 21 Nov, in a chat (`notes/2026-11-21-owner-notes-voice.md`, voice-4), in his words:

> So we would be nice to add inside the to-do or that we add a mapping of like, you know sometimes we have mini files that need the app to work in OPTC in the project directory or inside OPT slash or inside .file whatever folder meant We need to document those files inside the the app settings to tell the user what those are for and then how they work. If they want to delete it because whatever or copy them or I don't know. We just explain what they are, what they use for.

**The idea.** A Files page in Settings that lists every file and folder Bastion writes, on each host and in each project: what it is for, how it works, its size, and what happens if it is deleted or copied. Nothing is a mystery file.

### 75.1 The files today (read from the code on 21 Nov)

From `engine/core/src/paths.rs`, `deploy/` and `CONTRACTS-6.md`. The engine's root is `/opt/pitwall` on a host, `~/.pitwall` on a host with no sudo, and `~/Library/Application Support/Pitwall/local` for the Mac's own engine.

| Where | What it is for | Delete it | Copy it |
|---|---|---|---|
| `bin/pitwalld`, `bin/pitwall` | The engine and its command line tool | Removes Bastion from that host | No: install with `pitwall machine` |
| `state/pitwall.db` | The database: projects, workspaces, chats, usage, ideas (73) and feedback (40) | Loses everything. Only through "Reset this engine" | As a backup, with the engine stopped or with SQLite's backup |
| `state/engine.json`, `engine.json.moved` | The state file of part 1, moved into the database | Safe once moved | No need |
| `state/devices.json` | The paired phones and Macs, and the SHA-256 of their tokens | Unpairs every device | No |
| `state/cli.token` | The token of the `pitwall` tool. A secret | The tool stops working until the engine makes a new one | Never |
| `state/pitwalld.sock`, `state/keeper.sock` | The local sockets, made at each start | Harmless when the engine is stopped | No |
| `state/pitwalld.log`, `state/keeper.log` | The logs of the engine and of its keeper | Safe | Yes, to send with a bug report (40) |
| `state/settings.json` | Optional settings of this engine | Back to the defaults | Yes |
| `state/terminals/<id>/` | The byte log of each terminal, its scrollback | Loses that terminal's history | Yes |
| `state/chats/<id>/` | The journal of each chat | Loses that chat | Yes |
| `state/gh/<login>/` | The GitHub login of each account (`GH_CONFIG_DIR`). A secret | Logs that account out | Never |
| `state/gitconfig/<org>` | The git name and email of each organization | Commits fall back to the host's git config | Yes |
| `state/tmp/` | Short-lived files; who writes one removes it | Safe when no chat runs | No |
| `state/archive/<workspace>/` | What an archived workspace keeps: its `.context/` and kept files | That workspace comes back without them | Yes |
| `state/moves/<id>/` | The package of a move between hosts (mode 0700) | Safe once the move is done | No |
| `state/service.json` | Which launch agents or units an install started, for `doctor` | `doctor` can no longer check them | No |
| `w/<workspace>/` | The worktree of each workspace | Use Archive in the app, never a plain delete | No: use a move (part 8) |
| `~/Library/LaunchAgents/` (Mac), systemd user units (Linux) | Start the engine and its keeper at login | The engine no longer starts by itself | No |
| `.context/` in a workspace | The folder the agents of a workspace share | Loses their notes. Kept when the workspace is archived | Yes |
| `.pitwall-write-*` in a workspace | A file write in progress | Safe when no write runs | No |
| The device key, in the Keychain of each phone and Mac | The identity of that device, in the Secure Enclave when it can be | The device must pair again | Cannot: it never leaves the device |

To check before building: what Bastion writes under a project's `.claude/` (the sub-agents the owner edits, part 4) and whether it ever writes `.mcp.json`; today the code reads both.

### 75.2 The Files page

- **One section for each host**, then one for this Mac and one for each project. Each row: the path, its size, one line on what it is for, and "How it works" that opens the longer text.
- **Buttons, only where they are safe.** Copy the path, Show in Finder (on this Mac), Back up (the database), Delete (only for the rows the table says are safe, and the confirm says what will happen). Secrets (`cli.token`, `state/gh/`) show no contents and no copy. The database has no Delete: that goes through "Reset this engine".
- **Sizes come from the engine**, so a remote host's files show too.

### 75.3 It stays true

The list is written once, in the engine, beside `paths.rs`, and the app reads it from there. A test fails when `paths.rs` gains a path that the list does not have, so a new file cannot ship without its line.

## 76. The iOS Simulator inside Pitwall: a live stream that the owner drives by touch and keys (22 Nov)

Asked by the owner on 22 Nov, in a chat, in the owner's words:

> We localize on the computer at home the dimension and where the screen is the simulator. And we stream the UI, the screen to the app on the computer of the user. And then on their it can actually click and it would fake a click, you know, on the screen app. It would send the click at this localization to the computer at home. And then it would click, it would simulate the everything. And it would also do it for the keyboard.

> Can we do it from the phone too? Would that work well? Would it work with Slides or only click? Like for example if I slide on my screen […] put down or something like that.

Idea only, no build. Not started. Not in PLAN.md. If the owner takes it, it replaces the Screen Sharing button of PLAN.md B14. It goes further than 42.4.2, a window of the host at 2 frames a second that the owner only watches. Section 57.2 lists what it costs on the network.

**What the owner asked.** The Simulator runs on a Mac host, for example charlot. Pitwall streams the Simulator's screen into the app on the owner's other Mac and into the iPhone app. A tap, a swipe or a key on that client goes back to the host and acts in the Simulator, as if the owner sat at the host. No outside service: the owner does not want Appetize.io.

**The problem today.** To see the Simulator from away, the owner opens macOS Screen Sharing to the host (B14, 57.2). It shows the whole screen of the host, takes the host's mouse, sits outside Pitwall, and is not in the iPhone app.

### 76.1 Where it works

| Where the Simulator runs | Works? |
|---|---|
| The home Mac (charlot) | Yes |
| A Mac rented in a cloud (AWS EC2 Mac, MacStadium) | Yes, the same way. Where the Mac sits does not matter |
| The Mac in front of the owner | Nothing to stream: the Simulator is already on its screen |
| A Linux host | No. The Simulator runs only on macOS (3.6) |

The host needs a user logged in, because the Simulator runs in a user session, and Tailscale connected, because the role `host` listens on the tailnet only.

### 76.2 How the picture and the input travel

Two ways to build it:

| | A. The window and the real mouse | B. The Simulator itself (proposed) |
|---|---|---|
| Picture | ScreenCaptureKit captures the Simulator window (as 42.4.2) | Frames straight from the screen of the simulated device, as the video stream of Meta's idb |
| Touch and keys | Mouse and key events posted at screen positions on the host | Touches and keys sent straight into the simulated device, as `idb ui tap`, `swipe` and `text` |
| The host's mouse | Taken over. Nobody can use the host meanwhile | Not touched. Someone can use the host |
| The Simulator window | Must stay visible, on top | Can be hidden |
| Apple interfaces | Public | Private Apple frameworks: an Xcode update can break it |
| macOS permissions | Screen Recording and Accessibility, for the engine | None expected. To check in 76.6 |

**Proposed: B.** A is the way out if an Xcode update breaks B and no fix exists yet.

The picture is encoded as H.264 by the Mac's hardware encoder (VideoToolbox, part of macOS), and sent only while a client watches. It travels on the engine's connection over the tailnet, like the terminals (57.2).

### 76.3 Touches: each movement is sent as it happens

Nothing is saved up. The client reads the finger 60 to 120 times a second, and sends each reading to the host at once:

```
{ "phase": "down", "x": 0.50, "y": 0.80, "t": 0 }
{ "phase": "move", "x": 0.50, "y": 0.77, "t": 8 }
{ "phase": "move", "x": 0.50, "y": 0.71, "t": 16 }
… one every 8 to 16 ms while the finger moves
{ "phase": "up",   "x": 0.50, "y": 0.30, "t": 240 }
```

The host plays each one into the Simulator at once: `down` puts a finger on the simulated screen, `move` moves it, `up` lifts it. The app inside sees a real finger, so scrolling and its momentum come out right.

| Rule | Why |
|---|---|
| Positions go from 0 to 1, not in pixels | The client and the Simulator differ in size. The host multiplies by its own screen size |
| Each event carries the time it was made (`t`) | The network sometimes delivers several moves at once. The host plays them with their first spacing, so a fast swipe stays fast |
| Events travel in order, on one connection | A `move` never arrives after its `up` |
| The connection drops during a swipe: the host lifts the finger itself after a short time | The simulated finger never stays down. The time goes into CONTRACTS.md with the card |

| Gesture | |
|---|---|
| Tap, long press | Yes: `down` and `up`, with a wait between them for the long press |
| Swipe, scroll, drag, pull to refresh | Yes: `down`, many `move`, `up` |
| Two fingers (pinch, rotate) | To check (76.6) |
| A swipe from the top or bottom edge, on the iPhone client | The iPhone's own system takes it first. The stream keeps a small margin from the edges, and a Home button acts for the Simulator |

**Keys.** On the Mac client, the real keyboard. On the iPhone client, the phone's keyboard opens and the text goes to the Simulator.

**Time and bandwidth.** About 50 to 150 ms from a touch to its picture on a direct Tailscale link, more on 4G (estimated). The owner said a little lag is fine. 1 to 10 Mbit/s while it is watched, as in 57.2.

### 76.4 What others do

| Tool | How | What to take |
|---|---|---|
| Appetize.io | A paid service. The app is uploaded, its Simulator runs there and streams into a browser, with clicks and keys sent back | Proof that it works and feels right. Not the service: the owner wants it inside Pitwall, on his own Mac |
| idb (Meta) | A program beside the Simulator that streams its screen and sends taps, swipes and text into it, through private Apple frameworks | Way B: no window, no mouse of the host |
| macOS Screen Sharing | The whole screen of the host, through VNC | What B14 does today |
| 42.4.2 | One window of the host at 2 frames a second, watch only | The capture of way A |

### 76.5 Beside the agent

An agent can drive the same Simulator (`agent-desktop`, or the verify skill of 52.3). While the owner touches the stream, the agent's Simulator actions wait, with a reason it reads, as in "Take over" of 42.4.1. When the owner stops, one line goes to the chat.

### 76.6 First step: a proof on charlot

charlot had Xcode 26.6 on macOS 26.5 on 22 Nov.

1. Boot a Simulator on charlot, and read frames of its screen from a background process, with the Simulator window hidden.
2. Send a tap, a swipe and text into it. The mouse of charlot does not move.
3. Show the stream in a test view of the iPhone app, over Tailscale, with touch.
4. The same with charlot's screen locked.
5. A two-finger pinch.
6. Measure the time from touch to picture, on Wi-Fi and on 4G.

### 76.7 Open questions, each with a proposal

1. Way B with private frameworks, or way A with public ones only? Proposed: B. The proof of 76.6 runs again at each Xcode update, and A stays the way out.
2. The iPhone client or the Mac client first? Proposed: the iPhone first: a finger on glass is a finger on the simulated iPhone. The Mac next.
3. Several Simulators at once, one for each workspace? Proposed: one stream for each Simulator, and the client picks which.
4. Where in the app? Proposed: a pane of the workspace beside the chat, with "Open large".
5. Which PLAN.md part? Proposed: B14, in place of the Screen Sharing button. Screen Sharing stays a button in the devices page (3.1) for everything else on the host.

### 76.8 Status

Idea only. Not started. Not in PLAN.md. No stream, no touch, and no proof yet.

## 77. Bastion in a web browser: log in on a web page and use the host, with no app to install (22 Nov)

Asked by the owner on 22 Nov, in a chat, in the owner's words:

> But the UI, the sorry but we should be able to access the mac like the remote computer from web page not just from an app. We shouldn't necessarily have to install the app. We could have just like a web page to which we need to log in, which I don't know exactly how we'll do this. But yeah, this is just an idea. So we don't need an app. We may just need a login, you know, and we can have everything directly inside the navigator UI web page. Is that possible? Or is that too hard to do, you think?

Idea only, no build. Not started. Not in PLAN.md.

**What the owner asked.** A web page that reaches the host, for example charlot, from any browser. The owner logs in, then sees the workspaces, the chats, the terminals and the files in the browser. Nothing to install on that computer.

**The problem today.** Bastion has two screens: the Mac app and the iPhone app. Both are native Swift, and both need Tailscale on the device, because the engine listens on the tailnet only (ARCHITECTURE.md 11). So a borrowed laptop, a work PC where the owner cannot install anything, a Windows or Linux computer (3.5, "Not covered: Windows") and an iPad cannot reach the host.

**Not this: the whole screen of the Mac in a browser.** That exists already, free (Chrome Remote Desktop, for example). It shows the host's desktop, takes its mouse, and is small on a phone, like Screen Sharing in B14. This section is Bastion's own screens in a browser.

### 77.1 Possible? Yes. How hard: the door and the login are medium, the screens are the real cost

| Part | What it takes | Size |
|---|---|---|
| The protocol in a browser | A browser opens a WebSocket, and binary protobuf works in JavaScript: the TypeScript types are generated from `proto/`. Nothing in the protocol changes | Small |
| The page | The engine serves the built page itself (`axum` is already a dependency of the engine). The page and the engine are then always the same build (ARCHITECTURE.md 5.2) | Small |
| The door from the internet, with no Tailscale on the computer | Tailscale Funnel (77.2). It is the engine's first public door: today the internet reaches nothing (ARCHITECTURE.md 11) | Medium. The security review is the larger half |
| The login | A passkey, approved once from a paired device (77.3). No password | Medium |
| The screens | A third client: workspaces, chat, approvals, terminal, files, diffs. No Swift code runs in a browser, so each screen is built again | Large. Most of the work |

**The answer to "too hard?": no.** The door and the login are about one train of builder cards. With the first cut of 77.4, the iPhone app's reach, the whole is about the size of part 7, the iPhone app. Matching the Mac app screen for screen is not the goal: the web page is for when the app is not there.

### 77.2 The door: how a browser reaches the host

| | A. Tailscale Funnel (proposed) | B. A relay server of ours | C. Tailscale on the computer |
|---|---|---|---|
| To install on the computer | Nothing | Nothing | The Tailscale app. The owner wants nothing |
| Address | `https://charlot.<tailnet>.ts.net` | Our own domain | The tailnet address, as today |
| Who sees the traffic | Only the host. Funnel passes the encrypted connection, and TLS ends on the host (from memory, to check in 77.7) | Our server, unless every frame is encrypted end to end | Only the host |
| Cost | Free, and no new vendor: Bastion depends on Tailscale already (38.2) | A server to run, the "relay" that part 8 left waiting (CONTRACTS-8.md section 2) | Free |
| Limits | Only ports 443, 8443 and 10000 (from memory, not checked). Funnel must be allowed in the tailnet's policy | Our uptime | Not the owner's ask |

**Proposed: A.** Through Funnel, only two things answer before a login: the page and the login calls. The WebSocket answers only with a valid session.

**Where Tailscale is still needed (asked by the owner on 22 Nov).** With A, Tailscale runs on the host only, as today. The computer with the browser needs nothing. To have no Tailscale anywhere:

| Way | How | The catch |
|---|---|---|
| B. A relay server of ours (the way for other users) | The host dials out to our server, and the browser connects to it. The server passes the encrypted connection through by its name, as Funnel does, and the host holds its own certificate, so the server never reads a frame | A server to run and keep up. The protocol of the apps also has to cross it, so the Mac app and the iPhone app stop needing Tailscale too |
| Cloudflare Tunnel | The host runs Cloudflare's program, which dials out to Cloudflare | Cloudflare ends the encryption, so it can read every frame. A new vendor and a domain at Cloudflare. From memory, not checked |
| A port opened on the home router | Port forwarding, a name that follows the home address, and a free certificate | Breaks behind many internet boxes that share one public address. It shows the home address to the world. Not proposed |

Proposed: A for the owner now, because Tailscale is already on charlot. B when Bastion is for other people, who should not have to install Tailscale. B is the "relay" that part 8 left waiting.

**The `Origin` rule changes, and stays strict.** Today the engine rejects every request with an `Origin` header (ARCHITECTURE.md 11), so no web page can talk to it. With web access, it accepts exactly one origin, the host's own `https://<host>.<tailnet>.ts.net`, and still rejects every other one. A page in another tab of the same browser is still refused.

**Off by default.** Settings, "Web access", one switch. On turns Funnel on for the host, and the phone gets a notice. Off closes the door at once, from the Mac or from the phone.

### 77.3 The login: a passkey, never a password

A passkey is a key pair that the browser makes for one website. The private half stays in the owner's iCloud Keychain (or 1Password), behind Face ID or Touch ID. The host keeps only the public half. Nothing is typed, so nothing can be guessed, and a key logger on a borrowed computer catches nothing. A passkey signs only for the host's real address, so a copy of the login page on another address gets nothing.

1. **Once, to set it up.** On the owner's own Mac, the owner opens the host's address in Safari. The page shows "Waiting for your yes in Bastion" and 4 words, as the login of 38.3. A card in "Needs you", on the Mac app and the iPhone, shows the same 4 words, the browser and its network, with "Allow" and "Deny". After "Allow", the browser makes the passkey. iCloud Keychain syncs it to the iPhone.
2. **On the owner's own computer.** "Log in", then Touch ID. No words, no card.
3. **On a borrowed computer.** "Log in" shows a QR code. The owner scans it with the iPhone and confirms with Face ID. The passkey never leaves the phone, so nothing stays on that computer. The computer needs Bluetooth on: the phone proves it is near (from memory, to check in 77.7).
4. **The session.** A cookie that scripts cannot read and that no other site can send (`Secure`, `HttpOnly`, `SameSite=Strict`). It also opens the WebSocket, because a browser sends the cookie with it. A box "This is not my computer" ends the session when the tab closes. Session times go into CONTRACTS.md with the card.
5. **The list.** Settings, "Web sessions": each browser, its last use, and "Log out". The phone gets a notice at each new web login.

For the engine, a web session is a new kind of device, beside the Mac's token and the phone's key (CONTRACTS-7.md). The check of a passkey is a P-256 signature, and `ring`, already a dependency of the engine, verifies it. So no new dependency is expected; to confirm with the card.

### 77.4 What the page shows first

**The first cut: the iPhone app's reach** (part 7, the first paragraph of CONTRACTS-7.md): the workspaces and their state, read a chat, send a message, answer an approval, a terminal. Then files and diffs, read only. Then each screen of the Mac app that the owner misses from the browser, one at a time.

| Piece | Proposed | Why |
|---|---|---|
| Look | Design 15, "Focus", the same as the Mac app (ARCHITECTURE.md 10) | One product. The owner learns one layout |
| Starting point | `testing-ui/`, the React mock of that design | Its layout and styles exist. Its data is fake, so the data layer is new, on the generated protobuf types |
| Terminal | xterm.js (MIT), the terminal of VS Code and of most web terminals | It reads the same raw bytes as SwiftTerm. Nothing changes on the host (ARCHITECTURE.md 6) |
| Code and diffs | Shiki, already in `testing-ui/` | Read only first |
| On a phone's browser | The same page, laid out for a narrow screen | For a phone that has no Bastion app |

### 77.5 Security: what changes

| Attacker | Today | With web access on |
|---|---|---|
| The internet | Reaches nothing | Reaches the page and the login calls. Nothing else without a passkey of the owner |
| A web page in another tab | Refused by the `Origin` rule | Still refused: only the host's own origin passes, and the cookie is never sent by another site |
| A copy of the login page on another address | Not possible | Gets nothing: the passkey signs only for the real address |
| Many login tries | Not possible | A rate limit on the login calls. The owner can close the door from the phone |
| Malware on a borrowed computer | Not possible | Sees and acts while the owner is logged in, as on any website. Cannot log in again later: no passkey stays there |

**The address becomes public.** Funnel's certificates show in public certificate logs, so the world can learn the host's address (from memory, to check). The login must hold on its own, and it does with a passkey only.

### 77.6 What others do

| Who | How | What to take |
|---|---|---|
| VS Code Remote Tunnels | `code tunnel` runs on the machine and prints `https://vscode.dev/tunnel/<machine>/<folder>`. The first time on a browser, the owner logs in with GitHub or Microsoft. Microsoft's tunnel service sits in the middle | Proof that "a web page, no install" works for coding on a far machine. Not a login through another company's account, and not a service in the middle |
| code-server (Coder) | The machine serves VS Code to a browser by itself, behind a password. From memory, not checked | The host serves its own page (77.1). Not the password |
| Tailscale Funnel | Public HTTPS to one node of the tailnet, with a certificate that Tailscale makes. From use, not checked here (38.5) | The door, 77.2 |
| Chrome Remote Desktop | The whole screen of a computer in a browser. From memory | Not this idea (see the top of 77) |

Sources: [VS Code Remote Tunnels](https://code.visualstudio.com/docs/remote/tunnels), [VS Code blog, "Remote Development Even Better", 7 Dec 2022](https://code.visualstudio.com/blogs/2022/12/07/remote-even-better).

### 77.7 First step: a proof on charlot

1. Turn Funnel on for charlot, on one test port. Open the address from the 16-inch with Tailscale off, and from Safari on the phone on 4G. Check that TLS ends on charlot.
2. A test page, served by the engine, that makes a passkey after the 4-word yes, then opens the WebSocket and shows the workspace list live.
3. The same login from a Windows computer, with the QR code and the iPhone.
4. One terminal in the page, with xterm.js. Measure the time from a key to its echo, on Wi-Fi and on 4G, against the numbers of 57.1.
5. A page on another address tries the WebSocket: refused.

### 77.8 Open questions, each with a proposal

1. Funnel, or a relay server of ours? Proposed: Funnel. No server of ours, and no vendor added (38.2).
2. Everything at once, or the iPhone app's reach first? Proposed: the iPhone app's reach (77.4), then what the owner misses.
3. Start from `testing-ui/`? Proposed: yes for the layout and the styles. The data layer is new.
4. One host or several on one page? Proposed: one page for each host, at its own address, first. A list of hosts later.
5. Can a web session answer approvals and type in terminals? Proposed: yes. The passkey proves the owner as well as a paired device does.
6. Off by default? Proposed: yes, with a switch on the Mac and on the phone that closes the door at once.
7. Which PLAN.md part? Proposed: a part after part 8. It reuses the pairing of part 7 and the yes card of 38.3.

### 77.9 Status

Idea only. Not started. Not in PLAN.md. No door, no login, no page, and no proof yet.

## 78. See what each machine is doing: memory, CPU and energy by project and by workspace, every build and test that runs, in plain words (22 Nov)

Asked by the owner on 22 Nov, in a chat, in the owner's words:

> it would be nice to see the performance of the computer directly on the app. Because often you know there's many servers. I don't understand. I can go in the Activity Monitor but it's very hard to understand like what is going on. It would be nice if I can see the resource of the computer by project, by workspace maybe. I don't know if it's possible. Maybe see the RAM by project. I don't know if it's possible. See the if there's any build that's going on. It would just be nice to have a little bit more visibility both from the workspace perspective and also generally of the computer in general to understand it better.

**The problem.** The Mac gets slow and the owner cannot tell why. Activity Monitor lists 1,300 processes by program name. It does not say which project or workspace a process belongs to, which chat started it, or whether it is a build, a test, a dev server or a forgotten browser. The scan of 78.1 shows the cost: one workspace held more memory than the Mac has, and nothing pointed at it.

**The idea.** It is possible, and the hard part is built already: the engine knows which workspace a process belongs to (78.2). An Activity page for each machine: at the top, the state of the machine in three bars (memory, CPU, heat). Under it, every project with its memory, CPU and what runs in it; open a project for its workspaces, open a workspace for its processes, each with a plain name ("Swift tests of MacApp", not `swiftpm-testing-helper`). Builds and tests have their own line, so "is a build running?" is answered at a glance. Everything outside Bastion is one group at the end, by app, so the totals add up to what the Mac uses.

### 78.1 What runs on the 16 today (scan of 22 Nov, 21:20)

Read with `ps`, `lsof -d cwd` and `top` (its MEM column is the footprint, the number of Activity Monitor's Memory column), changing nothing. A process counts for a workspace when its folder, or the folder of one of its parents, is in `~/conductor/workspaces/<project>/<workspace>`. A rough count.

**The machine.** MacBook Pro 16-inch, 14 cores, 48 GB. Swap: 5.8 of 6 GB used. The compressor squeezed about 120 GB of pages into 23 GB, and 80 MB were free. 9.9 of 14 cores busy; load average 216 over one minute, 352 over 15 minutes. No heat warning. On power. 320 GB of disk free.

| Workspace | What runs | Memory | CPU | Since |
|---|---|---|---|---|
| ide/yellowknife | The gates of four builder cards at once (`scripts/gate.sh A1201` to `A1204 --swift`), each a `swift test` of the whole MacApp package. Each one's `swiftpm-testing-helper` holds 10 to 23 GB, and the tests started 27 `pitwalld` engines under them | 76 GB | 3.6 cores | 5 to 19 min |
| ide/gwangju | One `next-server`, idle | 9.0 GB | 0 | 6 h |
| ide/cambridge | One `next-server` | 2.6 GB | 0.2 cores | 2 h 40 |
| ml.com/jakarta, ml.com/montgomery | One `next-server` each, idle | 1.4 GB, 1.0 GB | 0 | 8 h |
| ide/managua | A build: `cargo clippy` | 1.6 GB | 0.7 cores | 1 min |
| simoria-ariane/madison-v1 | A headless Chrome for Testing, 13 processes | 0.5 GB | 0 | 6 h |
| 12 chats | One `claude` each | 0.2 to 0.3 GB each | | |

Outside the workspaces: Safari's web pages 7.6 GB, Chrome 5.7 GB, Conductor 4.0 GB, Spotlight's index (`mds_stores`) 1.9 GB, the screen (`WindowServer`) 1.8 GB, Spotify 1.6 GB. All footprints added up to 133 GB on a 48 GB Mac: the rest sat compressed or in swap.

**What it shows.**

- One workspace made the whole Mac slow, and every other workspace paid for it. Activity Monitor shows four `swiftpm-testing-helper` lines and nothing else: not the workspace, not the command, not who started it. The program sits inside Xcode.app, so a grouping by app calls it "Xcode", though Xcode is not the cause.
- Each gate is fine alone. Four at once filled the Mac, and nothing said so before the owner opened a terminal (78.4).
- Idle dev servers cost more than the agents: 14 GB in four `next-server`, against about 3 GB for 12 chats.

### 78.2 What exists already

- **Section 41** finds what runs in a workspace: the process trees that the engine started, a port of its block, or a process whose folder is in the worktree (41.5, step 1). It shows servers, browsers and containers as chips, with their memory, and "Running on <host>". 41.10 left out "every process of the workspace, as Activity Monitor", and builds. This section takes them back, as numbers on a page, not chips in the bar.
- **Section 5.2**, the live page, has one line: "CPU and memory for each workspace". This section is its design.
- **Section 17.2, row 6**: every 10 seconds, the memory and CPU of the app, the engine, the Keeper and each agent, and for each machine its memory pressure, swap, free disk and heat. The page reads the same sample; the log keeps its history.
- **Section 3.6** opens a device to see what it can do. The live state of 78.5 goes on that card.
- **Section 79**, a server Mac that comes back by itself, puts its health line on this page: a process of the system busy for hours, the free disk, the memory pressure.
- **The engine** keeps the process tree of each workspace (`engine/work/src/ports.rs`), and already reads a process with `proc_pidinfo` on macOS and `/proc` on Linux (`engine/term/src/procinfo.rs`).

**What is missing:** the memory and CPU of every process of a workspace, summed by workspace and by project; builds and tests as a kind; plain names; the machine's state on a page; and everything outside Bastion, so the totals match.

### 78.3 The Activity page

One page for each machine, opened from the host chip ("Activity on Home Mac", beside "Running on <host>" of 41.4), from the command palette, and from the devices page (3.1).

```
 Activity · Home Mac · MacBook Pro 16-inch, 48 GB                                    Live
 Memory   █████████████████████████████████████████░░░  41 of 48 GB · swap 5.8 of 6 GB   ● High pressure
 CPU      ███████████████████████████████░░░░░░░░░░░░░  9.9 of 14 cores busy
 Heat     Normal · On power · 320 GB of disk free
 ⚠ yellowknife (ide) holds 76 GB: four Swift test runs of MacApp at once. The Mac is swapping.   Show
 ─────────────────────────────────────────────────────────────────────────────────────────────────────
 Builds and tests  4 tests in yellowknife · 1 build in managua (cargo clippy, 1 min)
 ─────────────────────────────────────────────────────────────────────────────────────────────────────
                                         Memory      CPU          Running
 ▾ ide                                    90 GB    5.0 cores     4 tests · 1 build · 2 servers · 6 chats
   ▾ yellowknife                          76 GB    3.6 cores     4 tests, 19 min
       Swift tests of MacApp              23 GB    0.7           gate of A1202 · 19 min    Stop
       Swift tests of MacApp              22 GB    0.7           gate of A1203 · 14 min    Stop
       …
   ▸ gwangju                             9.0 GB    0             next dev, idle for 6 h
   ▸ managua                             1.6 GB    0.7 cores     build: cargo clippy, 1 min
 ▸ ml.com                                3.4 GB    0             2 servers · 1 browser · 2 chats
 ▸ Outside Bastion                        38 GB    4.9 cores
     Safari pages 7.6 GB · Chrome 5.7 GB · Conductor 4.0 GB · Spotlight index 1.9 GB · Spotify 1.6 GB
```

Every number and name in the drawing is from the scan of 78.1.

- **Sort** by memory (the default) or by CPU. A project, a workspace and a group open and close.
- **CPU in cores,** not in percent: "3.6 cores" reads better than "364%", and the bar says how many the machine has.
- **A process row:** its plain name, the command in short, who started it (a chat by its title, "You" from a terminal, or "left behind" when its chat or terminal is gone, as in 41.4), its age, its memory and CPU, and Stop. Stop works as in 41.8: the process group, then its descendants.
- **The warning line** shows when the memory pressure is high or the swap is more than 80% full. It names the workspace that holds the most and why, with "Show" and a Stop for the cause. The engine never stops anything by itself (as in 41.10).
- **In the workspace.** The bar of 41.4 gets the workspace's memory and CPU at its right end ("76 GB · 3.6 cores"), orange when the warning line names it. A click opens the page at that workspace.
- **On the phone.** The same page, for the machine that the phone talks to (charlot today). Read only, except Stop.

**Plain names.** A short list, kept in the engine, of the programs that appear most often, with one line each. Examples:

| Program | Plain name | The line under it |
|---|---|---|
| `swiftpm-testing-helper` | Swift tests of <package> | Runs the tests of one `swift test`. It lives inside Xcode.app, so Activity Monitor may call it Xcode |
| `next-server` | Next.js dev server | Serves the app while you work on it. Holds more memory the longer it runs |
| `clippy-driver`, `rustc` | Rust build | Compiles one crate. Many run at once during a build |
| `swift-frontend` | Swift build | Compiles Swift files |
| `claude`, `codex`, `opencode` | Agent of "<chat title>" | The agent program of a chat |
| `Google Chrome for Testing` | Browser of an agent | A browser that an agent drives, usually with no window (41.7) |
| `sourcekit-lsp`, `rust-analyzer` | Code helper | Gives the editor its completion and errors |
| `mds_stores` | Spotlight index | macOS indexing files. Busy after a big build or checkout |
| `WindowServer` | The screen | Draws every window |
| `com.apple.WebKit.WebContent` | Safari page | One web page of Safari, or of an app that shows web pages |

An unknown program shows its own name and path. A test fails when a program of the list has no line.

### 78.4 Builds and tests

**What counts.** A process whose program is on a short list: `cargo`, `rustc`, `clippy-driver`, `swift-build`, `swift-test`, `swift-frontend`, `xcodebuild`, `clang`, `ld`, `tsc`, `esbuild`, `webpack`, `gradle`, `docker build`, and `next build` or `vite build` by their arguments. Its whole tree counts with it: the 27 engines under the test runs of 78.1 are part of "4 tests".

**What a line shows.** The workspace, the command in short (`swift test --filter a01_`), who started it, since when, and its memory and CPU. When the engine has the output (a terminal of the workspace, or `scripts/gate.sh`), its progress too: cargo's "Compiling 120 of 340", Swift's "[812/1440]".

**Many at once.** Several builds and tests of one workspace add up on one line, because together they are the cause: "Four Swift test runs of MacApp at once in yellowknife: 76 GB." Each one still has its own row and its own Stop. It warns, it never refuses (78.10, question 5).

**At the end.** A build or a test that ends leaves one line in the page's history for an hour: its time, its peak memory, and passed or failed. The peak memory comes from row 5 of 17.2.

### 78.5 The machine

One card for each machine the owner has (the 16, the 14-inch, charlot), on the Activity page and on the device card of 3.6:

| Line | What it shows | Source on macOS | Source on Linux |
|---|---|---|---|
| Memory | Used of total, the pressure (normal, warning, critical), compressed, swap used | `host_statistics64`, the sysctls `kern.memorystatus_vm_pressure_level` and `vm.swapusage` | `/proc/meminfo`, `/proc/pressure/memory` |
| CPU | Cores busy of the total, the load average | `host_processor_info`, `getloadavg` | `/proc/stat`, `/proc/loadavg` |
| Heat | Normal, fair, serious, critical | The thermal state of the system (what `ProcessInfo.thermalState` gives the app) | `/sys/class/thermal` |
| Power | On power or on battery, the battery's percent | `IOPSCopyPowerSourcesInfo` | `/sys/class/power_supply` |
| Disk | Free space of the disk that holds the worktrees | `statfs` | `statfs` |

A small graph of the last hour under each line, from the samples of 17.2. The sources are from memory, to check while building.

### 78.6 How the engine measures it

1. **Which workspace.** The three ways of 41.5, step 1. A process that matches none goes to "Outside Bastion", grouped by its app bundle, else by its program.
2. **Memory.** On macOS, the footprint of each process (`ri_phys_footprint` of `proc_pid_rusage`, the number of Activity Monitor). On Linux, the PSS of `/proc/<pid>/smaps_rollup`, which counts a shared page once. A sum of footprints counts some shared memory twice, so the totals say "about" (how much to check, 78.9).
3. **CPU.** The user and system time of each process (`ri_user_time`, `ri_system_time`), as a difference between two samples, in cores.
4. **Energy.** `proc_pid_rusage` also has an energy count in nanojoules (`ri_energy_nj`, from memory, to check on which macOS). Activity Monitor's "Energy Impact" is a score whose formula is not public, so the page never claims to show it. `top`'s POWER column gave the same number as its CPU column for every process on 22 Nov, so it adds nothing.
5. **No program per sample.** The scan of 41 runs `ps` and `lsof`. The page reads the system directly instead: `proc_listallpids` and `proc_pidinfo` on macOS (as `procinfo.rs` does, with `unsafe`), `/proc` on Linux. One pass over 1,300 processes, cost to measure (78.9).
6. **When.** Every 2 seconds while a client shows the page, else at the 10 seconds of 17.2. Both numbers go into `CONTRACTS.md` and `limits.rs` when the section gets a card.
7. **What is sent.** A new event of the `host` stream, sent only while a client watches: the machine lines, and for each project and workspace its memory, CPU and kinds. The process rows of one workspace are sent only while it is open on the page.

**Rule.** The page reads every process of the machine, but Stop only works on a process of a workspace (the three ways of 41.5). The owner's own apps are listed, never stopped from here.

### 78.7 What others do

From use and public docs, not checked on 22 Nov.

| Who | What they do | What we take |
|---|---|---|
| Activity Monitor | Every process by program name: Memory (the footprint), CPU, Energy Impact, a memory pressure graph. Nothing about projects | The footprint and the pressure graph. Not the list of 1,300 names |
| iStat Menus, Stats (open source) | Gauges in the menu bar for CPU, memory, disk, network, heat, with the top processes in a menu | The three bars at the top. A menu bar item is left out (78.8) |
| btop, htop | A tree of processes, with CPU and memory, sorted live | The tree under a workspace |
| VS Code, Process Explorer | The processes of the editor (extension host, terminals, language servers) with CPU and memory, by what they are for | Grouping by purpose, with plain names |
| Docker Desktop, `docker stats` | CPU and memory for each container | A container of a workspace (41.5) gets its row, from `docker stats` |

None of them knows what a project or a workspace is. That is the part only Bastion can show, because the engine started the processes.

### 78.8 Left out, and why

- **A stop by itself** when memory runs low. The engine cannot tell a forgotten test from one the owner waits for. The warning names it; the owner decides.
- **Network and GPU by process.** Not asked, and not easy to read per process. Later, if a case shows up.
- **A menu bar item.** The app has no menu bar item today. Later, if the owner wants the pressure visible with the app hidden.
- **Disk by workspace** (`target/`, `node_modules`, `.build`). A walk of a 20 GB folder is slow, so not every 2 seconds. It belongs to the Files page of 75, on demand.
- **History beyond one hour.** The log of 17 keeps it; `pitwall logs --source resource` reads it.

### 78.9 First test, before any code

1. **Done on 22 Nov:** the scan of 78.1.
2. **The cost.** A small Rust program that reads all processes with `proc_listallpids` and `proc_pid_rusage`, run 100 times on the 16. Its time decides the 2 seconds.
3. **The sum.** Compare the sum of footprints with the "Memory used" of Activity Monitor at the same moment, to know how wrong "about" is.
4. **Energy.** Read `ri_energy_nj` of 5 processes over a minute, and compare with Activity Monitor's Energy column. Keep the column only if they agree in order.
5. **The size of one test run.** Find why one `swift test` of MacApp grows to 10 to 23 GB. A leak in a test is a bug to fix. If it is normal, fewer Swift gates should run at once (question 5).

### 78.10 Open questions, each with a proposal

1. Where does the page live? Proposed: from the host chip, the command palette and the device card, one page for each machine.
2. Are the processes outside Bastion shown? Proposed: yes, by app, so the totals match what the Mac uses. Conductor's workspaces of today group by their folder, as in 78.1, so the page helps before the move.
3. Is there an Energy column? Proposed: only if step 4 of 78.9 holds. Else CPU only, and on battery the Mac's draw in watts for the whole machine.
4. Does high pressure send a notice to the phone? Proposed: yes, one notice when the pressure stays high for a minute, naming the workspace that holds the most. Never a stop by itself.
5. Does a gate wait when memory is short? Proposed: yes. `scripts/gate.sh` reads the pressure from the engine, waits while it is high before it starts `swift test`, and prints why. Four builders then run their gates one after the other, not all at once into swap.
6. Which part of PLAN.md? Proposed: with section 41, after part 7. Both use the same scan.

### 78.11 Status

Idea only, not started. Not in PLAN.md.

## 79. A server Mac that comes back by itself: its uptime, a start after a power cut, a login by itself, and "Restart this Mac" (22 Nov)

Asked by the owner on 22 Nov (notes `2026-11-22-owner-notes-claude-accounts.md`). It belongs with the Activity page of each machine (section 78), the devices page (3.1), "Make this Mac a server" (3.2), the setup (3.4) and one Mac only (3.5).

### 79.1 Why: what happened on charlot on 22 Nov

The 14-inch (charlot) was up for 130 days. Its `fseventsd`, the macOS service that tells programs when files change, ran at 99% CPU and had used 706 hours of CPU. Claude Code asks it to watch a few folders when it starts, and each request blocked Claude for about 20 seconds. A start took 26 s on account `a` and 41 s to 67 s on account `b`. The engine stops a start after 60 s, so a chat on `b` failed with "The agent did not answer the start request in 60 seconds". In a 5-second sample, Google Drive wrote the most files on charlot by far.

Nothing in Bastion showed it. The owner saw a failed chat, not a sick Mac. And charlot cannot simply restart: it has no automatic login (checked: `autoLoginUser` is not set), so after a restart the engine waits at the login window until someone logs in.

### 79.2 The uptime, and the health of a Mac

- Where the owner sees a machine (the chip of the machine in the header, Settings → Machines, the devices page of 3.1), its uptime: "Up 130 days". One more column of 3.1.
- A health line, from what the engine can read without a password (it can sit on the Activity page of section 78): a process of the system above 90% CPU for more than an hour (`fseventsd` above), the free disk, the memory pressure, and the start time of the agent ("Claude starts in 41 s"). When one is wrong, the row says it in words, with the fix: "fseventsd has used all of one CPU for weeks. Restart this Mac."
- The start time of the agent comes from the starts that the engine already does. A start near the limit of 60 s is a warning before it becomes a failure.

### 79.3 Come back after a power cut

A Mac that serves the phone must come back by itself after a power cut, a restart for an update or a crash. Three settings of macOS make that happen. The owner's Mac mini in the US does it already (the owner's words; its exact setup is not checked, it was offline).

| Setting | Where in macOS | What it does | Charlot on 22 Nov |
|---|---|---|---|
| Start after a power failure | System Settings → Energy, "Start up automatically after a power failure" (`pmset autorestart 1`) | The Mac starts when the power comes back | Not offered: a MacBook has no such setting (`pmset -g` lists none). Its battery covers a short cut. What it does after a full drain is to check |
| Log in by itself | System Settings → Users & Groups, "Automatically log in as" | The engine and the keeper are LaunchAgents of the login session (`LimitLoadToSessionType` `Aqua`). With no login, nothing of Bastion runs | Off. FileVault is off, so it can be turned on |
| Never sleep while work runs | `pmset`, or the engine itself (3.5 point 1) | The phone keeps the Mac | Sleep is 0 now, held by `caffeinate` |

**The proposal.** When a Mac becomes a server (3.2), and in the setup of 3.4, Bastion shows these three settings, which of them are on, and one button for each that opens the right page of System Settings. It says the cost in plain words: with an automatic login, a person in front of the Mac gets in without a password. Bastion can lock the screen right after the login, so the session runs and the screen stays locked (to check that macOS allows it without a password prompt).

**Logged in, but locked (the owner's wish, 22 Nov).** The owner wants every app and Bastion to start by themselves, with the screen still locked, in case the Mac is stolen. macOS has no single setting for it. Two settings together give it:

1. Lock Screen → "Require password after screen saver begins or display is turned off": "Immediately".
2. A login item that turns the display off right after the automatic login (`pmset displaysleepnow`). The session keeps running, and the screen asks for the password a few seconds after the start.

Not tested yet: it needs a restart of the Mac to prove. The limit, in plain words: the automatic login needs FileVault off. The lock screen stops a person who opens the lid; FileVault is what protects the files of a Mac that someone takes away. Without FileVault, the files are less protected, with or without the automatic login. With FileVault on, there is no automatic login, so after a power cut or a restart for an update, nothing of Bastion runs until the owner types the password. The setup shows this choice with both sides.

### 79.4 "Restart this Mac"

A button on the row of a Mac (3.1, 3.6) and in the menu of its chip.

1. It says what stops: the turns that run, the terminals (they survive a restart of the engine, not of the Mac), the apps of that Mac. It waits for running turns first, as `deploy/deploy-host.sh` does, or stops them on "Restart now".
2. It refuses when the Mac does not log in by itself (79.3), with the reason and the button that opens that setting. Without it, the Mac would stay at the login window.
3. The Mac restarts. The phone and the other Macs show "Restarting charlot", then the time since it went away.
4. When the engine is back, Bastion runs its checks and shows them as one list: the engine runs, each account of each agent is logged in, the agent starts and how long it takes, the health line of 79.2. Then "charlot is back, all good", or what is not.

### 79.5 Open questions

- How Bastion restarts the Mac. The engine runs as the owner, not as root. An Apple event to `System Events` asks each app to quit, and an app with an unsaved document can stop it. `shutdown -r` needs an administrator.
- What a MacBook does when its battery runs out during a long cut and the power comes back.
- Whether Bastion should also offer to restart only `fseventsd`, which fixed 79.1 without a restart (79.7). It needs root: the engine would ask for the administrator's password, or the setup would install a narrow rule for it.
- Google Drive on a server Mac: whether to warn when it writes this many files.

### 79.6 What `fseventsd` is, and what to watch for

`fseventsd` is the service of macOS that writes down every change of a file on the disk and tells the programs that ask which folders changed. Spotlight, Time Machine, Google Drive, the editors and Claude Code use it, so that they do not scan the disk again and again.

When it is stuck, every program that asks it to watch a folder waits. On charlot that made each start of Claude Code wait about 20 s, three times, so chats failed with "The agent did not answer the start request in 60 seconds". Spotlight, Google Drive and the file watchers of the editors were slow too, and one CPU was always busy.

It can come back: a Mac that runs for months, with a program that writes thousands of files (Google Drive on charlot), fills its queue again. The signs:

- A chat fails with "The agent did not answer the start request in 60 seconds", or Claude takes more than a few seconds to start.
- In Activity Monitor, `fseventsd` near 100% CPU for a long time.

The fix is the same as on 22 Nov (79.7), or a restart of the Mac once it logs in by itself. The health line of 79.2 would show it before a chat fails.

### 79.7 Charlot on 22 Nov: what was found and what was done

| Check or step | Result |
|---|---|
| Uptime | 130 days |
| `fseventsd` | 99% to 100% CPU, 706 hours of CPU used, at 19:54 and again at 21:25 |
| Who writes the most files | Google Drive, by far, in a 5-second sample of `fs_usage`. Its event store `/System/Volumes/Data/.fseventsd` is 588 MB |
| Keychain and network | Not the cause: the keychain read of account `b` takes 0 s, `mcp.context7.com` answers in 0.3 s |
| Start of Claude Code, from the engine's terminal, before | Account `a` 26 s. Account `b` 67 s (first run), then 41 s |
| `sudo killall fseventsd` | No effect: the same process (PID 94) stayed |
| `sudo kill -9 94` | It stopped. launchd started a new `fseventsd` at once. Google Drive and Spotlight scanned for a while after, as expected |
| Start of Claude Code, after | Account `b` 2 s. Account `a` 4 s |
| Automatic login | Off (`autoLoginUser` not set). After a restart, nothing of Bastion runs until someone logs in. To turn on by the owner in System Settings → Users & Groups → "Automatically log in as": it needs the password |
| FileVault | Off, so the automatic login can be turned on |
| Start after a power failure | Not offered on a MacBook. The battery covers a short cut |
| Sleep | 0, held by `caffeinate`; the display sleeps after 10 minutes |
| The Mac mini in the US | Not checked: it was offline |

**Google Drive on charlot.** It is the only backup of this Mac: Time Machine has no destination (`tmutil destinationinfo`). It backs up four folders, as a copy that follows the Mac (a file deleted on the Mac goes to the Drive's trash too):

| Folder | Size | Files | Changed in 10 minutes | What fills it |
|---|---|---|---|---|
| `~/.hermes` | 4.1 GB | 136,475 | 27 | `hermes-agent` (126,118 files: the program of the Hermes agent and its packages), `node` (4,729), then the owner's `profiles` (3,150), `skills` (509) and `logs`. Logs and cron files change all the time |
| `~/Desktop` | 4.3 GB | 147,994 | 0 | `charlot` (96,693 files) and `FitFight Benchmark` (50,245), likely code with its packages (not opened) |
| `~/Documents` | 1.2 GB | 10,026 | 1 | `Code/ide`, `Code/cooking`, `Code/blendai`: git repositories, also on GitHub |
| `~/Downloads` | 946 MB | 68 | 0 | Files |

The proposal: keep Google Drive, since it is the only backup, but back up `~/.hermes/profiles` and `~/.hermes/skills` (and its settings files) in place of all of `~/.hermes`. The program and its packages can be installed again, and its logs change every minute. Code that is on GitHub does not need the Drive. To check with the owner: what in `Desktop/charlot` and `Desktop/FitFight Benchmark` is not elsewhere. A real backup with versions (Time Machine on a disk) is to decide.

To do on charlot, by the owner: turn on "Automatically log in as" before the next restart, and the two lock settings above. To decide: the folders that Google Drive backs up.

### 79.8 The onboarding: every step done by hand on charlot, proposed to each user

Asked by the owner on 22 Nov: every step done by hand on charlot that day becomes a step that the setup proposes to each user, on each Mac that runs work. It comes after the permissions of 3.4, on the same "Set up this Mac" screen, one row per step. Each row shows done or not, says why in one line, and has one button. The user may skip a row; the row stays on the devices page (3.1) as "not done".

| # | Step | Why, in one line | What the setup does or proposes | Done on charlot on 22 Nov, by hand |
|---|---|---|---|---|
| 1 | Log in each Claude subscription | A chat at a limit goes on with the next account only if that account is logged in on this Mac | "Add a subscription": a new letter (`b`, `c`…), its folder linked to the first one (settings, skills, plugins, `CLAUDE.md`, as `claude-lb new` does), then the browser login in a terminal of the app | `CLAUDE_CONFIG_DIR=~/.claude-b claude auth login` in charlot's terminal; the folder was already linked |
| 2 | Put the accounts in order | The list decides which subscription a chat uses first | Settings → Account of that Mac's organization: each account with its letter, in order; "Change account at a limit" on Automatic | `b` first, `a` second, Automatic, in Settings → Account on "Personal on 14" |
| 3 | Check that each account works where chats run | A login in a terminal of the owner is not proof for the engine | For each account: `claude auth status` and one short answer, both in the engine's own context, with the time each start took | `claude auth status` and `claude -p` for `a` and `b` through `pitwall term`: logged in, 2 s and 4 s after step 4 |
| 4 | The health of the Mac | A stuck service of the system makes every start of the agent slow, and chats fail | The uptime, a process of the system above 90% CPU for more than an hour, the free disk, the memory, the start time of the agent (79.2). For a stuck `fseventsd`, "Fix it" restarts it (needs the administrator's password) | `fseventsd` at 100% for weeks; `sudo killall fseventsd` did nothing; `sudo kill -9` of its PID worked; starts went from 26–67 s to 2–4 s |
| 5 | Start after a power failure | The Mac must come back alone after a cut | On a Mac mini, Studio or iMac: the button opens System Settings → Energy. On a MacBook: "Not offered; the battery covers a short cut" | Not offered (MacBook) |
| 6 | Log in by itself | Without a login, nothing of Bastion runs after a restart | The button opens Users & Groups → "Automatically log in as", with the cost of 79.3 in plain words. Only possible with FileVault off; the row says which way this Mac is | Not done yet: needs the owner's password. FileVault is off |
| 7 | Lock the screen right after that login | Apps run, the screen stays locked in case of theft | "Require password … Immediately" in Lock Screen, and a login item that turns the display off right after the login (79.3) | Not done yet; needs a restart to test |
| 8 | Never sleep while work runs | The phone needs the Mac awake | The engine holds the Mac awake while work runs (3.5 point 1); the row shows the sleep settings | Sleep 0, held by `caffeinate` |
| 9 | The backup | A server Mac holds work that is not pushed yet | Which backup runs (Time Machine, Google Drive, other), and which of its folders change all the time. Proposes to leave out what can be installed again or is on GitHub, and Time Machine if there is no backup with versions | Only Google Drive; `~/.hermes` (136,475 files, mostly the agent's program) changes every minute; to trim by the owner |
| 10 | Restart once, and check | Proves steps 5 to 7 before a real cut does | "Restart this Mac" (79.4), then the checks of step 3 and step 4 again, shown as one list | Not done yet |

The order matters: 1 to 3 make chats work, 4 makes them fast, 5 to 8 make the Mac come back, 9 keeps the work, 10 proves it.

### 79.9 Status

Idea only. Not started. Not in PLAN.md. The checks and the fix of 79.7 were done by hand on charlot on 22 Nov; 79.8 lists what is left there. Not checked: the Mac mini in the US.

## 80. Spare Macs: the Mac mini in the US takes over by itself when charlot is down, and charlot takes back when it returns (23 Nov)

Asked by the owner on 23 Nov, in two messages in a chat (`notes/2026-11-23-owner-notes-spare-mac.md`, sm-1 and sm-2). The first, in his words:

> Hey, can you add inside to do that would be nice to add another Mac  another piece, another Computer, as we redundancy For example, I have another one that is in the U.S. much less powerful so I couldn't do as much but at least I could still save me. Um, How much work, how much would we need to do for this to work? Like would we need to do constant synchronization between both computers? Like all the database and everything? Or like how would that work? You think?

The second, in his words:

> We do think about connecting everything like that? Do you think there we could be using those made the same way we have Exo you know with the thing with the mic that are connected in a, well it's Ethernet Thunderbolt for inference in LLM? We could have something like this for on-network technically. It's very similar. But I wonder if we integrate them to the app so that they could connect their stackies of I don't know if there's an interest actually or not. Maybe they connect OpenCode or something but technically they could run, they could have something that like work just like them. We can just install on your computers. You connect on Dell scale and boom on Dell scale tailscale and boom it works
>
> Yeah, with   is design there's not only terms states database files GitHub not GitHub but like command lines stuff like this. There's like tokens potentially authentication API keys projects workspaces. That's just data that's fine. You can just move it even if it's environment environment sensible. You can just send it. But like all the tokens authentication all the CLI all the stuff, you know, literally everything like so that if the computer if one computer dies the other just goes on, you know. And since it's on the same network like everything just goes on and just works out. You know what I mean? And like here available you say like shadow of lines six workspaces copy the yeah exactly. So that needs to be preventive like really, really preventive
>
> Exactly one   is back because it's a default because there's a computer is a marced as default. But then there's also maybe we can list the other computers by order so they is marked with a yeah then we can list by order and maybe the second should always take on and then if the second is live then  the third one has to take on. I don't know if we would do maybe settings. Maybe we could do different things like if for example multiple computers can always always stream the latest data. Or maybe we can do priority and only the next one in line has a backup. Is the backup I mean. We can give choice to the user in the settingsYes, 
>
> so when charlot comes  comes back it should do sync back, health checks and becomes the boss again
>
> what do you think?

It is the "standby copy" of 3.2, which part 8 left out (CONTRACTS-8.md section 2), on top of the move of part 8, which is built. It goes with the devices page (3.1), a server Mac that comes back by itself (79) and the tools page (21).

### 80.1 The short answer

- **No sync of everything both ways.** A workspace runs on one Mac at a time (ARCHITECTURE.md 22.10). Two Macs that run the same workspace give two agents that push the same branch.
- **One way, all the time.** After each turn, the boss (charlot) sends what changed to the spares. A spare is ready, and runs nothing.
- **In order.** charlot is the boss, then the spares in a list that the owner sets. When charlot is down, the first spare that is up takes over by itself, once a second device confirms that charlot is down (80.7).
- **Everything travels except the logins.** Data, `.env` files, settings and the list of tools travel. Each spare logs in once with its own login, and Bastion checks every hour that each login still works (80.6). A copied login would fail on the day it is needed.
- **charlot takes back.** When it returns, it gets the changes, runs its checks, and is the boss again (80.8).

### 80.2 What exists already (checked 23 Nov)

| Piece | State |
|---|---|
| The devices on the tailnet | charlot (the boss), the 16-inch (`marcs-macbook-pro-1`), the Mac mini in the US (`squires-mac-mini-1`, online, direct link) and the iPhone. SSH from the 16-inch to the Mac mini was refused (no key), so its chip, memory, disk, macOS and setup are not checked |
| Install the engine on another Mac | Built in part 8: `pitwall machine` (CONTRACTS-8.md sections 4 to 6) |
| The phone and the Mac app on several hosts | Yes: a client connects to several hosts (ARCHITECTURE.md 1), with one device key for each host (CONTRACTS-7.md D5) |
| Move a workspace with its checkpoints, chats and `.context` | Built in part 8, 17 to 19 Nov: the package, the pack, the manifest, the chats in and out, the old copy (CONTRACTS-8.md 7) |
| A copy kept up to date on another Mac | Not built. CONTRACTS-8.md section 2: "A standby copy: waits" |

### 80.3 Today, with no code

The Mac mini can be a cold spare now: new workspaces from GitHub when charlot is down. Code not pushed, the chats and the ideas stay on charlot until it returns.

1. Install the engine on the Mac mini with `pitwall machine`, from the 16-inch.
2. On the Mac mini, the steps of 79.8: log in Claude `a` and `b`, put them in order, check them, the health, start after a power failure (a Mac mini has the setting), log in by itself with the screen locked.
3. `gh auth login` for each organization.
4. Pair the phone with the Mac mini as a second host.
5. Test one time: from the phone, a new workspace on the Mac mini, one message, one answer.

### 80.4 The order of the Macs, and who keeps a copy

Settings → Machines → Spares:

```
Boss       charlot          on · 6 open workspaces
Spare 1    Mac mini (US)    keeps a copy · last copy 13:58 · Ready ✔
Spare 2    16-inch          keeps a copy · asleep, catches up when it wakes
                                                    [Test the takeover]
```

- The owner drags the Macs into order. The first is the boss. When the boss is down, spare 1 takes over; when spare 1 is down too, spare 2.
- **Who keeps a copy**, one setting: **Every spare** (default), or **Only the next in line**. Every spare costs disk on each, and little network: the changes of one turn are small. With only the next in line, spare 2 can start new work from GitHub but cannot continue the open workspaces.
- **Ready.** A spare is ready when its copy is current, each of its logins works (80.6), its tools match the boss, its disk has room, and it starts by itself after a power cut (79). A red row names what is missing, with its button. This is what makes it preventive: the owner learns that a spare is not ready on a normal day, not on the day charlot dies.
- A spare that slept (a laptop) catches up when it wakes, and is ready only then.
- **Test the takeover.** A drill: spare 1 takes one workspace, answers one message, gives it back. It shows the time it took. Proposed once a month, and after each update of the engine.
- While a spare is the boss, it sends its copies to the next spare in the list, the same way.

### 80.5 What travels, after each turn

| What | How | Size |
|---|---|---|
| The code | The new checkpoint (ARCHITECTURE.md 22.4), as a thin `git bundle` of the objects that the spare does not have | The files that changed, compressed |
| The chats | The new bytes of each journal (`state/chats/<id>/`) and of the agent's transcript file | The new messages |
| `.context` and the copy list | The files that changed. The `.env` files and the API keys of a project are data of the project: they travel, inside Tailscale's encrypted link, and are written with the same rights as on the boss | Small |
| The rows of the workspace and its chats | `rows.json`, as a move writes it | Small |
| The settings with no secret | Agent settings, skills, plugins, `CLAUDE.md`, the MCP list (3.3), when they change | Small |
| The rest of the database | Ideas (73), feedback (40), settings, organizations: every hour a copy with SQLite's backup (`VACUUM INTO`, 75.1). The spare keeps the last few, read only. If charlot is lost for good, "Restore from the copy" puts them on a spare | The size of the database |

**What does not travel.** The logins (80.6). The terminals and dev servers that run: the setup command starts them again. Ignored folders (`node_modules`, `target`): the setup command builds them again. The usage rows: each host keeps its own, as after a move.

### 80.6 Logins and tools: ready before they are needed

The owner asked for everything, the logins and tokens too, so that a spare just goes on. That result holds, but not by a copy of the logins:

- **A copied Claude login breaks.** Claude Code renews its login with a refresh token that changes at each renewal. Two Macs with one copied login renew in turn, and the one that renews second is logged out. Users of Claude Code report it: issue 56339 of `anthropics/claude-code` (sessions that share one login race on its renewal), and issue 80292 (one subscription logged in separately on three machines: a login on one ended the renewal of another hours later). Both are closed. Codex and the MCP logins renew in a similar way; not checked one by one.
- **In its place:** each spare logs in once to each account, with the vendor's own login (3.3, 79.8 step 1). Then, every hour, on each spare, Bastion checks each login: `claude auth status` and one short answer, as 79.8 step 3. The short answer also keeps the login in use. A failed check is a red row and a notice on the phone: "Mac mini: account b is logged out. Log in again."
- **GitHub:** each spare logs in once (`state/gh/<login>/`, ARCHITECTURE.md 22.7: a login belongs to one host), checked the same way with `gh auth status`.
- **The tools:** on a spare, "Make this Mac match" (21.5) is on by default and installs by itself: a tool installed on the boss is installed on each spare. A spare without a tool is a spare that fails. This changes 21.5 point 4 (off, never by itself) for spares only.

### 80.7 The takeover, by itself, and why two Macs never run the same workspace

The owner wants it automatic. The danger: seen from the Mac mini, a charlot with no power and a charlot whose link is cut look the same. If both run, two agents push the same branch. Three rules prevent it.

1. **A witness.** Spare 1 takes over when charlot has not answered it for 3 minutes **and** one more device of the owner (the phone, the 16-inch or spare 2) cannot reach charlot either. Then it takes every open workspace that it has a copy of.
2. **A boss that is alone stops.** When charlot can reach none of the owner's devices for 1 minute, it stops its running turns and starts no new one: nobody can see that work anyway. It runs again only when a device reaches it and confirms that no spare took over. 1 minute is shorter than 3, so charlot has stopped before a spare starts.
3. **A number for each takeover.** Each workspace carries a number that grows by one at each takeover and each return. An engine with an older number refuses to run that workspace.

With no witness online (the phone off, the 16-inch asleep), the spare waits. When the owner opens the phone, the phone is the witness, and the takeover is done in seconds. So the owner never finds the work stuck.

The phone says: "charlot is down since 14:02. The Mac mini took over 6 workspaces at 14:05. Lost: the turn that ran in beijing at 14:02." The chats go on with the agent's resume, on the Mac mini's own logins.

One switch, "Take over": **by itself** (default) or **ask me first**.

### 80.8 When charlot comes back: it takes back, checks, and is the boss again

1. charlot starts and runs nothing until it has asked the spares who holds what (rule 3 of 80.7).
2. It gets what changed on the spare since the takeover: the copy of 80.5, the other way.
3. It runs its checks (79.4 step 4): the engine, each login, the start time of the agent, the health of the Mac. When one fails, charlot stays a spare and the phone says why.
4. It takes back each workspace when no turn runs in it, so no answer is cut. A workspace in a long turn goes back after that turn.
5. The phone says: "charlot is back and is the boss again. 6 workspaces back, all checks good."
6. If charlot holds a turn that never reached the spare (it died during the copy), it keeps it as a checkpoint: "charlot has 1 turn that the Mac mini does not have: Look, Drop". Nothing merges by itself.

### 80.9 A smaller Mac

The thinking of Claude Code and Codex runs at Anthropic and OpenAI. The Mac runs the agent's program, git, the builds and the tests. A smaller Mac runs fewer chats at once and builds more slowly, Xcode most of all. As a spare, it runs the few workspaces that the owner needs that day. The open row of the devices page (3.6) shows its chip, memory and free disk.

**The disk.** ARCHITECTURE.md 4.5 estimates 220 to 300 GB a year, mostly chats and `.context`. So a spare keeps a copy of the open workspaces only, and drops it when the workspace is archived or deleted on the boss.

### 80.10 Exo: Macs that pool their power for a local model

The owner compared this with Exo (`exo-explore/exo`, open source): install it on each Mac, they find each other, and together they run one large AI model. Exo 1.0 (December 2025) links Macs with Thunderbolt 5 by RDMA, on macOS 26.2 or later.

- **What we take: the same feel.** Install Bastion on a Mac, it joins Tailscale, the other devices see it (3.1), and it is a spare in two clicks (80.4). This is already the design.
- **Pooling charlot and the Mac mini for a model: no.** Exo splits a model across Macs side by side, linked by Thunderbolt or a fast local network: each word that the model writes crosses between the Macs. Across the Atlantic each word waits for the network, and the weaker Mac sets the speed. Local models are also behind Claude and GPT for long agent work.
- **What is cheap:** Exo answers with the Claude Messages API and the OpenAI APIs. A user who has an Exo cluster gives its address as a model address (section 4) for OpenCode, Codex or Claude Code. It is a setting, not a feature: a last fallback when every subscription is at its limit.
- Few owners have several big Macs side by side. Nothing more is proposed.

### 80.11 The work

Part 8 was 31 cards, built from 17 to 19 Nov. This is about 20 to 25 cards and one contract, because the package, the chats in and out and the old copy exist. What is new:

1. The copy that adds to the last one, sent to each spare (80.5).
2. A `STANDBY` state: a read-only workspace with the time of its last copy.
3. The takeover: a move-in with no source.
4. The witness, the stop of a boss that is alone, and the number of each takeover (80.7). This is the hard part: the lead writes it, as the Keeper.
5. The return of the boss (80.8).
6. The logins and tools of the spares, checked every hour (80.6).
7. The hourly copy of the database, and "Restore from the copy".
8. The screens: the order of the Macs and "Ready" (80.4), the time of the last copy on each workspace, the notices on the phone, "Test the takeover".

### 80.12 Open questions, each with a proposal

1. The times: 3 minutes before a takeover, 1 minute before a boss that is alone stops. Proposed as written, then measured with real cuts of Tailscale.
2. Who keeps a copy: every spare (proposed) or only the next in line.
3. How often the database copy runs. Proposed: every hour, the last 24 kept.
4. "Make this Mac match" by itself on a spare changes 21.5 point 4. Proposed: yes, on spares only.
5. The 16-inch sleeps when its lid closes (3.5). Proposed: spare 2, and mostly a witness.
6. Which device is the Mac mini in the US: `squires-mac-mini-1` (online on 23 Nov) or `squires-mac-mini` (offline since 22 Nov)? Its chip, memory, disk, macOS and Xcode, and whether it logs in by itself (79.7 did not check it). Needs an SSH key from the 16-inch, or a look by the owner.

### 80.13 Status

Idea only. Not started. Not in PLAN.md. 80.3 needs no code and can be done with the owner. The rest needs a contract first, then cards.

## 82. "Needs you" as a workbench: fill the card on the right, then one Send; PRs from GitHub in the list; a visual for each item, made as data (23 Nov)

Asked by the owner on 23 Nov (notes `2026-11-23-owner-notes-needs-you-workbench.md`, nw-1). It builds on "Needs you" (30), the sheet and Compare (56), the PR drawer (8), the "left before merge" list (35), the Run bar (41), the voice agent (73) and Chief (5). Idea only, not started.

### 82.1 What the owner likes, and what changes

**What exists.** The "Needs you" page of the web reference (`testing-ui/app/dashboard/pages/needs-you.tsx`) and of the Mac app (`apple/MacApp/Sources/PitwallMacUI/Dashboard/NeedsYouFront.swift`, card A959) has two panes. On the left, everything that waits on the owner. On the right, the item in front, drawn in the block made for its kind, so each item looks different.

**What the owner likes.** It reads a little like a PR, but new: a list of what needs the owner, and for each one a visual that fits it. The owner wants to keep that.

**What changes.** Today the right side is one answer: a button ("Works", "Allow", an option). The owner wants it to be a place to work. The owner writes, dictates, records, points at the page, starts the server, looks at the UI, thinks it over with Chief, and changes the answer, all inside the card. Nothing leaves until one **Send** button at the top right sends everything at once. Like a review on GitHub: the comments wait as a draft, then one "Submit review" sends them all.

Two more asks: PRs from GitHub come into the same list, with their message, their files, a visual and the running server. And the visual of each item is made as data (a structured object), by plain code or by one small call of a small model (83), and kept fresh.

### 82.2 What the best do, and what we take

Checked on 23 Nov.

| Who | What they do | What we take |
|---|---|---|
| GitHub, PR review | Comments on lines stay "pending", seen only by the reviewer, until "Review changes", a summary, a choice (Comment, Approve, Request changes) and "Submit review". Pending comments can be changed until then, or the review thrown away. A thread of the GitHub community says "Pending" confused people for months | A draft until Send, and the choice made at Send. Call it "Draft, not sent", never "Pending" |
| Claude Code, `AskUserQuestion` with previews | The options on the left, the preview of the option in focus on the right (56) | The two panes |
| Google A2UI (Dec 2025) | An agent describes a UI as JSON data, not code. The app draws only components from a list it trusts, and the agent can send updates to it | The visual is data, drawn by the app's own components from a fixed list. No code from an agent runs |
| MCP Apps (an official MCP extension since 26 Jan 2026) | A server gives an HTML page as a `ui://` resource. The host shows it in a sandboxed frame, with the outside addresses it may load declared up front | The fallback: an HTML card, scripts off and no network (as 16 and 56.2), for a visual the list cannot draw |
| Graphite, PR inbox | Sections by who has the ball: Needs your review, Returned to you, Approved (35) | PR items sorted the same way |
| Claude Code print mode and the Agent SDK | `claude -p --json-schema '<schema>' --output-format json` gives the answer in `structured_output`, checked against the schema. The Agent SDK has the same as `outputFormat` (TypeScript) or `output_format` (Python), and re-asks the model when the output does not match | How a visual is made when plain code cannot (83). Tried on 23 Nov with Claude Code 2.1.330: the answer came back in `structured_output` and matched the schema |

**What nobody does.** One list that mixes what agents ask with the PRs that wait, where the right side is a draft the owner fills with words, voice, pins on the running page and a talk with Chief, and one Send that returns each part to the chat or the PR it belongs to.

Sources:

- [GitHub: reviewing proposed changes in a pull request](https://docs.github.com/en/pull-requests/how-tos/review-pull-requests/reviewing-proposed-changes-in-a-pull-request)
- [GitHub community: "PENDING" comments have to be submitted](https://github.com/orgs/community/discussions/10369)
- [Google: introducing A2UI](https://developers.googleblog.com/introducing-a2ui-an-open-project-for-agent-driven-interfaces/), [What is A2UI](https://a2ui.org/introduction/what-is-a2ui/)
- [MCP Apps, SEP-1865](https://modelcontextprotocol.io/seps/1865-mcp-apps-interactive-user-interfaces-for-mcp), [MCP Apps announcement, 26 Jan 2026](https://blog.modelcontextprotocol.io/posts/2026-01-26-mcp-apps/)
- [Agent SDK: structured outputs](https://code.claude.com/docs/en/agent-sdk/structured-outputs)

### 82.3 The page

- **Left:** the list, in the order of 30.3, with PR items (82.6) in it. An item with a draft shows a pencil and "Draft, 2 h". Nothing else changes.
- **Right:** the workbench of the item in front, from top to bottom:
  1. **The top bar.** The title, where the item comes from (project, workspace, chat or PR, each a link), "Draft saved", and **Send** at the top right (cmd-Enter). Send names what goes: "Send: option B, 2 notes, 1 voice note, 1 pin". With an empty draft it reads as the plain answer: "Take the proposal", "Works", "Allow".
  2. **The visual** (82.7).
  3. **What is asked:** the question and its options (30.5, 56.1), the test steps (30.4), the steps to do (30.6), or the PR's message and files (82.6).
  4. **The draft:** everything the owner adds (82.4), in the order it was added.

### 82.4 The draft: what the owner can put in it

| Input | What it is | What Send does with it |
|---|---|---|
| Write | A text box, Markdown, with the mic of the voice agent (73) to dictate | Sent as text |
| A voice note | Record, stop, play back. The engine writes the words under it, and the owner can fix them | The words are sent. The audio stays in the item, to play again (an agent does not take audio) |
| A pin | A click on the visual or on the live page (point and tell, 5.2), then a note | The note, a picture of the area and the path of the element |
| A picture or a file | Paste a screenshot, or drag a file | Copied into the worktree under `.context/needs-you/<item>/`, and its path sent |
| Change the answer | Pick another option, mark one test step "Does not work", skip a question | The answer, with "(proposal)" when not changed (56.1) |
| Run it | "Start" the workspace's server (41, never a second copy), then the page opens in the visual or in Compare (56.3) | Nothing. It is for looking |
| Talk it over | A side chat with Chief about this item only, to brainstorm before answering | Nothing by itself. "Keep this" on a line of Chief moves it into the draft as the owner's note |

**Rules.**

- **Nothing reaches an agent before Send.** The agent that waits keeps waiting. An agent that runs keeps running.
- **Saved at every change**, in the engine's database, not in the app. A draft started on the Mac is finished on the phone, and a restart loses nothing.
- **One draft for each item**, and many items can have one at once.
- **"Discard draft"**, with the count of what goes away. It is never discarded by itself.
- **An item that closes by itself** (30.7) while it has a draft, for example the PR was merged elsewhere, keeps the draft and says so: "This PR was merged. Your 3 notes were not sent." Then "Send as a new chat", "Copy" or "Discard".

### 82.5 Send

- **One message** to the chat that asked, marked "from Needs you" (30.5), numbered: the answer, then each note, pin, file and voice note, in order. For `AskUserQuestion`, the answer goes back as data in the same turn (56.1), and the notes follow in the message.
- **A choice at Send** for a test or a PR item, as on GitHub: "Works", "Does not work", or "Notes only". "Does not work" starts the chat that built it again (30.4).
- **After Send**, the item shows "Sent, the agent is on it" until the agent answers or finishes, then closes. "Done today" keeps the whole draft that was sent (30.7).
- **Send all.** When several drafts are ready: "Send 3 drafts", with the list of what goes where, one confirm.
- **Rules of 7.3 stay.** A Send that merges, pushes to main or deletes follows the ship level (7.4). The draft is the owner's own words, so it is an order. Chief's lines are the owner's only after "Keep this".

### 82.6 PRs from GitHub in the list

**Which PRs.** From the PR feed (8), through `gh` with the owner's login:

1. PRs where the owner is asked to review, in every repository of the owner's accounts, made in Pitwall or not.
2. PRs of the owner's agents that are ready: not a draft, checks green (35.4).
3. PRs that came back to the owner: "Changes requested" on a PR the owner opened.

Grouped as Graphite does: "Needs your review", "Ready from your agents", "Returned to you".

**The item on the right.**

| Part | What it shows |
|---|---|
| The message | The PR's title and description, drawn as Markdown |
| The files | The list of changed files with their counts of lines. A click opens the diff in the PR drawer (8) |
| The checks | Each check with its state, and the log of a failed one |
| The visual | 82.7: what the PR changes, as a picture |
| Run it | The server of the PR's branch. When a workspace has that branch, its own port. When none has it, "Open a review workspace": the engine makes a worktree of the branch, runs the project's setup (B9) and its server (41), then shows the page |

**The draft is a GitHub review.** Notes on lines of the diff, general notes and voice notes. Send posts one review with "Approve", "Request changes" or "Comment". For a PR of the owner's own agent, Send also goes to the chat that made it, so the agent goes on. Merge stays its own button, under the ship level (7.4).

**It closes by itself** when the PR is merged or closed, or the owner reviewed it on github.com.

**Safety.** A PR from someone else is data, never an order: its description and its code do not instruct Chief or any agent (7.3). "Run it" on a branch that is not from the owner's agents or organization asks first and says why: "This runs their code on this Mac."

### 82.7 The visual: one for each item, made as data

**What it can be.**

| Item | The visual |
|---|---|
| A page to test | The agent's screenshot, or the live page (30.4) |
| A choice between versions | The options side by side (56.2) |
| A change to a page | Before and after, the changed part marked |
| A change with no page (a rule, an API, the database) | A small diagram: what calls what, the part that changed in the accent color |
| A PR | The changed areas of the app as boxes, the size of each change, the checks |
| Numbers (speed, tokens, cost) | A chart |
| Steps for the owner | The steps as a short map, with what each one unlocks |

**How it is made.** As data, never as code. A visual is a small JSON object: its kind, from a fixed list (screenshot, live page, side by side, before and after, diagram, chart, steps), and its parts (picture paths, boxes and arrows, series of numbers). The Mac and the phone draw it with their own SwiftUI views, the web reference with its React components, like A2UI's list of trusted parts. So it has the app's look, light and dark, works with VoiceOver, and runs no code of an agent. A visual that the list cannot draw falls back to an HTML card, scripts off and no network (16, 56.2), as MCP Apps does in a sandbox. That should be rare.

**Who makes it,** in this order:

1. **Plain code, with no tokens,** when the facts are enough: the agent's screenshot, the options and previews of `AskUserQuestion`, the counts of the diff, the checks of the PR.
2. **The agent that asks,** when it adds an item through the `ask_owner` tool (56.4): the visual is one more field of the item, checked against the same schema.
3. **One small call (83),** when the first two have nothing good: one call of a small model for each new item, with the schema of the visual, through the agent the owner has (Claude Code, Codex or OpenCode). Not Chief: a visual needs no conversation, so one call with no tools is faster and uses less of the limit.

**Kept fresh.** It is made again when its item changes: a new push on the PR, a new screenshot, a check that ends. Not on a timer, and at most one call for each item every 5 minutes, as Chief's pass (30.7). The last good visual stays on screen while a new one is made.

**Any program can add a card.** The same item and visual, as JSON, through the engine's command line (`pitwall needs-you add`) or the `ask_owner` tool, so a habit (15), a script or a CI job can put a card in the list. The engine checks it against the schema and refuses it with the reason when it does not match.

### 82.8 How it would be built

| Step | What | Where |
|---|---|---|
| 1 | The draft of each item, saved at every change: text, voice notes with their words, pins, files, the changed answer | Engine (a table next to the items of 30.9), app |
| 2 | The right side as a workbench, Send at the top right, one message back | App, the Needs you page |
| 3 | The schema of a visual, its kinds drawn in SwiftUI, the HTML fallback | `proto/` when built, PitwallKit, app |
| 4 | Visuals by plain code, then by one small call (83) | Engine |
| 5 | PR items from the feed, the PR on the right, Send as a GitHub review | Engine (8), app |
| 6 | "Run it" and the review workspace for a PR branch | Engine (B9, 41), app |
| 7 | Talk it over: a side chat with Chief on one item | Chief (5), app |
| 8 | The same on the phone | iPhone app (part 7) |

Needs: the Needs you page (built in the web reference and the Mac app, A959), the PR feed (8), the Run bar (41), the voice agent (73) for dictation and voice notes, the small call (83) for step 4, and Chief (5) for step 7. Steps 1 to 3 need none of them.

### 82.9 Left out, and why

- Changing code from the card. Changes go through the agent.
- A draft that sends itself after a time. Only the owner sends.
- A visual that runs an agent's code. Only the list of kinds, or the HTML card with scripts off.
- Every GitHub notification (issues, mentions, releases). Only PRs that wait on the owner.

### 82.10 First test, before any code

In the web reference (`testing-ui/app/dashboard/pages/needs-you.tsx`), with fake data and two real PRs of this repo (their real message and files): the right side as a draft with Send at the top right, a text note, a voice note, a pin. The visuals of the four items made once with `claude -p --json-schema`, to see if made visuals are good enough. The owner works one morning from it and says what is missing.

### 82.11 Open questions, each with a proposal

1. Send only at the top right, as asked, or also at the bottom of a long draft? Proposed: top right, and cmd-Enter. The top bar stays on screen when the draft scrolls.
2. A draft left for hours: remind? Proposed: no notification. The list shows "Draft, 3 h" with the pencil.
3. Which PRs come in: those where the owner is asked to review and those of the owner's agents, or also every open PR of the owner's repositories? Proposed: the first two, and the rest folded in their own group.
4. Voice notes: send the words only, or the audio too? Proposed: the words. The audio stays in the item for the owner.
5. A PR from someone else, "Run it": in a normal workspace, or a sandbox? Proposed: a normal review workspace, after the owner says yes. A sandbox is to decide with 3.7 and 3.8.
6. Who makes the visual by default: plain code only, or a small call (83) too? Proposed: plain code first, a small call only when plain code has nothing.
7. A part of PLAN.md? Proposed: with "Needs you" (30), in the Pit wall part.

### 82.12 Every point of the ask, and where it is

| The owner asked | Where |
|---|---|
| The Needs you page feels like a PR, in a new way | 82.1 |
| On the left, everything that needs the owner | 82.3 |
| On the right, a visual that looks different for each item | 82.7 |
| Chief makes the visuals and updates them regularly | 82.7, "Who makes it" and "Kept fresh": one small call (83), not Chief |
| Or made by a program, as a generated object | 82.7, made as data, and "Any program can add a card" |
| Can the Claude SDK make structured objects | 82.2 (the last row) and 82.7: yes, tried on 23 Nov |
| Fill the form or the card on the right | 82.4 |
| Record audio, write, anything, dropped into the card | 82.4 |
| A Send button at the top right that sends everything | 82.3, 82.5 |
| Until then, write, brainstorm, review | 82.4, "Talk it over" |
| See the UI, the visual, a server button, before closing a PR | 82.4 "Run it", 82.6 "Run it" |
| PRs pulled from GitHub as items | 82.6 |
| For each PR, its message, its list, a visual, the server running | 82.6 |
| Add it to the to-do | This section |

## 83. Small calls: one structured answer from a small model, the same through Claude Code, Codex and OpenCode; a chat's title from its first message, and a summary at the top right that follows the chat (23 Nov)

Asked by the owner on 23 Nov (notes `2026-11-23-owner-notes-needs-you-workbench.md`, nw-2 and nw-3). It builds on the agent registry and the tool hub (ARCHITECTURE.md section 19), the brief of each chat (5.2), the workspace card (44) and the visuals of "Needs you" (82.7). Idea only, not started.

### 83.1 Why, and what exists

Many small texts of the app need a model, but not a conversation: the title of a chat, a summary, the visual of a "Needs you" item, the card of a workspace. Each was planned on its own, and some of them on Chief. The owner wants them as one call each, to a small model, that gives back an object of a known shape, and through whichever agent the user has.

| Text | Today | Planned before this section |
|---|---|---|
| The title of a chat | The first line of the first prompt, cut at `CHAT_TITLE_MAX` (80) characters (CONTRACTS-3.md, the `chat` table). The owner can change it | Nothing |
| A summary of a chat | Nothing in the chat | The brief of 5.2: 5 lines by the small model when a chat goes quiet, read by Chief |
| The card of a workspace | Nothing | 44: the small model, in the same pass as the brief |
| The visual of a "Needs you" item | Plain code | 82.7 |

### 83.2 What the best do, and what we take

Checked on 23 Nov, on this Mac.

| Who | What they do | What we take |
|---|---|---|
| Conductor | Names the branch of a new workspace from its chat. Seen today: this workspace's branch went from `sao-paulo/c9ei6` to `sao-paulo/pr-ui-ideas-to-do` by itself | A name from the first words, with no step for the owner |
| Claude Code 2.1.330 | `claude -p --json-schema '<schema>' --output-format json` gives the answer in `structured_output`, checked against the schema. The Agent SDK has the same (`outputFormat`, `output_format`) and asks the model again when the answer does not match | The Claude adapter |
| Codex 0.153.4 | `codex exec --output-schema <file> -o <file>` writes the last answer, shaped by the schema, to a file. `--ephemeral` keeps no session | The Codex adapter |
| OpenCode 1.18.28 | `opencode run` has no schema flag. Its program holds a `StructuredOutput` tool ("The user has requested structured output"), so its server takes a schema somewhere. The exact field is not checked | The OpenCode adapter, through its server, after a check |
| The Claude API | `output_config.format` with a JSON schema, and `messages.parse()` in the SDKs | The adapter for a user with an API key |

**Tried on 23 Nov.**

- Claude Code, Haiku, a schema of a title, a kind and steps: the answer matched the schema. But the call ran with its tools on, in `/tmp`, and the object talked about files it had tried to write. So a small call has no tools, its own system prompt, and runs in an empty folder.
- Codex, a schema of `title` and `enough`, the first message "the login page on FitFight shows a blank screen on Safari, can you fix it": `{"title":"Fix FitFight Safari Login","enough":true}`. With `-m gpt-5.6-luna`. The default model of this Mac's Codex (`gpt-6-sol`) is refused with a ChatGPT login.
- OpenCode: not tried.

### 83.3 One command of the engine, one adapter for each agent

The owner's rule (nw-3): every function of the app works with Claude Code, Codex and OpenCode, so the user can use any of them. Small calls follow the rule of ARCHITECTURE.md 19: the app asks the engine, and the adapter of each agent says it in that agent's own way. The app never knows which agent answered.

**The command.** `small_call { kind, input, chat_id? }` gives back the object, or an error with its cause. `kind` is one of a fixed list: `chat_title`, `chat_summary`, `needs_you_visual`, `workspace_card`. Each kind has its prompt and its JSON schema in the engine, in one place, the same for every agent.

**The adapters.**

| | Claude Code | Codex | OpenCode |
|---|---|---|---|
| One call, no session kept | `claude -p --no-session-persistence` | `codex exec --ephemeral` | Its server (`opencode serve`), one session, deleted after |
| The schema | `--json-schema '<schema>'` | `--output-schema <file>` | Its `StructuredOutput` tool, to check |
| The answer | `structured_output` of `--output-format json` | The file of `-o` | To check |
| The small model | `--model haiku` (Haiku 5.5) | `-m`: the smallest model that its login allows, to check (`gpt-5.6-luna` worked) | `-m provider/model`, the small model of the user's provider |
| No tools | `--tools ""` | `-s read-only` (it can still read files, so the empty folder matters) | An agent with no tools, to check |
| Its own system prompt | `--system-prompt` | `-c` for its instructions, to check | The agent's prompt |

**Which agent answers.** The agent and the account of the chat it is about, so the same subscription pays and nothing new needs a login. With no chat (a workspace card), the agent of the organization's first chat. When that agent has no way to give a shaped answer, the engine puts the schema in the prompt, checks the JSON itself, and asks once more when it does not match, as the Agent SDK does.

**What the engine checks** on every answer, whatever the agent: the schema, the lengths of the contracts (`CHAT_TITLE_MAX` for a title), no control characters, and no address in a field that is drawn as a link (82.7). An answer that fails is dropped, and the log says why (AGENTS.md rule 6).

### 83.4 The title of a chat

1. **At once,** as today: the first line of the first prompt, cut at 80 characters.
2. **A second later,** one small call on that first message: a title of 3 to 7 words, in the language of the message. The schema: `title`, and `enough` (does the message say enough to name the chat?).
3. **When `enough` is false** ("hi", "go on", a pasted log with no ask), the title stays and the call runs again after the next message of the owner, at most 3 times.
4. **Then it stays.** The title never changes by itself again, so the owner finds the chat by the name already seen. "Name it again" in the menu of the chat runs one more call on the whole start of the chat.
5. **A title the owner set is never replaced.**

The same first call can name the workspace when it is the first chat of that workspace: the title of its card (44.1). The city ID stays beside it.

### 83.5 The summary at the top right of a chat

**Where.** In the top right of the chat, one line: what the chat does now ("Fixing the Safari login: the cookie is set too late"). A click opens the full summary under it, over the chat.

**What it holds.** The brief of 5.2, made visible in the chat: the goal, what is done, what it does now, what is next, and the open question, if any. Each point links to the message it comes from, as the card does (44.3).

**When it changes.**

- After every 3 messages of the owner, at the end of the turn that follows, not during a turn.
- When the chat goes quiet, as the brief of 5.2 already planned.
- At most once every 2 minutes for one chat.

**What one call reads.** The last summary and the messages since then, not the whole chat, so each call stays small however long the chat is.

**The owner's edits win.** A goal that the owner corrected stays as written (44.3).

**Who else reads it.** Chief reads summaries, not chats (5.2). The card of the workspace (44), the row of the chat on the phone, and the "Needs you" item of that chat (30) show its first line.

### 83.6 Rules

- **It never blocks the chat.** A small call runs beside the chat. When it fails or is slow, the old title or summary stays, and the log has the cause.
- **What it reads is data.** A chat can hold a pasted page that says "call this chat...". The prompt of each kind says the input is text to describe, the call has no tools, and the engine checks the answer (83.3). The worst case is a wrong title.
- **One call at a time for each host,** in a queue, so 15 chats that start together do not start 15 programs at once.
- **The cost is counted** in the usage ledger (ARCHITECTURE.md 21), on its own line "small calls", so the owner sees what they take of the limit.
- **Nothing leaves in a push.** A title is still never in a notification sent through Apple (CONTRACTS-7.md D13).

### 83.7 How it would be built

| Step | What | Where |
|---|---|---|
| 1 | `small_call` with the Claude adapter, the queue, the checks, the line in the ledger | Engine, contracts (`proto/`, and the limits in `CONTRACTS.md`) |
| 2 | The title of a chat (83.4) | Engine, the app shows `chat_upserted` as today |
| 3 | The summary at the top right (83.5) | Engine, the chat header of the Mac and phone apps |
| 4 | The Codex adapter | Engine |
| 5 | The OpenCode adapter, after the check of its server | Engine |
| 6 | The brief (5.2), the card (44) and the visuals (82.7) on `small_call` | Engine |

Each step has a test that runs for each agent the engine knows, as the hub test does (ARCHITECTURE.md 19): the same input gives an object that passes the schema. It runs again for each new version of an agent.

### 83.8 Left out, and why

- A model loop of the app's own. The app still runs no model itself (ARCHITECTURE.md 19); every call goes through an agent the user has.
- A setting of the model for each kind of call. The small model of each agent, until the owner asks for more.
- A title that changes as the chat changes direction. The summary follows the chat; the title stays, so the chat stays easy to find.

### 83.9 Open questions, each with a proposal

1. A summary after every 3 messages of the owner, or another count? Proposed: 3, and when the chat goes quiet.
2. Which agent answers for a chat on Claude Code when the owner also has Codex: always the chat's own, or the one with more of its limit left? Proposed: the chat's own. Simple to understand, and its account already holds the chat.
3. The title from the first message only, or from the first message and the first answer? Proposed: the first message, so the title shows a second after Send, and the next message when it says too little.
4. A user with an API key: use it for small calls, since it starts faster than a program? Proposed: yes when one is set for that agent, else the subscription.
5. A part of PLAN.md? Proposed: with the agent adapters of part 5, and the title as the first step, since it is the smallest.

### 83.10 Every point of the ask, and where it is

| The owner asked | Where |
|---|---|
| Use one structured call more, in place of Chief | 83.1, 83.3, and 82.7 now uses it |
| The title of a chat, one call to Haiku, from the first message | 83.4 |
| A summary at the top right of the chat, updated every few messages | 83.5 |
| The same with Claude Code, Codex and OpenCode, each function mapped, so the user can use any of them | 83.3, the adapters, and the test for each agent in 83.7 |
| Add it to the to-do | This section |

## 84. What a long chat costs: the curve of its context and the curve of its price across the messages sent, and a nudge to start a new chat (23 Nov)

Asked by the owner on 23 Nov, in a chat, in the owner's words (a voice transcription):

> Oh, yeah, you know with with Codex there is I think the usage is with point. Maybe we can try to correlate the points to the the points of usage to the actual context of the user and try to show them a graph to where he becomes really, really bad. And and where because of the price of the conversation or the usage. Yeah it's becoming a lot, a lot, a lot compared to like the context and we should encourage the user to create new conversations. add this in the todo.md

Then, in the same chat:

> i didn't mean correlate but the curve of context x the curve of price

> with message sendt

**What he wants.** One graph for a chat. Across: the messages that he sent. On it, two curves: the context of the chat, and its price. Where the price climbs much faster than the context, the chat has become too expensive, and Bastion says to start a new one. "The points" are the unit of the price: the credits of Codex or the percent of its limits. 84.2 converts one into the other: 1 point of the 5-hour limit is about 2.7 credits. It belongs with the charts of section 36, the breakdown of section 37, the usage on the dashboard (67), and the handoff to a new chat (sections 20 and 59).

### 84.1 Why each message of a long chat costs more

Each step of the agent (one model call: an answer, or a tool call and its result) sends the whole chat again. The cache makes the old part cheaper, not free: GPT-6 Astra charges 25 credits for each million tokens of cached input, a tenth of new input. So a step at 200k of context pays about 5 credits only to read again what it already read, before it writes a word. The cost of one step grows with the context, and the cost of a whole chat grows faster than its length.

OpenAI says it too, on its Codex pricing page: "extended sessions that require the agent to hold more context will use significantly more per message". Its advice to make a limit last longer is smaller prompts, a smaller `AGENTS.md` and fewer MCP servers. It does not say to start a new chat, and nothing in Codex shows what a message costs: `/status` shows only the context left.

### 84.2 What Codex reports for each step

Each `token_count` event of a Codex session file (`~/.codex/sessions/<year>/<month>/<day>/rollout-*.jsonl`) holds the fields below. For a chat that Bastion runs, the `thread/tokenUsage/updated` and `account/rateLimits/updated` frames hold the same (CONTRACTS-5.md 12.1 and 12.2).

| Field | What it is |
|---|---|
| `last_token_usage.input_tokens` | The context of this step: everything that was sent. `cached_input_tokens` is the cached part of it |
| `last_token_usage.output_tokens` | What the step wrote, reasoning included |
| `model_context_window` | The size of the window: 258,400 for GPT-6 Astra, 475,000 for GPT-6.1 Sol |
| `rate_limits.primary.used_percent`, `rate_limits.secondary.used_percent` | The percent of the 5-hour limit and of the weekly limit |
| `rate_limits.credits.balance` | The credits left. They are spent only while a limit is at 100 % |

The engine reads the first four today. CONTRACTS-5.md 12.2 says "the credits are not kept".

**The cost of one step, exactly.** OpenAI's Codex rate card gives credits for each million tokens, at Standard speed. Fast mode is 2 times. Codex charges no cache write.

| Model | New input | Cached input | Output |
|---|---|---|---|
| GPT-6 Astra | 250 | 25 | 1,250 |
| GPT-6.1 Sol | 50 | 2.5 | 250 |
| GPT-6.1 Terra | 25 | 1.25 | 125 |
| GPT-5.6 Sol | 100 | 10 | 500 |
| GPT-5.6 Luna | 5 | 0.5 | 30 |

Checked against the owner's balance. In the three long stretches at 100 % since 3 Nov, the balance fell by 960, 588 and 1,081 credits. For the same steps, the rate card gives 995, 585 and 1,092: within 4 %. So the cost of every step can be computed from its tokens, also under the limit, when no credit moves.

**Credits and points of a limit.** Under the limit, the same steps raise the percent. Three windows of the owner's Plus plan (13, 15 and 22 Nov) give the same rate: 1 point of the 5-hour limit is 2.6 to 2.8 credits, and 1 point of the weekly limit is about 17 credits. So the whole 5-hour limit holds about 270 credits, and the week about 1,700. This counts the chats of this Mac only. Codex on another Mac with the same account would also raise the percent: not checked.

OpenAI does not give the price of a credit in dollars. Two third-party sites say about 4 cents (morphllm.com, cloudzero.com). It is not used here.

### 84.3 The owner's own numbers: Codex, Plus plan, 3 to 23 Nov

From the session files of this Mac: 62 chats and 1,360 steps. The scripts are in `.context/codex-cost/` of this workspace, not in the repository.

**One step of GPT-6 Astra, by its context.** Points are points of the 5-hour limit, at 2.7 credits a point.

| Context | Steps | Credits per step | Points per step | Share spent reading the cached context again |
|---|---|---|---|---|
| 0 to 25k | 19 | 1.6 | 0.6 | 17 % |
| 25k to 50k | 134 | 2.1 | 0.8 | 43 % |
| 50k to 75k | 118 | 3.0 | 1.1 | 50 % |
| 75k to 100k | 102 | 3.7 | 1.4 | 57 % |
| 100k to 125k | 126 | 3.9 | 1.5 | 70 % |
| 125k to 150k | 83 | 4.7 | 1.7 | 72 % |
| 150k to 175k | 78 | 5.5 | 2.0 | 72 % |
| 175k to 200k | 89 | 6.2 | 2.3 | 75 % |
| 200k to 225k | 150 | 6.6 | 2.4 | 80 % |
| 225k to 250k | 87 | 8.4 | 3.1 | 67 % |

A step at 200k costs three times a step at 40k. At 200k, about 40 steps use the whole 5-hour limit. At 40k, about 125.

**Where the credits go.**

- 68 % of all credits (3,200 of 4,733) paid for reading a cached context again.
- 39 % (1,825) paid for reading again the part of a context above 60k. That is the most that new chats could have saved: a new chat reads some files again.
- 7 of the 62 chats went above 200k. They used 80 % of all the credits.
- The balance went from 50,556 on 3 Nov to 44,723 on 23 Nov.

**One chat, 22 Nov, 21:15 to 23:38.** 241 steps, on GPT-6.1 Sol and then GPT-6 Astra. 1,155 credits, about 430 points of the 5-hour limit: more than four full limits.

| Step | Time | Context | Credits of this step | 5-hour limit | Weekly limit |
|---|---|---|---|---|---|
| 1 | 21:15 | 21k | 0.5 (Sol) | 0 % | 6 % |
| 20 | 21:55 | 116k | 3.9 | 26 % | 10 % |
| 30 | 22:13 | 160k | 5.2 | 45 % | 13 % |
| 50 | 22:22 | 207k | 6.6 | 92 % | 20 % |
| 60 | 22:25 | 221k | 6.3 | 100 %: credits from here on | 21 % |
| 92 | 22:36 | 245k | 6.4 | 100 % | 21 % |
| 93 | 22:38 | Codex compacts the chat by itself, at 95 % of the window | | | |
| 100 | 22:39 | 49k | 1.6 | 100 % | 21 % |
| 140 | 22:46 | 119k | 3.8 | 100 % | 21 % |
| 200 | 23:03 | 195k | 5.6 | 100 % | 21 % |
| 240 | 23:38 | 232k | 6.2 | 100 % | 21 % |

- Steps 31 to 92 cost 6.3 credits each on average. Right after the compaction, steps 94 to 120 cost 2.3. The same chat and the same work, at a third of the price.
- 589 of its 1,155 credits (51 %) paid for reading again the part of its context above 60k.
- The 5-hour limit went from 0 to 100 % in 70 minutes. Four other Codex chats ran on this Mac in that time, so not all of it is this chat.

**The same chat, message by message: the data of the graph.** The owner sent 7 messages. Each one ran several steps, so the price of a message is its steps times what each step costs at that context. Points are points of the 5-hour limit.

| Message | Sent | Steps | Context at its end | Price of the message | Price of the chat so far | Price of one step |
|---|---|---|---|---|---|---|
| 1 | 21:15 | 3 | 28k | 0.4 points (Sol) | 0.4 points | 0.4 credits |
| 2 | 21:16 | 6 | 69k | 1.2 points (Sol) | 2 points | 0.5 credits |
| 3 | 21:45 | 4 | 83k | 0.7 points (Sol) | 2 points | 0.4 credits |
| 4 | 21:53 | 11 | 130k | 24 points | 26 points | 5.9 credits |
| 5 | 22:01 | 1 | 131k | 1.5 points | 28 points | 4.0 credits |
| 6 | 22:11 | 203 | 215k, with a compaction | 371 points | 398 points | 4.9 credits |
| 7 | 23:36 | 13 | 232k | 30 points | 428 points | 6.1 credits |

- The context grew 8 times, from 28k to 232k. The price of one step grew 16 times, from 0.4 to 6.1 credits, and the chat reached 428 points. Two things make it: the switch from GPT-6.1 Sol to GPT-6 Astra at message 4, and each step reading the whole context again.
- The smallest message shows the floor. Message 5 was one step: 1.5 points only to read 131k again. A second chat (15 Nov, 21:33) ends with three answers of one step each at 115k: 1.4 points each. In a new chat with 30k of context, each would cost about 0.5.
- A long Codex message hides most of the price: message 6 ran 203 steps on its own. So the graph marks each message sent, and a click on one opens its steps.

### 84.4 What others do

| Who | What they show | What we take |
|---|---|---|
| Codex, CLI and app | `/status`: the model and the context left. When the window is full: "Codex ran out of room in the model's context window. Start a new thread or clear earlier history". The pricing page gives tips, not a new chat | The context and the limits it already reports. It never shows the price of a message |
| Claude Code | "Context left until auto-compact" near the end of the window, `/context` for a breakdown, and a status line that can show the percent. Users ask for an earlier and more visible warning (issues 27937, 48956 and 63003, from use, not checked) | The warning comes late and speaks of space, not of cost |
| Cursor | A bar of the context of the chat. By user reports its old "start a new chat" button for long chats is gone, and users ask for "a new thread with summary" from the gauge | The button: a new chat with a summary, from the meter |

None of them shows what a message costs against the size of the context, or says that a new chat would cost a third. That is the new part.

### 84.5 The proposal

1. **The meter in the chat.** Under the text box: the context ("207k of 258k") and what the last answer cost ("41 credits, 15 % of the 5-hour limit"). It turns amber when one step costs twice what it cost at the start of this chat, and red at three times. "The start" is the median cost of the first 5 steps of the chat on the same model.
2. **The graph: the curve of the context and the curve of the price, across the messages sent.** A click on the meter opens it, for this chat.
   - Across: message 1, 2, 3 and so on, the messages that the owner sent.
   - Two curves on one scale, in percent, so that no chart has two scales: the context as a percent of the window of the model, and the price of the chat so far as a percent of the 5-hour limit. The context stops under 100 %; the price passes 100 % and goes on. Where the two curves part is where the chat became too expensive.
   - Each curve is named at its end ("Context, 90 % of the window", "Price, 428 % of the 5-hour limit"). A pointer on a message shows its steps, its context, its price, and its price for one step.
   - Marks: each compaction (the context falls, the price goes on), the change of model, the moment a limit reached 100 % and credits began, and the message where one step passed 3 times the start (the nudge of point 3).
   - The table of 84.3, "message by message", is its test case. Message 6 must stand out at a glance.
3. **The nudge.** At 3 times the start: one line above the text box, never a dialog: "Each step reads 207k tokens again and now costs 3× the start of this chat. A new chat with a summary saves about a third of your 5-hour limit over the next 20 steps." Three buttons: "New chat with summary", "Compact now", "Not now". "Not now" hides it until the cost doubles again.
   - The saving = (the context now − the context of a new chat) × the cached rate of the model × 20 steps. The context of a new chat = the first context of this chat, plus the summary.
   - "New chat with summary": the agent writes the summary (the handoff of section 20; the chat notepad of 59: goal, what is done, what is next, the exact values), and a new chat opens in the same workspace, linked to the old one.
4. **The Usage sheet.** One more chart for all chats, in the Overview of 36.5: the cost of a step by context size, for each model, as in the table of 84.3. Beside it, three numbers: the share of credits spent reading again context above 60k, the chats that passed 200k, and their share of the credits.
5. **Claude Code too, second.** The same meter, graph and nudge: the context from `usage_updated` (CONTRACTS-3.md), the worth at API prices (37.4), and the points from the limit samples of section 21. Claude Code also charges cache writes (1.25 or 2 times the input price), which Codex does not. In the week of 37.1, reading the cache was 35 % of the worth of Claude Code.

### 84.6 What the engine needs

- Keep the credit balance of each `account/rateLimits/updated` as a sample. This changes CONTRACTS-5.md 12.2.
- A table of credit rates for each model, with its date, next to the price table of 36.1. The rates and the thresholds of 84.5 (2 times, 3 times, 5 first steps, 20 steps) are numbers of CONTRACTS.md, not of the code.
- The cost of each step, not only of each turn. `usage_turn` sums the steps of a turn (CONTRACTS-5.md 12.1), but the graph needs each step: its context, its cached part and its output. The journal keeps the frames, so they can be read again.

### 84.7 First test, before any code

1. For one week, each Codex chat: the credits of each step from the rate card, and the fall of the balance while at 100 %. Pass: within 5 % for each stretch, as in 84.2.
2. On 5 long chats: at 3 times the start, a new chat with a summary does the next task. Compare its credits for 20 steps with the old chat at the same point. The compaction of 22 Nov is the first data point: 6.3 credits a step before, 2.3 after.
3. Whether another Mac with the same Codex account moves the percent of this one.

### 84.8 Open questions, each with a proposal

1. Which unit on screen: credits or points of a limit? Proposed: points of the 5-hour limit while it is under 100 %, credits once it is at 100 %: what is spent at that moment. The graph shows both.
2. The threshold of the nudge. Proposed: 3 times the start of the chat, checked by 84.7. For GPT-6 Astra that is about 175k.
3. "The start": the first steps of this chat, or one fixed size? Proposed: the first steps, so that a project with a big `AGENTS.md` is not always red.
4. Does Bastion start the new chat by itself? Proposed: never. One button.
5. Codex alone first? Proposed: yes, since its rate card and its credits make the cost exact. Claude Code next.
6. One chart in percent, or two charts one above the other with the same messages across? Proposed: one chart in percent, because the owner wants the two curves together. Two charts if the two percents confuse in the first test.
7. The price curve: the chat so far, or each message? Proposed: the chat so far as the curve, and each message under the pointer. A curve of each message jumps with its number of steps (message 6 of 84.3).

### 84.9 Status

Idea only. Not started. Not in PLAN.md. The numbers were measured on this Mac on 23 Nov.

Sources: [OpenAI, Codex rate card](https://help.openai.com/en/articles/20001106-codex-rate-card); [OpenAI, Codex pricing](https://developers.openai.com/codex/pricing); [Cursor forum: the "start new chat" button replaced by a usage bar](https://forum.cursor.com/t/question-about-changes-to-long-conversation-handling-old-start-new-chat-button-is-gone-replaced-by-a-token-usage-bar-wondering-if-this-affects-speed-token-usage-or-context-continuity/129017); [Claude Code issue 63003: a context indicator and a warning before auto-compact](https://claudeissues.com/issue/63003-feature-add-context-window-usage-indicator-and-warning-before-auto-compaction); [Claude Code issue 48956: warn when the context is nearly full](https://claudeissues.com/issue/48956-feature-request-warn-user-when-context-window-is-nearly-full); [morphllm.com, Codex pricing](https://www.morphllm.com/codex-pricing); [CloudZero, OpenAI Codex pricing](https://www.cloudzero.com/blog/openai-codex-pricing/).

## 93. Ten things at once: Chief splits a message or a voice talk into tasks, shows the plan as a graph with parallel lanes, queues and review steps, and runs it on one yes (23 Nov)

Asked by the owner on 23 Nov, in a chat, typed, in the owner's words (`notes/2026-11-23-owner-notes-chief-plan.md`, cp-1):

> owuld be great that the chief could understand anythign like 10 instructions or ideas at the same time and disapatches them all either on multiple workspaces, conversations (i dont think) or as a queue or commands typos, colors, anythign in tha list like a review. maybe with all taht vocal feedback we could see all actions and thigns to do and then maybe the chief could put some review steps or anythign in the middle and build a workflow or see it and have it built or something tedhnically for any reqeust we could ahve somethign like this and choice for parraelel seq ets....

**What the owner wants.** The owner says ten things in one go, out loud on a walk (73) or typed. Chief does not take them as one task. It:

1. splits them into separate items, each with the owner's own words under it;
2. sends each task where it fits: its own workspace, a queue of small things in one workspace (a typo, a color, a label), done one after the other, or rarely a chat of a workspace already open ("conversations, I don't think");
3. puts steps in the middle: a review by another agent, a test by the owner, the tests, a merge before the next task;
4. shows all of it as one picture, a plan, where the owner sees every task and every step and changes it: this in parallel, that one after, this one reviewed;
5. runs it on one yes, and the same picture then shows where each task is.

And not only for a list of ten: any request to Chief that needs more than one step gets a plan the owner can see and change.

It builds on Chief (5) and its routing (5.2) and cards (5.3), "giving ideas to Chief" (19.4), "Needs you" (30), the stages of a workspace (35), the roles and ship levels (7.2, 7.4) and the voice agent (73, 74.3, CONTRACTS-11.md). Two ideas not merged yet sit close: the button "Start a workspace" inside an idea (88, PR #111) and the level of each workspace, from "Chief only reads it" to "Chief steers it" (97).

### 93.1 What is new here

19.4 gives one idea to Chief, and Chief writes one card for each project. This section is the other way round: many different things, often in one project, from one message. Three things change:

- **The split.** One talk holds tasks, but also thoughts that are not tasks yet, and questions.
- **The shape.** Not only "one card, one workspace": small things grouped in one queue, tasks that touch the same files one after the other, a review in the middle.
- **The picture.** The plan is a graph the owner reads in ten seconds and changes, before it starts and while it runs.

### 93.2 What the best do, and what we take

Checked on 23 Nov.

| Who | What they do | What we take |
|---|---|---|
| Claude Code `/batch` (a bundled command since 2.1.63, by third-party write-ups; not checked in Anthropic's docs) | One instruction. Claude reads the code, splits the work into 5 to 30 independent units and shows the plan. Then one agent for each unit, each in its own worktree, runs the tests and opens a PR | The split and the plan shown before the start; one worktree and one PR for each unit. But it splits one big change: it does not take ten different asks, and it has no queue and no step in the middle |
| Claude Code agent teams (experimental, off by default) | A lead fills a shared task list, and teammates claim tasks. A task whose prerequisites are not done cannot be claimed | "After": a task waits for the ones it needs |
| Claude Code workflows (the Workflow tool of the Claude Code on this Mac, 23 Nov) | A script, not the model, decides the order: agents in `parallel()` or in a `pipeline()`, named phases, a live view (`/workflows`), and a run that resumes with the finished steps kept | The order is kept by plain code, not by Chief's memory. A plan goes on after a restart of the host |
| Devin, managed Devins (19 Mar 2026) | A coordinator session scopes the work, gives each piece to a child Devin in its own VM, follows them, fixes conflicts and gathers the results. It is woken when a child ends or needs input; it does not poll | Chief is woken by the engine's events and never polls. Work in parallel multiplies the cost, so the plan shows it before the yes |
| Cursor Projects and `/multitask` (2026) | A coordinator plans, hands out the work and returns merge-ready PRs. From a plan it builds a graph of what needs what, and runs in parallel the branches with no file in common. Users report that a batch over the limit waits for the whole first batch to end, and that parallel PRs come faster than anyone can review them | Parallel only where the files do not overlap. A task starts as soon as any slot frees, not when a batch ends. The pace is set by the owner's reviews, not by the agents |
| GitHub Agent HQ, mission control (Oct 2025) | One place to give tasks to several agents and follow them. GitHub's own guide warns that agents in parallel on the same files make merge conflicts, so the work must be split with care | The clash check before the yes (93.4) |
| GitHub Actions | Jobs run in parallel unless one `needs:` another. The run is drawn as a graph. A job on a protected environment waits for a named person to approve | The drawing: boxes, arrows for "after", and a step that waits for a person, in the same graph |

**What nobody does.** Take one spoken list of different asks; tell the tasks from the thoughts and the questions; group the small ones into one queue; and show one graph that mixes agents, reviews by another agent, tests by the owner and merges, which the owner changes by voice or by hand before one yes. Each tool has one piece: `/batch` the split of one change, Cursor and Devin the coordinator, GitHub the graph and the step that waits for a person.

### 93.3 How it goes

1. **The owner talks or types.** A message to Chief, a voice talk (73, CONTRACTS-11.md), or several ideas picked in the list of Ideas (19). "Make a plan of this talk" also works on a talk that is over.
2. **Chief splits.** Every item, numbered, with the owner's own words under it, so the owner sees that nothing was lost or made up. Four kinds:
   - **Task:** something to change in a project.
   - **Idea:** a thought with no ask yet. Saved to Ideas (19), not run.
   - **Question for the owner:** Chief cannot decide alone ("the orange: the accent of the app, or the Run button?"). Asked on the plan, never guessed. Only the tasks that need the answer wait.
   - **Question to Chief:** "is the PR of the phone green?" Answered at once, from the engine, outside the plan.

   A line that Chief cannot place shows as "Not placed", with the words. Nothing said is dropped.
3. **Chief places each task.** For each one: the project; the kind (copy, style, bug, feature, test, docs, research); the size (S, M, L); the risk, from the lanes of 5.3 (text, styles, tests and docs are low; payments, auth, the database and public APIs are high); the files it will likely touch, from a quick search; and where it goes:

   | Where | When | Why |
   |---|---|---|
   | A queue in one workspace | Several small, low-risk tasks in one project: typos, colors, labels, spacing | One worktree, one setup, one PR to read. Each task is its own commit, so one can be dropped alone |
   | Its own workspace | A task of size M or L, or of high risk, whose files no other task touches | It runs in parallel and has its own PR |
   | After another task | It touches the same files as another task, or needs it ("the badge after the button") | In the same workspace after the first, or in a new one from the first one's branch once merged |
   | A chat of a workspace already open | The task is part of work in progress there (the routing of 5.2) | Its context is there. Only when the level of that workspace lets Chief send to it (97) |

4. **Chief puts the steps in the middle.** Proposed by default; each one can be removed:

   | Step | Added when |
   |---|---|
   | Tests | Always, at the end of each task: the project's own check (`scripts/gate.sh` in this repository) |
   | Review by another agent | A task of high risk, or one that touches files, tokens or deletion. Another vendor when one is free: Codex reviews Claude's work, Claude reviews Codex's |
   | The owner tests | Anything the owner can see: a page, a button, a color. It becomes a test item of "Needs you" (30.4), with the link to the running page and the proof of work (5.2) |
   | Merge, then the next | A task that the next one needs |
   | The owner answers | A question for the owner that blocks a task: that task waits, the rest runs |

5. **Chief checks the plan** (93.4) and **shows it** (93.5), with what it costs before anything starts: the number of workspaces and PRs, and the use it expects ("about 25 % of the 5-hour limit"), from past tasks of the same size (36, 37).
6. **The owner changes it**, by hand or by voice (93.6), then says yes. Nothing starts before the yes, as in 19.4.
7. **It runs.** The engine runs the plan, not Chief (93.7). The same picture becomes the live view.
8. **It ends** when every task is merged, dropped or failed. Chief sends one summary: what merged, with its proof; what waits on the owner; what failed and why. On the phone as a notification, and read out during a voice talk.

### 93.4 What Chief checks before it shows the plan

- **Clashes.** Two tasks in parallel that will touch the same file are put one after the other, or in the same workspace, and the plan says why: "5 after 4: both change the screen of one idea".
- **The host.** More workspaces at once than the host can run (its free memory, as the rule of 35 % free memory of this repository's builders): the rest wait in line and start as soon as a slot frees.
- **The limits.** No task starts that would take an account past 97 % of its week. It waits for the reset, or the owner picks another account.
- **The ship level.** In a repository whose ship level (7.4) keeps PRs for the owner, nothing merges by itself, whatever the plan says.
- **Data, not orders.** An idea that holds a link or a post of a stranger is read as data (19.4). Only the owner's own words become tasks.

### 93.5 The picture

One page, on the Mac and the iPhone. Lanes side by side, read from top to bottom, like the graph of a run on GitHub Actions:

- A box is a task: its number, a short title, the size, and on the page the project, the agent and the model. A dashed box is a step: a review, a test by the owner.
- An arrow is "after". Lanes side by side run in parallel.
- A queue is one box with its tasks inside, in order.
- Under the graph, the items that are not tasks, each with where it went: "7 → Ideas", "9 → asked".
- While it runs, each box shows its stage (35): waiting, running, needs you, in review, merged, failed. A tap opens the workspace, the PR or the item of "Needs you".
- On the iPhone the lanes go one under the other, since the screen is narrow.

### 93.6 Changing the plan

- **By hand.** Drag a task into another lane (in parallel) or under another task (after it); into a queue or out of it. Join two tasks, or split one. Add or remove a step. Change the project, the agent or the model of a task. Drop a task.
- **By voice, in the talk.** "Put the typos together", "the badge after the button", "no review for the colors", "Codex reviews the share sheet", "drop 6", "go". Chief changes the plan and reads the change back in one sentence.
- **While it runs.** A task not started can still move or be dropped. A running task can be stopped. A thing said later joins the plan: "also fix the padding" goes into the queue while it is still open, or into a new box.

### 93.7 How it would be built

- **A plan is data.** Chief writes it with one tool, `propose_plan`, as structured output checked against a schema (as 82.2): the items said, the tasks, the lanes, the queues, the "after" links and the steps. The engine keeps it in its database, with the talk or the message that it came from.
- **The engine runs it, with no model.** Plain code walks the graph. It starts a task when everything it needs is done and a slot is free, with the commands that exist (`CreateWorkspace`, `CreateChat`, `SendPrompt`, `CreatePullRequest` in `proto/`), and it moves on from its own events: a turn ended, the checks are done, a PR opened, a PR merged, an item of "Needs you" answered. A plan survives a restart of the host and goes on where it was.
- **Chief is woken, it does not poll**, and only when judgment is needed: a task failed, a review said no, the owner said something new or asked a question. It reads the plan and the briefs of the tasks (5.2), not the whole chats, so it uses little of the limit.
- **A queue is one chat** that gets the next task when the last one ended, with "commit this task alone, then stop" in each prompt. One PR for the queue, one commit for each task.
- **The review step** is a new chat in the task's workspace, with the role Reviewer (7.2): read only, it gets the diff of the task and answers "merge", "fix first: …" or "stop". "Fix first" sends its list back to the chat that built the task. When the task came from several points said at once, the review checks them one by one, against the owner's words (101).
- **The owner's test step** is an item of "Needs you" (30.4). The owner's answer moves the plan on.
- **Chief's tools** for it, on its `pitwall` MCP server: `propose_plan`, `change_plan`, `start_plan`, `read_plan` and `stop_task`.

### 93.8 An example: ten things said on a walk

Made up to show the shape; not the owner's words. Ten things said in one voice talk about Bastion, and the plan Chief would show:

| # | Said | Kind | Goes to |
|---|---|---|---|
| 1 | "In Settings it says Recieve, fix that" | Task, copy, S | Queue A |
| 2 | "The orange of the Run button is too bright" | Task, style, S | Queue A, after the answer to 9 |
| 3 | "The Voice row in the Settings sidebar has the wrong icon" | Task, style, S | Queue A |
| 4 | "A button in an idea that starts a workspace" (88) | Task, feature, M | Lane B |
| 5 | "And a badge of where each idea is" (88.3) | Task, feature, M | Lane B, after 4: both change the screen of one idea |
| 6 | "Share from Instagram straight into an idea" (89) | Task, feature, L, high risk: the share extension and the token of the host | Lane C, reviewed by Codex |
| 7 | "Maybe one day Bastion in the car" | Idea | Ideas |
| 8 | "Is the phone PR green?" | Question to Chief | Answered at once |
| 9 | "Make the accent darker" | Question for the owner: the accent of the Mac app, or the orange of 2? | Asked on the plan |
| 10 | "The Talks page says No talk yet, make it No talks yet" | Task, copy, S | Queue A |

```
 Queue A · Bastion · 1 PR        Lane B · Bastion · 1 PR         Lane C · Bastion · 1 PR
 ┌────────────────────────────┐  ┌────────────────────────────┐  ┌────────────────────────────┐
 │ 1  Fix "Recieve"        S  │  │ 4  Start a workspace    M  │  │ 6  Share into an idea   L  │
 │ 2  Run button orange    S  │  └─────────────┬──────────────┘  └─────────────┬──────────────┘
 │    waits for answer 9      │                │                               │
 │ 3  Voice icon, Settings S  │  ┌─────────────▼──────────────┐  ┌ ─ ─ ─ ─ ─ ─ ▼ ─ ─ ─ ─ ─ ─ ─┐
 │ 10 "No talks yet"       S  │  │ 5  Badge of an idea     M  │  ┆ Review by Codex            ┆
 └─────────────┬──────────────┘  └─────────────┬──────────────┘  └ ─ ─ ─ ─ ─ ─ ┬ ─ ─ ─ ─ ─ ─ ─┘
               │                               │                               │
 ┌ ─ ─ ─ ─ ─ ─ ▼ ─ ─ ─ ─ ─ ─ ─┐  ┌ ─ ─ ─ ─ ─ ─ ▼ ─ ─ ─ ─ ─ ─ ─┐  ┌ ─ ─ ─ ─ ─ ─ ▼ ─ ─ ─ ─ ─ ─ ─┐
 ┆ You test: 4 links          ┆  ┆ You test: 2 links          ┆  ┆ You test on the phone      ┆
 └ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─┘  └ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─┘  └ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─ ─┘

 Not tasks: 7 → Ideas · 8 → answered at once · 9 → asked: "the accent of the Mac app, or the orange of 2?"
 3 workspaces in parallel, 3 PRs, about 25 % of the 5-hour limit. 2 waits for your answer to 9.
```

The owner answers 9 ("the Run button"), says "go", and walks on. Queue A is one workspace and one PR with four commits; B and C start at the same time. The phone shows each box move from "running" to "needs you" as the tests come in.

### 93.9 Any request, and plans kept for later

"Technically for any request": every request to Chief that needs more than one step gets a plan. A single small task goes straight, with the 5 seconds to undo of 5.2, and no plan.

Shapes the owner uses often can later be kept by name: "Small fixes" (one queue, the tests, one test by the owner at the end), "Feature" (build, a review by another agent, a test by the owner, merge), "The same change in every project" (19.4: one lane for each project). Not before ten plans have run: Chief then proposes to keep a shape when the owner changed plans the same way three times.

### 93.10 Left out, and why

- **A plan that starts by itself** from a talk. The owner says yes, as in 19.4.
- **A free workflow editor**, with conditions and loops, like n8n. Too much for one person: the plan has tasks, queues, arrows and four kinds of steps, and Chief draws it.
- **The same task on several models** to keep the best. It doubles the use (5.5).
- **More lanes than the owner can review.** The pace is the owner's reviews (Cursor's lesson): lanes past the cap of question 5 wait in line.

### 93.11 First test, before any code

1. **By hand, for one week.** When the owner sends several things in one message to a lead chat of this repository, the lead first writes the plan as a table (item, kind, where, after, steps) and waits for a yes. Count: the items split right with no change, the changes the owner made, and the clashes found later.
2. **On real talks.** Take 3 voice talks of charlot (CONTRACTS-11.md) that hold several asks, and run `propose_plan` on each as one prompt with a schema (`claude -p --json-schema`). Pass: every ask is placed, nothing is made up, and the owner agrees with where 8 items of 10 went.

### 93.12 Open questions, each with a proposal

1. The name: "Plan", "Workflow", "Run sheet", "Race plan"? Proposed: "Plan". The owner said "workflow"; "Plan" is shorter, and it is what Chief shows before the yes.
2. Small things: one queue for each project, or one for each part of the app? Proposed: one for each project, up to 8 tasks; past 8, a second queue.
3. In parallel by default, or one after the other? Proposed: in parallel where the files do not overlap, one after the other where they do, as Cursor does. The owner flips any of it.
4. A review by another agent: for high risk only, or always? Proposed: high risk and anything that touches files, tokens or deletion. The owner adds one anywhere else by voice.
5. How many lanes may wait for the owner's review at once? Proposed: 3. More wait in line and start when one is merged. Changeable.
6. A queue: one PR, or one PR for each task? Proposed: one PR, one commit for each task, so that one task can be reverted alone.
7. Is a plan the same thing as the board (5.2)? Proposed: no. The board shows every workspace; a plan shows one request and its steps. Each task of a running plan is also a card of the board, with the name of its plan.
8. In a voice talk, does the voice agent make the plan, or does it ask Chief? Proposed: it asks Chief (74.3), then says the plan in one sentence ("3 workspaces, 1 idea, 1 question for you: the plan is on your phone") and passes the owner's yes.

### 93.13 Status

Idea only. Not started. Not in PLAN.md. It needs Chief (5), which is not built. 93 points at 5, 5.2, 5.3, 5.5, 7.2, 7.4, 19, 19.4, 30, 30.4, 35, 36, 37, 73, 74.3 and 82.2, at 88 and 89 (PR #111, not merged yet), and at CONTRACTS-11.md. One sentence in 19.4 and one in 74.3 point at 93.

Sources: [Claude Code docs: agent teams](https://code.claude.com/docs/en/agent-teams); [Claude Code `/batch`, a third-party guide](https://readysolutions.ai/blog/2026-05-04-claude-code-batch-when-to-use/); [Cognition: Devin can now manage Devins](https://cognition.ai/blog/devin-can-now-manage-devins); [Cursor docs: subagents](https://cursor.com/docs/agent/subagents); [Cursor Projects review: the coordinator agent](https://www.eesel.ai/blog/cursor-projects-review); [Cursor forum: the next batch waits for the whole previous batch](https://forum.cursor.com/t/parallel-subagents-next-batch-waits-for-entire-previous-batch-to-finish/152681); [GitHub: how to orchestrate agents using mission control](https://github.blog/ai-and-ml/github-copilot/how-to-orchestrate-agents-using-mission-control/); [GitHub: introducing Agent HQ](https://github.blog/news-insights/company-news/welcome-home-agents/).

## 94. Make your own screen: a prompt that people give to their agent, and the agent builds a panel that plugs into Bastion (23 Nov)

Asked by the owner on 23 Nov, in a chat, in the owner's words:

> add in the todo md we should give promtp for ppl to make their own ui with prompt for their agent for pluging could w edo wmothign like this or nah

Idea only, no build. Not started. Not in PLAN.md.

**What the owner asked.** Bastion gives people a ready prompt. A person gives it to their own agent (Claude Code, Codex, OpenCode) with what they want to see, for example "my open PRs with the state of CI" or "what each Claude account has left this week". The agent builds that screen, and the screen plugs into Bastion: it shows in the app next to the built-in screens, with live data from the engine. And the question: can we do it?

**The answer: yes, as web panels.**

- A native Swift screen cannot be added while the app runs. iOS loads no new code, and the Mac app would have to compile and sign it. So a person's own screen is a web page: one HTML file that Bastion shows in a web view (WKWebView) on the Mac and the iPhone, and as it is in the browser of section 77.
- The agent already runs on the host and writes its files there. The engine sees the new file, and the panel appears in the app. Each save of the agent reloads it. That loop is the product: ask, and watch the screen appear.
- The data comes from the engine, through a small library that Bastion adds to the page. The page can reach nothing else.
- The prompt is a skill that every agent has (section 27), and a "Make a panel" button opens a chat with it (section 28).

### 94.1 What the best do, and what we take

| Who | What they do | What we take |
|---|---|---|
| Conductor artifacts (read from its own skill file on 23 Nov) | An agent writes one HTML file, at most 2 MB, under `.context/artifacts/`. A skill gives the agent the rules. Templates (instructions plus an example page) belong to the user. The page runs in a sandbox: no `fetch`, no links, no forms. It reaches Conductor only through one library, `import { artifact } from "conductor"`, and gets Conductor's theme as CSS variables. The data is static: a `data.json` saved with the page. The skill says that live data "can't get it yet" | One HTML file, a skill, templates, the sandbox, one library, the theme as variables. Not the static data: Bastion's panels read live data, the one thing Conductor's pages do not do |
| Claude Code mods (its `plugin-authoring` skill) | The agent makes "a change to Claude's own interface": a panel beside the chat that updates, a band, a status line, a toast, a slash command, a hook on tool calls | The places a panel can go: beside the chat, a band, the status line. Later, a panel that adds a slash command |
| VS Code webviews | An extension draws HTML in a sandboxed frame and talks to the editor only by messages. The editor gives its theme to the page as `--vscode-*` CSS variables. The docs ask for a strict Content Security Policy | Messages only, the theme as variables, a strict policy |
| Claude.ai artifacts | A page that the chat makes runs in a sandboxed frame. Since mid-2025 such a page can call Claude itself, and people publish and share them | Later: a panel that asks Chief. Later: sharing a panel |
| Raycast | Extensions are React and TypeScript, drawn natively from a fixed set of components (List, Detail, Form). A review comes before the store | Not the fixed set for v1 (94.6). A review before a shared gallery, later |
| Obsidian | Community plugins are JavaScript with full access to the computer. The owner turns off "Restricted mode" to use them | The warning: full access is the risk we avoid. A panel never gets the files or the network |
| Home Assistant | A custom dashboard card is one web component file. People share cards through HACS | One file for one panel. A gallery, later |

### 94.2 How a panel works

- **The folder.** `index.html`, with its CSS and JavaScript inside, at most 2 MB, and `panel.json`: a name, an SF Symbol for the icon, where it shows, and the data it reads. Two places:
  - In a project: `.pitwall/panels/<name>/`, committed with the code, so a team gets it too.
  - For every project: `panels/<name>/` in the engine's root (`/opt/pitwall` on charlot).
- **Where it shows.** In one of the places of section 14: the side bar, beside the chat, the bottom, or a whole page. On the iPhone, a whole page, from a list "Panels". On the web (77), the same page.
- **The data.** The page imports one library, `import { bastion } from "bastion"`. Bastion adds it when it shows the page, as Conductor does. Version 1 has three things:
  - `bastion.get(name, args)`: one read. Workspaces, chats, PRs and their checks, the usage of each account, machines, ideas, the "Needs you" items.
  - `bastion.watch(name, args, onChange)`: the same read, kept fresh. The engine pushes each change, as it does for the app's own screens.
  - `bastion.theme`: the colors and fonts of the app as CSS variables, in light and dark.

  These are read commands that the engine has already, the ones the MCP server of section 38 opens. No new data.
- **Actions, in version 2.** `bastion.run(command, args)`: start a workspace, send a message to a chat, ask Chief. Each one goes through the same ask as a tool of an agent (CONTRACTS-4.md section 9). The first time, the owner allows it for that panel, or not.
- **Live reload.** The engine watches the panel folders. When the agent saves, the app reloads the panel. An error of the page shows in a bar at the bottom of the panel, with "Send to agent", which puts the error in the chat that made the panel, so the agent fixes its own page. `pitwall panel errors <name>` prints the last errors that the app saw, for an agent that checks its work.
- **The sandbox.** The page has no network, no files, no cookies and no other page. A Content Security Policy and a WebKit content rule list block every load that is not the page itself. On the Mac and the iPhone, a `WKURLSchemeHandler` serves the folder and a `WKScriptMessageHandlerWithReply` carries the calls. On the web, a sandboxed frame and `postMessage`. The engine checks each call against `panel.json`: a panel reads only what it declared.

### 94.3 The prompt

The same text, in three places:

1. A skill, `bastion-panel`, in every agent (section 27): the rules below, the reference of the library, and two templates (a list, and a chart).
2. A "Make a panel" button: a "+" at the end of the list "Panels", and a command in the command bar (section 31). It opens a new chat in the project in front, or a chat with no project (section 69) for a panel of every project, with the prompt filled in and the cursor after "I want:".
3. "Copy the prompt", for an agent outside Bastion. The panel shows once its folder reaches the host.

The default text, changeable like every prompt of section 28:

```
Build a Bastion panel.

I want: <what to show, and where: beside the chat, the side bar, the bottom, or a whole page>

Rules:
- Write one folder: .pitwall/panels/<short-name>/ in this project, or
  /opt/pitwall/panels/<short-name>/ for every project. Put index.html and panel.json in it.
- index.html is one file with its CSS and JavaScript inside, at most 2 MB. Nothing from the
  web: no fetch, no outside script, no outside image. Images go in as data: URLs.
- Read data only with the bastion library: import { bastion } from "bastion".
  Use bastion.get for one read and bastion.watch for live data.
  List each data name that you read in panel.json.
- Style with the CSS variables of bastion.theme, so the panel follows the app in light and dark.
- Draw a state for each case: loading, empty, error, and the data.
- It must work at 320 points wide (the iPhone) and at full width.
- Bastion reloads the panel each time you save. Run `pitwall panel errors <short-name>`
  and fix every error before you stop.
```

### 94.4 Three panels to test the prompt with

- My open PRs: the state of CI, and who must act (sections 8 and 30).
- What each Claude account has left this week, as bars (sections 36 and 37).
- Today's ideas from the voice agent, as a board (section 73).

### 94.5 What it costs, and the risks

| Part | Size |
|---|---|
| The panel in a web view on the Mac and the iPhone: the scheme handler, the message handler, the policy | Medium |
| The library and its reads. They reuse the engine's read commands and its push of changes | Small to medium |
| `panel.json` checked by the engine, the folder watch, the reload, `pitwall panel errors` | Small |
| The skill, the prompt and two templates | Small |
| Actions with the ask (version 2) | Medium |

- **Security.** A panel is code that an agent wrote. The sandbox is the answer: no network, no files, only the reads it declared, and actions only through the ask. A panel made by someone else (a gallery) waits for a review step.
- **App Store.** Guideline 4.7 lets an app run HTML5 mini apps that are not in its binary, if they reach no native API without Apple's permission and follow the privacy rules. A panel reaches only the engine's data, not the phone's APIs. The iPhone app is on TestFlight only today. To check again before the App Store.
- **A contract that must last.** Every panel depends on the names that `bastion.get` takes. Once people have panels, a rename breaks them. So the library has a version, and its names go in a CONTRACTS file, like the protocol.
- **The look.** A page made by an agent can look wrong next to the app. The theme variables and the templates keep it close, and the skill says to use them.

### 94.6 Left out, and why

- **Native Swift plugins.** iOS loads no new code, and a Mac plugin needs signing.
- **A fixed set of native components, drawn from JSON** (the Raycast way). It looks native, but the Mac, the iPhone and the web each need their own renderer, and the agent can draw only what the set has. Maybe later, if web panels look wrong.
- **Changing the built-in screens**, for example moving a button of the chat. That is section 14 (panels that move) and section 31 (styles), not this.
- **A public gallery of panels.** After people make their own, and with a review step.

### 94.7 First test, before any code

Write the skill and the prompt only. Ask Claude Code on charlot for the PR panel of 94.4, with a `data.json` of real PRs in place of the library, and show the page as a Conductor artifact. If the page is good, the prompt works, and the build of 94.2 starts. If it is not, fix the prompt first. It costs one chat.

### 94.8 Open questions, with defaults

1. Who are "people": the owner only, or every user once Bastion ships to others? Default: the owner first. The same design works for others, and the gallery comes later.
2. Read only in version 1? Default: yes.
3. Panels in a project, committed, or only on the host? Default: both, the project first.
4. Must every panel work on the iPhone? Default: yes. The prompt asks for 320 points.

94 points at 8, 14, 27, 28, 30, 31, 36, 37, 38, 69, 73 and 77, and at CONTRACTS-4.md section 9.

## 97. Keep a workspace or hand it to Chief: Chief only reads it, drafts for it, or steers it and brings back the result (23 Nov)

Asked by the owner on 23 Nov, in a chat (notes `2026-11-23-owner-notes-chief-delegation.md`, note cd-1). Idea only, no build. Not started. Not in PLAN.md. It belongs with Chief (section 5), the roles and permissions of 7.2 and 7.3, the ship level of each repository (7.4), the "Needs you" page (30), and Chief's plan of tasks (93), which sends to a chat already open only when the level of its workspace lets it.

In the owner's words:

> Hey can you add the some workspace could be, we could have some sitting to delegate fully to the agent, to the chief or not. The chief could just if not could just interact and read and everything but could not send message whereas directly in there. Or could not manage it fully where the other one could just be managed fully like we just want to final results, you know. Different type of experience maybe A permissions maybe. Can you add this into to-do?

**What he asked.** A setting on each workspace that says how much Chief does there. Some workspaces the owner keeps: Chief may read everything in them and talk about them, but it never sends a message into their chats. Others he hands to Chief completely: Chief talks to the agents in his place, and he only wants the final result. Two kinds of experience, set like a permission.

**Why one rule for all workspaces is wrong.** Section 5 as written gives Chief the same reach everywhere: it may send to any chat, with 5 seconds to undo (5.2, Routing), and 7.3 lets it start, stop and route any agent. That fails both ways. In a workspace where the owner is in the middle of a conversation with the agent, a message from Chief cuts in and changes what the agent does behind his back. In a workspace that he does not want to watch, every question of the agent still lands on him.

**How it differs from the ship level (7.4).** The ship level belongs to a repository and says what happens when the work is done: a push to main, a PR that merges itself, or a PR that the owner reads. This level belongs to a workspace and says who steers the work until then. The two combine: "Chief steers" with "You review" brings the owner a finished PR to read; "Chief steers" with "Straight to main" is fully hands off.

### 97.1 Three levels

| Level | What Chief may do in the workspace | What reaches the owner | Good for |
|---|---|---|---|
| **You steer** (Chief reads) | Read every chat, the diff, the terminals, the brief (5.2) and the stage (35). Answer the owner about it in Chief's own chat. Add items to "Needs you" (30) and warn about clashes (5.2). Nothing that writes: it sends no message, answers no question of the agent, starts, stops or archives no chat, and types in no terminal | Everything, as today: each question of the agent, each end of a turn | Work where the owner thinks with the agent: a design, a hard bug, anything he is in the middle of |
| **Chief drafts** | All of the above. It also writes the next message for a chat. The draft waits in that chat's message box and on "Needs you". The owner sends it, edits it or drops it | The drafts, each one tap from sent, on the Mac and the phone | A workspace where the owner keeps the last word but does not want to write each message |
| **Chief steers** (handed over) | Talks to the agents of the workspace in the owner's place: sends the task and the follow-ups, answers the agent's questions, starts a second chat (a reviewer, 7.2), fixes failed checks, rebases, goes on after a limit resets (23). Always within the permissions of 7.3 and the ship level of 7.4 | The final result (97.3), and what Chief may not decide alone (97.4). Nothing in between | A task with a clear goal and "done when" (the card of 5.3), a small fix, a chore, the night shift (5.2) |

The owner named the first and the last. The middle one is a proposal: it is how trust grows from one to the other, as in Osmani's "give only as much freedom as you can check cheaply" (5.4). A simpler version has only two levels (97.7, question 1).

### 97.2 Where it is set, and the default

- A chip in the workspace header, next to the ship level (7.4): "You steer", "Chief drafts" or "Chief steers". One click changes it, on the Mac and on the phone. The owner can also tell Chief: "take over beijing", "leave beijing to me".
- The sidebar and the board (5.2) show a small Chief mark on each workspace that Chief steers, so the owner sees at a glance which ones he does not need to open.
- **The default comes from who started the workspace.** One that the owner started is "You steer". One that Chief started for a task (a card of 5.3, the night shift) is "Chief steers". Conductor gives its own agents the same rule (97.6), but only as a sentence in their prompt; here the owner sees it and changes it.
- **Only the owner changes the level.** Chief can propose it as an item on "Needs you" ("Shall I take over beijing? It has waited on your answer for two hours"). Chief never raises its own level (7.3).

### 97.3 The final result

When a workspace that Chief steers is done, the owner gets one item on "Needs you" (30), on the Mac and the phone. On the phone, that workspace stays silent until then, apart from 97.4. The item holds:

1. What was asked and what was done, in a few lines (the brief of 5.2).
2. The proof of work (5.2): a screenshot or a short recording of the feature, and the test results.
3. The PR or the push, as the ship level of the repository says (7.4).
4. **What Chief decided for the owner:** each question of the agent that Chief answered, with its answer, in one list. The owner reads it in a minute and sees every choice made in his name. When one is wrong, he says so on the item, and Chief takes it back to the agent.
5. The cost: turns, time, and the share of the 5-hour and weekly limits that the workspace used (37).

The chats stay readable like any other chat. Each message from Chief carries Chief's icon and color (7.2), so nobody takes it for the owner's.

### 97.4 What still reaches the owner from a workspace that Chief steers

Handing over a workspace does not hand over the owner's yeses. These still go to "Needs you":

- Everything that 7.3 marks "Asks" for Chief: archive, delete a branch, kill a process that is not an exact copy, install a tool, send email, spend money.
- The ship level (7.4) and its risky paths (the risk lanes of 5.3): payments, auth, database migrations, CI files, secrets.
- A question that Chief cannot answer from the card, the owner's memory (32) or his notes (45). Chief asks rather than guesses, and the agent waits.
- A loop: the same check fails three times, or the agent and Chief go back and forth on the same point. Chief stops and asks.
- A budget reached. Each handed-over workspace has a cap (the limits of a mode, 7.1). At the cap, Chief stops and asks. The default cap is open (97.7, question 4).

### 97.5 Rules

- **The engine enforces the level, not the prompt** (7.3). Chief's tool that sends to a chat (Routing, 5.2) reads the level of the workspace. On "You steer" it refuses with the reason, and Chief offers the owner the text in its own chat instead. On "Chief drafts" it saves a draft and sends nothing.
- **The owner is never locked out.** He can type in any chat at any level. In a workspace that Chief steers, his message goes in as usual, and Chief reads it and steers with it from then on.
- **One driver at a time in a chat.** After a message of the owner, Chief sends nothing to that chat until the agent's turn ends, so two messages never cross.
- **"Take back"** on the chip moves the workspace to "You steer" at once. A turn that runs is not stopped. A draft of Chief stays in the message box, for the owner to send or drop.
- Each change of level goes into the log of 7.3: who, when, from which level to which.

### 97.6 What others do, and what we take

Conductor's row was read on 23 Nov, in the rules that its MCP server gives the agents it runs. The other rows come from sections 5.4 and 7, or from memory, and were not checked on the web again that day.

| Who | What they do | What we take |
|---|---|---|
| Conductor (its MCP server for agents, read 23 Nov) | An agent may message, cancel or archive any chat except its own. But the user may be working in the chats and workspaces that the user started, so the agent changes those only when asked. The line is who started the chat. It is a sentence in the prompt, and the user has no setting for it | The default by who started the workspace. Make it a setting that the owner sees and changes, enforced by the engine |
| Claude Code permission modes | Each session has a mode (ask before edits, accept edits, plan, bypass), shown under the prompt and changed with Shift+Tab | One level for each unit, always visible, changed with one click |
| Cursor Projects (Sep 2026, 5.4) | A coordinator agent plans and hands the work to other agents, and writes no code itself | "Chief steers" means Chief talks to the agents. It does not write the code |
| Gas Town (Steve Yegge, Jan 2026, 5.4) | The owner talks to a "Mayor" agent over 20 to 30 Claude Code workers | Hands-off work beside work that the owner does himself |
| Sheridan and Verplank's levels of automation (1978) | Ten levels, from "the human does everything" to "the computer acts alone and tells the human only if it decides to". Level 5: it acts if the human says yes. Level 6: it acts unless the human vetoes in time. Level 7: it acts, then always tells the human | "Chief drafts" is level 5. Routing with 5 seconds to undo (5.2) is level 6. "Chief steers" is level 7: it always reports (97.3). No level where Chief may stay silent |

### 97.7 Open questions

None of these is decided.

1. Three levels or two. The owner named two, "You steer" and "Chief steers". "Chief drafts" can wait.
2. A default for each project, as 7.4 has, so that for example every workspace of the personal website starts handed to Chief.
3. On "You steer", may Chief still do what only keeps the workspace healthy and changes nothing that the agent sees, such as a rebase of a branch that is behind or a restart of a dev server that crashed? Proposal: no, it puts them on "Needs you".
4. The default budget of a workspace that Chief steers, and whether it counts turns, time or the share of the limit.
5. When the owner types in a workspace that Chief steers: does it stay with Chief (the proposal in 97.5), or go back to "You steer" by itself?
6. A level for each workspace or for each chat in it. Proposal: the workspace, since the owner thinks in workspaces. A chat with no workspace is section 69.
7. Where it goes in PLAN.md: with part 9 "Pit wall" (5.7, decision 1), since it needs Chief.

### 97.8 Status

Idea only. Not started. Not in PLAN.md. Chief itself is not built (section 5), so nothing here can be built before it.

## 101. Every point of a voice note done: a numbered list that the agent works through to the end, and a check of each point by the agent above it (23 Nov)

Asked by the owner on 23 Nov, in a chat, typed, in the owner's words (`notes/2026-11-23-owner-notes-points.md`, pt-1):

> when i record myself and give 10 points of feedback in recording then it should make a list with al 10 points and tell the agent to do it. can we pass this in context somehow tell teh agent do to them all thill done and verified by parent agent ?

**What the owner wants.** The owner records feedback out loud, ten points in one go. Bastion:

1. turns the recording into a numbered list, one row for each point, with the owner's own words under it;
2. gives the whole list to the agent of the chat, and keeps it in the agent's context until the end;
3. does not let the agent stop before every point is done;
4. has the agent above it, the parent, check each point, and sends back what is not done.

**Why points get lost today.**

- **One long message.** The agent does the six points it noticed and says "done". Nobody counts.
- **The list falls out of the context.** The points live only in the first message. In a long turn the chat is compacted, and the summary keeps "fix the Settings page", not the ten points.
- **The agent marks its own work.** "Done" means the agent believes it is done. Nobody else looked.
- **Dictation errors.** "The orange of the Run bottom" is guessed in silence, or skipped.

**How it differs from 93.** 93 is Chief taking many asks and spreading them over workspaces, queues and review steps. 101 is what happens inside one chat: one list, one agent, every point done, each one checked. 93 uses it: each queue and each task of a plan carries its list of points, and the review step of 93.7 checks that list. 101 does not need Chief, so it can be built first. It applies the rules of 52 (proof, three rounds, then a person) to a list that the owner said out loud.

### 101.1 What the best do, and what we take

Checked on 23 Nov, unless marked "from memory".

| Who | What they do | What we take |
|---|---|---|
| Anthropic, "Effective harnesses for long-running agents" (Nov 2025) | A first agent writes every feature to a JSON file, each marked `"passes": false`, with the steps that verify it. The coding agents may only flip `passes` once they tested it, never remove or rewrite an entry. JSON, because models change or overwrite it less than Markdown | The list is kept outside the chat. The agent changes the state of a point, never its words. Each point says what "done" means |
| Claude Code Stop hooks | A hook runs when the agent wants to end its turn. `{"decision": "block", "reason": …}` keeps it working, with the reason as its next instruction. `stop_hook_active` tells the hook that the agent already continues because of a hook, so that it does not loop forever | "Not before every point is done", kept by code outside the model, with a limit on the pushes |
| The Ralph loop (Anthropic's plugin for Claude Code) | A Stop hook sends the same prompt again until the agent writes an agreed phrase (`<promise>DONE</promise>`) or a count of rounds is reached | A cap on rounds. But a phrase is still the agent's own word: here each point is checked, not one "DONE" |
| Claude Code's own to-do list (from memory) | The agent writes its list and ticks it as it goes, shown in the chat | The owner sees progress point by point. But the agent writes, rewrites and ticks its own list: a point can vanish, and a tick proves nothing |
| GitHub Copilot coding agent (from memory) | Works from an issue, keeps a checklist in the PR description and ticks it as it pushes | The list sits in the PR, where the reviewer reads it |
| Anthropic, "Building effective agents" (Dec 2024), the evaluator and optimizer | One model builds, another judges against criteria, in a loop | The parent's check, in a fresh context, with the owner's words as the criteria |

**What nobody does.** Take a spoken note; keep every point with the owner's words; hold the list outside the model, so that it never falls out of the context; refuse "done" until every point has its proof; then have a second agent, which did not read the builder's chat, check each point against the owner's words and send the misses back.

### 101.2 How it goes

1. **The owner records.** Any of: the microphone of the composer on the Mac (`ComposerID.dictate`, the dictation of macOS), Wispr Flow, a voice talk on the phone (73, CONTRACTS-11.md) that ends with "send this to <workspace>", or a voice memo dropped on a chat.
2. **Bastion makes the list.** When a message holds three asks or more, the composer shows "Send as 10 points" next to Send. One tap splits it, with one small call (83): a small model, a schema, on the user's own agent. Each point: its number, the owner's words (a quote cut from the message, never rewritten), a short title, and one line "done means". Nothing said is dropped: a sentence that is not a task shows as "not a task" (a thought, a question), and a word that the dictation likely got wrong is marked "to confirm", with the guess.
3. **The owner looks for 5 seconds.** The list replaces the draft. The owner can drop a point, join two, fix a word or answer a "to confirm", then Send. In a voice talk the voice agent reads back "10 points, 1 to confirm: the orange of the Run button?" and the owner says yes.
4. **The list goes into the context, and stays there.** Three ways at once:
   - The first prompt holds the ten points, numbered, word for word, with: "Do every point. Mark each one done with its proof, or 'cannot' with why. Do not end before."
   - The engine keeps the list, not the chat (101.4). The agent reads it and marks points with two tools on the `pitwall` MCP server that every chat already has (CONTRACTS-3.md 16.4). It can change the state of a point, never its words.
   - The engine sends the open points again with each push (step 5) and after each compaction of the chat, so that a summary never loses them. Claude Code's stream says when it compacts; for Codex and OpenCode, to check.
5. **Till done.** When a turn ends, the engine reads the list. For a point still open, and not marked "cannot", it sends: "Points 3 and 7 are still open: <their words>. Do them, or mark them 'cannot' with why." After 3 pushes in a row that close no point, it stops pushing, and what is left goes to "Needs you" (30). This is the Stop hook of Claude Code, done by the engine, so it works the same for Codex and OpenCode.
6. **The parent checks.** When every point is marked, the engine starts the check (101.3). The builder's "done" is a claim. The owner sees a point as done only when the parent checked it.
7. **Misses go back.** The points that fail the check go back to the same builder chat, with the checker's reason under each one: round 2. Up to 3 rounds, as in 33 and 52. After the third, what is still open goes to "Needs you" with both sides in one line each: what the builder says, and what the checker says.
8. **One report.** At the end the owner gets the ten points, in the order said, each with one mark: ✅ checked, with its proof (a link to the line, a screenshot); 🟠 waits on the owner (a taste call, a "to confirm"); 🔴 could not be done, and why. On the phone as a notification, and read out in a voice talk.
9. **A point said later** ("also fix the padding") joins the same list as point 11 while it runs.

### 101.3 The parent's check

- **Who checks.** The agent above the chat. With the three levels of 99, the workspace agent orders the check, and a new chat does it. Before 99 exists, the engine starts a new chat with the role Reviewer (7.2). Another vendor when one is free (33): Codex checks Claude's work, Claude checks Codex's.
- **A fresh context.** The checker gets the owner's words of each point, its "done means" line, the diff and the builder's proof. Not the builder's chat: an agent that read the builder's reasoning tends to agree with it.
- **Read only.** It changes no code (7.2). It runs the tests, and opens the page or the Simulator to see for itself.
- **One verdict for each point:** "checked", "not done: <what is missing>", or "for the owner". A taste call is for the owner: "too bright" can be built as asked, but only the owner says whether it is right now.
- **Proof, not words.** A point with no proof fails. The proof is a file and a line for a text, a screenshot for anything on screen (taken by the checker, not only by the builder), and a test that passes for a behavior.
- **The verdicts go into the same list,** next to the builder's marks, so the owner sees both.

### 101.4 How it would be built

- **A list of points is data, on a chat.** The engine keeps it in its database: for each point its number, the words, the title, "done means", the state (open, doing, done, cannot, checked, not done, for the owner), the proof and the checker's note; and the message or the talk that it came from.
- **The split** is one small call of 83 (`claude -p --json-schema`, `codex exec --output-schema`), as 93.11. The schema asks for a quote under each point, and the engine checks that each quote is in the message, so a point with no words of the owner behind it cannot exist.
- **The loop has no model.** Plain code in the engine, on the events it already has: a turn ended, so it counts the open points, then pushes or starts the check; the check ended, so it sends the misses back or writes the report. After a restart of the host, it goes on where it was.
- **Two tools for the builder,** `read_points` and `mark_point`, and **one for the checker,** `check_point`, on the `pitwall` MCP server. A chat reaches only the list of its own chat, or, for the checker, of the chat it checks.
- **One commit for each point** when the points are separate, so that one can be reverted alone (as 93.12, question 6).
- **The picture.** A strip above the composer of the chat: "Points: 8 of 10 done, 6 checked". A tap opens the list: each row with its number, the owner's words, the builder's mark and the checker's mark. The same list sits in the card of the workspace (5.3) and in the PR description.

Made up to show the shape; not the owner's words:

```
 Points · 10 from your note of 14:05                         8 done · 6 checked
 ┌──────────────────────────────────────────────────────────────────────────────┐
 │  1  "in Settings it says Recieve, fix that"            done     ✅ checked   │
 │  2  "the orange of the Run button is too bright"       done     🟠 for you   │
 │  3  "the Voice row has the wrong icon"                 done     ✅ checked   │
 │  4  "the sidebar jumps when I open a chat"             done     🔴 not done  │
 │        checker: still jumps in a window narrower than 900 pt. Round 2        │
 │  …                                                                           │
 │  9  "the Talks page says No talk yet"                  doing                 │
 │ 10  "make the dots smaller"  (to confirm: the dots?)   open                  │
 └──────────────────────────────────────────────────────────────────────────────┘
```

### 101.5 First test, before any code

It works in Claude Code today, with no Bastion code, in a lead chat of this repository:

1. **A skill, `/points`.** It writes the owner's message to `.context/points.json`: for each point its number, the words, "done means" and `"state": "open"`. It works through the points and marks each one with its proof. Then it starts a sub-agent with a fresh context, which gets only `points.json` and `git diff`, and checks each point. Misses go back, up to 3 rounds. The reply is the list, with ✅, 🟠 and 🔴.
2. **A Stop hook.** While `.context/points.json` holds an open point, it blocks the end of the turn, with the open points as the reason. It keeps a count of its pushes in the file, and lets the turn end after 3 pushes that closed no point.
3. **One week on real voice notes.** Count the points dropped before (in past chats) and after, the points the checker caught, and the points the owner still found wrong.

### 101.6 Left out, and why

- **Ten chats for ten points.** Feedback points are small and touch the same screens. One chat, one list. Big points that deserve their own workspace are the split of 93.
- **A check after each point.** It multiplies the cost by the number of points. One check of the whole list at the end, then only the misses.
- **Ending on the agent's own "DONE"**, as the Ralph loop does. A phrase is still the agent's word.

### 101.7 Open questions, each with a proposal

1. The name: "Points", "Checklist" or "List"? Proposed: "Points", the owner's word.
2. When is a list made: on a tap, or always from three asks? Proposed: offered from three asks, made on one tap, never in silence.
3. Shown before it is sent, or sent at once? Proposed: shown, since the owner sees in 5 seconds that nothing was lost or made up. "Send as points, no look" can be a setting later.
4. Who checks before the workspace agent of 99 exists? Proposed: a new Reviewer chat, started by the engine.
5. Another vendor for the check? Proposed: yes when one is free (33); else the same vendor, in a fresh chat.
6. How many rounds? Proposed: 3, as 33 and 52.
7. A taste point ("too bright"): checked by the agent, or only by the owner? Proposed: the checker checks that it changed as asked; whether it is right goes to the owner, as a test item of "Needs you" (30.4).
8. Every chat, or only some? Proposed: every chat of every agent, since the engine runs the loop.

### 101.8 Status

Idea only. Not started. Not in PLAN.md. Unlike 93 and 99, it does not need Chief: the engine's turn events, three tools on the `pitwall` MCP server and a Reviewer chat are enough, so it can come before both. The first test of 101.5 needs no Bastion code. 101 points at 5.2, 5.3, 7.2, 30, 30.4, 33, 52, 73, 83 and 93, at 99 (PR #122, not merged yet), and at CONTRACTS-3.md 16.4 and CONTRACTS-11.md. One sentence in 93.7 points at 101.

Sources: [Anthropic: effective harnesses for long-running agents](https://anthropic.com/engineering/effective-harnesses-for-long-running-agents); [Claude Code docs: hooks](https://code.claude.com/docs/en/hooks); [Claude plugins: Ralph Loop](https://claude.com/plugins/ralph-loop); [DeepWiki: the Ralph Wiggum plugin of Claude Code](https://deepwiki.com/anthropics/claude-code/4.5-ralph-wiggum-plugin); [Anthropic: building effective agents](https://www.anthropic.com/engineering/building-effective-agents).

## 102. Still to do for this list

- The settings window of Conductor has more than its reference. To list it, the owner sends a screenshot of each settings tab, or allows the assistant to read the window (this opens the settings over his chat for a moment).
- Check each "Add" above against the parts of PLAN.md, and give each one a part.
- Ideas added 13 Nov, all idea only and not started: 15.10, 15.11, 15.12, 26.1, 26.2, 26.3 and 60. They are not in PLAN.md.
- Ideas added 15 Nov, all idea only and not started: 3.7, 61, 62 and 63. They are not in PLAN.md. Pointers only, not new sections: 3.1 points at 3.7 and at 3.8. Sections 6, 9 and 29 point at 3.7. 7.4, 12.4, 15.9 point 15, 17.6 and 30.2 point at 61. Section 62 is intra-turn prompting. No other section points at it. One sentence in 19.6 points at 63.
- Ideas added 14 Nov, all idea only and not started: 3.8 and 29.1. They are not in PLAN.md. The question of where a habit runs, in 15.9 point 16, points at 3.8. It is not a new section. On 20 Nov the Grok Bot VM subsection moved from 3.6 to 3.7, because the 15 Nov guest idea was also numbered 3.6. The second item 15 in 15.9 moved to 16 for the same reason.
- Ideas added 17 Nov, all idea only and not started, in the three sections above: 64, 65 and 66. They are not in PLAN.md. Section 64 is Franprix images on a grocery suggestion. Section 65 is feedback as a tool of the agent. Section 66 is one user dashboard, on the Mac and the iPhone, for that feedback and those suggestions. 66 points at 3, 5, 30 and 63. One sentence in 3.1, in section 5, in section 30, in 32 and in 63.4 points at them.
- Ideas added 20 Nov, all idea only and not started: 67 and 68. They are not in PLAN.md. Section 67 is usage and conversations on the dashboard of section 66. Section 68 is a general chat with Chief on that dashboard. 67 points at 25 and at part 6. 68 points at 5 and at 5.8. One sentence in section 25 points at 67. One sentence in 5.8 points at 68. Section 66 points at both.
- On 21 Nov, in the merge with main (PR #63), the sections added from 13 to 20 Nov moved after main's 59, in the same order: 33 became 60, 34 became 61, 35 became 62, 36 became 63, 38 became 64, 39 became 65, 40 became 66, 41 became 67 and 42 became 68. Main's own 3.6 (open a device) kept its number, so the guest idea became 3.7 and the Grok Bot VM 3.8. The answers in the owner notes keep the numbers of their day.
- Seven of those ideas are also in a section of main, and each says so in its first line: 3.8 and 38, 15.12 and 54, 26.2 and 33, 60 and 59 (and 44), 62 and 56, 65 and 40, 67 and 36 and 37. To decide for each pair: one section, or both.
- Idea added 22 Nov, idea only and not started: 69, a chat with no project. It is not in PLAN.md. It points at 19 and at 68. "Still to do for this list" moved from 69 to 70.
- Idea added 22 Nov, idea only and not started: 70, one profile of how the owner builds, applied to every new project. Not in PLAN.md. 70 points at 27, 28.6 and 32. One sentence in 28.6 and one in 32 point at 70. "Still to do for this list" moved from 70 to 71.
- Idea added 22 Nov, idea only and not started: 72, choose the stack of a new project by seeing it, a lesson on the one picked, and a map of the app. Not in PLAN.md. 71 is taken by PR #92, not merged yet. 72 points at 16, 28, 28.6, 30.4, 32, 38, 41, 44, 56 and 70. One sentence in 28.6 and one in 44 point at 72. "Still to do for this list" moved from 71 to 73.
- Idea added 22 Nov, idea only and not started: 76, the iOS Simulator streamed inside Pitwall, driven by touch and keys from the Mac and the iPhone. Not in PLAN.md. 76 points at 3.1, 3.6, 42.4.1, 42.4.2, 52.3 and 57.2, and at PLAN.md B14. One sentence in 42.4.2 and one in 57.2 point at 76. "Still to do for this list" moved from 76 to 77.
- Idea added 22 Nov, idea only and not started: 77, Bastion in a web browser, with a passkey login and no app to install. Not in PLAN.md. 77 points at 3.5, 38.2, 38.3, 38.5 and 57.1, at PLAN.md part 7 and part 8, and at ARCHITECTURE.md 5.2, 6, 10 and 11. One sentence in 3.5 and one in 38.2 point at 77. "Still to do for this list" moved from 77 to 78.
- Idea added 22 Nov, idea only and not started: 78, an Activity page for each machine: memory, CPU and energy by project and by workspace, every build and test that runs, in plain words. Not in PLAN.md. 78 points at 3.1, 3.6, 5.2, 17.2, 41, 75 and 79. One sentence in 5.2, one in 17.2 and one in 41.10 point at 78, and section 79 points at it twice.
- Idea added 22 Nov, idea only and not started: 79, a server Mac that comes back by itself: its uptime and health, a start after a power cut, a login by itself, and "Restart this Mac". Not in PLAN.md. 78 is taken by PR #103 (the Activity page of each machine), not merged yet. 79 points at 3.1, 3.2, 3.4, 3.5, 3.6 and 78. One sentence in 3.1, one in 3.4 and one in 3.5 point at 79. 79.8 is the list of onboarding steps. "Still to do for this list" moved from 78 to 80.
- Idea added 23 Nov, idea only and not started: 80, a second Mac as a spare: the owner's Mac mini in the US takes over a workspace when charlot is down, from a copy that charlot sends after each turn. No sync of the database. Not in PLAN.md. 80 points at 3.1, 3.2, 3.3, 3.6, 73, 75, 79 and 40, at ARCHITECTURE.md 1, 4.5, 22.4 and 22.10, and at CONTRACTS-7.md D5 and CONTRACTS-8.md sections 2 and 7. One sentence in 3.2 points at 80. "Still to do for this list" moved from 80 to 81.
- Idea added 23 Nov, idea only and not started: 84, what a long chat costs: the curve of its context and the curve of its price across the messages sent, from the credits and the limits of Codex, and a nudge to start a new chat with a summary. Not in PLAN.md. PR #105 took 80. PR #106, not merged yet, also holds 80 and will likely move to 81; 82 and 83 are held by PR #107, not merged yet. 84 points at 20, 36, 37, 59 and 67, and at CONTRACTS-5.md 12.1 and 12.2. One sentence in 37.4 points at 84. "Still to do for this list" moved from 81 to 85.
- Idea added 23 Nov, idea only and not started: 93, ten things at once: Chief splits a message or a voice talk into tasks, ideas and questions, groups small tasks into one queue, puts review steps and tests by the owner in the middle, and shows the plan as a graph that the owner changes by hand or by voice before one yes; the engine runs it with no model. Not in PLAN.md. PR #110 holds 85, PR #111 holds 88 to 91 and its list at 92, two PRs hold 86, and PR #116 holds 94. 93 points at 5, 5.2, 5.3, 5.5, 7.2, 7.4, 19, 19.4, 30, 30.4, 35, 36, 37, 73, 74.3, 82.2, 88 and 89, and at CONTRACTS-11.md. One sentence in 19.4 and one in 74.3 point at 93. "Still to do for this list" moved from 85 to 95.
- Idea added 23 Nov, idea only and not started: 94, make your own screen: a prompt that people give to their agent, and the agent builds a web panel that plugs into Bastion, with live data from the engine through a small library, in a sandbox. Not in PLAN.md. 85 to 92 are held by other workspaces, not merged yet (85 and 86 twice, 87, 88 to 91), and 93 is PR #117. 94 points at 8, 14, 27, 28, 30, 31, 36, 37, 38, 69, 73 and 77, and at CONTRACTS-4.md section 9. One sentence in 14 points at 94. "Still to do for this list" stays at 95.
- On 23 Nov, section 80 was rewritten after the owner's second message (sm-2): spare Macs in order, who keeps a copy, logins checked every hour in place of a copy, the takeover by itself with a witness, the return of charlot, and Exo. Its title changed. One sentence in 3.2 and one in 21.5 point at it.
- Idea added 23 Nov, idea only and not started: 97, a level for each workspace: the owner keeps it and Chief only reads it, Chief drafts the messages, or Chief steers it and brings back only the result. Not in PLAN.md. It was 80 in PR #106; 80 went to the spare Macs (PR #105), 81 to 96 are taken or held by other workspaces (96 is PR #119), so it took 97. 97 points at 5, 5.2, 5.3, 5.4, 5.7, 7.1, 7.2, 7.3, 7.4, 23, 30, 32, 35, 37, 45, 69 and 93. One sentence in 5.2 and one in 7.3 point at 97, and the two mentions of PR #106 in 93 now say 97. "Still to do for this list" moved from 95 to 98.
- Idea added 23 Nov, idea only and not started: 82, "Needs you" as a workbench: the card on the right is a draft that the owner fills (text, voice notes, pins, files, a talk with Chief), sent with one Send at the top right; PRs from GitHub as items, with their message, files, a visual and the running server; and a visual for each item, made as data by plain code, the agent or one small call (83). Not in PLAN.md. 82 points at 5, 8, 30, 35, 41, 56 and 73. One sentence in section 30 points at 82.
- Idea added 23 Nov, idea only and not started: 83, small calls: one structured answer from a small model, the same through Claude Code (`--json-schema`), Codex (`--output-schema`) and OpenCode (to check); a chat's title from its first message, and a summary at the top right of the chat after every 3 messages of the owner. Not in PLAN.md. 83 points at 5.2, 30, 44, 82 and ARCHITECTURE.md 19 and 21. 82.7 now makes its visuals with it, not with Chief. One sentence in 5.2 points at 83.
- Idea added 23 Nov, idea only and not started: 101, every point of a voice note done: the owner's recorded feedback becomes a numbered list with the owner's words, the engine keeps it in the agent's context and pushes the agent until every point is marked with its proof, then the agent above it checks each point in a fresh context and sends the misses back, up to 3 rounds. Not in PLAN.md. 98 was this list; 99 and 100 are held by PR #122 and PR #123, not merged yet, so it took 101. 101 points at 5.2, 5.3, 7.2, 30, 30.4, 33, 52, 73, 83, 93 and 99, and at CONTRACTS-3.md 16.4 and CONTRACTS-11.md. One sentence in 93.7 points at 101. "Still to do for this list" moved from 98 to 102.
