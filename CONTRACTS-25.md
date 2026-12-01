# Bastion: contract of part 25, the Mac app updates itself

**Accepted by the owner on 1 Dec 2026 ("go!"), with every default of PLAN section 4.**

**What it builds.** What the owner asked on 1 Dec 2026 (`notes/2026-11-29-owner-notes-batching.md`, bt-2): "I don't want to run deploy, build, Mac, whatever. I just want to update on my Mac normally." Part 24 made the 14's engine and the iPhone follow `main`, and left the Mac app out. Now a push to `main` also builds the Mac app on GitHub. GitHub signs it with the owner's Developer ID, Apple notarizes it, and it is published with a Sparkle feed. The app on the 16 looks at the feed by itself and downloads in the background. Then it shows "Restart to update" in its status bar. If the owner never clicks it, the update installs at quit. The Local engine inside the app changes only when no chat on This Mac runs a turn.

**Left for later.** The owner said "no need to think about versioning now" (up-9), and `docs/TODO.md` section 13 holds these: a copy of the app of before on the Mac, and "Install this version" (13.3); the changelog and the list of versions (13.2); Settings → Updates and Settings → About (up-1); channels; delta updates; an Intel build.

**Cards.** S2501 (lead): sections 1 to 4, and the skeletons. A2501: section 5. A2502: section 6. I2501 (lead, with the owner): section 9 and the check of 11.2. The plan is `PLAN-25.md` beside this file.

## 1. The releases

