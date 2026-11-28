# 03. Review: scope, order and feasibility

Date: 10 Nov 2026. This review asks three questions. Is the plan the smallest that works? Is the order right? Can one person with AI agents ship it?

I read PLAN.md, ARCHITECTURE.md, the owner conversation, research 01 and 08 in full, and the relevant parts of research 02 to 07. The last section lists the live checks with URLs. Line numbers refer to PLAN.md as it was on 10 Nov 2026.

Severity: BLOCKER means "fix before the owner reads, because the text leads him to a wrong date or a wrong decision".

## Answer first

1. v0 is not the smallest version. About 19 working days of work that the first goal does not need sit before it.
2. Do not run 2 weeks of tests first. Build a thin product end to end in week 1. Run the v1 tests beside it.
3. The dates are too early. For the plan as written, I estimate v0 at week 6, v0.5 at week 10, and v1 at week 22 to 28.
4. Conductor says its local app "will start winding down in early 2027". So v0.5 is the real replacement, and it is not ready for that job.
5. Rust for the engine and Swift for the app is the right choice. The schema tools and two native chats for one date are not.
6. PLAN.md follows the writing rules well. Its main problem for the owner is order: his 3 urgent actions are at the bottom.

## Findings, most severe first

### 1. BLOCKER. v0 contains work that the first goal does not need

**Where:** PLAN.md sections 4, 5.3, 5.8, 5.9 and 7. ARCHITECTURE.md sections 3.2, 4.2, 10, 11 and 16.

**What is wrong:** The first goal is terminals with a target. The plan puts five things in or before v0 that this goal does not need:
- the Keeper
- device pairing with the Secure Enclave
- Protocol Buffers with `buf`
- a test matrix on three hosts
- four tests for v1 features

None is in the research list of v0 Musts. Three contradict the plan's own research.

**Evidence:**
- The request (owner-conversation.md line 387): "first goal is to make it run on my home mac m1 and run from with ability to have multiple temrinal on the ide like here one for lcoal one for vm/mac".
- Research 08 sections 2.4 and 2.5 mark 7 rows as Must for v0. They cover the engine on the home Mac, a start folder, terminal tabs, the target, the login shell and the catch-up.
- Keeper: PLAN line 84 says "so this matters from v0". Research 04 section 2.2 says "Recommendation for v1: (a) plus exec in place" and "Recommendation for later: an FD bank". ARCHITECTURE section 17 item 1 lists the Keeper as not proven.
- Pairing: research 04 section 2.10 says "Require a random token on the WebSocket upgrade". Research 01 section 2.11 says "Auth for v1: bind to the Tailscale interface only, plus a token for each device that the host can revoke." ARCHITECTURE section 17 item 9 lists Secure Enclave keys as not proven.
- Schema: research 04 section 2.1 says that typeshare gives the shared types "in one command". ARCHITECTURE section 4.2 chooses Protocol Buffers and then names a new risk: "two JSON mappers must agree".
- Time: tests 1 to 8 need 13 days (ARCHITECTURE section 16). Phase 1 has 10 working days. Tests 4, 5, 7 and 8 (6.5 days) test v1 and v1.5 features.
- My count of the work that v0 does not need is about 19 days. Keeper: 5 days. Pairing: 4. Schema tools and fixture CI: 2. Test matrix: 2. Tests 4, 5, 7 and 8: 6.5. The figures for product work are my judgment.

**Fix:** Use Annex A as the v0 list. Replace these texts.

PLAN line 71, column "It is done when":

> You close the laptop for 1 hour during a build. You open it and the terminal shows the correct screen. `claude` runs in a Home Mac tab with your own login.

PLAN section 5.3, replace the last three sentences:

> In v0, an engine restart stops its terminals. So the home Mac runs two engines: a stable one for your work and a test one for new code. Right after v0, the engine learns to restart in place and keep its terminals. A helper process for crashes comes later, only if crashes cost you work.

PLAN section 5.8, replace the second sentence:

> In v0 the engine asks Tailscale who connects, accepts only your devices, and checks one secret that the app keeps in the Keychain. Pairing with a hardware key comes with the iPhone app.

The secret also stops the CI user, because that user cannot read it. So the last sentence of section 5.8 stays true.

PLAN section 5.9, replace "Tests run against three hosts from week 1: the laptop, the home Mac, and a Linux VM.":

> From week 2 the engine also builds for Linux, and one terminal test runs in a Linux VM on the laptop. The full test set for three hosts starts with v0.5, when files enter the protocol.

ARCHITECTURE section 4.2, decision: the Rust types are the schema source until the iPhone app. typeshare generates the Swift types. Golden JSON files test both sides. Protocol Buffers and `buf breaking` start before the first client that cannot update together with the engine.

### 2. BLOCKER. v1 lands after Conductor starts to wind down, and v0.5 cannot replace it yet

**Where:** PLAN.md section 4 (line 72) and section 7 (line 127). ARCHITECTURE.md has no text on notifications or on Claude Code hooks.

**What is wrong:** The plan's own v1 date is inside "early 2027". The plan then names v0.5 as the safety net. But v0.5 is 20 `claude` screens in terminal tabs with no signal of which one needs the owner. It also has no image paste, no account switch and no phone. Each of these is cheap on the terminal path, and the plan holds all of them until v1.

