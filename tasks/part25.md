# Part 25: the plan, the cards and their tests

**Draft of 1 Dec 2026, for the lead.** The contract is `CONTRACTS-25.md`, beside this file. When it is accepted, it moves to the root, and the cards move to `tasks/`. Card IDs and the part number were checked against every workspace in `~/conductor/workspaces/ide/` on 1 Dec: there is no `CONTRACTS-25`, and no `S25xx`, `A25xx` or `I25xx`. The old cards `A25a` and `A25b` test with `a25a_` and `a25b_`, so they do not collide with `a2501_`.

## 1. The order

| Wave | Card | Who | Needs | Touches |
|---|---|---|---|---|
| 0 | the owner's yes on the open decisions (section 4) | owner | — | — |
| 1 | **S2501** the release, the signature, Sparkle, the skeletons | lead | 0 | workflows, scripts, `project.yml`, the app target, skeletons, tests |
| 2 | **A2501** "Restart to update" | builder | S2501 | `Updates/`, `StatusBar/AppStatusSource.swift`, `Fixture/DockFixture.swift` |
| 2 | **A2502** the swap of the Local engine waits, and comes back | builder | S2501 | `Hosts/LocalEngine.swift`, `Hosts/LocalSwap.swift`, `AppModel.swift` (the notice only) |
| 3 | **I2501** the owner's steps, the dry run, the first release, the check from end to end | lead, with the owner | A2501, A2502 merged; owner at the 16 | secrets, `project.yml` (`SUPublicEDKey`), `main` |

A2501 and A2502 touch different files, so they run at the same time. Steps 1 to 3 of 9.1 (the secrets and the key) can happen during wave 2, so the dry run follows at once.

## 2. The cards

### S2501 The release of the Mac app, its signature, and Sparkle (lead)

Part 25 (`CONTRACTS-25.md` sections 1 to 4). Writer: the lead, outside the sandbox, because it needs the network for Sparkle and xcodebuild.

**Files:**
- `.github/workflows/engine-release.yml`: becomes `name: Release`, with the jobs `engine` and `mac` (section 2).
- `.github/scripts/mac-release.py` (new): `number`, `appcast` and `selftest`, with the standard library only.
- `apple/MacApp/sign-app.sh` (new, section 3).
- `apple/MacApp/project.yml`:
  - the Sparkle package and its dependency;
  - the Info.plist keys of 4.2, with `SUPublicEDKey` left empty until I2501;
  - `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` set to `"0"`.
- `apple/MacApp/Info.plist`: generated again.
- `apple/MacApp/Sources/BastionApp/Updater.swift` (new, `#if canImport(Sparkle)`) and `main.swift`: the updater on the standard path only, About Bastion, Check for Updates….
- `deploy/build-app.sh`: version 0, signs through `sign-app.sh`, the new message (3.6).
- `LICENSES.md`: the Sparkle row.
- `scripts/gate.sh`: the step `python3 .github/scripts/mac-release.py selftest`.
- `apple/BastionKit/Sources/BastionKit/Limits.swift`: `localSwapRetry`.
- **Skeletons**, each body `notBuilt("A2501")` or `notBuilt("A2502")`:
  - `BastionMacUI/Updates/AppUpdates.swift`, with a real `init()` and stored properties, so that `AppModel.updates` is safe;
  - `Hosts/LocalSwap.swift` (`runningTurns`, `decide`);
  - `LocalEngine.failedBuild`.
- `AppModel.updates` (a stored `AppUpdates`).
- The acceptance tests of A2501 and A2502, failing. `tasks/xfail.txt` lists both cards until they merge.

**Rules:**
- No skeleton is reached at run time before its card merges. Nothing calls `AppStatusWords.update`, and the updater calls `looksByItself` and `versionLine` only on a background check or a click. No release happens before I2501.
- The engine job's new first step leaves part 24 unchanged when the engine changed.

**Done when:**
- `scripts/gate.sh` passes in full.
- `deploy/build-app.sh` gives an app where:
  - `codesign -dv --verbose=4` shows `flags=0x10000(runtime)`, `TeamIdentifier=C92DPD8ME2` and a `Timestamp=` for the app, both helpers, `Autoupdate`, `Updater.app` and the framework;
  - `Sparkle.framework/Versions/B/XPCServices` is gone;
  - `CFBundleVersion` is `0`.
- That app opens on the 16 and reads its tokens with no Keychain prompt.

### A2501 "Restart to update" in the status bar

Part 25 (`CONTRACTS-25.md` sections 4.3, 4.4 and 5). Writer: an Opus 5.5 sub-agent. Needs: S2501.

