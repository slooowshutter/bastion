# Review 04: does the plan answer what the owner said?

Date: 10 Nov 2026. Scope: PLAN.md, ARCHITECTURE.md, the diagram, against the owner's conversation and his standing rules.

## Verdict

- The plan answers the last request in form. v0 is the first goal as he wrote it, the host is the home Mac, and the core needs no hardware that he does not have. Two small hardware points are open (finding 10).
- It does not yet pass the "he must not be surprised" test. Six things that he asked for, or that the assistant promised him, changed or moved to "Later", and PLAN.md does not say so in plain words.
- The three urgent items are at the bottom of page 6. Item 1 blocks his work today.
- Writing rules: PLAN.md has no em dash, no en dash, no semicolon and no contraction. Three sentences are longer than 25 words. Length is right (2,741 words, about 6 pages).
- The diagram is clear on a desktop screen. It has drawing defects (two lines that do not connect, empty areas) and three points that disagree with PLAN.md. Its text is about 3 pt high on a phone.

Sections: A findings (15, ranked). B table of every wish. C the CHANGED rows. D "M1 Mac only". E PLAN.md against his rules, with the diagram. F the three urgent items. G his 5 likely questions. H method and limits.

---

## A. Findings, most severe first

### 1. BLOCKER. PLAN.md section 9, lines 151 to 155. The three urgent items are last, and none is ready for a 10-second decision

What is wrong:

- **Position.** The items are after the Decisions table on the last page. Section 1 does not mention them. He reads on his phone, often the next morning. If he stops after the summary, he does not learn that git fails in every workspace today.
- **Item 1** says "iCloud moved `~/Documents/Code`" and "Say the word and I move it back." It does not give the cause, say that no file is lost, say what the move does, how long it takes, or what stops a repeat. Research 08 section 0 calls the final place of `Code` "an open decision for the owner". PLAN.md made that decision for him. PLAN.md section 5.6 also says that code must live outside `~/Documents`, so "back" contradicts the plan's own rule without a word of explanation.
- **Item 2** gives a deadline that the source does not give, and a reason that does not match the deadline. PLAN: "Export from Conductor before 13 Nov". Conductor's page puts "Please export your data before this date" under the 20 Nov step, and says the export still works while the cloud is read-only. The reason in the item ("Its database is the only copy of your Claude chats older than 11 Oct") is about the local database, which no November date touches.
- **Item 2 drops the sure protection.** Research 08 step 0.3: quit Conductor and copy `conductor.db`, `conductor.db-wal` and `conductor.db-shm` (8.8 GB). The format of the export is unknown (research 08 section 4), so the export alone does not prove that the chats are safe. An agent can do the copy. The item gives him a click path and does not say what the agent can do. His rule: do the setup yourself, and batch what needs him.
- **Item 2 drops the cloud check.** PLAN line 45 says "0 ... cloud workspaces". That count is from the local database. `~/conductor/cloud-workspaces` holds 1.6 GB for 2 cloud organizations, from 24 and 25 Oct. Research 08 step 0.2 says to check the 2 organizations. Cloud data deletion starts on 20 Nov.
- **Item 3** does not say that the loss is daily. Each day, the chat files of one more day pass 30 days and cannot be resumed.

Evidence:

- `git status` in this workspace returns "fatal: not a git repository". Its `.git` file points to `~/Documents/Code/fitfight/.git/worktrees/bern`.
- Research 08 section 0: the iCloud "Desktop & Documents Folders" setting changed at 02:17:50, macOS made a new empty `~/Documents`, and `Code` is now inside iCloud Drive. Git fails in all 197 workspace folders that have a pointer.
- Finder preference on the laptop, read-only check: `FXICloudDriveDocuments = 0`. So the setting is off now. My inference, not proven: the setting was on before 02:17, so his code was in iCloud before today, and a move back takes the folder out of iCloud Drive.
- Conductor announcement, read on 10 Nov through a fetch tool: https://www.conductor.build/announcement. The author must read the export sentence again before he quotes a date.
- Claude Code docs: transcripts stay "for 30 days by default ... Adjust the period with `cleanupPeriodDays`": https://code.claude.com/docs/en/data-usage. Research 08 step 0.4: `~/.claude/settings.json` is shared by both accounts.

Fix: move the block to the top of PLAN.md, before section 1, with this text. The author fills the three marked facts.

> ## Three things today. They do not wait for the build
>
> Reply "yes to all three" and I do them now. Or reply with the numbers that you want.
>
> 1. **Git fails in all your Conductor workspaces since 02:17 today.** The iCloud "Desktop & Documents Folders" setting changed on this laptop. Your `Code` folder is now inside iCloud Drive, and `~/Documents` is new and empty. No file is lost. Each workspace still points at the old place, so `git status`, commits and PRs fail in 197 workspace folders. Fix: I move `Code` back to `~/Documents/Code` and check `git status` in the 52 open workspaces. [Author: state that the setting is off now and stays off, the time the move needs, and what the move does to the copy in iCloud.] You do nothing. Later, the new app keeps code outside `~/Documents`.
> 2. **Back up your old chats.** Claude Code already deleted its chat files older than 11 Oct. The only copy of those chats is Conductor's database on this laptop (8.8 GB). Fix: I copy the database to a backup folder. [Author: say if Conductor must be closed for the copy. The agent itself runs inside Conductor.] You do one thing in Conductor: Settings, Account, Export data. Conductor asks for the export before 20 Nov. [Author: say who checks the 2 cloud organizations for a workspace that is not on this laptop.]
> 3. **Stop the daily loss of chat files.** Claude Code deletes each chat file after 30 days. Each day that you wait, the chats of one more day cannot be resumed. Fix: I set `cleanupPeriodDays` to a large number in `~/.claude/settings.json`. Both accounts use this file. You do nothing.

Then replace PLAN line 112 with: "**Phase 0, today: protect your data.** See 'Three things today' at the top."

### 2. BLOCKER. PLAN.md section 1 lines 13 to 15, section 4. A "Local" terminal cannot see the workspace, and the plan does not say so