**Evidence:**
- Conductor, read today: "Local Conductor will continue to receive new models and critical bug fixes until early 2027." "It will start winding down in early 2027."
- PLAN line 127: "v1 at about week 14 to 16, so February 2027. Conductor's local app should still work then." From 16 Nov, week 14 ends on 19 Feb and week 16 on 5 Mar 2027.
- PLAN line 127: "If it stops sooner, v0.5 already lets you work".
- PLAN line 47: "about 20 tasks in parallel". Research 08 marks agent state, unread and the macOS notification as Must, with the reason "20 in progress at the same time".
- Research 01 section 2.10 item 9 says how to get state from a terminal agent: "Use hooks and structured events, not screen scraping." Research 02 section 2.3 lists the documented hooks and the status line data.
- Account switch: on 6 Nov the owner wrote "HAVE to make new convo and copy transcript this is annoying". Research 08 section 5 item 3 gives the command: `CLAUDE_CONFIG_DIR=~/.claude-b claude --resume <id>`. In a terminal tab it needs no chat screen.
- Images: research 08 says "59 images, 138 draft folders, mockups are daily work". A paste into a `claude` screen on the home Mac reads the home Mac clipboard, not the laptop clipboard. This is my reading and I did not test it.
- Phone: research 01 section 2.6 calls Remote Control "a free phone path for v1". I confirmed today that `claude --remote-control` connects an interactive session to the Claude iPhone app. PLAN.md does not mention it.
- The terminal path is also the safe path. Research 07 table 3.1 rates it "Lowest" for exposure to rule changes. Research 01 section 2.8 reports that the JSON path can use about 1.8 times more of the 5-hour window (an open issue, not confirmed).

**Fix:** Make v0.5 the version that replaces Conductor. Replace PLAN line 72 with:

> | **v0.5** Work without Conductor | Create a workspace (one worktree, one branch). See all workspaces in a sidebar by status. Each row shows if its agent works, waits for you or is done, and the Mac notifies you. Paste an image into a Home Mac terminal. Reopen a chat on your other account with one click. See the files and read the diff. Use the Claude iPhone app for the same chats. | You do 10 real tasks in one day with `claude` in terminals, and you do not open Conductor that day. |

Replace the last three sentences of PLAN line 127 with:

> Conductor says that its local app "will start winding down in early 2027". v1 can arrive after that. So v0.5 is the version that must replace Conductor, and I build it for that job.

How: the engine writes a hooks block and a status line command into the settings of each account folder. A hook call becomes an engine event. My estimate is 1 to 2 days for each of the 5 additions. The Codex equivalent (its `notify` setting) is not verified.

### 3. MAJOR. The order is wrong for one person: tests first, product later

**Where:** PLAN.md section 7. ARCHITECTURE.md section 16.

**What is wrong:** Phase 1 builds 8 to 10 throwaway programs before any product code. Tests 2, 3 and 6 are v0 itself in three pieces. Tests 4, 5, 7, 8, 9 and 10 do not change v0. Also, no document says what each step builds. ARCHITECTURE.md never uses the labels v0 or v0.5.

**Evidence:**
- ARCHITECTURE section 16 rows 2, 3 and 6 are the carrier, the terminal stream and the home Mac service. Their sum is the v0 engine.
- PLAN line 114: "If one fails, the design changes before any real code exists." A failure of test 5 or 7 changes one feature or one pane. PLAN lines 134 and 136 already name both fallbacks.
- PLAN line 134 puts the chat list test (3 days) in week 1. Tests 1, 2 and 3 are also first (5.5 days). Week 1 then holds 8.5 days of work.
- PLAN line 161: the home Mac "was not reachable today". A thin product in week 1 finds host problems 3 weeks sooner.
- Research 08 section 5 item 1 names the same first step: "v0 spike: the host engine, the client, two terminals (one Local, one Home Mac)."
- One test is missing from the 8: does SwiftTerm draw the `claude` and `codex` screens correctly? Research 03 section 5 has it as prototype 2. The owner will work in these screens for months.

**Fix:** Replace "Phase 1" and "Then" in PLAN section 7 with this text. Annex B has the week table.

> **Weeks 1 to 3: v0.** I build the thin product end to end first: engine, app, one Home Mac terminal, one Local terminal. Then I harden it until the 1-hour test passes.
>
> **Weeks 3 to 7: v0.5.** Workspaces, agent state, notifications and the diff. In the same weeks, agents run the 5 tests that decide the chat design. They are: Claude stream, Codex stream, chat list speed, account switch and session move.
>
> **End of v0.5:** you decide the chat plan with the test results in hand.

Also add one table to ARCHITECTURE.md: each component, and the step that first needs it. Annex A is a start.

### 4. MAJOR. The time estimates are too early, and they state no capacity

**Where:** PLAN.md lines 28, 110, 127 and 162.

**What is wrong:** The estimate does not say how many hours a week the owner gives. It has no time for the look, for the move of 52 workspaces, or for vendor updates. Its own test list does not fit its own phase. Compared with real products, the v1 period is short.

**Evidence:**
- 13 days of tests in a 10-day phase (finding 1).
- The plan's v0 has 2 weeks after the tests. Five of its parts are in the "not proven" list of ARCHITECTURE section 17 (items 1, 8, 9, 10, 11).
- Size of the chat work. Paseo needs 7,198 lines for Claude and 8,065 for Codex, with the SDK doing part of the Claude work. I counted both files today. Orca has about 88,000 lines in `native-chat` (research 01 section 2.2).
- Size in Rust. The Claude executor of vibe-kanban is about 4,100 lines in four files, for a simpler screen. I counted it today.
- Research 08 has 35 Musts and 33 Shoulds for v1. About 9 Musts are done at v0.5. The plan gives 7 to 9 weeks for the other 26, and two native chats are among them.
- My size estimate for v1 is 60,000 to 80,000 lines: 25,000 to 35,000 in the engine and 33,000 to 45,000 in the app. That is about 12 to 15 percent of Paseo (510,000 lines). In 15 weeks it means about 900 finished lines each working day. Agents can write that much. One person cannot check that much on two machines.
- Claude Code ships about 5 releases a week and Codex shipped 10 stable releases in 5 weeks (research 02 section 2.9). Each one can cost a test run.
- Weeks 6 and 7 are 21 Dec to 1 Jan.

**My estimate** (one person, full time, with agents):

