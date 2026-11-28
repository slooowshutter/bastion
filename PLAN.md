# Bastion: plan for your own IDE

"Bastion" is a working name. Date: 10 Nov 2026, changed on 11 Nov after your notes of that day. Status: the plan is final since 11 Nov, and Step 0 of IMPLEMENTATION.md is next. No code exists. Two small tests ran, and no others.

- Technical design: [ARCHITECTURE.md](ARCHITECTURE.md)
- Build steps for the agents: [IMPLEMENTATION.md](IMPLEMENTATION.md)
- 8 research reports: [research/](research/)
- 5 review reports that corrected this plan: [review/](review/)

## The urgent things: where they stand on 11 Nov

1. **Your code folder: done.** `Code` was back at `~/Documents/Code` when I checked on 10 Nov at 15:43, and git works again. I did not move it.
2. **Your old chats: backed up.** A copy of the Conductor database is at `~/Backups/conductor/conductor-2026-11-10.db` (8.8 GB). **Your part, before 20 Nov:** open each of your 2 cloud organizations in Conductor. If a workspace is there, right-click it and choose "Transfer to local". Then use Settings, Account, Export data.
3. **The 30-day cleanup: stopped.** `cleanupPeriodDays` is now 3650 in `~/.claude/settings.json`.
4. **Still open: let me see the home Mac.** Disconnect NordVPN and start Tailscale for one hour, then reply "done". I check its disk, tools, logins, iCloud setting and power settings.

## 1. Summary

Build one native Mac app and one small engine. The engine runs on your home Mac and owns all the work: worktrees (one code folder for each task), agents, terminals and builds. The app on the laptop is a screen. Close the laptop and nothing stops. Open it and the app catches up.

You told me on 11 Nov that you do not want me to decide what goes in which version. So this plan has no versions now. It has one product and one build order. The order comes only from what each part needs.

| # | Part | Needs |
|---|---|---|
| 1 | The engine on the home Mac, the app, and terminal tabs with a target | Nothing |
| 2 | Projects, workspaces and organizations, with the sidebar | 1 |
| 3 | The chat screen with Claude Code, checkpoints, the usage record and the tool hub | 2 |
| 4 | Tools panel, MCP for all agents, sub-agents on any agent, the device tool | 3 |
| 5 | Codex and OpenCode in the same chat screen, and OpenAI-compatible addresses | 3 |
| 6 | Review: your editor, diff, PRs, checks, notifications, account switch, usage dashboard | 2 |
| 7 | The iPhone app | 3 |
| 8 | Other hosts: any machine, a VM, "take offline", then our own VM provider with a monthly fee | 1 |

Parts 4 to 8 do not depend on each other. You choose their order.

**Time.** You expect about one week, because agents write the code. My first estimate was 18 to 22 weeks until you stop using Conductor. I do not plan by weeks now. We build part 1, I report the real time, and you then have a measured number.

You also told me that you do not want agents in a terminal. In this plan an agent never needs a terminal tab. The terminals on the right are for your own commands.

**One limit that you must know.** A "Local" tab is a normal shell on the laptop. It does not see the files of a workspace, because the only copy is on the home Mac. Example: an agent on the home Mac changes the web app. In a "Home Mac" tab, `npm run dev` runs the new code. In a "Local" tab, the new code is not there. "Take offline" moves one workspace to the laptop. It is in part 8 (decision B22).

**What changed since 6 Nov.** On 6 Nov I recommended the Paseo server as the engine, with native apps on top. You then asked for a full new IDE from scratch, so this plan writes its own engine. I read "from scratch" as "own engine too". If you meant only "own app", tell me (decision 1).

![Architecture](diagram/architecture.png)

## 2. Why now, and what your data says

Conductor announced on 4 Nov 2026 that it is joining Meta. Its own page says:

- 13 Nov: cloud workspaces become read-only.
- 20 Nov: Conductor starts to delete cloud data.
- "Early 2027": the local app "will start winding down", and Conductor deletes "all Conductor user data". The page does not say if this includes files on your Mac.

The chat screen can arrive after Conductor starts to wind down. If that happens, the stopgap is a vendor app with a chat screen, not a terminal. The Claude desktop app and the Codex app can both work on the home Mac over SSH, according to their docs.

I counted your own Conductor data on this laptop:

- You made 1,262 workspaces in 8 months: about 5 each day on average, and 7 to 10 each day since June. 52 are open.
- You use one agent at a time, and the agent changes. In August and September: Codex 561 chats, Claude 88. Since 1 October: Claude 303, Codex 8.
- Most workspaces have one chat. 44% reach a pull request.
- You have 0 setup, run or archive scripts, and 0 pins, notes, linked folders and port forwards.

So the product is one fast loop: create a workspace, chat, read the diff, open the PR, archive. You run about 20 tasks in parallel.

What became of the things you talked about:

| Your idea or question | In this plan |
|---|---|
| The home Mac is the main machine. Laptop and phone are mirrors | Yes. It is the base of the design |
| Terminals, one for local and one for the VM or Mac | Part 1 |
| No new chat at a usage limit | Part 6: the chat continues on your next account by itself (section 5) |
| See the usage of each account | Part 6, from documented sources only: the limit messages in the chat stream and the usage report of Claude Code. An account with no chat today needs one short check. I must test that this check costs no usage |
| A look of your own, more beautiful than Conductor | Done on 11 Nov: you picked design 15, "Focus", from 20 designs in `design/explorer/`. The app has this layout from part 1 |
| Fast and native on Apple Silicon | Yes. The app is Swift. Nothing needs an Intel Mac or other hardware |
| Later, a VM or endpoint in place of the Mac | The design allows it from the first day. The first real VM is part 8 |
| Start on the laptop, continue on the phone | The engine makes this possible from part 1. The iPhone app is part 7, and you choose when (decision 7) |
| Redis pub/sub | Not used. The engine keeps the history itself, so a closed laptop misses nothing |
| A VS Code extension, a theme, or a rebuild of VS Code | Not used. An extension cannot change the shape of VS Code. This is your own app |
| VS Code extensions | They do not run in Bastion. An "Open in Cursor" button opens the workspace in Cursor |
| Other people with their own host, rented VMs | Part 8. A sale needs vendor agreements first (section 6) |
| OpenCode and other agents | Part 5: the same chat screen as Claude Code, through one shared adapter. Before that, they run in a terminal tab |
| Where the CLI and the dev server run (your note of 11 Nov) | On the home Mac, with the agent. See "How you run and test" in section 4 |
| Swap any part: agent, model address, tools, host (your note of 11 Nov) | Yes, part by part. See "What you can swap" in section 4 |
| Organizations for work and personal, on three Macs | Part 2 |
| A tool that runs commands on the Mac in front of you | Part 4, with an approval for each command |
| A tools panel, MCP added one time for all agents, sub-agents on any agent (your fourth note) | Part 4 |
| Our own VM provider with a monthly fee (your fourth note) | Part 8, after vendor agreements |
| Merge Conductor and Cursor (your note of 11 Nov) | Your own editor inside the app. It starts with a code view, small edits and the diff. It grows with the features that you miss from VS Code. No fork of VS Code and no VS Code code inside (decision B18). "Open in Cursor" stays as a button |
| A usage dashboard: tokens by agent, account and model, every limit over time, and a log of every part (your notes 10 and 11) | Recorded from part 3. The dashboard is in part 6. See "Usage and logs" in section 4 |
| One main agent over all workspaces, a brief for each chat, a board, a live page, process control and voice (note 25 of 11 Nov) | In `docs/TODO.md` section 5, with the software factory part (note 26). Proposed as part 9, "Pit wall", after part 3. Not in the build order yet |
| Notebooks with an agent inside the cells, and the engine as the Jupyter server (your notes of 19 Nov, `notes/2026-11-19-owner-notes-notebooks.md`) | You said "build it" on 19 Nov. Design in `docs/TODO.md` section 51, steps in 51.12. Proposed as part 10, "Notebooks". Needs part 3 (the tool hub) and the editor of part 6 |
| Sub-agents on Fable 5.2 only | Done. All 13 sub-agents ran on Fable 5.2: 8 for research, 4 for review and 1 for a last check |

## 3. Principles

1. **The host owns the work.** A screen only shows it.
2. **One engine and one protocol for every host.** "Local" is a host like the others.
3. **Run the vendor programs unchanged.** The app never reads a login token.
4. **Use proven parts.** The agent programs of the vendors, an existing terminal view and Tailscale remove months of work.
5. **Build only what your data shows you use.**
6. **Never lose work.** The app deletes no chat and no code by itself.

## 4. The product, part by part

The numbers are the build order of section 1. They say what a part needs, not what matters more.

**Part 1: terminals with a target.**

- You open terminal tabs. Each one starts on "Local" or on "Home Mac", in a folder that you pick.
- A Home Mac terminal keeps running when the laptop sleeps.
- Done when: you close the laptop for 1 hour during a build. You open it, the terminal shows the correct screen, and you can scroll back through that hour.

**Part 2: projects, workspaces and organizations.**

- Add a project in three ways: open a folder of the host, clone from GitHub, or quick start (a new folder with git and a private GitHub repository).
- A project has four settings: its base branch, the files to copy (default `.env*`), the shared folders, and one setup command.
- Create a workspace: one worktree on one new branch from the base branch. It gets a random city name, the copied files, a link to each shared folder, a `.context` folder and its own port range. Then the setup command runs.
- An organization, for example "Work" or "Personal", has its projects, its Claude accounts in an order, its GitHub login and its host. A GitHub login has a name and is made once on a host.
- A sidebar shows all workspaces by status and by organization.
- One computer is enough. A person with no Mac at home uses "Local" as the host.

