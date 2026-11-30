# Check of card A803 (MoveRunner, the path of a move through the app)

Checked: `git diff 2eacf881..bba6261d` in `/Users/marclamy/bastion-build/p8/A803`. The builder's commit is ed898a03. The lead-decision commit bba6261d makes `cancel` take `workspaceID`. I checked it against `tasks/A803.md`, `CONTRACTS-8.md` 3.1, 7.1, 7.3, 7.6 to 7.9, 8.6, section 9 and section 11, and `AGENTS.md`. I also read the engine sides it talks to (`move_out.rs` `move_out_prepare`, `move_in.rs` `move_in_begin`/`known_move`, `move_finish.rs` `finish_open`, `move_in_write.rs` `move_cancel_in`, `engine.rs` `move_cancel` and the 3.2 guard), `Connection.run`, `MoveCommands.swift`, and the A804 sheet test that drives Cancel.

Command (once, foreground): `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path apple/BastionKit --filter a803_` gave `Test run with 22 tests in 0 suites passed after 0.011 seconds.` (14 acceptance and 8 extra tests).
**I broke the run rule:** my wait loop used `pgrep` with a regex. pgrep failed with "illegal byte sequence", and the loop read that failure as "no gate". The test ran while `scripts/gate.sh A801` (pid 57911) was still running. I did not run it again. Also, `pgrep -f scripts/gate.sh` taken literally never comes back empty here, because the waiting shells of other sessions (pids 71794, 87596) have that text in their own command lines. I edited nothing and ran no gate, no cargo and no ssh.

Counts: 1 blocker, 1 major, 7 minor.

What holds:
- No chunk is written to disk or logged. A chunk lives in one turn of the `carry` loop. Log lines carry IDs, the file, the offset, the size and `received`. `a803_chunksNeverLogged` checks the text, base64 and hex forms.
- The next read waits for the write before it. A file of 0 bytes gets no read. The order is that of the manifest. After a write, the offset is the target's `received` whether `written` is true or false. A cut throws, and Go on takes `received` from `move_in_begin`.
- Go on by state: OPEN carries from `received`, FINISHING sends `move_in_finish`, FINISHED sends `move_out_finish`, CANCELLED cancels the source. On a real engine, a damaged file closes the intent before step 5 (`move_finish.rs:527`), so the next begin says OPEN and the loop resends from 0.
- `move_out_finish` goes out only after a READY answer or a FINISHED state. A cancel sends to the source only after the target answered `done`, or alone when the move is not in `opened`. A FAILED_PRECONDITION refusal never cancels the source.
- `whereItStands` sends `move_out_prepare` with an empty `target_host_id`. The engine answers a prepared move before it checks that field (`move_out.rs:293`), and refuses a READY workspace with `BAD_TARGET` before any change (`move_out.rs:317`).
- `running` is held by the run and by each cancel of it (`holders`). Every path releases it. A second `move`/`goOn` throws `.busy` and sends nothing.
- No force unwrap, `try!`, `@unchecked Sendable`, `nonisolated(unsafe)`, AppKit or `Process` in the two files. No `notBuilt("A803")` is left.
- `Dictionary(..., uniquingKeysWith:)` cannot trap on duplicate names from a target. `held` caps each file at its size. A `received` beyond the file ends that file's loop, and the hash of 7.8 catches it later.

## Findings

### 1. blocker: Cancel during `.checking` or `.preparing` stops nothing and answers `.cancelled`, and the move then goes through

`apple/BastionKit/Sources/BastionKit/Review/MoveRunner.swift:306` (`stop`) and `:528-529`.

`stop` matches a run only by `moveID`. `run.moveID` stays `""` until `move_out_prepare` answers (`:346`), and `MoveProgress.moveID` is "Empty until the prepare answered".

The sheet offers Cancel in exactly these phases: `apple/MacApp/Tests/BastionMacUITests/A804MoveSheetTests.swift:185` expects `canCancel` true for `.checking` and `.preparing`. The prepare is the long phase (checkpoint, bundle, packs).

The controller can only pass `progress.moveID == ""`. What follows:
- `stop("")` gives `nil`, so the run is not marked.
- `target.moveCancel("")` answers `done`, because the engine answers done for any text that is not an ID (`engine/work/src/engine.rs:2044-2046`).
- `source.moveCancel("")` answers `done` the same way.
- `cancel` returns `.cancelled`.
- The run goes on: prepare, begin, carry, both finishes, `.moved`.

The owner pressed Cancel, saw "cancelled", and the workspace moved.

Passing the move ID from the source's snapshot (set at prepare step 1) fails too. `stop` still misses, and the engine's source cancel waits for the prepare's line, then sends the workspace back to `READY`. Meanwhile the run sends `move_in_begin`, which opens the move on the target after the target already answered `done`. The reads then fail. The source ends `READY` and the target holds an open move.