| Step | Plan | Plan as written, my estimate | With findings 1 to 5 applied |
|---|---|---|---|
| v0 | week 4 | week 6 (25 Dec) | week 2 to 3 |
| v0.5 | week 7 | week 10 (22 Jan) | week 6 to 7, with the additions of finding 2 |
| First native chat, one agent | not a step | not a step | week 14 to 16 |
| v1 | week 14 to 16 | week 22 to 28 (16 Apr to 28 May) | week 20 to 24 |

**The 3 items most likely to break the schedule:**
1. The native chat for two agents. It needs two adapters on interfaces that the vendors change each week. It also needs a streaming chat list and about 12 chat Musts.
2. The home Mac as a host that nobody has inspected. Disk, logins, lid, power, FileVault, permission prompts with no person at the screen, and NordVPN are all open. v0 depends on it from day 1.
3. The finish line with no list. "You do not open Conductor for one week" has no feature list. The look and the move of 52 workspaces have no time.

If finding 1 is rejected, the unproven v0 parts (Keeper, pairing, WebSocket on a Unix socket) become item 2.

**Fix:** Replace the first sentence of PLAN line 28 with:

> My estimate, not measured, for full-time work: v0 in week 2 to 3 and work without Conductor (v0.5) in week 6 to 7. The first native chat comes in week 14 to 16, and v1 in week 20 to 24. If you give this half of your time, double the weeks.

### 5. MAJOR. Two native chats for one date, on a wrong reading of the data

**Where:** PLAN.md line 43 and line 73. ARCHITECTURE.md sections 6.2 and 6.3.

**What is wrong:** PLAN line 43 says "The lead changes each month, so both agents are equal in the product." The data shows something else. The owner uses one agent at a time, almost fully, and he changed twice in 6 months. v1 then promises a native chat for both agents on the same date, which doubles the largest risk.

**Evidence:**
- Research 08 section 2.2, visible chats each month, Claude / Codex: "Jun 216 / 131, Jul 145 / 178, Aug 32 / 258, Sep 56 / 303, Oct 268 / 7, Nov 35 / 1".
- August and September: Codex 561, Claude 88. Since 1 October: Claude 303, Codex 8.
- The two adapters are about the same size in Paseo (7,198 and 8,065 lines).

**Fix:** Replace the second sentence of PLAN line 43 with:

> You moved almost fully to Codex in July and back to Claude in October. So you use one agent at a time, and the agent changes.

Replace the first sentence of the v1 row (line 73) with:

> Chat with your main agent in a native chat screen, with several chat tabs. The other agent runs in a terminal tab until v1.1.

Add one decision for the owner: which agent gets the native chat first. My default is Claude, because of the last 6 weeks.

### 6. MAJOR. v1 misses Musts from research 08, and holds work that his data does not justify

**Where:** PLAN.md section 4. ARCHITECTURE.md sections 3.4, 3.5, 6.6, 7, 9, 10 and 13.

**Musts that are in neither document.** A search of both files found no hit for "effort", "draft", "dictat", "title", "hook", "skills", "MCP" or "plugin". The only "queue" hit is about reconnects.
1. Automatic names for the folder, the chat title and the branch. Research 08: "He named 40 of 1,262 by hand".
2. The effort picker and the default effort. His defaults are `max` and `xhigh`. PLAN line 73 has no model picker either.
3. Composer: a draft for each chat, and a queue while the agent works.
4. Dictation. He dictates most of his input with an outside tool. The composer and the terminal need one acceptance test: the tool can insert text.
5. The notification and the unread mark. PLAN line 73 promises the notification. ARCHITECTURE.md has no design for it.
6. History that loads the newest part first. Research 08: "A session has 443 messages on average".
7. His agent setup on the host: skills, plugins, MCP servers, global instructions and memory. ARCHITECTURE section 3.4 gives each account a new folder. A new folder has none of this. Research 08 section 3.4 step 3 says to copy it and to link account b to account a. ARCHITECTURE sections 7 and 13 do not.
8. The same gap hits the move. Old sessions live in `~/.claude/projects` under path names. New chats use the new account folders. No text says which folder a moved workspace uses.

**One contradiction.** PLAN line 76 leaves out a full editor because 'An "Open in Cursor" button covers deep edits'. PLAN line 56 puts "Open in Cursor" under "Later", and no step contains it. Research 08 marks it UNVERIFIED for a host path. My search today found no official Cursor command that opens an SSH folder. Line 76 also gives "your data shows zero use" as the reason. The data cannot show that, because Conductor has no full editor.

**Work with no data behind it:**
- A snapshot commit after each agent turn (ARCHITECTURE 3.5). Research 08 marks checkpoints as Could, with "No count available".
- Terminal bytes kept "Always", with monthly archives (ARCHITECTURE 3.5). Research 04 risk 10 says a cap "is an owner decision". The laptop disk is at 80 percent. The home Mac disk is unknown.
- An audit log kept "Always" for one user (ARCHITECTURE 3.5 and 10).
- Two slots, a signature check and a promotion step for agent versions (ARCHITECTURE 6.6). For one user, one pinned path and `DISABLE_AUTOUPDATER=1` do the job.
- The GRDB cache (ARCHITECTURE 9). Section 3.5 itself says "A full snapshot is small".

**Fix:** Add to the v1 row: "Pick the model and the effort. Queue a message while the agent works. New workspaces and chats get a name. Your skills, plugins and MCP servers work as today."

Replace the last sentence of PLAN line 76 with:

> v1 also has no full code editor. An "Open in Cursor" button will cover deep edits, and I test that button during v0.5.

Move the 5 items with no data to "after v1" in ARCHITECTURE.md. Ask the owner about terminal history (finding 9).

### 7. MAJOR. Decision 1 is right, but the owner cannot judge it as written

**Where:** PLAN.md section 5.1 and section 9 row 1.

**What is wrong:** The row asks a founder to choose between two languages on systems merits. Section 5.1 names the cost as "two languages" and "One schema file". The real costs for him are different, and the text does not say them. Annex E has the strongest case for each option.

