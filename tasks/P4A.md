# P4A The skeleton of part 4: apple/ only
Status: building
Part: 4   Writer: lead's skeleton (Opus 5.5)

You write the part of P4.0 that `CONTRACTS-4.md` section 21.3 describes, file by file, and nothing else. The contract is the order of truth (AGENTS.md "What the contract is"). The schema `proto/pitwall/v1/pitwall.proto` and the generated `apple/PitwallKit/Sources/PitwallKit/Proto/pitwall.pb.swift` are done: do not change them. If the contract is wrong or cannot be built as written, do the smallest thing that works, and write it under "Contract changes needed" in your report with the section and the reason. The lead fixes the contract.

You may change: the files that section 21.3 names, in apple/ only. Rule 10 of AGENTS.md does not apply: `tasks/xfail.txt` is read-only for you. Write the lines it needs into `p4-skeleton/xfail-A.txt` (one test name or prefix for each line, in the form that `scripts/gate.sh` reads from `tasks/xfail.txt`: look at it).

Rules: every body that a card fills calls `not_built("<ID>")` (Rust) or `notBuilt("<ID>")` (Swift), with the ID of that card. Every public name and signature exactly as in the contract, with its doc comment. Every acceptance test of every card, named as the card names it, asserting behavior, failing now only because of `not_built`. A test server listens on `127.0.0.1:0` and passes its port. No test changed or deleted that existed before, except the ones that section 22.7 and 21 name, exactly as written there. No new external crate (P4.1 is merged); the two path dependencies of section 24 question 1 (`pitwall-agent` in `net`, `pitwall-net` in `work`) are approved by the lead.

Done when: `swift build --package-path apple/PitwallKit`, `swift test --package-path apple/PitwallKit`, `swift build --package-path apple/MacApp`, `swift test --package-path apple/MacApp` (a test that reaches `notBuilt` stops the run: run the old tests with `--skip` of the new prefixes to see them pass, then each new prefix alone to see it fail) all pass for every test that existed before, every new acceptance test fails with "not built" and nothing else, and the build has no warning. Say the exact last lines that each command printed.

Report: Done, Not done, Not sure, and "Contract changes needed".