What is wrong: v0 is "Each tab has a target, 'Local' or 'Home Mac'". The plan keeps one copy of the code, on the home Mac. So a "Local" tab is a plain shell on the laptop with none of the workspace's files. The owner's reason for a local terminal is the opposite. On 6 Nov he said: "it would be nice also that the change gets streamed or gets sent from the VM to my computer. But then I can see like run it on my computer, you know, with all the CLI and everything." The assistant answered: "Your own app could have a 'Run locally' button that starts this sync. Each terminal would then show 'VM' or 'Local'." His last request then asked for "one for lcoal one for vm/mac". The plan gives him the label and puts the sync in "Later ... Each one has its own plan" (line 74), with no date.

Evidence: PLAN lines 14, 56, 74. ARCHITECTURE section 5 item 1 gives no folder for a Local terminal. Research 06 section 2.7: "Terminal = TerminalID + target HostID + optional WorkspaceID". Research 08 section 4, row "Xcode work on the laptop": "Xcode cannot open a remote folder" and "Needs the later 'run locally' sync or builds on the host". Research 06 section 2.7 also says "Local stops when the laptop sleeps. The UI must say so on Local terminals." PLAN.md has neither limit.

Fix, part 1. Add after line 15:

> One limit in v0: a "Local" tab is a normal shell on the laptop. It does not see the files of a workspace, because the only copy is on the home Mac. Example: an agent on the home Mac changes the web app. In a "Home Mac" tab, `npm run dev` runs the new code. In a "Local" tab, the new code is not there. A "Local" tab also stops when the laptop sleeps. "Run locally" copies one workspace to the laptop and keeps it in sync, so your laptop CLIs can run it. It is in "Later".

Fix, part 2. Add a row to the Decisions table: "'Run locally' (one workspace synced to the laptop): stay in Later, or move into v0.5 or v1? | [author's default, with the cost in weeks]".

### 3. MAJOR. PLAN.md sections 1, 2 and 4. The phone is his main screen, and the plan moves it after v1 with no date and no interim

What is wrong: his first design wish (5 Nov) was "run on this laptop on my ophone and see all workspaces". PLAN line 51 repeats it: "The laptop and the phone are mirrors." Then line 74 puts "iPhone app" in "Later ... Each one has its own plan". Section 1 does not mention the phone. The v1 test is "You do not open Conductor for one week" (line 73). That test cannot pass for a person who works from his phone.

Evidence: research 08 section 2.4: "Push to the phone | W | W | M | He works from the phone" and "Conductor for iOS and Remote control ... | Phone first". AGENTS.md: "Marc talks from his phone". Research 01 section 5 item 7 proposes a 1-hour test: "Start a host session with `claude --remote-control` and drive it from the Claude iPhone app. If it is good enough, the iPhone client moves out of v1." The plan moved the iPhone client out of v1 and did not run or list that test. The feature exists: https://code.claude.com/docs/en/remote-control ("Continue a local Claude Code session from your phone").

Fix, part 1. Add to section 1, after the v0 list:

> The iPhone app is not in v1. The engine is ready for it from v0, but I build the phone screens after v1, so not before March 2027. Until then, you use the Claude app on the phone. Its Remote Control feature opens a `claude` session that runs on the home Mac. [Author: keep these two sentences only if the phone test passes.]

Fix, part 2. Add a test to the Phase 1 table, with a new number: "Phone fallback: `claude --remote-control` on the home Mac, used from the Claude iPhone app | You read a chat, send a message and answer a permission prompt from the phone". Research 01 section 4 item 10 notes one unknown: it is not verified that Remote Control works for a chat that the engine starts in JSON mode. Change line 73 to "You do not open Conductor on the laptop for one week."

Fix, part 3. Add a Decisions row: "Phone: after v1 with the fallback (this plan), or a small phone screen inside v1 (read a chat, send a message, answer a prompt, get a push) | [default and cost in weeks]".

### 4. MAJOR. PLAN.md sections 5.5 and 6, ARCHITECTURE section 7. The plan removes what `claude-lb auto` does today, and PLAN.md does not say so

What is wrong: he asked "Does it have Claude load balancer included". The assistant answered on 6 Nov: "Keep `claude-lb` ... `claude-lb auto` should work the same way." ARCHITECTURE section 7 now says: "Not built: automatic switch, rotation, or automatic choice of the account with the most room." PLAN.md speaks only about the switch inside a chat. He makes about 5 to 10 new workspaces each day. So he will choose the account by hand each time, and he learns this only when he uses v1.

A second gap: PLAN line 103 says his script reads a login token, under "Not allowed". It gives no action for the 3 to 4 months before v1. Research 07 section 2.1 c calls the script "the first thing to remove". Section 2.1 d rates `claude-lb auto` as medium risk. That is a decision about his paid accounts, and it is not in the Decisions table.

A third gap: PLAN line 104 says the new policy "adds 'create multiple accounts' to a clause about getting past restrictions". He pays for two accounts. He can read this as "two accounts are now banned". ARCHITECTURE section 15 has the missing sentence: "Holding several paid accounts is documented and allowed."

Evidence: research 08 section 2.5 rated "Automatic choice of the account with the most room" as v1 Should, with the note "`claude-lb auto` does this today for new chats". His global instructions describe `claude-lb auto` as a command in use.

Fix. Add to section 5.5:

> You choose the account for each new chat. The app shows the usage of each account beside the choice and remembers your last one. The app does not choose for you, as `claude-lb auto` does today. Reason: a program that picks the account with the most room is a weaker form of the automatic switch. The research rates it medium risk. On 6 Nov I said that `claude-lb` would keep working. I changed my advice after I read the policy of 12 Nov.

Add to section 6, "Not allowed" bullet: "To pay for two accounts is allowed and documented. The risk is in a program that reads tokens or moves you past a limit by itself."

Add a Decisions row: "`claude-lb` until v1: keep it as it is, or I remove its token read and its `auto` mode now | Remove now. The penalty in the terms is the loss of all accounts".

### 5. MAJOR. PLAN.md sections 1 and 5. The plan drops the Paseo engine that the assistant recommended in at least 6 messages, and does not name the price of "from scratch"

