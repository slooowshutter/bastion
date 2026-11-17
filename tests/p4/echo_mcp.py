#!/usr/bin/env python3
"""An outside MCP server for card E418 (CONTRACTS-4.md sections 5, 6, 20).

The server `echo` has one tool, `say`, whose answer is the text of its
argument `text`. Its own annotations say `readOnlyHint` false, so a test
sees that the hub offers it with no `annotations` member: only a tool that
only reads says `readOnlyHint` true (5.2, W2; card E417), and Codex asks
before this one.
It needs no login and holds no secret.

Over stdio by default: one JSON-RPC message for each line, both ways.
Over Streamable HTTP with `--http <port file>`: it listens on 127.0.0.1 on
a free port, writes the port to <port file>, and answers each POST with
one JSON message (202 for a notification).

Options:
  --log <file>         append each message that it gets to <file>, one line each
  --http <port file>   serve HTTP on loopback in place of stdio
  --read-only yes      `say` says `readOnlyHint` true: the hub gives it the hint,
                       and Codex runs it with no question of its own (the
                       Codex suite, tests/chat/contract-suite-codex.sh)
"""
import http.server
import json
import os
import sys

TOOL = {
    "name": "say",
    "description": "Says the text back.",
    "inputSchema": {
        "type": "object",
        "properties": {"text": {"type": "string"}},
        "required": ["text"],
    },
    "annotations": {"readOnlyHint": False},
}


def options():
    args = sys.argv[1:]
    opts = {}
    while args:
        key = args.pop(0)
        if not key.startswith("--") or not args:
            sys.exit("usage: echo_mcp.py [--log <file>] [--http <port file>] [--read-only yes]")
        opts[key[2:]] = args.pop(0)
    return opts


def log_line(opts, text):
    if "log" in opts:
        with open(opts["log"], "a") as log:
            log.write(text.rstrip("\n") + "\n")


def answer(request):
    """The answer to one message, or None for a notification."""
    if not isinstance(request, dict) or "id" not in request:
        return None
    rid = request["id"]
    method = request.get("method")
    if method == "initialize":
        result = {
            "protocolVersion": "2025-06-18",
            "capabilities": {"tools": {}},
            "serverInfo": {"name": "echo", "version": "1"},
        }
    elif method == "tools/list":
        tool = dict(TOOL, annotations={"readOnlyHint": OPTS.get("read-only") == "yes"})
        result = {"tools": [tool]}
    elif method == "tools/call":
        params = request.get("params") or {}
        if params.get("name") != "say":
            return {"jsonrpc": "2.0", "id": rid, "error": {"code": -32602, "message": "unknown tool"}}
        text = str((params.get("arguments") or {}).get("text", ""))
        result = {"content": [{"type": "text", "text": text}], "isError": False}
    elif method == "ping":
        result = {}
    else:
        return {"jsonrpc": "2.0", "id": rid, "error": {"code": -32601, "message": "method not found"}}
    return {"jsonrpc": "2.0", "id": rid, "result": result}


def serve_stdio(opts):
    for line in sys.stdin:
        log_line(opts, line)
        try:
            request = json.loads(line)
        except ValueError:
            continue
        reply = answer(request)
        if reply is not None:
            sys.stdout.write(json.dumps(reply) + "\n")
            sys.stdout.flush()


def serve_http(opts):
    class Handler(http.server.BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def send(self, status, body=b"", kind=None):
            self.send_response(status)
            if kind:
                self.send_header("Content-Type", kind)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def do_POST(self):
            length = int(self.headers.get("Content-Length") or 0)
            body = self.rfile.read(length).decode("utf-8", "replace")
            log_line(opts, body)
            try:
                request = json.loads(body)
            except ValueError:
                self.send(400)
                return
            reply = answer(request)
            if reply is None:
                self.send(202)
            else:
                self.send(200, json.dumps(reply).encode(), "application/json")

        def do_GET(self):
            self.send(405)

        def do_DELETE(self):
            self.send(200)

        def log_message(self, *args):
            pass

    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    port_file = opts["http"]
    with open(port_file + ".new", "w") as out:
        out.write(str(server.server_address[1]))
    os.replace(port_file + ".new", port_file)
    server.serve_forever()


OPTS = {}


def main():
    opts = options()
    OPTS.update(opts)
    if "http" in opts:
        serve_http(opts)
    else:
        serve_stdio(opts)


if __name__ == "__main__":
    main()
