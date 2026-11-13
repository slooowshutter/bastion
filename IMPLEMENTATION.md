# Pitwall: build steps

Date: 11 Nov 2026. Companion to [PLAN.md](PLAN.md) (what and why) and [ARCHITECTURE.md](ARCHITECTURE.md) (how). This file says who builds what, in which order, and what proves each piece. No review agent checked it.

A fast model writes most of the code. It is fast and it follows exact files well. It does not fill gaps well. So every piece of work gets exact files to follow, a test that exists before the code, and a list of the files that it may change.

## 1. Order of truth

When two files disagree, the higher one wins, and the builder stops and reports it.

1. The contracts: `proto/`, `engine/migrations/`, the trait and protocol files, `CONTRACTS.md`.
2. The card of the task, in `tasks/`.
3. ARCHITECTURE.md.
4. PLAN.md.

The research and review reports are background. A builder never reads them as instructions.

## 2. Who does what

| Role | Who | Does |
|---|---|---|
| Lead | The assistant, on Fable 5.2 | Writes the contracts and the cards. Writes the hard parts. Reviews and merges every card. Runs the tests on real machines |
| Builder | OpenCode with DeepSeek V4.1 Flash through the owner's OpenRouter key, one process for each card | Writes the code of one card, in its own worktree. Runs the gate |
| Checker | A sub-agent on Fable 5.2, started by the lead | Reads a hard part that the lead wrote, with the code and the contract only. Nobody else reviews the lead |
| Owner | Marc | Decides. Gives one hour on the home Mac. Tries each part |

**The lead writes these and no builder touches them:** stream resume (section 5.4 of the architecture), the handshake and every security check (section 11), the terminal session (section 6), the Keeper (section 4.2), the agent process driver and the session manager (section 7.2), checkpoints (section 22.4), the account change (section 8), and the wiring of each binary.

**Privacy.** The card text and the code go to DeepSeek. That is fine for this project. A card never holds a secret, a `.env` value, a token, or code from another project.

## 3. How one card moves

1. **Cut.** The lead writes `tasks/<ID>.md` from the template of section 4. The public signatures and the acceptance tests already exist in the repository, and the tests fail.
2. **Start.** The lead runs `scripts/start-card.sh <ID>`. It makes the folder `~/pitwall-build/<ID>`, a clone of the repository on the branch `card/<ID>`, and starts one builder there with the card as its prompt, inside the sandbox. The command of the builder:

   ```
   opencode run --pure --auto -m openrouter/deepseek/deepseek-v4.1-flash:nitro --dir ~/pitwall-build/<ID> "<the card text>" < /dev/null
   ```

   - The model is the owner's choice of 11 Nov (notes, notes 15 and 18): DeepSeek V4.1 Flash through his OpenRouter key, with `:nitro`. Nitro makes OpenRouter pick the provider with the highest speed for each request.
   - OpenCode knows the `:nitro` name only because `opencode.json` at the root of this repository declares it. Without that file the run fails with a server error.
   - `< /dev/null` is required. Without it the run waits for input and never ends. Both points were tested on the laptop on 11 Nov.
   - A second round goes to the same session with `--session <id>`: `scripts/start-card.sh <ID> --again <notes file>`.

   **The sandbox (owner note 22, 11 Nov).** `--auto` lets the builder run any command. So every builder runs inside a macOS `sandbox-exec` profile, `scripts/builder.sb`, through `scripts/sandboxed.sh`. No builder ever starts without it.

   - **Writes:** only the folder of its card and temp folders. The build caches of cargo and SwiftPM are inside the folder of the card. Inside that folder, what controls the builder is read-only: `.git`, `scripts/`, `tasks/`, `opencode.json`, `AGENTS.md`.
   - **Reads that are refused:** `~/.ssh`, `~/Library/Keychains`, `~/.claude`, `~/.claude-b`, `~/.config/gh`, `~/.aws`, `~/Documents`, `~/conductor`, and more of that kind (other logins, browsers, mail, personal folders). The profile has the list.
   - **Network:** only this machine. The model service is reached through `scripts/egress-proxy.py` on loopback, which passes `openrouter.ai` and nothing else.
   - **Signals:** only to processes that the builder started.
   - **Second line:** `opencode.json` denies `git push`, `gh`, `sudo`, `curl`, `wget`, `ssh`, `security` and web fetch. This is a list of patterns. It does not replace the sandbox.
   - **The lead follows the same rule.** The wrapper and the profile run from the lead's repository, never from the folder of a card. The lead runs code of a card (the gate, a test) only with `scripts/card-gate.sh <ID>`, inside the same sandbox, until the card is reviewed and merged. `scripts/check-card.sh` and `scripts/merge-card.sh` run no code of the card, and run git there with hooks off.
   - **What the sandbox does not stop:** a builder can read OpenCode's own key file, because OpenCode runs in the same sandbox. It cannot send it anywhere but to the model service. A builder can reach services that listen on loopback of this Mac. The code and the card text go to DeepSeek, as before.
3. **Build.** The builder writes the code and its own unit tests, and runs `scripts/gate.sh` until it passes.
4. **Check.** The lead runs `scripts/check-card.sh <ID>` (the diff changes only the files that the card allows) and the gate again with `scripts/card-gate.sh <ID>`, inside the sandbox.
5. **Review.** The lead reads the whole diff against the review list of section 6.
6. **Result.** Merge into the integration branch with `scripts/merge-card.sh`, then run the full gate, or send back with numbered notes. After two failed rounds the lead writes the card.
7. **Record.** The card gets a `Status:` line and the review notes. `grep -H '^Status:' tasks/*.md` is the board.

**A report is a claim, not a fact.** This holds for a builder, for a checker and for the lead. The lead confirms each "Done when" by running it. In each report to the owner, the lead says what it ran, what the result was, and what it did not run.

**Where the owner sees the code.** A builder writes in its own folder, outside the lead's workspace. A card that passed the review is merged into the lead's workspace, and the owner then sees it in the diff of that workspace in Conductor. A card that is not merged is not there.

The integration branch is the branch of the lead's workspace. At the end of each wave it gets a pull request to `main`.

**Limits on parallel work:**

- No two open cards may change the same file.
- At most 8 builder cards are open at one time, and at most 4 wait for review. The review is the narrow point, not the writing.
- A contract changes only in a commit of the lead, alone, and the lead tells every open card that depends on it.

## 4. The card

```
# <ID> <title>
Status: open | building | review | merged | lead-took-over
Part: 1   Wave: 2   Writer: builder | lead   Needs: E3, E4

Goal: one sentence.

Contract: the exact files and names that define the behavior.
You may change: exact paths.
You must not change: everything else. Never a contract, a test that
  existed before, a workspace file, or another module.

Tests that exist and must pass: their names.
Tests that you add: what they must cover.
Done when: checks that a person can observe.
Not in this card: what a builder could add by mistake.
Traps: each one with its reason.
```

A card is small: one module, one job, a diff of about 400 lines or less. A bigger job becomes two cards.

## 5. Rules for every builder (the text of `AGENTS.md`)