**Part 3: the chat screen and the tool hub.**

- The chat is in the middle. You pick the model and the effort under the text box, for example Opus 5.5 or Fable 5.2.
- You get several chat tabs, permission prompts as buttons, pasted images, and a queue while the agent works.
- Each row in the sidebar shows if its agent works, waits for you, or is done.
- Your dictation tool types into the text box, as in any Mac app.
- Terminals stay on the right, for your own commands.
- The tool hub: the engine offers tools to every agent through MCP (a common plug for tools). Part 4 builds on it.
- An engine restart does not stop your terminals, and it waits for a chat to finish its turn.
- The engine records every turn in one standard format: tokens, tools, timing and the limits of the account. See "Usage and logs" below.
- A checkpoint saves the code before each of your messages and after each agent turn. Each of your messages has "Restore to here".
- Pasted images and files go to `.context/attachments/`. Each agent learns at start about `.context`, the shared folders and its port.
- Done when: you do one real task from start to end in the chat screen.

**Part 4: tools, MCP and sub-agents.**

- A tools panel in each chat lists every tool of the current agent: its built-in tools and your own.
- The list changes when you change the agent, because Claude Code and Codex bring different built-in tools.
- You turn a tool on or off in that panel.
- You add an MCP server one time, in the app. The engine connects to it and offers its tools to every agent. Example: you add your Notion MCP once, and Claude Code, Codex and OpenCode all see it.
- Each agent writes MCP settings in its own format. The engine handles that: you never write the same MCP three times. A test for each agent proves that it sees and calls the tools.
- Sub-agents: you choose which sub-agents exist and which model each one uses. I checked this on this laptop for Claude Code and for OpenCode. Codex has sub-agents too, but I did not yet find how to set the model of each one.
- A sub-agent on another agent works through the hub. Example: Claude Code calls a tool, the engine starts OpenCode with a DeepSeek model in the same workspace, and the result returns to Claude Code.
- The device tool: the agent at home runs a command on the Mac in front of you. Example: your 16-inch, with all your files.

**Part 5: more agents.**

- Codex and OpenCode in the same chat screen as Claude Code.
- An OpenAI-compatible address, as a setting of an agent that supports it, such as OpenCode.
- Each agent gets its own usage adapter, so the dashboard counts all agents in the same way.

**Part 6: review, and the move off Conductor.**

- The file tree, your editor (read, small edits, and a save that fails if the agent changed the file), the diff, the PR on your click, and the checks.
- A "behind by N" mark, and one button that asks the agent to rebase.
- Archive, with a list of the files that would be lost, and restore.
- A Mac notification when an agent stops or asks, and "next unread".
- The chat continues on your next account when one is empty, and you see the usage of each account.
- The usage dashboard (see "Usage and logs" below).
- A link that opens a dev server of the home Mac in your browser, and `localhost` forwarded to your Mac.
- A button that opens Screen Sharing to the home Mac, for the iOS Simulator.
- Your 52 open workspaces move to the home Mac.
- Done when: you do not open Conductor for one week.

**Part 7: the iPhone app.**

- It uses the same engine and the same Swift code as the Mac chat.
- You start a chat on the work Mac, leave, and continue on the phone.
- The phone notifies you when an agent needs you.

**Part 8: other hosts.**

- Any SSH machine as a host, and a workspace that moves between hosts.
- A VM in place of the 14-inch. Other people plug in their own VM.
- Then our own VM provider, with a fixed monthly fee. Section 6 has the conditions: each user logs in with their own Claude or ChatGPT account, and we cannot resell usage.
- "Take offline": one workspace moves to the Mac in front of you, for example for a plane. It moves back when you are online again.

**How you run and test (your note of 11 Nov).**

- Everything runs on the home Mac: the agent, your CLIs, the dev server and the tests. The agent sees every error there, so it can fix it.
- Your laptop and your phone run nothing. They show the chat, the diff and the terminals.
- To see a web app, you open the private Tailscale address of the home Mac in a browser, for example `http://home-mac:3000`. This works on the laptop and on the phone, and only your devices can reach it.
- Do not make a public address. A public dev server is open to everyone on the internet.
- You install and log in each CLI once on the home Mac: `gh`, `vercel`, `supabase` and the others.
- For FitFight on iPhone, the build runs on the home Mac, and you test through TestFlight as today. The Simulator also runs on the home Mac, and a button opens Screen Sharing to see it.
- One case needs your laptop: a tool that works only there, for example the Xcode window. "Take offline" is for that case. It is in part 8.

**Where things live (decisions B1 to B22).** The home Mac holds everything. The Mac in front of you holds nothing.

