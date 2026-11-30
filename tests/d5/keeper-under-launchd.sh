#!/bin/bash
# Test D5 (IMPLEMENTATION.md section 10, first half of test 5 of ARCHITECTURE.md
# section 16): the real Keeper (`bastiond --role keeper`, card E29) under its
# own LaunchAgent holds a PTY. A small stand-in engine under
# another LaunchAgent takes it over a Unix socket. The engine is restarted 20
# times in the planned way (bootout and bootstrap, as deploy-host.sh does) and
# 20 times with kill -9, while a shell prints at full speed.
#
#   tests/d5/keeper-under-launchd.sh
#
# Passes when: after the planned restarts the log holds every line one time,
# the shell is the same process at the end, and the Keeper holds 0 descriptors
# after the drop. After the kill -9 restarts only the shell is checked: bytes
# that a killed engine read and did not log are lost by design (section 4.2).
# Both jobs use a label that ends in `.test` and are removed at the end.
set -euo pipefail

repo="$(cd "$(dirname "$0")/../.." && pwd -P)"
root="/tmp/pw-d5"
uid="$(id -u)"
keeper_label="com.marclamy.bastion.d5-keeper.test"
engine_label="com.marclamy.bastion.d5-engine.test"
agents="$HOME/Library/LaunchAgents"
sock="$root/state/keeper.sock"
restarts="${D5_RESTARTS:-20}"

cleanup() {
    launchctl bootout "gui/$uid/$engine_label" 2>/dev/null || true
    launchctl bootout "gui/$uid/$keeper_label" 2>/dev/null || true
    rm -f "$agents/$keeper_label.plist" "$agents/$engine_label.plist"
    if [ -f "$root/child.pid" ]; then kill -9 "$(cat "$root/child.pid")" 2>/dev/null || true; fi
    rm -rf "$root"
}
trap cleanup EXIT
cleanup

(cd "$repo/engine" && cargo build -q -p bastion-term --example d5_keeper && cargo build -q -p bastion-cli --bin bastiond)
mkdir -p "$root"
cp "$repo/engine/target/debug/examples/d5_keeper" "$root/d5_keeper"
cp "$repo/engine/target/debug/bastiond" "$root/bastiond"
bin="$root/d5_keeper"

# The same keys as deploy/launchagent.plist.template.
plist() { # label, keep alive (true or false), arguments...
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
        printf '<key>StandardErrorPath</key><string>%s/%s.err</string>\n' "$root" "$label"
        printf '</dict></plist>\n'
    } > "$agents/$label.plist"
}

wait_for() { # a command that must come true within 10 s
    for _ in $(seq 1 100); do
        if "$@" 2>/dev/null; then return 0; fi
        sleep 0.1
    done
    printf 'D5 FAILED: timed out: %s\n' "$*" >&2
    cat "$root"/*.err >&2 || true
    exit 1
}
engine_pid() { launchctl print "gui/$uid/$engine_label" 2>/dev/null | awk '$1 == "pid" { print $3 }'; }
engine_runs() { [ -n "$(engine_pid)" ]; }
engine_gone() { ! launchctl print "gui/$uid/$engine_label" >/dev/null 2>&1; }
log_grows() { local a b; a=$(stat -f %z "$root/log"); sleep 0.05; b=$(stat -f %z "$root/log"); [ "$b" -gt "$a" ]; }

plist "$keeper_label" false "$root/bastiond" --role keeper --root "$root"
plist "$engine_label" false "$bin" engine "$sock" "$root"
launchctl bootstrap "gui/$uid" "$agents/$keeper_label.plist"
wait_for test -S "$sock"
launchctl bootstrap "gui/$uid" "$agents/$engine_label.plist"
wait_for test -s "$root/child.pid"
child="$(cat "$root/child.pid")"
wait_for log_grows

echo "D5: $restarts planned restarts (bootout, bootstrap)"
for i in $(seq 1 "$restarts"); do
    launchctl bootout "gui/$uid/$engine_label"
    wait_for engine_gone
    kill -0 "$child" || { echo "D5 FAILED: the shell died at planned restart $i" >&2; exit 1; }
    launchctl bootstrap "gui/$uid" "$agents/$engine_label.plist"
    wait_for engine_runs
    wait_for log_grows
done

echo "D5: $restarts restarts with kill -9 (launchd starts the engine again)"
# One planned stop more, so that the exact part ends at a known line.
launchctl bootout "gui/$uid/$engine_label"
wait_for engine_gone
planned_lines="$(wc -l < "$root/log" | tr -d ' ')"
launchctl bootstrap "gui/$uid" "$agents/$engine_label.plist"
wait_for engine_runs
for i in $(seq 1 "$restarts"); do
    old="$(engine_pid)"
    kill -9 "$old"
    new_engine() { local now; now="$(engine_pid)"; [ -n "$now" ] && [ "$now" != "$old" ]; }
    wait_for new_engine
    kill -0 "$child" || { echo "D5 FAILED: the shell died at kill -9 restart $i" >&2; exit 1; }
    wait_for log_grows
done

# The end: the shell prints END, the engine reads it, then a planned stop.
touch "$root/stop"
ended() { tail -c 64 "$root/log" | grep -q '^END '; }
wait_for ended
launchctl bootout "gui/$uid/$engine_label"
wait_for engine_gone
kill -0 "$child" || { echo "D5 FAILED: the shell is not the same process at the end" >&2; exit 1; }

echo "D5: engine processes: $(wc -l < "$root/runs" | tr -d ' '), lines before the kill -9 part: $planned_lines, log bytes: $(stat -f %z "$root/log")"
"$bin" verify "$root" "$planned_lines"
[ "$("$bin" list "$sock")" = "t1" ] || { echo "D5 FAILED: the Keeper lost the descriptor" >&2; exit 1; }
"$bin" drop "$sock" t1 >/dev/null
[ "$("$bin" list "$sock")" = "" ] || { echo "D5 FAILED: the Keeper still holds a descriptor" >&2; exit 1; }
# With the last master closed, the kernel hangs the shell up.
kill -9 "$child" 2>/dev/null || true
echo "D5 PASSED"