What is wrong: the assistant's last advice (6 Nov 18:16) was "Engine: The Paseo server on Charlot, unchanged" with native apps on top. The owner then wrote "full new ide from scratch!". The plan reads this as "own engine too". That reading is reasonable, but it is a reading. "From scratch" can also mean "my own app, not a fork and not a VS Code extension". PLAN.md mentions Paseo once, as one of four teams (line 82). It never says "this plan does not use Paseo", what that costs, or what he gets for it. Paseo has an iPhone app today. The own engine is a large part of the 14 to 16 weeks, and it is the reason the phone waits.

Evidence: research 01 section 1 item 1: "Keep 'from scratch' for the app, the daemon, and the UI." Research 01 section 2.12 has the title "Where 'build from scratch' is clearly worse (stated plainly)" and the sentence "The owner chose from scratch." PLAN.md carries none of this over. Research 01 section 2.1: Paseo shipped 140 releases in 9 months.

Fix. Add after the table in section 1:

> **What changed since 6 Nov.** On 6 Nov I recommended the Paseo server as the engine, with native apps on top. You then asked for a full new IDE from scratch, so this plan writes its own engine. I read "from scratch" as "own engine too". If you meant only "own app", tell me. The price of the own engine: about [N] of the 14 to 16 weeks, and no phone app before v1 is done. Paseo has a phone app today. The gain: one small program that is the same on every host, and terminals that survive an engine restart. You also do not depend on a project that shipped 140 releases in 9 months.

Add as the first Decisions row: "Own engine (this plan), or the Paseo server as the engine with a native Mac app on top | Own engine, because you asked for from scratch".

### 6. MAJOR. PLAN.md has no migration step. ARCHITECTURE section 13 holds three facts that he needs

What is wrong: on 6 Nov he asked to "transition them" (my reading: move his Conductor workspaces). PLAN.md says when he stops using Conductor (v1) but not when or how his 52 open workspaces move. Three facts are only in ARCHITECTURE section 13:

1. Only 52 workspace folders move. 155 stay on the laptop.
2. "One owner for each workspace": during the change he must not use a workspace in both tools.
3. "We ship no parser for Conductor's database." With PLAN line 154 ("Its database is the only copy of your Claude chats older than 11 Oct"), this means the new app will not show those chats. On 6 Nov the assistant said "your old chats should come across."

The numbers also changed with no note. On 6 Nov: "191 worktrees on this laptop, and 40 have uncommitted changes". Now: 207 folders, 52 open, and a git scan that stopped at 106 worktrees (research 08 section 2.2).

Fix. Add a paragraph after the table in section 4. The author fills the step.

> **Your current work.** In step [v0.5], I copy the 52 open workspaces, their repositories and their chat files to the home Mac, at the same paths. One pilot workspace goes first, with checks. The other 155 folders are leftovers and stay on the laptop: 102 belong to archived workspaces, and 53 have no record. Rule during the change: you use a workspace in Conductor on the laptop or in Bastion on the home Mac, never both. One limit: Claude chats older than 11 Oct exist only in Conductor's database. The new app will not show them, because I ship no reader for that database. On 6 Nov I said that your old chats should come across. That is true only for chats that still have a file. My count on 6 Nov was 191 worktrees. The full count is 207 folders, and 52 of them are open workspaces.

### 7. MAJOR. PLAN.md section 4. The plan does not list what still differs from local work

What is wrong: he asked on 6 Nov: "Like feels like you're working locally ... Any difference". The assistant answered "Almost" and gave three differences. PLAN.md gives two speed targets (Ctrl-C under 150 ms, a chat opens under 100 ms) and no list of the differences that stay. Four of them touch his main project:

- Typing in a Home Mac terminal has the network delay. Research 05 section 2.5: "Predictive echo: not in v1" and "measure key-to-echo time first". PLAN.md has no target for it.
- With no internet he can use only Local terminals. Research 06 section 2.7: workspaces of an offline host are "grey" and the chat history is "read-only".
- Xcode and the Simulator run on the home Mac. He cannot open the workspace in Xcode on the laptop, and he sees the Simulator only through Screen Sharing (research 08 section 4, ARCHITECTURE section 3.3).
- `localhost:3000` on the laptop comes "after v1" (ARCHITECTURE section 8, Ports).

Fix. Add after the "What v1 leaves out" paragraph:

> **What still differs from local work in v1.**
> - Typing in a "Home Mac" tab travels to the home Mac and back. Test 2 measures this delay, and I report the number. The chat box is on the laptop, so typing there has no delay.
> - With no internet, only "Local" tabs work. Workspaces show their last known state and you cannot change them.
> - Xcode and the Simulator run on the home Mac. Xcode on the laptop cannot open a folder on the home Mac. To see the Simulator, you use Screen Sharing, or TestFlight as today.
> - A web app that runs on the home Mac opens at the home Mac's Tailscale address. `localhost:3000` on the laptop comes after v1.

### 8. MAJOR. PLAN.md section 1 line 28 and section 7 line 127. The dates read as commitments and do not follow from the plan's own numbers

What is wrong:

- Line 127: "v1 at about week 14 to 16, so February 2027." If week 1 is this week, week 16 ends on 1 Mar 2027. If week 1 starts on 16 Nov, after Phase 0, week 14 ends on 21 Feb and week 16 on 7 Mar. Line 28 says "3 to 4 months", which is 10 Feb to 10 Mar. "February" is the early end of the range.
- "Phase 1, weeks 1 and 2" holds tests 1 to 8. Their times in ARCHITECTURE section 16 add up to 13 working days. Two weeks have 10.
- At least tests 2 and 6 need the home Mac. PLAN line 161 says it "was not reachable today, because Tailscale is stopped". No line asks him to fix that, so Phase 1 cannot finish.
- Line 110: "one person who builds with agents". It does not say who that person is, or how many hours of the owner's time each week. FitFight is his main project.
- Line 127: "Conductor's local app should still work then." The source says only "early 2027". January is early 2027.
- Line 43 says "both agents are equal in the product". The 8 tests include Claude (test 4) but not Codex. The Codex test is number 9, "if time allows" (ARCHITECTURE section 16).

Fix. Replace line 127 with:

> **Then:** v0 at about week 4, in mid December. v0.5 at about week 7, in early January. v1 at about week 14 to 16, between mid February and early March 2027. These are targets, not promises. I give you a new date at the end of Phase 1, when I have a measured speed. Conductor says only "early 2027" for the end of its local app. If it stops before v1, you work with v0.5: worktrees, terminals with `claude` and `codex`, and the diff.