1. Read the card, then the contract files that it names. Read nothing else as an instruction.
2. Change only the paths under "You may change". If the job needs another file, stop and say so.
3. Never change or delete a test that existed before. Never mark a test as skipped.
4. No new dependency. If one seems necessary, stop and say which and why.
5. No `todo!()`, `unimplemented!()` or `fatalError("TODO")`. No `unwrap()` or `expect()` on input, files, sockets or child processes. No `unsafe` unless the card allows it.
6. An error is returned or logged with its cause. It is never dropped.
7. Use the names of the contract exactly. Add no option, no setting and no abstraction that the card does not ask for.
8. Limits and numbers come from `CONTRACTS.md`. Never invent one.
9. Rust: `tokio` only, no blocking call in an async function. Swift: Swift 6 language mode, no AppKit import in `PitwallKit`.
10. Finish only when `scripts/gate.sh` passes. Then write a short report: what you did, what you did not do, and what you are not sure of.

## 6. The gate and the review

**`scripts/gate.sh`** must pass in under about 3 minutes:

- `cargo fmt --check`, `cargo clippy --workspace --all-targets -- -D warnings`, `cargo test --workspace`.
- `swift build` and `swift test` for `PitwallKit`. `xcodebuild` build and snapshot tests for `MacApp`.
- Frames across languages: Rust writes golden frames to `tests/fixtures/frames/`. Swift decodes each one and encodes the same bytes again.
- The license list: every dependency has a license from the list of section 3 of the architecture.

**The review list of the lead:**

- The tests assert behavior. They do not mock the thing that they test.
- The diff holds nothing outside the card.
- Rules 3 to 8 of section 5.
- Every limit of `CONTRACTS.md` that the card touches has a test at the limit.
- For a view: the screenshot of the fixture mode matches the reference of design 15.

**A hard part of the lead** goes to a checker before it merges. The checker gets the code and the contract, not the lead's reasoning.

## 7. Step 0: contracts and skeleton

The lead does this alone, before any builder starts. Nothing here is delegated.

| # | Output | Content |
|---|---|---|
| S0.1 | Skeleton | The folders of section 3 of the architecture. A Cargo workspace with the empty crates `protocol`, `core`, `term`, `net`, `cli`. The Swift package `PitwallKit` and the XcodeGen file of `MacApp`. Pinned Rust and Swift versions. Install `cargo-zigbuild` and `cargo-deny`, which this laptop does not have |
| S0.2 | `proto/` for part 1 | `hello`, `welcome`, `reject`, ping, subscribe and the three resume answers, the terminal commands and events, the `host` snapshot, the command envelope with its ID and stored result, and the error codes |
| S0.3 | Frame format | The 16-byte terminal header, field by field, and the framing of a message. Golden frames as files |
| S0.4 | `CONTRACTS.md` | The state lists of a terminal and of a connection. The six stream rules of section 5.4 as numbered rules, each with the name of its test. Every limit: 64 KiB, 1 MiB, 32 MiB, 5,000 lines, 5 ms, 2 seconds, 10 seconds. The paths on disk. The error codes |
| S0.5 | Signatures | Rust traits with their doc comments: PTY, byte log, screen model, carrier, terminal registry. Swift protocols: `TerminalSurface`, transport, the reducers. No bodies |
| S0.6 | Acceptance tests | For each builder card of waves 1 to 3, the tests that must pass. They fail now |
| S0.7 | Scripts and rules | `scripts/gate.sh`, `scripts/check-card.sh`, `AGENTS.md` |
| S0.8 | Fixtures | Real byte recordings of `claude`, `codex`, vim and htop. Sample data for the fixture mode of the app |
| S0.9 | Look | Reference screenshots of design 15 from `design/explorer/`, and one sheet of its sizes, colors and fonts, taken from `v15-focus-peek.tsx` |
| S0.10 | Cards | `tasks/<ID>.md` for every card of waves 1 to 3 |

Step 0 is done when a new clone passes `scripts/gate.sh` with every acceptance test marked as expected to fail, and a checker has read the contracts against sections 4 to 6 and 11 of the architecture.

## 8. Step 1: the first wave is also the test of the builders

Two things are not known (PLAN.md section 7): how many DeepSeek builders can run at the same time on the owner's OpenRouter key, and how well this model writes AppKit. Wave 1 answers both, with real cards.

- All 8 cards of wave 1 start at the same time.
- Recorded for each card: time, rate limit errors, rounds until merge.
- **If OpenRouter limits the rate:** fewer builders run at one time.
- **If card A2 (the Focus shell) fails two rounds:** the cards of the app's views go to sub-agents on Fable 5.2, and DeepSeek keeps the engine and `PitwallKit`.

## 9. Part 1: the cards

Part 1 is terminal tabs with a target, on Local and on the home Mac. E is the engine, A is the app, I is integration. A card starts when its "Needs" are merged.

Changed in Step 0: card E5 has the builder card E5a (the mode tracker). Card E13 has the builder card E13a (the deploy script). Card E2 needs E1, because its typed frames call the frame codec. Cards E9, A5 and A6 need only E1 or A1. Card E12 needs E11, which holds the command line of the tool.

**Wave 1.** Needs Step 0 only. All in parallel.

| ID | Card | Writer | Proof |
|---|---|---|---|
| E1 | Frame codec: the terminal header and the message framing, with borrowed slices on the read path | Builder | Golden frames, both directions. 10,000 random frames |
| E2 | Protocol crate: the types from `proto/`, helpers for command IDs and positions | Builder | Every message survives a round trip. An unknown field is kept |
| E3 | PTY: start a shell in its own session and process group, read, write, resize, and the stop sequence (interrupt, terminate, kill after the grace time). A process is its ID plus its start time | Builder | Exit status. `stty size` after a resize. A child of a child dies at stop. macOS and Linux |
| E4 | Byte log: append with an offset, read a range, the daily limit that keeps the start and the end, the gap mark, the epoch and the clean-stop marker | Builder | Offsets are exact after a reopen. A start with no marker makes a new epoch |
| E5 | Screen model: the `vt100` crate with the engine's own mode tracking. Snapshot of 5,000 lines, both screens and the modes. Answers to terminal queries, and their removal from what viewers get | Lead. A builder drafts the mode tracker | For each recording: a snapshot plus the rest equals a straight replay |
| A1 | `PitwallKit` codec: the generated types, the frame codec, positions | Builder | Decodes the Rust golden frames and writes the same bytes |
| A2 | Focus shell: the window, the rail, the middle pane, the icon bar with one drawer, the tab bar, and the fixture mode | Builder | Screenshots match the references. Starts with `--fixture` |
| A3 | Terminal view: `TerminalSurface`, its SwiftTerm version, fed from a recording. Resize, selection, copy | Builder | Screenshot of the vim recording. Shift+Enter and paste |

**Wave 2.**

| ID | Card | Writer | Needs | Proof |
|---|---|---|---|---|
| E6 | Terminal session: joins E3, E4 and E5. Reads at full speed, writes to the log before it sends, groups output in 5 ms windows, epochs, the exit event | Lead | E3 E4 E5 | `yes` stops on Ctrl-C in under 150 ms with a slow viewer. No byte is sent before it is logged |
| E7 | Stream resume: subscribe with a position, attach the live feed first, then answer `current`, `delta` or `reset` | Lead | E1 E2 E6 | For any cut point, the resumed stream equals the straight one |
| E8 | WebSocket carrier and handshake: listener on the tailnet addresses only, build match, ping, the Tailscale identity of the peer, the device token, the `Origin` and `Host` checks, the size limits | Lead | E1 E2 | The reject table. No listener on `0.0.0.0`. A request with `Origin` is refused |
| E9 | Local socket carrier: the same messages on a Unix socket, with the token check | Builder | E1 E2 | The conformance suite of E8 passes on the socket |
| E10 | Terminal registry and commands: open, input, resize, close, list. Stored results for command IDs. One state file | Builder | E2 E6 | A repeated command ID returns the first result. A restart reads the file |
| A4 | Connection actor: one code path for both carriers, positions, resume, ping, the probe at wake, the "catching up" mark | Lead | A1 | A scripted server and 1,000 random cuts: nothing lost, repeated or out of order |
| A5 | Stores and reducers: the `host` snapshot and the terminal list, as pure functions | Builder | A1 | Replay of recorded frames |
| A6 | Input path: keys to bytes, paste, the drop of keys older than 2 seconds with a notice, no resend after a new epoch | Builder | A1 A3 | Tests of the drop and of the epoch rule |

