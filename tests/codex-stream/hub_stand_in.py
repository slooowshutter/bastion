#!/usr/bin/env python3
"""A stand-in for `pitwall mcp --chat <id>` in a recording: a stdio MCP
server named `pitwall` with the one tool `workspace_info`, with the replies
of the hub (CONTRACTS-3.md section 16.2) and a fixed text. No engine runs.
It shows what an agent does with the entry of the hub: the item that it
prints for the call, the name that it gives the tool, and if it asks first.

    hub_stand_in.py [--chat <id>] [--read-only]

--read-only gives the tool `"annotations":{"readOnlyHint":true}` in tools/list.
"""

import json
import sys

VERSIONS = ("2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05")
TEXT = "\n".join([
    "project: demo",
    "host: recorder",
    "folder: (the folder of the recording)",
    "branch: quince-branch, made from origin/main",
    "attachments: .context/attachments/",
])
TOOL = {"name": "workspace_info",
        "description": "Where this chat works: the project, the branch and its base, the port block, "
                       "the shared folders and the host.",
        "inputSchema": {"type": "object", "properties": {}}}


def reply(message):
    method, params = message.get("method"), message.get("params") or {}
    if "id" not in message:
        return None
    if method == "initialize":
        asked = params.get("protocolVersion")
        version = asked if asked in VERSIONS else "2025-06-18"
        result = {"protocolVersion": version, "capabilities": {"tools": {}},
                  "serverInfo": {"name": "pitwall", "version": "recording"}}
    elif method == "ping":
        result = {}
    elif method == "tools/list":
        tool = dict(TOOL, annotations={"readOnlyHint": True}) if "--read-only" in sys.argv[1:] else TOOL
        result = {"tools": [tool]}
    elif method == "tools/call" and params.get("name") == "workspace_info":
        result = {"content": [{"type": "text", "text": TEXT}], "isError": False}
    elif method == "tools/call":
        return {"jsonrpc": "2.0", "id": message["id"],
                "error": {"code": -32602, "message": "unknown tool %s" % params.get("name", "")}}
    else:
        return {"jsonrpc": "2.0", "id": message["id"], "error": {"code": -32601, "message": "method not found"}}
    return {"jsonrpc": "2.0", "id": message["id"], "result": result}


def main():
    for line in sys.stdin:
        try:
            message = json.loads(line)
        except ValueError:
            answer = {"jsonrpc": "2.0", "id": None, "error": {"code": -32700, "message": "parse error"}}
        else:
            answer = reply(message) if isinstance(message, dict) else None
        if answer is not None:
            sys.stdout.write(json.dumps(answer) + "\n")
            sys.stdout.flush()


if __name__ == "__main__":
    main()
