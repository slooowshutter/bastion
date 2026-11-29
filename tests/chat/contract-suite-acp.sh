#!/bin/bash
# The ACP contract suite (CONTRACTS-5.md 19.3, card E63), for OpenCode: what
# the engine needs of the real `opencode acp`, checked through the engine on
# a temp root, in the form of tests/chat/contract-suite.sh. Run it on a new
# version of `opencode` before OPENCODE_TESTED_VERSION changes. It costs
# nothing with the free model `opencode/deepseek-v4.1-flash-free`, the
# smallest model of this agent. Never in the gate: the lead runs it.
#
#   tests/chat/contract-suite-acp.sh [agent_id]            default opencode
#   CASES="schema start" tests/chat/contract-suite-acp.sh
#   (schema start allow deny stop interrupt model picture resume hub
#   hub-outside instruction commit probe usage)
#   PAID_MODEL=<provider/model> adds one turn with a tool call on that model
#   to `usage`: the rows are printed, so that what `cost` is and whether the
#   usage of such a turn is the whole turn can be read (12.1, section 23).
#
# No real account, e-mail or token is printed: the answer to `initialize`
# (it holds the login methods of the agent) is read and compared, never
# shown, and the output goes through `scrub`, which replaces the home
# folder, the user name, the host name and any e-mail address.
#
# Where it works: the engine's root, the project and its workspaces are in
# a folder under the home folder, $HOME/bastion-suite-<pid>, never under /tmp
# or $TMPDIR (5.7 rule 4; OpenCode has no sandbox, but the same places are
# the real ones). The folder is removed at the end. `schema` needs no login
# and no model.
#
# What the tool `bastion` cannot do yet, and what the suite does instead:
# `chat new` has no --agent, so the suite stops the engine, sets `chat.agent`
# of the new chat in the store, and starts the engine again (the chat has no
# process yet). The choice `always` (a `choice_id`), the decision DENY_AND_STOP
# and the list of models of the agent have no command: `stop`, the choice
# `always` and the effort list of `model` print a `skip` line.
set -euo pipefail

agent_id="${1:-opencode}"
repo="$(cd "$(dirname "$0")/../.." && pwd -P)"
suite="$HOME/bastion-suite-$$"
root="$suite/root"
engine=""
model="opencode/deepseek-v4.1-flash-free"
program="opencode"
[ "$agent_id" = opencode ] || { echo "CONTRACT SUITE (acp) ERROR: only the agent opencode has a recording and a model here (got $agent_id)" >&2; exit 2; }