Read first: `AGENTS.md`; `CONTRACTS-25.md` sections 4 and 5; the web's item `update` in `testing-ui/app/variants/statusbar/items.tsx` (lines 304 to 317) and `catalog.ts`; `StatusBar/AppStatusSource.swift` (`AppStatusState`, `AppStatusWords`, `AppStatusActions`, `addWork`); `StatusBarCatalog.swift`; `Fixture/DockFixture.swift`; the tests `A933StatusBarTests.swift` and `A2203StatusBarLooksTests.swift`, for how a bar is tested and drawn.

**Files this card owns:**
- `apple/MacApp/Sources/BastionMacUI/Updates/AppUpdates.swift` (the bodies of the skeleton);
- `apple/MacApp/Sources/BastionMacUI/StatusBar/AppStatusSource.swift`: `AppStatusState.update`, `AppStatusActions.restartNow` and `.restartWhenIdle`, `AppStatusWords.update`, the feed from `model.updates`, and the local `working` count given to `AppUpdates`;
- `apple/MacApp/Sources/BastionMacUI/Fixture/DockFixture.swift`: the sample item;
- new tests `apple/MacApp/Tests/BastionMacUITests/A2501*Tests.swift`.

Nothing else. If the job needs another file, stop and say which and why.

**Acceptance tests (`a2501_`), written by S2501:**

| Test | Asserts |
|---|---|
| `a2501_noUpdateNoItem` | With no update ready, the bar's items hold no `.update`. |
| `a2501_theItemSaysTheWebWords` | The ready version `13`, with hosts "This Mac" (local) and "14": text "Restart to update", detail "13", tone `accent`, the tooltip, the menu title "Bastion 13 is ready", rows "Restart now" / "Chats on 14 go on" and "Restart when idle" / "When no agent works on this Mac". Two other hosts give "Chats on 14 and Studio go on"; none gives "Chats go on". |
| `a2501_restartNowRunsTheBlockOnce` | The block runs once. A second "Restart now" after a cancelled quit runs it again. |
| `a2501_restartWhenIdleWaitsForThisMac` | Local `working` 1: the block does not run, and the row shows as chosen. Another machine's `working` 3 changes nothing. Local 0: the block runs once. |
| `a2501_restartWhenIdleAtOnceWhenIdle` | Local `working` 0 when chosen: the block runs at once. |
| `a2501_aNewerUpdateReplacesTheReadyOne` | Ready 13, then 14: the item says 14, and only 14's block runs. |
| `a2501_aHandBuildDoesNotLookByItself` | `looksByItself`: "0" and "" are false; "1" and "13" are true. |
| `a2501_theVersionLine` | `versionLine("13", "c4104cf2de7c")` is "13 (c4104cf2de7c)". With no engine build: "13". |
| `a2501_theFixtureBarShowsTheItem` | The fixture's bar holds the item with `0.5.1`. It writes `apple/MacApp/.build/shots/a2501-update.png`: the bar and the item's open menu, in the Graphite and the Notion looks. |

**Done when:**
- `scripts/gate.sh A2501 --swift` passes.
- You looked at both pictures and compared them with the web's bar (testing-ui, the status bar variant, with the item `update` on).

**Notes:**
- A2501 owns the words, and the web's are the reference.
- "Restart when idle" counts only the machine with `isLocal`. A restart of the app does not stop the chats of the 14.

### A2502 The swap of the Local engine waits for the turns of This Mac, and comes back

Part 25 (`CONTRACTS-25.md` section 6). Writer: an Opus 5.5 sub-agent. Needs: S2501.

Read first: `AGENTS.md`; `CONTRACTS-25.md` section 6; CONTRACTS-24.md section 4.3; `engine/cli/src/update.rs` (`running_turns` and its test); `Hosts/LocalEngine.swift` (`startService`); `Hosts/LocalService.swift`; `apple/MacApp/Tests/BastionMacUITests/E32LocalServiceTests.swift` (how a real LaunchAgent is tested, behind `BASTION_E32_LAUNCHD=1`); `AppModel.swift`, `notice(_:)` and where `localEngine.start` is awaited.

**Files this card owns:**
- `apple/MacApp/Sources/BastionMacUI/Hosts/LocalEngine.swift`;
- `apple/MacApp/Sources/BastionMacUI/Hosts/LocalSwap.swift` (the bodies of the skeleton);
- `apple/MacApp/Sources/BastionMacUI/AppModel.swift`: only the notice of 6.3 after the start;
- new tests `apple/MacApp/Tests/BastionMacUITests/A2502*Tests.swift`.