Replace line 110 with: "All durations are my estimates. [Author: say who builds, and how many hours of your time each week the plan needs.]" Change "weeks 1 and 2" to a range that fits 13 days, or say that the tests run in parallel. Add below the Decisions table:

> **What I need from you to start Phase 1:** disconnect NordVPN and start Tailscale once, so I can reach the home Mac. Four logins on the home Mac, in one session of about [N] minutes: 2 Claude accounts, Codex and `gh`. One hour for the reboot test.

### 9. MAJOR. PLAN.md section 1 line 17 and section 5.9. "The swap is proven" claims more than the test, and the limit for an iPhone app is one sentence

What is wrong: line 17: "I test this from the first week with a Linux VM on the laptop, so the swap is proven, not only promised." The week 1 test runs the engine in an arm64 Linux VM on the laptop. It does not test a rented VM (the Hetzner CX plans that he liked are x86_64 as far as I know, not checked today), the install on a new machine (ARCHITECTURE section 11: v1.5), the move of a workspace (v1.5), or a sandbox (v2). ARCHITECTURE section 11 itself says "v1: Linux engine runs in tests only". The diagram repeats the claim: "the swap needs no app change".

For his main project the swap does not exist. Research 06 section 2.9: "For him, the swap from the M1 to a Linux VM is free only for non-Apple work." PLAN line 96 has one sentence: "A Linux host cannot build FitFight for iPhone". It leaves out the Simulator, `scripts/app-mirror-check.sh`, and the price of the alternative, a rented Mac at about 149 a month (ARCHITECTURE section 11).

Fix. Replace the last sentence of line 17 with:

> I run the same tests against a Linux VM on the laptop from the first week. This proves that the engine and the protocol do not depend on macOS. It does not prove a rented VM, the install on a new machine, or the move of a workspace. Those come after v1.

Add to section 5.9:

> For FitFight, a Linux host is not a swap. An agent there can edit the Swift code and run the `web/` part. It cannot run Xcode, the Simulator or `scripts/app-mirror-check.sh`, so only CI can check an app change. FitFight stays on a Mac host: the home Mac, or a rented Mac at about 149 EUR a month.

### 10. MAJOR. PLAN.md section 8 line 135 and Decision 4. He cannot decide on FileVault from this text, and the remote recovery is not proven

What is wrong: Decision 4: "FileVault stays on for the home Mac, so a reboot needs two manual steps | Yes". The text does not say what FileVault is, what the other choice is, or if he can do the two steps from another city. The home Mac is the only host. If it restarts while he travels and the remote unlock fails, all agents stay stopped until a person is at the Mac.

Evidence: research 04 section 2.5: "Reports say this needs wired Ethernet, because Wi-Fi is not up before the unlock. [U]". Research 04 section 4 item 5: "The wired-network condition for SSH unlock is not confirmed. The owner must choose (A) or (B)". Item 6: "Lid-closed operation and the battery limit on the MacBook host are not confirmed." ARCHITECTURE section 12 item 3: "A closed lid needs power plus an external display or a dummy plug." None of this is in PLAN.md.

Fix. Replace Decision 4 with:

> 4 | FileVault (disk encryption) on the home Mac. **On:** after an unplanned restart the Mac waits for a password, and all agents stay stopped until it gets one. I can try this from far (unlock over SSH, then log in through Screen Sharing). It is not tested, and reports say the unlock needs a network cable. **Off:** the Mac logs in alone and the engine returns in minutes, but a thief can read the disk. | On. Test 6 checks the remote unlock before you depend on it

Add to the risk row at line 135: "Not checked yet: the lid state of the home Mac. A closed lid needs an external display or a dummy HDMI plug."

### 11. MAJOR. PLAN.md section 2 line 56 and section 4 line 76. "Open in Cursor" is both "Later" and the v1 answer, it is not tested, and the reason for "no full code editor" is not his data

What is wrong:

- Line 56 lists "Open in Cursor" under "Later". Line 76 uses it as the v1 answer: "An 'Open in Cursor' button covers deep edits." ARCHITECTURE section 11 rule 7 names it only as a feature with a special path for the Local host. The path for the home Mac is only in research 06 section 2.7.
- The workspace is on the home Mac, so the button must open Cursor in its SSH remote mode. Research 08 section 2.5: "UNVERIFIED". Research 08 section 4, row "'Open in Cursor' on a host path": "Depends on Cursor's SSH remote mode" and "Short test". No test in section 7 covers it.
- Line 76 gives the reason "because your data shows zero use" for a list that ends with "a full code editor". Research 08 section 2.7 item 11 gives a different reason and no usage number: "Preview and small edits are enough because 'Open in Cursor' covers the rest."
- He asked for a "full new ide" and, on 6 Nov, for "something more powerful" than VS Code that is "compatible with the extensions of VS Code". PLAN.md has no word on extensions.

Fix. Remove "Open in Cursor" from line 56. Replace the last two sentences of line 76 with:

> v1 also has no full code editor. You can read code and make small edits. For a big edit, "Open in Cursor" opens the workspace in Cursor through its SSH remote mode. I did not test this yet, and I add it to the Phase 1 tests. The reason is scope, not your data: a full editor is months of work, and Cursor has one. VS Code extensions do not run in Bastion. They run in Cursor.

### 12. MAJOR. PLAN.md section 8. Four risks exist only in ARCHITECTURE.md or the research

1. **The chat screen can use more of his limit.** ARCHITECTURE section 17 item 6: "A reported 1.8 times higher usage for `-p` against the terminal". Research 01 section 2.8 item 2: an open issue with 73 comments, and a second report of 1.6 to 1.7 times. He hits limits often. This is why `claude-lb` exists. Conductor uses the same path today (research 08 section 2.6), so it is not a new cost, but he must see it.
2. **The home Mac is shared.** His tasks, Xcode builds and the 2 CI runners of FitFight use one Mac. Research 04 section 2.11: "30 agents use 9 to 24 GB of the host's 64 GB." ARCHITECTURE section 3.3 has the mitigation. PLAN.md has no row. A slow CI run can delay a TestFlight build.
3. **Two attackers win.** PLAN section 5.8 lists only who cannot connect. ARCHITECTURE section 10 has two more rows. "A stolen, unlocked laptop": "Full access until the device is revoked". "A process of the same user on the host, for example an agent after a prompt injection": "Full control."
4. **Conductor clause.** PLAN line 105: "The risk is low for a private tool". Research 07 section 2.3 continues: "For a later commercial product it is a real exposure, and Meta now owns the rights." He talked about other people who rent their own host.

