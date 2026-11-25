# Pitwall: contract of part 16, daily use

**What it builds.** What the owner needs to work in Bastion every day instead of Conductor (notes `notes/2026-11-25-owner-notes-daily-use.md`, du-1 to du-5). Wave 1 fixes the daily loop of the owner's own workflow (new workspace, chat, diff, PR, archive): nothing waits in silence (section 2), every long wait shows its steps (section 3), and the first run asks for nothing that the Mac already has (section 4). Wave 2 (sections 6 and after) gives each workspace its stage and what is left before merge (`docs/TODO.md` 35) and makes "Needs you" (`docs/TODO.md` 30) a page.

**Cards of wave 1.** E1601, E1602, E1603 (engine), A1601, A1602, A1603, A1604 (Mac and iPhone). No two cards change the same file. The lead wrote the limits (section 1, both files), the protocol block (section 3.1) and its arm in `HostStore`; a card does not change them.

**Protocol rules** (as parts 9 to 12): the new arm `HostEvent.command_steps` (32) is at the end of its `oneof`, protocol 2 only (CONTRACTS-7.md 6.5). A connection of version 1 never gets it (`HostNumbers::number` in `engine/net/src/version.rs` skips it, as the pairing arms).

**Words.** Every text a person reads says Bastion, never Pitwall (the owner, 21 Nov). The code keeps the name Pitwall.

## 1. Limits

Written once in `engine/core/src/limits.rs` and once in `apple/PitwallKit/Sources/PitwallKit/Limits.swift` (by the lead).

| Name | Value | What |
|---|---|---|
| `COMMAND_STEPS_EVERY` | 250 ms | At most one `command_steps` of a command in this time; the latest state is always sent at the end of each period (3.2) |
| `COMMAND_STEP_DETAIL_MAX_BYTES` | 200 | `detail` of one `CommandStep`, cut at a character boundary |
| `SLOW_HINT_AFTER` | 5 s | A wait of the app says at once what it waits for, and after this time also how long and the likely cause (2.3) |

Existing limits used here: `FOLDER_ACCESS_WAIT` (5 s, the look at a folder), `TOOL_TIMEOUT` (120 s), `CLONE_TIMEOUT` (1800 s).

## 2. Nothing waits in silence (bugs 3 and 7 of `docs/BUGS.md`)

### 2.1 Why

On 20 and 23 Nov every git call of the engine into `~/Documents` waited for a macOS grant that nobody could click on the host, 120 s each, so the Changes drawer said "Loading…" and the first prompt said "Queued" with no reason (bug 7). The stable signature of 23 Nov (`deploy/signing-keychain.sh`) keeps a grant once given, but a new host, a revoked grant or a moved folder brings the same silence back. Bug 8 (an expired Claude login) is fixed by part 12 (CONTRACTS-12.md 7).

### 2.2 The engine (E1601)

1. **Look before git.** Before the checkpoint before a prompt (`deliver` in `engine/work/src/chats.rs`, through `engine/work/src/chats/checkpoints.rs`) and before `diff_workspace` (`engine/work/src/review.rs`), the engine looks at the worktree folder and at the git folder of its project's main clone with `check_folder_access` (`engine/work/src/engine.rs`, CONTRACTS-2.md 5.3b; its table joins looks, so a poll every `LIST_POLL_INTERVAL` starts no new thread while one waits).
2. **A look that fails** ends the command at once with the error of the look (its text says where to allow `pitwalld`, and holds no path of the host). For the diff: that error, not "git could not make the diff". For the checkpoint: no git call runs; the warning notice of the checkpoint says "The checkpoint before this prompt could not be made: " and the text of the look; the prompt is delivered as today after a failed checkpoint.
3. **A git call that fails** gives its cause to the app. The diff's error and the checkpoint's notice end with ": " and the last non-empty line of git's stderr, with the worktree folder written as "the workspace" and the home folder as `~`, cut to 300 bytes at a character boundary. The engine's log keeps the whole stderr as today.
4. Tests `e1601_`: a look that fails ends the diff and the checkpoint within `FOLDER_ACCESS_WAIT` plus 1 s (a test look that never answers, as the tests of 5.3b do) and starts no git process; the texts of rules 2 and 3; a path of the host never in a text; a diff and a checkpoint that work are unchanged.

### 2.3 The Mac app, Changes and Queued (A1601)

