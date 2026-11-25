#!/bin/bash
# The ElevenLabs agent of the voice talk (CONTRACTS-10.md 6): creates it from
# agent.json, or updates it, and prints its agent ID.
#
#   deploy/voice-agent/apply.sh < key.txt                 creates the agent
#   deploy/voice-agent/apply.sh --agent <id> < key.txt    updates that agent
#   pbpaste | deploy/voice-agent/apply.sh --agent <id>
#
# The API key comes on stdin, never on the command line, which other users
# of this Mac can see. It goes to curl through a file of mode 600 that is
# removed at the end, and is never printed.
#
# ElevenLabs keeps client tools apart from the agent (POST /v1/convai/tools,
# then `prompt.tool_ids`; the inline `prompt.tools` is deprecated). agent.json
# keeps its client tools under `prompt.tools`, where a reader finds them; this
# script creates or updates each tool by its name and gives the agent their
# IDs. Then: pitwall voice key --agent <id>
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
config="$here/agent.json"
api="https://api.elevenlabs.io"

usage() {
    sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'
}

agent=""
while [ $# -gt 0 ]; do
    case "$1" in
        --agent)
            [ $# -ge 2 ] || { echo "--agent needs the ID of the agent." >&2; exit 2; }
            agent="$2"
            shift 2
            ;;
        -h|--help) usage; exit 0 ;;
        *) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
    esac
done
if [ -n "$agent" ] && ! [[ "$agent" =~ ^[A-Za-z0-9_-]+$ ]]; then
    echo "This is not the ID of an agent: $agent" >&2
    exit 2
fi
for tool in curl jq; do
    command -v "$tool" >/dev/null || { echo "This script needs $tool." >&2; exit 1; }
done
jq -e '.conversation_config.agent.prompt.tools | length > 0' "$config" >/dev/null \
    || { echo "$config has no tools under conversation_config.agent.prompt.tools." >&2; exit 1; }

key=""
IFS= read -r key || true
key="$(printf '%s' "$key" | tr -d '[:space:]')"
if [ -z "$key" ]; then
    echo "No API key on stdin. For example: pbpaste | $0${agent:+ --agent $agent}" >&2
    exit 2
fi

umask 077
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
printf 'xi-api-key: %s\n' "$key" > "$work/header"
unset key

# call METHOD PATH [BODY_FILE]: prints the answer of ElevenLabs; stops the
# script with the status and the answer when it is not a success.
call() {
    local method="$1" path="$2" body="${3:-}" status
    local args=(-sS -X "$method" -H "@$work/header" -H "Accept: application/json" -o "$work/answer" -w "%{http_code}")
    if [ -n "$body" ]; then
        args+=(-H "Content-Type: application/json" --data-binary "@$body")
    fi
    if ! status="$(curl "${args[@]}" "$api$path")"; then
        echo "ElevenLabs could not be reached ($method $path)." >&2
        exit 1
    fi
    if [ "$status" -lt 200 ] || [ "$status" -ge 300 ]; then
        echo "ElevenLabs answered HTTP $status to $method $path:" >&2
        cat "$work/answer" >&2
        echo >&2
        exit 1
    fi
    cat "$work/answer"
}

# The tools that the agent has now, as "name id" lines: an update changes
# them in place, so their IDs stay.
: > "$work/known"
if [ -n "$agent" ]; then
    call GET "/v1/convai/agents/$agent" > "$work/current.json"
    jq -r '.conversation_config.agent.prompt.tool_ids // [] | .[]' "$work/current.json" > "$work/current-ids"
    while IFS= read -r id; do
        [ -n "$id" ] || continue
        call GET "/v1/convai/tools/$id" > "$work/tool-now.json"
        printf '%s %s\n' "$(jq -r '.tool_config.name // ""' "$work/tool-now.json")" "$id" >> "$work/known"
    done < "$work/current-ids"
fi

: > "$work/ids"
count="$(jq '.conversation_config.agent.prompt.tools | length' "$config")"
for ((index = 0; index < count; index++)); do
    jq --argjson i "$index" '{tool_config: .conversation_config.agent.prompt.tools[$i]}' "$config" > "$work/tool.json"
    name="$(jq -r '.tool_config.name' "$work/tool.json")"
    id="$(awk -v name="$name" '$1 == name { print $2; exit }' "$work/known")"
    if [ -n "$id" ]; then
        call PATCH "/v1/convai/tools/$id" "$work/tool.json" > /dev/null
        echo "Updated the tool $name ($id)." >&2
    else
        call POST "/v1/convai/tools" "$work/tool.json" > "$work/made.json"
        id="$(jq -r '.id // ""' "$work/made.json")"
        [ -n "$id" ] || { echo "ElevenLabs gave no ID for the tool $name." >&2; exit 1; }
        echo "Created the tool $name ($id)." >&2
    fi
    printf '%s\n' "$id" >> "$work/ids"
done

# The agent: agent.json with the IDs of its tools in place of the tools.
jq --argjson ids "$(jq -R . "$work/ids" | jq -s -c .)" \
    '.conversation_config.agent.prompt |= (del(.tools) | .tool_ids = $ids)' "$config" > "$work/agent.json"
if [ -n "$agent" ]; then
    call PATCH "/v1/convai/agents/$agent" "$work/agent.json" > /dev/null
    echo "Updated the agent $agent." >&2
else
    call POST "/v1/convai/agents/create" "$work/agent.json" > "$work/made.json"
    agent="$(jq -r '.agent_id // ""' "$work/made.json")"
    [ -n "$agent" ] || { echo "ElevenLabs gave no agent ID." >&2; exit 1; }
    echo "Created the agent $agent." >&2
fi
echo "Next, on the Mac of the engine: pitwall voice key --agent $agent" >&2
printf '%s\n' "$agent"
