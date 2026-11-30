#!/bin/bash
# Test 19 of CONTRACTS-6.md section 11, as far as one Mac can run it, with
# the real programs: a dev server that listens only on 127.0.0.1 of the host,
# in a terminal of a workspace, opens at localhost on the client through a
# forward, with hot reload over a WebSocket.
#
#   tests/workspace/test19.sh [folder of bastiond and bastion]
#
# With no folder, it builds the engine of this repository. Everything is in
# /tmp/pw-test19, removed at the end. The lead runs it by hand: it is not in
# the gate.
#
# The host and the client are this one machine: the engine runs with the
# role `host` on the tailnet address of this Mac, and the client side of the
# forward is `bastion forward`, which does what the app does (card A33).
# Without Tailscale the engine runs with the role `local`, which has no
# WebSocket: then only the list of the ports is tested, and the test says so.
#
# What needs a real tailnet with two machines, and is not tested here: a peer
# that is another device of the owner (`tailscale whois` of a remote address,
# a device with a tag, a device of another user), the forward of the app
# itself with a browser, and the scan of the ports on a Linux host.
set -euo pipefail

top="/tmp/pw-test19"
root="$top/root"
engine=""
forwards=""

pids="/tmp/pw-test19.pids"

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
    # The shells of the terminals and the dev server are in the family of
    # the engine, the listener outside is a child of this script: all are
    # listed before their parents end.
    local all
    # shellcheck disable=SC2046,SC2086
    all="$(family $engine $forwards $(pgrep -P $$ 2>/dev/null || true) $(leftovers))"
    # shellcheck disable=SC2086
    [ -z "$forwards" ] || kill $forwards 2>/dev/null || true
    [ -z "$engine" ] || kill -TERM "$engine" 2>/dev/null || true
    sleep 0.5
    # shellcheck disable=SC2086
    [ -z "$all" ] || kill $all 2>/dev/null || true
    rm -f "$pids"
    # Bash then says nothing about the children that were just ended.
    wait 2>/dev/null || true
    rm -rf "$top"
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
    echo "TEST 19 FAILED: $1"
    [ ! -f "$root/state/bastiond.log" ] || tail -30 "$root/state/bastiond.log"
    exit 1
}
wait_for() { # what, command...
    local what="$1" tries=0
    shift
    until "$@" >/dev/null 2>&1; do
        tries=$((tries + 1))
        [ "$tries" -le 600 ] || fail "$what did not happen in 60 seconds"
        sleep 0.1
    done
}
has() { grep "$@" > /dev/null; }
quiet_git() { git -c user.name=test -c user.email=test@example.com -c init.defaultBranch=main "$@"; }
in_log() { has "$1" "$root/state/bastiond.log"; }

# The tailnet address of this machine, when Tailscale runs.
tailnet="$(tailscale status --json 2>/dev/null | python3 -c '
import json, sys
status = json.load(sys.stdin)
if status.get("BackendState") == "Running":
    print(next(ip for ip in status["Self"]["TailscaleIPs"] if "." in ip))
' 2>/dev/null || true)"
engine_port=$((20000 + $$ % 20000))
if [ -n "$tailnet" ]; then
    SHELL=/bin/sh "$top/bin/bastiond" --role host --name "Test 19" --port "$engine_port" --root "$root" &
    echo $! >> "$pids"
else
    SHELL=/bin/sh "$top/bin/bastiond" --role local --root "$root" &
    echo $! >> "$pids"
fi
engine=$!
wait_for "the start of the engine" tool term list

# The dev server: a page, a big file, and a WebSocket at /ws that says
# "reload" each time the page changes. It listens on 127.0.0.1 only, on a
# port that the system picks, and writes the number into a file.
cat > "$top/devserver.py" <<'PY'
import base64, hashlib, os, socket, sys, threading, time
page, port_file = sys.argv[1], sys.argv[2]
BIG = 50 * 1024 * 1024
def piece(at, size):
    return bytes((i * 31 ^ (i >> 16)) & 255 for i in range(at, at + size))