**Acceptance tests (`a2502_`), written by S2501:**

| Test | Runs | Asserts |
|---|---|---|
| `a2502_theTurnsOfAList` | always | The cases of `running_turns` in `update.rs`: `running` and `starting` count, and `idle`, `waiting`, a short line and an empty list do not. |
| `a2502_theDecision` | always | `LocalSwap.decide(installed:bundled:turns:)`. The same build keeps the engine. A different build with turns 2 waits. Turns 0, or turns unknown (the list failed), swaps. |
| `a2502_theSwapWaitsForATurnOfThisMac` | launchd | The installed `bastion` is a wrapper whose `chat list` prints the file `<root>/turns`. With "c1 running x", a start with a new build replaces nothing, and the engine keeps running with its terminal. After the file is emptied and `swapRetry` (a short value through `LocalEngineConfig`, as `RestartWaits` in Rust), `bin/bastiond --build` is the new build, and the shell of the terminal still lives. |
| `a2502_theEngineOfBeforeIsKept` | launchd | After a swap, `bin/bastiond.prev --build` is the old build. |
| `a2502_theEngineOfBeforeComesBack` | launchd | The new "engine" is a script that ends at once. `start` returns the record, the old build runs again, and `failedBuild` is the new build. |
| `a2502_aTryIsNotAService` | always | With `--root` (no service), nothing of the swap runs. This is a child process, as in E32. |

**Done when:**
- `scripts/gate.sh A2502 --swift` passes. The lead runs the launchd tests with `BASTION_E32_LAUNCHD=1` outside the sandbox before the merge, and so do the E32 tests.

**Notes:**
- `swapRetry` is a field of `LocalEngineConfig` that defaults to `Limits.localSwapRetry`. Tests make it short. This is the only new option.
- A swap that waits runs in a `Task` of the actor, and ends when the actor ends.
- Log with `Logger` (category `local-engine`). Never log a token.

### I2501 The first release and the check from end to end (lead, with the owner)

Part 25 (`CONTRACTS-25.md` sections 9 and 11.2). Writer: the lead. Needs: A2501 and A2502 merged into the part branch, and the owner at the 16 for steps 1 and 3 of 9.1.

1. **Steps 1 to 3 of 9.1:** the Developer ID secret, the EdDSA key and its secret, and the public key in `project.yml`.
2. **The dry run** (11.2 step 1) on the part branch. The run must use the branch's copy of `engine-release.yml`: check it in the run's "Workflow file" view. Then download the run's zip, open it on the 16 from a folder in `/tmp`, and check that About says the next N. Do not install it.
3. **The merge** to `develop`, then to `main` as on 29 Nov. Then 11.2 steps 2 to 9.
4. **Write down** the measured times (2.8), the zip's size, and anything that differed from the contract. Update the contract.
5. **A short note for the owner:** what he does from now on (nothing), what he sees (section 7), how a bad version is withdrawn (section 8).

## 3. The selftest of `mac-release.py`

| Case | Expects |
|---|---|
| `number`, no tag | 1 |
| `number`, tags `mac-1`, `mac-12`, `v40`, `mac-x`, `mac-007` | 13 (only `mac-<digits>`; `007` is 7) |
| `appcast`, a plain case | parses with `xml.etree`; the Sparkle namespace; `sparkle:version` and `shortVersionString` = N; `minimumSystemVersion` `14.0.0`; the enclosure's `url`, `length`, `type`, `sparkle:edSignature`; `pubDate` in RFC 2822 form; `fullReleaseNotesLink` |
| `appcast`, notes with `<b>`, `&`, `]]>` and a quote | the text comes back the same after parsing |
| `appcast`, a signature that `sign_update` printed (`sparkle:edSignature="…" length="…"`) | both values taken from that text |
| a signature or length missing | exit 1, with the reason |

## 4. Open decisions, each with its default

These are for the owner. Silence means the default.

