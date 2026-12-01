#!/bin/sh
# Runs inside the Linux VM (card E14), in the folder of `bastiond` and
# `bastion`. Plain sh: Alpine has busybox, not bash.
set -eu
root=/tmp/pw-linux
log="$root/state/bastiond.log"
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
SHELL=/bin/sh ./bastiond --role local --root "$root" &
engine=$!

tries=0
while [ ! -S "$root/state/bastiond.sock" ] || [ ! -f "$root/state/bastion.db" ]; do
    tries=$((tries + 1))
    [ "$tries" -le 100 ] || fail "the engine was not ready in 10 seconds"
    kill -0 "$engine" 2> /dev/null || fail "the engine ended at its start"
    sleep 0.1
done

checks="$(./bastion --root "$root" doctor || true)"
echo "$checks"
echo "$checks" | grep -q '^ok *state-folder' || fail "doctor: state-folder is not ok"
echo "$checks" | grep -q '^ok *engine' || fail "doctor: engine is not ok"

id="$(./bastion --root "$root" term open --folder /tmp)" || fail "term open"
[ "${#id}" -eq 36 ] || fail "term open printed no terminal ID: $id"

# The shell of the terminal does the sum, not this script.
# shellcheck disable=SC2016
./bastion --root "$root" term input "$id" 'echo linux-$((6*7))' || fail "term input"

tries=0
until ./bastion --root "$root" term read "$id" | grep -q 'linux-42'; do
    tries=$((tries + 1))
    [ "$tries" -le 25 ] || fail "no linux-42 on the screen in 5 seconds: $(./bastion --root "$root" term read "$id")"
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
[ ! -e "$root/state/bastiond.sock" ] || fail "the socket file is still there"

# Part 2: with a Keeper, a restart of the engine stops no terminal
# (CONTRACTS-2.md section 8). A planned stop, then a kill -9.
root=/tmp/pw-linux-keeper
log="$root/state/bastiond.log"
rm -rf "$root"
./bastiond --role keeper --root "$root" &
keeper=$!
start_engine() {
    SHELL=/bin/sh ./bastiond --role local --root "$root" &
    engine=$!
    tries=0
    until ./bastion --root "$root" term list > /dev/null 2>&1; do
        tries=$((tries + 1))
        [ "$tries" -le 100 ] || fail "the engine with a Keeper was not ready in 10 seconds"
        sleep 0.1
    done
}
screen_has() {
    tries=0
    until ./bastion --root "$root" term read "$id" | grep -q "$1"; do
        tries=$((tries + 1))
        [ "$tries" -le 25 ] || fail "no $1 on the screen: $(./bastion --root "$root" term read "$id")"
        sleep 0.2
    done
}
tries=0
while [ ! -S "$root/state/keeper.sock" ]; do
    tries=$((tries + 1))
    [ "$tries" -le 50 ] || fail "the Keeper was not ready in 5 seconds"
    sleep 0.1
done
start_engine
./bastion --root "$root" doctor | grep -q '^ok *keeper *the Keeper holds 0' || fail "doctor: the Keeper does not answer"
id="$(./bastion --root "$root" term open --folder /tmp)" || fail "term open with a Keeper"
./bastion --root "$root" term input "$id" 'MARK=kept; echo before' || fail "term input"
screen_has before
./bastion --root "$root" doctor | grep -q 'the Keeper holds 1' || fail "the Keeper does not hold the terminal"

kill -TERM "$engine"
wait "$engine" || fail "the planned stop with a Keeper did not end with status 0"
start_engine
# shellcheck disable=SC2016
./bastion --root "$root" term input "$id" 'echo planned-$MARK' || fail "term input after the planned stop"
screen_has planned-kept

kill -KILL "$engine"
wait "$engine" 2> /dev/null || true
start_engine
# shellcheck disable=SC2016
./bastion --root "$root" term input "$id" 'echo crashed-$MARK' || fail "term input after the crash"
screen_has crashed-kept
screen_has 'engine restarted'

./bastion --root "$root" term close "$id" || fail "term close"
./bastion --root "$root" doctor | grep -q 'the Keeper holds 0' || fail "the Keeper still holds a descriptor after the close"
kill -TERM "$engine"
wait "$engine" || fail "the engine did not end clean"
engine=""
kill -TERM "$keeper"
wait "$keeper" || fail "the Keeper did not end with status 0"
echo "LINUX KEEPER TEST PASSED: the same shell through a planned stop and a kill -9"

echo "LINUX TERMINAL TEST PASSED"
