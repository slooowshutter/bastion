#!/bin/bash
# Deploys the engine to a host and starts its LaunchAgent again (cards E13a
# and E13, ARCHITECTURE.md section 4.3, CONTRACTS.md sections 9.1 and 9.3).
#
#   deploy/deploy-host.sh [--dry-run] [--print-plist] [--test] [--restart-keeper] [--now] (--local | <ssh host>)
#   deploy/deploy-host.sh [--dry-run] [--test] --remove (--local | <ssh host>)
#   deploy/deploy-host.sh [--test] --token <device name> (--local | <ssh host>)
#   deploy/deploy-host.sh [--dry-run] [--test] [--restart-keeper] [--now] --back (--local | <ssh host>)
#
# An SSH host: the remote work is `bastion machine install --update` (`machine remove`
# for --remove, `machine back` for --back) of the fresh build. --local keeps the
# steps below (CONTRACTS-8.md 5.4).
#
# A deploy keeps the engine that it replaces as bin/bastiond.prev and bin/bastion.prev,
# one of each (ENGINES_KEPT). --back puts it back (CONTRACTS-8.md 5.6).
#
#   --test         the test engine: its own label, root and port, beside the stable one
#   --remove       stops the engine and its Keeper and removes their LaunchAgent files. The root stays
#   --restart-keeper  also starts the Keeper again, with the new program. EVERY terminal
#                  of that engine ends. Without it a Keeper that runs is left alone,
#                  so the terminals live through the deploy (CONTRACTS-2.md section 8.1)
#   --now          does not wait for the turns of chats that run (--local: step 4b; a host: the tool waits)
#   --token NAME   makes a device token on the host and prints "device <id>" and
#                  "token <token>": what a client needs to pair. Nothing is deployed
#   --back         puts back the engine that the last deploy replaced, with the same
#                  wait for turns and the same start as a deploy. Nothing is built. The
#                  engine of now becomes the previous one: a second --back goes forward
#
# The role `host` listens on the tailnet only, so Tailscale must be connected on
# the host. With no tailnet the engine does not start, and `doctor` says so.
set -euo pipefail

script_dir="$(cd "$(dirname "$0")" && pwd -P)"
repo="$(cd "$script_dir/.." && pwd -P)"
template="$script_dir/launchagent.plist.template"

dry=0
print_plist=0
test_engine=0
remove=0
back=0
restart_keeper=0
now=0
token_name=""
want_token_name=0
target_set=0
local_target=0
host=""

usage() {
    printf 'usage: deploy-host.sh [--dry-run] [--print-plist] [--test] [--now] [--remove | --back | --token <device name>] (--local | <ssh host>)\n' >&2
}

for arg in "$@"; do
    if [ "$want_token_name" = 1 ]; then
        token_name="$arg"
        want_token_name=0
        continue
    fi
    case "$arg" in
        --dry-run) dry=1 ;;
        --remove) remove=1 ;;
        --back) back=1 ;;
        --restart-keeper) restart_keeper=1 ;;
        --now) now=1 ;;
        --token) want_token_name=1 ;;
        --print-plist) print_plist=1 ;;
        --test) test_engine=1 ;;
        --local)
            if [ "$target_set" = 1 ]; then usage; exit 2; fi
            target_set=1
            local_target=1
            ;;
        -*)
            usage
            exit 2
            ;;
        *)
            if [ "$target_set" = 1 ]; then usage; exit 2; fi
            target_set=1
            host="$arg"
            ;;
    esac
done

if [ "$target_set" != 1 ] || [ "$want_token_name" = 1 ]; then
    usage
    exit 2
fi
# --back is a deploy of its own: not with a removal or a token.
if [ "$back" = 1 ] && { [ "$remove" = 1 ] || [ -n "$token_name" ]; }; then
    usage
    exit 2
fi

if [ "$test_engine" = 1 ]; then
    label="com.marclamy.bastion.engine.test"
    keeper_label="com.marclamy.bastion.keeper.test"
    port=7434
    suffix="-test"