| | Engine (part 24) | Mac app (this part) | The feed |
|---|---|---|---|
| Tag | `v<E>` | `mac-<N>` | `mac-feed`, made once |
| Title | `Bastion <E>` | `Bastion for Mac <N>` | `Bastion for Mac: the feed` |
| Files | `bastion-engine-<E>-macos-arm64.tar.gz` and its `.sha256` | `Bastion-<N>.zip` and `appcast.xml` (this release's feed) | `appcast.xml`, replaced at each Mac release |
| GitHub flags | latest | pre-release, `--latest=false` | pre-release, `--latest=false` |
| Read by | the 14 (`bastion update`) | Sparkle, through the feed | Sparkle (`SUFeedURL`) |

1. **The feed's URL never moves:** `https://github.com/slooowshutter/bastion/releases/download/mac-feed/appcast.xml`. It is `SUFeedURL`.
2. **The 14 never sees a Mac release.**
   - It reads `/releases/latest`, which is "the most recent non-prerelease, non-draft release" [G1]. Every Mac release, and the feed too, is a pre-release with `--latest=false`, and "prereleases cannot be set as latest" [G1].
   - A Mac tag never starts with `v`. A Mac release named `v…` would break the 14, because `release_number` would fail and every look would end in an error.
   - Part 24's workflow reads only `git tag --list 'v[0-9]*'` and the range `v<last>..HEAD`, so it skips the `mac-*` tags.
3. **The number N** is the highest tag `mac-<N>` plus one, starting at 1.
   - It is both `CFBundleVersion` and `CFBundleShortVersionString`, so the owner sees "Bastion 13".
   - Sparkle compares `sparkle:version` with `CFBundleVersion` part by part, as numbers, and never offers a lower one [S4].
   - The tag is made only at the publish step. A failed run therefore uses no number, and no number repeats.
   - Why not the UTC time, as TestFlight uses? N is short enough to say, and it follows the same rule as `v<E>`.
4. **A hand build is version 0.** This covers `deploy/build-app.sh`, Xcode and the gate. `project.yml` sets `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` to 0, and only the workflow passes N. As for the engine (CONTRACTS-24.md 4.3), a hand build stays where it is: it never looks by itself, and Check for Updates… installs the newest (4.3).
5. **The engine inside `mac-<N>` is the release `v<E>`**, with its two programs as the 14 takes them. That is the engine of this push when the engine changed, else the last one. So three engines are one build with a real number: the 16's Local engine, the 14's engine, and the engine that `bastion machine install` copies from the app to a new Mac (`machine_install.rs`, `programs_for`). A Mac installed from the app then updates itself. With version 0 it never would (CONTRACTS-24.md 4.3).
6. **Every release stays.** Nothing deletes one: the releases are the way back (section 8).
7. **The notes of `mac-<N>`** are the subject of each commit since `mac-<N-1>` (first parent), at most 16 KiB, cut at a line, as in part 24.

## 2. The workflow

`.github/workflows/engine-release.yml` becomes the release of both, with `name: Release`. The file keeps its name, because a run by hand on a branch needs the workflow on the default branch (`develop`) [G4], and this file is there already.

1. **When it runs:** on a push to `main` that touches `engine/`, `proto/`, `deploy/`, `rust-toolchain.toml`, `apple/MacApp/`, `apple/BastionKit/`, this workflow or `.github/scripts/mac-release.py`, but not `apple/*/Tests/`. And by hand. `apple/PhoneApp/` stays TestFlight's.
2. **One run at a time:** the group `engine-release`, with `cancel-in-progress: false`. A third push replaces the run that waits [G3]. The newest commit wins, and no number is skipped.
3. **Job `engine`** runs on `main` only, as in part 24.
   - First a new step: when nothing under `engine/`, `proto/`, `deploy/` or `rust-toolchain.toml` differs from the last tag `v<E>`, the job releases nothing and keeps E. A change to the app alone therefore never restarts the 14's engine.
   - Otherwise it runs the steps of CONTRACTS-24.md section 1, unchanged.
   - Its output `version` is E.
4. **Job `mac`** has `needs: engine` and also runs when `engine` was skipped, but not when it failed. It runs on `macos-26`, with `timeout-minutes: 60` and `contents: write`. Each secret goes only to the steps that use it, as in `ios-testflight.yml`, so brew never sees one. The steps run in this order, and any failure ends the run:
   1. `python3 .github/scripts/mac-release.py selftest`. Then each secret of 9.2 must be set; if one is missing, the run fails and names it.
   2. N (`mac-release.py number`, from the `mac-*` tags), the build (HEAD, 12 characters), and the last `mac-<N>` for the notes.
   3. **The engine.** `gh release download` gets the two files of `v<E>`. The SHA-256 must match, and `tar` must give exactly `bastiond` and `bastion`. They go into `engine/target/release/`, where the post-build script of `project.yml` takes them. `bastiond --version` must say E.
   4. **The build.** `brew install xcodegen`, `xcodegen generate`, then `xcodebuild -project Bastion.xcodeproj -scheme Bastion -configuration Release clean build`, with `MARKETING_VERSION=<N> CURRENT_PROJECT_VERSION=<N>` and a derived data folder in `$RUNNER_TEMP`.
   5. **The keychain.** A new keychain in `$RUNNER_TEMP` with a random password. It gets the Developer ID from the secret and Apple's G2 intermediate (`https://www.apple.com/certificateauthority/DeveloperIDG2CA.cer`). It joins the search list for this run only [G2].
   6. **The signature:** `apple/MacApp/sign-app.sh <app> <identity>` (section 3).
   7. **The checks before Apple:**
      - `codesign --verify --deep --strict -vv` passes.
      - Every Mach-O in the bundle has the team `C92DPD8ME2` and the flag `runtime`.
      - `CFBundleVersion` is N, and `Contents/Helpers/bastiond --version` is E.
      - The app draws its window: `Contents/MacOS/Bastion --fixture --screenshot <file>` ends with 0 and writes a picture. This is the gate's check (`scripts/gate.sh`, "the app of the bundle draws its window").
   8. **Notarization.**
      - `ditto -c -k --keepParent` zips the app for Apple.
      - `xcrun notarytool submit <zip> --key <p8> --key-id <id> --issuer <issuer> --wait --timeout 30m --output-format json` sends it.
      - The run goes on only on the status `Accepted`. Any other answer puts `notarytool log <id>` into the log and the run's summary, and the run fails.
      - The exit code is not trusted alone: Apple does not document it for `Invalid` [A3].
   9. **The ticket.** `xcrun stapler staple` on the app, then `stapler validate`, then `spctl --assess --type execute -vv`, which must say `Notarized Developer ID`. The stapled app is zipped again, because a zip itself cannot carry a ticket [A2].
   10. **The archive:** `ditto -c -k --sequesterRsrc --keepParent Bastion.app Bastion-<N>.zip` [S3].
   11. **The feed.**
       - Sparkle's `sign_update` (in the package's artifacts, `…/SourcePackages/artifacts/sparkle/Sparkle/bin/`) signs the archive, with the EdDSA key read from standard input (`--ed-key-file -`) [S3].
       - `mac-release.py appcast` writes `appcast.xml` (2.6).
   12. **Publish, on `main` only.**
       - `gh release create mac-<N> Bastion-<N>.zip appcast.xml --target <sha> --title "Bastion for Mac <N>" --notes-file notes.md --prerelease --latest=false`.
       - Then the feed: `mac-feed` is made the first time (pre-release, not latest), and `gh release upload mac-feed appcast.xml --clobber` replaces its file [G1].
   13. **Always, last:** the keychain is deleted, and every key file is removed.