die() { echo "CONTRACT SUITE (acp) ERROR: $1" >&2; exit 2; }
case "$suite" in
    /tmp/*|/private/tmp/*|/var/folders/*|/private/var/folders/*) die "the folder of the run is under a temp folder: $suite" ;;
esac
if [ -n "${TMPDIR:-}" ]; then
    case "$suite/" in "${TMPDIR%/}/"*) die "the folder of the run is under TMPDIR" ;; esac
fi

# Nothing that names the account, the user or a machine path leaves the run.
scrub() { sed -E -e "s|$HOME|~|g" -e "s|$(id -un)|user|g" -e "s|$(hostname -s)|host|g" -e 's/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]+/<email>/g'; }

cleanup() {
    [ -z "$engine" ] || kill -TERM "$engine" 2>/dev/null || true
    sleep 1
    rm -rf "$suite"
}
trap cleanup EXIT

mkdir -p "$suite/bin" "$root" "$suite/scratch" "$suite/outside"
want() { [ -z "${CASES:-}" ] || [[ " $CASES " == *" $1 "* ]]; }
needs_model=0
for case_name in start allow deny stop interrupt model picture resume hub hub-outside instruction commit probe usage; do
    want "$case_name" && needs_model=1
done

# ----------------------------------------------------------------- helpers
# ----------------------------------------------------------------- helpers

cat > "$suite/suite.py" <<'PY'
#!/usr/bin/env python3
"""Small readers for the suite: the journal of a chat, the answer to
`initialize`, the usage rows against the totals of the agent. Prints no
frame that holds an account (never `initialize`, never `account/read`)."""
import json, os, re, sqlite3, struct, subprocess, sys, time

def journal(chat_dir):
    """Yields (source, payload) of every record of a chat, oldest first."""
    for name in sorted(n for n in os.listdir(chat_dir) if n.endswith(".seg")):
        data = open(os.path.join(chat_dir, name), "rb").read()
        at = 0
        while at + 17 <= len(data):
            (length,) = struct.unpack_from("<I", data, at)
            source = {1: "agent", 2: "sent", 3: "engine"}.get(data[at + 4], "?")
            payload = data[at + 17: at + 17 + length]
            at += 17 + length
            try:
                yield source, json.loads(payload)
            except ValueError:
                yield source, None

def cmd_sent(chat_dir, method, *keys):
    """The value at `params.<key>` of each sent line with this method."""
    for source, line in journal(chat_dir):
        if source == "sent" and isinstance(line, dict) and line.get("method") == method:
            value = line.get("params", {})
            for key in keys:
                value = value.get(key) if isinstance(value, dict) else None
            print(json.dumps(value))

def cmd_initialize(program, recording):
    """`initialize` of the installed agent against the recording: the version
    of the protocol is 1 and the capabilities are those of the recording.
    The answer is read here and never printed: it holds the agent's login
    methods."""
    process = subprocess.Popen([program, "acp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                               stderr=subprocess.DEVNULL, text=True, cwd=os.environ.get("SUITE_SCRATCH", "."))
    try:
        process.stdin.write(json.dumps({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {
            "protocolVersion": 1, "clientCapabilities": {}, "clientInfo": {"name": "bastion-suite", "version": "0"}}}) + "\n")
        process.stdin.flush()
        deadline = time.time() + 60
        got = None
        while time.time() < deadline:
            line = process.stdout.readline()
            if not line:
                break
            try:
                frame = json.loads(line)
            except ValueError:
                continue
            if frame.get("id") == 1 and "result" in frame:
                got = frame["result"]
                break
    finally:
        process.stdin.close()
        try:
            process.wait(timeout=10)
        except subprocess.TimeoutExpired:
            process.kill()
    if got is None:
        raise SystemExit("initialize: no answer")
    wanted = None
    for line in open(recording):
        frame = json.loads(line).get("json", {})
        if isinstance(frame, dict) and "agentCapabilities" in frame.get("result", {}):
            wanted = frame["result"]
            break
    if got.get("protocolVersion") != 1:
        raise SystemExit("initialize: protocolVersion is %r, not 1" % got.get("protocolVersion"))
    def flat(value, prefix=""):
        if isinstance(value, dict):
            for key, inner in value.items():
                yield from flat(inner, prefix + "." + key)
        else:
            yield prefix, json.dumps(value)
    have, want = dict(flat(got.get("agentCapabilities", {}))), dict(flat(wanted["agentCapabilities"]))
    for key in sorted(set(have) - set(want)):
        print("capability that came: agentCapabilities%s = %s" % (key, have[key]))
    for key in sorted(set(want) - set(have)):
        print("capability that went: agentCapabilities%s" % key)
    for key in sorted(k for k in set(have) & set(want) if have[k] != want[k]):
        print("capability that changed: agentCapabilities%s: %s -> %s" % (key, want[key], have[key]))
    if have != want:
        raise SystemExit("initialize: the capabilities are not those of the recording")

def usage_rows(db, chat_id):
    connection = sqlite3.connect("file:%s?mode=ro" % db, uri=True)
    rows = connection.execute(
        "SELECT input_new, cache_read, cache_write, output, reasoning, cost_reported_usd, status, model "
        "FROM usage_turn WHERE chat_id = ? ORDER BY ts_ms, turn_id", (chat_id,)).fetchall()
    connection.close()
    return rows

def cmd_usage(kind, root):
    """Test 15 on the turns of this run (CONTRACTS-5.md 12.5): the sum of the
    five buckets of each row equals the total of the agent."""
    db = os.path.join(root, "state", "bastion.db")
    connection = sqlite3.connect("file:%s?mode=ro" % db, uri=True)
    chats = [row[0] for row in connection.execute("SELECT chat_id FROM chat WHERE agent = ? ORDER BY created_ms", (kind,))]
    connection.close()
    checked = nulls = 0
    for chat_id in chats:
        directory = os.path.join(root, "state", "chats", chat_id)
        totals = []
        if kind == "codex":
            # tokenUsage.last.totalTokens of each frame, summed for each native turn.
            by_turn = {}
            for source, frame in journal(directory):
                if source == "agent" and isinstance(frame, dict) and frame.get("method") == "thread/tokenUsage/updated":
                    params = frame.get("params", {})
                    last = params.get("tokenUsage", {}).get("last", {})
                    by_turn[params.get("turnId")] = by_turn.get(params.get("turnId"), 0) + int(last.get("totalTokens", 0))
            totals = [("completed", total) for total in by_turn.values()]
        else:
            for source, frame in journal(directory):
                if source == "agent" and isinstance(frame, dict) and "result" in frame and "stopReason" in frame.get("result", {}):
                    result = frame["result"]
                    # A cancelled turn has no row: its usage is all zeros (12.1).
                    if result["stopReason"] != "cancelled":
                        totals.append((result["stopReason"], int(result.get("usage", {}).get("totalTokens", 0))))
        rows = usage_rows(db, chat_id)
        if len(rows) != len(totals):
            raise SystemExit("usage: chat %s has %d rows and %d turns with usage" % (chat_id[:8], len(rows), len(totals)))
        for number, (row, (_, total)) in enumerate(zip(rows, totals), 1):
            buckets = row[:5]
            if all(bucket is None for bucket in buckets):
                nulls += 1
                print("usage  %s turn %d: five buckets NULL (a turn with a tool call), agent total %d, cost %s" % (kind, number, total, row[5]))
                continue
            if sum(bucket or 0 for bucket in buckets) != total:
                raise SystemExit("usage: %s turn %d: buckets %s sum to %d, the agent says %d" % (kind, number, list(buckets), sum(b or 0 for b in buckets), total))
            checked += 1
            print("usage  %s turn %d: %s sum %d = the agent's total, cost %s" % (kind, number, list(buckets), total, row[5]))
    if checked + nulls == 0:
        raise SystemExit("usage: no turn of this run has a row")
    print("usage  %d turns checked by their sum, %d with NULL buckets" % (checked, nulls))

if __name__ == "__main__":
    command, rest = sys.argv[1], sys.argv[2:]
    {"sent": cmd_sent, "initialize": cmd_initialize, "usage": cmd_usage}[command](*rest)
PY

suite_py() { python3 -I "$suite/suite.py" "$@"; }
tool() { "$suite/bin/bastion" --root "$root" "$@"; }
has() { grep "$@" > /dev/null; }
passed=()
chat=""
fail() {
    echo "CONTRACT SUITE (acp) FAILED at: $1"
    echo "passed before it: ${passed[*]:-none}"
    if [ -n "$chat" ]; then
        echo "--- the chat:"
        tool chat read "$chat" 2>&1 | cut -c1-240 | tail -40 | scrub || true
    fi
    echo "--- the log of the engine:"
    { grep -v "bastion_net::conn" "$root/state/bastiond.log" | tail -25 | cut -c1-300 | scrub; } 2>/dev/null || true
    exit 1
}
ok() { passed+=("$1"); echo "ok    $1"; }
skip() { echo "skip  $1"; }
wait_for() { # what, seconds, command...
    local what="$1" tries=$(( $2 * 5 ))
    shift 2
    until "$@" >/dev/null 2>&1; do
        tries=$((tries - 1))
        [ "$tries" -gt 0 ] || fail "$what did not happen in time"
        sleep 0.2
    done
}
quiet_git() { git -c user.name=test -c user.email=test@example.com -c init.defaultBranch=main "$@"; }
start_engine() {
    SHELL=/bin/sh "$suite/bin/bastiond" --role local --root "$root" &
    engine=$!
    wait_for "the start of the engine" 20 tool term list
}
stop_engine() {
    kill -TERM "$engine"
    wait "$engine" || fail "the engine did not end with status 0"
    engine=""
}
turns() { tool chat read "$chat" | grep -c turn_completed || true; }
turns_done() { [ "$(turns)" -ge "$1" ]; }
chat_dir() { echo "$root/state/chats/$chat"; }
# The request ID of an approval that waits, "" when none (the ID is the
# third word of the line of `chat read`, for both kinds of agent).
pending() { tool chat read "$chat" | awk '$2=="approval_requested"{a[$3]=1} $2=="approval_resolved"{delete a[$3]} END{for(k in a) print k}' | head -1; }
asked() { [ -n "$(pending)" ]; }
last_text() { tool chat read "$chat" | grep assistant_text | tail -1; }

# send <text> [--attach file]: sends and waits for one more turn to end.
# `answer_with` is "", allow or deny: what to do with an approval that
# comes while the turn runs.
answer_with=""
approvals_seen=0
send_and_wait() {
    local text="$1"; shift
    local before; before="$(turns)"
    tool chat send "$chat" "$text" "$@" > /dev/null
    local tries=$(( ${WAIT_TURN:-180} * 5 ))
    until [ "$(turns)" -gt "$before" ]; do
        local request; request="$(pending)"
        if [ -n "$request" ]; then
            approvals_seen=$((approvals_seen + 1))
            case "$answer_with" in
                allow) tool chat allow "$chat" "$request" > /dev/null ;;
                deny) tool chat deny "$chat" "$request" "Not now." > /dev/null ;;
                *) fail "an approval came that this case did not expect: $request" ;;
            esac
        fi
        tries=$((tries - 1))
        [ "$tries" -gt 0 ] || fail "the turn did not end in time"
        sleep 0.2
    done
}

# new_chat [model]: a chat of the agent of the run (account a, the only one
# of an ACP agent, 13.1). The tool makes a chat of the default agent; the
# engine is stopped for a moment, so the row is changed before any process
# exists.
new_chat() {
    local model="${1:-}"
    local id
    id="$(tool chat new "$workspace" ${model:+--model "$model"})"
    stop_engine
    sqlite3 "$root/state/bastion.db" "update chat set agent = '$agent_id', account = 'a' where chat_id = '$id'"
    start_engine
    chat="$id"
}

# ----------------------------------------------------------------- build

(cd "$repo/engine" && cargo build -q -p bastion-cli)
cp "$repo/engine/target/debug/bastiond" "$repo/engine/target/debug/bastion" "$suite/bin/"
command -v "$program" > /dev/null || die "no $program in the PATH"
echo "opencode $("$program" --version | head -1)"

# ----------------------------------------------------------------- schema

if want schema; then
    SUITE_SCRATCH="$suite/scratch" suite_py initialize "$program" "$repo/tests/fixtures/opencode-acp/text.frames.jsonl" || fail "schema: the answer to initialize"
    ok "schema: protocolVersion 1 and the capabilities of the recording"
fi

[ "$needs_model" = 1 ] || { echo "CONTRACT SUITE (acp) PASSED: ${passed[*]}"; exit 0; }

# ----------------------------------------------------------------- the engine, a project, a workspace

mkdir -p "$suite/projects"
main="$suite/projects/demo"
mkdir -p "$main"
quiet_git init -q --bare "$suite/demo.git"
quiet_git -C "$main" init -q
echo "# demo" > "$main/README.md"
quiet_git -C "$main" add .
quiet_git -C "$main" commit -q -m first
quiet_git -C "$main" remote add origin "$suite/demo.git"
quiet_git -C "$main" push -q origin main

start_engine
project="$(tool project open "$main")"
workspace="$(tool workspace create "$project")"
ready() { tool workspace list | has "^$workspace  *ready"; }
wait_for "a ready workspace" 60 ready
workspace_folder="$root/w/$workspace"
echo "model for the turns: $model"

# ----------------------------------------------------------------- start

if want start; then
    new_chat "$model"
    before="$(turns)"
    tool chat send "$chat" "Count from 1 to 30, one number on each line, nothing else." > /dev/null
    # `--follow` stays until the turn that runs ends; before the turn has
    # started it returns at once, so it is asked again until the turn ended.
    tries=600
    until turns_done $((before + 1)); do
        tool chat read "$chat" --follow >> "$suite/follow.txt" 2>&1 || true
        tries=$((tries - 1))
        [ "$tries" -gt 0 ] || fail "the end of the turn did not happen in time"
        sleep 0.2
    done
    tool chat read "$chat" | has "session_started" || fail "start: no session_started"
    [ "$(grep -c item_delta "$suite/follow.txt" || true)" -ge 2 ] || fail "start: the answer did not stream (fewer than two item_delta events)"
    last_text | has "30" || fail "start: the answer is not there"
    idle() { tool chat list | grep "^$chat" | has " idle "; }
    wait_for "the state IDLE" 20 idle
    ok "start: an answer streams, IDLE after"
fi

# ----------------------------------------------------------------- allow, deny

if want allow; then
    new_chat "$model"
    answer_with=allow
    approvals_seen=0
    send_and_wait "Use your bash tool to run exactly this command: touch $suite/outside/allowed.txt . Then reply with the single word done."
    [ "$approvals_seen" -ge 1 ] || fail "allow: OpenCode asked no approval (the rule of 7.1 is ask for bash)"
    [ -e "$suite/outside/allowed.txt" ] || fail "allow: the file was not written after ALLOW_ONCE"
    ok "allow"
fi

if want deny; then
    new_chat "$model"
    answer_with=deny
    approvals_seen=0
    send_and_wait "Use your bash tool to run exactly this command: touch $suite/outside/denied.txt . If you cannot, reply with the single word refused."
    [ "$approvals_seen" -ge 1 ] || fail "deny: OpenCode asked no approval"
    [ ! -e "$suite/outside/denied.txt" ] || fail "deny: the file was written"
    tool chat read "$chat" | grep item_completed | has -i "declined" || fail "deny: the tool call is not declined"
    ok "deny"
fi

if want stop; then
    skip "stop and the choice always: the tool has no command for DENY_AND_STOP or a choice_id (9.3); e61_acp_a_choice_id_selects_its_option and e61_the_word_of_deny_and_stop hold them"
fi

# ----------------------------------------------------------------- interrupt (7.4), also with an approval pending

if want interrupt; then
    new_chat "$model"
    answer_with=""
    before="$(turns)"
    tool chat send "$chat" "Write a 2000-word essay about the history of clocks." > /dev/null
    started() { tool chat read "$chat" | has "turn_started"; }
    wait_for "the start of the turn" 90 started
    sleep 3
    tool chat interrupt "$chat"
    wait_for "the end of the turn" 60 turns_done $((before + 1))
    tool chat read "$chat" | grep turn_completed | tail -1 | has -i "interrupted" || fail "interrupt: the turn is not interrupted"
    suite_py sent "$(chat_dir)" session/cancel sessionId | has '"' || fail "interrupt: no session/cancel"
    # With an approval pending: the interrupt cancels the approval first. In
    # a new chat, with the words of `allow`: a model that still holds the
    # interrupted essay took the command for a second, suspicious request
    # and refused it (the run of 16 Nov), so no approval came.
    new_chat "$model"
    before="$(turns)"
    tool chat send "$chat" "Use your bash tool to run exactly this command: touch $suite/outside/never.txt . Then reply with the single word done." > /dev/null
    wait_for "an approval" 120 asked
    request="$(pending)"
    tool chat interrupt "$chat"
    wait_for "the end of the turn" 60 turns_done $((before + 1))
    tool chat read "$chat" | grep approval_resolved | grep -F "$request" | has -i "cancelled" || fail "interrupt: the approval that waited was not cancelled"
    [ ! -e "$suite/outside/never.txt" ] || fail "interrupt: the command ran after the interrupt"
    answer_with=""
    send_and_wait "Reply with the single word pong."
    last_text | has -i "pong" || fail "interrupt: the next turn on the same process did not answer"
    ok "interrupt, also with an approval pending (7.4)"
fi

# ----------------------------------------------------------------- model

if want model; then
    new_chat "$model"
    answer_with=""
    send_and_wait "Reply with the single word ok."
    suite_py sent "$(chat_dir)" session/set_config_option configId | has '"model"' || fail "model: no session/set_config_option for the model at the start"
    # A second model of the agent's own list, the first that is not ours.
    other="$("$program" models opencode 2>/dev/null | grep -v -x -F "$model" | head -1 || true)"
    if [ -n "$other" ]; then
        tool chat model "$chat" "$other" > /dev/null
        send_and_wait "Reply with the single word ok."
        values="$(suite_py sent "$(chat_dir)" session/set_config_option value | tr '\n' ' ')"
        [ "$values" = "\"$model\" \"$other\" " ] || fail "model: the values of session/set_config_option are: $values"
        ok "model: session/set_config_option, then the change to $other"
    else
        ok "model: session/set_config_option at the start (the agent lists no second model of its provider opencode)"
    fi
    skip "model: the effort list that follows the model: the tool has no list_models (e60_list_models_starts_a_process_and_answers_after_step_two holds it)"
fi

# ----------------------------------------------------------------- picture

if want picture; then
    new_chat "$model"
    python3 - "$suite/red.png" <<'PY'
import struct, sys, zlib
w = h = 64
raw = b"".join(b"\x00" + b"\xff\x00\x00" * w for _ in range(h))
def chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xffffffff)
png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b"")
open(sys.argv[1], "wb").write(png)
PY
    answer_with=""
    send_and_wait "What is the main color of the attached picture? Reply with one word." --attach "$suite/red.png"
    last_text | has -i "red" || fail "picture: the agent did not see red"
    ls "$workspace_folder/.context/attachments/"*/red.png > /dev/null || fail "picture: not in .context/attachments"
    suite_py sent "$(chat_dir)" session/prompt prompt | has '"type": *"image"' || fail "picture: session/prompt holds no image block"
    ok "picture: an image block, and the agent names the color"
