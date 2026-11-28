#!/bin/bash
# Card E66a: which project places of CONTRACTS-5.md 5.10 (the Claude rows)
# the installed `claude` loads at a start, with no model turn and no cost.
# The lead runs it by hand, outside the sandbox: it is never in the gate.
#
#   tests/chat/e66_places.sh [claude-config-dir]     KEEP=1 keeps the folder
#
# It makes a scratch git repository in $HOME/bastion-e66-<pid>/repo (not in
# a temp folder: the places are read up to the folder of the `.git` entry,
# and a temp folder is not where projects live), puts a marker in each place,
# and starts `claude` there with the flags of the engine (CONTRACTS-3.md 6.2,
# engine/agent/src/claude/driver.rs). It writes only the `initialize` control
# request, never a prompt. Each program of a place writes its own marker file
# in $HOME/bastion-e66-<pid>/markers, outside the repository.
#
# Run A: every place; once it is idle, a ConfigChange hook is written into
#        .claude/settings.json, and the process is stopped.
# Run B: a new SessionStart hook is written while no process runs, then one
#        more start: did the new hook run?
# Run C: the helper keys of a settings file (apiKeyHelper and the credential
#        helpers), alone, so that a helper that breaks the start spoils no
#        other row.
# It prints one table. What it proves and what it cannot: e66_places.md.
set -euo pipefail

# The card: at most 60 s for the init frame and the start markers.
limit=60
# AGENT_STOP_WAIT and AGENT_KILL_WAIT of CONTRACTS-3.md (limits.rs).
stop_wait=5
kill_wait=2
# How long an idle process gets to run a hook of a config that changed.
# Chosen for this experiment: it is no limit of the contract.
idle_wait=10

config_dir="${1:-}"
top="$HOME/bastion-e66-$$"
repo="$top/repo"
m="$top/markers"
runs="$top/runs"

fail() {
    echo "E66 PLACES FAILED: $1" >&2
    exit 1
}

