#!/bin/bash
# The gate (IMPLEMENTATION.md section 6). Everything here must pass before a
# card is done.
#
#   scripts/gate.sh            the tests of every card in tasks/xfail.txt are left out
#   scripts/gate.sh E1         as above, but the tests of card E1 must pass
#   scripts/gate.sh E1 --rust  only the Rust steps (for work in progress)
#   scripts/gate.sh A1 --swift only the Swift steps (for work in progress)
#   scripts/gate.sh --xfail    also runs the left-out tests and reports each
#                              card whose tests pass already (never fails for it)
#
# A card is finished only when the full form passes: scripts/gate.sh <ID>
#
# How a test belongs to a card: its name starts with the card ID in lower
# case with two digits, then "_". E1 is "e01_", E10 is "e10_", E5a is
# "e05a_", A2 is "a02_", D2a is "d02a_".
set -uo pipefail
# A gate started with `&` or `nohup … &` gets SIGINT ignored, and a shell that
# starts with it ignored cannot trap it: then e03_pty and e06_session fail (14
# Nov 2026, a night of false "load" failures). Start again with the default.
if [ -z "${BASTION_GATE_SIGNALS:-}" ] && perl -e 1 2>/dev/null; then
    export BASTION_GATE_SIGNALS=1
    exec perl -e '$SIG{INT} = $SIG{QUIT} = "DEFAULT"; exec @ARGV or die "$!\n"' -- "$BASH" "$0" "$@"
fi
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