5. **By hand on another branch** (`gh workflow run engine-release.yml --ref <branch>`), `engine` is skipped. `mac` takes the last `v<E>` and runs every step but 12, and the zip is kept as an artifact of the run for 7 days. This proves the signature and Apple's answer before anything merges.
6. **`appcast.xml`** is written by `mac-release.py appcast` with the standard library only. It is one RSS channel with one item:

| Element | Value |
|---|---|
| `title` | `Bastion <N>` |
| `pubDate` | the time of the run, in RFC 2822 form |
| `sparkle:version`, `sparkle:shortVersionString` | N |
| `sparkle:minimumSystemVersion` | `14.0.0` (`LSMinimumSystemVersion`, in three parts as Sparkle asks [S4]) |
| `sparkle:fullReleaseNotesLink` | `https://github.com/slooowshutter/bastion/releases/tag/mac-<N>` |
| `description` with `sparkle:format="plain-text"` | the notes (1.7), escaped as XML text, not CDATA |
| `enclosure` | `url` = `…/releases/download/mac-<N>/Bastion-<N>.zip`, `length`, `type="application/octet-stream"`, `sparkle:edSignature` |

7. **When something fails:**

| Fails | What happens |
|---|---|
| The engine build | The engine of before stays on the 14. `mac` does not run. |
| A secret is missing, or the build, a signature or a check before Apple fails | The run fails and names the step. Nothing is published, and N is not used. |
| Apple answers `Invalid`, or does not answer in 30 minutes | Apple's log goes into the run's summary, and nothing is published. The engine release of this run, if one was made, stays: an app of N-1 and an engine of E work together (CONTRACTS-7.md 2.1). "Re-run failed jobs" or the next push tries again. |
| `gh release create` | Nothing changed for the Macs: the feed still says N-1. |
| The upload of the feed after `mac-<N>` exists | The Macs keep N-1, and the next run publishes N+1. Re-running the job publishes N again, because the tag exists: the lead uploads `mac-<N>`'s `appcast.xml` to `mac-feed` by hand. |

8. **How long it takes:**

| Step | Time | Source |
|---|---|---|
| `engine`, when the engine changed | about 2.5 minutes | measured in part 24 |
| `engine`, when it did not | under 1 minute | checkout only |
| `mac`, the build | 5 to 10 minutes (estimate) | not measured; I2501 measures it |
| Notarization | most "within 5 minutes", "98 percent … within 15 minutes" | [A2] |
| Staple, archive, feed, publish | under 1 minute | |
| Until the 16 has it | at its next look (at most 1 hour), then a download of about 60 MB (estimate: the app is 148 MB today, 111 MB of it the program) | Sparkle's interval (4.2) |

## 3. The signature

1. **One script:** `apple/MacApp/sign-app.sh <app> <identity>`. The workflow and `deploy/build-app.sh` both use it, so a hand build and a release are the same app, but for the number and Apple's ticket. It signs from the inside out, each item once, and never with `--deep` [A1]:

| Item | `--identifier` | Entitlements |
|---|---|---|
| `Contents/Helpers/bastiond` | `com.marclamy.bastion.bastiond` | none |
| `Contents/Helpers/bastion` | `com.marclamy.bastion.bastion` | none |
| `Contents/Frameworks/Sparkle.framework/Versions/B/Autoupdate` | Sparkle's | none |
| `…/Sparkle.framework/Versions/B/Updater.app` | Sparkle's | none |
| `Contents/Frameworks/Sparkle.framework` | Sparkle's | none |
| `Bastion.app` | `com.marclamy.bastion.mac` | none |

   - Every item is signed with `--force --options runtime --timestamp --sign <identity>`.
   - First, Sparkle's `Versions/B/XPCServices` is removed. An app that is not sandboxed "may choose to remove these services" [S2].
   - At the end, the script fails if any Mach-O in the bundle lacks the team or the flag.
   - Entitlements are never kept from the build, so no `get-task-allow` can stay [A1].