**Wave 3.**

| ID | Card | Writer | Needs | Proof |
|---|---|---|---|---|
| E11 | `pitwalld`: the roles `host` and `local`, settings, logs, and the wiring of E6 to E10 | Lead | Wave 2 | The conformance suite, end to end, on Local |
| E12 | `pitwall` tool: `term attach`, `frames --json`, the first checks of `doctor` | Builder | E11 | `attach` shows a live shell. `frames` prints the golden frames as JSON |
| E13 | Service and deploy: the LaunchAgent file (section 4.3), the fixed path with replace by rename, `deploy-host.sh`, two engines on two ports, the device token made over SSH | Lead. A builder drafts the script | E11 | A dry run on the laptop under a test label |
| E14 | Linux build: `cargo zigbuild`, a static arm64 binary, one terminal test in a Linux VM on the laptop | Builder | E11 | The test passes in the VM |
| A7 | Hosts: the host records, the token in the Keychain, the Local engine as a child process of the app | Builder | A4 E11 | The app starts the Local engine and connects |
| A8 | Terminal tabs: the "+" menu with the targets, the colored dot and machine name on each tab, the "paused" state of a Local tab, scrollback | Builder | A2 A3 A5 | Screenshots in fixture mode |
| A9 | Wiring of the app: tabs to the connection, terminal bytes from the socket straight to the view | Lead | A4 to A8 | A real Local engine, end to end |

**Wave 4: integration.** The lead, with the owner for I2.

| ID | Step | Needs |
|---|---|---|
| I1 | Local, end to end: real `claude` and `codex` in a tab draw correctly, Shift+Enter, paste, the owner's dictation tool (tests 1 and 3 of section 16) | Wave 3 |
| I2 | The home Mac: the inspection of section 13, the install, the logins | One hour of the owner, Tailscale on |
| I3 | Drills: lid closed for 1 hour during a build, a reboot of the host, the two NordVPN routes, the key-to-echo delay (tests 2, 3 and 4) | I2 |
| I4 | Report to the owner: the real time, the tokens, the share of builder cards that merged at the first round, what the lead wrote again | I3 |

**Part 1 is done when** the owner closes the laptop for 1 hour during a build on the home Mac, opens it, sees the correct screen, and scrolls back through that hour (PLAN.md section 4).

## 10. Tests beside part 1

They decide the design of parts 2 and 3. None blocks part 1. The numbers are those of section 16 of the architecture.

| ID | Test | Writer | Cost to the owner |
|---|---|---|---|
| D1 | The Claude stream (test 9): a harness that runs the real `claude` in stream mode and records every frame. The records become the fixtures of part 3 | A builder writes the harness. The lead runs it | A little usage of one account |
| D2 | Chat list speed (test 12): the three versions of `research/03-client-stack.md`, on a chat of 5,000 messages | Three builders, one version each | None |
| D3 | Account change on a long chat (test 10) | Lead | About 100,000 tokens of context, read one time on each of two accounts |
| D4 | The limit probe (test 14) | Lead | None, if the test confirms it |
| D5 | The Keeper under a LaunchAgent (first half of test 5) | Lead | None |

## 11. Part 2: projects, workspaces and organizations

Cut into cards at the end of part 1, because the numbers of part 1 can change a contract. The order is fixed.

| # | Step | Writer |
|---|---|---|
| P2.0 | Contracts: the messages for projects, workspaces, organizations, GitHub logins, folder tokens and the `git:` stream. The first SQLite migration. The workspace states and the four `PITWALL_` variables. The acceptance tests | Lead |
| P2.1 | The Keeper: put, take, drop, list. Its own LaunchAgent job. The adoption order. Test 5 | Lead, then a checker |
| P2.2 | The SQLite store: hosts, projects, workspaces, chats, terminals. WAL mode, the bundled SQLite, the intent record | Builder |
| P2.3 | Terminals move from the state file to the store, and are adopted through the Keeper | Lead |
| P2.4 | Add a project: open with folder tokens, clone, create. A project with no git (section 22.1) | Three builders |
| P2.5 | Create a workspace (section 22.2). One card for each step: the list of 250 cities and the name picker, the copy list, the shared links and the exclude file, `.context`, the port blocks, the Setup terminal. The lead writes the order of the steps and the intents | Builders, then the lead |
| P2.6 | GitHub logins and organizations (section 22.7), and the order of the accounts | Builder. The lead reviews every environment variable |
| P2.7 | The Local engine as its own background service | Lead |
| P2.8 | The app, one card for each view: the rail and the full list by status and organization, the three "add a project" sheets with the folder picker of the host, the workspace header with its chip, the project settings, the organization settings | Builders |
| P2.9 | Tests: workspace create (test 16), the leak test, the full set on Local, the home Mac and the Linux VM, and the check for orphans at start | Lead |

**Part 2 is done when** the owner adds a project in each of the three ways on the home Mac and makes three workspaces at the same time. Each one has its files, its links, its own port and a finished setup. A restart of the engine stops no terminal.

## 12. Part 3: the chat screen

| # | Step | Writer |
|---|---|---|
| P3.0 | Contracts: the event model (`research/02`, section 2.8, with the changes of section 21), the `session:` stream, the two states of a prompt, the approval messages, the usage tables, the checkpoint refs, the start instruction, the hub. The frames of D1 as fixtures. The acceptance tests | Lead |
| P3.1 | The journal: segment files and their index | Builder |
| P3.2 | The Claude decoder: native frames to events. An unknown frame becomes `raw`. It never fails | Builder, from the fixtures |
| P3.3 | The Claude process driver: the start flags, the control messages, permission prompts, interrupt, model change | Lead |
| P3.4 | The session manager: one process for each chat, the idle stop, restart with `--resume` at a turn boundary, `accepted` and `delivered`, the queue | Lead, then a checker |
| P3.5 | Checkpoints and restore (section 22.4). Test 17 | Lead, then a checker |
| P3.6 | The usage tables from the events (section 21), and the limit probe. Test 15 | Builder for the tables. Lead for the probe |
| P3.7 | The tool hub: an MCP server in the engine, and the one entry that the Claude adapter writes | Lead designs. Builder writes |
| P3.8 | The start instruction (section 22.3) and the upload of attachments to `.context/attachments/` | Builder |
| P3.9 | The app, one card for each view: the chat list in the version that won D2, the blocks (text, code, tool card, approval card, reasoning), the composer (draft, queue, model and effort, attachments), chat tabs, the state dots of the rail, "Restore to here" | Builders, or sub-agents on Fable 5.2 (section 8) |
| P3.10 | Tests: 1,000 random socket cuts, the agent contract suite, 20 sessions for 24 hours (test 13) | Lead |