| # | Decision | Default (recommended) | Other choice, and its cost |
|---|---|---|---|
| 1 | The Mac app's number | its own counter `mac-<N>` (1.3) | the UTC time as on TestFlight: long, and no sign of order for the owner; or E: impossible, because the app changes without the engine |
| 2 | The engine inside the app | the released `v<E>` programs (1.5) | built from the app's commit: version 0, so a Mac installed from the app would never update itself |
| 3 | The workflows | one workflow with two jobs (section 2) | a second workflow: it cannot wait for the engine's release without polling or `workflow_run`, which needs the file on `develop` and runs twice |
| 4 | Where the feed lives | the pre-release `mac-feed` (1.1): no setup | GitHub Pages: atomic and on a CDN, but the owner turns Pages on, and there is one more action |
| 5 | What the owner sees | the web's "Restart to update" item, and install at quit (section 5) | Sparkle's own window, "A new version is available": it covers his work |
| 6 | Turning updates off | no setting in part 25 (normal for him; all data on the 14) | Settings → Updates with two switches (TODO 13.1): a page to design on the web first |
| 7 | Keeping the app of before on the 16 | no: GitHub keeps every build, plus the withdraw line (section 8); TODO 13.3 later | a zip copy in `~/Library/Application Support/Bastion Backups/` at each update: about 60 MB and one more step that can fail |
| 8 | A hand build | version 0, and no update by itself (1.4, as part 24) | updated at the next look: the lead's test builds would be replaced within an hour |
| 9 | `bastiond`'s Apple events entitlement | none until 11.2 step 8 shows a need | add it now: harmless, but "only if truly needed" |
| 10 | Sparkle in `Package.swift` | no: `project.yml` only (4.1) | yes: the gate compiles the glue, but every builder's sandbox then needs Sparkle's download |
| 11 | Sparkle's XPC services | removed (3.1; Sparkle's own advice for an app that is not sandboxed) | kept: two more items to sign |
| 12 | `SUVerifyUpdateBeforeExtraction` | off (4.2) | on: the archive is checked before it is opened, but a lost EdDSA key can then only be replaced through a DMG |

## 5. Risks

1. **No window server on GitHub's Mac.** If `--fixture --screenshot` cannot draw there, the dry run shows it. Then that check is dropped in the workflow, and the contract says so.
2. **The hardened runtime and loginwindow's Apple event** (3.2). Apple does not document it. 11.2 step 8 watches it. The way out is one entitlement.
3. **Quarantine.** The Local engine's programs are copied out of the bundle with their extended attributes, so a quarantined helper would be a quarantined Local engine. The first install uses `gh` (no quarantine). 11.2 step 5 checks that a Sparkle update leaves none. If one is found, A2502's swap clears `com.apple.quarantine` on the copies, which the app already trusts.
4. **A certificate revoked by another pipeline.** FitFight's lane revokes certificates, so the lead checks its list once (9.1 step 6).
5. **The Developer ID ends on 27 Dec 2027.** It goes on the owner's calendar (9.1 step 7).
6. **The first notarization of a 148 MB app** may be slow or answer `Invalid` for something no check here sees. The dry run happens before the merge for this reason.
7. **The EdDSA private key.** It lives in the 16's login keychain and in a secret that cannot be read back. If the 16 is lost, Sparkle accepts one change of key in an update that keeps the same Developer ID [S5], so the way out exists, but it costs one manual release.
8. **`queue: single` concurrency.** A burst of pushes builds only the newest, which is wanted. A run that waits is cancelled, not failed.

## 6. What was checked for this draft (1 Dec 2026)

- **The repository** is public, its default branch is `develop`, and its releases are `v1` to `v3` (v3 is the latest). Its secrets are `APPLE_TEAM_ID` and the three App Store Connect keys (`gh`).
- **The app installed on the 16:** 148 MB, of which 111 MB is the program and 36 MB the helpers. `CFBundleVersion` is 1. It is signed by the team `C92DPD8ME2` with no runtime flag and no timestamp (`codesign -dv`).
- **The 14 reads** `RELEASES_URL` = `…/releases/latest` and stops on a tag that is not `v<N>` (`engine/core/src/lib.rs`, `engine/cli/src/update.rs`, `release_number`).
- **The Local engine** is replaced at the app's start by rename, and its engine is restarted with no wait for turns (`LocalEngine.startService`). The Keeper lives on. The labels are `com.marclamy.bastion.local` and `.local.keeper`, against the host's `com.marclamy.bastion.engine`.
- **`bastion machine install`** copies `Contents/Helpers/bastiond` to a new Mac (`programs_for`), and `machine.sh` signs it again with no runtime flag.
- **The web already designs** the item `update` (`items.tsx`). The Mac catalog has it, and no source fills it.
- **The revoke script's `KINDS`** has no Developer ID kind.
- **The Mac `project.yml`** sets `CFBundleVersion` to a fixed `1` (the phone uses `$(CURRENT_PROJECT_VERSION)`), and `ENABLE_HARDENED_RUNTIME: NO`.
- **The engine uses no Keychain, AV, `dlopen` or NSAppleScript.** It runs `/usr/bin/osascript` for the restart only.