2. **The hardened runtime, with no exception.** Notarization wants it on every executable, the helpers included [A1]. The checks found no entitlement that is needed:
   - **The app:** no JIT and no plug-in. It loads no library of another team: SwiftTerm and SwiftProtobuf are linked in, and Sparkle is signed with the team. It uses no microphone, camera or Apple event (a grep of `apple/MacApp/Sources` and `apple/BastionKit/Sources`).
   - **`bastiond`:** it links system libraries only. A PTY (`forkpty`) and the programs it starts need no entitlement: none of the runtime's exceptions is about making processes [A4].
   - **`bastiond` and Apple events:** it asks loginwindow to restart through `/usr/bin/osascript` (card E1903, `restart.rs`). osascript is Apple's program, and loginwindow needs no consent. Apple does not say whether a hardened parent needs `com.apple.security.automation.apple-events` here [A4]. Check 11.2 step 8 tests it. If it fails with -1743, that one entitlement is added to `bastiond`, and nothing else.
   - **`disable-library-validation`:** not needed, because nothing loads code of another team.
3. **A secure timestamp, always** (`--timestamp`): notarization wants it [A1]. `build-app.sh` loses `--timestamp=none`, and so needs the network to sign.
4. **What changes once, when the signature changes:**
   - **The Keychain:** nothing. `build-app.sh` has signed the app with the Developer ID since 27 Nov, and a later build of the same team reads the tokens with no prompt [A5].
   - **The Local engine's privacy grants** (Full Disk Access, folders): today they belong to the signature `Bastion Engine Signing`. macOS keys a grant on the designated requirement [A5], so it asks once more after the first release. After that it never asks again, because a Developer ID requirement holds only the team and the identifier, the same for every build.
   - **A host is not touched.** `bastion machine install` copies the programs, and `machine.sh` (`sign`) signs them again on that host with its own certificate and no `runtime` flag.
5. **Who signs.** The workflow uses the Developer ID from the secret. `build-app.sh` uses the Developer ID of the login keychain, as today. A Mac with no Developer ID gets an ad-hoc signature with no runtime: a build for that Mac alone, and `build-app.sh` says so.
6. **`deploy/build-app.sh`** keeps version 0 and signs through `sign-app.sh`. Its message stops sending the owner to `deploy-host.sh`, because that would make the 14 a dev build (CONTRACTS-24.md section 6). It names `cargo build --release -p bastion-cli` with `BASTION_BUILD` set to the commit.
7. **Our own revoke script** (`.github/scripts/revoke-stale-certificates.py`, `KINDS`) must never list a Developer ID kind. Revoking that certificate stops every signature.

## 4. The app and Sparkle

1. **Sparkle 2.10.1** (25 Oct 2026, the newest stable; MIT; macOS 12 and later) [S1]. Its URL is `https://github.com/sparkle-project/Sparkle`, its product `Sparkle`, and it is a binary XCFramework.
   - It goes **only in `apple/MacApp/project.yml`**: `packages: Sparkle: {url: https://github.com/sparkle-project/Sparkle, exactVersion: 2.10.1}`, and the target `Bastion` depends on it. Xcode embeds `Sparkle.framework` in `Contents/Frameworks`.
   - It is **not in `Package.swift`**. `swift build`, `swift test` and `swift run BastionApp --fixture` stay without it, so a builder's sandbox (no network) and the gate need nothing new.
   - The only code that names Sparkle is `Sources/BastionApp/Updater.swift`, inside `#if canImport(Sparkle)`. The SwiftPM build leaves it out, while the gate's xcodebuild step, `build-app.sh` and the workflow compile it.
   - `LICENSES.md` gets the row `| sparkle | 2.10.1 | MIT | The Mac app bundle (project.yml), not Package.swift |`. The pin lives in `project.yml`, because the Xcode project and its resolved file are generated and not committed.
2. **Info.plist**, through the `info` of `project.yml` (the committed `Info.plist` is generated again):

| Key | Value |
|---|---|
| `CFBundleShortVersionString` | `$(MARKETING_VERSION)` |
| `CFBundleVersion` | `$(CURRENT_PROJECT_VERSION)` (today it is a fixed `1`) |
| `SUFeedURL` | the feed (1.1) |
| `SUPublicEDKey` | the public EdDSA key (9.1, step 3) |
| `SUEnableAutomaticChecks` | `YES`: no question at the second start [S2] |
| `SUAutomaticallyUpdate` | `YES`: it downloads in the background and installs at quit |
| `SUScheduledCheckInterval` | `3600`, Sparkle's minimum [S2] |

   Two things are not set. `SUVerifyUpdateBeforeExtraction` stays off: with it on, a lost EdDSA key could only be replaced through a DMG [S5]. The XPC services stay off too: "Applications that are not sandboxed should not customize" them [S2].
