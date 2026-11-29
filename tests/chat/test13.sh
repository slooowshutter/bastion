#!/bin/bash
# Test 13 of ARCHITECTURE.md section 16: 20 chat sessions on one account
# folder for 24 hours, across the refreshes of the login, with no error.
# It costs usage of that account (model haiku, a one-word answer each time).
# The lead runs it by hand: it is never in the gate.
#
#   tests/chat/test13.sh --start <ssh host> [account]   build, copy, start (default account a)
#   tests/chat/test13.sh --report <ssh host>            the summary so far
#   tests/chat/test13.sh --stop <ssh host>              stop the engine and the driver
#   tests/chat/test13.sh --drive                        the driver, on the host (a LaunchAgent starts it)
#
# Everything lives in /tmp/pw-t13 on the host: an engine of its own (role
# local, its own root), so a deploy of the stable or the test engine does
# not touch the 20 chats. Both programs run as LaunchAgents of the desktop
# session: the login of `claude` is in the Keychain, which SSH cannot open.
#
# Chats 1 to 10 send a prompt every 50 minutes: their process lives the
# whole day. Chats 11 to 20 send one every 2 hours: their process is
# stopped when idle (AGENT_IDLE_STOP is one hour) and starts again with
# --resume. (The first run, at every 30 and 90 minutes, used 26 percent of
# the 5-hour window of account b in its first hour.) Pass: every turn completed, no notice of the level error, no
# process that crashed.
set -euo pipefail

top=/tmp/pw-t13
label=com.marclamy.bastion.t13
hours=24

plist() { # plist <label> <program and arguments...>
    local name="$1"; shift
    printf '<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n<plist version="1.0"><dict>\n'
    printf '<key>Label</key><string>%s</string>\n<key>ProgramArguments</key><array>\n' "$name"
    for arg in "$@"; do printf '<string>%s</string>\n' "$arg"; done
    printf '</array>\n<key>EnvironmentVariables</key><dict><key>PATH</key><string>%s</string><key>LANG</key><string>en_US.UTF-8</string></dict>\n' \
        "$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
    printf '<key>RunAtLoad</key><true/>\n<key>ProcessType</key><string>Interactive</string>\n<key>LimitLoadToSessionType</key><string>Aqua</string>\n'
    printf '<key>StandardOutPath</key><string>%s/%s.out</string>\n<key>StandardErrorPath</key><string>%s/%s.out</string>\n</dict></plist>\n' "$top" "$name" "$top" "$name"
}

case "${1:-}" in
--start)
    host="${2:?usage: test13.sh --start <ssh host> [account]}"
    account="${3:-a}"
    repo="$(cd "$(dirname "$0")/../.." && pwd -P)"
    (cd "$repo/engine" && cargo build -q --release -p bastion-cli)
    ssh "$host" "launchctl bootout gui/\$(id -u)/$label 2>/dev/null; launchctl bootout gui/\$(id -u)/$label.driver 2>/dev/null; rm -rf $top; mkdir -p $top/bin $top/root"
    scp -q "$repo/engine/target/release/bastiond" "$repo/engine/target/release/bastion" "$0" "$host:$top/bin/"
    ssh "$host" "echo $account > $top/account; $(declare -f plist); top=$top; HOME=\$HOME
        plist $label $top/bin/bastiond --role local --root $top/root > $top/$label.plist
        plist $label.driver /bin/bash $top/bin/test13.sh --drive > $top/$label.driver.plist
        launchctl bootstrap gui/\$(id -u) $top/$label.plist
        sleep 3
        launchctl bootstrap gui/\$(id -u) $top/$label.driver.plist"
    echo "test 13 started on $host with account $account. Report: tests/chat/test13.sh --report $host"
    ;;
--stop)
    host="${2:?usage: test13.sh --stop <ssh host>}"
    ssh "$host" "launchctl bootout gui/\$(id -u)/$label.driver 2>/dev/null; launchctl bootout gui/\$(id -u)/$label 2>/dev/null; echo stopped"
    ;;
--report)
    host="${2:?usage: test13.sh --report <ssh host>}"
    ssh "$host" "tail -40 $top/log.txt; echo; cat $top/summary.txt 2>/dev/null"
    ;;
