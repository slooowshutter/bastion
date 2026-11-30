#!/bin/bash
# Test 16 of ARCHITECTURE.md section 16, with the real programs: the real
# engine, its Keeper, the real git. It is the "done when" of part 2 with no
# app: a project, three workspaces made at the same time, each with its
# files, its link, its own port and a finished setup, and a restart of the
# engine that stops no terminal.
#
#   tests/workspace/test16.sh [folder of bastiond and bastion]
#
# With no folder, it builds the engine of this repository. Everything is in
# /tmp/pw-test16, removed at the end. The lead runs it by hand: it is not in
# the gate (the Rust test e31_three_workspaces... is).
set -euo pipefail

top="/tmp/pw-test16"
root="$top/root"
engine=""
keeper=""

pids="/tmp/pw-test16.pids"

# Every process that this script started, and what those started, found by
# parent PID. Never by a pattern: other tests and gates run on this Mac at
# the same time, and a pattern kill stops them too (13 Nov).
family() {
    local pid
    for pid in "$@"; do
        echo "$pid"
        # shellcheck disable=SC2046
        family $(pgrep -P "$pid" 2>/dev/null || true)
    done
}
# The PIDs of a run before this one that did not end well: `pids` holds what
# it started. A PID counts only while its program is still one of this test
# (a number can belong to another program by now).
leftovers() {
    local pid
    [ -f "$pids" ] || return 0
    while read -r pid; do
        case "$(ps -o command= -p "$pid" 2>/dev/null)" in
            *"$top/"*) echo "$pid" ;;
        esac
    done < "$pids"
}

cleanup() {
    # The shells of the terminals are children of the Keeper: the whole
    # family is listed before its parents end.
    local all
    # shellcheck disable=SC2046,SC2086
    all="$(family $engine $keeper $(leftovers))"
    [ -z "$engine" ] || kill -TERM "$engine" 2>/dev/null || true
    [ -z "$keeper" ] || kill -TERM "$keeper" 2>/dev/null || true
    sleep 0.5
    # shellcheck disable=SC2086
    [ -z "$all" ] || kill $all 2>/dev/null || true
    rm -rf "$top" "$pids"
}
trap cleanup EXIT
cleanup