**Part 3 is done when** the owner does one real task from start to end in the chat screen (PLAN.md section 4).

## 13. Parts 4 to 8

The owner chooses their order after part 3 (decision 7). Each one starts with a contracts step of the lead, like P2.0 and P3.0, and is cut into cards then.

| Part | Main steps | The lead writes |
|---|---|---|
| 4. Tools | The tools panel. The hub as a client of outside MCP servers, with a protected store for their logins. The hub entry for each agent, with its test. The editor of sub-agents. "Run another agent". The device tool | The protected store. The device tool: pairing, the approval on the device, the allow list |
| 5. More agents | The Codex adapter on `codex app-server`, with types from its schema. One ACP client for OpenCode. Their usage adapters. The list of agents and the OpenAI-compatible address. Test 11 | The two process drivers |
| 6. Review | The file tree. The editor and the diff. PR and checks. "Behind by N" and the rebase button. Archive with its list, and restore (test 18). Notifications and "next unread". The account change and the usage dashboard. The port list and the forward (test 19). The Screen Sharing button. The move of the 52 workspaces, one pilot first | The account change. Archive and restore. The forward. The migration |
| 7. iPhone | The app on `PitwallKit`. Device keys and pairing. Support for the protocol version before the current one, with recorded frames in both directions. Notifications. A second viewer for a terminal | Keys and pairing. The protocol versions |
| 8. Other hosts | The SSH connector and the install on a new machine. Move and "take offline" (section 22.10). A VM that the app creates. A relay. Our own provider, after the vendor agreements | The move. The install |

## 14. When to stop and change the method

- A card fails two rounds: the lead writes it.
- Less than half of the builder cards of a wave merge at the first round: the next wave gets smaller cards and more tests written first. If that does not help, the builders keep only the cards that the fixtures fully define.
- The lead finds a wrong contract: every card that depends on it pauses until the contract commit is merged.
- A test of section 10 fails: the design of that part changes before its contracts step, not during it.
- One part is finished, with its "done when", before the next part starts.

## 15. A new conversation

The work takes many conversations. Each one starts with no memory of the others, so the state is in the repository.

A new conversation of the lead does this first:

1. Read this file, then "Progress" below, then the cards with `Status: building` or `Status: review`.
2. Read the sections of ARCHITECTURE.md that the next step names.
3. Run `scripts/gate.sh`, when it exists, to know the real state. Do not trust "Progress" for facts that a command can check.

At its end, a conversation writes one entry in "Progress": what is merged, what is open, what was not verified, and the next step. It commits. It does not push without a word of the owner.

Every message of the owner about the project goes into `notes/`, word for word (PLAN.md section 7).

## 16. Progress

