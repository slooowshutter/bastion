#!/bin/bash
# Shared by the done-*.sh scripts of card E418 (CONTRACTS-4.md section 20).
# Each script runs on a Mac with the owner in front of it, against the
# engine that the app uses. It prints each step, what the owner must click,
# waits for him, then checks the store and the journal. It stops at the
# first check that fails, with "<SCRIPT> FAILED".
#
# No secret: the scripts never read state/secrets/, never print a payload
# of the journal, and every login runs in the app.
#
# Settings (environment):
#   BASTION_ROOT   the root of the engine. Default: /opt/bastion when it
#                  exists, else ~/.bastion (as `bastion` itself)
#   BASTION        the tool. Default: `bastion` of the PATH
#   WAIT_S         how long a check that waits for the agent waits. Default 300

set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
script="$(basename "$0" .sh | tr 'a-z-' 'A-Z_')"
BASTION="${BASTION:-bastion}"
if [ -n "${BASTION_ROOT:-}" ]; then
    root="$BASTION_ROOT"
elif [ -d /opt/bastion ]; then
    root=/opt/bastion
else
    root="$HOME/.bastion"
fi
db="$root/state/bastion.db"
engine_log="$root/state/bastiond.log"
wait_s="${WAIT_S:-300}"
current="start"
passed=()
skipped=()

tool() { "$BASTION" --root "$root" "$@"; }

fail() {
    echo
    echo "$script FAILED at step $current: $*" >&2
    echo "passed before it: ${passed[*]:-none}" >&2
    exit 1
}

ok() { passed+=("$1"); echo "ok    $1"; }

step() {
    current="$1"
    echo
    echo "== step $1: $2"
}

# A check: its name, then a command that must succeed.
check() {
    local what="$1"
    shift
    if "$@"; then ok "$what"; else fail "$what"; fi
}

# The owner's hands: prints what to do, waits for Return.
hands() {
    echo "OWNER, please do this now:"
    local line
    for line in "$@"; do echo "    $line"; done
    if ! { : < /dev/tty; } 2> /dev/null; then
        fail "this step needs the owner at a terminal (no /dev/tty)"
    fi
    local answer=""
    read -r -p "Press Return when it is done (q and Return to stop): " answer < /dev/tty
    [ "$answer" != q ] || fail "the owner stopped the script"
}

# A question to the owner; prints the answer.
ask() {
    local answer=""
    { : < /dev/tty; } 2> /dev/null || fail "this step needs the owner at a terminal (no /dev/tty)"
    read -r -p "$1 " answer < /dev/tty
    printf '%s' "$answer"
}

# Waits until a command succeeds: what, seconds, command... The command runs
# again at each try, so a check of the store must be a function (or a
# command) that reads the store itself: `test "$(q …)" = 1` reads it once,
# before the wait.
wait_until() {
    local what="$1" tries=$(( $2 * 2 ))
    shift 2
    echo "wait  $what (at most $(( tries / 2 )) s)"
    until "$@" > /dev/null 2>&1; do
        tries=$((tries - 1))
        [ "$tries" -gt 0 ] || fail "$what did not happen in time"
        sleep 0.5
    done
    ok "$what"
}

# One value of the store, read only. Every value put into the SQL text is an
# ID or a name that the script checked first (`uuid` below).
q() { sqlite3 -readonly -batch "$db" "$1"; }

is_uuid() { [[ "$1" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]]; }

have() { command -v "$1" > /dev/null; }
quiet() { "$@" > /dev/null 2>&1; }

now_ms() { python3 -c 'import time; print(int(time.time() * 1000))'; }

# The engine of this root answers, and the tools are here.
preflight() {
    step 0 "The engine on this Mac"
    echo "root: $root"
    check "sqlite3 is here" have sqlite3
    check "python3 is here" have python3
    check "the tool $BASTION is here" have "$BASTION"
    check "the store is at $db" test -f "$db"
    check "an engine answers on this root" quiet tool chat list
    check "the store has the tables of part 4" test "$(q "select count(*) from sqlite_master where name in ('mcp_server','tool_state','subagent','device_tool')")" = 4
}

# The newest chat of the owner made after <ms>, with the agent <agent>.
new_chat_since() {
    local since="$1" agent="$2"
    q "select chat_id from chat where created_ms >= $since and parent_chat_id = '' and agent = '$agent' order by created_ms desc limit 1"
}

# Asks the owner for a new chat and puts its ID into `chat`: agent, lines...
make_chat() {
    local agent="$1" since
    shift
    since="$(now_ms)"
    hands "$@"
    chat="$(new_chat_since "$since" "$agent")"
    is_uuid "$chat" || fail "no new chat of $agent since the step began (the store has none)"
    ok "a new $agent chat: $chat"
}

events() { tool chat read "$1"; }
count_events() { events "$1" | grep -c -- "$2" || true; }
turns_done() { [ "$(count_events "$1" turn_completed)" -ge "$2" ]; }
last_turn_completed() { events "$1" | grep turn_completed | tail -1 | grep "  completed" > /dev/null; }
# A line of the chat of this kind that holds this text. No `grep -q` in a
# pipe: it would close the pipe early, and `pipefail` would see the tool fail.
chat_has() { events "$1" | grep -- "$2" | grep -E -- "$3" > /dev/null; }

# The organization of a chat.
org_of() {
    q "select p.organization_id from chat c join workspace w on w.workspace_id = c.workspace_id join project p on p.project_id = w.project_id where c.chat_id = '$1'"
}

workspace_of() { q "select workspace_id from chat where chat_id = '$1'"; }

journal() { python3 "$here/journal.py" "$1" "$root/state/chats/$2" "${@:3}"; }

# No access token or header value in the log of the engine. Prints a count only.
log_has_no_token() {
    [ -f "$engine_log" ] || return 0
    local found
    found="$(grep -ciE 'bearer [a-z0-9._~+/-]{8,}|access_token|refresh_token' "$engine_log" || true)"
    [ "$found" = 0 ] || { echo "      $found lines of the log look like a token (not printed)"; return 1; }
}

# A step that this run leaves out: its name, then why. `finish` names it.
skip() {
    skipped+=("$1 (skipped)")
    echo "skip  $1: $2"
}

finish() {
    echo
    if [ "${#skipped[@]}" -gt 0 ]; then
        echo "$script PASSED, except: ${skipped[*]}. Passed: ${passed[*]}"
    else
        echo "$script PASSED: ${passed[*]}"
    fi
}