Also line 86: "the terminal path is never at risk" is a promise that nobody can keep. The same line says Anthropic changed its rules "twice in 2026". Research 01 section 1 item 4 says "3 billing or policy scares".

Fix. Add three rows to the section 8 table:

> | The chat screen can use more of your limit than a terminal. One open report says about 1.8 times for the same work. Anthropic did not confirm it. Conductor uses the same path today. | Test 4 measures it. If it is true, "Open in a terminal" is the cheaper way to run a long task. |
> | The home Mac is shared. Your tasks, Xcode builds and the 2 CI runners of FitFight use the same 64 GB. | Agents run at a lower priority, and builds wait in a queue. `bastion doctor` shows the load. |
> | An agent that reads a bad web page can run any command as you on the home Mac. A thief with your unlocked laptop controls the home Mac until you revoke the laptop. | The same is true today with Conductor and SSH. Later: the sandbox modes of the agents. |

Add to line 105: "For a product that you sell, this is a real risk, because the design started inside Conductor. Ask a lawyer before any sale." In line 86, replace "the terminal path is never at risk" with "the terminal path is the normal use of Claude Code, so it has the lowest risk", and make the count agree with the research.

### 13. MAJOR. diagram/architecture.png. Not finished to the quality that he accepts

What is wrong:

1. **Phone size.** The canvas is 1600 by 850 with text of 13 to 15 px. At phone width (about 370 pt) the text is about 3 to 3.5 pt high. He reads plans on his phone.
2. **Two lines do not connect.** The solid line of "Mac app on the laptop" and the dashed line of "iPhone app" both stop about 3 px (at the 3200 px size) before the vertical line. Cause in `architecture.html`: the left connectors are 160 px wide but start inside the box border, so they end 1.5 px before the rail.
3. **"FIRST" does not mean "first goal".** PLAN.md calls v0 "the first goal". v0 has terminals only. The Mac app box has the tag "FIRST" and the chips "Workspaces", "Chat", "Changes", "Files". Chat is v1, at week 14 to 16.
4. **"SSH tunnel or relay"** disagrees with PLAN.md. PLAN line 23: "One WebSocket on Tailscale". PLAN line 63: "We do not write ... a relay." A VM in his own Tailscale network uses the same WebSocket.
5. **Wrong paths.** The dashed iPhone line joins the trunk that also leads to "Local: this laptop" by "Unix socket". A phone cannot use a socket on the laptop. The Mac app line joins the trunk above the "One protocol" box, so the path to Local does not pass through the protocol.
6. **Empty areas.** About half of the "iPhone app" box, the lower half of "Local: this laptop", and a band under the six parts of the home Mac are empty. The two left boxes center their text, and the right boxes align it to the top.
7. **Overclaim.** "The app only needs a new address, so the swap needs no app change." See finding 9.

Fix: draw it again in portrait, about 900 px wide, with no text under 24 px. Put screens at the top, the protocol in the middle and hosts at the bottom. Use the tags "v0", "v0.5", "v1" and "Later" on each chip and box. Label the later line "the same WebSocket, on any route". Connect each screen only to the hosts that it can reach. Change the last box to "Same engine and same protocol. An iPhone app project still needs a Mac host."

### 14. MINOR. PLAN.md, several lines. Jargon with no short explanation, hard ideas with no example, and three long sentences

His rule: no jargon without a 5-word explanation, and a concrete example for each hard idea.

Jargon with no explanation:

- Line 22: "AppKit". Line 23: "A Unix socket". Line 25: "A byte log and a screen snapshot" (explained only in 5.3).
- Line 80: "one static binary", "terminal (PTY) support in its process library", "file watcher", "One schema file generates the message types".
- Line 94: "Secure Enclave", "tailnet", "a local socket".
- Line 96: the title "The host seam".
- Line 120: "`yes` stops on Ctrl-C". He may not know that `yes` is a program that prints with no end.
- Lines 28 and 73: "daily driver" is an idiom. Line 153: "Say the word" is an idiom.

Hard ideas with no example: 5.2 (numbered events) and 5.9 (the host seam). Suggested example for 5.2:

> Example: you close the laptop at event 4,812. The home Mac continues to 5,340. You open the laptop, and the app says "my last event is 4,812". The home Mac sends 4,813 to 5,340, and the screen is exact.

Sentences longer than 25 words:

- Line 47 (31 words): "So the product is one fast loop that you do ten times a day, with about 20 tasks in parallel: create a workspace, chat, read the diff, open the PR, archive." Fix: "So the product is one fast loop: create a workspace, chat, read the diff, open the PR, archive. You do it 5 to 10 times a day, with about 20 tasks in parallel."
- Line 76 (29 words): "What v1 leaves out, because your data shows zero use: setup and run scripts, ..." Fix: make it a vertical list.
- Line 88 (28 words): "Two costs are real: the first message on the new account is slow and uses much of its 5-hour window, and some models lose their earlier private reasoning." Fix: "Two costs are real. The first message on the new account is slow and uses much of its 5-hour window. Some models also lose their earlier private reasoning."

Passive voice: line 17 "the swap is proven", line 65 "Nothing is deleted", line 105 "This plan was written in a Conductor workspace", line 149 "is not checked for trademarks", line 161 "are not checked". Fix example for line 105: "I wrote this plan in a Conductor workspace."

Numbers that do not follow:

- Line 42: "1,262 workspaces in 8 months ... about 10 new workspaces each day." 1,262 in 8 months is about 5 each day. Research 08 section 2.2 gives 200 to 300 each month since June, which is 7 to 10 each day. Fix: "about 5 each day on average, and 7 to 10 each day since June".
- Line 38: "'Early 2027': the local app stops, and Conductor deletes all user data." The source says "It will start winding down in early 2027" and does not say if files on his Mac are included (research 08 section 4). Fix: add "The page does not say if this includes files on your Mac."

