# A806b check (commit ed568b41; lead flip dbc2d733)

Read-only review. No build, no test, no ssh.

Verdict: 0 blocker, 0 major, 4 minor.

Checked with nothing found:
- The token. The builder's code never reads, keeps, logs or prints the credential. It passes `config.hostsFile` and the app's `tokens` to `AddMachineController`, so the credential reaches only `Pairing.addMachine(credential, expectedAddress: address, ...)` inside A802's controller, with the probed address. `copy` stays the controller's default, and the model never holds the credential. `machineAdded`'s notice shows only `record.name` and a `connect` error.
- Files. Only `AppModel.swift` and the new `A806bAddMachineWiringTests.swift` changed. The only other test edit is the lead's one line in `A806ExtraTests.swift`.
- A806's move code. It is unchanged apart from two edits:
  - `moveSheetIsOpen` now also counts `addMachine`. This is needed: without it, `WorkController.render` would remove the overlay through `chatSheetIsOpen`. It also makes `openMove`, `openOldCopy` and the other sheets wait for the add-machine sheet.
  - "Add a machine…" is added after the move items. No existing test counts the items of `fullHostChipMenu`.
- Closing and quitting:
  - Closing the sheet (Close or Escape) calls `endMachineRun()`, which cancels the bridge task. That cancels the `MachineTool` stream, and `terminate()` stops the process.
  - `stop()` calls `endMachineRun()`, and `PitwallApp/main.swift:133` calls `stop()` on quit.
  - `machineAdded` checks `stopping` first.
- A new record connects. `connect()` adds the ID to `order` once and reads the token from the store.
- An update keeps the record ID. No other record is touched.
- No force unwrap or `try!` in the new code.
- The tests use a bash script for the tool and `/tmp` for their files. They never run ssh or the real `pitwall`.
  - The hang test uses `exec sleep`, so the PID it records is the tool process itself.
  - The update test checks `install newbox --update`, that no `--device-name` is passed, that there is one record, that the same ID is dialed again, and that the token is still `old-token`.

## Findings

1. **minor.** A run can start after the sheet closed or after `stop()`.
   - Where: `apple/MacApp/Sources/PitwallMacUI/AppModel.swift:2933-2948` (`startMachineRun`).
   - Evidence:
     - When the bridge task is cancelled, `for try await line in source` ends without throwing, and line 2940 calls `continuation.finish()`. A cancelled run therefore looks like a clean run to the controller.
     - Suppose the sheet closes, or the app quits, after a probe's `end` line arrived but before the process exited, and the address matches a record. `AddMachineController.check()` then goes on to the `--update` probe (`AddMachineSheet.swift:927`), which calls `startMachineRun` again.
     - Nothing checks `addMachine` or `stopping` there, so a new tool process starts that nothing will end. At quit it is left running after the app exits.
     - If a new sheet is already open, the `endMachineRun()` at line 2934 cancels the new sheet's run.
     - The same clean-looking end makes a cancelled `install --update` report `.installed`. That calls `added(existing)`, which reconnects the host. This is harmless.
   - The window is narrow.
   - Fix: make this the first line of `startMachineRun`: `guard !stopping, addMachine != nil else { return AsyncThrowingStream { $0.finish() } }`.

2. **minor.** An update reconnects with the record read from the file at Check time, not the app's own record.
   - Where: `AppModel.swift:2959-2968` (`machineAdded`, update path).
   - Evidence:
     - `record` is `model.existing`, read from the host file when Check ran. If `saveRecord` failed earlier, the app's in-memory `deviceTool` and `firstHostID` differ from the file. `connect(record)` would then push the stale switches with `setDeviceTool`.
     - Line 2960 also clears `hosts[record.id]` before `await old.connection.stop()`. A `render()` during that wait drops the host from the lists for a moment. The Local token renewal (`AppModel.swift:806-818`) keeps the entry until `connect` replaces it.
   - Fix: `let current = hosts[record.id]?.record ?? record`, then `try await connect(current)`. Optionally drop line 2960, as `rejected` does.

3. **minor.** The login hint's terminal button fails silently.
   - Where: `AppModel.swift:2984` (`openTerminalOfAddedMachine`).
   - Evidence: `_ = try? await self.newTerminal(onHost: record.id)` throws the error away. If opening the terminal fails, the owner clicks and nothing happens. `chat.openTerminalThere` (around line 255) shows a notice in the same case.
   - Fix: `do { _ = try await self.newTerminal(onHost: record.id) } catch { self.notice("No terminal was opened on \(record.name): \(error)") }`.

4. **minor.** The tests use `@unchecked Sendable`.
   - Where: `apple/MacApp/Tests/PitwallMacUITests/A806bAddMachineWiringTests.swift:115`.
   - Evidence: `private final class A806bTokens: TokenStore, @unchecked Sendable`. The card's Traps forbid `@unchecked Sendable`. Older tests do the same (`MemoryTokens`), and AGENTS.md itself only forbids `!` and `try!` outside tests.
   - Fix: `final class A806bTokens: TokenStore, Sendable { private let stored = OSAllocatedUnfairLock(initialState: [String: String]()) ... }` with `import os`. `A806ExtraTests` uses a stateless struct instead.
