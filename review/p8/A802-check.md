# Check of A802 (commit a2128266), "Add a machine…"

Read-only check: no build, no test, no ssh. Paths below are under `apple/MacApp/`; `Sheet` = `Sources/PitwallMacUI/Hosts/AddMachineSheet.swift`.

Counts: 0 blocker, 5 major, 10 minor.

Clean: the token goes from the credential line only to `Pairing.addMachine`. `MachineCredential` hides it in `description`, `debugDescription` and `Mirror` (A801). It is never in the model, a view, a log or the pasteboard, and no error text holds it. The token is written before the record. A second install cannot start: `install()` sets `installing` before its first `await`, and `canInstall` checks it. Install needs a probe whose `end` is ready. A known address gets `install --update` with no `--device-name`, and its record and token stay as they are. A new name drops the earlier probe. Tool texts are shown with `stringValue`, wrapped, or cut at the tail on one line. A command is only copied, never run. The menu item follows `addPhoneItem`. No force unwrap, `try!`, `@unchecked Sendable`, `nonisolated(unsafe)` or log. Only the allowed files and members changed.

## Major

1. **major. Check can end with nothing on screen.** `Sheet:899-900` treats every `.exited` status as "not ready", and `Sheet:817` then sets `checked`. The tool answers status 2 with nothing on stdout when a name breaks 4.1 rule 1: `my host`, `user@host:22`, a name with a leading `-` (which the tool's own parser reads as an option), and also a crash. The sheet then shows no row, no found line and no problem, and Install stays off. The app never applies rule 1 itself. Fix: after the probe(s), if `model.end == nil`, call `fail("<name> gave no answer to the check (status N).")`. Also make `canCheck` false, with one line under the field, for a name outside `[A-Za-z0-9._@-]`, longer than `SSH_NAME_MAX`, or starting with `-`. Add an `a802_` test for both.

2. **major. The editing state is about 75% empty and explains nothing** (`a802-editing.png`; also `a802-failed-start.png` and `a802-update-ready.png`). The archive sheet is the same 600x560, and its content fills it: a paragraph right under the heading. Here, the owner gets a bare field with no placeholder and no word on what an "SSH name" is, what is needed, or that Check changes nothing. `AddProjectSheet` gives its fields placeholders. Fix: keep the size. Under the heading, add 2 short lines in `body`, for example: "Pitwall installs its engine on a Mac or Linux machine that you reach with `ssh <name>` and a key, on your tailnet as your own user. Check changes nothing there." Give the field a placeholder such as "build-box".

3. **major. The main button is on the wrong side** (`Sheet:434-438`; `a802-ready.png`, `a802-failed-step.png`). Install (main style) sits left of Close. The archive sheet (Cancel | Archive) and the pair sheet (Deny | Allow) both put the main button at the right edge. Fix: Close on the left, Install at the right edge.

4. **major. The pass or fail state cannot be heard** (`Sheet:552`). The status symbol has `accessibilityDescription: nil`, and it is the only thing that says pass, fail, optional or running. The text of a passing check is a bare value ("ok", "sudo", "missing sudo"), so VoiceOver cannot tell which checks fail. Fix: give a description for each `IconState` ("Passed", "Failed", "Optional, not found", "Running"), or set a row label of the form "<name>: failed. <text>".

5. **major. Failing checks can sit below the fold** (`a802-not-ready.png`, `a802-ready.png`). With about 14 checks, the list shows about 10. In `a802-not-ready`, git and gh (required, failing) are hidden. If only `gh` fails, the owner sees all green, Install off, and no reason in view. The overlay scroller hides itself. Fix: when the end is not ready, show one line above the list ("2 checks must pass before Install: root, gh."). Or scroll to the first failing required row. Keep the rows in the tool's order: the existing test checks that.

## Minor

6. **minor. Problem texts are not plain English, and some dump raw errors.**
   - `Sheet:856, 913`: "The install stopped at the step install." Quote the step name: "…at the step “install”."
   - `Sheet:911`: "The tool did not start: \(cause)" has no final period.
   - The cause is A808's `String(describing: error)`, an NSError dump (`Error Domain=NSCocoaErrorDomain Code=4 … UserInfo={…}`). The picture `a802-failed-start` uses a friendly cause that the real tool never gives.
   - `Sheet:807, 853, 903` interpolate raw Swift errors (for example `badURL("ws://…")`).

   Fix: fixed sentences ("Pitwall could not start its install tool. Install the app again."). Send the cause to the log.

7. **minor. When SSH fails, every "Not checked" row has a red cross** (`a802-ssh-fails.png`, `Sheet:528`). That is 12 errors drawn for one cause. Fix: when the `ssh` check failed, draw the other rows with a muted dash in `mute`.

8. **minor. The login hint shows literal backticks**: "run \`claude\`" (`a802-installed.png`, `Sheet:312`). Keep the model string, which the test pins. In the view, draw `claude` in mono without the backticks, or ask the lead to drop the backticks from the 5.5 text.

9. **minor. An update looks like a new install** (`a802-update-ready.png`). Nothing says the machine is already a host and that its record stays. Fix: when `existing != nil`, add "· already in Pitwall as <existing.name>" to the found line, or label the button "Update".

10. **minor. The layout jumps** (`Sheet:370-372`; `a802-checking.png` against `a802-checks.png`). Check changes width with "Checking…", so the field shrinks. Install does the same with "Installing…". Fix: width each button to its widest title.

11. **minor. Copy and the check names are a little off** (`Sheet:646-650`, `a802-not-ready.png`).
    - Copy is centered on the first line of the text, not on the command box it copies. Fix: center it on the command box.
    - The mono name sits about 1 pt below the baseline of the text (ssh/ok). Fix: align on the baseline.

12. **minor. More accessibility gaps** (`Sheet:249-261, 563-566`).
    - The field has no accessibility label: the "SSH name" text is not tied to it.
    - Every Copy button reads only "Copy".

    Fix: `nameField.setAccessibilityLabel("SSH name")`, and on each Copy button `setAccessibilityLabel("Copy the command of <name>")`.

13. **minor. A failed read of the host list leaves Install on** (`Sheet:804-808` with `canInstall` at `Sheet:123`). If the hosts file cannot be read after a ready probe, the sheet goes to `failed` and keeps `end.ready`, with `existing` still nil. So Install is on, and it runs `install --device-name` (a new device) for a machine that may already have a record. Fix: clear `model.end` before `fail` there.

14. **minor. Two extra tests are weak** (`Tests/PitwallMacUITests/A802ExtraTests.swift`).
    - The "no token in a picture" check (line 270) is vacuous: no model given to `picture()` ever met a credential. Fix: after a scripted install with a credential, render `AddMachineSheet(model: controller.model)` and check that `shownText` does not contain the token.
    - `a802_everyColorTaken` only checks "one of the list" for the fifth record, and never checks a freed color in the middle. Fix: expect `colors[0]`. Add a case where colors 0 and 2 are taken and expect color 1.

15. **minor, for the lead. The `turns` failure has no way forward in the sheet** (5.1, `a802-failed-step.png`). The text says "Install again with --now", but Install runs again without `--now`. `MachineCommand` has no `now` (A808). The command to copy needs a `pitwall` on the PATH, which the app does not install, and it would add no record (no `--device-name`). This is not A802's to fix alone.