**Verdict:** Keep Rust for the engine and Swift for the app.
- The host must later be a Linux VM or a cloud endpoint. With a Swift engine, he pays for two engines.
- The hard parts are descriptors, process groups and restart in place. Rust does them directly, and the Codex CLI proves the same parts.
- Agents write the code, so the usual cost of a second language is small. His real cost: he cannot read the engine, and Rust builds are slower.
- The main gain of TypeScript is the official SDK. Paseo still needs 7,198 lines with it, and research 07 table 3.1 rates the SDK with a subscription login "UNCLEAR" for a product.

**Fix:** Replace the last two sentences of PLAN section 5.1 with:

> The cost for you: the engine is in a language that you do not read, and its builds are slower. Agents write and review it. One command generates the message types for the app from the engine code.

Replace decision row 1 with:

> | 1 | Do you need to read the engine code yourself? If yes, the engine is TypeScript: your web code uses it, and it also runs on Linux. If no, Rust is the better engine. | No, Rust |

Add to PLAN section 8, row 1, a second fallback before the terminal: a small helper with the official SDK behind the same adapter. Research 07 section 3.1 sets the condition: only if the direct path stops and Anthropic confirms the SDK path.

### 8. MAJOR. The plan does not use the free parts that remove the most work

**Where:** PLAN.md sections 3, 4 and 5. ARCHITECTURE.md section 4.8.

**What is wrong:** Principle 4 says "proven parts where you do not see them". The plan applies it to libraries only. Three vendor features and one old tool remove more work than any library, and the plan uses none. Annex F has the full table with costs.

**Evidence:**
- Research 01 section 2.6 on Remote Control: "This is a free phone path for v1". I read the vendor page today (Annex G). Neither PLAN.md nor ARCHITECTURE.md mentions it.
- Research 02 section 2.3 lists the hooks and the status line data as documented interfaces. A search of both documents finds no "hook".
- The owner works from his phone, and PLAN section 4 puts the iPhone app under "Later" with no date.
- The home Mac was not checked (PLAN line 161). A plain SSH session checks it with no code.

**Fix, in order of work removed:**
1. Take Remote Control and the Claude iPhone app as the phone until the iPhone app exists. Cost: no code. While a session is connected, Anthropic stores its transcript.
2. Take Claude Code hooks and the status line data for state, notifications and usage in v0.5. Cost: 1 to 2 days each.
3. Take plain SSH and tmux to the home Mac this week, before any code. It finds login, Keychain and network problems early. Do not build v0 on tmux.
4. Test "Open in Cursor" over SSH for 30 minutes. If it works, the native diff can come after agent state in v0.5.
5. Do not take the AHP Swift client. Keep the one planned try, and run it before the chat protocol freezes.

### 9. MAJOR. Decisions for the owner: 7 are missing, 2 are not real

**Where:** PLAN.md section 9.

**Missing, each must be decided before work starts:**
1. Time. How many hours a week does he give, and which work on his other product waits? Every date depends on this.
2. The first native chat: Claude or Codex (finding 5).
3. One larger Claude plan in place of the account switch. Research 07 section 2.1 d item 6 says: "Consider 1 Ultra plan in place of several Max plans." It calls this "the vendor's own answer". If he takes it, the switch feature and test 5 leave v1.
4. The end of `claude-lb auto`. ARCHITECTURE section 7 says "Not built: ... automatic choice of the account with the most room". He uses this today for each new chat. Research 07 rates it "Medium", lower than the automatic switch. Row 2 does not mention it.
5. Terminal history: keep all of it for ever, or keep the last part of each terminal and drop it at archive.
6. Hands at the home Mac. Section 12 of ARCHITECTURE.md needs a display or a dummy plug there, and manual steps after each reboot. Is a person there, or must every step work through Screen Sharing?
7. Remote Control as the phone path, with transcripts on Anthropic servers while connected. Yes or no.

**Not real decisions:**
- Row 5, the name. The default is "Keep it as a working name". No answer changes any work. Move it to a note.
- Row 1, the language, as written (finding 7).

Row 2 is real only if the owner may answer "build the automatic switch at my risk". Section 6 already says "I do not build it." Say which one is true.

**Fix:** Add the 7 missing decisions as rows, each with a default. Delete row 5. Replace row 1 with the text of finding 7.

### 10. MAJOR. Phase 0 misses the step that is sure to save the old chats, and it has no home Mac work

**Where:** PLAN.md section 7 (line 112) and section 9 (lines 151 to 155).

**What is wrong and evidence:**
- PLAN line 154 says to export and adds: "Its database is the only copy of your Claude chats older than 11 Oct." Research 08 section 3.4 step 0 item 3 has the sure step: "Quit Conductor. Copy `conductor.db`, `conductor.db-wal` and `conductor.db-shm` to a backup folder." PLAN.md leaves it out. Research 08 section 4 says that the format of the export is unknown.
- The date. 13 Nov is the day that cloud workspaces become read-only. The local database does not change that day. The step with a real date is research 08 step 0 item 2: check the two cloud organizations for workspaces. PLAN.md leaves it out.
- The home Mac. ARCHITECTURE section 12 lists 6 setup steps. No phase in PLAN.md contains them. PLAN line 161 says its "disk, tools and logins are not checked".
- Decision 3 moves the project to a new repository. Git is broken in every workspace until the code folder is back. So the order matters.

**Fix:** Replace the three urgent items with these five, in this order:

> 1. **Your code folder.** iCloud moved `~/Documents/Code` at 02:17 today, and git is broken in every Conductor workspace. Tell me "move it back" and I do it.
> 2. **Your old chats.** Quit Conductor, and I copy its database (8.8 GB) to a backup folder. It is the only copy of your Claude chats older than 11 Oct.
> 3. **Conductor Cloud, before 13 Nov.** Open your two cloud organizations. If a workspace is there, right-click it and choose "Transfer to local". Then use Settings, Account, Export data.
> 4. **Stop the 30-day cleanup.** Claude Code deletes chat files after 30 days. I raise `cleanupPeriodDays` when you agree.
> 5. **The home Mac.** Start Tailscale and disconnect NordVPN for one hour. I then check its disk, tools, logins, iCloud setting and power settings.