else
    label="com.marclamy.bastion.engine"
    keeper_label="com.marclamy.bastion.keeper"
    port=7433
    suffix=""
fi

if [ "$local_target" = 1 ]; then
    root="$HOME/.bastion$suffix"
    home="$HOME"
    uid="$(id -u)"
elif [ "$dry" = 1 ] || [ "$print_plist" = 1 ]; then
    root="/opt/bastion$suffix"
    # Nothing may touch the host here: the name and the ID of this Mac stand in.
    home="/Users/$(id -un)"
    uid="$(id -u)"
elif [ "$restart_keeper" = 0 ]; then
    # The tool does the remote work (5.4): the script asks the host for nothing.
    root="/opt/bastion$suffix"
    home=""
    uid=""
else
    root="/opt/bastion$suffix"
    # Only the stop of the Keeper needs them: asked from the host itself.
    home="$(ssh "$host" 'printf %s "$HOME"')"
    uid="$(ssh "$host" id -u)"
    case "$home$uid" in
        /*[0-9]) ;;
        *) printf 'deploy-host.sh: %s did not say its home folder and user ID\n' "$host" >&2; exit 1 ;;
    esac
fi

plist="$home/Library/LaunchAgents/$label.plist"
keeper_plist="$home/Library/LaunchAgents/$keeper_label.plist"
keeper_template="$script_dir/keeper.plist.template"

# One function runs or prints a command, so the dry run and the real run cannot
# differ.
run() {
    if [ "$dry" = 1 ]; then
        printf '+ %s\n' "$*"
    else
        "$@"
    fi
}

# The commands after the build run on the target, here or through SSH.
on_target() {
    if [ "$local_target" = 1 ]; then
        run "$@"
    else
        # The shell of the host splits the command again: each word is quoted
        # for it, so a device name with a space stays one word.
        run ssh "$host" "$(printf '%q ' "$@")"
    fi
}

render_plist() {
    sed -e "s|@LABEL@|$label|g" \
        -e "s|@ROOT@|$root|g" \
        -e "s|@PORT@|$port|g" \
        -e "s|@HOME@|$home|g" \
        "$template"
}

render_keeper_plist() {
    sed -e "s|@LABEL@|$keeper_label|g" \
        -e "s|@ROOT@|$root|g" \
        -e "s|@HOME@|$home|g" \
        "$keeper_template"
}

# Waits until launchd forgot a job: at most 40 seconds.
# shellcheck disable=SC2016
job_gone() {
    on_target /bin/sh -c 'i=0; while launchctl print "$1" > /dev/null 2>&1; do i=$((i+1)); [ "$i" -gt 400 ] && { echo "deploy-host.sh: the job $1 did not stop in 40 seconds" >&2; exit 1; }; sleep 0.1; done' sh "gui/$uid/$1"
}

# The Keeper stops before its engine. An engine that stops while its Keeper
# lives leaves its terminals to it, and they would then end by a hang-up
# only, with no stop sequence (CONTRACTS-2.md section 8.3). The engine looks
# for its Keeper every KEEPER_RETRY: after one second more it has seen it go,
# and it stops its terminals itself.
keeper_retry="$(sed -n 's/^pub const KEEPER_RETRY: Duration = Duration::from_secs(\([0-9][0-9]*\));.*/\1/p' "$repo/engine/core/src/limits.rs")"
stop_keeper() {
    if [ -z "$keeper_retry" ]; then
        printf 'deploy-host.sh: KEEPER_RETRY was not found in engine/core/src/limits.rs\n' >&2
        exit 1
    fi
    on_target launchctl bootout "gui/$uid/$keeper_label" || true
    job_gone "$keeper_label"
    run sleep "$((keeper_retry + 1))"
}

if [ "$print_plist" = 1 ]; then
    render_plist
    exit 0
fi

# A device token, made on the host: the token never leaves through a file.
if [ -n "$token_name" ]; then
    on_target "$root/bin/bastion" --root "$root" token new "$token_name"
    exit 0