| Thing | Where it is | At archive | In a new workspace |
|---|---|---|---|
| The project: main copy of the code, master `.env` files | `~/Documents/Code/<project>` on the home Mac | Stays | It is the source |
| A workspace: its own copy of the code, on its own branch | `/opt/bastion/w/<id>` on the home Mac | Removed. A checkpoint keeps the uncommitted work | A new copy from the base branch |
| `.env` files in a workspace | Copied from the project folder | Removed | Copied again |
| Shared folders, for example `data/` | One time, in the project folder. Each workspace has a link | Stay | Already there |
| `.context`: pasted images, notes, plans | In the workspace, never committed | Kept with the archive | A new empty one |
| `node_modules` and other folders that a command builds | In the workspace | Deleted | Built by the setup command |
| Other files that are not in git | In the workspace | The app lists them with sizes and asks | Not there |
| Chats, checkpoints, terminal history | The engine on the home Mac | Kept | New |

- A shared folder keeps its path. In a workspace, `data/` still reads and writes as `data/`. The agent does not need to remember anything. The engine also tells each agent at start which folders are shared, because a change there is a change for every workspace.
- No big file ever travels to your Mac. When you open a file, only that file travels.
- **On a plane.** With Wi-Fi on the plane, everything works as usual. With no internet, your Mac cannot reach the home Mac. So before you leave, you click "Take offline" on a workspace. The app copies the code, the uncommitted work, the `.env` files and the `.context` folder to your Mac, and runs the setup command there. You then code by hand in the app's editor and in Local terminals. An agent needs the internet, so it does not run. Back online, you click "Send back" and the home Mac continues from your changes. A workspace lives on one machine at a time, so nothing can conflict. This is in part 8.

**What you can swap (your third note of 11 Nov).** Each part sits behind one plug, so another part can replace it.

| What | You can use | How | Part |
|---|---|---|---|
| Where the work runs | The home Mac, or only the Mac in front of you, or later a VM | The same engine runs on each. A person with one computer uses "Local" as the host | 2 and 8 |
| The agent | Claude Code first, then Codex, then OpenCode and others | One adapter for each agent program. The chat screen stays the same | 3 and 5 |
| The model address | A subscription, an API key, or an OpenAI-compatible address | It is a setting of the agent. OpenCode is the agent for an OpenAI-compatible address | 5 |
| Tools | Turn a built-in tool on or off, and add your own tools | Your own tools use MCP, a common plug for tools that Claude Code, Codex and OpenCode all read. Web search in Claude Code is a built-in tool, and you can replace it | 4 |
| Sub-agents | Which sub-agents exist, and which model each one uses | Claude Code and OpenCode accept sub-agents with a model for each. The app edits that list. The hub adds sub-agents on another agent | 4 |
| Organization | "Work" and "Personal", each with its code, its Claude account and its host | A workspace belongs to one organization and uses its account | 2 |

**How the window shows where code runs.** A workspace lives on one machine. Its chat, its agent and its dev server run there. Only a terminal tab or the device tool can point at another machine. Three rendered options are in `design/where-it-runs/`. My pick is option A: a chip in the workspace header, and a colored dot with the machine name on each terminal tab (decision 15).

Your three Macs fit this. The 14-inch at home is the host. The 16-inch and the work MacBook Air are screens, and so is the phone. You start a task on the work Mac and continue on the phone, because the task runs on the 14-inch.

**A tool that runs a command on the Mac in front of you.**

- It is possible. Each of your Macs runs the small Local engine. The agent at home calls the tool, the engine sends the command to that Mac, and the output comes back.
- It works only while that Mac is awake and connected.
- The risk is real. An agent that reads a bad web page could run commands on your work Mac, with your cloud logins. So each command shows an approval card on that Mac, unless you allowed that exact command before.
- It is in part 4. It needs the tool hub of part 3.
- A second way exists for your files on the 16-inch: a chat whose host is the 16-inch itself. That agent sees all local files and pauses when the Mac sleeps.

**Work code.** Check the rules of your employer before work code and work logins run on your home Mac. If the rules forbid it, the work organization uses the work Mac itself as its host. Its tasks then pause when that Mac sleeps.

**Usage and logs (your notes 10 and 11 of 11 Nov).**