### 11. MAJOR. PLAN.md puts the owner's urgent actions last

**Where:** PLAN.md lines 9 to 28 (Summary) and lines 151 to 155.

**What is wrong:** The owner reads on a phone and wants the answer first. The only items that need him today are on the last screen. One of them has a date 3 days from now. The Summary does not mention them. Line 112 sends him from section 7 to section 9.

**Fix:** Move the five items of finding 10 to the top, directly under the title, with this heading:

> **Today, before the plan: 5 actions that protect your work**

Keep only the decision table in section 9.

**Does PLAN.md give him "a full research and architectural plan"?** The package does: 2,741 words of plan, 6,583 words of design and 8 reports. PLAN.md alone is a good decision memo. Four gaps for this reader:
- The order (this finding).
- His cost is not stated: hours a week (finding 4) and money. Say "no new paid service" if that is true.
- The links to ARCHITECTURE.md and to research/ are file links in a folder that is not committed. Check that they open on his phone.
- The plan shows no screen of the product, and gives no date for the first one. Goal 5 is "Every pixel is yours". ARCHITECTURE section 9 promises "2 to 4 real variants" at the first app milestone. No step and no estimate contains them.

### 12. MINOR. About 20 terms have no short explanation

**Where and fix** (add the words in brackets, or delete the term):

