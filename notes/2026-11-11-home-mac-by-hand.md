# The home Mac: what the owner does by hand

Date: 11 Nov 2026. For steps I2 and I3 of `IMPLEMENTATION.md` section 9. Written by the lead, as note 37 asks: one list, in the order you do it, so that you do it in one sitting.

Time: about 30 minutes at the home Mac (parts A and B), then about 20 minutes of logins (part D), then the drills of part E, of which one takes an hour of waiting.

Everything else is done by the lead: the build, the deploy, the device token, the host record of the app, the measurements and the report. No line of this list was tried on the home Mac: the lead has never seen that machine.

## The short list: what is left for your hands (updated 13 Nov, 13:05, lead 3)

"14" is the home Mac, "16" is the laptop. Most blocking first. Done since the last list: the two Claude logins on the 14 (the lead ran one chat on each account through the engine of the 14 on 12 Nov at 11:35: both answered), the reach of the 14 from outside your home (your word of 12 Nov), and the pairing of the app with the 14 (12 Nov, about 15:00). No "Local Network" permission is needed: the block was App Transport Security, fixed in the app (the planning session found it and patched your running app; the lead fixed `project.yml`, so every next build has it).

| # | Where | Do this | Why |
|---|---|---|---|
| 0 | 16, a terminal | **Log account a in again: run `claude` and type `/login`** (marc@tryblend.ai). Account b is at **96 percent of its weekly Fable limit** (13 Nov, 13:00; 77 percent of all models; resets Sun 15 Nov, 22:59) and account a has been logged out since 12 Nov. Until one of them has room, the lead's Fable work waits: the checker of E49, the part 5 skeleton and cards, then parts 4, 8, 7. The builders (DeepSeek on OpenRouter) need that work first | Most blocking: everything left of the build waits on it |
| 1 | You | **Name the first workspace to move off Conductor** (the pilot of part 6, CONTRACTS-6.md section 13). `bastion import conductor --list` shows them; the move copies (nothing in Conductor changes) and the workspace goes on its own branch on the 14. The tool is written and tested (card E49, branch `lead/E49`, not merged yet): its checker runs first (item 0), then the lead moves the one you name | Part 6's "done when" is a week without opening Conductor |
| 1b | You and the lead | **The one UX pass** (note 47): the lead keeps every difference from design 15 and every small look fault of the new screens in `~/bastion-build/lead-bin/ux-pass-notes.md` (8 notes so far: icons, durations in Checks, the editor head, lower-case error texts, the size of the archive sheet when nothing is lost, and more). Go through it with the lead when you want | Only you decide the look |
| 2 | 16, the app | **Quit Bastion and open the new one** (`apple/MacApp/.build/xcode/Build/Products/Release/Bastion.app` in the workspace). Done on 13 Nov at 11:08 without waiting (note 47): both engines of the 14 and the app are build `f4e284411cd4` (part 6: Files, peek and editor, Changes with the diff, PR, Push and Checks, Behind and Rebase, Notifications and Next Unread ⌘J, Screen Sharing in the host chip, port links and forwards, the account of a chat and the limit line, the usage sheet ⇧⌘U, Archive and the archived list). The stores of both engines moved to version 3; the test engine hands out port blocks from 45000 | The app and the engine of the 14 must be the same build |
| 3 | 16, the app | **Your try of part 2** (its "done when"), after items 1 and 2: see "Try part 2" below. About 10 minutes | Only you can say that the app does it |
| 3b | 16, the app | **Your try of part 3** (its "done when"): one real task from start to end in the chat screen. In a workspace (This Mac or the 14), "+" in the header makes a chat; write, paste a screenshot, answer the tool questions with Allow or Deny (or Return and Escape), use "Restore to here" on one of your messages. The app is `apple/MacApp/.build/xcode/Build/Products/Release/Bastion.app` in the workspace, build `d9e9f25289f5`, the same as both engines of the 14 | Only you can say that the chat screen does the job. The lead ran every part of it with the real `claude` through the engine, and the app against a real Local engine with a stand-in agent |
| 4 | Both | Drill E2: a build runs in a tab of the 14, close the lid of the 16 for 1 hour, open it. The "done when" of part 1 | The lead ran the same hour with no viewer and no lid |
| 5 | 14 | Drill E3: restart the 14 and log in. Automatic login is off, so the engine starts only after you log in | The time back to a working engine after a reboot |
| 6 | 16 | Drill E5: NordVPN on, then tell the lead | The two routes around NordVPN of test 2 |
| 7 | 16 | E1: Shift+Enter in `claude`, a paste, and your dictation tool, in a Bastion tab | Needs a person at the keyboard |
| 8 | Browser | Tailscale admin page: disable key expiry for the 14 (A4). It expires on 17 Apr 2027 | Not urgent |
| 9 | 16, System Settings | **Optional, speeds up the build:** Privacy & Security → Developer Tools → add Conductor (the app that runs the lead and its builders). macOS then skips its malware check on the first run of programs that Conductor starts. Today (12 Nov, 20:10) that check had a queue: a new 2-line script waited 94 s before it ran, so tests that start a new program time out and builds slow down. Your choice: it lowers one protection for programs started from that app | The lead does not change a security setting |