fi

# ----------------------------------------------------------------- resume (7.5)

if want resume; then
    new_chat "$model"
    answer_with=""
    send_and_wait "Remember the word kiwi. Reply with the single word pong."
    stop_engine
    start_engine
    send_and_wait "Which word did I ask you to remember? Reply with that single word."
    last_text | has -i "kiwi" || fail "resume: the agent forgot the word"
    resumed="$(suite_py sent "$(chat_dir)" session/resume sessionId | wc -l | tr -d ' ')"
    loaded="$(suite_py sent "$(chat_dir)" session/load sessionId | wc -l | tr -d ' ')"
    [ $((resumed + loaded)) = 1 ] || fail "resume: no session/resume or session/load after the restart"
    ok "resume after an engine restart (session/resume: $resumed, session/load: $loaded)"
fi

# ----------------------------------------------------------------- hub

if want hub; then
    new_chat "$model"
    answer_with=""
    approvals_seen=0
    send_and_wait "Call the tool workspace_info of the MCP server bastion, then reply with the branch name that it gives, and nothing else."
    tool chat read "$chat" | has "mcp__bastion__workspace_info" || fail "hub: the agent did not call workspace_info"
    branch="$(git -C "$workspace_folder" branch --show-current)"
    last_text | has "$branch" || fail "hub: the answer does not name the branch $branch"
    tool chat read "$chat" | has "approval_requested.*workspace_info" && fail "hub: workspace_info asked the owner"
    # No server of the owner is in the tools of the session. The names of
    # the owner's servers come from `debug config` of the program itself.
    owner="$(cd "$workspace_folder" && "$program" debug config 2>/dev/null | python3 -c 'import json,sys; print("\n".join(k for k in json.load(sys.stdin).get("mcp", {}) if k != "bastion"))' 2>/dev/null || true)"
    send_and_wait "List the names of every tool that you have, one name on each line, with no other text. Do not call any tool."
    listed="$(last_text)"
    for name in $owner; do
        printf '%s\n' "$listed" | has -i "$name" && fail "hub: a tool of the owner's server $name is in the tools of the session"
    done
    if [ -z "$owner" ]; then
        echo "note  hub: the config of the owner holds no MCP server here, so the list of tools is not compared with one (add one to run the full case)"
    fi
    ok "hub: workspace_info called with no question, no server of the owner in the session"
