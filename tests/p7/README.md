# tests/p7: the checks of CONTRACTS-7.md 16.1 in the iOS Simulator

Each script runs alone, from the root of a checkout, with one command, and ends with one line:
`<name>: passed`, or `<name>: failed (<what>); logs in /tmp/p7-…`.

| Script | Rows of 16.1 | What it needs |
|---|---|---|
| `done-fixture.sh` | the screens in fixture mode, `NavigationUITests`, the Keychain tests | no host |
| `done-launch.sh` | Open Home, enter a chat and relaunch into each opening mode in Release with the 1008 KiB main stack from the iPhone crash report | no host |
| `done-pair.sh` | 2, 5 | `p7_host` |
| `done-chief.sh` | Pair, relaunch, open a new Chief thread from Dashboard, toggle steps and read Requests | `p7_host` |
| `done-type.sh` | 3, 4, the waiting screen (15.1 `a718_simWaitsForAllow`), Cancel | `p7_host` |
| `done-chat.sh` | 7, 8 (part), 9, 11, 12, older events, the row of a host that stopped | `p7_host` |
| `done-push.sh` | 13 | `p7_host` |

What a script does: it builds `p7_host` and `bastion` (cargo) and the app with its UI tests (`xcodegen`, `xcodebuild build-for-testing`, derived data in `apple/PhoneApp/.build/xcode`). It boots the Simulator device "Bastion p7", and makes it (an iPhone 17 Pro) when it is missing. It starts `p7_host` on the first free loopback port from 49000, runs one UI test at a time (`-only-testing:BastionPhoneUITests/A718SimTests/test_<name>`), checks the host's side with `bastion`, and stops every process it started when it ends, also when it fails.

The script and the running UI test talk through a folder (`TEST_RUNNER_SYNC`). `P7_SHOTS=<folder>` saves the screenshots of row 14 there. While they are taken the status bar shows a fixed time; the script clears that override when it ends.

**The first run downloads**, and later runs reuse:
- the Rust crates of `engine/Cargo.lock`, into cargo's own home (`~/.cargo`);
- the Swift packages of `apple/PhoneApp/Package.resolved` from GitHub (SwiftTerm, swift-protobuf and their dependencies), into `apple/PhoneApp/.build/xcode/SourcePackages`.

Inside the lead's sandbox a builder's folder has its crates in `.cargo-home` and no network. When that folder exists and `CARGO_HOME` is not set, the scripts build offline with it.

Needs: Xcode (`DEVELOPER_DIR`, default `/Applications/Xcode.app/Contents/Developer`), `xcodegen`, cargo, `python3`, and an iOS Simulator runtime. No Apple account and no signing: the app is signed ad hoc.

Left on the device after a run: the device itself, booted; the app and the UI test runner, installed; the permission of notifications that a test allowed.
