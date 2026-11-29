#!/bin/bash
# Test 5 of ARCHITECTURE.md section 16 (CONTRACTS-2.md section 8.5): the real
# engine and its Keeper under two LaunchAgents, with a shell that prints at
# full speed in a terminal of the engine.
#
#   tests/keeper/test5.sh
#
# 1. 20 planned restarts (bootout and bootstrap, as a deploy does): the log
#    of the terminal holds every line one time, the shell is the same process,
#    and the epoch never changes.
# 2. 20 restarts with kill -9: the same shell process at the end, a new epoch
#    each time, and the mark "engine restarted" in the log.
# 3. The shell is killed while the engine is down: the terminal shows
#    "exited".
# 4. After the terminal is closed, the Keeper holds nothing.
#
# The labels end in `.test`, the root is /tmp/pw-test5, and both are removed
# at the end. The lead runs it by hand: it is not in the gate.
set -euo pipefail

repo="$(cd "$(dirname "$0")/../.." && pwd -P)"
root="/tmp/pw-test5"
uid="$(id -u)"
keeper_label="com.marclamy.bastion.test5-keeper.test"
engine_label="com.marclamy.bastion.test5-engine.test"
agents="$HOME/Library/LaunchAgents"
rounds="${TEST5_ROUNDS:-20}"
shell_pid=""

cleanup() {
    launchctl bootout "gui/$uid/$engine_label" 2>/dev/null || true
    launchctl bootout "gui/$uid/$keeper_label" 2>/dev/null || true
    rm -f "$agents/$keeper_label.plist" "$agents/$engine_label.plist"
    if [ -n "$shell_pid" ]; then kill -9 "$shell_pid" 2>/dev/null || true; fi
    rm -rf "$root"
}
trap cleanup EXIT
cleanup

(cd "$repo/engine" && cargo build -q -p bastion-cli)
mkdir -p "$root/bin"
cp "$repo/engine/target/debug/bastiond" "$repo/engine/target/debug/bastion" "$root/bin/"
tool() { "$root/bin/bastion" --root "$root" "$@"; }

plist() { # label, keep alive on a clean exit (true or false), arguments...
    local label="$1" keep="$2"
    shift 2
    {
        printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict>\n'
        printf '<key>Label</key><string>%s</string>\n<key>ProgramArguments</key><array>\n' "$label"
        for arg in "$@"; do printf '<string>%s</string>\n' "$arg"; done
        printf '</array>\n<key>RunAtLoad</key><true/>\n'
        printf '<key>KeepAlive</key><dict><key>SuccessfulExit</key><%s/></dict>\n' "$keep"
        printf '<key>ThrottleInterval</key><integer>1</integer>\n'
        printf '<key>ProcessType</key><string>Interactive</string>\n'
        printf '<key>LimitLoadToSessionType</key><string>Aqua</string>\n'
        printf '<key>AbandonProcessGroup</key><true/>\n'
        printf '<key>EnvironmentVariables</key><dict><key>SHELL</key><string>/bin/sh</string><key>PATH</key><string>/usr/bin:/bin:/usr/sbin:/sbin</string></dict>\n'
        printf '<key>StandardErrorPath</key><string>%s/%s.err</string>\n' "$root" "$label"
        printf '</dict></plist>\n'
    } > "$agents/$label.plist"
}

