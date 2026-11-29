# The shared part of the scripts of CONTRACTS-7.md 16.1 (card A718).
# Sourced by tests/p7/done-*.sh. It builds the engine's host and the app,
# starts `p7_host` on a free loopback port from 49000, runs one UI test at a
# time on the Simulator device "Bastion p7", and stops everything it started
# (by PID) when the script ends, also when it fails.
#
# The UI tests are `xcodebuild test-without-building ... -only-testing:
# BastionPhoneUITests/A718SimTests/test_<name>`: the target is the XCUITest
# bundle of project.yml, and XCTest runs only methods named `test…`.

set -u
P7_REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
P7_PHONE="$P7_REPO/apple/PhoneApp"
P7_DERIVED="$P7_PHONE/.build/xcode"
P7_APP="$P7_DERIVED/Build/Products/Debug-iphonesimulator/Bastion.app"
P7_DEVICE_NAME="Bastion p7"
P7_BUNDLE="com.marclamy.bastion"
P7_TOOL="$P7_REPO/engine/target/debug/bastion"
P7_HOST_BIN="$P7_REPO/engine/target/debug/examples/p7_host"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

# Short, under /tmp: the local socket path of the host is at most 103 bytes.
P7_WORK="$(mktemp -d /tmp/p7-XXXXXX)"
P7_ROOT="$P7_WORK/root"
P7_SYNC="$P7_WORK/sync"
P7_SHOTS="${P7_SHOTS:-}"
mkdir -p "$P7_SYNC"
P7_PIDS=()
P7_HOST_PID=""
P7_NAME="$(basename "$0" .sh)"
P7_FAILED=""

say() { printf '%s  %s\n' "$(date +%H:%M:%S)" "$*" >&2; }
fail() { say "FAILED: $*"; P7_FAILED="$*"; exit 1; }

p7_cleanup() {
    local status=$?
    exec 9>&- 2>/dev/null || true
    # No override of the status bar stays on the device (p7_device sets one
    # only for screenshots).
    [ -n "${P7_UDID:-}" ] && xcrun simctl status_bar "$P7_UDID" clear >/dev/null 2>&1
    for pid in "${P7_PIDS[@]:-}"; do
        [ -n "$pid" ] && kill "$pid" 2>/dev/null
    done
    for pid in "${P7_PIDS[@]:-}"; do
        [ -n "$pid" ] && wait "$pid" 2>/dev/null
    done
    if [ "$status" -eq 0 ] && [ -z "$P7_FAILED" ]; then
        rm -rf "$P7_WORK" "$P7_ROOT.home"
        echo "$P7_NAME: passed"
    else
        echo "$P7_NAME: failed${P7_FAILED:+ ($P7_FAILED)}; logs in $P7_WORK"
    fi
}
trap p7_cleanup EXIT
trap 'exit 130' INT TERM

# The device "Bastion p7", booted; made (an iPhone 17 Pro) when it is gone.
p7_device() {
    local udid
    udid="$(xcrun simctl list devices -j | /usr/bin/python3 -c '
import json, sys
for runtime, devices in json.load(sys.stdin)["devices"].items():
    for d in devices:
        if d["name"] == sys.argv[1] and d.get("isAvailable", True):
            print(d["udid"]); sys.exit(0)
' "$P7_DEVICE_NAME")"
    if [ -z "$udid" ]; then
        udid="$(xcrun simctl create "$P7_DEVICE_NAME" "com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro")" || fail "the device could not be made"
    fi
    xcrun simctl bootstatus "$udid" -b >/dev/null 2>&1 || fail "the device $P7_DEVICE_NAME did not boot"
    P7_UDID="$udid"
    # Screenshots show a fixed status bar while they are taken; cleared at the end.
    xcrun simctl status_bar "$P7_UDID" clear >/dev/null 2>&1
    if [ -n "$P7_SHOTS" ]; then
        xcrun simctl status_bar "$P7_UDID" override --time 09:41 --batteryState charged --batteryLevel 100 \
            --cellularBars 4 --wifiBars 3 >/dev/null 2>&1 || fail "simctl status_bar override"
    fi
    # The log of the app, for a failure.
    xcrun simctl spawn "$P7_UDID" log stream --level debug --style compact \
        --predicate 'subsystem BEGINSWITH "com.marclamy.bastion"' >"$P7_WORK/app.log" 2>&1 &
    P7_PIDS+=("$!")
}

