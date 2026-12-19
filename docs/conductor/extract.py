"""Recover the local Conductor 0.107.0 role text and control-tool names.

The default run reads only the app bundle. With --live NAME it also reads
Conductor's local MCP tool metadata for the named manager and a worker.
Neither mode starts agents, executes bundled code, or reads chat messages.
"""
import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import re
import sqlite3
import struct


def renderer(path):
    """Read just the main frontend chunk from Electron's ASAR archive."""
    with path.open("rb") as archive:
        _, header_length, _, json_length = struct.unpack("<4I", archive.read(16))
        files = json.loads(archive.read(json_length))["files"]
        assets = files["frontend"]["files"]["assets"]["files"]
        (name,) = [k for k in assets if k.startswith("renderApp-") and k.endswith(".js")]
        entry = assets[name]
        archive.seek(8 + header_length + int(entry["offset"]))
        return name, archive.read(entry["size"]).decode()


def registry(js):
    # This version emits a literal union of method keys, followed by definitions.
    start = js.index("Mh(`whoami`)")
    chunk = js[start:js.index(".options.map(e=>e.value)", js.index("toolName:`CopyArtifacts`", start))]
    keys = re.findall(r'Mh\(`([\w.]+)`\)', chunk.split("]))", 1)[0])
    found = dict(re.findall(
        r'([\w.]+)["`]:(?:\w+\()?\{(?:shape:`\w+`,)?toolName:`(\w+)`', chunk
    ))
    if 'whoami:BBt({toolName:`WhoAmI`' in chunk:
        found["whoami"] = "WhoAmI"
    if set(found) != set(keys) or len(found) != 67:
        raise ValueError("Unexpected control-tool registry, check the renderer structure")
    return {key: found[key] for key in keys}


def roles(binary):
    # Parse literal strings only. Both the JS text and a constant pool are present.
    start = binary.index(b'var xk = "If a Conductor tool')
    end = binary.index(b'\n});', start)
    block = binary[start:end].decode()

    def literals(source):
        return [json.loads(s) for s in re.findall(r'"(?:[^"\\]|\\.)*"', source)]

    common = {key: json.loads(value) for key, value in
              re.findall(r'^var (\w+) = (".*");$', block, re.M)}
    tail = [common["xk"], common["Ja"]]
    main, workers = block.split('pme = [', 1)[1].split('  Sme = [', 1)
    intro, *sections = main.split('Vr(')
    manager = [*literals(intro)]
    for part in sections:
        title, *lines = literals(part.split('])', 1)[0])
        manager.append('\n'.join(["## " + title, *lines]))
    edit, read = workers.split('_me = [', 1)
    *steps, followup = literals(edit)
    result = {
        "manager": "\n\n".join([*manager, *tail]),
        "worker-read": "\n\n".join([common["xH"], *literals(read), common["CH"], *tail]),
        "worker-edit": "\n\n".join([common["xH"], "\n".join(steps), followup, common["CH"], *tail]),
    }
    lengths = tuple(len(role) for role in result.values())
    if (len(manager), len(steps), lengths) != (10, 4, (5695, 1316, 2015)):
        raise ValueError("Unexpected prompt structure")
    # Cross-check every instruction line against the separate constant pool.
    constant_pool = binary[:start]
    for prompt in result.values():
        for line in prompt.splitlines():
            if line and line.removeprefix("## ").encode() not in constant_pool:
                raise ValueError("Unconfirmed instruction line")
    return result


def live_tools(name):
    """Only inspect the built-in MCP server. A stopped session may have no live catalog."""
    path = Path.home() / "Library/Application Support/com.conductor.app/conductor.db"
    db = sqlite3.connect(path.as_uri() + "?mode=ro", uri=True)
    try:
        db.execute("PRAGMA query_only=ON")
        matches = db.execute(
            "SELECT id, session_id FROM local_conductors WHERE name=?", (name,)
        ).fetchall()
        if len(matches) != 1:
            raise ValueError(f"Expected a unique Conductor name, found {len(matches)}")
        cid, sid = matches[0]
        query = """
            SELECT CASE WHEN s.id=? THEN 'manager' ELSE 'worker' END AS role,
                   json_extract(st.live_state, '$.mcpServers') AS servers
            FROM sessions s JOIN session_state st ON st.session_id=s.id
            WHERE (s.id=? OR s.conductor_id=?) AND json_valid(st.live_state)
            ORDER BY s.created_at DESC
        """
        catalogs = {}
        for role, servers in db.execute(query, (sid, sid, cid)):
            if not servers or role in catalogs:
                continue
            for server in json.loads(servers):
                if server.get("name") == "conductor_app" and server.get("tools"):
                    catalogs[role] = {t["name"]: t["description"] for t in server["tools"]}
                    break
            if len(catalogs) == 2:
                break
        if len(catalogs) != 2:
            raise ValueError("Need live MCP metadata for the manager and a worker")
        return catalogs
    finally:
        db.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=Path, default=Path("/Applications/Conductor.app"))
    parser.add_argument("--out", type=Path, default=Path(".context/tilly"))
    parser.add_argument("--live", metavar="NAME", help="Also compare live MCP catalogs read-only")
    args = parser.parse_args()
    bundle = args.app / "Contents"
    with (bundle / "Info.plist").open("rb") as f:
        version = plistlib.load(f)["CFBundleShortVersionString"]
    if version != "0.107.0":
        parser.error(f"Found {version}. This parser targets 0.107.0 and its bundled symbols.")
    resources = bundle / "Resources"
    runtime = (resources / "bin/.internal/conductor-runtime").read_bytes()
    prompts = roles(runtime)
    name, js = renderer(resources / "app.asar")
    tools = registry(js)
    args.out.mkdir(parents=True, exist_ok=True)
    for role, content in prompts.items():
        (args.out / f"{role}.txt").write_text(content, encoding="utf-8")
    (args.out / "tools.json").write_text(json.dumps(tools, indent=2) + "\n", encoding="utf-8")
    print(f"Conductor {version} • {name} • {len(tools)} registered tools")
    for role, content in prompts.items():
        print(f"{role:12} {len(content):5} chars  SHA256 {hashlib.sha256(content.encode()).hexdigest()}")
    if args.live:
        catalogs = live_tools(args.live)
        for role, catalog in catalogs.items():
            (args.out / f"{role}-tools.json").write_text(
                json.dumps(catalog, indent=2, ensure_ascii=False) + "\n", encoding="utf-8"
            )
            print(f"{role}: {len(catalog)} tools")
        m, w = (set(catalogs[k]) for k in ("manager", "worker"))
        print("Shared:", len(m & w))
        print("Manager only:", ", ".join(sorted(m - w)))
        print("Worker only:", ", ".join(sorted(w - m)))


if __name__ == "__main__":
    main()
