# A957: what the screen watcher found

The watcher is in `apple/MacApp/Tests/BastionMacUITests/A957ScreenWatcher.swift`. `keepTheMainLoop()` installs it once for the run, the first time a test hosts a view. A window counts as seen when it is ordered in, has an alpha above 0, is more than 2 points each way, and lies on a display. Each finding is an issue at once. Inside the test that caused it, the issue is that test's; otherwise its message names the test, and the run fails as «unknown». The process's last lines say what it read, what it cost, which tests ordered windows in, and which tests asked for the focus.

It looks in four ways:

- **Each order of a window**: it wraps `-[NSWindow orderWindow:relativeTo:]`, which runs inside the test that orders, so it knows that test. It checks the window there, as AppKit has it and as the window server lists it.
- **The window server's list**: it reads this process's on-screen windows every 0.1 s, on a queue of its own.
- **AppKit's windows**: it checks them every second, on the main thread.
- **The focus**: it wraps `NSApp.activate`, and watches for the app becoming active.

## The runs

- **The whole suite, once** (`/tmp/a957-whole.log`, 04:29 to 04:36, while the lead's train 4 gate also ran; load about 130 to 225). Its last line: `✘ Test run with 951 tests in 6 suites failed after 415.108 seconds with 17 issues (including 3 known issues)`.
  - **No window or activation, but blind.** It found 0 windows and 0 activations. That version read only the window server's list, which shows none of the test process's windows. The process runs with the activation policy "prohibited" (2). A window it orders in shows in AppKit (`isVisible`, alpha 1, a frame on the display), but the window server has no entry for it. So that run could not see a window. AppKit's view was added after it.
  - **The 17 issues are not the watcher's.** They are the two `a935_` log-stream tests of `A926TokenTests.swift`, which A945b/d holds: "the log stream ended (status 0) before a935 end of the run", 12 «unknown» issues and 2 failed tests.
- **Every test that reaches code which shows a window or takes the focus, with AppKit's view** (`/tmp/a957-candidates.log`). The filter was `a934b_|a934_|a406_|a931_|a933_|a922_|a713a_|a926_|a916_|a917_|a35_|a957_`. I chose these files by searching the tests for `AppModel(config:`, the palette and search menus, the host chip, the status bar's menus, the device card panel, the Settings window, and alerts. A real `NSMenu.popUp` or `runModal` would block its test, so no passing test reaches one. Before the fix below, it found the `a35_` window. After the fix: `✔ Test run with 119 tests in 1 suite passed after 55.590 seconds`, with 0 windows and 0 activations.

## Findings

| Test | File | Window or activation | State |
|---|---|---|---|
| `a35_theReviewOfAWorkspaceOnARealEngine` | `A35EngineTests.swift` (no card holds it) | `NSWindow` “toulouse” at (204, 189, 1512, 945), alpha 1, on the display. This is the app's dock window, ordered in by `AppModel.wireNotifier` (`makeKeyAndOrderFront`) when the test clicks the notification (`poster.onOpen`). The same click calls `NSApp.activate(ignoringOtherApps: true)`. It took no focus, because the policy is "prohibited". | **Fixed.** Before the click, the test moves its window off every display, at alpha 0, ignoring the mouse, and orders it out at the end. It also checks that the click did bring the window in front (`window.isVisible`). |

Not a finding: `a917_commandCommaOpensSettingsAndAThemePickedThereChangesTheDockWindowAtOnce` orders the shared Settings window in twice. It sets alpha 0 and ignores the mouse first, and has no `await` between taking the window and the click. So nothing is seen, and no other test can swap the shared window in between. It tests ⌘, as the app has it, which can only go through the shared window.

## For the lead to route (source files)

1. **`AppModel.wireNotifier`** (`AppModel.swift` about 380): a click on a notification calls `NSApp?.activate(ignoringOtherApps: true)` and `host.window?.makeKeyAndOrderFront(nil)` directly. A test cannot stop either. Under a "regular" policy, a test would take the owner's focus. Fix: put both behind a closure of `AppModel`, as `UsageController.bringForward` does since A928b. Let tests give their own, and change `a35_theReviewOfAWorkspaceOnARealEngine` to give one in place of moving its window off the displays.
2. **Paths no test reaches today.** Each would now be a finding at the gate:
   - `SettingsWindowController.show/open(page:)`: these use the shared window. Tests must take a private `SettingsWindowController(style:)`, or a closure of the opener. `UsageController.openPage` already lets a test give one.
   - `SearchMenu` and `PaletteMenu`: `dockWindow.window?.makeKeyAndOrderFront(nil)`.
   - The device card panel: `AppModel` about 2320, `panel.orderFrontRegardless()`.
   - The color panel: `SettingsModel.pickColor`, `panel.orderFront(nil)`.