# The host and the tool, then the app and its tests. Cargo uses its own
# settings, except in a builder's folder of the lead's sandbox, which holds
# its crates in `.cargo-home` and has no network (README.md).
p7_build() {
    say "building p7_host and bastion"
    local cargo_env=()
    if [ -d "$P7_REPO/.cargo-home" ] && [ -z "${CARGO_HOME:-}" ]; then
        cargo_env=(CARGO_NET_OFFLINE=true CARGO_HOME="$P7_REPO/.cargo-home")
    fi
    (cd "$P7_REPO/engine" && env ${cargo_env[@]+"${cargo_env[@]}"} \
        cargo build -q -p bastion-cli --example p7_host --bin bastion) >"$P7_WORK/cargo.log" 2>&1 \
        || fail "cargo build (see $P7_WORK/cargo.log)"
    say "building the app and its UI tests"
    (cd "$P7_PHONE" && xcodegen generate --quiet && exec xcodebuild -project BastionPhone.xcodeproj -scheme BastionPhone \
        -configuration Debug -destination "platform=iOS Simulator,id=$P7_UDID" -derivedDataPath "$P7_DERIVED" \
        -skipPackagePluginValidation -skipMacroValidation build-for-testing) >"$P7_WORK/xcodebuild.log" 2>&1 &
    local pid=$!
    P7_PIDS+=("$pid")
    wait "$pid" || fail "xcodebuild build-for-testing (see $P7_WORK/xcodebuild.log)"
}

# Uninstalls the app (its data and its Keychain items go with it), then
# installs the bundle that was built.
p7_fresh_install() {
    xcrun simctl terminate "$P7_UDID" "$P7_BUNDLE" >/dev/null 2>&1
    xcrun simctl uninstall "$P7_UDID" "$P7_BUNDLE" >/dev/null 2>&1
    xcrun simctl install "$P7_UDID" "$P7_APP" || fail "simctl install"
}

# The first free loopback port from 49000.
p7_port() {
    local port=49000
    while lsof -nP -iTCP:"$port" -sTCP:LISTEN >/dev/null 2>&1; do port=$((port + 1)); done
    echo "$port"
}

# Starts p7_host on a free port with `--with-parent` (its standard input is
# a pipe that this script holds: when the script dies, the host ends too),
# and waits for its chat line. Sets P7_PORT, P7_CHAT_ID, P7_HOST_NAME, P7_WORKSPACE_ID.
p7_host_start() {
    local delay="${1:-3000}"
    P7_DELAY="$delay"
    P7_PORT="${2:-$(p7_port)}"
    touch "$P7_WORK/host.out"
    local from=$(( $(wc -l <"$P7_WORK/host.out") + 1 ))
    mkfifo "$P7_WORK/host.in"
    "$P7_HOST_BIN" --root "$P7_ROOT" --port "$P7_PORT" --approval-delay-ms "$delay" --with-parent \
        <"$P7_WORK/host.in" >>"$P7_WORK/host.out" 2>>"$P7_WORK/host.err" &
    P7_HOST_PID=$!
    P7_PIDS+=("$P7_HOST_PID")
    exec 9>"$P7_WORK/host.in"
    local i
    for i in $(seq 1 120); do
        tail -n +"$from" "$P7_WORK/host.out" | grep -q '^chat ' && break
        kill -0 "$P7_HOST_PID" 2>/dev/null || fail "p7_host ended (see $P7_WORK/host.err)"
        sleep 0.5
    done
    P7_CHAT_ID="$(tail -n +"$from" "$P7_WORK/host.out" | awk '/^chat /{print $2}' | tail -1)"
    [ -n "$P7_CHAT_ID" ] || fail "p7_host printed no chat"
    P7_PORT="$(tail -n +"$from" "$P7_WORK/host.out" | awk '/^listening on /{print $3}' | tail -1 | sed 's/.*://')"
    P7_HOST_NAME="P7 host"
    P7_WORKSPACE_ID="$(pw workspace list | awk 'NR==1{print $1}')"
    [ -n "$P7_WORKSPACE_ID" ] || fail "no workspace on the host"
    say "p7_host (pid $P7_HOST_PID) on 127.0.0.1:$P7_PORT, chat $P7_CHAT_ID"
}

# Stops the host (SIGTERM, the planned stop) and waits for its end.
p7_host_stop() {
    [ -n "$P7_HOST_PID" ] || return 0
    kill "$P7_HOST_PID" 2>/dev/null
    wait "$P7_HOST_PID" 2>/dev/null
    exec 9>&-
    rm -f "$P7_WORK/host.in"
    P7_HOST_PID=""
}

# Stops the host and starts it again on the same root and port (its host
# key, project and workspace stay).
p7_host_restart() {
    local port="$P7_PORT"
    p7_host_stop
    p7_host_start "$P7_DELAY" "$port"
    [ "$P7_PORT" = "$port" ] || fail "p7_host came back on $P7_PORT, not $port"
}

# The tool on the root of the host.
pw() { "$P7_TOOL" --root "$P7_ROOT" "$@"; }