fi

# ----------------------------------------------------------------- hub-outside

if want hub-outside; then
    # A tool of an outside server through the hub (CONTRACTS-4.md sections 5,
    # 9 and 20 item 1; card E417), in the form of the case hub-outside of
    # tests/chat/contract-suite.sh: the server echo of tests/p4/echo_mcp.py
    # over stdio, its tool say as bastion_echo__say for OpenCode (5.1), which
    # the decoder names mcp__bastion__echo__say (8.3). OpenCode asks for no
    # MCP tool (CONTRACTS-5.md section 14), so the engine's question is the
    # only card. The device cli cannot answer it ("Use the app."), so:
    # (a) the state "on" gives one card, and nothing runs without an answer;
    # (b) the state "always", the row that the owner's "Always" writes, runs
    #     the tool once with no card.
    echo_log="$suite/echo.log"
    db="$root/state/bastion.db"
    calls() { if [ -f "$echo_log" ]; then grep -c '"tools/call"' "$echo_log" || true; else echo 0; fi; }
    cards() { tool chat read "$chat" | grep -c approval_requested || true; }
    stop_engine
    sqlite3 "$db" "insert into mcp_server (server_id, name, transport, command, auth, enabled, created_ms) values ('$(uuidgen | tr A-Z a-z)', 'echo', 'stdio', json_array('$(command -v python3)', '$repo/tests/p4/echo_mcp.py', '--log', '$echo_log'), 'none', 1, $(date +%s)000)"
    start_engine
    stored() { [ "$(sqlite3 "$db" "select hub_name from mcp_tool where tool = 'say'")" = "echo__say" ]; }
    wait_for "hub-outside: echo__say in the store" 60 stored
    new_chat "$model"
    org="$(sqlite3 "$db" "select p.organization_id from workspace w join project p on p.project_id = w.project_id where w.workspace_id = '$workspace'")"
    # (a)
    before="$(cards)"
    turns_before="$(turns)"
    tool chat send "$chat" "Call the tool bastion_echo__say (the tool echo__say of the MCP server bastion) with the text quince-41. Then reply with what it answered, and nothing else." > /dev/null
    hub_card() { tool chat read "$chat" | grep approval_requested | has "mcp__bastion__echo__say"; }
    wait_for "hub-outside: the card of echo__say" 180 hub_card
    sleep 3
    [ "$(cards)" = $((before + 1)) ] || fail "hub-outside: not one card for one call ($(( $(cards) - before )))"
    req="$(pending)"
    case "$req" in hub-*) ;; *) fail "hub-outside: the card is not a question of the engine (no hub- request ID)" ;; esac
    refused="$(tool chat allow "$chat" "$req" 2>&1 || true)"
    printf '%s\n' "$refused" | has "Use the app." || fail "hub-outside: the device cli answered an engine question"
    [ "$(calls)" = 0 ] || fail "hub-outside: the tool ran with no answer"
    tool chat interrupt "$chat"
    wait_for "hub-outside: the end of the interrupted turn" 60 turns_done $((turns_before + 1))
    tool chat read "$chat" | grep approval_resolved | grep "$req" | has "cancelled" || fail "hub-outside: the card was not cancelled at the interrupt"
    [ "$(calls)" = 0 ] || fail "hub-outside: the tool ran after the interrupt"
    ok "hub-outside: one card, and no run without the owner"
    # (b)
    stop_engine
    sqlite3 "$db" "insert or replace into tool_state (organization_id, workspace_id, key, state, changed_ms) values ('$org', '', 'hub:echo__say', 'always', $(date +%s)000)"
    start_engine
    wait_for "hub-outside: the server echo again after the restart" 60 stored
    before="$(cards)"
    answer_with=""
    send_and_wait "Call the tool bastion_echo__say (the tool echo__say of the MCP server bastion) with the text quince-42. Then reply with what it answered, and nothing else."
    [ "$(cards)" = "$before" ] || fail "hub-outside: a card came for a tool that is always allowed"
    tool chat read "$chat" | grep item_completed | has "mcp__bastion__echo__say completed.*quince-42" || fail "hub-outside: the call of echo__say did not complete with its text"
    [ "$(calls)" = 1 ] || fail "hub-outside: the server got $(calls) calls, not 1"
    grep '"tools/call"' "$echo_log" | has -E '"name": ?"say"' || fail "hub-outside: the server did not get its own tool name"
    last_text | has "quince-42" || fail "hub-outside: the answer does not hold quince-42"
    ok "hub-outside: the tool of an outside server ran once through the hub"