### Decisions that the lead took and that you may want another way (part 2)

All 27 are in `CONTRACTS-2.md` section 12. These are the ones to look at:

| # | The default that is built | Say so if you want |
|---|---|---|
| 1 | The settings of a project are in `bastion.json` at the top of its main folder. The copy in the main folder counts, not the one of a branch. The app writes it and never commits it | The file of the start branch at each new workspace, or another file name |
| 22 | A setup command runs by itself only after you ticked "run it by itself" for it in the settings of the project on that host. One that came with a clone, or that a teammate changed, is typed into the "Setup" tab and waits for your Return | Run every setup command with no question, as Conductor does |
| 23 | How you log in to GitHub for each login is open until a test with two logins: plain `gh auth login`, or with `--insecure-storage` (the token in a private folder, not in the Keychain) if two logins share one Keychain entry | The lead tests it with you at the first two logins |
| 24 | A worktree is made with absolute paths inside git, not relative ones: the relative form changes the format of your main clone, and older tools then refuse it | Relative paths now. They matter only when a workspace moves to another Mac (part 8) |
| 9 | Only a workspace whose creation failed can be removed in part 2. A ready one stays until part 6 has archive and delete | A "remove" for a ready workspace with no changes |
| 5 | An organization lives on each host with the same ID. "Personal" exists on every host from the start. Nothing removes an organization yet | |

### Decisions of 12 Nov (lead 3) that you may want another way

Part 3, third version of `CONTRACTS-3.md` (section 14, decisions 23 to 31), and part 6 (`CONTRACTS-6.md` section 16, where your eight open questions got a default). Say so for any you want changed.