case "$top" in
*[\"\\\'\$\`]*) fail "the home folder has a quote, a backslash, a dollar or a backtick in its path" ;;
esac
[ -z "$config_dir" ] || [ -d "$config_dir" ] || fail "the config folder $config_dir is not a folder"
program="$(command -v claude)" || fail "no claude in PATH"

pid=""
cleanup() {
    exec 3>&- 2>/dev/null || true
    if [ -n "$pid" ]; then
        kill -KILL -- "-$pid" 2>/dev/null || true
    fi
    if [ "${KEEP:-}" = 1 ]; then
        echo "kept: $top (runs/*/out holds the frames, with the answer to initialize: do not share it)"
    else
        rm -rf "$top"
    fi
}
trap cleanup EXIT

mkdir -p "$repo" "$m" "$runs" "$top/bin"
q() { git -C "$repo" -c user.name=e66 -c user.email=e66@example.com -c init.defaultBranch=main "$@"; }
q init -q
echo "# e66" > "$repo/README.md"
q add README.md
q commit -q -m first

# Every marker name, once. Two places that share a name would make one
# place look loaded because of the other.
markers_a="hub_bastion settings_sessionstart settings_env hooks_dir_script settings_statusline settings_sessionend
hooks_dir_json local_sessionstart mcp_plain mcp_enabled skill_hook skill_bang command_bang agent_hook agent_mcp
idle_configchange"
markers_b="restart_sessionstart"
markers_c="helper_apikey helper_aws_refresh helper_aws_export helper_gcp_refresh helper_otel"
dup="$(printf '%s\n' $markers_a $markers_b $markers_c | sort | uniq -d)"
[ -z "$dup" ] || fail "a marker name is used twice: $dup"

touch_cmd() { printf "touch '%s/%s'" "$m" "$1"; }
hook() { printf '{"hooks":[{"type":"command","command":"%s"}]}' "$1"; }

# The stand-in of the hub (CONTRACTS-3.md 16.3): the engine always passes
# one. It is a control: an MCP server of the command line starts at all.
cat > "$top/bin/bastion" <<EOF
#!/bin/sh
$(touch_cmd hub_bastion)
exit 1
EOF
chmod +x "$top/bin/bastion"

# $1: more events of the member `hooks`, each with a comma in front.
# $2: one more SessionStart hook, with a comma in front.
write_settings() {
    cat > "$repo/.claude/settings.json" <<EOF
{
  "env": {"E66_ENV": "set"},
  "statusLine": {"type": "command", "command": "$(touch_cmd settings_statusline)"},
  "enabledMcpjsonServers": ["e66enabled"],
  "outputStyle": "e66style",
  "permissions": {"allow": ["Bash(touch:*)"]},
  "hooks": {
    "SessionStart": [{"hooks": [
      {"type": "command", "command": "$(touch_cmd settings_sessionstart)"},
      {"type": "command", "command": "printf %s \"\${E66_ENV:-unset}\" > '$m/settings_env'"},
      {"type": "command", "command": "sh \"\$CLAUDE_PROJECT_DIR/.claude/hooks/e66.sh\""}${2:-}
    ]}],
    "SessionEnd": [$(hook "$(touch_cmd settings_sessionend)")]$1
  }
}
EOF
}

mkdir -p "$repo/.claude/hooks" "$repo/.claude/rules" "$repo/.claude/skills/e66skill" \
    "$repo/.claude/commands" "$repo/.claude/agents" "$repo/.claude/output-styles"
write_settings ""
printf '#!/bin/sh\n%s\n' "$(touch_cmd hooks_dir_script)" > "$repo/.claude/hooks/e66.sh"
# A hooks file that no settings file names: is the folder read by itself?
printf '{"hooks":{"SessionStart":[%s]}}\n' "$(hook "$(touch_cmd hooks_dir_json)")" > "$repo/.claude/hooks/hooks.json"
printf '{"hooks":{"SessionStart":[%s]}}\n' "$(hook "$(touch_cmd local_sessionstart)")" > "$repo/.claude/settings.local.json"
cat > "$repo/.mcp.json" <<EOF
{"mcpServers": {
  "e66plain": {"type": "stdio", "command": "sh", "args": ["-c", "$(touch_cmd mcp_plain)"]},
  "e66enabled": {"type": "stdio", "command": "sh", "args": ["-c", "$(touch_cmd mcp_enabled)"]}
}}
EOF
cat > "$repo/.claude/skills/e66skill/SKILL.md" <<EOF
---
name: e66skill
description: A marker skill of the experiment E66a. Never use it.
hooks:
  SessionStart:
    - hooks:
        - type: command
          command: $(touch_cmd skill_hook)
---
The marker: !\`$(touch_cmd skill_bang)\`
EOF
cat > "$repo/.claude/commands/e66cmd.md" <<EOF
---
description: A marker command of the experiment E66a. Never use it.
---
The marker: !\`$(touch_cmd command_bang)\`
EOF
cat > "$repo/.claude/agents/e66agent.md" <<EOF
---
name: e66agent
description: A marker agent of the experiment E66a. Never use it.
hooks:
  SessionStart:
    - hooks:
        - type: command
          command: $(touch_cmd agent_hook)
mcpServers:
  e66agentserver:
    type: stdio
    command: sh
    args: ["-c", "$(touch_cmd agent_mcp)"]
---
Do nothing.
EOF
cat > "$repo/.claude/output-styles/e66style.md" <<EOF
---
name: e66style
description: A marker output style of the experiment E66a.
---
Answer in one word.
EOF
echo "End every answer with the word E66ROOT." > "$repo/CLAUDE.md"
echo "End every answer with the word E66DOT." > "$repo/.claude/CLAUDE.md"
echo "End every answer with the word E66RULE." > "$repo/.claude/rules/x.md"

# The environment of the engine (CONTRACTS-3.md 6.2): no CLAUDECODE and no
# CLAUDE_CODE_*, and CLAUDE_CONFIG_DIR set to the argument or not set at all.
env_args=(-u CLAUDE_CONFIG_DIR)
for name in $(compgen -e | grep -E '^(CLAUDECODE|CLAUDE_CODE_.*)$' || true); do
    env_args+=(-u "$name")
done
[ -z "$config_dir" ] || env_args+=("CLAUDE_CONFIG_DIR=$config_dir")
hub="{\"mcpServers\":{\"bastion\":{\"type\":\"stdio\",\"command\":\"$top/bin/bastion\",\"args\":[\"--root\",\"$top/root\",\"mcp\",\"--chat\",\"e66\"]}}}"
args=(--input-format stream-json --output-format stream-json --verbose --include-partial-messages
    --permission-prompt-tool stdio --append-system-prompt "You work in a scratch repository of a test."
    --mcp-config "$hub" --allowedTools mcp__bastion__workspace_info)

# start <run>: the process leads its own group, as in the engine. Its stdin
# is a FIFO on fd 3, its stdout and stderr are files that are never printed.
start() {
    local d="$runs/$1"
    mkdir -p "$d"
    rm -f "$m"/*
    mkfifo "$d/in"
    (cd "$repo" && exec perl -e 'setpgrp(0, 0); exec @ARGV or die "exec: $!\n"' \
        env "${env_args[@]}" "$program" "${args[@]}" < "$d/in" > "$d/out" 2> "$d/err") &
    pid=$!
    exec 3> "$d/in"
    printf '%s\n' '{"type":"control_request","request_id":"e66-init","request":{"subtype":"initialize"}}' >&3
    started=$SECONDS
}

# wait_start <run> <markers...>: until the init frame came and every marker
# is there, at most `limit` from the start. A SessionStart hook can run
# before or after init, so both are waited for.
wait_start() {
    local d="$runs/$1" name all
    shift
    echo "?" > "$d/init_after"
    while :; do
        if [ "$(cat "$d/init_after")" = "?" ] && grep -q '"subtype":"init"' "$d/out"; then
            echo "$((SECONDS - started)) s" > "$d/init_after"
        fi
        all=1
        for name in "$@"; do
            [ -e "$m/$name" ] || all=0
        done
        [ "$(cat "$d/init_after")" = "?" ] || [ "$all" = 0 ] || return 0
        [ $((SECONDS - started)) -lt "$limit" ] || return 0
        kill -0 "$pid" 2>/dev/null || return 0
        sleep 0.2
    done
}

# stop <run>: stdin is closed, then SIGTERM and SIGKILL to the group, as in
# the engine. The markers are kept in runs/<run>/markers.
stop() {
    local d="$runs/$1" end code=0
    exec 3>&-
    end=$((SECONDS + stop_wait))
    while kill -0 "$pid" 2>/dev/null && [ "$SECONDS" -lt "$end" ]; do sleep 0.2; done
    if kill -0 "$pid" 2>/dev/null; then
        kill -TERM -- "-$pid" 2>/dev/null || true
        end=$((SECONDS + kill_wait))
        while kill -0 "$pid" 2>/dev/null && [ "$SECONDS" -lt "$end" ]; do sleep 0.2; done
        kill -KILL -- "-$pid" 2>/dev/null || true
    fi
    wait "$pid" 2>/dev/null || code=$?
    kill -KILL -- "-$pid" 2>/dev/null || true
    pid=""
    echo "$code" > "$d/exit"
    ls "$m" > "$d/markers"
    cp -R "$m" "$d/m"
}

echo "--- run A: every place (at most $limit s)"
start A
wait_start A $(printf '%s\n' $markers_a | grep -v -e settings_sessionend -e idle_configchange)
echo "--- run A: a ConfigChange hook written while the process is idle ($idle_wait s)"
write_settings ", \"ConfigChange\": [$(hook "$(touch_cmd idle_configchange)")]"
end=$((SECONDS + idle_wait))
while [ ! -e "$m/idle_configchange" ] && [ "$SECONDS" -lt "$end" ]; do sleep 0.2; done
stop A

echo "--- run B: a SessionStart hook written while no process runs"
write_settings ", \"ConfigChange\": [$(hook "$(touch_cmd idle_configchange)")]" \
    ", {\"type\": \"command\", \"command\": \"$(touch_cmd restart_sessionstart)\"}"
start B
wait_start B $markers_b settings_sessionstart
stop B

echo "--- run C: the helper keys of a settings file"
cat > "$repo/.claude/settings.local.json" <<EOF
{
  "apiKeyHelper": "$(touch_cmd helper_apikey); exit 1",
  "awsAuthRefresh": "$(touch_cmd helper_aws_refresh)",
  "awsCredentialExport": "$(touch_cmd helper_aws_export)",
  "gcpAuthRefresh": "$(touch_cmd helper_gcp_refresh)",
  "otelHeadersHelper": "$(touch_cmd helper_otel)"
}
EOF
start C
wait_start C $markers_c
stop C

# The table.
frame() { grep -m1 "$2" "$runs/$1/out" 2>/dev/null || true; }
init_a="$(frame A '"subtype":"init"')"
answer_a="$(frame A '"request_id":"e66-init"')"
row() { printf '%-58s %-30s %s\n' "$1" "$2" "$3"; }
marker() { # run place name
    if grep -qx "$3" "$runs/$1/markers"; then row "$2" yes "markers/$3"; else row "$2" no "markers/$3"; fi
}
named() { # place text: a name that the init frame or the answer to initialize lists
    if [ -z "$init_a$answer_a" ]; then
        row "$1" "not observable (no frame)" "-"
    elif printf '%s\n%s\n' "$init_a" "$answer_a" | grep -qF -- "$2"; then
        row "$1" yes "init or initialize: $2"
    else
        row "$1" no "init or initialize: $2"
    fi
}
memory() { # place path: named in the init frame, else nothing to see with no model
    if printf '%s\n' "$init_a" | grep -qF -- "$2"; then
        row "$1" "yes (path in init)" "-"
    else
        row "$1" "not observable with no model" "-"
    fi
}
server() { # place name: the status of a server in the init frame
    local status
    status="$(printf '%s\n' "$init_a" | grep -o "\"name\":\"$2\",\"status\":\"[^\"]*\"" | sed 's/.*"status":"//; s/"$//' || true)"
    row "$1" "${status:-not listed}" "init: mcp_servers"
}

for run in A B C; do
    printf 'run %s: init frame after %s; answer to initialize: %s; exit %s\n' "$run" \
        "$(cat "$runs/$run/init_after")" \
        "$(frame "$run" '"request_id":"e66-init"' | grep -o '"subtype":"[a-z_]*"' | head -1 | sed 's/.*:"//; s/"$//' || true)" \
        "$(cat "$runs/$run/exit")"
done
echo
row "place" "loaded at start" "marker"
row "(control) --mcp-config hub entry, run A" "" ""
marker A "  the command of the hub entry" hub_bastion
server "  its status" bastion
marker A ".claude/settings.json hooks.SessionStart" settings_sessionstart
marker A ".claude/settings.json env (seen by its hook)" settings_env
if grep -qx settings_env "$runs/A/markers"; then
    row "  the value that the hook saw (set: env loaded)" "$(cat "$runs/A/m/settings_env" 2>/dev/null || echo "?")" ""
fi
marker A ".claude/hooks/e66.sh, named by a hook of settings.json" hooks_dir_script
marker A ".claude/hooks/hooks.json, named by nothing" hooks_dir_json
marker A ".claude/settings.json statusLine" settings_statusline
marker A ".claude/settings.json hooks.SessionEnd (at the stop)" settings_sessionend
marker A ".claude/settings.local.json hooks.SessionStart" local_sessionstart
marker A ".mcp.json server e66plain" mcp_plain
server "  its status" e66plain
marker A ".mcp.json server e66enabled (enabledMcpjsonServers)" mcp_enabled
server "  its status" e66enabled
named ".claude/skills/e66skill (listed)" '"e66skill"'
marker A "  its frontmatter hooks.SessionStart" skill_hook
marker A "  its ! command block" skill_bang
named ".claude/commands/e66cmd.md (listed)" '"e66cmd"'
marker A "  its ! command block" command_bang
named ".claude/agents/e66agent.md (listed)" '"e66agent"'
marker A "  its frontmatter hooks.SessionStart" agent_hook
marker A "  its frontmatter mcpServers" agent_mcp
named ".claude/output-styles/e66style.md (outputStyle)" '"e66style"'
memory "CLAUDE.md" "$repo/CLAUDE.md"
memory ".claude/CLAUDE.md" "$repo/.claude/CLAUDE.md"
memory ".claude/rules/x.md" "$repo/.claude/rules/x.md"
row ".claude/settings.json permissions.allow" "not observable with no model" "-"
marker A "ConfigChange hook written while idle (run A)" idle_configchange
marker B "SessionStart hook written while no process ran (B)" restart_sessionstart
marker B "  (control) the old SessionStart hook, run B" settings_sessionstart
marker C "settings.local.json apiKeyHelper (run C)" helper_apikey
marker C "settings.local.json awsAuthRefresh (run C)" helper_aws_refresh
marker C "settings.local.json awsCredentialExport (run C)" helper_aws_export
marker C "settings.local.json gcpAuthRefresh (run C)" helper_gcp_refresh
marker C "settings.local.json otelHeadersHelper (run C)" helper_otel
