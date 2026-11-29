# 05. Verification of the rewrite

Date: 10 Nov 2026. Scope: the rewritten `PLAN.md`, `ARCHITECTURE.md` and `diagram/architecture.png`, against reviews 01 to 04. I did not review the design again. I changed no file except this report.

## Result

The rewrite is sound in the large. It fixed 31 of the 40 BLOCKER and MAJOR findings in full, 9 in part, and ignored none as a whole. All 7 new claims that I checked are true. Five things must change before the owner reads: the first two urgent items, the usage promise, the phone path in v1, and the diagram. The other 14 items are small.

## Check 1. Coverage

| Review | BLOCKER and MAJOR | Fixed | Fixed in part | Rejected with reason | Ignored |
|---|---|---|---|---|---|
| 01 red team | 12 | 10 | 2 (findings 1, 6) | 0 | 0 |
| 02 fact check | 4 | 4 | 0 | 0 | 0 |
| 03 scope | 11 | 8 | 3 (findings 6, 7, 10) | part of finding 1: typeshare, reason in ARCH 5.1 | 0 |
| 04 owner fit | 13 | 9 | 4 (findings 1, 3, 8, 13) | 0 | 0 |

One sub-point is ignored twice: the check of the 2 Conductor cloud organizations (03 finding 10, 04 finding 1). See item 1.

The parts that are fixed in part:

| Finding | What is still open | Item |
|---|---|---|
| 01 finding 1, Keeper | No rule for a planned engine restart while a v1 chat runs on pipes | 9 |
| 01 finding 6, Claude driver | The pin does not cover the terminal. Nobody starts an update | 8 |
| 03 finding 6, missing Musts | Automatic names sit in v1, but v0.5 creates the workspaces | 19 |
| 03 finding 7, language | The SDK helper as a second fallback is not in PLAN section 8, with no reason | 19 |
| 03 finding 10 and 04 finding 1, urgent items | Cloud check gone. Item 2 cannot work as written. Item 1 points the wrong way | 1, 2 |
| 04 finding 3, phone | No phone path for a chat in the v1 native screen | 4 |
| 04 finding 8, dates | The list "what I need from you" (4 logins, the reboot test) is not in PLAN.md | 19 |
| 04 finding 13, diagram | Redrawn in portrait with step tags. Two connectors and one tag are wrong | 5 |

**The 18 corrections of the fact check:** 15 are applied in full. 3 are applied in part, and each is acceptable:

- Correction 6: ARCH 4.5 has the right SQLite version. `research/04-host-daemon.md` lines 23 and 479 still say 3.45.3. ARCH section 18 records the error instead.
- Correction 7: ARCH 7.2 has the amounts and says the billing "is not known". No test checks the billing.
- Correction 11: the wrong sentence about Opus 5.5 is gone. The "good standing" rule is not added.

## Check 2. The four conflicts

| Conflict | What the rewrite chose | Reason in the documents | New problem |
|---|---|---|---|
| Keeper in v0 or later | v0.5, first item. In v0 an engine restart stops its terminals, and two engines run (ARCH 2, ARCH 4.2, PLAN line 135) | For "Keeper, not replace in place": yes, ARCH 4.2. For "not in v0": no | Yes. Item 7 |
| typeshare or Protocol Buffers, wire format | Protocol Buffers, binary frames from the first day. `buf breaking` and recorded frames wait for the first client that cannot update with the engine (ARCH 3, 5.1, 5.2) | Yes, ARCH 5.1, last paragraph | None found. The words "its tool cost on day one is the same" have no evidence |
| Nightly promotion or simple pin | Simple pin: one pinned path for the chat driver and a manual `bastion agents update`. Terminals use the owner's install (ARCH 2, 7.1, 7.2) | No | Yes. Item 8 |
| Account folders and `CLAUDE_CODE_PROJECT_DIR_NAME` | The owner's folders as they are, no variable. The fixed root gives the same folder names on every host (ARCH 4.4, 8, 18) | Yes, ARCH 4.4 and 18 | Small. It rests on the shared `projects` link, which ARCH 8 calls "not documented". Test 13 checks it "Before v1", but v0.5 already runs 20 sessions on it. Item 15 |

