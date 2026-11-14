#!/usr/bin/env python3
"""A stdio MCP server for the tests of card E406. No secret.

Command line arguments (all optional):
  --log PATH             every line read on stdin is written to PATH, flushed at once
  --tools N              the number of tools (default 3)
  --page-size K          tools on each page of tools/list (default: all on one page)
  --request-on-call M    on each tools/call, send first the request M (id "s-1") to the
                         client, and answer the call only after the client answered it
  --list-changed-on-call on each tools/call, send notifications/tools/list_changed before
                         the answer

The arguments of a tools/call set its answer:
  "text": S              the answer is a text block S (default "ok")
  "delay_ms": D          the answer comes after D ms; other lines are served meanwhile
  "answer_bytes": B      the answer line is exactly B bytes, without its line end
  "error": {code, msg}   the answer is this JSON-RPC error
  "exit": true           the process ends at once, with no answer

Tool i: i = 0 is "echo" (readOnlyHint true), i = 1 is "tool-1" (readOnlyHint false),
any other is "tool-<i>" with no annotations. The cursor of the page that starts at
offset o is "page-<o>".
"""

import json
import os
import sys
import threading

out_lock = threading.Lock()


def send(message):
    line = message if isinstance(message, str) else json.dumps(message, separators=(",", ":"))
    with out_lock:
        sys.stdout.write(line + "\n")
        sys.stdout.flush()


def tool(i):
    if i == 0:
        return {
            "name": "echo",
            "description": "Echo the text.",
            "inputSchema": {"type": "object", "properties": {"text": {"type": "string"}}},
            "annotations": {"readOnlyHint": True},
        }
    entry = {"name": "tool-%d" % i, "description": "Tool %d." % i, "inputSchema": {"type": "object"}}
    if i == 1:
        entry["annotations"] = {"readOnlyHint": False}
    return entry


def call_answer(request_id, arguments):
    if "error" in arguments:
        return {"jsonrpc": "2.0", "id": request_id, "error": arguments["error"]}
    if "answer_bytes" in arguments:
        size = int(arguments["answer_bytes"])
        head = '{"jsonrpc":"2.0","id":%s,"result":{"content":[{"type":"text","text":"' % json.dumps(request_id)
        tail = '"}],"isError":false}}'
        return head + "x" * (size - len(head) - len(tail)) + tail
    text = arguments.get("text", "ok")
    return {
        "jsonrpc": "2.0",
        "id": request_id,
        "result": {"content": [{"type": "text", "text": text}], "isError": False},
    }


def main():
    args = sys.argv[1:]
    options = {"--log": None, "--tools": "3", "--page-size": None, "--request-on-call": None}
    list_changed_on_call = False
    i = 0
    while i < len(args):
        if args[i] == "--list-changed-on-call":
            list_changed_on_call = True
            i += 1
        elif args[i] in options and i + 1 < len(args):
            options[args[i]] = args[i + 1]
            i += 2
        else:
            sys.stderr.write("fake_mcp_server: unknown argument %s\n" % args[i])
            sys.exit(2)

    tools = [tool(n) for n in range(int(options["--tools"]))]
    page_size = int(options["--page-size"]) if options["--page-size"] else max(len(tools), 1)
    log = open(options["--log"], "a") if options["--log"] else None
    held = []  # answers that wait for the client's answer to "s-1"

    for raw in sys.stdin:
        line = raw.rstrip("\n")
        if log:
            log.write(line + "\n")
            log.flush()
        try:
            message = json.loads(line)
        except ValueError:
            continue
        method = message.get("method")
        request_id = message.get("id")

        if method is None:
            # An answer of the client to a request of this server.
            if request_id == "s-1":
                for answer in held:
                    send(answer)
                held.clear()
            continue
        if method == "initialize":
            send({
                "jsonrpc": "2.0",
                "id": request_id,
                "result": {
                    "protocolVersion": "2025-06-18",
                    "capabilities": {"tools": {"listChanged": True}},
                    "serverInfo": {"name": "fake", "version": "1"},
                },
            })
        elif method == "tools/list":
            cursor = (message.get("params") or {}).get("cursor")
            offset = int(cursor[len("page-"):]) if cursor else 0
            result = {"tools": tools[offset:offset + page_size]}
            if offset + page_size < len(tools):
                result["nextCursor"] = "page-%d" % (offset + page_size)
            send({"jsonrpc": "2.0", "id": request_id, "result": result})
        elif method == "tools/call":
            arguments = (message.get("params") or {}).get("arguments") or {}
            if arguments.get("exit"):
                os._exit(0)
            answer = call_answer(request_id, arguments)
            if list_changed_on_call:
                send({"jsonrpc": "2.0", "method": "notifications/tools/list_changed"})
            delay = int(arguments.get("delay_ms", 0))
            if options["--request-on-call"]:
                held.append(answer)
                send({"jsonrpc": "2.0", "id": "s-1", "method": options["--request-on-call"], "params": {}})
            elif delay > 0:
                timer = threading.Timer(delay / 1000.0, send, args=(answer,))
                timer.daemon = True
                timer.start()
            else:
                send(answer)
        elif request_id is not None:
            send({"jsonrpc": "2.0", "id": request_id, "error": {"code": -32601, "message": "Method not found"}})


if __name__ == "__main__":
    main()