BLOCK = piece(0, 65536)
def serve(conn):
    head = b""
    while b"\r\n\r\n" not in head:
        got = conn.recv(4096)
        if not got:
            return conn.close()
        head += got
    lines = head.decode("latin-1").split("\r\n")
    path = lines[0].split(" ")[1]
    headers = {k.lower(): v for k, v in (line.split(": ", 1) for line in lines[1:] if ": " in line)}
    if path == "/ws" and headers.get("upgrade", "").lower() == "websocket":
        accept = base64.b64encode(hashlib.sha1((headers["sec-websocket-key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest()).decode()
        conn.sendall(("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: %s\r\n\r\n" % accept).encode())
        seen = os.stat(page).st_mtime_ns
        for _ in range(3000):
            time.sleep(0.1)
            now = os.stat(page).st_mtime_ns
            if now != seen:
                seen = now
                text = b"reload " + open(page, "rb").read().strip()
                conn.sendall(bytes([0x81, len(text)]) + text)
    elif path == "/big":
        conn.sendall(("HTTP/1.1 200 OK\r\nContent-Length: %d\r\nConnection: close\r\n\r\n" % BIG).encode())
        # The pattern has a period of 65536 bytes only in its low part: each
        # block is made for its place.
        for at in range(0, BIG, 65536):
            conn.sendall(BLOCK if at == 0 else piece(at, 65536))
    else:
        body = open(page, "rb").read()
        conn.sendall(("HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nContent-Length: %d\r\nConnection: close\r\n\r\n" % len(body)).encode() + body)
    conn.close()
s = socket.socket()
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", 0))
s.listen()
open(port_file + ".part", "w").write(str(s.getsockname()[1]))
os.rename(port_file + ".part", port_file)
while True:
    conn, _ = s.accept()
    threading.Thread(target=serve, args=(conn,), daemon=True).start()
PY

# A project and one workspace.
main="$top/home/alpha"
mkdir -p "$main"
quiet_git init -q --bare "$top/alpha.git"
quiet_git -C "$main" init -q
echo "version one" > "$main/page.txt"
quiet_git -C "$main" add .
quiet_git -C "$main" commit -q -m first
quiet_git -C "$main" remote add origin "$top/alpha.git"
quiet_git -C "$main" push -q origin main
project="$(tool project open "$main")" || fail "project open"
ws="$(tool workspace create "$project")" || fail "workspace create"
ready() { tool workspace list | has "^$ws  ready "; }
wait_for "a ready workspace" ready
folder="$root/w/$ws"

# The dev server runs in a terminal of the workspace, as `npm run dev` would.
term="$(tool term open --workspace "$ws")" || fail "term open"
tool term input "$term" "python3 $top/devserver.py $folder/page.txt $top/dev.port" || fail "term input"
wait_for "the start of the dev server" test -s "$top/dev.port"
port="$(cat "$top/dev.port")"
lsof -nP -iTCP:"$port" -sTCP:LISTEN | has "127.0.0.1:$port" || fail "the dev server does not listen on 127.0.0.1:$port"
[ "$(lsof -nP -iTCP:"$port" -sTCP:LISTEN | grep -c LISTEN)" = 1 ] || fail "the dev server listens on more than 127.0.0.1"

# Something else on the loopback of the host, in no workspace.
python3 -c "
import os, socket, sys
s = socket.socket(); s.bind(('127.0.0.1', 0)); s.listen()
open('$top/outside.port.part', 'w').write(str(s.getsockname()[1])); os.rename('$top/outside.port.part', '$top/outside.port')
while True:
    c, _ = s.accept(); c.sendall(b'HTTP/1.1 200 OK\r\nContent-Length: 6\r\n\r\nsecret'); c.close()
" "$top/" &
wait_for "the listener outside" test -s "$top/outside.port"
outside="$(cat "$top/outside.port")"

# 11.1: the port is listed for its workspace, with its process. The first
# look of the tool starts the scan, a later one shows what it found.
listed() { tool workspace ports "$ws" | has "^$port  127.0.0.1  "; }
wait_for "the port $port in the list of the workspace" listed
echo "ports of the workspace:"
tool workspace ports "$ws"
tool workspace ports "$ws" | has "^$outside " && fail "a port outside the workspace is listed"

if [ -z "$tailnet" ]; then
    echo "TEST 19 PASSED IN PART: the port of the dev server is listed. The forward was NOT tested: Tailscale does not run on this machine, and the role local has no WebSocket"
    exit 0
fi

# A device, as the app has one. The token stays in a file.
tool token new "test 19" > "$top/device"
device="$(awk '$1 == "device" {print $2}' "$top/device")"
umask 077
awk '$1 == "token" {print $2}' "$top/device" > "$top/token"
rm "$top/device"
host="$tailnet:$engine_port"

# The dev server is not reachable on the tailnet address of the host.
curl -s --max-time 3 "http://$tailnet:$port/" > /dev/null && fail "the dev server answers on the tailnet address with no forward"

# 11.2, the checks before the upgrade, in plain HTTP. Each header set is a file.
upgrade="Connection: Upgrade
Upgrade: websocket
Sec-WebSocket-Version: 13
Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ=="
status() { # header file, path
    curl -s -o /dev/null --max-time 3 -w '%{http_code}' -H @"$1" "http://$host$2" || true
}
printf '%s\nAuthorization: Bearer %s:%s\n' "$upgrade" "$device" "$(cat "$top/token")" > "$top/h.good"
printf '%s\nAuthorization: Bearer %s:%s\n' "$upgrade" "$device" "$(printf '%064d' 0)" > "$top/h.wrong"
printf '%s\n' "$upgrade" > "$top/h.none"
printf '%s\nAuthorization: Bearer %s:%s\nOrigin: http://localhost:%s\n' "$upgrade" "$device" "$(cat "$top/token")" "$port" > "$top/h.origin"
printf '%s\nAuthorization: Bearer %s:%s\nHost: evil.example\n' "$upgrade" "$device" "$(cat "$top/token")" > "$top/h.host"
expect() { # what, wanted, header file, path
    local got
    got="$(status "$3" "$4")"
    [ "$got" = "$2" ] || fail "$1: HTTP $got, not $2"
    echo "ok    $1: HTTP $got"
}
expect "a good request is upgraded" 101 "$top/h.good" "/v1/fwd/$ws/$port"
expect "a wrong token" 403 "$top/h.wrong" "/v1/fwd/$ws/$port"
expect "no token" 403 "$top/h.none" "/v1/fwd/$ws/$port"
expect "a request with an Origin (a web page)" 403 "$top/h.origin" "/v1/fwd/$ws/$port"
expect "a wrong Host header" 403 "$top/h.host" "/v1/fwd/$ws/$port"
expect "a port of the host outside the workspace" 404 "$top/h.good" "/v1/fwd/$ws/$outside"
expect "a workspace that does not exist" 404 "$top/h.good" "/v1/fwd/00000000-0000-4000-8000-000000000000/$port"
expect "a path that is no forward" 404 "$top/h.good" "/v1/fwd/$ws/0"
in_log "forward refused: not found" || fail "the log has no line for the refused port"

# The forward, as the app opens it: 127.0.0.1 of the client, the same number
# or the next free one (here the host is the client, so the number is taken).
tool forward "$ws" "$port" --host "$host" --device "$device" --token-file "$top/token" > "$top/forward.out" &
forwards="$forwards $!"
wait_for "the local port of the forward" test -s "$top/forward.out"
local_url="http://$(cat "$top/forward.out")"
[ "$local_url" != "http://localhost:$port" ] || fail "the forward took the port of the dev server itself"
echo "the dev server of the workspace is at $local_url"

[ "$(curl -s --max-time 10 "$local_url/")" = "version one" ] || fail "the page did not come through the forward"

# Hot reload: a WebSocket through the forward stays open, and gets a
# message when the page changes in the workspace.
python3 - "${local_url#http://localhost:}" > "$top/reload.out" <<'PY' &
import socket, sys
s = socket.create_connection(("127.0.0.1", int(sys.argv[1])), timeout=60)
s.sendall(b"GET /ws HTTP/1.1\r\nHost: localhost\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n")
head = b""
while b"\r\n\r\n" not in head:
    head += s.recv(1)
assert head.startswith(b"HTTP/1.1 101"), head
print("open", flush=True)
frame = b""
while len(frame) < 2 or len(frame) < 2 + frame[1]:
    frame += s.recv(1)
print(frame[2:].decode(), flush=True)
PY
reloader=$!
wait_for "the WebSocket of the hot reload" has open "$top/reload.out"
sleep 1
echo "version two" > "$folder/page.txt"
wait "$reloader" || fail "the WebSocket of the hot reload ended with an error"
has "^reload version two$" "$top/reload.out" || fail "no reload message came through the forward: $(cat "$top/reload.out")"
[ "$(curl -s --max-time 10 "$local_url/")" = "version two" ] || fail "the page after the change is not the new one"
echo "ok    hot reload over a WebSocket through the forward"

# A download of 50 MB arrives whole.
sum="$(python3 -c "
import hashlib
h = hashlib.sha256()
for at in range(0, 50 * 1024 * 1024, 65536):
    h.update(bytes((i * 31 ^ (i >> 16)) & 255 for i in range(at, at + 65536)))
print(h.hexdigest())")"
got="$(curl -s --max-time 120 "$local_url/big" | shasum -a 256 | awk '{print $1}')"
[ "$got" = "$sum" ] || fail "the 50 MB download is not whole: $got"
echo "ok    a download of 50 MB through the forward"

# A forward to the port outside the workspace carries nothing.
tool forward "$ws" "$outside" --host "$host" --device "$device" --token-file "$top/token" > "$top/forward2.out" &
forwards="$forwards $!"
wait_for "the local port of the second forward" test -s "$top/forward2.out"
answer="$(curl -s --max-time 5 "http://$(cat "$top/forward2.out")/" || true)"
[ -z "$answer" ] || fail "a port outside the workspace answered through a forward: $answer"
echo "ok    a port outside the workspace answers nothing through a forward"

# The dev server ends: its port leaves the list, and the forward too.
tool term close "$term" || fail "term close"
gone() { [ "$(status "$top/h.good" "/v1/fwd/$ws/$port")" = 404 ]; }
wait_for "the end of the forward to a server that ended" gone
unlisted() { ! tool workspace ports "$ws" | has "^$port "; }
wait_for "the port to leave the list" unlisted

has "$(cat "$top/token")" "$root/state/bastiond.log" && fail "the token is in the log of the engine"

echo "TEST 19 PASSED: a dev server on 127.0.0.1 of the host opens at localhost through a forward, with hot reload over a WebSocket and a 50 MB download. A bad token is 403, a port outside the workspace is 404"
echo "NOT TESTED HERE (needs a tailnet with two machines): a peer that is another device, the forward of the app with a browser, a Linux host"