## Check 4. New claims

| # | Claim | Verdict | Evidence |
|---|---|---|---|
| a | Session folder name comes from the working directory, so a fixed path gives the same name on every host | TRUE | `code.claude.com/docs/en/sessions.md`: "`<project>` is your working directory path with non-alphanumeric characters replaced by `-`". Local folder names have this form |
| b | All worktrees of a repository share one auto memory folder, named after the main repository | TRUE | `memory.md`: "The `<project>` path is derived from the git repository, so all worktrees and subdirectories within the same repo share one auto memory directory." Local proof: this session runs in the worktree `bern`, and its memory folder is `projects/-Users-...-Documents-Code-fitfight/memory/`, the main clone |
| c | `Notification` and `Stop` hooks from a settings file. Status line input has `rate_limits` | TRUE, with two limits | `hooks.md` lists both events, and "Hooks are defined in JSON settings files". `statusline.md` lists `rate_limits.five_hour.used_percentage` and `rate_limits.seven_day.used_percentage`. The limits are items 3 and 6 |
| d | `claude --remote-control` connects an interactive session to the Claude mobile app | TRUE | `remote-control.md`: "To start a normal interactive Claude Code session with Remote Control enabled, use the `--remote-control` flag (or `--rc`)", and "Works with claude.ai/code and the Claude mobile app". `claude --help` (2.1.306) lists the flag. Limit: "One remote session per interactive process" |
| e | `--remote ssh-remote+<host> <path>` opens a remote folder | TRUE for VS Code. NOT DOCUMENTED for Cursor | VS Code command line page: "`--remote <authority>` ... for SSH (ssh-remote+<remote_server> <path on remote>)". I did not find the `vscode-remote://` form in 6 VS Code pages. Cursor: its docs index (`cursor.com/llms.txt`) has no SSH or remote page, and `cursor --help` (3.27.22) lists neither `--remote` nor `--folder-uri`. Local signs that it can work: the Cursor CLI code defines both options, and Cursor's own `anysphere.remote-ssh` 1.1.17 extension is installed. I did not run it. The label "not tested" in the plan is correct |
| f | `sudo fdesetup authrestart` restarts and skips the unlock | TRUE | `man fdesetup`: "it restarts the system, bypassing the initial unlock". Same page: it "must be run as root and itself prompts for a password", and "The command may not work on all systems". `fdesetup supportsauthrestart` says `true` on the laptop. The home Mac is not checked. The page says nothing about the desktop login that the LaunchAgent needs |
| g | Week arithmetic | TRUE, with one caution | 16 Nov 2026 is a Monday. Week 2 to 3 ends 29 Nov to 6 Dec. Week 6 is 21 to 27 Dec and week 7 is 28 Dec to 3 Jan, so "the holidays" is right. Week 20 to 24 is 29 Mar to 2 May 2027. The table rows (2 to 3, 3 to 4, 4 to 5, 5 to 7, 7, 8 to 24) agree with section 1. The caution is item 14 |

## Items, most severe first

### 1. BLOCKER. PLAN.md line 12, urgent item 2. The step cannot work as written, and the cloud check is gone

What is wrong:

- "quit Conductor once, and I copy the database". The agent runs inside Conductor. When he quits Conductor, the agent that must copy stops.
- The check of the 2 cloud organizations is not in the plan. Reviews 03 (finding 10) and 04 (finding 1) both asked for it. The date is hard: PLAN line 41 says "20 Nov: Conductor starts to delete cloud data."

Evidence: the process chain of this session is `/Applications/Conductor.app/.../conductor` > `conductor-runtime` > `claude` > shell. `~/conductor/cloud-workspaces` holds 2 organization folders from 24 Oct. The database is in use: `conductor.db-wal` changed at 03:35 today.

Replacement for line 12:

> 2. **Back up your old chats.** Claude Code already deleted its chat files older than 11 Oct. The only copy of those chats is Conductor's database on this laptop (8.8 GB). **Your answer:** "yes", and I copy the database now. Conductor stays open, because SQLite can copy a database that is in use. **Your part, before 20 Nov:** open each of your 2 cloud organizations in Conductor. If a workspace is there, right-click it and choose "Transfer to local". Then use Settings, Account, Export data.