### 15. MINOR. PLAN.md section 2. Eight earlier ideas and questions have no line, so he cannot see what became of them

What is wrong: his request says "based of all things i talked about in this workspace". Section 2 lists 6 wishes. The rows marked PARTLY or MISSING in table B have no line in PLAN.md. The plan is right to drop most of them. It does not tell him. The look matters most: "more beautiful ... than conductor" is a reason for the whole project, and the only text on it is in ARCHITECTURE section 9. His rule "propose rendered options" is met there ("2 to 4 real variants of the shell") but he cannot see it.

Fix. Add this table at the end of section 2:

> | Your idea or question | In this plan |
> |---|---|
> | A look of your own, more beautiful than Conductor | You pick from 2 to 4 real variants of the window, built in the app with sample data, at the first app milestone |
> | Redis pub/sub, free for you | Not used. The engine keeps the history itself, so a closed laptop misses nothing |
> | A VS Code extension or theme | Not used. An extension cannot change the shape of VS Code. This is your own app |
> | VS Code extensions in the app | No. They run in Cursor |
> | Other people with their own host | Later. The design allows it. A sale needs the steps in section 6 |
> | A VM as the host, and its price | Later. About 16 EUR a month for a Linux VM, and about 149 EUR a month for a rented Mac. I created no VM |
> | OpenCode and other agents | Later, through one adapter. Your data: 4% of chats, none since October |
> | Sub-agents on Fable 5.2 only | [Author: confirm in one sentence] |

---

## B. Every wish, question, idea and constraint, in order

Status: COVERED, PARTLY, MISSING, or CHANGED (the plan decided something different from his words or from what the assistant told him). "F3" means finding 3 above. "ARCH" is ARCHITECTURE.md.