if [ $# -ge 1 ]; then
    bin="$1"
else
    repo="$(cd "$(dirname "$0")/../.." && pwd -P)"
    (cd "$repo/engine" && cargo build -q -p bastion-cli)
    bin="$repo/engine/target/debug"
fi
mkdir -p "$top/bin" "$root" "$top/home"
cp "$bin/bastiond" "$bin/bastion" "$top/bin/"
tool() { "$top/bin/bastion" --root "$root" "$@"; }
fail() {
    echo "TEST 16 FAILED: $1"
    [ ! -f "$root/state/bastiond.log" ] || tail -30 "$root/state/bastiond.log"
    exit 1
}
wait_for() { # what, command...
    local what="$1" tries=0
    shift
    until "$@" >/dev/null 2>&1; do
        tries=$((tries + 1))
        [ "$tries" -le 300 ] || fail "$what did not happen in 30 seconds"
        sleep 0.1
    done
}
start_engine() {
    SHELL=/bin/sh "$top/bin/bastiond" --role local --root "$root" &
    engine=$!
    echo "$engine" >> "$pids"
    wait_for "the start of the engine" tool term list
}
# Not `grep -q`: it ends at the first match, the tool then dies of a closed
# pipe, and `pipefail` calls that a failure.
has() { grep "$@" > /dev/null; }
quiet_git() { git -c user.name=test -c user.email=test@example.com -c init.defaultBranch=main "$@"; }

# A project with an origin, a secret file that git ignores, and its settings
# in bastion.json.
main="$top/home/alpha"
mkdir -p "$main"
quiet_git init -q --bare "$top/alpha.git"
quiet_git -C "$main" init -q
cat > "$main/bastion.json" <<'JSON'
{"copyList": [".env*"], "sharedFolders": ["data"], "setupCommand": "echo port=$BASTION_PORT ws=$BASTION_WORKSPACE base=$BASTION_BASE_BRANCH > setup.out"}
JSON
echo ".env*" > "$main/.gitignore"
echo "SECRET=1" > "$main/.env"
quiet_git -C "$main" add .
quiet_git -C "$main" commit -q -m first
quiet_git -C "$main" remote add origin "$top/alpha.git"
quiet_git -C "$main" push -q origin main

"$top/bin/bastiond" --role keeper --root "$root" &
keeper=$!
echo "$keeper" >> "$pids"
wait_for "the start of the Keeper" test -S "$root/state/keeper.sock"
start_engine

project="$(tool project open "$main")" || fail "project open"
ids="$top/ids"
creators=""
for n in 1 2 3; do
    tool workspace create "$project" > "$ids.$n" &
    creators="$creators $!"
done
# Not a bare `wait`: the engine and the Keeper are children too.
# shellcheck disable=SC2086
wait $creators || fail "workspace create"
cat "$ids".1 "$ids".2 "$ids".3 > "$ids"
[ "$(wc -l < "$ids" | tr -d ' ')" = 3 ] || fail "three workspaces were not made: $(cat "$ids")"
all_ready() { [ "$(tool workspace list | grep -c ' ready ')" = 3 ]; }
wait_for "three ready workspaces" all_ready
tool workspace list

ports=""
while read -r id; do
    folder="$root/w/$id"
    line="$(tool workspace list | grep "^$id")"
    name="$(echo "$line" | awk '{print $5}')"
    port="$(echo "$line" | awk '{print $4}')"
    ports="$ports $port"
    [ "$(git -C "$folder" branch --show-current)" = "$name" ] || fail "$name: the branch is not $name"
    [ "$(cat "$folder/.env")" = "SECRET=1" ] || fail "$name: no copy of .env"
    # The engine stores the resolved path: /tmp is a link on a Mac.
    [ "$(readlink "$folder/data")" = "$(cd "$main" && pwd -P)/data" ] || fail "$name: no link to the shared folder"
    [ -d "$folder/.context" ] || fail "$name: no .context"
    # The owner did not approve the setup command on this host: it is typed
    # in the Setup terminal and waits for Return. This is the Return.
    setup="$(echo "$line" | awk '{print $6}')"
    [ "${#setup}" = 36 ] || fail "$name: no Setup terminal in: $line"
    tool term input "$setup" "" || fail "$name: Return in the Setup terminal"
    wait_for "$name: the end of the setup command" test -s "$folder/setup.out"
    [ "$(cat "$folder/setup.out")" = "port=$port ws=$name base=main" ] || fail "$name: setup said $(cat "$folder/setup.out")"
    echo "$setup" >> "$top/setups"
    state="$(tool workspace git "$id" --fetched)"
    [ "$state" = "$name  behind 0  ahead 0  " ] || fail "$name: git state: $state"
done < "$ids"
[ "$(echo "$ports" | tr ' ' '\n' | grep -c .)" = 3 ] && [ "$(echo "$ports" | tr ' ' '\n' | sort -u | grep -c .)" = 3 ] || fail "the ports are not three different ones:$ports"
[ -z "$(git -C "$main" status --porcelain)" ] || fail "the main folder is not clean: $(git -C "$main" status --porcelain)"

# A restart of the engine stops no terminal: each Setup shell still knows
# a variable that was set before.
while read -r setup; do tool term input "$setup" "MARK=kept" || fail "term input"; done < "$top/setups"
kill -TERM "$engine"
wait "$engine" || fail "the engine did not end with status 0"
start_engine
all_ready || fail "the workspaces are not ready after the restart: $(tool workspace list)"
while read -r setup; do
    # shellcheck disable=SC2016
    tool term input "$setup" 'echo after-$MARK' || fail "term input after the restart"
    seen() { tool term read "$setup" | has after-kept; }
    wait_for "the same shell after the restart" seen
done < "$top/setups"

checks="$(tool doctor || true)"
echo "$checks" | grep -E '^(ok|FAIL|fail) +(store|keeper|workspaces|tools)' || true
echo "$checks" | has '^ok *workspaces *3 workspaces, no orphan' || fail "doctor: workspaces"
echo "$checks" | has '^ok *keeper' || fail "doctor: keeper"
echo "$checks" | has '^ok *tools' || fail "doctor: tools"

# An orphan is named, and nothing is deleted for it.
mkdir "$root/w/left-over"
# doctor ends with status 1 here: a check failed, as it must.
(tool doctor || true) | has 'workspaces .*the folder w/left-over has no workspace' || fail "doctor does not name the orphan"
[ -d "$root/w/left-over" ] || fail "the orphan was deleted"

echo "TEST 16 PASSED: three workspaces at the same time, each with files, link, port and setup. The restart stopped no terminal"