1. **Changes while no diff has come:** "Reading the changes on <machine>…" at once. After `SLOW_HINT_AFTER`, a second line in the secondary color: "No answer from git for <n> s. macOS may be waiting for an approval on <machine>." (n counts live, whole seconds). `<machine>` is the name the machine has in the app.
2. **Changes after an error:** the engine's message as it comes (it now holds the cause, 2.2 rule 3) and "Try again", as today.
3. **A queued prompt** says why it waits, in the place of the bare word "Queued":
   - The workspace is not ready: "Starts when the workspace is ready · <step text>" (`WorkspaceList.stepText`).
   - A turn of this chat runs: "Sends when this turn ends".
   - Else, after `SLOW_HINT_AFTER`: "Waiting for <machine> · <n> s".
4. Tests `a1601_`: each text, the switch after `SLOW_HINT_AFTER` with a test clock, the machine name.

### 2.4 Machines that need an update (A1602)

1. The row of a machine whose engine answered "update required" (`ConnectionState.rejected(.updateRequired)`) shows the state "Needs an update", not "Not connected", in Settings › Machines and in the Machines menu of the status bar, and keeps it while card A977 tries again every minute. The reason line ("Update Bastion on <machine>." or "Update Bastion on this Mac.") is shown under the name, not only in the tooltip.
2. Its "…" menu gets "Update…", first, which opens "Add a machine" as `openAddMachine()` does today (it runs `install --update` when it finds the machine's record).
3. The iPhone's Machines sheet shows "Needs an update" and the line "Update Bastion on <machine> from your Mac."
4. Tests `a1602_` (Mac) and `A1602` UI or unit tests on the iPhone side: the state of each case, the reason line, the menu item.

## 3. Every long wait shows its steps (bug 5, `docs/TODO.md` 34)

### 3.1 The protocol block (written by the lead)

```proto
// HostEvent, arm 32. Not kept in the snapshot. Never on protocol 1.
CommandSteps command_steps = 32;

message CommandSteps {
  string command_id = 1;            // the command these steps belong to
  repeated CommandStep steps = 2;   // every step, in order, PENDING until it starts
  bool done = 3;                    // the command ended: its result follows or came
}

message CommandStep {
  string id = 1;                    // a fixed ID among the steps of its command
  StartStepState state = 2;         // PENDING, RUNNING, DONE, FAILED (part 12)
  string detail = 3;                // one line; when FAILED, the cause
  optional uint64 duration_ms = 4;  // set when DONE or FAILED
}
```

The app keeps the latest `CommandSteps` of each command in `HostState.commandSteps` (by `command_id`, emptied by a snapshot).

### 3.2 Clone from GitHub (E1603)

1. `clone_project` sends `command_steps` with the `command_id` of its command on the `host` stream. The steps, in order:

   | ID | Shown as | Detail while it runs |
   |---|---|---|
   | `check` | Checking the folder and the login | — |
   | `clone` | Cloning `<owner>/<repo>` | git's progress line, for example "Receiving objects 42% (1,204/2,866)" |
   | `open` | Opening the project | — |

2. One event when the command begins (`check` RUNNING), one at each change of a step's state, and progress at most once per `COMMAND_STEPS_EVERY` for the command, the latest state always sent at the end of each period. The last event has `done` true. Each event is the whole list.
3. The clone runs `gh repo clone <repo> <folder> -- --progress`. The engine reads git's stderr while it runs, splits it on `\r` and `\n`, and sends the last line as the `detail` of `clone`, cut to `COMMAND_STEP_DETAIL_MAX_BYTES`, with no path of the host. The time limit stays `CLONE_TIMEOUT`, with the kill of the process group of `run_with`.
4. A step that fails is FAILED with its cause in `detail` (the same text as the command's error); the steps after it stay PENDING; the command's result is the error as today.
5. The event changes no snapshot and is not stored. A command sent again with the same `command_id` gets its stored result and no new steps.
6. Tests `e1603_`: the order and states of the events of a clone from a local bare repository (a `gh` stand-in on `PATH`, as the tests of part 2 do), the progress cut and the time between two events, a failed clone, no event on protocol 1, no path of the host in a detail.

### 3.3 The Setup terminal of a new workspace (E1602)

1. **The engine writes its own lines into a terminal.** The terminal session gets a command that writes bytes to the terminal's screen and its log through the same path as the output of the shell (`Core::output` in `engine/term/src/session.rs`), and `TerminalSession::note(bytes)`. The bytes never go to the shell.
2. **Every new workspace gets its "Setup" terminal**, whether its project has a setup command or not. It opens as soon as the worktree folder exists (the end of the step `WORKTREE`); the lines of the steps before are written at once, then each step writes its lines when it ends.
3. **The lines**, in the theme's ANSI colors: dim for the prompt and the details, green for ✔, red for ✕, bold for a group. Each step with its time in seconds, one decimal:

   ```
   bastion ❯ new workspace lusaka · charlot · from main

   ▶ Worktree
     ✔ git fetch origin main (1.2s)
     ✔ branch lusaka from origin/main at cb08615 (0.3s)
   ▶ Files
     ✔ copied .env, .env.local, ios/GoogleService-Info.plist (3 files)
     ✔ linked .turbo to the main folder
     ✔ made .context
     ✔ ports 41020 to 41029 (PITWALL_PORT=41020)
   ▶ Setup
   ```

   Then the setup command runs in that terminal as today (typed, and Return only when the owner allowed it). With no setup command the last line is "✔ Ready in <t>s". A step that fails writes "✕ <step>: <cause>" and the terminal stays open. A list of copied files longer than 5 names shows the first 5 and "and <n> more".
4. No line of the engine is cut by the shell's first prompt: the notes come before it.
5. Tests `e1602_`: the screen text of a new workspace with and without a setup command, and with a failed step; the note never reaches the shell (a shell that echoes its input shows nothing of it); the terminal exists for a project with no setup command.

### 3.4 Add a project, with its steps (A1603)

1. While a clone runs, the sheet shows the steps of 3.2 in place of a grey button: a mark for each state (the `DialogMark` of "Add a machine": run, ok, fail, pending), its name, the detail line under the running step, its time at the right in monospaced digits. The row of "Add a machine" (`AddMachineListRow`) moves to a shared file `apple/MacApp/Sources/PitwallMacUI/Dock/StepList.swift` and both sheets use it.
2. A failed step shows its cause in red under it, and the sheet's button becomes "Try again".
3. "Open a folder" and "New project" keep their single answer, with "Working…" on the button while they run.

## 4. The first run asks for nothing that the Mac already has (`docs/TODO.md` 18)

### 4.1 The GitHub login of the machine (E1603)

Decided by the owner on 25 Nov (du-5): the login that `gh` already has on a machine is used, with no new login. This brings back, in today's code, the change of 12 Nov that was reverted (commits f3bcdbe9 and d7537d88).

1. When the host user has a folder `~/.config/gh`, the engine offers at each start a login with the fixed ID `00000000-0000-4000-8000-00000000c1a0` and the name "GitHub on this machine". Its folder `state/gh/<that ID>` is a link to `~/.config/gh`, so every path that sets `GH_CONFIG_DIR` works unchanged. It is checked and used as every other login. The engine never removes it or the folder it points to. The rows of CONTRACTS-2.md 7 apply.
2. At that start, every organization of this host that has no login gets this login as its login, and the change is published as any other change of an organization.
3. Tests `e1603_`: the row and the link exist after a start when `~/.config/gh` exists and not when it does not; a second start changes nothing; an organization with no login gets it, one with a login keeps its own; the link is never followed for a removal.

### 4.2 Add a project (A1603)

1. **The machine is a field of the sheet,** at its top: "On <machine> ▾", the machines that are connected, by default the one of the host chip. A change reloads the logins and the repositories of that machine.
2. **The login is chosen by itself:** the organization's login, else the first login that works on that machine. The list of repositories loads at once.
3. **No login works:** the list's place shows "Log in to GitHub on <machine>" with a button that opens the existing login terminal of that machine and, when the login works, sets it as the organization's login and loads the list.
4. **After the project is added,** the sheet shows "Create first workspace" (the main button) and "Done". "Create first workspace" makes a workspace as the "+" of the project does, opens it, and closes the sheet.

### 4.3 Get started and empty states (A1604)

1. **Get started, "Log in":** when the organization has no login, the login made there becomes its login.
2. **A project with no workspace** shows a row "New workspace" with a button under its heading, always visible, not only the "+" on hover.
3. **The notice "<machine> does not answer"** gets a button "Connect again", which does what the item of the host chip's menu does.
4. **The Setup tab** opens by itself when the engine's "Setup" terminal of a new workspace appears (3.3), once for each workspace, as today's rule does at the step SETUP.
5. Tests `a1604_`: each of the four.

## 5. Not in wave 1

- A shorter time limit for git calls: the look of 2.2 finds the cause of bug 7 in 5 s, and a large repository can need more than a short limit.
- Steps for "Open a folder" and "New project": they answer in about a second.
- Clone and add a project on the iPhone.
- Pairing a Mac with no SSH key (problem 10 of `docs/TODO.md` 18): "Add a machine" works for the owner.
- The usage limit (`docs/TODO.md` 23): built in another workspace.