| Date | Done | Not verified | Next |
|---|---|---|---|
| 11 Nov 2026 | The plan is final and committed. No code | Everything in section 17 of the architecture | Step 0 |
| 11 Nov 2026 | **Step 0.** The skeleton, `proto/`, `CONTRACTS.md`, the signature files in Rust and Swift, 34 golden frames, the acceptance tests of 16 builder cards, `scripts/gate.sh`, `check-card.sh`, `start-card.sh`, `AGENTS.md`, 5 terminal recordings, the reference screenshots and the sheet of design 15, and 25 cards in `tasks/`. A checker on Fable 5.2 read the contracts: 1 blocker, 7 major and 10 minor findings, all fixed (commit "Step 0: fixes after the checker"). Lead code for wave 2 is written ahead and compiles: screen model, session, resume, connection loop, WebSocket listener, client, device store | The lead code of wave 2 has run no test yet: its tests wait in `tasks/xfail.txt`. The Tailscale identity check needs a tailnet (I2). The `codex` recording is of 0.153.4 and ends in a model error of the owner's Codex settings. The gate in a new clone skips the check of the generated Swift file | Wave 1: start the 8 builders |
| 11 Nov 2026 | **Wave 1.** Merged: E1, E2, E3, E4, E5a, A1, A2, A3 (builders) and E5 (lead, 14 tests). Also from wave 2: E9, A5, A6 (builders) and E6 (lead, 11 tests). Builder cards: 9 of 11 merged at the first round, A2 and A3 at the second (A2 cut every label off, A3 drew nothing into a screenshot). Builder time for a card: 61 to 396 seconds. Seven builders ran at the same time with no rate limit error. The lead fixed small points after the merge in E3 (a start time race), E4 (a disk flush at every append over the daily limit) and E5a. **The sandbox (owner note 22):** every builder now runs inside `scripts/builder.sb`, and the lead runs code of a card only there. E9, A5, A6 and the second rounds of A2 and A3 ran inside it. The eight cards from before the sandbox were audited: clean | E5 and E6 wait for their checker. One PTY spawn failed once in about 20 runs of the whole test set under heavy load, and the error text was not kept. The lead ran the tests of E1 to E5a and A1 outside the sandbox, before the rule existed. No pull request: the owner said not to push | Wave 2: E7 and E8 tests (lead), A4 (lead), E10 (builder, started), then the checker for E5 to E8 |
| 11 Nov 2026 | **Wave 2, and the first half of wave 3.** Merged: E10 (builder), E7, E8 and A4 (lead), then E11 (lead), E12, E13a, A7 and A8 (builders, all at the first round, 234 to about 2,500 seconds). `scripts/gate.sh` passes with no card left out. `pitwalld` and `pitwall` are real programs: 9 tests drive them (`e11_engine.rs`), and the 19 conformance cases of the local socket pass against the binary. The Swift app starts a real Local engine and connects (`a07_theAppStartsTheLocalEngineAndConnects`). **Checkers on Fable 5.2** read the hard parts of the lead with the contract and ran experiments: 12 confirmed findings on the connection (both sides), 15 on the terminal engine. Engine side of the connection: 6 fixed, each with a test that fails on the old code (a client that does not read was never closed, a silent TCP peer held the listener, a closed terminal stayed alive, two commands could run in reverse order, the short name of the Host check, a large first frame). **Found by the lead's own tests:** the spawn flake of wave 1 was a kernel code of macOS on `/dev/ptmx` (19 of 150 runs failed, now 0 of 200). The restart notice wrote over the history. Two processes that changed `devices.json` lost one change. `term attach` waited for one more key after Ctrl-]. **Decisions taken** (CONTRACTS.md section 13, item 16): the Local engine ends with the app (`--with-parent`). The deploy script lives in `deploy/`, because a builder cannot write in `scripts/`. E14 is a card of the lead, because it needs the network | The role `host` of `pitwalld` has never run: it needs a tailnet (I2). The app-side findings of the connection checker (7) and the 15 findings on the terminal engine are open at this entry. The builder of E12 reported a working end of `attach` that did not work: a report of a builder stays a claim | Fix the open checker findings. Then A9, E13, E14, I1, and the tests D1, D2, D4, D5 |
| 11 Nov 2026 | **Wave 3, I1, and tests D1 and D4.** Every card of part 1 is done or merged: A9 (lead: the real mode of the app), E13 and E14 (lead), D1 (builder). `scripts/gate.sh` passes with 16 steps and no card left out. **Checker findings:** all 12 on the connection and all 15 on the terminal engine are fixed, each with a test, except two known gaps of the snapshot that are written in `Screen::snapshot` and in CONTRACTS.md 7.6. A Fable 5.2 sub-agent fixed the 9 app-side ones; the lead put three of the old faults back by hand and saw exactly its three tests fail. **I1 on Local:** the release app bundle with its bundled engine, the login shell of this Mac, real `claude` 2.1.322 and `codex` 0.153.4 in its terminal, a kill -9 of the engine under the live app (the app starts it again, the view keeps its history). Screenshots are in `~/pitwall-build/i1/` (not in the repository: they show the name of the Mac). I1 found three faults, all fixed: the tool `pitwall` replaced the program `Pitwall` inside the bundle, the app did not start a crashed engine again, and the first terminal opened before the connection was ready. **Snapshot proof with the view of the app** (CONTRACTS.md 7.6): 30 of 30. **E14:** the engine builds as a static arm64 Linux program and passes its terminal test on Linux 6.8 in a container. **E13:** the deploy script ran for real under `dev.pitwall.engine.test`. **D1:** seven scenarios of the real Claude stream are recorded as fixtures (0.04 USD of usage). **D4:** confirmed for Claude (both accounts) and Codex: every window with no model request | **The role `host` has still never run:** Tailscale is switched off on this laptop, so the WebSocket carrier with the real Tailscale identity, `pitwall doctor` under the LaunchAgent and the whole of I2 and I3 are open. Dictation and real key presses in the app (they need a person). A second version of Claude Code and the usage comparison of D1. The Lima VM of E14 (its image did not finish to download). A9, E11, E13 and E14 have had no Fable checker yet. Tests D2 and D5 are not started at this entry. The automated security review of one commit (0b14591) did not complete: its sign-in was refused | D5 and D2. A checker for A9 and E11. Then I2 with the owner: Tailscale on, the home Mac |
| 11 Nov 2026, 23:30 | **Handover to a second lead.** The first lead ran in a chat on Claude account b, which reached 98% of its weekly Fable. The owner's order of note 37 (finish part 1, the home Mac, start part 2) went to a second lead: a headless Claude session on account a, Fable 5.2, in this workspace. Its brief is `~/pitwall-build/lead-bin/lead-2-brief.md`, its log `~/pitwall-build/logs/lead-2.jsonl`, its running record `~/pitwall-build/logs/lead-2.status.md`, its last report `~/pitwall-build/logs/lead-2.report.md`. Its session ID is in `~/pitwall-build/logs/lead-2.session`: `claude --resume <ID>` (account a, in this folder) goes on with it | Nothing of note 37 is done at this entry | The second lead writes the next entries |
| 12 Nov 2026 | **The open items of part 1 (note 37, item 1), and I2 on the home Mac ("the 14").** **Checker** on Fable 5.2 for A9, E11, E13 and E14: 10 findings, all fixed, each with a test that fails on the old code (the lead put one old fault back and saw its test fail). The blocker: a second deploy onto a running engine left the host with no engine. Also: `doctor` ran before the engine had its socket, terminal output queued in the app with no limit (now a slow view slows the socket, CONTRACTS.md section 12), a view resized while offline kept a wrong size on the host, a stubborn process that started during a stop lived on, the app killed its engine after 5 seconds, and four smaller ones. **D5:** a Keeper prototype under two test LaunchAgents: 21 planned restarts (bootout and bootstrap) with no lost byte, 20 restarts with `kill -9` with the shell alive, two runs (`tests/d5/keeper-under-launchd.sh`). Adoption needs one `unsafe` line. **D2:** three candidates built by three builders, all merged at the first round (127 to 457 seconds). Measured 3 times each with `chatbench`, 10 seconds of stream, on a Mac with a load of 45 to 60: A (AppKit table) opens in 22 to 26 ms and drops 2 to 11 of 1,190 frames, 235 MB. B (SwiftUI with SwiftStreamingMarkdown) opens in 87 to 103 ms and drops 33 to 138, 281 MB. C (web view) opens in 196 to 217 ms and drops 0 to 1 of 600 frames at 60 Hz. No candidate passed every criterion on this loaded Mac. **The choice for P3.9 is A, with C as the fallback.** **The two snapshot gaps wait:** the reason is in CONTRACTS.md 7.6 and section 13, item 17. **I2:** the test engine and the stable engine run on the 14 under their LaunchAgents, deployed with `deploy/deploy-host.sh` over SSH, and `doctor` passes there. This was the first run of the role `host` and of the WebSocket carrier with the real Tailscale identity: the handshake, a wrong token, a wrong build, the `Origin` and `Host` checks, no listener on the LAN address or on loopback, all as the contract says (`i2_host_role.rs`, `I2RemoteHostTests.swift`). Key to echo from the laptop ("the 16") to the 14, 200 keys: median 9.9 ms, 95th 89 ms, longest 158 ms, on the same home network. The app of the 16 shows a terminal of the 14 in a tab named "14". **I2 found three faults,** all fixed with a test: macOS refused the plain `ws://` of the app bundle (App Transport Security), the app said nothing when a host did not answer, and there was no way to add a host (`PitwallApp --add-host`). **I3 with no hands:** `kill -9` of the engine on the 14: launchd had it back in 0.17 seconds, and the terminal kept its history. `codex` starts there with no viewer. A job that prints for one hour with no viewer was started (its result is in the next entry) | **The app bundle cannot reach the 14 until the owner allows "Local Network" for Pitwall on the 16** (a system dialog). The proof with the app ran with the same program outside its bundle. The MagicDNS name of the 14 did not resolve on the 16, so the host record holds the Tailscale address. Reach from another network, and NordVPN on. The lid drill, the restart of the 14, the two Claude logins on the 14, dictation and real keys (all need the owner: `notes/2026-11-11-home-mac-by-hand.md`). D2 on a quiet Mac. Candidate A cuts a long line at the right edge. A builder (D2a) ran `chatbench` inside the sandbox and a window showed on the screen of the owner: the sandbox does not stop that. The signing identity of the engine is still ad hoc | P2.0: the signature files, the acceptance tests and the cards of part 2, then its checker |
| 12 Nov 2026 | **P2.0: the contracts of part 2, and their checker.** `CONTRACTS-2.md` (the store, projects, the project file `pitwall.json` that note 37 asked for, commands, folder tokens, the steps of `create_workspace`, GitHub logins, the Keeper and its wire, the `git:` stream, limits, paths, and 27 decisions of the lead), the schema of part 2 (added to `proto/`, part 1 unchanged), the first migration of the store, the crates `pitwall-store` and `pitwall-work`, and 25 cards: 14 engine cards for builders (E15 to E28), 6 app cards for builders (A10 to A15) and 5 cards of the lead (E29 to E32, A16). Each builder card has its signature file with stubs and its acceptance tests, which fail now. The lead wrote and tested its own part of the two crates: the store opens with WAL and its migrations (bundled SQLite 3.54.1), and the tool runner for `git` and `gh`. **A checker on Fable 5.2** read all of it and ran experiments: 2 blockers, 13 major and about 20 minor findings. All are fixed in the contract, the tests and the cards before any builder started. The two blockers: "Copy again" could empty the master `.env` of the owner through a link in a workspace (now nothing is ever written through a link, and a copy is a new file plus a rename), and the rule of a repository name differed between the contract and a test. Among the major ones: a `pitwall.json` that came with a clone could run a command through its branch name (`git fetch origin --upload-pack=...`: now a branch name has a rule and git gets `--`), a retry could move a branch that held work, the git identity belonged to the login and not to the organization, a rename of a project rewrote `pitwall.json`, a broken `pitwall.json` was written over, two clones at the same time could delete each other, and the tool runner called a finished tool "not ended" when a child kept its pipe. **I3 with no hands, the hour:** a job printed one line each second for 63 minutes in a terminal of the stable engine on the 14, with no viewer. A viewer that came after it got all 3,700 lines (`i2_a_viewer_that_comes_after_an_hour_gets_the_whole_hour`). `scripts/gate.sh` passes with 16 steps, with the 20 builder cards in `tasks/xfail.txt` | Three points of the checker need the owner or the network and are open: if two folders of `gh` share one Keychain entry (decision 23), if the folder picker opens macOS permission questions under a LaunchAgent, and Linux with an older git. The hour drill ran with no lid and no sleep: the real one needs the owner. No code of a builder card exists yet | Wave 1 of part 2: the builders of E15 to E25 and A10. The lead writes E29 (the Keeper) beside them |
| 12 Nov 2026 | **Part 2, the engine and the views.** All 20 builder cards are merged: E15 to E28 and A10 to A15. 19 at the first round, A15 at the second (its tests passed, and the lead sent it back for its look). Builder time for a card: 143 to 1,162 seconds, up to 8 at the same time. **The lead's cards:** E29, the Keeper (`pitwalld --role keeper`: put, take, drop and list over a Unix socket with descriptor passing, 9 tests). E30, terminals in the store and their adoption through the Keeper at an engine start. E31 (first part), the engine of part 2: the commands of CONTRACTS-2.md section 5, the seven steps of `create_workspace` with intent, retry and discard, organizations with their git config, GitHub logins, the events on the `host` stream, and `pitwall project` and `pitwall workspace` in the tool. **"A restart of the engine stops no terminal" holds:** test 5 passed under launchd with the real programs (`tests/keeper/test5.sh`): 358,247 lines of a shell through 21 planned restarts with nothing lost and nothing twice and the same epoch, 20 restarts with `kill -9` with the same shell process and a mark in the log each time, a shell that ended meanwhile shows as ended, and the Keeper holds 0 descriptors after the close. **Test 16 passes in the engine** (`e31_three_workspaces_at_the_same_time_each_get_everything`): three workspaces made at the same moment, each with its city name, its worktree on a new branch, the files of the copy list, a link for each shared folder, `.context`, a clean `git status`, its own port block, and a setup command that ran in a Setup tab with the four `PITWALL_` variables. The leak test of section 5.3 passes. **Found by the security review of the commits, and fixed:** a `pitwall.json` that came with a clone could run its setup command on the host unseen. Now a command that the owner did not approve on that host is typed into the Setup tab and waits for his Return, and the approval is an explicit flag (decision 22). `scripts/gate.sh` passes with 16 steps and no card left out | The app does not use the views of part 2 yet (card A16). The Local engine is still a child of the app (card E32), so the terminals of Local still end with the app. Clone and create ran only against a script in the place of `gh`. The `git:` stream is in the contract and not built. Two `doctor` checks of part 2 are missing (`workspaces`, `tools`). Nothing of part 2 ran on the 14 yet. The gate failed two times under a load of 60 to 100 on one app test that passes alone (`a09_thePlannedStopOfTheLocalEngine...`): a start of the shell failed there, and the cause is not found | A16 (the app), E32 (the Local engine as a service), the rest of E31, then P2.9 on Local, the 14 and Linux |
| 12 Nov 2026 | **Part 2, the lead cards and P2.9 (the tests).** **E32**: the Local engine of the app is a background service with its Keeper (two LaunchAgents `dev.pitwall.local*`, only on the standard root; a child process on any other root). Its launchd test passed under test labels, which were removed. **E31, the rest**: the `git:` stream (behind and ahead of `origin/<base>`, a fetch at a subscribe and every `FETCH_INTERVAL`, one event for each change), the doctor checks `workspaces` and `tools`, the tool commands `pitwall workspace git` and the Setup terminal in `pitwall workspace list`. 12 tests of the engine pass. **A16** (a Fable 5.2 sub-agent in its own clone, 6 commits): the views of part 2 are joined to the hosts, the project settings have the tick that approves a setup command, the fixture mode has sample projects. 17 tests; the lead looked at its screenshots. **Ran, with results**: the full gate on the merged tree: GATE PASSED, 16 steps, nothing left out. `tests/workspace/test16.sh` (the real engine, Keeper and git: a project, three workspaces made at the same time, each with its copy, link, port and finished setup, then a restart of the engine that stops no terminal, then doctor): PASSED on the 16 and on the 14 with the deployed programs. `scripts/test-linux-vm.sh --docker`: PASSED, now with a Keeper (the same shell through a planned stop and a `kill -9` on a Linux kernel). **The 14**: part 2 is deployed to the test engine and to the stable engine (build `6b0c49b2da80`), each with its Keeper LaunchAgent. doctor: 8 checks ok on both. A deploy of a new build under launchd kept a shell of the test engine alive (the variable set before the deploy was still there; the engine process was a new one). **Faults found on the way**: the deploy ran doctor with the PATH of SSH and did not find `gh` (fixed: it uses the PATH of the job); test 16 used `grep -q` on a pipe with `pipefail` (fixed). **Did not run**: clone and create against the real GitHub (they need the owner's `gh` logins in an engine terminal, decision 23); the app bundle against the 14 (the Local Network permission needs the owner); the owner's own try of the "done when". **Next**: a Fable 5.2 checker on the lead's code of part 2 runs; then part 3 (P3.0). |
| 12 Nov 2026 | **The checker of the lead's part 2 code, and P3.0.** **Checker** on Fable 5.2 for the Keeper, adoption, the engine of part 2, the `git:` stream, the Local service and the app wiring: 18 findings, no blocker, 5 major. It found no way to run a setup command that the owner did not approve. All 18 are handled (a Fable sub-agent in its own clone, 15 commits, each fix with a test that failed on the old code; the lead put two old faults back and saw their tests fail). The major ones: a late answer of the Keeper was read as the next one; a refresh for a new subscriber could drop what was published meanwhile; an approval of a setup command could not be taken back (now `approve_setup` is the state of the tick); the fetch of the `git:` stream did not wait in the line of its project. One finding is a text change only: migration 0001 was edited before any store existed, and is frozen from the first deploy on. Also fixed: the tool `pitwall` read its token while a starting engine had its socket and not yet the token (seen as a failure under a load of 80; the tool now waits). **Ran**: the full gate after the merge: GATE PASSED, 16 steps. All Rust tests: 422 pass. Test 16: PASSED. The launchd test of the Local service: its new test passes; the older one passed 5 times of 6 alone at a load average of 80, and failed 1 time. **P3.0**: `CONTRACTS-3.md` (the journal, the notes of the engine, the event model and the Claude decoder from the D1 fixtures, sessions, prompts with their two states and the queue, approvals, the store, checkpoints, the `session:` stream, 30 limits, 22 decisions) and its messages in the schema. Its **checker** on Fable 5.2 read the real frames and tested git: 27 findings, 4 blockers (messages above the frame limit, the queue lost at a restart, the prompt text outside every turn, numbers that could differ between the live chat and the reread one). All fixed in the second version of the contract. **Lead cards of part 3 so far**: E38, the git part of checkpoints and restore (5 tests against the real git); E36, the process driver (written, 6 tests); a stand-in for `claude` that replays a D1 fixture, so the tests spend no usage. **Did not run**: the real `claude` (nothing of part 3 has run it yet). |
| 12 Nov 2026 | **Part 3, the engine side of a chat (P3.1 to P3.5, and the tables of P3.6).** **Skeleton** (a Fable 5.2 sub-agent): the crate `pitwall-agent`, migration `0002_part3.sql`, the store of chats, turns, prompts and checkpoints, the notes of the engine, and 89 acceptance tests that failed on the stubs. **Builders in the sandbox, all merged at round 1**: E33 the journal (segment files, CRC, a torn end is cut at open; 17 + 5 tests), E34 the Claude decoder (52 + 5 tests, driven by the seven D1 fixtures: a replay without the partial frames gives the same stored events, and the state round trips at every record), E35 the usage tables and the fold (20 tests and the builder's). Their own gate could not pass in the sandbox: a test of the lead ran `doctor`, which needs `gh`; the lead fixed the test. **Lead cards**: E36 the process driver (the command line, pipes, its own process group, stop by end of input, then SIGTERM, then SIGKILL; 6 tests); E37 the session manager (a Fable 5.2 sub-agent on the lead's design: one path for every record, the turn order of the contract, the queue in the store, approvals, interrupt, the restart cases, the `session:` stream with reset and resume, `read_events`, the tool `pitwall chat` and `pitwall checkpoint`, the doctor checks `claude` and `chats`; 42 tests with a stand-in that replays the fixtures); E38 checkpoints and restore (hidden refs, a temp index, the owner's index and branch never change; 5 tests against the real git, and the commands with their store rows). **Ran, with results**: the full gate: GATE PASSED, 16 steps, nothing left out (590 Rust tests). **The first run of the real `claude` by the engine** (`tests/chat/smoke-real.sh`, on the 16, account a, model haiku): PASSED at the first try. A one-word answer; a Write tool that asked, `pitwall chat allow`, the file was written; two checkpoints around the turn; then a restart of the engine, and the third prompt went on in the same session of the agent (`--resume`: it knew the word of the first prompt). Cost by the usage rows: 0.012 USD. The run showed three frame kinds that no fixture holds (`system` `hook_started`, `hook_response`, `commands_changed`, from the owner's hooks): they are `raw` events, as designed. **The 14**: the test engine runs this build. Its store moved from version 1 to 2 with a terminal open, and the shell lived. doctor: 10 checks ok, with `claude` found (the PATH of the engine jobs now has `~/.local/bin`). No chat ran there: Claude is not logged in on the 14. **Did not run / not built**: a chat on the 14; `--effort`; the idle stop over a real hour; the limit probe; the tool hub; attachments upload; the chat views of the app (P3.7 to P3.10). A Fable 5.2 checker reads the part 3 code now. |
| 12 Nov 2026 | **Part 3: the checker of the engine code, its fixes, and the chat model of the app.** **Checker** on Fable 5.2 for the session manager, the driver, checkpoints, the decoder, the journal and the wire: 19 findings, 2 blockers. The blockers: an `error` answer to `initialize` left the reader task waiting for itself, and then `stop_chat` and the stop of the engine hung; a write to an agent that does not read held the lock of its chat with no time limit. The major ones: a journal write that failed in its middle left bytes behind; a journal that lost whole records was not noticed; the queue went on by itself after `stop_chat`; a restore could replace a file that no checkpoint holds; a reset of a stream could be larger than a message frame, and the stream then ended in silence; an empty nested repository failed every checkpoint. All 19 are fixed (a Fable sub-agent, 17 commits, each fix with a test that failed on the old code; the lead put one old fault back and saw its two tests fail). `DECODER_VERSION` is 2: every field and list of an event has a limit. Eight new limits in `CONTRACTS-3.md` section 12. One fix (file names that are not UTF-8 in a checkpoint) has a test that cannot run on a Mac disk: it needs a Linux host. **A17** (a Fable sub-agent): the `session:` stream and the eleven chat commands in `Connection`, and `ChatStore` in PitwallKit, the state of one chat for a view as a pure function of its events (items by ID, deltas by offset, the queue, approvals, paging of older events). 34 tests, 7 of them against a real Local engine with the stand-in agent. No view yet. **Ran, with results**: the full gate on the final tree: GATE PASSED, 16 steps, nothing left out. The run with the real `claude` again on the final code: PASSED (answer, approved tool, checkpoints, resume after a restart of the engine; 0.012 USD, 0.025 USD for both runs of the night). Linux in a container: PASSED. One trap found: after the merge of A17 the MacApp tests crashed (signal 11) because an old object file outlived a change of a type of PitwallKit; with the debug build removed they pass (109). `deploy/build-app.sh` builds the release whole for that reason. **The 14**: the test engine and the stable engine run build `20b0edc13f28`, and the release app on the 16 holds the same build (checked by `deploy/build-app.sh`). doctor: 10 checks ok on both. **Not built** (not in the night order): the limit probe, the tool hub, the upload of attachments, the chat views of the app, the tests of P3.10. |
| 12 Nov 2026, 14:40 | **Part 3, the rest (lead 3): the chat screen, attachments, the tool hub, the limit probe, the long tests.** Third version of `CONTRACTS-3.md` (sections 15 attachments, 16 the tool hub, 17 the limit probe, decisions 23 to 31). **Builders, all in the sandbox:** E39 (upload), E40 (the hub's MCP server and `pitwall mcp`), E41 (the text of `/usage`), A18 (the rows of a chat), A20 (tool calls, reasoning, the approval card), A21 (the composer), A22 (chat tabs and the agent dot), A24 (the upload in the app): all at round 1; A19 (the chat list) at round 2 (the lead sent it back for five points of look). **Lead, with Fable 5.2 sub-agents on the lead's briefs:** the skeletons of the views and of the engine cards, A23 (the chat in the window: the middle is the chat, terminals in the Terminal drawer, tabs, rail dots, approvals with Return and Escape, Restore to here, attachments), the 1,000-cut test of the chat stream. **Lead code:** the limit probe (a one-shot `claude -p /usage` for each account, at most one in 30 seconds, back-off when no window), `pitwall limits`, the hub flags on the command line and `hub_call` (local socket only), `upload_attachment` and the sweep of old uploads, `pitwall chat send --attach` and `chat model`, the deploy that waits for running turns, the tool that ends quietly on a closed pipe. **Checker** on Fable 5.2 for the lead's code: 3 major (the deploy never waited: the new tool asked the old engine; a device could read host paths through `hub_call`; a checkpoint from a copied index could miss a same-second edit) and 8 minor, all fixed. **Faults found by the tests and fixed, each with a test that fails on the old code:** the owner's slow `SessionStart` hooks failed the start of a chat (test 13 on the 14: the init wait now counts silence while no hook runs, at most 180 s); a chat model kept a stale record after a reconnect (the cuts test); the bottom inset of the list; inline code that wraps; a disabled button with no label; a flaky terminal test under load. **Test 17:** a checkpoint now starts from a hard link of the owner's index: 50,000 files 2.3 s to 0.55 s at a load of 45 (the limit of 300 ms is not met on this loaded Mac: to measure on a quiet one). **Ran, with results:** the full gate: GATE PASSED, 16 steps, nothing left out (run 5, 1,458 s). The agent contract suite with the real `claude` 2.1.322 (account a, `tests/chat/contract-suite.sh`): start, allow, deny, interrupt, model change, a picture, the tool hub (the agent called `workspace_info` with no question) and resume after an engine restart all PASSED, 0.28 USD. The 1,000-cut test: three seeds, 25 s each, PASSED. A chat on each account on the 14 through the engine: both answered. **Test 13** (20 chats for 24 hours, account b, on its own engine on the 14) runs since 13:48 with the fixed build; its first run (old build) had 4 start failures in its first hour, the fault fixed above. **The 14:** the stable and the test engine run build `d9e9f25289f5`; the release app on the 16 is the same build. Screenshots in `~/pitwall-build/shots/` beside the references. **Part 6:** `CONTRACTS-6.md` third version after two checkers (13 blockers and 38 major findings in all, handled); its schema in `lead-bin/part6-proto.patch`; the skeletons of its engine and app cards run | Test 13 ends about 13:50 on 13 Nov. The owner's try of part 3 (one real task in the chat screen) needs him. The limit probe gave no window for account a on the 16 (its usage service answered none); on the 14 it gave the three windows of account b (session 34%, week 35%, week Fable 63%, as the agent's own events say), and some probes there took more than 30 s under the load of test 13 and backed off. `--effort` ran only in the stand-in. Test D3 not run (not asked). The app bundle against the 14 still needs the Local Network permission | Part 6: merge the two skeletons, start the builders, the lead cards E45, E46, E48, E49 |
| 12 Nov 2026, 16:00 | **The owner's first try of the app with the 14, and its faults (found by the planning session, fixed by the lead).** The paired app could not reach the 14: App Transport Security (`NSAllowsLocalNetworking` does not cover a tailnet address and makes macOS ignore `NSAllowsArbitraryLoads`); the bundle now has `NSAllowsArbitraryLoads` alone, and the dialer refuses a plain `ws://` to any host that is not a canonical tailnet or loopback address (two security reviews). A host that does not answer now says why, on screen. The workspace list has a tooltip, an accessibility name and ⇧⌘L. A clone into `~/Documents/Code` of the 14 hung behind a question of macOS: list, open, clone and create now look at their folder first (5 s) and say what to click. The owner finds the login screens confusing and wants no change now: the lead's two login changes were reverted before any deploy. **Test 13** ran 2 hours on the 14 with the fixed build: 40 turns, 0 failed turns, 2 start failures (claude silent more than 30 s after its hooks under 20 starts: the wait is now 60 s), and it put the 5-hour window of account b at 103%: stopped. **Linux** (Docker, 2 GB): the journal, fold, checkpoint (the non-UTF-8 name, its first real run), upload, hub and `/usage` tests pass; the decoder and chat tests need more memory than that VM. | Nothing of this afternoon is deployed: the owner's app runs with a patch of the planning session, and the deploy waits for his word. Test 13 needs a new run, at a cost of usage the owner decides | The owner's word for the deploy; part 6 skeletons and cards |
| 12 Nov 2026, 18:00 | **Part 6, first app cards, and the part 5 recordings (lead 3).** **Merged:** A26a (the colors of code), A29 ("Behind by n" and "Rebase"), A34 (Screen Sharing), each at round 1 with its tests run in the sandbox. **Lead fixes:** `Snapshotter.color` read a decoded PNG as Generic RGB, so a dark gray came back about 5/255 too bright and the acceptance checks of A29 and A31 failed on right pixels (fixed, with a test that fails on the old code); the linear-time test of the syntax scan compares a file with a quarter of it instead of a limit of 2 s, which failed twice under a load of 1000. **Part 5 recordings merged** (a Fable sub-agent): Codex `app-server` 0.153.4 (10 scenarios and its JSON schema) and OpenCode 1.18.28 over ACP (6 scenarios), with recorders and replay agents; 12 replay tests pass; no money spent; the ChatGPT account ID replaced by zeros. Findings that change the architecture: Codex usage is in `thread/tokenUsage/updated`, not `turn/completed`; OpenCode reports tokens; under `workspace-write` Codex cannot `git commit` in the main checkout either. **Running:** builders A26b and A31; the engine skeleton of part 6 (its gates fail on old timing tests under the load); a Fable sub-agent writes the first `CONTRACTS-5.md` (part 5 cards wait for the end of part 6). **Gate:** `scripts/gate.sh --swift` passed after A34. Not run: the Rust gate on this branch since the recordings merge (no Rust change). **Next:** merge the engine skeleton, start E42 to E44 and E47, the lead cards E45, E46, E48, E49 on Fable, then the app cards that wait for them. |
| 12 Nov 2026, 21:10 | **Part 5 contract, and the merged part 6 base (lead 3).** **`CONTRACTS-5.md` fifth version merged** (a Fable sub-agent wrote it; four Fable checkers: 1, 2, 1 and 0 blockers). Codex runs on `app-server` with a named permission profile instead of its `workspace-write` sandbox (a commit works; hooks, config and git's pointer files stay closed; proven in a real turn); the owner's own MCP servers are off in Codex and OpenCode chats (a real turn ran his `node_repl` with no question); every agent's start, and each prompt to a live Claude process, first checks the project's own config places (`.claude/`, `.mcp.json`, `.codex/`, `opencode.json`, `.opencode/`), and anything that runs a program asks the owner once with the commands shown; the engine's own git never follows a nested repository and gives git names, never patterns. Six short real model turns, no money. The schema change is parked in `~/pitwall-build/lead-bin/part5-proto.patch`. Owner defaults 5-1 to 5-7 in the by-hand list. **Part 6:** merged the engine skeleton, A26b (two rounds and a lead fix of its line numbers with the find bar open, and a stronger current match), A31 (two rounds), A34, A29. CONTRACTS-6 decisions 17 to 24. **Gate:** the failures of the evening were the first-run check of macOS (a new program waited 15 to 94 s while builds ran): the gate now runs `pitwalld` and `pitwall` once before its tests, `cargo test` runs with `--no-fail-fast`, and a conformance case that gives up stops its engine. Every Rust crate and every Swift step passed in the last runs; the e37 cases that wait on a fresh agent script pass when the queue is quiet. **Running:** builders E42, E43, E44 (restarted after the network outage at 18:55 killed them), E47; Fable lead cards E46 and E48. **Next:** review those, then E45 and E49, the app cards A25 to A36, A35; then the part 5 skeleton and cards. |
| 13 Nov 2026, 01:15 | **Part 6, the night (lead 3; the owner asleep from 00:50).** **Merged:** E42 (files), E43 (diff), E44 (push and PR, two rounds; the lead stopped its builder after two hours of gate retries on old timing tests and reviewed round 2 itself), E47 (usage queries), A25a (Files drawer), A25b (peek), A26c (editor), A27 (Changes drawer). Each with its tests run in the sandbox and its pictures compared with design 15; small look differences go to `~/pitwall-build/lead-bin/ux-pass-notes.md` for the one UX pass. **Gate** on all of it: every step passes but `cargo test`, where only `e37_an_agent_that_does_not_read_holds_no_chat_and_is_stopped` failed (a 20 s wait on a fresh script; the first-run check of macOS; it passes alone). 171 test engines that failed runs had left were stopped. **Accounts:** account b used its whole week at 22:05 and had room again at 23:48; account a is logged out (by-hand item 0). E46 (account of a chat, Fable) is written and its checker runs; E48 (ports and forward, Fable) goes on. **Running:** builders A32a, A36a, A36b, A28a, A28b. **Next:** merge E46 after its checker, then E45 and E49 (lead, Fable), A30, A33, A35. |