3. **The updater** (`Updater.swift`) is an `SPUStandardUpdaterController`. Only the app that people run starts it: never with `--fixture`, `--root` or `--add-host`. Its delegate:
   - `updater(_:mayPerform:)` throws for `.updatesInBackground` when `AppUpdates.looksByItself(bundleVersion:)` is false, which means version 0. A check by hand (`.updates`) always runs [S6].
   - `updater(_:willInstallUpdateOnQuit:immediateInstallationBlock:)` gives the item's `displayVersionString` and the block to `model.updates.ready(version:install:)`, and returns `true`. The app then shows the update itself, and Sparkle shows no window and no week-old reminder. Sparkle "will always attempt to install the update when the app terminates" [S6].
   - An error in a check that Sparkle made by itself is logged (`Logger`, subsystem `com.marclamy.bastion.mac`, category `updates`), never shown. Sparkle shows the errors of a check by hand.
4. **The menu Bastion** gets two items, above the items of today:
   - **About Bastion:** the standard panel. Its version line is `AppUpdates.versionLine(bundleVersion:engineBuild:)`, for example "13 (c4104cf2de7c)": the number, and the build of the app's engine (`LocalEngine.build`).
   - **Check for Updates…:** Sparkle's `checkForUpdates(_:)`. It shows one of three things: "You're up to date", the new version with its notes, or "ready to install" for one already downloaded.
   - A SwiftPM build has no updater, so it has no Check for Updates….

## 5. What the app shows (A2501)

The web's status bar item `update` (`testing-ui/app/variants/statusbar/items.tsx`, `update`; on in "Calm"; `StatusBarCatalog`) is already in the Mac app's catalog, but no source fills it yet. It gets these words:

| Part | Words |
|---|---|
| text | Restart to update |
| detail | the version, as `13` |
| tone | `accent` |
| tooltip | Bastion 13 is ready. Restart now, or when no agent works |
| menu title | Bastion 13 is ready |
| row 1 | **Restart now**, detail "Chats on 14 go on": the names of the machines that are not This Mac, joined with "and"; "Chats go on" when there is none |
| row 2 | **Restart when idle**, detail "When no agent works on this Mac" |

1. **`AppUpdates`** (`BastionMacUI/Updates/AppUpdates.swift`) is `@MainActor`. It holds the update that is ready (its version and the block) and whether it waits for idle, and nothing else. It never names Sparkle, and `AppModel.updates` holds one.
2. **Restart now** calls the block once. The app quits as with ⌘Q: an editor that is not saved is asked about first. "Keep editing" keeps the app open, and the item stays. Sparkle takes the block again later [S6], then replaces the app and opens it again.
3. **Restart when idle** calls the block once the machine with `isLocal` in the status state has `working` 0, or at once if it has 0 already. The row then shows as chosen. Chats on other machines do not count: they run there, and a restart of the app does not stop them.
4. **A newer update replaces the one that is ready**, with its version and its block. After the restart the item is gone: it lives in memory only.
5. **`looksByItself(bundleVersion:)`** is false for `"0"` and for an empty text, and true otherwise. **`versionLine(bundleVersion:engineBuild:)`** gives the line of 4.4.
6. **The fixture's sample** is `Fixture.statusBarUpdate` (`DockFixture`), with the web's sample version, `0.5.1`. The fixture's bar (`statusBarItems`) stays without it, because the `a932_` tests hold that bar as it is (found by A2501).

## 6. The Local engine of an update (A2502)

Sparkle replaces only the bundle in /Applications. The Local engine runs under launchd from `~/Library/Application Support/Bastion/local/bin` (job `com.marclamy.bastion.local`, card E32). So a restart of the app stops no turn and no terminal.

The one step that can stop a turn is the swap at the next start. In `LocalEngine.startService`, when the build of `Contents/Helpers/bastiond` differs from the installed one, the installed programs are replaced and the engine restarts. Here is what changes:

1. **The swap waits for the turns of This Mac.**
   - While the service runs, the app first runs `<root>/bin/bastion --root <root> chat list` (the installed tool) and counts the chats whose state is `running` or `starting`. The state is the second word of a line, as in CONTRACTS-24.md 4.3 (`running_turns`). `LocalSwap.runningTurns(_:)` is the Swift twin of that rule.
   - While a chat runs a turn, nothing is replaced. The app works with the engine that runs, and tries again every `Limits.localSwapRetry`.
   - If the list cannot be read, the swap goes on and the reason is logged.