Note for the author: the live copy is `VACUUM INTO` with `/usr/bin/sqlite3`. It needs about 9 GB of free disk. I did not run it. If you keep the cold copy, say that a detached script does it after he quits.

### 2. MAJOR. PLAN.md line 11, urgent item 1. The question points the wrong way, and the "yes" branch has no end

What is wrong:

- "did you turn this setting on?" The evidence says the setting is off now, so the change at 02:17 was probably a turn-off. The question asks about the wrong event, so his answer does not select the right action.
- "iCloud is uploading your code now" has no support if the setting was on before today.
- "If yes, I move only `Code` out of iCloud" names no place and does not say that git works after. ARCH section 13 says the migration is "Blocked until the code folder is back at its old path."
- Review 04 finding 1 asked the author to state the current state of the setting. The rewrite did not.

Evidence: `defaults read com.apple.finder FXICloudDriveDocuments` gives `0`, and `FXICloudDriveDesktop` gives `0` (my check today). Apple, support page 109344: "When you turn off Desktop & Documents Folders on your Mac, your files stay in iCloud Drive, and a new Desktop folder and Documents folder are created locally on your Mac in the home folder." That is the exact state that item 1 describes. The direction is likely, not proven.

Replacement for line 11:

> 1. **Git fails in every Conductor workspace since 02:17 today.** The iCloud "Desktop & Documents Folders" setting changed on this laptop, and it is off now. macOS left your old `Documents` and `Desktop` files inside iCloud Drive and made a new, empty `~/Documents`. No file is lost. Each workspace still points at `~/Documents/Code`, so git fails. **Your answer:** "move Code back". I move only `Code` to the new `~/Documents/Code`, and git works again. The move is a rename and takes seconds. Your other files stay in iCloud Drive until you tell me where you want them. If you want the iCloud setting on again, tell me first, because `Code` then needs another place.

Note for the author: confirm in System Settings that the setting is off before you send this. Confirm that no file in `Code` is cloud-only before you promise "seconds".

### 3. MAJOR. PLAN.md lines 62, 96, 144 and decision 6. The usage view promises more than the documented source gives

What is wrong: "See the usage of each account" and "The app shows the usage of each account beside the choice" read as the view that `claude-lb` gives today. The only documented source (ARCH 7.1) cannot do that. It has no number for an account with no recent chat, which is the account he wants to switch to. It has no weekly limit for one model. Decision 6 has the default "Remove now", so he also loses his current view today and waits 6 to 7 weeks for a weaker one. Review 03 finding 12 named this limit. The plan does not.

Evidence: `statusline.md`: "`rate_limits`: appears only for claude.ai Pro, Max, and Ultra subscribers ... Even then, it appears only after the first API response in the session. Each window (`five_hour`, `seven_day`, `spend_limit`) may be independently absent, and Claude Code drops a window once its `resets_at` time passes." His global instructions describe `claude-lb` as "usage of every account: 5-hour, weekly, Fable".

Replacements:

- Line 62, right cell: "v0.5, from documented sources only. You see the 5-hour and the weekly number of an account after a chat ran on it. You do not see an idle account or the limit for one model, as `claude-lb` shows today"
- Line 144: "The app shows the last known usage of each account beside the choice and remembers your last one."
- Decision 6: "`claude-lb` until v0.5: keep it as it is, or I remove its token read and its `auto` mode now. If I remove them, you have no usage view until v0.5."

### 4. MAJOR. PLAN.md lines 66 and 104 to 106, the diagram, ARCH 7.1 and 17. A chat in the v1 native screen has no phone path

What is wrong: PLAN line 66 says "The iPhone app comes after v1. Until then: the Claude app on the phone". The diagram says the same. Remote Control is documented for interactive sessions and for its server mode. The v1 chat runs `claude` in stream mode on pipes (ARCH 7.2). So the step that he waits 20 weeks for can take his main chats off the phone. Review 04 finding 3 named this unknown. The rewrite dropped it.