# Runs one UI test in the background (`p7_ui_start <name> [NAME=value...]`);
# P7_UI_PID is its xcodebuild. `p7_ui_wait` waits for it and fails when it did.
p7_ui_start() {
    local test="$1"
    shift
    local env=(TEST_RUNNER_SYNC="$P7_SYNC" TEST_RUNNER_SHOTS="$P7_SHOTS")
    local pair
    for pair in "$@"; do env+=("TEST_RUNNER_$pair"); done
    P7_UI_TEST="$test"
    # The marks of the test before go; the pictures of a failure stay.
    find "$P7_SYNC" -maxdepth 1 -type f ! -name 'failed-*' -delete
    P7_UI_LOG="$P7_WORK/ui.$test.$(date +%s).log"
    say "UI test $test"
    (cd "$P7_PHONE" && exec env "${env[@]}" xcodebuild test-without-building -project BastionPhone.xcodeproj -scheme BastionPhone \
        -destination "platform=iOS Simulator,id=$P7_UDID" -derivedDataPath "$P7_DERIVED" \
        -only-testing:"BastionPhoneUITests/A718SimTests/test_$test") >"$P7_UI_LOG" 2>&1 &
    P7_UI_PID=$!
    P7_PIDS+=("$P7_UI_PID")
}

p7_ui_wait() {
    # xcodebuild starts the runner again after a crash of the app and may
    # then hang: that, or a run past 15 minutes, ends the test here.
    local i
    for i in $(seq 1 1800); do
        kill -0 "$P7_UI_PID" 2>/dev/null || break
        if grep -q "Restarting after unexpected exit, crash, or test timeout" "$P7_UI_LOG"; then
            kill "$P7_UI_PID" 2>/dev/null
            grep -E "error:|crashed" "$P7_UI_LOG" | head -4 >&2
            fail "UI test $P7_UI_TEST failed, and xcodebuild started its runner again (see $P7_UI_LOG)"
        fi
        sleep 0.5
    done
    kill "$P7_UI_PID" 2>/dev/null
    wait "$P7_UI_PID"
    local status=$?
    if [ "$status" -ne 0 ] || ! grep -q "Executed 1 test, with 0 failures" "$P7_UI_LOG"; then
        grep -E "error:|failed|Skipped|skipped" "$P7_UI_LOG" | grep -v "^20.*xcodebuild\[" | head -8 >&2
        fail "UI test $P7_UI_TEST (see $P7_UI_LOG)"
    fi
}

p7_ui() { p7_ui_start "$@"; p7_ui_wait; }

# Waits for the mark `name` of the running UI test; fails when the test ends first.
p7_wait_mark() {
    local name="$1" limit="${2:-180}" i
    for i in $(seq 1 $((limit * 2))); do
        [ -e "$P7_SYNC/$name" ] && return 0
        kill -0 "$P7_UI_PID" 2>/dev/null || { p7_ui_wait; fail "UI test $P7_UI_TEST ended before the mark $name"; }
        sleep 0.5
    done
    fail "no mark $name from $P7_UI_TEST within $limit s"
}

p7_mark() { printf '%s' "${2:-}" >"$P7_SYNC/$1"; }

# Waits until `command...` succeeds (polled each half second), within `limit` s.
p7_until() {
    local limit="$1" what="$2" i
    shift 2
    for i in $(seq 1 $((limit * 2))); do
        "$@" >/dev/null 2>&1 && return 0
        sleep 0.5
    done
    fail "$what, within $limit s"
}

# The link and the code of a new offer: P7_LINK, P7_CODE (as printed: upper case with dashes).
p7_pair_new() {
    local out
    out="$(pw pair new)" || fail "pair new"
    P7_LINK="$(printf '%s\n' "$out" | grep '^bastion://')"
    P7_CODE="$(printf '%s\n' "$out" | sed -n 's/^Code: \([A-Z0-9-]*\).*/\1/p')"
    [ -n "$P7_LINK" ] && [ -n "$P7_CODE" ] || fail "pair new printed no link or code"
}

# The device ID that asks with the offer that lives (`pair list`), or nothing.
p7_asker() { pw pair list | grep -oE '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' | sed -n 2p; }

# Pairs the phone with the link: a fresh install, the link, "Pair", `pair allow`.
# Sets P7_DEVICE_ID.
p7_pair_with_link() {
    p7_fresh_install
    p7_pair_new
    p7_ui_start a718_simAsksWithLink HOST_NAME="$P7_HOST_NAME" PAIR_CODE="$P7_CODE"
    p7_wait_mark launched 120
    xcrun simctl openurl "$P7_UDID" "$P7_LINK" || fail "simctl openurl"
    p7_wait_mark waiting 90
    pw pair list >"$P7_WORK/pair-list.txt"
    P7_DEVICE_ID="$(p7_asker)"
    [ -n "$P7_DEVICE_ID" ] || fail "pair list shows no asker: $(cat "$P7_WORK/pair-list.txt")"
    grep "$P7_DEVICE_ID" "$P7_WORK/pair-list.txt" | grep -q ", connected$" || fail "pair list does not show the asker as connected: $(cat "$P7_WORK/pair-list.txt")"
    pw pair allow "$P7_DEVICE_ID" >/dev/null || fail "pair allow"
    p7_mark allowed
    p7_ui_wait
    say "paired: device $P7_DEVICE_ID"
}