# BASTION_BUILD has two meanings. For the card scripts it is the build folder
# of a part (a path, scripts/start-card.sh). For the engine it is the build
# string, taken at compile time (engine/core/src/lib.rs). A lead that exported
# the first would compile a path of this Mac into every engine of the gate,
# and into what the engine sends in `hello`.
case "${BASTION_BUILD:-}" in /*|"~"*) unset BASTION_BUILD ;; esac

# SwiftTerm does not build with the Xcode 27 beta. Use the release Xcode.
if [ -d /Applications/Xcode.app ]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

# Inside the sandbox of a builder (scripts/sandboxed.sh), `swift` is a shim
# that keeps SwiftPM inside the folder of the card, and the app bundle is not
# built: xcodebuild wants to write in the Library of the user. The lead builds
# the bundle in the full gate, outside the sandbox, after the review.
in_sandbox=0
[ "${BASTION_SANDBOX:-}" = 1 ] && in_sandbox=1

only=""; report_xfail=0; cards=()
for arg in "$@"; do
    case "$arg" in
        --rust|--swift) only="$arg" ;;
        --xfail) report_xfail=1 ;;
        -*) echo "unknown option $arg" >&2; exit 2 ;;
        *) cards+=("$arg") ;;
    esac
done

# Only one full gate runs on this Mac at a time: the others wait. A card gate
# never waits. The lock is held by a small perl parent (scripts/gate-lock.pl),
# not by the gate, so nothing that the gate starts can keep it.
if [ -z "$only" ] && [ -z "${BASTION_GATE_LOCKED:-}" ] && perl -e 1 2>/dev/null; then
    export BASTION_GATE_LOCKED=1
    exec perl "$root/scripts/gate-lock.pl" "$BASH" "$root/scripts/$(basename "$0")" "$@"
fi

prefix_of() {  # E1 -> e01_   E10 -> e10_   E5a -> e05a_
    local id letter rest number suffix
    id="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"
    letter="${id:0:1}"; rest="${id:1}"
    number="${rest%%[a-z]*}"; suffix="${rest#"$number"}"
    printf '%s%02d%s_' "$letter" "$number" "$suffix"
}

xfail=()
while IFS= read -r line; do
    line="${line%%#*}"; line="$(printf '%s' "$line" | tr -d '[:space:]')"
    [ -z "$line" ] && continue
    keep=1
    for card in "${cards[@]:-}"; do [ "$card" = "$line" ] && keep=0; done
    [ "$keep" = 1 ] && xfail+=("$line")
done < tasks/xfail.txt

rust_skip=(); swift_skip=()
for card in "${xfail[@]:-}"; do
    [ -z "$card" ] && continue
    rust_skip+=(--skip "$(prefix_of "$card")")
    swift_skip+=(--skip "$(prefix_of "$card")")
done

failed=()
started=$SECONDS
# The commit that these checks prove, for the status at the end. A tree with
# changes proves no commit.
gate_sha=""
[ -z "$(git status --porcelain)" ] && gate_sha="$(git rev-parse HEAD)"

# A card gate builds and tests the crates or packages that the card changes
# and what depends on them. The full gate runs everything (changed-scope.py).
# SwiftPM does not always compile a package that uses BastionKit again when
# only BastionKit changed. An old object then fails to link or crashes the
# test run: seen two times on 11 Nov in MacApp's tests, and on 21 Nov in
# PhoneApp (SIGSEGV on the old field offsets of an actor that gained a stored
# property). So every source and test of the package counts as changed
# whenever a source of BastionKit is newer than its last run.
bastionkit_changed() {
    local stamp="apple/$1/.build/.bastionkit-seen"
    if [ ! -e "$stamp" ] || [ -n "$(find apple/BastionKit/Sources -name '*.swift' -newer "$stamp" -print -quit)" ]; then
        find "apple/$1/Sources" "apple/$1/Tests" -name '*.swift' -exec touch {} +
        mkdir -p "apple/$1/.build" && touch "$stamp"
    fi
}
rust_scope="--workspace"; swift_scope="BastionKit MacApp PhoneApp"
if [ "$only" = --rust ]; then
    rust_scope="$(python3 scripts/changed-scope.py rust)" || rust_scope="--workspace"
    echo "scope rust: $rust_scope (from the changed files; the full gate runs everything)"
elif [ "$only" = --swift ]; then
    swift_scope="$(python3 scripts/changed-scope.py swift)" || swift_scope="BastionKit MacApp PhoneApp"
    echo "scope swift: $swift_scope (from the changed files; the full gate runs everything)"
fi
export BASTION_GATE_SCOPE="$rust_scope"  # read by the cargo steps (word split on purpose)
in_scope() { case " $swift_scope " in *" $1 "*) return 0 ;; esac; return 1; }
step() {  # step <name> <command...>
    local name="$1"; shift
    local log; log="$(mktemp)"
    local t=$SECONDS
    if "$@" > "$log" 2>&1; then
        printf 'ok    %-34s %3ss\n' "$name" "$((SECONDS - t))"
    else
        printf 'FAIL  %-34s %3ss\n' "$name" "$((SECONDS - t))"
        tail -n 60 "$log" | sed 's/^/      /'
        failed+=("$name")
        # The full output of a failed step stays, so a flake can be read later.
        cp "$log" "${TMPDIR:-/tmp}/bastion-gate-failed-${name// /-}.log"
    fi
    rm -f "$log"
}

# `swift test`, failed also when the Swift Testing run ends before its
# summary line. A stray stop of the main run loop once ended the run of
# MacApp at about 85 seconds with status 0, a quarter of its tests never
# run, and the gate passed (found after A920: LeadMainLoop.swift in the
# tests of MacApp).
swift_test() {
    # With skips, leave selection to SwiftPM as usual.
    if [ "$#" -eq 2 ] && [ -n "${BASTION_MAC_TEST_BATCH_SIZE:-}" ]; then
        case "$2" in
            apple/MacApp)
                python3 scripts/mac-test-batches.py "$BASTION_MAC_TEST_BATCH_SIZE"
                return $?
                ;;
            apple/BastionKit|apple/PhoneApp) set -- "$@" --no-parallel ;;
        esac
    fi
    local out; out="$(mktemp)"
    swift test "$@" 2>&1 | tee "$out"
    local status=${PIPESTATUS[0]}
    if [ "$status" -eq 0 ] && ! grep -q "Test run with .* passed after" "$out"; then
        echo "The Swift Testing run ended before its summary line: some tests never ran."
        status=1
    fi
    rm -f "$out"
    return "$status"
}

# The schema may only add to the frozen schema of each older protocol version
# (CONTRACTS-7.md 6.4). In every form of the gate: a Swift card can change the
# schema too. scripts/proto-compat.py needs protoc and nothing else.
step "e710_selftest" python3 scripts/proto-compat.py selftest
step "changed-scope selftest" python3 scripts/changed-scope.py selftest
# Part 25: the number and the feed of a Mac release (CONTRACTS-25.md 11.1).
step "mac-release selftest" python3 .github/scripts/mac-release.py selftest
step "the schema only adds to protocol 1" python3 scripts/proto-compat.py breaking --old tests/fixtures/protocol/v1/bastion.proto --new proto/bastion/v1/bastion.proto
step "the schema only adds to protocol 2" python3 scripts/proto-compat.py breaking --old tests/fixtures/protocol/v2/bastion.proto --new proto/bastion/v1/bastion.proto
step "migrations selftest" python3 scripts/migrations-check.py selftest
step "migration files only add" python3 scripts/migrations-check.py check

if [ "$only" != "--swift" ]; then
    step "golden frames match the schema" python3 scripts/gen-golden-frames.py --check
    step "proto-compat tests" python3 tests/proto-compat/test_proto_compat.py
    # With `vte/std` the parser keeps an OSC sequence of any length in memory.
    # cargo tree must succeed first: an empty output from a failed run once
    # passed this check (review finding 20).
    step "vte has no std feature" bash -c 'cd engine && graph="$(cargo tree -p bastion-term -e features -i vte)" || exit; if grep "vte feature \"std\"" <<< "$graph"; then echo "vte has its std feature"; exit 1; fi'
    step "cargo fmt"    bash -c 'cd engine && cargo fmt --all --check'
    step "cargo clippy" bash -c 'cd engine && cargo clippy $BASTION_GATE_SCOPE --all-targets -- -D warnings'
    # AGENTS.md rule 5, in the sources only: tests may unwrap.
    step "no unwrap or expect" bash -c 'cd engine && cargo clippy --locked $BASTION_GATE_SCOPE -- -D warnings -D clippy::unwrap_used -D clippy::expect_used'
    # The tests start the new bastiond and bastion: built first and run once,
    # so the first-run check of macOS is not inside their waits (see below).
    step "cargo test"   bash -c 'cd engine && cargo test -q $BASTION_GATE_SCOPE --no-run && { target/debug/bastiond --help; target/debug/bastion --help; } >/dev/null 2>&1; cargo test $BASTION_GATE_SCOPE --no-fail-fast -- "$@"' _ ${rust_skip[@]+"${rust_skip[@]}"}
    # Test 11 and test 15 (CONTRACTS-5.md 19.2 and 12.5, card E63): every row
    # of both tables by the name of its test, with the replay agents. After
    # `cargo test`, so its build is reused.
    case " $rust_scope " in
    *" --workspace "*|*" -p bastion-work "*|*" -p bastion-agent "*)
    step "test 11 and test 15" bash -c 'tests/chat/test11.sh && tests/chat/test15.sh' ;;
    esac
    # The conformance cases again, against the real binary on its local socket
    # (card E11). The cases of the WebSocket need a tailnet: test I2.
    # macOS scans a new program before its first run (XProtect); with builds
    # running that took 15 to 27 s on 12 Nov, so 19 engines started at once
    # all missed their 10 s wait. One run of the program first takes the scan.
    case " $rust_scope " in
    *" --workspace "*|*" bastion-net "*|*" bastion-cli "*)
    step "conformance on bastiond" bash -c 'cd engine && cargo build -q -p bastion-cli && { target/debug/bastiond --help >/dev/null 2>&1 || true; } && BASTION_ENGINE="$PWD/target/debug/bastiond" cargo test -q -p bastion-net --test e08_conformance local_socket::'
    ;;
    esac
    if [ "$in_sandbox" = 1 ]; then
        echo "skip  rust licenses: cargo-deny is a tool of the lead"
    else
        step "rust licenses" bash -c 'cd engine && PATH="$HOME/.cargo/bin:$PATH" cargo deny check licenses'
    fi
fi

if [ "$only" != "--rust" ]; then
    step "app fixtures match" scripts/sync-app-fixtures.sh --check
    # The full gate posts a status, so it skips nothing: the script builds the
    # plugin when it is not there.
    if [ -z "$only" ] || [ -x apple/BastionKit/.build/checkouts/swift-protobuf/.build/release/protoc-gen-swift ]; then
        step "bastion.pb.swift matches the schema" scripts/gen-proto-swift.sh --check
    else
        echo "skip  bastion.pb.swift check (the plugin is not built here: scripts/gen-proto-swift.sh builds it)"
    fi
    step "swift licenses" python3 scripts/check-swift-licenses.py
    if in_scope BastionKit; then
        step "BastionKit build" swift build --package-path apple/BastionKit
        step "BastionKit test"  swift_test --package-path apple/BastionKit ${swift_skip[@]+"${swift_skip[@]}"}
    fi
    if in_scope MacApp; then
        bastionkit_changed MacApp
        step "MacApp build"     swift build --package-path apple/MacApp
        step "MacApp test"      swift_test --package-path apple/MacApp ${swift_skip[@]+"${swift_skip[@]}"}
        if [ "$in_sandbox" = 1 ]; then
            echo "skip  app bundle (xcodebuild): not inside the sandbox of a builder"
        else
            step "app bundle (xcodebuild)" bash -c 'cd apple/MacApp && xcodegen generate --quiet && xcodebuild -project Bastion.xcodeproj -scheme Bastion -configuration Debug -derivedDataPath .build/xcode -skipPackagePluginValidation -skipMacroValidation build -quiet'
            # The program of the bundle must be the app. (The tool `bastion` once
            # replaced `Bastion` there, on a disk that does not tell the two apart.)
            step "the app of the bundle draws its window" bash -c 'app=apple/MacApp/.build/xcode/Build/Products/Debug/Bastion.app; shot="$(mktemp -d)/window.png"; "$app/Contents/MacOS/Bastion" --fixture --screenshot "$shot" && [ -s "$shot" ] && [ ! -e "$app/Contents/MacOS/bastiond" ]'
        fi
    fi
    # The iPhone app (part 7). Its views build and test on macOS too, so a
    # builder in the sandbox can run them. The Simulator build is the lead's.
    # project.yml signs it ad hoc: no certificate and no Apple account. With
    # no signature at all the Keychain refuses the app in the Simulator.
    # No -sdk flag: with it xcodebuild builds the build tool of SwiftTerm for
    # the phone too, and then does not find it.
    if [ -f apple/PhoneApp/Package.swift ] && in_scope PhoneApp; then
        bastionkit_changed PhoneApp
        step "PhoneApp build"   swift build --package-path apple/PhoneApp
        step "PhoneApp test"    swift_test --package-path apple/PhoneApp ${swift_skip[@]+"${swift_skip[@]}"}
        if [ "$in_sandbox" = 1 ]; then
            echo "skip  iPhone app (xcodebuild): not inside the sandbox of a builder"
        else
            step "iPhone app (xcodebuild, Simulator)" bash -c 'cd apple/PhoneApp && xcodegen generate --quiet && xcodebuild -project BastionPhone.xcodeproj -scheme BastionPhone -configuration Debug -destination "generic/platform=iOS Simulator" -derivedDataPath .build/xcode -skipPackagePluginValidation -skipMacroValidation build -quiet'
            # As TestFlight compiles it, without the signature. Fixture code
            # is there in Debug and in the Simulator only, so code that uses it
            # by mistake passes the step above (runs 45876684009, 49166430869).
            step "iPhone app (Release, device)" bash -c 'cd apple/PhoneApp && xcodebuild -project BastionPhone.xcodeproj -scheme BastionPhone -configuration Release -destination "generic/platform=iOS" -derivedDataPath .build/xcode-release -skipPackagePluginValidation -skipMacroValidation CODE_SIGNING_ALLOWED=NO build -quiet'
        fi
    fi
fi

if [ "$report_xfail" = 1 ]; then
    echo "--- cards in tasks/xfail.txt: do their tests fail, as expected?"
    for card in "${xfail[@]:-}"; do
        [ -z "$card" ] && continue
        p="$(prefix_of "$card")"
        if [ "${p:0:1}" = "e" ] || [ "${p:0:1}" = "d" ]; then
            out="$(cd engine && cargo test --workspace -- "$p" 2>&1)"
            ran="$(printf '%s\n' "$out" | grep -E '^test .* \.\.\. ' | wc -l | tr -d ' ')"
            bad="$(printf '%s\n' "$out" | grep -E '^test .* \.\.\. FAILED' | wc -l | tr -d ' ')"
        else
            out="$(swift test --package-path apple/BastionKit --filter "$p" 2>&1; swift test --package-path apple/MacApp --filter "$p" 2>&1)"
            ran="$(printf '%s\n' "$out" | grep -E 'Test .*"?'"$p"'.* (passed|failed)|Test "?'"$p"'|◇ Test '"$p"'' | wc -l | tr -d ' ')"
            bad="$(printf '%s\n' "$out" | grep -E '✘ Test .* failed|error: Exited with|Fatal error' | wc -l | tr -d ' ')"
        fi
        if [ "$ran" = 0 ]; then echo "  $card: NO TESTS FOUND for prefix $p"
        elif [ "$bad" = 0 ]; then echo "  $card: all $ran tests PASS already. Remove it from tasks/xfail.txt"
        else echo "  $card: fails as expected ($bad signs of failure, $ran test lines)"; fi
    done
fi

echo "--- gate: $((SECONDS - started))s, left out: ${xfail[*]:-none}"
if [ "${#failed[@]}" -gt 0 ]; then
    echo "GATE FAILED: ${failed[*]}"
    exit 1
fi
# The ruleset of main asks for the status `full-gate` on the exact commit. A
# commit made while the gate ran, or a change that is not committed, gets none.
if [ -z "$only" ] && [ "$in_sandbox" = 0 ] && [ "${#xfail[@]}" -eq 0 ]; then
    if [ -z "$gate_sha" ] || [ -n "$(git status --porcelain)" ] || [ "$(git rev-parse HEAD)" != "$gate_sha" ]; then
        echo "note: no status, the tree has changes that are not committed, or moved while the gate ran"
    else
        gh api "repos/slooowshutter/bastion/statuses/$gate_sha" -f state=success -f context=full-gate \
            -f description="gate.sh $((SECONDS - started))s" >/dev/null || echo "note: status not posted, push the commit first"
    fi
fi
echo "GATE PASSED"