| Line | Term | Words to add |
|---|---|---|
| 9, 72 | worktrees | (one code folder for each task) |
| 17 | host | (the machine that runs the engine) |
| 17 | cloud sandbox | (a rented Linux machine that sleeps) |
| 21 | One binary | (one program file) |
| 22 | AppKit | (Apple's older, faster Mac toolkit) |
| 23 | Unix socket | (a private channel inside one Mac) |
| 25 | SwiftTerm | (an open-source terminal view) |
| 25 | byte log | (a file with all output) |
| 80 | static binary, PTY, file watcher, schema file | Four terms in one paragraph. Cut to: "Rust has ready parts for terminals, file changes and Linux. Swift lacks them on Linux." |
| 82 | raw binary frames | (unchanged bytes, not text) |
| 86 | JSON stream | (the text format for apps) |
| 86 | `codex app-server` | (Codex's mode for other apps) |
| 88 | private reasoning | (the model's hidden thinking notes) |
| 94 | Secure Enclave | (the Mac's key chip) |
| 94 | CI user | (the other account on that Mac) |
| 94 | tailnet | (your private Tailscale network) |
| 94, 119 | local socket | (a private channel inside one Mac) |
| 96 | host seam | (the line where hosts swap) |
| 135 | FileVault | (disk encryption) |
| 136 | compact the chat | (shorten its history) |
| 138 | pins, promotes | (stays on one tested version) |

The test table (lines 116 to 125) is written for an engineer. The owner cannot judge "Pass when" cells such as "`yes` stops on Ctrl-C in under 150 ms". Keep one plain line for each test in PLAN.md and leave the table in ARCHITECTURE.md.

**Decisions that the text makes for him with no row in section 9:**
- Line 76: no full code editor in v1.
- Line 103: the usage view of `claude-lb` goes away. Research 08 section 2.5 lists what the new view cannot show: "no weekly limit per model, no data for an idle account".
- Line 65: "Nothing is deleted" (finding 9 item 5).
- Line 90: the fixed folder needs one `sudo` command on the home Mac (ARCHITECTURE 3.4).

### 13. MINOR. Writing rules: 3 long sentences, 6 passive forms, 3 idioms

I checked all 163 lines with a script and then by hand. There is no em dash, no en dash, no semicolon and no contraction.

**More than 25 words:**
- Line 47 (31 words): "So the product is one fast loop that you do ten times a day, with about 20 tasks in parallel: create a workspace, chat, read the diff, open the PR, archive."
- Line 76 (29 words): "What v1 leaves out, because your data shows zero use: setup and run scripts, custom actions, cloud workspaces, organizations, Linear, notes, pins, linked folders, and a full code editor."
- Line 88 (28 words): "Two costs are real: the first message on the new account is slow and uses much of its 5-hour window, and some models lose their earlier private reasoning."

**Passive voice:**
- Line 17: "so the swap is proven, not only promised". Write: "so a test proves the swap".
- Line 65: "Nothing is deleted". Write: "The engine deletes nothing".
- Line 94: "Security is not left for later." Write: "Security starts in v0."
- Line 105: "This plan was written in a Conductor workspace." Write: "I wrote this plan in a Conductor workspace."
- Line 149: '"Bastion" is not checked for trademarks.' Write: "I did not check the name for trademarks."
- Line 161: "Its disk, tools and logins are not checked." Write: "I did not check its disk, tools and logins."

**Idioms:**
- Lines 28 and 73: "daily driver". Write: "the tool that you use each day".
- Line 153: "Say the word and I move it back." Write: 'Tell me "move it back".'
- Line 112: "the steps that need your word". Write: "the steps that need your approval".

### 14. MINOR. The risk table misses 4 risks

**Where:** PLAN.md section 8.

**Fix:** Add these 4 rows.

| Risk to add | What to do about it |
|---|---|
| The home Mac or the link to it is down. You then have no agents at all. | "Local" runs the same engine. Say in ARCHITECTURE section 3.1 that Local can hold workspaces and agents too. |
| Conductor's local app winds down before v1. | v0.5 is built to replace it (finding 2). |
| The home Mac disk fills. Worktrees, build folders and terminal history all grow. | Check the disk in Phase 0. Cap terminal history. The engine refuses a new workspace under 20 GB free. |
| You have less time than the estimate assumes. | State the hours a week (finding 9 item 1). Review the dates at the end of v0. |

Evidence for row 1: ARCHITECTURE section 3.1 says that the local role "runs on the laptop for "Local" terminals". Research 04 section 2.12 says "It has no agents in v1." PLAN principle 2 says that Local is "a host like the others".

### 15. MINOR. The diagram marks all of v1 as "FIRST"

**Where:** `diagram/architecture.png`, used at PLAN.md line 30.

**What is wrong:** PLAN line 11 says "The first goal (v0) is small on purpose". The diagram puts the label "FIRST" on Chat, Changes, Agents, Event log and Keeper. A reader who looks only at the picture sees a large first step. The picture is also 3200 by 1700 pixels and landscape. Its small text needs zoom on a phone.

**Fix:** Use three marks: "v0" on Terminals, Local and Home Mac. "v0.5" on Workspaces, Files and git. "v1" on Chat and Agents. Remove the Keeper box if finding 1 is accepted. Make a portrait version.

## Annex A. Every item in or before v0, with a verdict (question 1)

| # | Item | Where | Verdict | Why |
|---|---|---|---|---|
| 1 | Data protection, new repository outside Conductor | PLAN 7, 9 | Needed | Not part of the build. Do it first. |
| 2 | Home Mac setup (iCloud, Tailscale, power, logins) | ARCH 12 | Needed, and missing from the plan's phases | v0 runs there from day 1. |
| 3 | Test 1, Keeper | PLAN 7 | Can wait | Two engines (stable and test) cover the builder's need. |
| 4 | Test 2, carrier on Tailscale and on a local socket | PLAN 7 | Needed, as product code | It is v0. Keep the NordVPN check, half a day. |
| 5 | Test 3, terminal stream with reconnect | PLAN 7 | Needed, as product code | It is v0. "Two viewers of different sizes" can wait for a second client. |
| 6 | Test 6, service on the home Mac | PLAN 7 | Needed, on day 1 | It decides if `claude` logs in on the host. |
| 7 | Tests 4, 7, 9, 10: Claude stream, chat list, Codex stream, sync | PLAN 7, ARCH 16 | Can wait | They decide the chat design. Run them beside v0.5. |
| 8 | Test 5, account switch | PLAN 7 | Can wait for the chat form | Run the terminal form in v0.5. It is one command. |
| 9 | Test 8, session move to a Linux VM | PLAN 7 | Can wait until day 1 of v0.5 | It fixes the disk layout. Half a day. |
| 10 | Rust engine, one binary, host and local roles | ARCH 3.1 | Needed | The core. |
| 11 | Local engine as its own background service | ARCH 3.1 | Can wait | In v0 the app starts it as a child process. |
| 12 | WebSocket, 16-byte frame header, version in the handshake | ARCH 4 | Needed | Small, and hard to change later. |
| 13 | Protocol Buffers, `buf`, two JSON mappers | ARCH 4.2 | Can wait until the iPhone app | v0 has about 10 message shapes. Use typeshare. |
| 14 | Fixture replay of every released client and engine | ARCH 4.7 | Can wait until the iPhone app | Today one person updates both sides together. |
| 15 | Secure Enclave pairing, host key pin, device approval, revoke | ARCH 10 | Can wait until the iPhone app | Tailscale identity plus one secret is enough for one user. |
| 16 | `Origin` and `Host` header checks | ARCH 10 | Needed | A few lines. |
| 17 | Audit log | ARCH 10 | Never, unless other people use it | One user. |
| 18 | Screen snapshot from a headless emulator | ARCH 5 | Needed | The 1-hour test depends on it. |
| 19 | Byte log on disk | ARCH 5 | Needed, as one plain file for each terminal | Compression can wait. |
| 20 | Monthly archives of terminal bytes | ARCH 3.5 | Never, unless the owner asks | Cap the history (finding 9). |
| 21 | Flow control and size owner for several viewers | ARCH 5 | Can wait for a second client | v0 has one viewer. Keep one bounded queue. |
| 22 | Dropped stale keys, cleaned replay, 5 ms grouping | ARCH 5 | Needed | Small, and each one prevents a known bug. |
| 23 | The Keeper | ARCH 3.2 | Can wait | Research 04 puts it after restart in place. |
| 24 | LaunchAgent, fixed path, same signature, deploy script | ARCH 3.3 | Needed | Login, permissions and daily updates depend on them. |
| 25 | Notarization and Sparkle | ARCH 2 | Can wait until another person runs it | He builds from source. |
| 26 | Power assertion, lower priority, build semaphore | ARCH 3.3 | Can wait | Power settings cover sleep. Measure the CI effect first. |
| 27 | SQLite on the host | ARCH 3.5 | Can wait until v0.5 | v0 state is a list of terminals. |
| 28 | Journal of 50,000 host events | ARCH 3.5 | Can wait | Send a snapshot at each reconnect until a measure shows a need. |
| 29 | GRDB cache in the app | ARCH 9 | Can wait until the iPhone app | Nothing to cache in v0. |
| 30 | Agent version slots, signature check, promotion | ARCH 6.6 | Not in v0. Simple pin in v1. Pipeline: never for one user | In v0 he types `claude` in a terminal. |
| 31 | Linux build and one terminal test in a VM | ARCH 11 | Needed, half a day in week 2 | Cheap proof for the hard requirement. |
| 32 | Full test suite on three hosts, leak test, lint rules | ARCH 11, 14 | Can wait until v0.5 | v0 has no files or paths in the protocol. |
| 33 | x86_64 Linux build | ARCH 2 | Can wait | No x86 host exists yet. |
| 34 | Capability probes ("has Xcode") | ARCH 11 | Can wait until a second host type | One host type today. |
| 35 | SwiftTerm behind `TerminalSurface` | ARCH 5 | Needed | The second backend can wait. |
| 36 | 2 to 4 real variants of the look | ARCH 9 | Decide: it has no time in any estimate | Give it a fixed time at the start of v0.5. |
| 37 | Fixture launch mode and agent screenshots | ARCH 9 | Needed | Agents check their UI work with it. |
| 38 | The 8 tests before any product code | PLAN 7 | Wrong order | See finding 3. |

One v0 Must of research 08 is not in the plan: "Open an existing repository or worktree folder on the host". Say where a Home Mac terminal starts in v0.

## Annex B. The order I would use, week by week (question 2)

Week 1 starts on 16 Nov. "Beside it" means work for separate agents that does not block the product.

| Week | Product | Beside it | Exit |
|---|---|---|---|
| 0 (to 13 Nov) | No code. The 5 actions of finding 10. New repository. Use the home Mac through SSH and tmux for one real task. | NordVPN routes, half a day. | The home Mac state is known. One `claude` task ran there. |
| 1 | Thin product end to end: engine with one PTY and a WebSocket, LaunchAgent, deploy script, app window with one SwiftTerm tab. Local through the same engine. | SwiftTerm draws `claude` and `codex` correctly, with Shift+Enter, paste and dictation. 1 day. | `claude` runs in a Home Mac tab and in a Local tab. |
| 2 | v0: several tabs with the target shown, byte log, screen snapshot, resize, secret plus Tailscale check, tabs return after an app restart. Linux build and one VM test. | Restart in place, 2 days with a fixed limit. | The v0 test of finding 1 passes. The owner uses it each day. |
| 3 | v0.5 part 1: repositories, workspaces as worktrees, `.env*` copy, sidebar by status, archive. | Session move to the VM on day 1. Claude stream test, 2 days. | He creates a workspace and runs `claude` in it. |
| 4 | v0.5 part 2: agent state and notifications from hooks, unread, image paste into a host terminal, "reopen on account B", usage, Remote Control. | Codex stream test, 1 day. Account switch with a long chat, 1 day. | 10 real tasks in one day with no Conductor. |
| 5 | v0.5 part 3: file tree, file preview, diff, PR through `gh` on his click, "Open in Cursor". Move the first real workspaces. | Chat list speed, 3 versions, 3 days. It uses the frames that the stream tests saved. | The v0.5 test of finding 2 passes. |
| 6 | The owner decides the chat plan with 5 test results. Then: adapter for the first agent, numbered chat events, first chat list. | Socket kill test as a product test. One try of the AHP Swift client. | The first chat message shows in the native list. |

This table is the target. The ranges in finding 4 allow one to two weeks of slip.

Agent state comes before the diff on purpose. The diff has free stand-ins (a terminal, Cursor, the PR page). State for 20 parallel agents has none.

Week 6 is 21 to 25 Dec. Plan for less.

## Annex C. Reasons behind my estimate (question 3)

- Plan as written, v0 at week 6: the tests need 13 to 16 days and end in week 3. v0 then needs about 3 weeks, because it holds the items of finding 1.
- Plan as written, v0.5 at week 10: 4 weeks for the database, worktrees, the sidebar, the file tree, the code view and the diff view. Two of the "4 heavy views" are in this step.
- Plan as written, v1 at week 22 to 28: 12 to 18 weeks after v0.5. My split, in weeks:
  - two adapters and the event model: 3 to 4
  - the chat screen and the composer: 4 to 6
  - PR, checks, notifications and unread: 2
  - account switch and usage: 1 to 2
  - the move, the look and the last gaps: 2 to 4
- With the findings applied, v1 is only a little sooner. The gain is elsewhere: he works on the home Mac 3 weeks sooner, and he can leave Conductor about 4 weeks sooner.

## Annex D. Section 4 of PLAN.md against the MoSCoW tables (question 4)

| Topic the task named | Research 08 | In the plan? |
|---|---|---|
| Notifications | Must for v1 | Named in PLAN line 73. No design in ARCHITECTURE.md. Needed in v0.5 (finding 2). |
| Unread state, "Next unread" | Must for v1 | In ARCHITECTURE 4.4 and 9. Not in PLAN.md. Needed in v0.5. |
| Permission prompts | Must for v1 | Yes, PLAN line 73 and ARCHITECTURE 6.1. |
| Attachments | Must for v1 | Images yes. Paste into a host terminal is missing (finding 2). |
| Dictation in the composer | Must for v1 | Missing. One acceptance test is enough. |
| Queue while the agent works | Must for v1 | Missing. |
| Search in files, search of workspaces and chats | Should for v1 | Search in files is in ARCHITECTURE 8. Search of workspaces and chats is missing. It is a Should, so this is acceptable. |
| Model and effort picker | Must for v1 | Model change is in the adapter. The picker and effort are missing. |
| Automatic names | Must for v1 | Missing. |
| Skills, plugins, MCP servers | Must for v1 | Missing for the new account folders (finding 6). |
| Usage view | Should for v1 | In v1. Fine, it is his wish 4. |
| Codex native chat | Must for v1 | In v1 on the same date as Claude (finding 5). |
| HTML preview | Should for v1 | Missing. His other product depends on one HTML file each day. Consider it for v1. |

## Annex E. The strongest case for each language option (question 5)

**Swift everywhere for v0 and v1, port the engine later.**
1. Every step up to v1 runs on macOS only. ARCHITECTURE section 11 says: "Linux engine runs in tests only".
2. One language removes the schema step. The app and the engine share one package of types. Research 03 section 2.7 designed the package for this.
3. One terminal emulator on both ends. SwiftTerm has a headless mode (research 04 section 2.1). The host snapshot and the app view then agree. The plan uses two emulators, and ARCHITECTURE section 17 item 10 lists snapshot quality as not proven.
4. His other app is Swift. The tools, the signing and the habits exist.
5. The protocol is the seam. With fixtures, agents can port the engine when a Linux host has a date.

Its weak points: he pays for the engine twice, about 25,000 to 35,000 lines. swift-subprocess has no PTY API and no file watcher on Linux (research 04 section 2.1). No product in research 04 section 2.0 uses Swift on the host. The port lands at the moment that he wants more hosts.

**TypeScript on Bun.**
1. It is what the field ships. Conductor and Claude Code run on Bun. Paseo, Orca, T3 Code and VS Code run on Node (research 04 section 2.0, research 01 table 3.1).
2. The official Claude SDK is TypeScript, and Anthropic keeps it current. The control protocol that the plan writes by hand has "No protocol document" (research 02 section 2.1.6).
3. Agents write and test TypeScript fastest (research 04 table 3.1). His web backend is TypeScript with written rules.
4. `bun build --compile` gives one Linux file. Bun has a PTY API for macOS and Linux (checked today). The Linux requirement holds from day 1.
5. The xterm headless emulator is the most used snapshot part (VS Code, Paseo, Orca).

Its weak points: `node-pty` does not work under Bun (research 01 section 2.3), so the core depends on a young API. One uncaught error stops every terminal, so a separate terminal process is a must. Paseo needed about 4,500 lines for that. Memory is about 280 MB. The SDK gain is smaller than it looks (finding 7).

**Verdict:** Rust engine, Swift app, with three conditions.
1. Drop Protocol Buffers and `buf` until the iPhone app. Use typeshare.
2. Keep Linux work at "it builds and one test runs" until v1.5. This takes the best point of the Swift case.
3. Name the SDK helper as a fallback for the Claude adapter, with the condition of research 07.

## Annex F. Existing parts: what I would take, and the cost (question 6)

None of these draws a pixel, so "every pixel mine" holds.

| Part | License or type | Work it removes | Cost | Take? |
|---|---|---|---|---|
| Claude Code Remote Control with the Claude iPhone app | Vendor feature | The wait for an iPhone app | No code. Transcript on Anthropic servers while connected. Claude only. One remote session for each `claude` process. | Yes, from v0 |
| Claude Code hooks and status line data | Documented vendor interfaces | State, notifications and usage without a chat adapter | 1 to 2 days each. TUI sessions only. | Yes, in v0.5 |
| The `claude` and `codex` screens in a terminal | Vendor programs | The native chat as a condition for leaving Conductor | The look is the vendor's until v1. | Yes. Treat it as the product until v1, not as a fallback. |
| Plain SSH and tmux to the home Mac | ISC | Nothing in the product. It gives a working home Mac this week. | Start the tmux server from the desktop session, or `claude` finds the Keychain locked (research 01 section 2.8). | Yes, as week 0 |
| tmux as the terminal holder inside the v0 engine | ISC | Keeper, byte log and snapshot in v0 | A second emulator between `claude` and SwiftTerm, tmux scroll and key behavior, one more tool on each host. Research 04 section 2.2 rejects it. | No. Only if restart in place fails. |
| zmx | MIT | The same job as tmux. Its page claims native scrollback. | The GitHub page shows no release today. It needs Zig 0.17 to build. | No. Watch it. |
| Cursor over SSH ("Open in Cursor") | Product | A full editor. It can also stand in for the file tree and diff. | No official command found today. Forum posts report `--folder-uri vscode-remote://ssh-remote+host/path`, with bugs. | Test for 30 minutes |
| `@pierre/diffs` in a web view | Apache-2.0 | The native diff view in v0.5 | A second web pane, against PLAN section 5.7. | Only if v0.5 slips past week 7 |
| AHP Swift client | MIT | The client sync code | No Rust host library on its page. Terminal content is not binary (research 01 section 2.5). | No. Keep the one planned try. |
| Official Claude SDK in a small Node helper | Anthropic Commercial Terms | The hand-written control protocol | Node on each host. Terms "UNCLEAR" for a product (research 07 table 3.1). | Fallback only |
| Paradev `pty-daemon` README | MIT, read only | Design time for the terminal holder | None. | Yes, when the holder is built after v0.5 |

## Annex G. Live checks on 10 Nov 2026

- Conductor dates and the quotes in finding 2: https://www.conductor.build/announcement
- Remote Control: start commands, the Claude mobile app, plans, "the session transcript ... is stored on Anthropic servers": https://code.claude.com/docs/en/remote-control
- Claude Code desktop has SSH sessions, worktrees, a diff view with comments, PR and CI status: https://code.claude.com/docs/en/desktop
- Paseo Claude adapter, 7,198 lines: https://raw.githubusercontent.com/getpaseo/paseo/main/packages/server/src/server/agent/providers/claude/agent.ts
- Paseo Codex adapter, 8,065 lines: https://raw.githubusercontent.com/getpaseo/paseo/main/packages/server/src/server/agent/providers/codex-app-server-agent.ts
- vibe-kanban Claude executor in Rust, 3,284 lines, plus `claude/types.rs` 228, `claude/client.rs` 385 and `claude/protocol.rs` 220: https://raw.githubusercontent.com/BloopAI/vibe-kanban/main/crates/executors/src/executors/claude.rs
- AHP: MIT, a Swift client through SwiftPM, the Rust crates are clients: https://github.com/microsoft/agent-host-protocol
- zmx: MIT, "Session attach/detach for the terminal", macOS and Linux, no release on the page: https://github.com/neurosnap/zmx
- Bun PTY API (`terminal` option of `Bun.spawn`, `Bun.Terminal`) for Linux and macOS: https://bun.com/docs/runtime/child-process
- Cursor and SSH folders. Search results only, I did not open the pages: https://forum.cursor.com/t/remote-workspace-folder-uri-vscode-remote-does-nothing-script-hangs-when-cursor-already-open/153009 and https://forum.cursor.com/t/remote-uri-opens-a-new-window-every-time/166093

I did not verify three points. Each needs a short test in week 0 or 1.
- The Codex `notify` setting.
- The clipboard behavior of `claude` on a remote host.
- A tmux server that a LaunchAgent starts gives `claude` an unlocked Keychain.