| # | When | What he said (short quote) | What it is | Status | Where, and note |
|---|---|---|---|---|---|
| 1 | 5 Nov 16:30 | "i need a similar ide acan i just make my own and rebuild conductor?" | Wish: his own tool like Conductor | COVERED | PLAN 1, 2, 4 |
| 2 | 5 Nov 16:31 | "serch more then it came out yesterday" | Constraint: check fresh facts | COVERED | PLAN 10, the 8 reports |
| 3 | 5 Nov 16:32 | "does claude and conductor allow me to do this" | Question: terms | COVERED | PLAN 6, ARCH 15. The Conductor answer changed and PLAN says so (line 105) |
| 4 | 5 Nov 16:34 | "run on this laptop on my ophone and see all workspaces" | Wish: laptop app and phone app | CHANGED | Laptop: PLAN 1, 4. Phone: "Later", no date (F3) |
| 5 | 5 Nov 16:34 | "macbook at home alwasy on that could act as the main thing" | Wish: home Mac is the host | COVERED | PLAN 1, 3, ARCH 3.3, 12 |
| 6 | 5 Nov 16:34 | "both laptop and phone could be mirror of the mac at home" | Wish: devices are mirrors | PARTLY | Laptop: PLAN 1, 5.2. Phone: F3 |
| 7 | 5 Nov 16:34 | "i can close laptop or phone anytime and thing still keps running" | Wish | COVERED | PLAN 1, 5.3, v0 test |
| 8 | 5 Nov 16:39 | "what about redis pub sub" | Idea | PARTLY | ARCH 1 "no Redis and no Kafka". No line in PLAN (F15) |
| 9 | 5 Nov 16:39 | "i have free with it" | Idea: free Redis | PARTLY | Same |
| 10 | 5 Nov 21:47 | "why is opencode so much liked?" | Question | PARTLY | ARCH 6.4 (later). No line in PLAN (F15) |
| 11 | 6 Nov 08:30 | "use a passio, VRSE" | Idea: use Paseo. I am not sure about "VRSE" (perhaps "VS Code" or "versus"). He never explained it | CHANGED | Own engine. Not said in plain words (F5) |
| 12 | 6 Nov 08:30 | "edit the software" | Wish: change the tool himself | COVERED | PLAN 2 wish 5 |
| 13 | 6 Nov 08:30 | "transition them, because it's zinc" | Wish, my reading: move his workspaces, and all devices stay in sync. Not sure | PARTLY | Sync: PLAN 5.2. Move: ARCH 13 only (F6) |
| 14 | 6 Nov 08:35 | "Does it have Claude load balancer included" | Wish: `claude-lb` inside | CHANGED | Manual choice, no `auto`, script "not allowed". Half said (F4) |
| 15 | 6 Nov 17:55 | "i have to make new convo when i hit usage ... copy transcript this is annoying" | Wish: same chat at a limit | COVERED | PLAN 5.5, v1. Automatic switch dropped, and PLAN says so with the reason (5.5, 6, Decision 2) |
| 16 | 6 Nov 17:57 | Image. The assistant read it as VS Code with the files panel as a floating card. I did not see it | Wish: a look of his own | PARTLY | PLAN 2 wish 5. Process only in ARCH 9 (F15) |
| 17 | 6 Nov 18:09 | "Are we breaching anything? ... just building something like conductor, no?" | Question | COVERED | PLAN 6 |
| 18 | 6 Nov 18:09 | "build the extension to completely changees VS Code" | Idea | MISSING | He dropped it himself with "from scratch". No line (F15) |
| 19 | 6 Nov 18:09 | "connect with ... a Tailscale to another server" | Idea: other hosts | COVERED | PLAN 5.9, 4 "Later", ARCH 11 |
| 20 | 6 Nov 18:09 | "people can even like rent their own thing" | Idea: other people with their own host | PARTLY | PLAN line 56 and 106. No step, no price (F15) |
| 21 | 6 Nov 18:09 | "install it from their VS Code as a theme" | Idea | MISSING | Dropped by his last request. No line (F15) |
| 22 | 6 Nov 18:09 | "how much would it cost to have people ... on a VM" | Question: cost | MISSING | PLAN has no cost line. ARCH 11 has one price (F15) |
| 23 | 6 Nov 18:09 | "feels like you're working locally ... Any difference" | Wish, my reading: no difference from local work | PARTLY | Two speed targets. No list of what differs (F7) |
| 24 | 6 Nov 18:14 | "hosted server is a is the VM somewhere? Is that what I bridge?" | Question | COVERED | PLAN 1 names the host kinds |
| 25 | 6 Nov 18:14 | "just mine ... I just pay for two" | Constraint: only his two accounts | COVERED | PLAN 5.5. PLAN 6 does not repeat that two paid accounts are allowed (F4) |
| 26 | 6 Nov 18:14 | "we cannot add custom CSS ... Cursor can ... no?" | Question | COVERED | Own app: PLAN 2 wish 5 |
| 27 | 6 Nov 18:14 | "Could we rebuild VS Code? ... more powerful and more native to the Mac" | Wish | CHANGED | Native: PLAN 5.7. No full editor: said, with a weak reason (F11) |
| 28 | 6 Nov 18:14 | "make it compatible with the extensions of VS Code? Or is it not legal?" | Wish and question | MISSING | No line in PLAN or ARCH (F11, F15) |
| 29 | 6 Nov 18:14 | "something like fast for M1" | Wish | COVERED | PLAN 2 wish 5, 5.7, tests 3 and 7 |
| 30 | 6 Nov 18:14 | "eight sixteen sixteen bucks a month ... It's not bad" | Opinion, my reading: 16 a month for a VM is fine | PARTLY | VM hosts are "Later". No price in PLAN |
| 31 | 6 Nov 18:14 | "build something even more beautiful in conductor than conductor" | Wish: his own Conductor, more beautiful. The sentence is cut | PARTLY | Function: PLAN 4. Beauty: no step in PLAN (F15) |
| 32 | 6 Nov 18:48 | "why would we need Xcode? ... the execution and everything would be on the computer of the person, no?" | Question and idea | PARTLY | PLAN 5.9, one sentence (F9). His idea "run on my computer": F2 |
| 33 | 6 Nov 18:58 | "what's the vms i could use where and for how cheap" | Question | MISSING | ARCH 11 v2 names Azure. The open offer of 6 Nov ("Should I create the VM?") gets no answer |
| 34 | 6 Nov 19:08 | "the stack for like mirroring and like streaming the all the events" | Question | COVERED | PLAN 5.2, 5.3, ARCH 4, 5 |
| 35 | 6 Nov 19:08 | "same Git branch and then we pull from it. And we set it locally ... not going to commit all the time" | Idea: a local copy by git | PARTLY | One copy on the host: PLAN 3 principle 1. PLAN never says "the laptop holds no copy of the code" (F2) |
| 36 | 6 Nov 19:19 | "Is it like streaming? Is it like a WebSocket?" | Question | COVERED | PLAN 1 table, 5.2 |
| 37 | 6 Nov 19:19 | "What is also binary frames for the terminal?" | Question | COVERED | PLAN 5.2 uses the term. It was explained in chat |
| 38 | 6 Nov 19:19 | "the terminal, is it local or is it on the VM all the time?" | Question | COVERED | PLAN 1, v0: each tab has a target |
| 39 | 6 Nov 19:19 | "gets sent from the VM to my computer ... run it on my computer ... with all the CLI" | Wish: run the host's changes on his computer | CHANGED | "Run locally" is "Later". Not said (F2) |
| 40 | 6 Nov 19:19 | "it can create a CLI is not going to be connected" | Concern, my reading: a CLI on the host is not logged in | PARTLY | Test 6 and ARCH 12 item 5 cover Claude, Codex, `gh`. `supabase`, `vercel`, `az`, `stripe` have no line |
| 41 | 10 Nov | "make a full research and architetural plan" | Request | COVERED | PLAN, ARCH, 8 reports |
| 42 | 10 Nov | "based of all things i talked about in this workspace" | Constraint | PARTLY | PLAN 2 lists 6 wishes. See F15 |
| 43 | 10 Nov | "on m1 mac only" | Constraint. Two readings: Apple Silicon only, or "the host is only the M1 Mac for now" | COVERED | Fits both. Section D |
| 44 | 10 Nov | "full new ide from scratch!" | Request | COVERED | Two readings that the plan took and did not state: own engine (F5), no full editor (F11) |
| 45 | 10 Nov | "first goal is to make it run on my home mac m1 and run from" | First goal. "run from" is cut. Likely "run from this laptop" | COVERED | PLAN 1, v0 |
| 46 | 10 Nov | "multiple temrinal on the ide like here one for lcoal one for vm/mac" | First goal | PARTLY | Form: v0. Substance: F2. v0 has no sidebar and no chat, and PLAN says so |
| 47 | 10 Nov | "change mac m1 for somethign else like endpoint/vm/anythign else so we need to move that" | Constraint: replaceable host | COVERED | PLAN 1, 5.9, ARCH 11. "Proven" is too strong (F9) |
| 48 | 10 Nov | "you have unlimited usage rignth now for thikning" | Constraint: full depth | COVERED | 8 reports, about 79,000 words |
| 49 | 10 Nov | "only useing model fable 5.2 ... no haiku or opus or sonnet!" | Constraint | PARTLY | Both briefs say "model `fable` only". PLAN 10 says "8 research agents" with no model. I cannot verify which model ran |

---

## C. The CHANGED points: does PLAN.md tell him, in plain words, with the reason?

| Change | Told in PLAN.md? | Verdict |
|---|---|---|
| Automatic account switch dropped. The assistant said on 6 Nov "I will build it for your accounts when you say so" | Yes: 5.5, section 6, Decision 2, with the reason | Pass. One sentence can add "this replaces my answer of 6 Nov" |
| Conductor terms: also forbid use of Conductor to build a competitor | Yes: line 105, Decision 3 | Pass. The sale risk is missing (F12) |
| Engine in Rust, not Swift or the Paseo server | Rust: yes (5.1, Decision 1). Paseo: no | Fail for Paseo (F5) |
| Phone moved after v1 | One word in a table | Fail (F3) |
| `claude-lb auto` for new chats removed | No | Fail (F4) |
| "Run locally" sync moved to "Later", but "Local" tabs are in v0 | No | Fail (F2) |
| No full code editor. "Open in Cursor" instead | Yes, with a reason that the data does not support, and a contradiction | Weak (F11) |
| Old chats: "should come across" became "no reader for Conductor's database" | No | Fail (F6) |
| AppKit for 4 views, own code view, no CodeEditSourceEditor (6 Nov named it) | Yes: section 1 table, 5.7 | Pass |
| Chat list can fall back to a web view | Yes: 5.7, section 8 | Pass |
| Linux work in week 1, although he wrote "for now it's only m1" | Yes: line 17 | Pass. It is a choice that he can confirm in one Decisions row |
| No VM created. The offer of 6 Nov stays open | No | Minor (F15) |

