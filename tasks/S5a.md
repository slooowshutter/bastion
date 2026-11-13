# S5a The app skeleton of part 5: the cards A37 to A41, their signature files, their failing tests, the fixture data
Status: merged
Part: 5   Wave: 0   Writer: lead (OpenCode, Claude Opus 5.5)   Needs: S5p

Goal: five app builder cards (A37, A38, A39, A40, A41) are ready to start: each has its card text, its signature files with doc comments and stub bodies, its acceptance tests that fail now, and the fixture data and golden frames that its tests and the fixture mode need.

Contract: `CONTRACTS-5.md` (read all of it once; your sections are 3.1, 3.2, 3.5, 3.6, 9, 11, 18 and the rows S5, A37 to A41 of section 25). `AGENTS.md` (the rules a builder follows: write every rule where a builder will read it). The pattern of an app card of part 6, which you follow: `tasks/A31.md`, `tasks/A30a.md`, `tasks/A33a.md` with their signature files and tests (`apple/PitwallKit/Sources/PitwallKit/Notify/`, `apple/MacApp/Sources/PitwallMacUI/Notify/`, `apple/MacApp/Tests/PitwallMacUITests/A31*`). The look: `design/` references and `Theme.swift`; docs/TODO.md section 18 (no redesign of a screen that exists: a new control goes into the existing screen in its style).

You may change:
- apple/PitwallKit/Sources/PitwallKit/
- apple/PitwallKit/Tests/
- apple/MacApp/Sources/PitwallMacUI/
- apple/MacApp/Tests/
- tests/fixtures/app/
- tests/fixtures/frames/
- p5-out/

You must not change: `proto/`, `pitwall.pb.swift`, `Limits.swift` (S5p wrote it), `engine/`, `tasks/`, `scripts/`, `CONTRACTS*.md`, a `Package.swift`, a lock file, a test that exists, a screen that exists beyond the one place where a card's new control will sit.

What to write:
1. **The fixture data** that the app cards need, in the place and form the fixture mode uses today (find it from `--fixture` in `apple/MacApp/Sources/PitwallMacUI/Fixture/`): a host snapshot with the three built-in agents (`claude`, `codex`, `opencode`) and their statuses; a Codex chat and an OpenCode chat with their capabilities; a notice with `subject`; a notice for each `action` of 18.6; a `check_needed` result; a `project_config` answer with two files; an approval with `choices`, one with `DENY_AND_STOP`, one with no usable choice; an `OUTPUT` delta on a tool call. Golden frames for the new messages, made the way `tests/fixtures/frames/` is made today (find the generator; if it is Rust, write the frames the same way it would and say so).
2. **For each card A37 to A41**: the signature files (Swift types and functions with their final signatures, a doc comment that says exactly what each does, bodies that call `notBuilt("A37")` and so on), and acceptance tests named `a37_…` and so on that fail now at `notBuilt`. Pure logic goes into `PitwallKit` (for example `AgentChoices` of A37, the `ChatStore` rules of A38, the capability rules of 18.2); views go into `PitwallMacUI`. Each view test has a screenshot check in the way part 6 cards do (`Snapshotter`).
3. **The five card texts**, in the template of IMPLEMENTATION.md section 4 (copy the form of `tasks/A31.md`), written to `p5-out/tasks/A37.md` … `p5-out/tasks/A41.md` (the sandbox keeps `tasks/` read-only for you; the lead moves them). Each card: Goal, Contract (exact files and sections), You may change (exact paths), Tests that exist and must pass, Tests that you add, Done when (`scripts/gate.sh A37 --swift` and the screenshot of the fixture mode), Not in this card, Traps. Also `p5-out/tasks/xfail-add.txt` with the five IDs, one for each line.
4. Each card names the exact Swift calls that it may use from `Connection` / `ChatStore`. A command of part 5 that `Connection` does not have yet: add its method to `Connection` in this skeleton with a real body that sends the command (the engine answers `UNIMPLEMENTED`-like errors until its card; the app shows the error as it does today).

Tests that exist and must pass: all of them.
Tests that you add: the acceptance tests of the five cards (they fail now at `notBuilt`); no test of yours may fail for another reason.

Done when: `swift build` of both packages passes; `scripts/gate.sh S5a --swift` passes with A37 to A41 left out (add them to a copy of the xfail list only in your head: the gate reads `tasks/xfail.txt`, which you cannot change, so run `swift test --package-path apple/MacApp --skip a3[7-9] --skip a4[01]` and the same for PitwallKit, and say the counts); each card's tests run once and fail at `notBuilt` (say the count of each).

Not in this card: the bodies, the wiring of the window (card A42), the engine.

Traps:
- A builder fills gaps badly: every rule, label text, size, color and order that a view needs must be in a doc comment, a test or the card.
- The texts of the app are in the contract (18.1 to 18.6): copy them exactly.
- Never an `@unchecked Sendable`, never `nonisolated(unsafe)`.
- A Swift test that reaches `notBuilt` stops the whole run: check with `--filter` per card.

Review: merged in round 2. Builder time of the first round: 19699 seconds. Writer Opus 5.5 via OpenCode. Review (Opus 5.5): 3 major (A37/A39 shared ComposerView without a declared wait; A40 limits not tested at the limit; the subject of a link or FIFO), 6 minor; all handled in round 2 by the lead's decisions (CONTRACTS-5 5.10 rule 4, 18.2, 18.6 amended). Each card's tests stop at its own notBuilt; MacApp 350 and PitwallKit 282 others pass (3 load-bound PitwallKit tests pass alone; a33a_theLastPortTaken fails while another workspace holds port 65535).