2. **The engine of before is kept** as `bin/bastiond.prev` and `bin/bastion.prev`, as on a host (CONTRACTS-8.md 5.6).
3. **The engine of before comes back when the new one does not answer.**
   - If the socket gives no answer within `Limits.handshakeTimeout` after the swap, the two `.prev` programs go back and the engine starts again.
   - If the old engine then answers, `start` returns the record, and `LocalEngine.failedBuild` names the build that did not start. The app shows the notice: "The engine of this update did not start on This Mac. The engine of before runs."
   - If it does not answer either, the app gives today's error (`didNotStart`). Without this step, a broken engine would close the app at every start ("Bastion could not start its engine").
4. **The Keeper is never restarted** (E32). Nothing outside the root changes: `/opt/bastion` and its job `com.marclamy.bastion.engine` belong to `bastion update` (part 24).
5. **This applies to the service only**, on the standard root. A try (`--root`) runs a child engine, as before.

## 7. What the owner sees

| When | He sees |
|---|---|
| A look finds nothing, or downloads an update | nothing |
| An update is ready | the item "Restart to update · 13" at the right of the status bar, in the accent color, and its menu (section 5) |
| Restart now | the app closes, after asking about an editor that is not saved, and opens again on the new version a few seconds later. Terminals and chats are where they were: they live in the Keeper and on the 14 |
| He quits the app | the update installs, and the next start is the new version |
| Bastion → Check for Updates… | Sparkle's window: up to date, a new version with its notes, or ready to install |
| Bastion → About Bastion | "Version 13 (c4104cf2de7c)" |
| A chat on This Mac runs a turn during an update | nothing: the Local engine changes after the turn |
| The new Local engine does not start | the notice of 6.3, and the engine of before runs |
| The first release, once | macOS asks again for the Local engine's privacy access (3.4) |
| A hand build (version 0) | no update by itself. Check for Updates… offers the newest |

## 8. Going back

1. Every `mac-<N>` stays on GitHub, with its zip and its own `appcast.xml`.
2. **Withdraw a bad N.** The lead runs one line: `gh release download mac-<N-1> -p appcast.xml -D /tmp/feed && gh release upload mac-feed /tmp/feed/appcast.xml --clobber`. A Mac on N-1 then sees nothing newer. A Mac already on N stays on N, because Sparkle never goes down by itself [S4].
3. **Put N-1 back on a Mac:** download `Bastion-<N-1>.zip` from its release, open it, and replace /Applications/Bastion.app. With N withdrawn, it stays on N-1.
4. **The fix** is a commit on `main`, a revert too. It becomes N+1, and every Mac takes it.
5. **Left for later:** a copy of the app of before kept on the Mac, and "Install this version" (`docs/TODO.md` 13.3).

## 9. The secrets, and the owner's one-time steps

### 9.1 The steps (I2501)

1. **Export the Developer ID** (the owner, at the 16). Keychain Access → login → My Certificates → "Developer ID Application: Marc Lamy (C92DPD8ME2)" → Export… → `devid.p12`, with a new password. macOS asks for the Mac's password, to let the private key out.
2. **Add the two secrets** (the lead can type these on the 16):
   - `base64 -i devid.p12 | gh secret set MAC_DEVELOPER_ID_P12 -R slooowshutter/bastion`
   - `gh secret set MAC_DEVELOPER_ID_P12_PASSWORD -R slooowshutter/bastion`
   - Then `rm devid.p12`.
3. **Make the EdDSA key** (the owner and the lead, at the 16).
   - Run Sparkle's `generate_keys` from the artifacts of the first `build-app.sh` with Sparkle (`…/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys`). It keeps the private key in the login keychain (macOS may ask to allow that) and prints the public key, which goes into `project.yml` as `SUPublicEDKey`.
   - Then `generate_keys -x /tmp/sparkle.key`, `gh secret set SPARKLE_ED_PRIVATE_KEY -R slooowshutter/bastion < /tmp/sparkle.key`, and `rm /tmp/sparkle.key`.
   - The login keychain is the only copy GitHub cannot lose, because a secret can never be read back. A copy in the owner's password manager is his choice.