Evidence: `remote-control.md`: "Remote Control only activates when you explicitly run `claude remote-control`, `claude --remote-control`, or `/remote-control`", and "each interactive Claude Code process registers one remote session". The page has no line on `-p`, print mode or stream JSON. ARCH 17 item 12 lists only "Remote Control from an engine terminal".

Replacements:

- Add to the v1 list after PLAN line 106: "- A chat in the native screen is not on the phone. For the phone, you open that chat in a terminal tab. Before v1, I test if Remote Control can work with the native chat."
- Add to ARCH section 17: "15. Remote Control for a chat that runs in stream mode. The docs describe it for interactive sessions and server mode only."

### 5. MAJOR. diagram/architecture.png and architecture.html. Two connectors and one tag are wrong

What is wrong, with pixel positions in the 2000 by 3800 image:

- The upper line runs from y 1413 to 1496. It starts at the lower border of the dashed "iPhone app, Later" box (y 1409 to 1412). The "Mac app on the laptop" box ends at y 1117, and no line leaves it. So the picture connects the later screen to the protocol and leaves the real one alone.
- The lower line runs from y 1731 to 1814 and ends in empty space. The "Local" box starts at y 1909. The heading "HOSTS: THE SAME ENGINE ON EACH" sits between them.
- The row "Agents: official claude and codex, your logins" has the tag v0.5. PLAN line 24 (v0): "You run `claude`, `codex` and builds on the home Mac." Only the agent status is v0.5.
- "It stops when the laptop sleeps." A program pauses in sleep and continues at wake. "Stops" reads as "ends". ARCH section 6 item 1 has the same word.

No text is too small or cut off. The smallest text is 48 px in the image, about 9 pt at phone width. No text overlaps.

Replacements in `architecture.html`, then render again and check:

- Move the `<div class="box later">` block of the iPhone app above the Mac app block, so the line leaves the Mac app box.
- Lower line: `<div class="spine" style="height:87px;margin-bottom:-47px"></div>`, and shorten the heading to "Hosts: same engine on each" so the line passes beside it.
- Terminals row: `<b>Terminals</b> <span>run claude, codex and builds, with a byte log</span>`, tag v0.
- Agents row: `<b>Agent status</b> <span>works, waits for you, done</span>`, tag v0.5.
- Local box and ARCH section 6 item 1: "It pauses while the laptop sleeps."

### 6. MINOR. ARCHITECTURE.md line 232 (section 7.1) and PLAN.md line 228. Two hooks do not give three states

What is wrong: "the engine installs Claude Code hooks (`Notification`, `Stop`) ... A hook call becomes an engine event: works, waits for you, done." Neither hook fires when work starts. `Notification` is also late for "waits". PLAN line 94 promises the status for every row, and the Codex signal is "not verified" (ARCH 7.1). PLAN line 228 does not list it.

Evidence: `hooks.md`: "Expect `permission_prompt` once you haven't typed for about six seconds", and "To run a hook immediately when Claude asks for permission to use a tool, use PermissionRequest instead." The same page lists `UserPromptSubmit`: "When a prompt is submitted, before Claude processes it."

Replacements:

- ARCH line 232: "**Status and notifications:** the engine installs Claude Code hooks in the shared settings: `UserPromptSubmit` (works), `PermissionRequest` and `Notification` (waits for you) and `Stop` (done). `Notification` alone is late: its `permission_prompt` type fires about 6 seconds after the prompt. A hook call becomes an engine event. The terminal bell is a second signal. The equivalent for Codex (its `notify` setting) is not verified."
- PLAN line 228: "I did not test these: "Open in Cursor" on a home Mac folder, the remote unlock, the phone path and the agent status for `codex`. I also did not test the account switch on a long chat."

### 7. MINOR. ARCHITECTURE.md line 87 (section 4.2), PLAN.md lines 179 and 180. The Keeper choice has no stated reason and one new cost

What is wrong:

- No document says why the Keeper is not in v0, against review 01.
- ARCH 5.2 demands an "exact build match". With no Keeper, each update of the daily app restarts the stable engine and stops every Home Mac terminal. No text says this, or how the app reaches two engines.
- PLAN line 135: "The Keeper comes at the start of v0.5." ARCH line 34: "Build, first item" under v0.5. But PLAN line 179 puts "The Keeper" beside v0 in weeks 2 to 3.

Replacements:

- ARCH line 87: "v0: an engine restart stops its terminals. Reason for no Keeper in v0: the first goal does not need it, and it is not proven under launchd (section 17, item 1). The home Mac runs two engines on two ports, a stable one for daily work and a test one for new code. The app holds one host record for each. Because of the exact build match (section 5.2), an update of the daily app also restarts the stable engine and stops its terminals. Until the Keeper exists, update the daily app only when no agent runs."
- PLAN line 179, last cell: "A Keeper test under launchd"
- PLAN line 180, product cell: "**v0.5, part 1:** the Keeper, repositories, workspaces, `.env` copy, sidebar by status, archive. Your choice of the look"

### 8. MINOR. ARCHITECTURE.md line 264 (section 7.2). The simple pin has no stated reason and leaves two gaps

What is wrong: review 01 finding 6 asked for a promotion that runs without the owner, and for a pin that covers terminals. The rewrite chose a manual pin for the chat driver only and gives no reason. Terminals use "the owner's installed `claude`" (ARCH 7.1), which updates itself. So "Open in a terminal" can write a transcript with a newer version than the pinned chat driver must resume. With about 5 releases a week, a manual pin also goes stale.

Replacement for the Version bullet:

> - Version: one pinned path and the auto-updater off for the chat driver. `bastion agents update` runs the contract suite on a new version and then switches. Why no nightly promotion: for one user a manual command is sufficient, and a nightly job is one more part to keep alive. Two rules cover the gaps. "Open in a terminal" starts the pinned binary, so a newer `claude` never writes a transcript that the pinned one must resume. The app shows a notice when the pin is 14 days behind the vendor's `stable` release.

### 9. MINOR. ARCHITECTURE.md line 101 (section 4.2). No rule for a planned engine restart while a v1 chat runs on pipes

What is wrong: the bullet covers only a crash. The Keeper holds PTY masters only, so a planned restart also closes the pipes of every chat. Review 01 finding 1 gave a rule for this case. The rewrite dropped the rule and put nothing in its place. Each engine update in v1 then ends every chat process and its background commands (ARCH 7.2: they "do not survive a resume").

Replacement:

> - **Agents on pipes (v1):** the Keeper does not hold pipes. Before a planned restart, the engine waits for each chat to reach a turn boundary and stops its agent. After the restart it starts the agent again with `--resume`. Background commands of that agent end, and the app says so before the restart. After an engine crash the engine does not trust the pipes. It stops the agent and starts it again with `--resume`.

### 10. MINOR. ARCHITECTURE.md line 421 (test 2) against PLAN.md lines 177 and 199. The NordVPN test has two weeks and two meanings

Both sides: ARCH test 2, step "Week 1", pass when "One route works with NordVPN on." PLAN line 177 puts "NordVPN routes, half a day" in week 0. PLAN line 199: "Week 0 tries two routes around it. If both fail, you disconnect NordVPN, as today." So one document makes it a pass condition, and the other accepts a failure.

Replacement for the pass cell of ARCH test 2: "One client code path for Tailscale and for the local socket. The key-to-echo delay is measured. The result of the two NordVPN routes from week 0 is recorded"

### 11. MINOR. PLAN.md line 145 against ARCHITECTURE.md line 279. The API key choice has no step in the plan

Both sides: PLAN: "four choices. They are: wait, buy usage credits, use an API key, or "Continue on account B"." PLAN line 61 puts the switch in v0.5. ARCH: "an API key (v1 chat only)".

Replacement: add after the four choices in PLAN line 145: "The API key choice comes with the native chat in v1."

### 12. MINOR. PLAN.md lines 197, 158 and 192. Three numbers differ from their source