| # | The default that is built or written | Say so if you want |
|---|---|---|
| 3-t13 | Test 13 (20 chats for 24 hours on one account) is stopped after 2 hours: it used a whole 5-hour window of account b every 2 hours. Default: run it again tonight with 10 chats, one prompt each 55 minutes, on account a | Another account, fewer chats, or skip it |
| 3-26 | The one tool of the hub in part 3, `workspace_info` (project, branch, ports, shared folders), is allowed with no question: it only reads | A question for every hub tool |
| 3-28 | The limit probe (`/usage`, no model request) runs at most once in 30 seconds for an account, at a send and at a turn end, and waits 5 minutes to 1 hour after a probe that gives nothing | Another rhythm, or no probe |
| 3-24 | An attachment is at most 32 MB; a picture above 5 MB goes to the agent as its path | Larger files |
| 3-new | A command group of one call shows Claude's own sentence ("Run the scoring tests"); "14 passed" is not read out of the output | Parse test results |
| 3-new | A deploy waits up to 10 minutes for chat turns that run (`--now` does not wait) | |
| 6-1 | The move off Conductor pushes nothing to GitHub: a bundle over SSH, and the workspace stays on its own branch | Push the uncommitted work as a branch |
| 6-2 | A "Push" button; force only with lease, after a confirmation; your hooks run | The agent pushes by itself |
| 6-3 | The Claude chats of the 52 Conductor workspaces stay in Conductor | Move them (their paths change on the host) |
| 6-4 | A restore refuses when the branch got new commits since the archive | Restore on the new tip |
| 6-5 | The Files drawer lists `.context/`, the shared folders and the files of the copy list (`.env`) | Hide them |
| 6-6 | At a usage limit, the chat moves to your next account by itself; after real work the agent gets "Continue."; samples choose the account | Ask you first, always |
| 6-7 | Archive: one choice for each ignored folder, "keep" by default | A choice for each file |
| 6-8 | A port forward reaches the ports of the workspace's processes and of its port block, nothing else on the host | |
| 5-1 | A Codex chat runs `git commit` with no question: the engine opens only the git folders a commit needs to its sandbox (hooks, config and the pointer files stay closed; proven in a real turn) | Ask before each commit |
| 5-2 | A Codex chat uses the engine's approval and sandbox settings, not the ones in your `~/.codex/config.toml` | Your own settings |
| 5-3 | OpenCode asks before a command and an edit (its own default allows everything) | Let it run freely |
| 5-4 | Your own MCP servers stay off in Codex and OpenCode chats (a line in the chat says so); only the Bastion hub starts. Reason: a real turn showed their tools run there with no question (your `node_repl` ran JavaScript outside the sandbox). Claude chats keep them, since each call asks you first. Part 4 brings them to every agent through the hub | Start them anyway |
| 5-5 | The key of an OpenAI-compatible service stays in the engine's environment or the agent's own login until part 4 brings a protected store | |
| 5-6 | A chat of any agent (Claude, Codex, OpenCode) does not start when the project ships settings that run a program at its start: hooks, MCP servers, a status line, an allow list, plugins (in `.claude/`, `.mcp.json`, `.codex/`, `opencode.json`, `.opencode/`). The chat shows the files and commands, with "Open the file" and "Start anyway"; "Start anyway" trusts that workspace's code until the files change. Instructions, plain model settings and plain skills, commands and agents start with no question. Many of your projects carry their own `.claude/settings.json`: you will see this once per workspace | Start them with no question |
| 5-7 | Codex adds one "trusted" line for each workspace folder to your `~/.codex/config.toml`, as when you open a folder in Codex yourself; Bastion writes and removes nothing there. (The 14 lines that the test runs of 12 Nov left for deleted folders were removed by the lead; backup in `~/bastion-build/lead-bin/`) | |

### Decisions of part 3 that you may want another way

Part 3 (the chat screen) has its contract in `CONTRACTS-3.md`. Its 22 decisions are in section 14. These are the ones to look at:

| # | The default that is built | Say so if you want |
|---|---|---|
| 6 | A chat process (`claude`) ends when the engine stops. A deploy of the engine while a chat answers fails that turn, and you send the prompt again. Terminals are not touched: the Keeper holds them | Chats that live through an engine restart. It is a design of its own (the Keeper would hold two pipes for each chat) |
| 5 | A prompt that you send while the agent works waits in a queue and goes to the agent when the turn ends. Nothing is sent into a running turn | "Steer": a message into the running turn. The agent can take one, and no recording shows what it then does |
| 17 | For a tool question you can allow once or deny. "Allow for this session" is not offered | It needs one recorded run with the real `claude` first (a few cents of usage): the only suggestion that the agent made in the recordings would allow every edit of the session, not that one tool |
| 16 | An idle chat process is stopped after one hour. A background command of the agent that still runs then ends with it | Never stop a process that has a background task. The engine cannot see such a task yet: no recording holds its frames |
| 4 | The flag `--replay-user-messages` of ARCHITECTURE.md is not used | Nothing: it would put each picture of a prompt into the journal a second time |
| 8 | Account `a` is `~/.claude`, account `b` is `~/.claude-b`, by the alias. No setting | Another folder for an account |
| 12 | "Restore to here" puts the files and the branch back. It does not cut the chat back | The rewind commands of the agents are not tested |

