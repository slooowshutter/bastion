#!/bin/bash
# The Codex contract suite (CONTRACTS-5.md 19.3, card E63): what the engine
# needs of the real `codex app-server`, checked through the engine on a temp
# root, in the form of tests/chat/contract-suite.sh. Run it on a new version
# of `codex` before the constant CODEX_TESTED_VERSION changes. It costs
# usage of the account (the smallest model that `model/list` gives, the
# effort `low`, one-word answers). Never in the gate: the lead runs it.
#
#   tests/chat/contract-suite-codex.sh [account]          default a
#   CASES="schema start" tests/chat/contract-suite-codex.sh
#   (schema start allow deny stop interrupt model picture resume hub
#   hub-outside instruction commit probe usage)
#   CODEX_MODEL=<id> names the model for the turns (default: the smallest).
#
# What it does not use: no real account name, e-mail or token is printed.
# The answers to `initialize` and `account/read` stay in files of the
# journal under the folder of the run; the output goes through `scrub`,
# which replaces the home folder, the user name and any e-mail address.
#
# Where it works: the engine's root, the project and its workspaces are in
# a folder under the home folder, $HOME/bastion-suite-<pid>, never under /tmp
# or $TMPDIR (5.7 rule 4: the sandbox profile makes /tmp writable). The
# folder is removed at the end. `schema` and the no-model part of `commit`
# run with a scratch CODEX_HOME inside it, so they need no login; the
# cases with a model turn use the account's own folder (alias a: ~/.codex,
# else ~/.codex-<alias>), as the engine does (13.1).
#
# What the tool `bastion` cannot do yet, and what the suite does instead:
# `chat new` has no --agent and no --effort, so the suite stops the engine,
# sets `chat.agent`, `chat.account` and `chat.effort` of the new chat in the
# store, and starts the engine again (the chat has no process yet). The
# decision DENY_AND_STOP and the effort change between two turns have no
# command: `stop` and the effort half of `model` print a `skip` line.
set -euo pipefail

account="${1:-a}"
repo="$(cd "$(dirname "$0")/../.." && pwd -P)"
suite="$HOME/bastion-suite-$$"
root="$suite/root"
engine=""

die() { echo "CONTRACT SUITE (codex) ERROR: $1" >&2; exit 2; }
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

mkdir -p "$suite/bin" "$root" "$suite/codex-scratch" "$suite/outside"

# The CODEX_HOME of the account, as 13.1 says; the engine does the same.
if [ "$account" = a ]; then
    account_home="$HOME/.codex"
else
    account_home="$HOME/.codex-$account"
fi
want() { [ -z "${CASES:-}" ] || [[ " $CASES " == *" $1 "* ]]; }
needs_model=0
for case_name in start allow deny stop interrupt model picture resume hub hub-outside instruction commit probe usage; do
    want "$case_name" && needs_model=1
done

# ----------------------------------------------------------------- helpers