- The engine keeps every part of every turn: your message, each answer block, each reasoning block that the agent shows, each tool call with its input, its output and its time, each retry, each error and each sub-agent run.
- Each turn also gets one usage record in one standard format, the same for Claude Code, Codex and OpenCode. The buckets are: new input, cache read, cache write, output and reasoning.
- The agents count in different ways. Example: Codex counts cached tokens inside its input number, and Claude Code counts them beside it. The adapter of each agent converts to the standard buckets, so you can add and compare the numbers.
- A number that an agent does not report stays empty. It is never shown as 0. Example: Claude Code gives no separate reasoning count, and the standard interface of OpenCode gives cost but no token split.
- Each record carries the organization, the account or the name of the API key, the agent, the model, the workspace and the chat.
- Limits: when you send a message and when the turn ends, the engine records every limit of that account. For Claude Code: the 5-hour window, the weekly window, and each weekly limit for one model family, for example Fable. For Codex: its two windows. An API key and OpenCode have no such windows, so only tokens and cost are recorded.
- The engine reads the limits only through the agent's own commands: the `/usage` report of Claude Code and the rate limit call of Codex. It reads no login token. The numbers are for you to see. They never choose the account.
- The dashboard is in part 6. It shows:
  - tokens by agent, account, model, organization and workspace;
  - each limit as a line across the week, with its resets;
  - a grid of hour by weekday that shows when you use the most;
  - what each turn used, and how far it moved each limit;
  - the tools, by number of calls, time and failures.
- Not possible: a log of the raw network requests of a subscription login. It needs a proxy, and section 6 forbids that. It is possible for an API key (decision B15).
- Not tested: that the limit check of Claude Code uses no usage, and how long it takes. ARCHITECTURE.md section 21 has the design and the two tests.

**What still differs from local work:**

- Typing in a "Home Mac" tab travels to the home Mac and back. I measure the delay in part 1 and report it.
- With no internet, only "Local" tabs work.
- Xcode and the Simulator run on the home Mac. Xcode on the laptop cannot open a folder on the home Mac. You see an app build through TestFlight, as today.
- A web app that runs on the home Mac does not open at `localhost:3000` on the laptop. You use the address of the home Mac.

**What stays out:** run scripts, custom actions, cloud workspaces, team accounts, Linear, notes, pins and linked folders. Your data shows zero use. A full code editor is not in the first build: the app's own editor starts small and grows (decision B18). One setup command for each project is in, since your note of 11 Nov.

**Your current work.** In part 6, I copy the 52 open workspaces, their repositories and their chat files to the home Mac, at the same paths. One pilot workspace goes first, with checks. The other 155 folders are leftovers and stay on the laptop. During the change, you use a workspace in Conductor or in Bastion, never both. One limit: chats older than 11 Oct exist only in Conductor's database, and the new app will not show them. On 6 Nov I said that your old chats should come across. That is true only for chats that still have a file.

## 5. Architecture: the choices and the reasons

**The engine is Rust. The app is Swift.** The engine must also run on Linux later, and its hard parts are terminals, process control and file watching. Rust has proven parts for all of them. The Codex CLI uses the same parts. The cost for you: the engine is in a language that you do not read, and its builds are slower. Agents write and review it.

**One protocol, with numbered events.** Each change on the host gets a number. Example: you close the laptop at event 4,812. The home Mac continues to 5,340. You open the laptop, and the app says "my last event is 4,812". The home Mac sends 4,813 to 5,340. If too much changed, it sends a fresh copy. Four teams reached this same design independently. I copy the design, not their code.

**Terminals never wait for a screen.** The home Mac reads each terminal at full speed and writes every byte to a file. After a break, the app gets the exact missing bytes. After a very long break, it gets the current screen and the last 5,000 lines. A slow connection cannot slow a build.

**The "Keeper" keeps terminals alive.** It is a small helper process that holds each terminal open when the engine restarts or crashes. A first test on this laptop passed. A planned restart loses nothing. A crash can lose the last bytes of output, and the app marks that place. The Keeper comes with part 2. In part 1, an engine restart stops its terminals.

**Agents run as the vendors ship them, behind your chat screen.**

- The chat screen starts the official `claude` program in its JSON stream mode (text messages for programs, not a screen). Conductor works the same way today.
- Anthropic documents the output of that mode. The control messages that a chat screen needs have no public specification.
- The docs also say that a future default will stop reading the subscription login in this mode. Every app with a chat screen for Claude has this risk, Conductor included.
- So each chat keeps one emergency exit, "Open in a terminal". You use it only if the stream mode breaks.
- Codex gets its chat screen through `codex app-server`, the interface that the Codex VS Code extension uses.

**Accounts: one after the other (your decision of 11 Nov).**