fi

# The tool of the fresh build does the remote work (CONTRACTS-8.md 5.4, D2).
# --test passes the test options of the test engine, all three or none.
tool="$repo/engine/target/release/bastion"
tool_test_options=()
if [ "$test_engine" = 1 ]; then
    tool_test_options=(--root "$root" --port "$port" --label-suffix test)
fi

# The job goes away. Its root, with the terminals and the devices, stays.
if [ "$remove" = 1 ] && [ "$local_target" = 0 ]; then
    [ "$dry" = 1 ] || [ -x "$tool" ] || { printf 'deploy-host.sh: %s is missing: build first\n' "$tool" >&2; exit 1; }
    run "$tool" machine remove "$host" ${tool_test_options[@]+"${tool_test_options[@]}"}
    exit 0
fi
if [ "$remove" = 1 ]; then
    # The Keeper goes first, so that the engine stops its terminals itself.
    stop_keeper
    on_target rm -f "$keeper_plist"
    on_target launchctl bootout "gui/$uid/$label" || true
    on_target rm -f "$plist"
    job_gone "$label"
    exit 0
fi

# --back (CONTRACTS-8.md 5.6) builds nothing. An SSH host: the tool of the
# last build does the remote work, as for a deploy. --local: the previous
# engine must be there; it takes the place of the engine of now in step 5.
if [ "$back" = 1 ] && [ "$local_target" = 0 ]; then
    [ "$dry" = 1 ] || [ -x "$tool" ] || { printf 'deploy-host.sh: %s is missing: build first\n' "$tool" >&2; exit 1; }
    if [ "$restart_keeper" = 1 ]; then
        printf 'deploy-host.sh: the Keeper starts again. Every terminal of this engine ends\n' >&2
        stop_keeper
    fi
    now_option=()
    if [ "$now" = 1 ]; then now_option=(--now); fi
    run "$tool" machine back "$host" ${now_option[@]+"${now_option[@]}"} ${tool_test_options[@]+"${tool_test_options[@]}"}
    exit 0
fi
if [ "$back" = 1 ]; then
    for program in bastiond bastion; do
        if [ ! -x "$root/bin/$program.prev" ]; then
            printf 'deploy-host.sh: there is no previous engine to go back to: %s is missing\n' "$root/bin/$program.prev" >&2
            exit 1
        fi
    done
    # A previous engine that does not run here is none: refused before anything moves.
    previous_build="$("$root/bin/bastiond.prev" --build 2>/dev/null)" || previous_build=""
    if [ -z "$previous_build" ]; then
        printf 'deploy-host.sh: the previous engine does not run: %s --build failed\n' "$root/bin/bastiond.prev" >&2
        exit 1
    fi
fi

# 1. Build the engine with the commit in its build string. A host takes only
# a client of its own build, so two different programs must never carry the
# same string: engine code that is not committed is refused.
if [ "$back" = 0 ]; then
    if [ "$dry" = 0 ] && [ -n "$(git -C "$repo" status --porcelain -- engine proto)" ]; then
        printf 'deploy-host.sh: engine/ or proto/ has changes that are not committed. Commit first: the build string names the commit\n' >&2
        exit 1
    fi
    build_sha="$(git -C "$repo" rev-parse --short=12 HEAD)"
    ( cd "$repo/engine" && run env "BASTION_BUILD=$build_sha" cargo build --release -p bastion-cli )
fi

