# Bastion

Rust engine in `engine/`; Mac app, iPhone app and their shared kit in `apple/`. Commit on your branch and open a pull request to `develop`.

When your prompt is one card of `tasks/`, follow `AGENTS.md` instead of this file: it is written for the builders in the sandbox, and its limits (no commit, no push, no internet) are false everywhere else.

## What publishes

- **A push to `main` publishes to real machines, with no click.** The home Mac installs the engine by itself about 10 minutes later, the Mac app updates itself, and TestFlight gets a build.
- **A push to `staging` uploads a TestFlight build.**
- Promote only when Marc asks for a release: push the promotion commit to `promote/<date>`, run the full gate on it, then `git push origin HEAD:main`. `full-gate` and `check` must be green on that exact commit.
- The repository is public, with its whole history. Private notes, material taken from other companies' apps and real tokens stay out of it, fixtures included.

## Checks

| When | Run |
|---|---|
| After a change | `scripts/check.sh`. It compiles no Swift |
| Before a pull request | `scripts/gate.sh --rust` or `scripts/gate.sh --swift`, for the side that changed |
| Before a promotion | `scripts/gate.sh`. Slow, and one at a time on a Mac. It posts `full-gate` on the pushed commit it ran on |

- In a new workspace run `cd engine && cargo build -p bastion-cli` before the Swift gate: the Mac tests start that engine.
- Swift outside the gate: `export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`. The default Xcode of this Mac is the beta, and SwiftTerm does not build with it.
- A test that fails in the full run and passes alone is a bug. Fix the cause in its own commit, or delete the test and write why. Do not write "unrelated flake" and merge.

## Code

- When code and a `CONTRACTS*.md` file disagree, the contract wins. Say so instead of changing the contract.
- Before you write a helper, look at the table "Shared helpers" in `AGENTS.md`: a review found the same helper written up to 10 times.