- Each organization has its Claude accounts in an order that you set. Anthropic documents several accounts for work and personal.
- A chat uses the first account. When that account has no usage left, the engine continues the same chat on the next account. The chat shows one line, for example "Continued on account B".
- The engine stays on that account until it also has no usage left. If no account has usage, the chat waits for the first reset.
- The engine learns "no usage left" from the limit message that Claude Code itself sends. It reads no login token.
- The chat and its history stay. Two costs are real. The first message on the new account is slow and uses much of its 5-hour window. Some models also lose their earlier private reasoning (the model's hidden thinking notes).
- My reading of the risk did not change. A switch that the app does by itself is medium to high risk under Anthropic's policy of 12 Nov. You know this and you chose it. One setting turns it off, and the app then asks you each time.
- The engine uses your account folders as they are (`~/.claude` and `~/.claude-b`), so your skills, plugins, MCP servers, instructions and memory work as today.

**Two places on disk.** A project keeps its main folder where you want it: `~/Documents/Code/<project>` on the home Mac. A workspace lives at `/opt/bastion/w/<id>` on every host, outside `~/Documents` and iCloud. The incident of 10 Nov shows why: iCloud "Desktop & Documents" must be off on a host, and the engine checks it. The same workspace path on every host also lets a chat move to another host later.

**The app is native.** AppKit (Apple's older, faster Mac toolkit) draws the window, the sidebar, the terminal and the code view. SwiftUI draws the small parts. The native chat list is the known hard part. In May 2026 one developer documented that three native text systems failed for a streaming chat while a web view worked. I test three versions on a 5,000-message chat beside part 1 and keep the fastest.

**Security from the first day.** The engine listens only on the Tailscale address, never on the public internet. It asks Tailscale who connects, accepts only your devices, and checks one secret that the app keeps in the Keychain. The CI user (the other account on that Mac, which runs the FitFight builds) cannot connect. A hardware key for each device comes with the iPhone app.

**The host can change.** No message contains a host path or a user name. A file is "workspace ID plus relative path". In part 1 the engine also builds for Linux, and one terminal test runs in a Linux VM on the laptop. This proves that the engine and the protocol do not depend on macOS. It does not prove a rented VM, the install on a new machine, or the move of a workspace. Those are part 8.

For FitFight, a Linux host is not a swap. An agent there can edit Swift code and run the `web/` part. It cannot run Xcode, the Simulator or `scripts/app-mirror-check.sh`. FitFight stays on a Mac host: the home Mac, or a rented Mac at about 149 EUR or USD a month. I did not check this price again.

## 6. Rules we follow

This is my reading of the current terms. It is not legal advice.

- **Allowed:** your own app starts the unmodified `claude` and `codex` programs, and you log in through their own login. This also holds on a host that you control.
- **Allowed:** to pay for two Claude accounts. Anthropic documents how to use several accounts.
- **Not allowed:** an app that reads, stores or forwards a login token, or that calls private endpoints. Your `claude-lb` script does this today for its usage view (decision 6).
- **Automatic account switch:** you chose it on 11 Nov, in its simplest form: one account, then the next when the first is empty. A new Anthropic Usage Policy starts on 12 Nov 2026. It adds "or create multiple accounts" to a clause about getting past restrictions. A manual, confirmed switch is low to medium risk. An automatic switch, or a program that picks the account with the most unused limit, is medium to high risk. The penalty can be the loss of the accounts with no refund.
- **Conductor:** its terms forbid use of Conductor to develop a competing product. I wrote this plan in a Conductor workspace. For a private tool the risk is low. For a product that you sell, it is a real risk. The next work must happen outside Conductor, and we copy no asset, text, name or database format.
- **If you sell it later:** you need Anthropic's Commercial Terms, OpenAI's approval for ChatGPT logins, and a lawyer.

## 7. How we start

- **The steps are in [IMPLEMENTATION.md](IMPLEMENTATION.md):** Step 0, then the cards of part 1, with who writes each one and the test that proves it.
- **Before any code:** Step 0. I write the contracts and the skeleton, so that a fast model has exact files to follow. The code lives in this repository.
- **Then part 1.** Beside it, separate agents run the tests that decide the chat design. They are the Claude JSON stream and the chat list speed in three versions. They also test an account switch with a long chat, and the Keeper as a background service.
- **At the end of part 1,** I report the real time it took. You then choose the order of parts 4 to 8.
- **Who writes the code (your idea of 11 Nov).** A fast model writes, and I review. I split the work into small tasks, each with a clear description and a test. Several OpenCode agents with DeepSeek V4.1 Flash write them at the same time, each in its own copy of the code. They use your OpenRouter key (your choice of 11 Nov). Each one must pass the build and the tests. Then I read each change, run the tests myself, and send it back or fix it.
- **A first test of this passed on 11 Nov.** DeepSeek wrote a small Rust library with 4 tests in 25 seconds, through OpenCode. I ran the tests again and read the code: it was correct.
- **What I keep for myself:** the hard parts, where a small error costs days. They are the Keeper, the catch-up protocol, the security checks and the terminal resume.
- **Limits:** the code and the task text go to DeepSeek. That is fine for this project, not for work code, and never with a secret in it. OpenRouter can limit the rate, so the first wave of cards is also the test of 8 agents at the same time.
- **Every message that you send about this project** goes into `notes/` word for word, and into this plan.

## 8. Main risks

| Risk | What I do about it |
|---|---|
| Anthropic changes the rules for the JSON mode. It changed these rules at least twice in 2026. | Each chat has "Open in a terminal" as an emergency exit. A test runs on each new Claude version before the chat uses it. If the JSON mode ends and Anthropic allows its SDK for this use, a small SDK helper replaces the driver. |
| The chat screen can use more of your limit than a terminal. One open report says about 1.8 times for the same work. Anthropic did not confirm it. Conductor uses the same mode today. | Nothing changes for you against today. I measure it beside part 1 and tell you the number. |
| The native chat list is too slow. | I measure it beside part 1. A web view is the fallback for that one pane. |
| A reboot of the home Mac needs a person (decision 10). I have not checked its lid, power and disk. | Thing 4 at the top. Planned restarts use a command that skips the unlock. |
| Your tasks, Xcode builds and the 2 CI runners of FitFight share the home Mac and its 64 GB. | I measure the effect on CI first. Agents can run at a lower priority. |
| Disk. Chats and the `.context` folders of old workspaces can grow by 220 to 300 GB each year, before terminal logs. | Terminal logs have a limit (decision 9). The engine stops logs and warns when the disk is low. |
| Anthropic can judge the automatic account change as a way past its limits. It can then close the accounts with no refund. | You accepted this risk on 11 Nov. One setting changes it to a manual click. |
| An agent that reads a bad web page can run any command as you on the home Mac. A thief with your unlocked laptop controls the home Mac until you remove the laptop. | The same is true today with Conductor and SSH. Later: the sandbox modes of the agents. |
| NordVPN on the laptop blocks Tailscale. A likely cause: its tunnel uses an address in the Tailscale range. I did not prove this. | I try two routes around it before part 1. If both fail, you disconnect NordVPN, as today. |
| The product grows and nothing is finished. | Each part has a "done when" test. One part is finished before the next one starts. |
| Conductor stops before the chat screen is ready. | The stopgap is a vendor app with a chat screen on the home Mac, not a terminal. |

## 9. Decisions for you

Reply "defaults" to accept all of them. Decisions 3, 7, 11 and 14 have no default and need your own answer.

| # | Decision | My default |
|---|---|---|
| 1 | Own engine (this plan), or the Paseo server as the engine with a native Mac app on top. Paseo has a phone app today, but its engine is TypeScript and shipped 140 releases in 9 months. The own engine is roughly a third of the total work. | Own engine, because you asked for from scratch |
| 2 | Do you need to read the engine code yourself? If yes, the engine is TypeScript. If no, Rust is the better engine. | No, Rust |
| 3 | Time. How many hours a week do you give this, and what waits on FitFight? | You tell me |
| 4 | Which agent gets the native chat first | Claude, because of the last 6 weeks |
| 5 | Accounts. **Decided by you on 11 Nov:** one account after the other, and the app changes by itself when one is empty. | Decided |
| 6 | `claude-lb` until the app shows usage: keep it as it is, or I remove its token read and its `auto` mode now. If I remove them, you have no usage view until then. | Remove now |
| 7 | Your order for parts 4 to 8, for example the iPhone app before or after the review part. | You tell me |
| 8 | "Run locally" | Replaced on 11 Nov by "Take offline" (B22), in part 8 |
| 9 | Terminal history: keep 256 MB for each terminal each day, or keep everything | 256 MB |
| 10 | FileVault (disk encryption) on the home Mac. **On:** after an unplanned restart the Mac waits for a password, and all agents stay stopped. I can try the unlock over the network. I did not test it, and reports say it needs a network cable. **Off:** the Mac logs in alone, but a thief can read the disk. | On, after a test of the remote unlock |
| 11 | Is a person near the home Mac if a step needs a person there, for example a dummy display plug for a closed lid? | You tell me |
| 12 | Move this project out of Conductor: a new private repository, and work from the Claude desktop app or a plain `claude` terminal | Yes. Open: on 11 Nov you started the build in this repository, in a Conductor workspace. The risk of section 6 stands, and it matters only if you sell the product |
| 13 | Code editing | Decided on 11 Nov (B18): your own editor in the app, no fork of VS Code, and "Open in Cursor" as a button |
| 14 | Work code: on the home Mac, or only on the work Mac. Check the rules of your employer first. | You tell me |
| 15 | How the window shows where code runs: option A, B or C in `design/where-it-runs/`. | A |

**More decisions, from the chat of 11 Nov.** They have the letter B so that they do not mix with the numbers above. In the chat they were numbers 1 to 17. You answered them on 11 Nov (notes 12 to 14). The design is in ARCHITECTURE.md section 22.

| # | Decision | Status | What we build |
|---|---|---|---|
| B1 | How a project is added | Agreed | Three ways, as in Conductor: open a folder, clone from GitHub, or quick start (a new folder with git and a private GitHub repository). With the home Mac as host, the folder list is the one of the home Mac |
| B2 | A folder with no git | Agreed | It opens as it is. The engine does not add git. It has one workspace, with chat and terminals, and no branch, diff or checkpoint. A new project always gets git |
| B3 | Read and change host files from the laptop, and a task that moves between machines | Agreed | No copy. The app reads and saves files on the host through the engine. A move of a whole task to another machine is part 8, on top of B7 |
| B4 | What a workspace starts from | Agreed | Each project has a base branch setting, for example `develop`. A new workspace starts there and its PR targets it. At creation you can also pick a branch, a PR or another workspace |
| B5 | How a workspace stays current | Agreed | A "behind by N" mark, and one button that asks the agent to rebase and fix the conflicts |
| B6 | Names | Agreed | A random city from a list of 250. No LLM request. The branch has the same name with no prefix. A city that was used before in the project gets `-2`, `-3`. An organization can set a prefix for a team repository |
| B7 | Checkpoints | Agreed | A hidden local snapshot of the code before each of your messages and after each agent turn. "Restore to here" on a message. Built in part 3. A checkpoint holds no ignored file, no shared folder (B20) and no file over 10 MB that is not in git, so data does not make it grow. All checkpoints are kept by default. A setting removes old ones, and the settings show the disk use of each project |
| B8 | Master `.env` files | Agreed, with one default | They live in the main folder of the project on the host, `~/Documents/Code/<project>`, as in Conductor. A new workspace copies the files of the project's copy list (default `.env*`). Workspaces stay outside `~/Documents`. iCloud "Desktop & Documents" must be off on the host. Default: no copy on the Mac in front of you, because nothing runs there. Tell me if you run projects on that Mac |
| B9 | Dependencies in a new workspace | Agreed | One setup command for each project, run when the workspace is created, in a visible Setup tab |
| B10 | Ports | Agreed | Each workspace gets its own port range in `BASTION_PORT`. The engine finds the listening ports and shows the links |
| B11 | `localhost` | Agreed | The app forwards the port, so `localhost:3000` works on the laptop. In part 6 |
| B12 | GitHub logins | Agreed | Each login is made once on a host and has a name. An organization picks one from the list. A new organization can pick an existing login with no new login |
| B13 | Archive | Agreed | Archive takes a checkpoint first and keeps the chats, the `.context` folder and the branch. Restore brings the workspace back, with its uncommitted work. No remote branch is deleted |
| B14 | The iOS Simulator | Agreed | It runs on the home Mac. A button opens macOS Screen Sharing |
| B15 | A log of raw network requests | Default | Off |
| B16 | Agents that you run by hand in a terminal tab | Default | Not counted in the usage |
| B17 | Dollar cost when the agent reports none | Default | Tokens only |
| B18 | A fork of VS Code as the base of the app | Agreed: no | Your own app, with no VS Code code inside. Its own editor starts with a code view, small edits and the diff. Features that you miss from VS Code are added to it one by one. "Open in Cursor" stays as a button |
| B19 | A `.context` folder in each workspace | Agreed | Not committed (git's local exclude file). Pasted images and files go to `.context/attachments/`. Each agent gets one short instruction about the folder at start. Archive keeps it |
| B20 | Big files that are not in git, for example downloaded data | Agreed | Each project has a list of shared folders, for example `data/`. The real folder lives one time in the main folder of the project on the host. Each workspace gets a link to it. So a download happens once, every workspace sees it, archive does not touch it, and nothing travels to the laptop |
| B21 | Archive and files that are not in git | Agreed | Before archive removes a workspace folder, the app shows the files that are in no checkpoint and no shared folder, with their size. You choose: move to a shared folder, keep with the archive, or delete. Folders that a command can build again, such as `node_modules`, are deleted with no question |
| B22 | Work with no internet, for example on a plane | In the plan, part 8 | "Take offline" moves one workspace to the Mac in front of you: code, uncommitted work, `.env` files and `.context`. "Send back" returns it. One machine at a time. You choose with decision 7 if it comes earlier |

**To start part 1, I need one short session with you:** 2 Claude logins, Codex and `gh` on the home Mac. I also need one hour for the reboot test.

## 10. Limits of this plan

- I wrote no code. Every "it works" is a claim from documentation or from one small test, until the build proves it.
- The facts come from 8 research agents that read primary sources on 10 Nov 2026. A separate agent checked 20 key claims. 17 were true, 2 were partly true and 1 is still open. I applied its 15 findings.
- Three more review agents checked the design, the scope and the fit with your requests. A last agent checked this rewrite. This version includes their corrections. The reports are in `review/`.
- I could not reach the home Mac today.
- I have no measured time for this project. The reviewers estimated months, and you expect about one week. Part 1 gives the first real number.
- I did not test these: "Open in Cursor" on a home Mac folder, the remote unlock and the account switch on a long chat.
- The build order and parts 2, 4, 5 and 8 changed on 11 Nov, after the five reviews. No agent reviewed these changes.
- "Usage and logs" in section 4 and decisions B1 to B22, ARCHITECTURE.md sections 21 and 22, and IMPLEMENTATION.md were added on 11 Nov. No agent reviewed them.