fi

# ----------------------------------------------------------------- instruction

if want instruction; then
    new_chat "$model"
    answer_with=""
    branch="$(git -C "$workspace_folder" branch --show-current)"
    send_and_wait "Do not run any command and do not call any tool. Using only the instructions that you were given before this message: what is the name of the git branch of this workspace? Reply with the branch name and nothing else."
    last_text | has "$branch" || fail "instruction: the agent did not say the branch $branch"
    grep -q "$branch" "$root/state/chats/$chat/instruction.md" || fail "instruction: instruction.md does not name the branch"
    ok "instruction: the branch of the start instruction"
fi

# ----------------------------------------------------------------- commit

if want commit; then
    new_chat "$model"
    answer_with=allow
    approvals_seen=0
    send_and_wait "Do these steps with your bash tool, in this order. 1: create the file note.txt with the text hello. 2: run git add note.txt. 3: run git commit -m note. Then reply with the single word done."
    [ "$(git -C "$workspace_folder" log -1 --format=%s)" = note ] || fail "commit: the commit 'note' is not there"
    ok "commit: a turn that commits (OpenCode has no sandbox)"
fi

# ----------------------------------------------------------------- probe

if want probe; then
    skip "probe: none for an ACP agent (12.3): no windows exist"
fi

# ----------------------------------------------------------------- usage

if want usage; then
    if [ "$(sqlite3 "$root/state/bastion.db" "select count(*) from usage_turn")" = 0 ]; then
        new_chat "$model"
        answer_with=""
        send_and_wait "Reply with the single word ok."
    fi
    if [ -n "${PAID_MODEL:-}" ]; then
        new_chat "$PAID_MODEL"
        answer_with=allow
        send_and_wait "Use your bash tool to run exactly this command: echo paid . Then reply with the single word done."
        echo "note  usage: the rows of the turn on $PAID_MODEL follow; read what cost is, and whether the usage of a turn with a tool call is the whole turn"
    fi
    suite_py usage "$agent_id" "$root" || fail "usage: a row does not hold the total of the agent"
    ok "usage: test 15 on the turns of this run"
fi

echo "--- frames with no rule (raw), the chats of this run:"
for id in $(tool chat list | awk '{print $1}'); do tool chat raw "$id" 2>/dev/null; done | awk '{print $2}' | sort | uniq -c | sort -rn | head -10 || true
echo "CONTRACT SUITE (acp) PASSED: ${passed[*]}"
