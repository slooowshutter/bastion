#!/bin/sh
# Card E48: the scan of the ports on Linux (CONTRACTS-6.md 11.1, `/proc`),
# with the real engine. Runs inside a Linux container or VM, in the folder
# of `bastiond` and `bastion`. Plain sh: Alpine has busybox, not bash.
#
# By hand, with a Docker that runs (as `scripts/test-linux-vm.sh --docker`):
#   scripts/build-linux.sh
#   out=engine/target/aarch64-unknown-linux-musl/release
#   docker run --rm -v "$PWD/$out:/bin-ro:ro" -v "$PWD/tests/linux:/t:ro" alpine \
#     sh -c 'apk add -q --no-cache git github-cli && mkdir /pw && cp /bin-ro/bastiond /bin-ro/bastion /t/ports-test.sh /pw && cd /pw && sh ./ports-test.sh'
# (a project needs `git` and `gh` in the PATH of the engine, also a plain folder).
set -eu
root=/tmp/pw-linux-ports
log="$root/state/bastiond.log"
engine=""

fail() {
    echo "LINUX PORTS TEST FAILED: $1"
    if [ -f "$log" ]; then
        echo "--- the log of the engine:"
        cat "$log"
    fi
    if [ -n "$engine" ]; then
        kill -KILL "$engine" 2> /dev/null || true
    fi
    exit 1
}
tool() { ./bastion --root "$root" "$@"; }

rm -rf "$root" /tmp/pw-linux-project
mkdir -p /tmp/pw-linux-project
echo "plain" > /tmp/pw-linux-project/notes.txt
SHELL=/bin/sh HOME=/tmp ./bastiond --role local --root "$root" &
engine=$!

tries=0
while [ ! -S "$root/state/bastiond.sock" ] || [ ! -f "$root/state/bastion.db" ]; do
    tries=$((tries + 1))
    [ "$tries" -le 100 ] || fail "the engine was not ready in 10 seconds"
    kill -0 "$engine" 2> /dev/null || fail "the engine ended at its start"
    sleep 0.1
done

# A folder with no git is a project with one workspace.
tool project open /tmp/pw-linux-project > /dev/null || fail "project open"
ws="$(tool workspace list | awk '$2 == "ready" {print $1}')"
[ "${#ws}" -eq 36 ] || fail "no ready workspace: $(tool workspace list)"

# A server in a terminal of the workspace, as a grandchild of its shell,
# on 127.0.0.1 only. And one outside of every workspace.
term="$(tool term open --workspace "$ws")" || fail "term open"
tool term input "$term" "sh -c 'nc -l -p 3456 -s 127.0.0.1; true'" || fail "term input"
nc -l -p 3457 -s 127.0.0.1 &
outside=$!

tries=0
until tool workspace ports "$ws" | grep -q '^3456  127.0.0.1  [0-9]*  nc$'; do
    tries=$((tries + 1))
    [ "$tries" -le 100 ] || fail "the port 3456 is not in the list of the workspace: $(tool workspace ports "$ws")"
    sleep 0.2
done
echo "ports of the workspace:"
tool workspace ports "$ws"
[ "$(tool workspace ports "$ws" | wc -l)" -eq 1 ] || fail "more than the port of the workspace is listed"

# The server ends: the list empties.
tool term close "$term" || fail "term close"
tries=0
while tool workspace ports "$ws" | grep -q .; do
    tries=$((tries + 1))
    [ "$tries" -le 100 ] || fail "the port stays in the list after its server ended"
    sleep 0.2
done

kill "$outside" 2> /dev/null || true
kill -TERM "$engine"
wait "$engine" || fail "the engine did not end with status 0"
echo "LINUX PORTS TEST PASSED: the port of a server in a terminal of a workspace is listed from /proc, a port outside is not, and the list empties when the server ends"