- Line 197: "Chats, logs and old scratch folders can grow by 220 to 300 GB each year." ARCH line 146: "220 to 300 GB each year before terminal logs". Replacement: "Disk. Chats and old scratch folders can grow by 220 to 300 GB each year, before terminal logs."
- Line 158: "about 149 EUR a month". ARCH line 364: "about 149 EUR or USD each month". Review 02 did not check this price. Replacement: "or a rented Mac at about 149 EUR or USD a month. I did not check this price again."
- Line 192: "It had three warnings in 2026." Review 02 verified two rule changes ("twice in 2026", TRUE). "Three" comes from research 01 only. Replacement: "Anthropic changed these rules at least twice in 2026."

### 13. MINOR. PLAN.md lines 3, 204, 72 and 224. Four statements about the plan itself do not hold

- Line 3: "no part of it is tested." Line 135: "A first test on this laptop passed." ARCH line 281: "One small test of it worked." Replacement: "Status: plan only. No code exists. I ran two small tests and no others."
- Line 204: "Reply "defaults" to accept all of them." Decisions 3 and 11 have the default "You tell me". Replacement: "Reply "defaults" to accept all of them. Decisions 3 and 11 have no default and need your own answer."
- Line 72: "All 13 agents for this plan ran on Fable 5.2". Lines 224 and 225 count 8 + 1 + 3 = 12. Replacement, if agent 13 is this check: "Done. All 13 sub-agents for this plan ran on Fable 5.2: 8 for research, 4 for review and 1 for a last check." If not, the author must name agent 13 or write 12.
- Line 224: "17 were true, and I corrected the rest." Review 02: 17 true, 2 partly true and 1 half open. Its report has 15 findings. Replacement: "A separate agent checked 20 key claims. 17 were true, 2 were partly true and 1 is still open. Its report has 15 findings, and I applied them."

### 14. MINOR. PLAN.md lines 25, 28 and 186. The v0.5 target is inside the two weeks that the plan says to discount

What is wrong: v0.5 is "Week 6 to 7", which is 21 Dec to 3 Jan. Line 186: "Weeks 6 and 7 are the holidays, so plan for less." The row "5 to 7" holds the file tree, diff, PR, checks, "Open in Cursor" and the move of 52 workspaces. At half time (line 28), v0.5 comes in week 12 to 14, which is 1 to 21 Feb 2027, inside Conductor's "early 2027". The plan does not say so.

Replacements:

- Line 186: "Weeks 6 and 7 are the holidays (21 Dec to 3 Jan), so expect less work in them. The v0.5 target is inside these two weeks and can move to week 8."
- Line 28, second and third sentences: "At half time, double them. v0.5 then comes in February 2027, when Conductor can already wind down."

### 15. MINOR. PLAN.md line 215, ARCHITECTURE.md lines 381 and 432. Three claims have nothing behind them

- Decision 8: ""Run locally" ... inside v1 for about 1 more week". ARCHITECTURE.md has no line on "Run locally" or on any sync. Replacement: ""Run locally" (one workspace synced to the laptop): later, or inside v1. It has no design yet, so I give you the cost after a short design".
- ARCH line 381: "The user name is the same, so git links and session folders stay valid." Nobody reached the home Mac. Replacement: "This needs the same user name on the home Mac. The week 0 inspection checks it." Add "user name" to ARCH section 17 item 13.
- ARCH line 432, test 13 (20 sessions on one account folder): step "Before v1". v0.5 already runs about 20 terminal agents and "reopen on account B" on the shared session folder. Replacement for the step cell: "v0.5".

### 16. MINOR. PLAN.md writing rules. 8 passive forms

No em dash, no en dash, no semicolon, no contraction, and no sentence above 25 words (longest: 24 words, lines 148 and 228). Answer first: pass. The passive forms:

| Line | Text | Replacement |
|---|---|---|
| 3 | "no part of it is tested" | See item 13 |
| 13 | "the chats of one more day cannot be resumed" | "you can no longer resume the chats of one more day" |
| 129 | "The Codex CLI is built the same way." | "The Codex CLI uses the same parts." |
| 140 | "The output of that mode is documented." | "Anthropic documents the output of that mode." |
| 196 | "The home Mac is shared." | "Your tasks, Xcode builds and the 2 CI runners of FitFight share the home Mac and its 64 GB." (one sentence for the cell) |
| 199 | "This is not proven." | "I did not prove this." |
| 217 | "It is not tested" | "I did not test it" |
| 228 | "Not tested:" | See item 6 |

