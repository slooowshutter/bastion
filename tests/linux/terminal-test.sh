#!/bin/sh
# Runs inside the Linux VM (card E14), in the folder of `pitwalld` and
# `pitwall`. Plain sh: Alpine has busybox, not bash.
set -eu
root=/tmp/pw-linux
log="$root/state/pitwalld.log"
engine=""

fail() {
    echo "LINUX TERMINAL TEST FAILED: $1"
    if [ -f "$log" ]; then
        echo "--- the log of the engine:"
        cat "$log"
    fi
    if [ -n "$engine" ]; then
        kill -KILL "$engine" 2> /dev/null || true
    fi
    exit 1
}

rm -rf "$root"
# The shell of the terminal: Alpine has no SHELL for every user.
SHELL=/bin/sh ./pitwalld --role local --root "$root" &
engine=$!

tries=0
while [ ! -S "$root/state/pitwalld.sock" ] || [ ! -f "$root/state/engine.json" ]; do
    tries=$((tries + 1))
    [ "$tries" -le 100 ] || fail "the engine was not ready in 10 seconds"
    kill -0 "$engine" 2> /dev/null || fail "the engine ended at its start"
    sleep 0.1
done

checks="$(./pitwall --root "$root" doctor || true)"
echo "$checks"
echo "$checks" | grep -q '^ok *state-folder' || fail "doctor: state-folder is not ok"
echo "$checks" | grep -q '^ok *engine' || fail "doctor: engine is not ok"

id="$(./pitwall --root "$root" term open --folder /tmp)" || fail "term open"
[ "${#id}" -eq 36 ] || fail "term open printed no terminal ID: $id"

# The shell of the terminal does the sum, not this script.
# shellcheck disable=SC2016
./pitwall --root "$root" term input "$id" 'echo linux-$((6*7))' || fail "term input"

tries=0
until ./pitwall --root "$root" term read "$id" | grep -q 'linux-42'; do
    tries=$((tries + 1))
    [ "$tries" -le 25 ] || fail "no linux-42 on the screen in 5 seconds: $(./pitwall --root "$root" term read "$id")"
    sleep 0.2
done

kill -TERM "$engine"
tries=0
while kill -0 "$engine" 2> /dev/null; do
    tries=$((tries + 1))
    [ "$tries" -le 50 ] || fail "the engine did not end in 5 seconds after SIGTERM"
    sleep 0.1
done
status=0
wait "$engine" || status=$?
engine=""
[ "$status" -eq 0 ] || fail "the engine ended with status $status"
[ ! -e "$root/state/pitwalld.sock" ] || fail "the socket file is still there"

echo "LINUX TERMINAL TEST PASSED"