4. **Nothing new for Apple.** `APP_STORE_CONNECT_KEY_ID`, `_API_KEY` and `_ISSUER_ID` are a team key, and notarytool takes only team keys [A3]. `APPLE_TEAM_ID` (C92DPD8ME2) is there already.
5. **The first install** (the lead, at the 16):
   - Keep a copy of the hand build of today: `ditto /Applications/Bastion.app "$HOME/Library/Application Support/Bastion Backups/<date> app before mac-1/Bastion.app"`.
   - `gh release download mac-1 -p 'Bastion-1.zip'`, `ditto -x -k` into /Applications (replacing the old app), then open it.
   - The owner answers macOS's questions for the Local engine once (3.4).
   - Downloading with `gh` puts no quarantine on the file, unlike a browser.
6. **Check FitFight's pipeline.** It revokes certificates too, so its list must not hold a Developer ID kind (3.7).
7. **Before 27 Dec 2027,** when the Developer ID ends: make a new one in the same team, then repeat steps 1 and 2. The designated requirement does not change, so nothing else changes.

### 9.2 The secrets of the workflow

| Secret | Holds | New |
|---|---|---|
| `MAC_DEVELOPER_ID_P12` | the Developer ID, base64 of a `.p12` | yes |
| `MAC_DEVELOPER_ID_P12_PASSWORD` | its password | yes |
| `SPARKLE_ED_PRIVATE_KEY` | the EdDSA private key, as `generate_keys -x` writes it | yes |
| `APP_STORE_CONNECT_KEY_ID`, `APP_STORE_CONNECT_API_KEY`, `APP_STORE_CONNECT_ISSUER_ID` | the team key of TestFlight | no |
| `APPLE_TEAM_ID` | `C92DPD8ME2`, checked against the signature | no |

The keychain's password is random for each run, so it is not a secret.

## 10. Limits

