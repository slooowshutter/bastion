#!/bin/bash
# The fast check: after a change, and on every pull request (ci.yml). The full
# gate is scripts/gate.sh. This one compiles no Swift: a change in apple/ needs
# `scripts/gate.sh --swift`.
#
#   scripts/check.sh           everything below
#   scripts/check.sh --quick   only the steps that compile nothing (the Stop
#                              hook of .claude/settings.json)
set -euo pipefail
cd "$(dirname "$0")/.."
log="$(mktemp)"; trap 'rm -f "$log"' EXIT
step() {  # step <name> <command...>: stops at the first that fails
    local name="$1" t=$SECONDS; shift
    if ! "$@" > "$log" 2>&1; then
        echo "FAIL  $name"
        tail -n 40 "$log"
        exit 1
    fi
    printf 'ok    %-34s %3ss\n' "$name" "$((SECONDS - t))"
}
# Status 1 of grep is "found nothing". 2 is an error, and no pass.
absent() { local status=0; grep -rnE "$@" || status=$?; [ "$status" -eq 1 ]; }

for v in 1 2; do
    step "the schema only adds to protocol $v" python3 scripts/proto-compat.py breaking --old "tests/fixtures/protocol/v$v/bastion.proto" --new proto/bastion/v1/bastion.proto
done
step "migration files only add" python3 scripts/migrations-check.py check
step "golden frames match the schema" python3 scripts/gen-golden-frames.py --check
step "app fixtures match" scripts/sync-app-fixtures.sh --check
step "swift licenses" python3 scripts/check-swift-licenses.py
step "mac-release selftest" python3 .github/scripts/mac-release.py selftest
step "no AppKit in BastionKit" absent '^(@testable )?import (AppKit|UIKit)' apple/BastionKit/Sources
step "no try! in the Swift sources" absent '\btry!' apple/*/Sources --include='*.swift'

cd engine
step "cargo fmt" cargo fmt --all --check
if [ "${1:-}" = --quick ]; then echo "QUICK CHECK PASSED in ${SECONDS}s"; exit 0; fi

scope="$(python3 ../scripts/changed-scope.py rust)"
echo "scope rust: $scope"
# shellcheck disable=SC2086 # the scope is several words
step "cargo clippy" cargo clippy -q --locked $scope --all-targets -- -D warnings
# AGENTS.md rule 5, in the sources only: tests may unwrap.
# shellcheck disable=SC2086
step "no unwrap or expect" cargo clippy -q --locked $scope -- -D warnings -D clippy::unwrap_used -D clippy::expect_used
step "protocol and core tests" cargo test --locked -q -p bastion-protocol -p bastion-core
echo "CHECK PASSED in ${SECONDS}s"