# An SSH host: the tool does the rest (the root check, the copies, the
# signing, the wait for turns, the services, the doctor check). Its programs
# are the two of the build above, in a folder under engine/target/.
if [ "$local_target" = 0 ]; then
    programs="$repo/engine/target/deploy-programs"
    # A new file each time: a copy over a program that ran is killed on Apple Silicon.
    run rm -rf "$programs/macos-arm64"
    run mkdir -p "$programs/macos-arm64"
    run cp "$repo/engine/target/release/bastiond" "$programs/macos-arm64/bastiond"
    run cp "$repo/engine/target/release/bastion" "$programs/macos-arm64/bastion"
    # The Keeper stops first: the tool then installs and starts the services.
    if [ "$restart_keeper" = 1 ]; then
        printf 'deploy-host.sh: the Keeper starts again. Every terminal of this engine ends\n' >&2
        stop_keeper
    fi
    now_option=()
    if [ "$now" = 1 ]; then now_option=(--now); fi
    run "$tool" machine install "$host" --update --programs "$programs" \
        ${now_option[@]+"${now_option[@]}"} ${tool_test_options[@]+"${tool_test_options[@]}"}
    exit 0
fi

# 2. The folders of the root.
on_target mkdir -p "$root/bin"
on_target mkdir -p "$root/state"
on_target chmod 0700 "$root/state"

# 3. The two programs as the new files (not for --back).
# 4. Sign each new file: with the certificate of deploy/signing-keychain.sh
# when this Mac has it, so that macOS keeps its privacy grants; else ad-hoc.
if [ "$back" = 0 ]; then
    run cp "$repo/engine/target/release/bastiond" "$root/bin/bastiond.new"
    run cp "$repo/engine/target/release/bastion" "$root/bin/bastion.new"
    keychain="$HOME/Library/Keychains/bastion-signing.keychain-db"
    for program in bastiond bastion; do
        if [ -f "$keychain" ]; then
            run security unlock-keychain -p "" "$keychain"
            run codesign --force --sign "Bastion Engine Signing" --identifier "com.marclamy.bastion.$program" --timestamp=none "$root/bin/$program.new"
        else
            run codesign --force --sign - "$root/bin/$program.new"
        fi
    done
fi

# 4b. A turn of a chat that runs ends first (PLAN.md part 3): the stop of the
# engine would fail it (CONTRACTS-3.md decision 6). At most 10 minutes. A chat
# that waits for the owner (an approval) is not waited for. An engine that
# does not run, or a tool with no `chat`, counts as no chat. This runs before
# step 5: the old tool must ask the old engine (a client of another build is
# refused, and that would read as "no chat").
if [ "$dry" = 0 ] && [ "$now" = 0 ]; then
    for _ in $(seq 120); do
        list="$("$root/bin/bastion" --root "$root" chat list 2>/dev/null || true)"
        busy="$(printf '%s\n' "$list" | awk '$2 == "running" || $2 == "starting"' | grep -c . || true)"
        [ "$busy" = 0 ] && break
        printf 'deploy-host.sh: %s chat(s) run a turn: the deploy waits for its end (--now does not wait)\n' "$busy" >&2
        sleep 5
    done
fi

# 5. Replace each fixed path by rename. The engine that this deploy replaces
# stays as bastiond.prev and bastion.prev, for --back (ENGINES_KEPT,
# CONTRACTS-8.md 5.6); the same build again keeps the one before it. --back:
# the previous engine and the engine of now trade places, so that a second
# --back goes forward again.
if [ "$back" = 1 ]; then
    # bin/$1 and bin/$1.prev trade places. A move that fails puts back the
    # moves before it: the program is never missing, and never half traded.
    trade() {
        local at="$root/bin/$1"
        on_target mv -f "$at.prev" "$at.back" || return 1
        if ! on_target mv -f "$at" "$at.prev"; then
            on_target mv -f "$at.back" "$at.prev" || true
            return 1
        fi
        on_target mv -f "$at.back" "$at" && return 0
        on_target mv -f "$at.prev" "$at" || true
        on_target mv -f "$at.back" "$at.prev" || true
        return 1
    }
    # The two programs trade as a pair: when the second cannot, the first trades back.
    if ! trade bastiond; then
        printf 'deploy-host.sh: the programs could not be put back: nothing changed\n' >&2
        exit 1
    fi
    if ! trade bastion; then
        if trade bastiond; then
            printf 'deploy-host.sh: the programs could not be put back: nothing changed\n' >&2
        else
            printf 'deploy-host.sh: the programs could not be put back, and bastiond could not be traded back: look at %s\n' "$root/bin" >&2
        fi
        exit 1
    fi