| Name | Value | What | Where |
|---|---|---|---|
| `Limits.localSwapRetry` | 60 seconds | A swap of the Local engine that waits for a turn on This Mac is tried again after this | `Limits.swift` |
| `SUScheduledCheckInterval` | 1 hour | Between two looks at the feed (Sparkle's minimum) | `project.yml`, `info` |
| notarytool `--timeout` | 30 minutes | The wait for Apple's answer | the workflow |
| `timeout-minutes` of `mac` | 60 minutes | The whole job | the workflow |

Reused from earlier parts: `Limits.handshakeTimeout` (6.3), and the 16 KiB of the notes (CONTRACTS-24.md 1.1).

## 11. Tests

### 11.1 In the gate

| What | Where | Prefix |
|---|---|---|
| The status bar item, its words, Restart now, Restart when idle, a newer update, version 0, the version line, the fixture's picture | `apple/MacApp/Tests/BastionMacUITests/A2501*Tests.swift` | `a2501_` |
| The turns of a list, the swap decision; with launchd (`BASTION_E32_LAUNCHD=1`): the swap waits for a turn, the engine of before is kept, and it comes back | `apple/MacApp/Tests/BastionMacUITests/A2502*Tests.swift` | `a2502_` |
| The number from the tags, and the feed: XML that parses, every field of 2.6, notes with `<`, `&` and `]]>` | `python3 .github/scripts/mac-release.py selftest`, a step of `scripts/gate.sh` and the first step of `mac` | — |
| Sparkle's glue compiles | the gate's step "app bundle (xcodebuild)", outside the sandbox | — |

Sparkle's own parts are not tested here, because Sparkle tests them: the feed's reading, the EdDSA check and the install.

### 11.2 The check from end to end (I2501)

1. **The dry run.** `gh workflow run engine-release.yml --ref <part branch>` must end green. Notarization is `Accepted`, and spctl says `Notarized Developer ID`. Write down each step's time.
2. **The merge to `main`** makes `mac-1` and `mac-feed`. Then check:
   - `curl -sL <feed URL>` gives the item 1.
   - `gh api repos/slooowshutter/bastion/releases/latest --jq .tag_name` is still `v<E>`.
3. **The first install** (9.1 step 5). About says "Version 1 (…)", and Check for Updates… says it is up to date. No Keychain prompt appears.
4. **The update.** Push a change that touches `apple/MacApp/` only. `mac-2` appears, and no new `v<E>`. On the 16, Check for Updates… finds 2; without it, the item shows within an hour.
5. **Restart now.** The app comes back as 2. Terminals and chats are where they were. `xattr -l` shows no `com.apple.quarantine` on `Contents/Helpers/*` nor on `local/bin/*`.
6. **A swap during a turn.** Push a change to the engine, which makes `v<E+1>` and `mac-3`. Start a long turn in a chat on This Mac, then Restart now. `local/bin/bastiond --build` stays the old build until the turn ends, then it becomes the new one, and `bastiond.prev` exists.
7. **The 14 was not touched.** Its `state/update.log` shows its usual lines and takes `v<E+1>` by itself.
8. **Apple events under the hardened runtime.** Part 21's list (Settings → Files and logs → What Bastion can reach) for This Mac shows Automation as before. The first time the owner restarts the 16 from Bastion, the lead looks at the log. On -1743, 3.2 applies.
9. **Withdraw, as a test.** Upload `mac-2`'s `appcast.xml` to `mac-feed`, and check that the 16 on 3 sees nothing. Then upload `mac-3`'s again.

## 12. Not built in part 25

The copy of the app of before, and any version back (TODO 13.3). The changelog and Settings → Updates and About (13.2, up-1). Channels and phased rollout. Delta updates. A DMG for a first install. An Intel or Linux app. A Mac that is not the owner's, which would bring the questions of a public download page and of quarantine. Showing an update to the iPhone, which keeps TestFlight. An "Update" action on the banner "Bastion on <host> is newer than this app" (card A725): it could open Check for Updates… later.

## Sources

- [S1] Sparkle releases (2.10.1, 25 Oct 2026; macOS 12): https://github.com/sparkle-project/Sparkle/releases ; `Package.swift` at 2.10.1 (binary target).
- [S2] Sparkle, customization (Info.plist keys, defaults, "minimum bound of 1 hour", XPC services) and sandboxing (re-signing order, removing XPC services, no `--deep`): https://sparkle-project.org/documentation/customization/ , https://sparkle-project.org/documentation/sandboxing/
- [S3] Sparkle, publishing (`ditto -c -k --sequesterRsrc --keepParent`, `sign_update`, `generate_appcast`, `--ed-key-file -`): https://sparkle-project.org/documentation/publishing/ , https://sparkle-project.org/documentation/
- [S4] Sparkle, appcast fields and version comparison; no downgrade (`SUStandardVersionComparator.m`, `SUPlainInstaller.m` at 2.10.1).
- [S5] Sparkle, key rotation ("either your Apple code signing certificate or your EdDSA keys (but not both)"): https://sparkle-project.org/documentation/
- [S6] `SPUUpdaterDelegate.h` at 2.10.1 (`willInstallUpdateOnQuit`, "will always attempt to install the update when the app terminates", the block called again since 2.3; `mayPerformUpdateCheck`): https://github.com/sparkle-project/Sparkle/blob/2.10.1/Sparkle/SPUUpdaterDelegate.h
- [A1] Apple, notarizing (hardened runtime for every executable, secure timestamp, no `get-task-allow`): https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution ; creating distribution-signed code ("Don't pass the `--deep` option", inside out): https://developer.apple.com/documentation/xcode/creating-distribution-signed-code-for-the-mac ; helpers need the runtime too: https://developer.apple.com/forums/thread/656490 ; `Contents/Helpers`: https://developer.apple.com/documentation/bundleresources/placing-content-in-a-bundle
- [A2] Apple, customizing the notarization workflow (times; staple the app, then zip again): https://developer.apple.com/documentation/security/customizing-the-notarization-workflow
- [A3] TN3147, notarytool with an API key: https://developer.apple.com/documentation/technotes/tn3147-migrating-to-the-latest-notarization-tool ; team keys only: https://developer.apple.com/documentation/appstoreconnectapi/creating-api-keys-for-app-store-connect-api
- [A4] Hardened runtime and its exceptions: https://developer.apple.com/documentation/security/hardened-runtime ; the Apple events entitlement: https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.automation.apple-events ; osascript as a child (no definite answer): https://developer.apple.com/forums/thread/750802
- [A5] TN3127, designated requirements and privacy grants: https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements ; Keychain items and Developer ID: https://developer.apple.com/forums/thread/98484
- [G1] GitHub, "Get the latest release" and `make_latest`: https://docs.github.com/en/rest/releases/releases ; `gh release create`: https://cli.github.com/manual/gh_release_create ; `gh release upload --clobber`: https://cli.github.com/manual/gh_release_upload
- [G2] GitHub, installing an Apple certificate on macOS runners: https://docs.github.com/en/actions/how-tos/deploy/deploy-to-third-party-platforms/sign-xcode-applications
- [G3] GitHub, concurrency (one run waits, a newer one replaces it): https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/control-workflow-concurrency
- [G4] GitHub, `workflow_dispatch` needs the workflow on the default branch: https://docs.github.com/en/actions/writing-workflows/choosing-when-your-workflow-runs/events-that-trigger-workflows#workflow_dispatch