---

## D. "M1 Mac only"

- **Passes.** The host is the home Mac (M1 Max, 64 GB). The first client is the laptop (M4 Pro). The engine is Rust and the app is Swift. No part needs an Intel Mac, or a Windows or Linux client.
- The Linux test host is a VM on the laptop (Lima, already installed), so it also runs on Apple Silicon.
- **Not stated:** that the macOS builds are arm64 only. ARCHITECTURE section 2 lists build targets only for Linux. Add one line: "macOS builds are arm64 only. There is no Intel build."
- **A build that he cannot test on his hardware without emulation:** ARCHITECTURE section 2 builds Linux x86_64 "from the first week". The week 1 proof runs on arm64. See finding 9.
- **Hardware that he perhaps does not have:** a dummy HDMI plug or an external display for a closed lid (ARCHITECTURE section 12 item 3), and a network cable for the remote unlock (research 04 section 2.5, not confirmed). See finding 10.
- **One machine for all:** the home Mac also runs 2 CI runners. See finding 12.
- **Honest about Linux for an iPhone app?** Partly. PLAN line 96 says a Linux host "cannot build FitFight for iPhone". The summary says "the swap is proven". See finding 9 for the text.

---

## E. PLAN.md against his rules

| Rule | Result |
|---|---|
| Six-pager, about 6 pages | Pass. 2,741 words, 5 tables, 1 diagram |
| Complete enough to act on with no questions | Fail. See the 5 questions in section G |
| Answer first | Pass for the build (line 9). Fail for the urgent items (F1) |
| Plain words, an example for each hard idea | Partly. 5.3 and 5.5 are good. 5.1, 5.2, 5.8 and 5.9 are not (F14) |
| No jargon without a short explanation | Fail in about 12 places (F14) |
| Production quality | The text: yes. The diagram: no (F13) |
| No em dash or en dash | Pass. 0 found in PLAN.md, ARCHITECTURE.md and the diagram |
| No semicolons | Pass. 0 found |
| No contractions | Pass. 0 found |
| Sentences of 25 words or fewer | 3 fail: lines 47, 76, 88 (F14) |
| Active voice | 6 passive forms: lines 17, 65, 105, 149, 161 (F14) |
| No idioms | "daily driver" (lines 28, 73), "Say the word" (line 153) |
| Propose rendered options for a visual choice | Met in ARCHITECTURE section 9. Not visible in PLAN.md (F15) |
| Do the setup yourself, batch what needs him | No list of what needs him (F8). Urgent item 2 gives him a click path (F1) |

**The diagram.** Clear: yes, on a desktop screen. The idea "screens, one protocol, hosts" reads in a few seconds. Correct against the documents: no, in three places (the "FIRST" tag, "SSH tunnel or relay", the iPhone path). Finished: no. Two lines stop short of the trunk, large areas are empty, and the text is too small for a phone. He will see it as a sketch. The details and the fix are in finding 13.

---

## F. The three urgent items: can he decide in 10 seconds?

| Item | He knows what happened | He knows what he loses | He knows what the agent does | He knows what to reply | Verdict |
|---|---|---|---|---|---|
| 1. Code folder | Partly. No cause | Yes: "git is broken in every Conductor workspace" | No. "Move it back" hides the iCloud setting and the plan's own rule in 5.6 | Yes | No |
| 2. Export | No. The date and the reason do not match | Partly | No. It reads as his task. The database copy and the cloud check are missing | No | No |
| 3. Cleanup | Yes | Partly. Not said that the loss is daily | Yes | Yes | Almost |

All three are also in the wrong place. The fix text is in finding 1.

---

## G. The 5 questions that he will most likely ask

| # | Question | Do the documents answer it? |
|---|---|---|
| 1 | "When can I use it from my phone?" | No. "Later", no date, no interim. Research 01 has a 1-hour fallback test that the plan did not take (F3) |
| 2 | "Can I run the code on my laptop with my CLIs? How do I see FitFight in the Simulator?" | No. Both answers are only in the research (F2, F7) |
| 3 | "What about Paseo? Why 3 to 4 months?" | No. PLAN.md never says that it dropped Paseo, or what the own engine costs (F5, F8) |
| 4 | "What will it look like? Can I see it?" | Only in ARCHITECTURE section 9: 2 to 4 real variants at the first app milestone. PLAN.md has no line and no date (F15) |
| 5 | "What does it cost: money, my time, my usage? What do you need from me now?" | No. PLAN.md has no cost line and no hours. Decision 3 moves the work out of Conductor and does not say how he talks to the agent after that, or from his phone (F8) |

---

## H. Method and limits

- I read PLAN.md, ARCHITECTURE.md, the conversation, both briefs, the 7 memory notes, AGENTS.md, and the parts of research 01, 04, 05, 06, 07 and 08 that the findings cite. I did not read research 02 and 03 in full.
- I checked the writing rules in PLAN.md with a script (dashes, semicolons, contractions, sentence length, passive forms). The sentence counts are by hand for the three long sentences.
- I looked at the diagram at full size, at three crops, and at phone width.
- Read-only local checks: `git status` in this workspace, its `.git` pointer file, and three Finder preference keys. I did not open `~/Documents`, `~/Desktop` or iCloud Drive.
- Live sources, read on 10 Nov through a fetch tool that summarizes pages: https://www.conductor.build/announcement , https://code.claude.com/docs/en/data-usage , https://code.claude.com/docs/en/remote-control . The author must read the Conductor export sentence himself before he changes the date.
- I did not see the two images in the conversation. I used the assistant's description of them.
- I did not judge the technical choices (Rust, the protocol, the Keeper). Other reviews cover them.
- My statement about the iCloud setting before 02:17 is an inference from one preference key and research 08. It is not proven.