--drive)
    # A loop of a day: a command that fails is logged, never the end of the driver.
    set +e
    root="$top/root"
    tool() { "$top/bin/bastion" --root "$root" "$@"; }
    log() { echo "$(date '+%F %T')  $*" >> "$top/log.txt"; }
    account="$(cat "$top/account")"
    for _ in $(seq 60); do tool term list > /dev/null 2>&1 && break; sleep 1; done
    g() { git -c user.name=test -c user.email=test@example.com -c init.defaultBranch=main "$@"; }
    g init -q --bare "$top/demo.git"; g init -q "$top/demo"; echo "# test 13" > "$top/demo/README.md"
    g -C "$top/demo" add .; g -C "$top/demo" commit -q -m first
    g -C "$top/demo" remote add origin "$top/demo.git"; g -C "$top/demo" push -q origin main
    project="$(tool project open "$top/demo")"
    ws="$(tool workspace create "$project")"
    for _ in $(seq 120); do tool workspace list | grep -q "^$ws  *ready" && break; sleep 1; done
    if [ "$account" != a ]; then
        # ponytail: the tool has no command for the accounts of an organization yet; the app has. Straight into the store.
        org="$(sqlite3 "$root/state/bastion.db" "select organization_id from project where project_id='$project'")"
        sqlite3 "$root/state/bastion.db" "insert into agent_account values ('$(uuidgen | tr A-Z a-z)', '$org', 'claude', '$account', 1)"
    fi
    chats=(); next=(); every=()
    start=$(date +%s)
    for i in $(seq 0 19); do
        chats+=("$(tool chat new "$ws" --model haiku --account "$account")")
        next+=($((start + i * 30)))
        # Below AGENT_IDLE_STOP (one hour) the process lives; above it, it starts again with --resume.
        if [ "$i" -lt 10 ]; then every+=(3000); else every+=(7200); fi
    done
    log "start: 20 chats in workspace $ws, account $account, $hours hours"
    sent=0; summary_at=0
    summarize() {
        local completed=0 bad=0 errors=0 crashed=0 exits=0 c out
        for c in "${chats[@]}"; do
            out="$(tool chat read "$c" 2>&1 || true)"
            completed=$((completed + $(grep -c "turn_completed *completed" <<< "$out")))
            bad=$((bad + $(grep "turn_completed" <<< "$out" | grep -vc "turn_completed *completed")))
            errors=$((errors + $(grep -c "notice *error" <<< "$out")))
            crashed=$((crashed + $(grep -c "session_exited *crashed" <<< "$out")))
            exits=$((exits + $(grep -c "session_exited" <<< "$out")))
        done
        local limits; limits="$(tool chat read "${chats[0]}" 2>/dev/null | grep ratelimit_updated | tail -1 | sed 's/.*ratelimit_updated *//')"
        printf 'at %s, %s hours in: prompts sent %s, turns completed %s, other turns %s, error notices %s, crashed %s, process ends %s. Limits: %s\n' \
            "$(date '+%F %T')" "$(( ($(date +%s) - start) / 3600 ))" "$sent" "$completed" "$bad" "$errors" "$crashed" "$exits" "$limits" > "$top/summary.txt"
        log "$(cat "$top/summary.txt")"
    }
    while [ $(( $(date +%s) - start )) -lt $((hours * 3600)) ]; do
        now=$(date +%s)
        for i in $(seq 0 19); do
            [ "$now" -ge "${next[$i]}" ] || continue
            if tool chat send "${chats[$i]}" "Reply with the single word ok." > /dev/null 2>> "$top/log.txt"; then
                sent=$((sent + 1))
            else
                log "chat $((i + 1)): send failed"
            fi
            next[$i]=$((now + ${every[$i]}))
        done
        if [ $((now - summary_at)) -ge 3600 ]; then summarize; summary_at=$now; fi
        sleep 20
    done
    sleep 300
    summarize
    log "end"
    if grep -q "other turns 0, error notices 0, crashed 0" "$top/summary.txt"; then log "TEST 13 PASSED"; else log "TEST 13 FAILED"; fi
    ;;
*)
    sed -n 2,22p "$0"; exit 2 ;;
esac