fail() { printf 'TEST 5 FAILED: %s\n' "$*" >&2; tail -5 "$root/state/bastiond.log" >&2 || true; exit 1; }
wait_for() { # a command that must come true within 20 s
    for _ in $(seq 1 200); do
        if "$@" > /dev/null 2>&1; then return 0; fi
        sleep 0.1
    done
    fail "timed out: $*"
}
engine_pid() { launchctl print "gui/$uid/$engine_label" 2>/dev/null | awk '$1 == "pid" { print $3 }'; }
engine_gone() { ! launchctl print "gui/$uid/$engine_label" > /dev/null 2>&1; }
engine_answers() { tool term list; }
log_bytes() { cat "$root/state/terminals/$id"/*.seg | wc -c | tr -d ' '; }
log_grows() { local a b; a=$(log_bytes); sleep 0.1; b=$(log_bytes); [ "$b" -gt "$a" ]; }
# The epoch of the terminal, from the log of the engine side: `meta` holds a
# line "epoch <n> ..." for each new one.
epochs() { grep -c '^epoch ' "$root/state/terminals/$id/meta"; }
shell_alive() { kill -0 "$shell_pid" 2> /dev/null; }

plist "$keeper_label" true "$root/bin/bastiond" --role keeper --root "$root"
plist "$engine_label" false "$root/bin/bastiond" --role local --root "$root" --name "Test 5"
launchctl bootstrap "gui/$uid" "$agents/$keeper_label.plist"
wait_for test -S "$root/state/keeper.sock"
launchctl bootstrap "gui/$uid" "$agents/$engine_label.plist"
wait_for engine_answers

id="$(tool term open --folder /tmp)"
tool term input "$id" "i=0; while [ ! -e $root/stop ]; do i=\$((i+1)); echo \"n \$i\"; done; echo \"END \$i\""
wait_for log_grows
shell_pid="$(sqlite3 "$root/state/bastion.db" "SELECT pid FROM terminal WHERE terminal_id = '$id'")"
[ -n "$shell_pid" ] && [ "$shell_pid" != 0 ] || fail "the store has no process for the terminal"
shell_alive || fail "the shell of the store does not run"
first_epochs="$(epochs)"

echo "test 5: $rounds planned restarts (bootout, bootstrap)"
for i in $(seq 1 "$rounds"); do
    launchctl bootout "gui/$uid/$engine_label"
    wait_for engine_gone
    shell_alive || fail "the shell died at planned restart $i"
    launchctl bootstrap "gui/$uid" "$agents/$engine_label.plist"
    wait_for engine_answers
    wait_for log_grows
done
[ "$(epochs)" = "$first_epochs" ] || fail "a planned restart made a new epoch ($first_epochs before, $(epochs) after)"
# One planned stop more, so that the exact part ends at a known place.
launchctl bootout "gui/$uid/$engine_label"
wait_for engine_gone
planned_bytes="$(log_bytes)"
launchctl bootstrap "gui/$uid" "$agents/$engine_label.plist"
wait_for engine_answers

echo "test 5: $rounds restarts with kill -9 (launchd starts the engine again)"
for i in $(seq 1 "$rounds"); do
    old="$(engine_pid)"
    kill -9 "$old"
    new_engine() { local now; now="$(engine_pid)"; [ -n "$now" ] && [ "$now" != "$old" ] && tool term list; }
    wait_for new_engine
    shell_alive || fail "the shell died at kill -9 restart $i"
    wait_for log_grows
done
crash_epochs="$(( $(epochs) - first_epochs ))"
[ "$crash_epochs" = "$rounds" ] || fail "$rounds crashes made $crash_epochs new epochs"

touch "$root/stop"
ended() { cat "$root/state/terminals/$id"/*.seg | tail -c 2000 | grep -a -q '^END '; }
wait_for ended
tool term list | grep -q "$id.*running" || fail "the terminal is not running at the end"

# The log: every line of the planned part one time, in order.
python3 - "$root/state/terminals/$id" "$planned_bytes" <<'PY' || fail "the log"
import glob, re, sys
folder, planned = sys.argv[1], int(sys.argv[2])
data = b"".join(open(path, "rb").read() for path in sorted(glob.glob(folder + "/*.seg")))
def numbers(raw):
    # The terminal of macOS sometimes writes two carriage returns before a line
    # feed. That is the terminal, not the log.
    return [int(m.group(1)) for m in re.finditer(rb"^n (\d+)\r*$", raw, re.M)]
exact = numbers(data[:planned])
if not exact or exact != list(range(1, len(exact) + 1)):
    bad = next((i for i, n in enumerate(exact, 1) if n != i), None)
    at = data.find(b"n %d\r" % (bad - 1))
    sys.exit(f"the planned part is not 1, 2, 3, ...: line {bad} of {len(exact)} is {exact[bad - 1]}. Around it: {data[max(0, at - 60):at + 120]!r}")
rest = numbers(data[planned:])
breaks = sum(1 for a, b in zip(rest, rest[1:]) if b != a + 1)
marks = data.count(b"engine restarted: output may be missing here")
print(f"test 5: {len(exact)} lines through the planned restarts with nothing lost and nothing twice. "
      f"{len(rest)} lines through the crashes, {breaks} breaks, {marks} marks")
PY

# 3. The shell ends while the engine is down.
launchctl bootout "gui/$uid/$engine_label"
wait_for engine_gone
kill -9 "$shell_pid"
launchctl bootstrap "gui/$uid" "$agents/$engine_label.plist"
wait_for engine_answers
exited() { tool term list | grep -q "$id.*exited"; }
wait_for exited
shell_pid=""

# 4. After the close, the Keeper holds nothing.
tool term close "$id" > /dev/null
held="$(tool doctor | awk '$2 == "keeper" { print }')"
echo "test 5: $held"
echo "$held" | grep -q 'holds 0 ' || fail "the Keeper still holds a descriptor: $held"
echo "TEST 5 PASSED"