Not built tonight, by the night order: the limit probe (`/usage` on a process of its own), the tool hub, the upload of attachments, and the views of the chat in the app. The engine side of a chat can be tried with the tool: `bastion chat new`, `chat send`, `chat read`.

Not needed any more: A1, A3, A5, A6, A9, B1, B2, B3 (all true, checked over SSH). A7: FileVault stays off by your decision, so E4 does not apply.

### Pair the app of the 16 (item 2)

The lead leaves one file on the 16 with a device token of the stable engine of the 14: `~/bastion-build/i2/pair-14.txt` (mode 0600, two lines). Then:

```
/Applications/Bastion.app/Contents/MacOS/Bastion --add-host 14 --url ws://100.86.226.24:7433/v1/socket --pair ~/bastion-build/i2/pair-14.txt
rm ~/bastion-build/i2/pair-14.txt
```

Use the path of the app that you start (the lead's build is `apple/MacApp/.build/xcode/Build/Products/Release/Bastion.app` in the workspace). The address is the Tailscale address of the 14: its MagicDNS name `charlot.tailf0af17.ts.net` did not resolve on the 16 on 12 Nov. The app and the engine of the 14 must be the same build: after a new deploy, the lead tells you.

### Try part 2 (item 3a)

Part 2 is done when you did this on the 14, from the app on the 16:

1. Open the list of workspaces: the "P" button at the bottom left of the rail, or ⇧⌘L (menu Shell > Workspaces). Choose the chip **14**, press **Add a project**.
2. Add one project in each of the three ways: **Open** a folder of the 14 that holds a clone, **Clone** a repository from GitHub, **Create** a new one. Clone and Create need the GitHub login of the organization: the sheet of the organization has "New login", which opens `gh auth login` in a terminal of the 14 (decision 23: this is the first real try with your logins, tell the lead what happens with a second login).
3. In the settings of one project (the gear), set files to copy (for example `.env*`), a shared folder, and a setup command. Tick "Run this command by itself in new workspaces". Save.
4. Press "+" on that project three times, fast. Each workspace must get its city name, its copied files, its link, its own port (in the header) and a "Setup" tab where the command finished.
5. In a tab of one workspace, type `X=1`. Ask the lead to deploy the engine again (or run `deploy/deploy-host.sh charlot-ts` in the workspace on the 16). Then `echo $X` in the same tab must print 1: a restart of the engine stops no terminal.

The app and the engine of the 14 must be the same build. The lead leaves both at the same build at the end of the night (the final report names it): the app is `apple/MacApp/.build/xcode/Build/Products/Release/Bastion.app` in the workspace. To make a matching pair again after any new commit, in the workspace on the 16: `deploy/deploy-host.sh charlot-ts && deploy/build-app.sh`. The second command refuses to build when the engine and the commit are not the same build.

## What changes on the 16 the next time you start the app (part 2)

From part 2 the Local engine of the app ("This Mac") is a background service, so that its terminals live through a quit and an update of the app. The first start of the new app with no `--root` does this by itself:

| What | Where | Undo |
|---|---|---|
| Two LaunchAgents: the Local engine and its Keeper | `~/Library/LaunchAgents/com.marclamy.bastion.local.plist` and `com.marclamy.bastion.local.keeper.plist` | `launchctl bootout gui/$UID/com.marclamy.bastion.local; launchctl bootout gui/$UID/com.marclamy.bastion.local.keeper; rm ~/Library/LaunchAgents/com.marclamy.bastion.local*.plist` |
| The two engine programs at a fixed place | `~/Library/Application Support/Bastion/local/bin/` | Remove that folder, after the two commands above |

The lead never started the app without `--root`, so none of this exists yet. The lead tested the same code under test labels (`com.marclamy.bastion.e32-*.test`), which it removed.

## What the lead changed on the 14, and how to undo it

| What | Where | Undo |
|---|---|---|
| The stable engine: `bastiond`, `bastion`, its state (devices, logs, terminal logs) | `/opt/bastion/bin`, `/opt/bastion/state` | `deploy/deploy-host.sh --remove charlot-ts` from the workspace on the 16, then `ssh charlot-ts rm -rf /opt/bastion/bin /opt/bastion/state` |
| Its LaunchAgent, loaded, port 7433 on the Tailscale addresses only | `~/Library/LaunchAgents/com.marclamy.bastion.engine.plist` | The same `--remove` command |
| The test engine and its LaunchAgent, port 7434 | `/opt/bastion-test`, `~/Library/LaunchAgents/com.marclamy.bastion.engine.test.plist` | `deploy/deploy-host.sh --test --remove charlot-ts`, then `ssh charlot-ts rm -rf /opt/bastion-test/bin /opt/bastion-test/state` |
| The Keeper of each engine (part 2): a small process that holds the terminals while the engine restarts. Loaded | `~/Library/LaunchAgents/com.marclamy.bastion.keeper.plist` and `com.marclamy.bastion.keeper.test.plist` | The same two `--remove` commands remove them too. Every terminal of that engine ends |
| The store of each engine (part 2): projects, workspaces, terminals | `state/bastion.db` of each root. Worktrees of workspaces go to `/opt/bastion/w/` | Goes with `rm -rf /opt/bastion/state` |
| Two device tokens for the 16 (one for each engine). Only their hash is on the 14 | `state/devices.json` of each root | `ssh charlot-ts /opt/bastion/bin/bastion --root /opt/bastion token revoke <device id>` |

| Your Claude setup, copied from the 16 on 12 Nov (night order, item 5): `settings.json`, `CLAUDE.md`, the folders `plugins` (without `plugins/data`) and `skills`. 3,858 files, 62 MB. No login file, no `.claude.json`, no transcript, no `projects`, no history. Files that were there already were not replaced. Links to `~/.agents` were not copied | `~/.claude/` on the 14. The list of every file is on the 16: `~/bastion-build/i2/claude-copy-to-14.list` | `ssh charlot-ts 'cd ~/.claude && rm -rf settings.json CLAUDE.md plugins'`, and for `skills` remove the entries of the list (one skill, `omnisocials`, was there before) |
| Test 13 (lead 3, 12 Nov): an engine of its own with 20 chats on account b, model haiku, for 24 hours. Two LaunchAgents loaded from `/tmp` (not in `~/Library/LaunchAgents`): `com.marclamy.bastion.t13` and `com.marclamy.bastion.t13.driver` | `/tmp/pw-t13` | `tests/chat/test13.sh --stop charlot-ts`, then `ssh charlot-ts rm -rf /tmp/pw-t13`. It ends by itself after 24 hours (the engine stays until `--stop`) |
| The check of the two accounts (lead 3, 12 Nov): a project, a workspace and two chats in the test engine, and the account `b` added to its organization "Personal" | `/tmp/pw-acct-check`, the store of `/opt/bastion-test` | The test engine keeps them. Nothing in the stable engine |
| The folder of the second account, with four links into `~/.claude` (`settings.json`, `CLAUDE.md`, `plugins`, `skills`), as on the 16 | `~/.claude-b/` on the 14 | `ssh charlot-ts rm -rf ~/.claude-b` (before you log in there) |

Nothing else: no package, no system setting, no login. In your home folder: only `~/Library/LaunchAgents`, `~/.claude` and `~/.claude-b`, as listed. Test 16 ran on the 14 in `/tmp/pw-test16` and removed it. The lead ran no `sudo` on the 14. The two folders in `/opt` were made by the planning conversation.

## A. At the home Mac, in its desktop session

Sit at the home Mac, or use Screen Sharing. Stay logged in to the desktop at the end: the engine is a LaunchAgent of that session.

| # | Do this | The lead checks after |
|---|---|---|
| A1 | Log in to the desktop with your normal user. In Terminal: `whoami`. It must print the same name as on the laptop (`whoami` there) | `ssh <home> whoami` |
| A2 | System Settings > your name > iCloud > Drive > switch **Desktop & Documents Folders** off. If macOS asks, keep a local copy. This is a hard rule: projects live in `~/Documents/Code` | `ssh <home> 'defaults read com.apple.finder FXICloudDriveDocuments; defaults read com.apple.finder FXICloudDriveDesktop'` prints 0 two times. (The folder `~/Library/Mobile Documents/com~apple~CloudDocs/Documents` stays with the setting off, so it proves nothing) |
| A3 | System Settings > General > Sharing > switch **Remote Login** on, for your user | `ssh <home> true` |
| A4 | Open Tailscale and connect it, in the same tailnet as the laptop. Then on https://login.tailscale.com/admin/machines : the home Mac > "..." > **Disable key expiry** | `tailscale status` on the laptop shows the home Mac with no expiry |
| A5 | In Terminal: `sudo mkdir -p /opt/bastion /opt/bastion-test && sudo chown $USER /opt/bastion /opt/bastion-test` | `ssh <home> 'stat -f %Su /opt/bastion /opt/bastion-test'` prints your name two times |
| A6 | In Terminal: `sudo pmset -c sleep 0 disksleep 0 && sudo pmset -a autorestart 1 womp 1` (no sleep on power, start again after a power cut) | `ssh <home> pmset -g` |
| A7 | In Terminal: `fdesetup status`. If it says "FileVault is Off": System Settings > Privacy & Security > FileVault > Turn On, and keep the recovery key | `ssh <home> fdesetup status` |
| A8 | If the home Mac is a MacBook that stays closed: it needs power and an external display or a dummy HDMI plug. Tell the lead which it is | `pmset -g` and a drill of part E |
| A9 | Check that these start in Terminal there: `claude --version`, `codex --version`, `gh --version`, `git --version`. Install what is missing, as on the laptop | `ssh <home> 'zsh -lic "claude --version; codex --version; gh --version"'` |

## B. At the laptop

| # | Do this | The lead checks after |
|---|---|---|
| B1 | Connect Tailscale. Leave NordVPN **on** at first: the lead tests two routes around it (ARCHITECTURE.md section 11). If the lead reports that both fail, disconnect NordVPN | `tailscale status --json` says `Running` |
| B2 | Make SSH work with no password: `ssh-copy-id <home>` (it asks for the password of the home Mac one time), then `ssh <home> true` must print nothing | The same command |
| B3 | Tell the lead: the SSH name of the home Mac (what you typed for `<home>`), and "go" | |

## C. The lead works (about 15 minutes, you can wait or leave)

The inspection of ARCHITECTURE.md section 13 (user name, disk, tools, iCloud, power), the deploy of the stable engine and the test engine, `bastion doctor` on the host, a device token for the laptop, the host record of the app, and the first terminal on the home Mac. The lead says when part D can start.

One dialog can appear on the laptop in this part: the app stores the token of the home Mac in your Keychain. If macOS asks for your password, type it and choose **Always Allow**.

## D. Logins, in a Bastion terminal on the home Mac

These must run inside a terminal of the engine, not in Terminal.app and not over SSH. A login made over SSH lands in a plaintext file, because the Keychain is locked there. In the Bastion app on the laptop: "+" > the home Mac. Then in that tab:

| # | Do this | The lead checks after |
|---|---|---|
| D1 | The same Claude setup as on the laptop (account folders, settings, skills, plugins, memory). The simple way: say "copy my Claude setup" to the lead, and it copies `~/.claude` and `~/.claude-b` with `rsync` over SSH, without the login files. Or do it by hand | The folders exist on the home Mac |
| D2 | `claude`, then `/login`, for account a. Finish in the browser | No file `~/.claude/.credentials.json` on the home Mac. `claude -p hi` answers in an engine terminal |
| D3 | The same for account b, with the command that you use for it on the laptop (its own config folder) | The same, for `~/.claude-b` |
| D4 | `codex login` | `codex login status` |
| D5 | `gh auth login` (GitHub.com, HTTPS, browser) | `gh auth status` |

## E. The drills (I3)

The lead prepares each one and measures. You do the physical part.

| # | Do this | The lead checks after |
|---|---|---|
| E1 | In a Bastion tab on the home Mac, type a few lines, press Shift+Enter in `claude`, paste a text, and use your dictation tool one time | You say if each one worked. The lead measures the key-to-echo delay itself |
| E2 | The lead starts a long build in a tab on the home Mac and says "close". Close the lid of the laptop for 1 hour. Open it | The screen is correct, and you can scroll back through the whole hour. This is the "done when" of part 1 |
| E3 | Restart the home Mac from its Apple menu. At its screen: unlock FileVault and log in. Note the time on a clock when you press Restart and when the desktop is back | The engine answers again with no other action. The time back is recorded |
| E4 | On the home Mac, in Terminal: `sudo fdesetup authrestart`. It asks for your password and restarts with no unlock screen | The engine answers again, with nobody at the home Mac. This is the remote unlock of test 4 |
| E5 | Only if the lead asks: switch NordVPN off, then on, on the laptop | The two routes of test 2 are recorded |

## What the lead needs back

1. The SSH name of the home Mac, and "go" (B3).
2. "Logins done" (after D).
3. For A8: MacBook or desktop Mac, and what display is on it.
4. One decision, not blocking: the Tailscale Personal plan is "only suitable for non-commercial use". Stay on it, or move to Standard.

## State of the home Mac on 11 Nov at 23:52

Written by the planning conversation, which checked each line over SSH from the laptop. The owner calls the home Mac "14" and the laptop "16".

| Item | State |
|---|---|
| SSH name of the 14 (B3) | `charlot-ts`, the Tailscale address 100.86.226.24. `ssh -o BatchMode=yes charlot-ts true` works. The name `charlot` in `~/.ssh/config` is a public address and does not answer |
| NordVPN on the 16 | Off. With it on, Tailscale sent packets to the 14 and got none back: its tunnel had 100.87.179.24 with a /10 mask and the default route |
| Tailscale | Both Macs logged in. A Tailscale ping answers in 32 ms, direct on the home network (192.168.1.x). Reach from another network is not tested. The health line of the 16 still says that it cannot reach the coordination server |
| A1, user name | `marclamy` on both |
| A2, iCloud "Desktop & Documents Folders" | Off, switched off by the owner at 23:49. `defaults read com.apple.finder FXICloudDriveDocuments` and `FXICloudDriveDesktop` both print 0. The check of row A2 is wrong: the folder `~/Library/Mobile Documents/com~apple~CloudDocs/Documents` still exists with the setting off |
| A3, Remote Login | On |
| A4, key expiry | Not disabled yet. The key of the 14 expires on 17 Apr 2027 |
| A5, folders | `/opt/bastion` and `/opt/bastion-test` exist and belong to `marclamy` |
| A6, power | `sleep 0`, `disksleep 0`, `womp 1`. `autorestart` is not listed: the 14 is a MacBook Pro (MacBookPro18,4) |
| A7, FileVault | Off, and the owner decided that it stays off (decision 10 of PLAN.md). Automatic login is not set, so after a restart the engine starts only when someone logs in. Drill E4 (`fdesetup authrestart`) does not apply |
| A8, lid | Open at 23:45, with the built-in display. The normal state is not known |
| A9, tools | Claude Code 2.1.322 (installed today), Codex 0.167.1 (a standalone install, updated today with `codex update`), gh 2.97.0, git 2.50.1, Node 22.23.2. 1.5 TB free |
| `sudo` on the 14 | Works with no password over SSH |
| Logins on the 14 | `gh`: logged in. Codex: logged in with ChatGPT. Claude: not logged in. `~/.claude` exists, `~/.claude-b` does not |

Still for the owner: the two Claude logins (part D), automatic login if he wants a restart with nobody there, key expiry (A4), and the drills of part E.
