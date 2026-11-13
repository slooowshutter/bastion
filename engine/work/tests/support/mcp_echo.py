#!/usr/bin/env python3
"""A stdio MCP server for the tests of part 4 (CONTRACTS-4.md 7.4 rule 4).

One JSON-RPC message for each line, both ways. One tool, `echo`, whose
answer is the text `ok` when the variable `TOKEN` of its environment equals
its argument `expect`, and `wrong` else. At its start it prints the value of
`TOKEN` to its stderr (the engine must replace it in `stderr.log`).

Options (for the tests):
  --log <file>      append each line that it reads to <file>
  --env <file>      write its environment as JSON to <file> at its start
  --argv <file>     write its arguments as JSON to <file> at its start
  --delay <s>       wait <s> seconds before each answer to `tools/call`
  --exit-after <n>  end after <n> answers to `tools/call`
  --stderr-bytes <n> print <n> bytes of `x` with no line end to stderr at its start
  --tools <n>       list <n> tools: `echo`, then `t1` … `t<n-1>`
  --start-delay <s> wait <s> seconds before it reads its first line (a slow
                    start, as `npx` at its first run)

No secret is in this file.
"""
import json
import os
import sys
import time


def main():
    args = sys.argv[1:]
    opts = {}
    while args:
        key = args.pop(0)
        if key.startswith("--") and args:
            opts[key[2:]] = args.pop(0)
    if "env" in opts:
        with open(opts["env"], "w") as out:
            json.dump(dict(os.environ), out)
    if "argv" in opts:
        with open(opts["argv"], "w") as out:
            json.dump(sys.argv, out)
    token = os.environ.get("TOKEN", "")
    sys.stderr.write("token is " + token + "\n")
    if "stderr-bytes" in opts:
        sys.stderr.write("x" * int(opts["stderr-bytes"]))
    sys.stderr.flush()
    delay = float(opts.get("delay", "0"))
    exit_after = int(opts.get("exit-after", "0"))
    count = int(opts.get("tools", "1"))
    answered = 0
    time.sleep(float(opts.get("start-delay", "0")))

    def send(message):
        sys.stdout.write(json.dumps(message) + "\n")
        sys.stdout.flush()

    for line in sys.stdin:
        if "log" in opts:
            with open(opts["log"], "a") as log:
                log.write(line)
        try:
            request = json.loads(line)
        except ValueError:
            continue
        method = request.get("method")
        if "id" not in request:
            continue
        rid = request["id"]
        if method == "initialize":
            send({"jsonrpc": "2.0", "id": rid, "result": {
                "protocolVersion": "2025-06-18",
                "capabilities": {"tools": {"listChanged": True}},
                "serverInfo": {"name": "echo", "version": "1"}}})
        elif method == "tools/list":
            tools = [{"name": "echo", "description": "Answers ok when it got the token.",
                      "inputSchema": {"type": "object", "properties": {"expect": {"type": "string"}}},
                      "annotations": {"readOnlyHint": False}}]
            for n in range(1, count):
                tools.append({"name": "t%d" % n, "description": "Tool %d." % n,
                              "inputSchema": {"type": "object", "properties": {}}})
            send({"jsonrpc": "2.0", "id": rid, "result": {"tools": tools}})
        elif method == "tools/call":
            if delay:
                time.sleep(delay)
            params = request.get("params", {})
            expect = params.get("arguments", {}).get("expect", "")
            text = "ok" if token and expect == token else "wrong"
            send({"jsonrpc": "2.0", "id": rid, "result": {
                "content": [{"type": "text", "text": text}], "isError": False}})
            answered += 1
            if exit_after and answered >= exit_after:
                return
        elif method == "ping":
            send({"jsonrpc": "2.0", "id": rid, "result": {}})
        else:
            send({"jsonrpc": "2.0", "id": rid, "error": {"code": -32601, "message": "method not found"}})


if __name__ == "__main__":
    main()