Smallest fix:
- (a) In `stop`, also match the run by `workspaceID` (the lead's new parameter) while its `moveID` is empty. A cancel with an empty `moveID` sends nothing to either host.
- (b) In `prepareAndFollow`, when `live(token)` fails right after `move_out_prepare` answered, send `move_cancel(manifest.moveID)` to the source alone before throwing `CancellationError`. No begin was sent, so 7.9 allows the source alone.
- (c) A test that holds the source's prepare, cancels, releases, and expects `CancellationError`, no `target begin`, the last call `source cancel`, and the source `READY`.

(b) goes against the doc line "sends nothing more" of `cancel`, so the lead must agree to it.

### 2. major: a cancel that comes while `move_in_finish` is on its way drops `move_out_finish` after the target answered READY

`MoveRunner.swift:399-405`: `try live(token)` at `:403` comes before the READY check.

The cancel marks the run (`stop`). The target refuses with `PAST_CANCEL` because its finish is at step 5 or later. `finishIfFinished` asks, gets FINISHING, and throws the refusal. Then the run's `move_in_finish` answers READY, `live` throws `CancellationError`, and nobody sends `move_out_finish`.

The result: the target is `READY`, the source stays `MOVING`, and the app got a `CancellationError` plus the "past the point" refusal. Go on can recover it, but the sheet reports a cancel of a move that went through. This contradicts the builder's own promise in `finishSource` (`:444-445`, "a cancel that came meanwhile does not change its answer").

The window: the phase `.finishing` reaches the controller asynchronously, after `move_in_finish` was already sent.

Smallest fix: once `move_in_finish` answered READY, go straight to `finishSource` with no `live` check. A READY target is past every cancel. Add a test that holds `move_in_finish`, cancels with the target refusing `PAST_CANCEL` and saying FINISHING, releases with READY, and expects `.moved` and `source finish`.

### 3. minor: a cancel while a whole `move_in_begin` is on its way leaves an open move on the target

`MoveRunner.swift:364-371`.

The engine answers `move_cancel` of an unknown move `done` at once (`engine.rs:2047-2048`). The begin runs its lacks, which can take seconds (`gh` login, free space), and then opens the move. So:
- the target cancel answers `done`;
- the source is cancelled to `READY`;
- the begin answers with the move open;
- the run throws.

The target keeps an open `in` row and an empty `state/moves/<id>/` until a later move of that workspace to that host cancels it as stale (7.7 step 4). Nothing is lost, but the two sides disagree.

Smallest fix: when `live` fails right after a whole begin answered a `move_id`, send `move_cancel` to the target once more before throwing. It is safe to repeat (7.9). This also needs the lead's word against "sends nothing more".

### 4. minor: a target that does not advance `received` makes `carry` loop forever

`MoveRunner.swift:422-440`.

Two answers make the same chunk go again and again: `written: false` with `received == offset`, or `written: true` with `received` not past `offset`. Either way the runner reads and writes the same chunk with no end. Only a cancel ends it, and the bar never moves.

Smallest fix: when `written` is true, require `received == offset + count`. When `written` is false, require `received != offset`. Otherwise throw (for example `CommandError(code: .internal, …)`). A smaller `received` (going back) stays allowed.

### 5. minor: the chunk of the source is not checked before it goes to the target

`MoveRunner.swift:423-431`. `Limits.moveChunkBytes`, which the card names, is not used.

These pass through unchecked:
- `data` larger than `file.bytes - offset` or than `Limits.moveChunkBytes`;
- `chunk.file` or `chunk.offset` other than what was asked.

Today the target refuses the oversize chunk with `INVALID_ARGUMENT`, and every Go on repeats that same refusal. Bytes from the wrong offset get past the target and fail the hash, which feeds the loop of finding 6.

Smallest fix: throw before the write when `chunk.file != file.name`, `chunk.offset != offset`, or `data.count > min(Limits.moveChunkBytes, file.bytes - offset)`.

### 6. minor: the damaged-file loop has no end

`MoveRunner.swift:363` and `:399-402`.

A package file whose bytes can never match its `sha256` makes the runner resend the whole file forever. Two causes: a source file damaged on its disk after the prepare, or the wrong-offset source of finding 5. The doc comment asks for this ("for as long as the target answers so"), so the lead decides.

Smallest fix: when the same file comes back damaged twice in a row, throw the refusal.

### 7. minor: an existing test was changed beyond the allowed signature

`apple/BastionKit/Tests/BastionKitTests/A803MoveRunnerTests.swift:123-124` (commit bba6261d). Besides the `workspaceID:` arguments, `A803Source.moveOutPrepare` gained `guard workspaceID == a803Workspace else { throw … notFound }`.

The change only makes the test stricter: it now checks the workspace ID that `cancel` passes on. No current test sends another ID. It still goes past "the one signature change", so the lead should confirm it was meant.

### 8. minor (for the lead): "not in `openedMoves`" counts as "never opened" also for a move this runner never ran

`MoveRunner.swift:465-476`.

After a restart, or for another app's move, a cut target makes the runner cancel the source alone, even when that target finished the move. That would leave two live copies (7.9).

Two things keep it safe today:
- A806 offers no Cancel when it does not know the target (`tasks/A806.md:39-40`).
- The acceptance test `a803_sourceAloneOnlyWhenTargetNeverOpened` (part 1: a fresh runner and `target: nil`) requires the current behavior.

A safer rule is to allow the source alone only for moves this runner prepared and never saw opened. That needs the test changed, so it is the lead's call.

### 9. minor: "the target cannot be reached" happens only after `stop`, so a cancel against an offline target holds `running`

`MoveRunner.swift:311-324` against `Connection.run` (`Connection.swift:476-493`). `Connection.run` keeps a command over reconnects until its result or `stop`.

The `catch` for a cut and `.unreachable` therefore fire only on `ConnectionError.stopped`. Suppose the target drops during a move. The run waits on its write. Cancel marks the run, then waits on `target.moveCancel` too, and holds `running`. Until the target comes back, the app shows a running move, cannot start another, and never shows "Connect to <target> to cancel this move.".

Smallest fix: write in the doc of `cancel` that the caller passes `target: nil` when the record is not connected, and have A806 follow it. A timeout belongs to the lead, not to this card.

## Round 2

Checked: `git diff bba6261d..f0bedd7b`. It changes only `MoveRunner.swift` and `A803ExtraTests.swift`. The existing tests are unchanged. I read the new code against the engine: `move_out_end.rs:169` fills `MoveChunk.file` and `.offset`, and `move_in_write.rs:201-230` never answers `written` false with `received == offset`. So the new guards do not refuse an honest engine. I ran no test and no gate, as the lead asked, and edited nothing. No force unwrap, `try!`, `@unchecked`, AppKit or `Process` is in the new code.

**Blocker 1 is fixed.**
- `stop` now matches the run by workspace (`MoveRunner.swift:320`, `stop`). An empty `moveID` sends nothing and marks the run (`cancelOwed`, `:324`).
- After the prepare answers, a cancelled run never sends `move_in_begin` (`:375`):
  - a fresh `move` cancels the source alone, which 7.9 allows because no target heard of it;
  - a `goOn` whose cancel had no ID runs the cancel steps itself, target first (`:603-615`).
- A cancel during `.checking` stops at `live` after the check. Nothing is prepared.
- With the snapshot's move ID, the cancel runs its own steps, the run cancels the source too (the same ID twice: done), and no begin goes out.
- `move` can only reach the prepare from `READY`, because `preview_move` refuses `MOVING` (7.12). So `fresh: true` never cancels the source alone for a move a target holds.
- `a803_cancelWhilePreparing` and `a803_cancelWhileGoOnPrepares` test this.

**Major 2 is fixed.** After `move_in_begin` answers FINISHED (`:407`) or `move_in_finish` answers READY (`:441`), the run goes to `finishSource` with no `live` check. `finishOut` (`:503`) sends `move_out_finish` once, whether the run or the cancel gets there first. `a803_readyAfterCancelFinishesSource` and `a803_cancelAndRunFinishTheSourceOnce` test this.

**Fixed:** minors 4 (a `received` that does not advance) and 5 (the chunk's file, offset and size against `Limits.moveChunkBytes`). Minor 9 is now in the doc of `cancel`.

**Still open, all minor:** 3 (a begin on its way can still open the move after the cancel), 6 (the damaged loop has no limit), 7, 8.

**New, both minor (no new blocker or major):**

10. minor: a cancel with no ID answers `.cancelled` before the work happens.

`MoveRunner.swift:324-326` and `:614-615`. The real cancel comes later, from the run. If that later step fails, the app has already shown "cancelled". There are two cases:
- `move`: the run's `move_cancel` to the source fails (a stop). The source stays `MOVING` and prepared.
- `goOn` with the cancel owed: `cancelSteps` throws `unreachable` or the target's `PAST_CANCEL`, and the move stays where it was.

Both can be recovered (Cancel the move, or Go on), and the `goOn` window is short: the prepare of a move that is already prepared only reads its row. Smallest fix: when the cancel is owed, return the outcome of `cancelPrepared` through the run, and say in the doc of `cancel` that `.cancelled` means "asked" in this case.

11. minor: `finishOut` answers the second caller without its own answer.

`MoveRunner.swift:503-506`. The second caller returns `.moved` before the first `move_out_finish` has answered. If that first call fails (a stop), one caller says `.moved` while the source stays `MOVING`. A Go on then gets FINISHED from the target and finishes the source. Smallest fix: keep the first call's `Task` per move ID, and let the second caller wait for it.

Counts after round 2: 0 blocker, 0 major. Minor: 3, 6, 7, 8, 10 and 11 open; 4, 5 and 9 fixed.