Line 194 has no verb: "The measured test before v1, with a web view as the fallback for that one pane." Replacement: "I measure it before v1. A web view is the fallback for that one pane."

### 17. MINOR. PLAN.md writing rules. 7 idioms and 7 terms with no explanation

Idioms:

| Line | Text | Replacement |
|---|---|---|
| 167 | "the account with the most room" | "the account with the most unused limit" |
| 178 | "The thin product end to end" | "A minimal product with all parts connected" |
| 186 | "plan for less" | See item 14 |
| 200 | "v1 slips" | "v1 is late" |
| 217 | "I can try the unlock from far." | "I can try the unlock over the network." |
| 218 | "if a step needs hands" | "if a step needs a person there" |
| 225 | "attacked the design" | "checked the design" |

Terms:

| Line | Term | Words to add |
|---|---|---|
| 18 | worktrees | (one code folder for each task) |
| 79 | hooks | (commands that Claude Code runs when an agent stops or asks) |
| 140 | JSON stream mode | (text messages for programs, not a screen) |
| 146 | private reasoning | (the model's hidden thinking notes) |
| 154 | The CI user | (the other account on that Mac, which runs the FitFight builds) |
| 178 | SwiftTerm | (an open-source terminal view) |
| 184 | the adapter | (the part that talks to `claude`) |

### 18. MINOR. PLAN.md lines 11 to 14. The 10-second test for the four urgent items

| Item | 10 seconds? | Why |
|---|---|---|
| 1 | No | See item 2 |
| 2 | No | See item 1 |
| 3 | Yes | One word, "yes" |
| 4 | Almost | It is an action of about 1 minute, not a decision. It does not say how he tells the agent that it is done |

Replacement, add to the end of line 14: "Reply "done" when both are set."

### 19. MINOR. Three small leftovers from partial fixes

- 03 finding 6: ARCH line 270 puts "automatic names for workspace, branch and chat" in v1. v0.5 creates the workspaces (PLAN line 93). Replacement: move "automatic names for workspace and branch" to ARCH section 9, and add to PLAN line 93: "The app names them."
- 03 finding 7: the SDK helper as a second fallback is not in PLAN section 8, and no reason is given. Replacement, add to the right cell of line 192: "If the JSON mode ends and Anthropic allows its SDK for this use, a small SDK helper replaces the driver." Or state the reason for no.
- 04 finding 8: PLAN.md does not list what the build needs from him. ARCH section 13 item 6 has it. Replacement, add under the decisions table: "To start v0, I need one session of about 15 minutes with you: 2 Claude logins, Codex and `gh` on the home Mac. I also need one hour for the reboot test." The author must confirm the minutes.

## Method and limits

- I read both documents, the diagram (image and HTML) and the four reviews in full.
- Live sources, read as raw text with `curl` on 10 Nov 2026: `code.claude.com/docs/en/` pages `sessions.md`, `memory.md`, `hooks.md`, `statusline.md` and `remote-control.md`. The VS Code command line page and 5 remote pages. `cursor.com/llms.txt` and the Cursor deeplinks page. Apple support page 109344. No request held a name, an email or a project name.
- Local read-only checks: `man fdesetup`, `fdesetup supportsauthrestart`, `claude --help`, `cursor --help`, `code --help`, two Finder preference keys, the key names of `~/.claude/settings.json`, folder names under `~/.claude/projects`, a listing of `~/conductor/cloud-workspaces`, and the parent processes of this session. I did not open `~/Documents`, `~/Desktop` or iCloud Drive.
- The diagram: I measured line and border positions in the PNG in memory. I did not render the HTML again, so the HTML edits in item 5 need a render and a look.
- Writing rules: a script for dashes, semicolons, contractions and sentence length, then a manual read for passive forms, idioms and terms.
- Not checked: every fact about the home Mac, the price of a rented Mac, and whether "Open in Cursor" works. I did not run `VACUUM INTO` on the Conductor database.
