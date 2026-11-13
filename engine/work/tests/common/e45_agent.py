#!/usr/bin/env python3
# The fake agent of the tests of card E45 (tests/e45_archive.rs). It speaks
# the stream of `claude` as far as the engine needs it. The folder of the
# test steers it: with the file `hold` there a turn stays open until the
# interrupt line; with `slow` the process takes half a second to end after
# its input closed. It writes what it saw to `starts.jsonl`, `prompts.jsonl`,
# `controls.jsonl` and `ends.jsonl` there.
#
# One file for every test, and not a new script for each: this Mac checks a
# new program the first time it runs, for up to a minute while builds run.
import json, os, sys, time, uuid
def emit(frame):
    sys.stdout.write(json.dumps(frame) + "\n")
    sys.stdout.flush()
def log(name, entry):
    with open(os.path.join(top, name), "a") as out:
        out.write(json.dumps(entry) + "\n")
def there(name):
    return os.path.exists(os.path.join(top, name))
argv = sys.argv[1:]
if "-p" in argv:
    # The limit probe: one line in, one result out.
    sys.stdin.readline()
    emit({"type": "result", "subtype": "success", "result": ""})
    sys.exit(0)
# The agent starts in the worktree, <top>/root/w/<workspace_id>.
top = os.path.dirname(os.path.dirname(os.path.dirname(os.getcwd())))
resume = argv[argv.index("--resume") + 1] if "--resume" in argv else ""
session = resume or str(uuid.uuid4())
log("starts.jsonl", {"resume": resume, "cwd": os.getcwd()})
turns = 0
held = False
usage = {"script": {"inputTokens": 1, "outputTokens": 1, "cacheReadInputTokens": 0, "cacheCreationInputTokens": 0, "costUSD": 0.0, "contextWindow": 1000}}
for line in sys.stdin:
    got = json.loads(line)
    if got.get("type") == "control_request":
        subtype = got["request"]["subtype"]
        log("controls.jsonl", {"subtype": subtype, "held": held})
        emit({"type": "control_response", "response": {"subtype": "success", "request_id": got["request_id"]}})
        if subtype == "interrupt" and held:
            held = False
            emit({"type": "result", "subtype": "error_during_execution", "is_error": True, "duration_ms": 5, "num_turns": 1, "modelUsage": usage})
    elif got.get("type") == "user":
        turns += 1
        texts = [block["text"] for block in got["message"]["content"] if block.get("type") == "text"]
        log("prompts.jsonl", {"text": texts, "resume": resume})
        emit({"type": "system", "subtype": "init", "session_id": session, "claude_code_version": "0.0.1", "model": "script"})
        emit({"type": "assistant", "uuid": str(uuid.uuid4()), "message": {"id": "msg_%d_%d" % (os.getpid(), turns), "model": "script", "content": [{"type": "text", "text": "working"}], "usage": {"input_tokens": 1, "output_tokens": 1}}})
        if there("hold"):
            held = True
        else:
            emit({"type": "result", "subtype": "success", "is_error": False, "duration_ms": 5, "num_turns": 1, "modelUsage": usage})
if there("slow"):
    time.sleep(0.5)
log("ends.jsonl", {"turns": turns})