else
    old_build=""
    if [ -x "$root/bin/bastiond" ]; then old_build="$("$root/bin/bastiond" --build 2>/dev/null || true)"; fi
    if [ -n "$old_build" ] && [ "$old_build" != "$build_sha" ] && [ -x "$root/bin/bastion" ]; then
        on_target mv -f "$root/bin/bastiond" "$root/bin/bastiond.prev"
        on_target mv -f "$root/bin/bastion" "$root/bin/bastion.prev"
    fi
    on_target mv -f "$root/bin/bastiond.new" "$root/bin/bastiond"
    on_target mv -f "$root/bin/bastion.new" "$root/bin/bastion"
fi

# 6. Write the LaunchAgent file on the target. A new account has no such folder.
on_target mkdir -p "$home/Library/LaunchAgents"
plist_tmp="$(mktemp)"
trap 'rm -f "$plist_tmp"' EXIT
render_plist > "$plist_tmp"
run cp "$plist_tmp" "$plist"

# 7. Stop the old job. It fails when the job is not loaded: that is fine.
# With `--restart-keeper` the Keeper goes first: see `stop_keeper`.
if [ "$restart_keeper" = 1 ]; then
    printf 'deploy-host.sh: the Keeper starts again. Every terminal of this engine ends\n' >&2
    stop_keeper
fi
on_target launchctl bootout "gui/$uid/$label" || true
# `bootout` returns while the engine still stops, and a `bootstrap` of a label
# that is still there fails with "Input/output error". Wait until launchd
# forgot the job: more than the ExitTimeOut of the LaunchAgent file.
job_gone "$label"

# 7b. The Keeper. It is started when it does not run. One that runs is left
# alone: it holds the terminals, and they live through this deploy. It keeps
# its old program until `--restart-keeper` (it was stopped in step 7 then)
# or the next login.
keeper_tmp="$(mktemp)"
trap 'rm -f "$plist_tmp" "$keeper_tmp"' EXIT
render_keeper_plist > "$keeper_tmp"
run cp "$keeper_tmp" "$keeper_plist"
# (The word after `launchctl` is an argument, so that the dry run prints the
# start of the engine job as its only line with "launchctl bootstrap": the
# test of card E13a looks for that line.)
# shellcheck disable=SC2016
on_target /bin/sh -c 'launchctl print "$1" > /dev/null 2>&1 || launchctl "$4" "$2" "$3"' sh "gui/$uid/$keeper_label" "gui/$uid" "$keeper_plist" bootstrap

# 8. Start the job again.
on_target launchctl bootstrap "gui/$uid" "$plist"

# 9. Check the engine. It needs a moment to open its socket (the role `host`
# asks Tailscale first): quiet tries for at most 15 seconds, then the real one.
# doctor looks for git and gh in its own PATH: it gets the PATH of the job,
# read from the template, so that it sees what the engine sees.
# doctor is green with no Keeper: a Local engine of the app has none by
# design. A host must have one, so the deploy fails when the `keeper` line
# does not say that the Keeper holds descriptors.
job_path="$(sed -n '/<key>PATH<\/key>/{n;s/.*<string>\(.*\)<\/string>.*/\1/p;}' "$template" | sed "s|@HOME@|$home|g")"
# shellcheck disable=SC2016
on_target /bin/sh -c 'PATH="$3"; export PATH; i=0; until "$1" --root "$2" doctor > /dev/null 2>&1 || [ "$i" -ge 150 ]; do i=$((i+1)); sleep 0.1; done; out="$("$1" --root "$2" doctor)"; status=$?; printf "%s\n" "$out"; [ "$status" = 0 ] || exit "$status"; printf "%s\n" "$out" | grep "the Keeper holds" > /dev/null || { echo "deploy-host.sh: no Keeper holds the terminals of this engine. Look at state/keeper.log" >&2; exit 1; }' sh "$root/bin/bastion" "$root" "$job_path"