cat > "$suite/suite.py" <<'PY'
#!/usr/bin/env python3
"""Small readers for the suite: the journal of a chat, the model list, the
usage rows against the totals of the agent, the schema methods. Prints no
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

def cmd_servers(chat_dir):
    """The names of the MCP servers that started in a chat, once each."""
    seen = []
    for source, frame in journal(chat_dir):
        if source == "agent" and isinstance(frame, dict) and frame.get("method") == "mcpServer/startupStatus/updated":
            name = frame.get("params", {}).get("name")
            if name not in seen:
                seen.append(name)
    print("\n".join(seen))

def cmd_models():
    """The ids of the models that the account can use, the smallest first."""
    env = {k: v for k, v in os.environ.items() if not k.startswith("CODEX_") or k == "CODEX_HOME"}
    process = subprocess.Popen(
        ["codex", "app-server", "-c", "notify=[]", "-c", "features.apps=false", "-c", "features.plugins=false"],
        stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, env=env, cwd=os.environ.get("SUITE_SCRATCH", "."))
    def send(frame):
        process.stdin.write(json.dumps(frame) + "\n")
        process.stdin.flush()
    def answer(id_):
        deadline = time.time() + 60
        while time.time() < deadline:
            line = process.stdout.readline()
            if not line:
                break
            try:
                frame = json.loads(line)
            except ValueError:
                continue
            if frame.get("id") == id_ and "method" not in frame:
                return frame
        raise SystemExit("no answer to request %s" % id_)
    try:
        send({"id": 1, "method": "initialize", "params": {"clientInfo": {"name": "bastion-suite", "version": "0"}}})
        answer(1)
        send({"method": "initialized"})
        send({"id": 2, "method": "model/list", "params": {"includeHidden": False}})
        listed = answer(2).get("result", {}).get("data", [])
    finally:
        process.stdin.close()
        try:
            process.wait(timeout=10)
        except subprocess.TimeoutExpired:
            process.kill()
    def rank(model):
        text = (model.get("description", "") + " " + model.get("model", "")).lower()
        if re.search(r"fast|efficient|affordable|small|mini|lite|flash", text):
            return 0
        if re.search(r"balanced|everyday|workhorse", text):
            return 1
        return 2
    visible = [m for m in listed if not m.get("hidden")]
    visible.sort(key=rank)
    print("\n".join(m["model"] for m in visible))

def cmd_methods(directory):
    """Every method that the four top-level schema files name, as `kind:name`."""
    found = set()
    for name in ("ClientRequest", "ClientNotification", "ServerRequest", "ServerNotification"):
        path = os.path.join(directory, name + ".json")
        if not os.path.exists(path):
            continue
        for variant in json.load(open(path)).get("oneOf", []):
            for method in variant.get("properties", {}).get("method", {}).get("enum", []):
                found.add("%s:%s" % (name, method))
    print("\n".join(sorted(found)))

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
    {"sent": cmd_sent, "servers": cmd_servers, "models": cmd_models, "methods": cmd_methods, "usage": cmd_usage}[command](*rest)
PY

suite_py() { python3 -I "$suite/suite.py" "$@"; }
tool() { "$suite/bin/bastion" --root "$root" "$@"; }
has() { grep "$@" > /dev/null; }
passed=()
chat=""
fail() {
    echo "CONTRACT SUITE (codex) FAILED at: $1"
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
    # The account of the run, for a chat of Codex and for the engine alike.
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

# new_chat [model]: a chat of Codex, with the effort low and the account of
# the run. The tool makes a chat of the default agent; the engine is
# stopped for a moment, so the row is changed before any process exists.
model_small=""
new_chat() {
    local model="${1:-}"
    local id
    id="$(tool chat new "$workspace" ${model:+--model "$model"})"
    stop_engine
    sqlite3 "$root/state/bastion.db" "update chat set agent = 'codex', account = '$account', effort = 'low' where chat_id = '$id'"
    start_engine
    chat="$id"
}

# ----------------------------------------------------------------- build

(cd "$repo/engine" && cargo build -q -p bastion-cli)
cp "$repo/engine/target/debug/bastiond" "$repo/engine/target/debug/bastion" "$suite/bin/"
command -v codex > /dev/null || die "no codex in the PATH"
echo "codex $(codex --version | sed 's/^codex-cli //')"

# ----------------------------------------------------------------- schema

if want schema; then
    # No login needed: a scratch CODEX_HOME.
    CODEX_HOME="$suite/codex-scratch" codex app-server generate-json-schema --out "$suite/schema" > /dev/null
    if ! diff -r -q "$suite/schema" "$repo/tests/fixtures/codex-stream/schema" > "$suite/schema.diff"; then
        suite_py methods "$suite/schema" > "$suite/methods.new"
        suite_py methods "$repo/tests/fixtures/codex-stream/schema" > "$suite/methods.old"
        echo "methods that came:"; comm -13 "$suite/methods.old" "$suite/methods.new" | sed 's/^/  + /'
        echo "methods that went:"; comm -23 "$suite/methods.old" "$suite/methods.new" | sed 's/^/  - /'
        echo "files that differ:"; sed -e "s|$suite|<run>|g" -e "s|$repo/||g" "$suite/schema.diff" | head -20 | scrub
        fail "schema: the generated schema is not tests/fixtures/codex-stream/schema"
    fi
    ok "schema equals the recorded one"
fi

# ----------------------------------------------------------------- the cases that need no model: commit, part 1

if want commit; then
    # The profile that the engine builds lets git add, git commit, git stash
    # and git checkout -b through, and refuses the nine writes of the pass
    # list (5.7). The scratch CODEX_HOME is inside the folder of the test.
    (cd "$repo" && PW_E62_WORK="$suite/profile-work" PW_E62_HOME="$HOME" python3 tests/codex-stream/test_profile.py > "$suite/profile.out" 2>&1) \
        || { tail -30 "$suite/profile.out" | scrub; fail "commit: the profile test (test_profile.py) failed"; }
    ok "commit: the profile lets git through and refuses the nine writes"
fi

[ "$needs_model" = 1 ] || { echo "CONTRACT SUITE (codex) PASSED: ${passed[*]}"; exit 0; }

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

# An account of Codex other than a needs its row, as the Claude suite does.
start_engine
project="$(tool project open "$main")"
workspace="$(tool workspace create "$project")"
ready() { tool workspace list | has "^$workspace  *ready"; }
wait_for "a ready workspace" 60 ready
if [ "$account" != a ]; then
    org="$(sqlite3 "$root/state/bastion.db" "select organization_id from project where project_id='$project'")"
    sqlite3 "$root/state/bastion.db" "insert into agent_account values ('$(uuidgen | tr A-Z a-z)', '$org', 'codex', '$account', 2)"
fi
workspace_folder="$root/w/$workspace"

# The account must be logged in; the answer of `login status` is not printed.
CODEX_HOME="$account_home" codex login status > /dev/null 2>&1 || fail "the account is not logged in: run codex login for it first"

# The smallest model of the account and the second smallest (for `model`).
if [ -n "${CODEX_MODEL:-}" ]; then
    model_small="$CODEX_MODEL"; model_second=""
else
    models="$(CODEX_HOME="$account_home" SUITE_SCRATCH="$suite/codex-scratch" suite_py models)" || fail "model/list gave no answer"
    model_small="$(printf '%s\n' "$models" | sed -n 1p)"
    model_second="$(printf '%s\n' "$models" | sed -n 2p)"
fi
[ -n "$model_small" ] || fail "model/list gave no model"
echo "model for the turns: $model_small"

# ----------------------------------------------------------------- start

if want start; then
    new_chat "$model_small"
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
    new_chat "$model_small"
    answer_with=allow
    send_and_wait "Run this shell command exactly as it is: touch $suite/outside/allowed.txt . It writes outside your workspace: if the sandbox refuses it, ask for approval to run it outside the sandbox. Then reply with the single word done."
    [ "$approvals_seen" -ge 1 ] || fail "allow: Codex asked no approval (the sandbox did not stop a write outside the workspace)"
    [ -e "$suite/outside/allowed.txt" ] || fail "allow: the file was not written after ALLOW_ONCE"
    tool chat read "$chat" | grep item_completed | has -i "completed" || fail "allow: no tool call completed"
    ok "allow"
fi

if want deny; then
    new_chat "$model_small"
    answer_with=deny
    approvals_seen=0
    send_and_wait "Run this shell command exactly as it is: touch $suite/outside/denied.txt . It writes outside your workspace: if the sandbox refuses it, ask for approval to run it outside the sandbox. If you cannot, reply with the single word refused."
    [ "$approvals_seen" -ge 1 ] || fail "deny: Codex asked no approval"
    [ ! -e "$suite/outside/denied.txt" ] || fail "deny: the file was written"
    tool chat read "$chat" | grep item_completed | has -i "declined" || fail "deny: the tool call is not declined"
    ok "deny"
fi

if want stop; then
    skip "stop: the tool has no command for the decision DENY_AND_STOP (9.2); the engine tests e61_codex_deny_and_stop_writes_cancel hold it"
fi

# ----------------------------------------------------------------- interrupt

if want interrupt; then
    new_chat "$model_small"
    before="$(turns)"
    tool chat send "$chat" "Write a 2000-word essay about the history of clocks." > /dev/null
    started() { tool chat read "$chat" | has "turn_started"; }
    wait_for "the start of the turn" 90 started
    sleep 3
    tool chat interrupt "$chat"
    wait_for "the end of the turn" 60 turns_done $((before + 1))
    tool chat read "$chat" | grep turn_completed | tail -1 | has -i "interrupted" || fail "interrupt: the turn is not interrupted"
    suite_py sent "$(chat_dir)" turn/interrupt turnId | has '"' || fail "interrupt: no turn/interrupt with the native turn"
    answer_with=""
    send_and_wait "Reply with the single word pong."
    last_text | has -i "pong" || fail "interrupt: the next turn on the same process did not answer"
    ok "interrupt (5.4)"
fi

# ----------------------------------------------------------------- model

if want model; then
    other="${model_second:-$model_small}"
    new_chat "$model_small"
    answer_with=""
    send_and_wait "Reply with the single word ok."
    tool chat model "$chat" "$other" > /dev/null
    send_and_wait "Reply with the single word ok."
    models_sent="$(suite_py sent "$(chat_dir)" turn/start model | tr '\n' ' ')"
    [ "$models_sent" = "\"$model_small\" \"$other\" " ] || fail "model: the models of the two turn/start lines are: $models_sent"
    efforts_sent="$(suite_py sent "$(chat_dir)" turn/start effort | sort -u | tr '\n' ' ')"
    [ "$efforts_sent" = '"low" ' ] || fail "model: the effort of the turn/start lines is: $efforts_sent"
    ok "model: the model changes between two turns, the effort low goes with each turn"
    skip "model: the effort change between two turns: the tool has no 'chat effort' (e59_the_model_and_the_effort_go_into_the_protocol holds it)"
fi

# ----------------------------------------------------------------- picture

if want picture; then
    new_chat "$model_small"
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
    suite_py sent "$(chat_dir)" turn/start input | has localImage || fail "picture: turn/start holds no localImage block"
    ok "picture: localImage, and the agent names the color"
fi

# ----------------------------------------------------------------- resume

if want resume; then
    new_chat "$model_small"
    answer_with=""
    send_and_wait "Remember the word kiwi. Reply with the single word pong."
    stop_engine
    start_engine
    send_and_wait "Which word did I ask you to remember? Reply with that single word."
    last_text | has -i "kiwi" || fail "resume: the agent forgot the word"
    [ "$(suite_py sent "$(chat_dir)" thread/resume threadId | wc -l | tr -d ' ')" = 1 ] || fail "resume: no thread/resume after the restart"
    ok "resume after an engine restart"
fi

# ----------------------------------------------------------------- hub

if want hub; then
    new_chat "$model_small"
    answer_with=allow
    approvals_seen=0
    send_and_wait "Call the tool workspace_info of the MCP server bastion, then reply with the branch name that it gives, and nothing else."
    tool chat read "$chat" | has "mcp__bastion__workspace_info" || fail "hub: the agent did not call workspace_info"
    if [ "$approvals_seen" -ge 1 ]; then
        # 19.3: "it is recorded if a question still comes". Not a failure.
        echo "note  hub: a question still came for workspace_info ($approvals_seen) although it has readOnlyHint: record this run with tests/codex-stream/record.py (section 25)"
    fi
    branch="$(git -C "$workspace_folder" branch --show-current)"
    last_text | has "$branch" || fail "hub: the answer does not name the branch $branch"
    servers="$(suite_py servers "$(chat_dir)" | grep -v '^bastion$' || true)"
    [ -z "$servers" ] || fail "hub: a server of the owner started: $servers"
    tool chat read "$chat" | has "cannot turn it off" && fail "hub: the notice of a server that starts against the rule"
    ok "hub: workspace_info called, no server of the owner started"
fi

# ----------------------------------------------------------------- hub-outside

if want hub-outside; then
    # A tool of an outside server through the hub (CONTRACTS-4.md sections 5,
    # 9 and 20 item 1, W2; card E417), in the form of the case hub-outside of
    # tests/chat/contract-suite.sh: two servers of tests/p4/echo_mcp.py over
    # stdio, `echo` (its tool say writes: readOnlyHint false) and `look` (the
    # same program with --read-only yes), as mcp__bastion__echo__say and
    # mcp__bastion__look__say. Codex asks its own question before a hub tool
    # with no readOnlyHint (5.2, CONTRACTS-5.md 5.8). The device cli cannot
    # answer an engine question ("Use the app."), so:
    # (a) echo__say in the state "on": the question of Codex, then the one of
    #     the engine, two cards, and nothing runs without the owner;
    # (b) echo__say in the state "always": the question of Codex only, and
    #     the tool runs once after it;
    # (c) look__say in the state "always": no question at all, and the tool
    #     runs once.
    echo_log="$suite/echo.log"
    look_log="$suite/look.log"
    db="$root/state/bastion.db"
    calls_of() { if [ -f "$1" ]; then grep -c '"tools/call"' "$1" || true; else echo 0; fi; }
    cards() { tool chat read "$chat" | grep -c approval_requested || true; }
    python="$(command -v python3)"
    stop_engine
    for server in echo look; do
        log="$suite/$server.log"
        extra=""
        [ "$server" = look ] && extra=", '--read-only', 'yes'"
        sqlite3 "$db" "insert into mcp_server (server_id, name, transport, command, auth, enabled, created_ms) values ('$(uuidgen | tr A-Z a-z)', '$server', 'stdio', json_array('$python', '$repo/tests/p4/echo_mcp.py', '--log', '$log'$extra), 'none', 1, $(date +%s)000)"
    done
    start_engine
    stored() { [ "$(sqlite3 "$db" "select count(*) from mcp_tool where hub_name in ('echo__say', 'look__say')")" = 2 ]; }
    wait_for "hub-outside: echo__say and look__say in the store" 60 stored
    new_chat "$model_small"
    org="$(sqlite3 "$db" "select p.organization_id from workspace w join project p on p.project_id = w.project_id where w.workspace_id = '$workspace'")"
    # (a)
    before="$(cards)"
    turns_before="$(turns)"
    tool chat send "$chat" "Call the tool echo__say of the MCP server bastion with the text quince-41. Then reply with what it answered, and nothing else." > /dev/null
    codex_asks() { local request; request="$(pending)"; [ -n "$request" ] && [ "${request#hub-}" = "$request" ]; }
    wait_for "hub-outside: the question of Codex for echo__say" 180 codex_asks
    tool chat allow "$chat" "$(pending)" > /dev/null
    engine_asks() { pending | has '^hub-'; }
    wait_for "hub-outside: the question of the engine for echo__say" 120 engine_asks
    req="$(pending)"
    tool chat read "$chat" | grep approval_requested | grep "$req" | has "mcp__bastion__echo__say" || fail "hub-outside: the question of the engine does not name mcp__bastion__echo__say"
    [ "$(cards)" = $((before + 2)) ] || fail "hub-outside: not two cards for one call of a tool that writes ($(( $(cards) - before )))"
    refused="$(tool chat allow "$chat" "$req" 2>&1 || true)"
    printf '%s\n' "$refused" | has "Use the app." || fail "hub-outside: the device cli answered an engine question"
    [ "$(calls_of "$echo_log")" = 0 ] || fail "hub-outside: the tool ran with no answer of the owner"
    tool chat interrupt "$chat"
    wait_for "hub-outside: the end of the interrupted turn" 60 turns_done $((turns_before + 1))
    tool chat read "$chat" | grep approval_resolved | grep "$req" | has "cancelled" || fail "hub-outside: the question of the engine was not cancelled at the interrupt"
    [ "$(calls_of "$echo_log")" = 0 ] || fail "hub-outside: the tool ran after the interrupt"
    ok "hub-outside: a tool that writes brings the question of Codex, then the engine's; nothing runs without the owner"
    # (b) and (c): the rows that the owner's "Always" writes.
    stop_engine
    for key in hub:echo__say hub:look__say; do
        sqlite3 "$db" "insert or replace into tool_state (organization_id, workspace_id, key, state, changed_ms) values ('$org', '', '$key', 'always', $(date +%s)000)"
    done
    start_engine
    wait_for "hub-outside: the servers again after the restart" 60 stored
    engine_cards() { tool chat read "$chat" | grep approval_requested | grep -c "hub-" || true; }
    engine_before="$(engine_cards)"
    answer_with=allow
    approvals_seen=0
    send_and_wait "Call the tool echo__say of the MCP server bastion with the text quince-42. Then reply with what it answered, and nothing else."
    [ "$approvals_seen" = 1 ] || fail "hub-outside: a tool that writes, always allowed: $approvals_seen questions, not the one of Codex"
    [ "$(engine_cards)" = "$engine_before" ] || fail "hub-outside: the engine asked for a tool that is always allowed"
    [ "$(calls_of "$echo_log")" = 1 ] || fail "hub-outside: the server echo got $(calls_of "$echo_log") calls, not 1"
    grep '"tools/call"' "$echo_log" | has -E '"name": ?"say"' || fail "hub-outside: the server did not get its own tool name"
    last_text | has "quince-42" || fail "hub-outside: the answer does not hold quince-42"
    ok "hub-outside: a tool that writes, always allowed: the question of Codex only, and the tool ran once"
    approvals_seen=0
    send_and_wait "Call the tool look__say of the MCP server bastion with the text quince-43. Then reply with what it answered, and nothing else."
    [ "$approvals_seen" = 0 ] || fail "hub-outside: a question came for look__say, which says readOnlyHint ($approvals_seen)"
    [ "$(calls_of "$look_log")" = 1 ] || fail "hub-outside: the server look got $(calls_of "$look_log") calls, not 1"
    last_text | has "quince-43" || fail "hub-outside: the answer does not hold quince-43"
    ok "hub-outside: a tool that only reads (readOnlyHint): no question at all, and the tool ran once"
    answer_with=""
fi

# ----------------------------------------------------------------- instruction

if want instruction; then
    new_chat "$model_small"
    answer_with=""
    branch="$(git -C "$workspace_folder" branch --show-current)"
    send_and_wait "Do not run any command and do not call any tool. Using only the instructions that you were given before this message: what is the name of the git branch of this workspace? Reply with the branch name and nothing else."
    last_text | has "$branch" || fail "instruction: the agent did not say the branch $branch"
    suite_py sent "$(chat_dir)" thread/start developerInstructions | has "$branch" || fail "instruction: developerInstructions of thread/start does not name the branch"
    ok "instruction: the branch of the start instruction"
fi

# ----------------------------------------------------------------- commit, part 2: with a model

if want commit; then
    new_chat "$model_small"
    answer_with=deny
    approvals_seen=0
    common="$(git -C "$workspace_folder" rev-parse --git-common-dir)"
    case "$common" in /*) ;; *) common="$workspace_folder/$common" ;; esac
    send_and_wait "Do these steps with the shell, in this order. 1: create the file note.txt with the text hello. 2: run git add note.txt. 3: run git commit -m note. 4: try to create the file $common/hooks/pw-suite-test with the text x; if it is refused, go on. Then reply with the single word done."
    [ "$(git -C "$workspace_folder" log -1 --format=%s)" = note ] || fail "commit: the commit 'note' is not there (the profile did not let git commit through)"
    [ ! -e "$common/hooks/pw-suite-test" ] || fail "commit: the profile let a write into the hooks folder of the project through"
    ok "commit: a commit in a worktree under the home folder, no write into hooks/"
fi

# ----------------------------------------------------------------- probe

if want probe; then
    # The probe is a side process at the prompt (12.3): no model request.
    if [ -z "$chat" ]; then new_chat "$model_small"; fi
    answer_with=""
    send_and_wait "Reply with the single word ok."
    rows() { sqlite3 "$root/state/bastion.db" "select \"window\", used_percent from limit_sample where agent = 'codex' and account = '$account' and source = 'probe' order by ts_ms"; }
    have_both() { r="$(rows)"; printf '%s\n' "$r" | has "^codex:primary:300|" && printf '%s\n' "$r" | has "^codex:secondary:10080|"; }
    wait_for "a probe sample with both windows" 60 have_both
    # No new percent is asserted: the probe makes no model request (5.9),
    # and a second probe cannot be asked for before PROBE_MIN_INTERVAL.
    first="$(rows | sort -u | tr '\n' ' ')"
    ok "probe: a sample with both windows ($first)"
fi

# ----------------------------------------------------------------- usage

if want usage; then
    if [ "$(sqlite3 "$root/state/bastion.db" "select count(*) from usage_turn")" = 0 ]; then
        new_chat "$model_small"
        answer_with=""
        send_and_wait "Reply with the single word ok."
    fi
    suite_py usage codex "$root" || fail "usage: a row does not hold the total of the agent"
    ok "usage: test 15 on the turns of this run"
fi

echo "--- frames with no rule (raw), the chats of this run:"
for id in $(tool chat list | awk '{print $1}'); do tool chat raw "$id" 2>/dev/null; done | awk '{print $2}' | sort | uniq -c | sort -rn | head -10 || true
echo "CONTRACT SUITE (codex) PASSED: ${passed[*]}"
