"""Index shipped MCP descriptions and top-level keys, with optional local metadata.

Run extract.py first. Optional snapshots are inert dictionaries of tool descriptions.
No chat, file content, or credential rows are queried. Python 3.9+ and Node 18+.
"""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import re
import sqlite3
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from extract import renderer, registry

R = Path('/Applications/Conductor.app/Contents/Resources')
OUT = ROOT / '.context/conductor'
ROLES = ROOT / '.context/tilly'
EXTRAS = {
    'GetDiffComments': 'file?',
    'GetRepositorySettings': '',
    'GetTerminalOutput': 'maxLines? source?',
    'GetWorkspaceDiff': 'file? stat?',
    'UpdateRepositorySettings': 'actions? archiveScript? removeActionIds? runMode? setupScript?',
    'DiffComment': 'comments',
}


def save(name, obj):
    (OUT / name).write_text(json.dumps(obj, indent=2, ensure_ascii=False) + '\n')


def load(path):
    return json.loads(path.read_text()) if path.exists() else {}


def keys(js, index, schema):
    # Parse the small, pinned subset of the schema language in the registry.
    start = js.rindex(schema + '=jh(()=>', 0, index) + len(schema + '=jh(()=>')
    if js.startswith('Fh(G(),Nh())', start):
        return []
    assert js.startswith('Ph({', start), schema
    fields = []
    begin = start + 4
    quote, level, escape = None, 0, False
    for pos in range(begin, begin + 8000):
        c = js[pos]
        if quote:
            if escape:
                escape = False
            elif c == '\\':
                escape = True
            elif c == quote:
                quote = None
        elif c in ('"', "'", chr(96)):
            quote = c
        elif c in ',}' and level == 0:
            name, expression = js[begin:pos].split(':', 1)
            assert re.fullmatch(r'\w+', name), name
            fields.append(name + ('?' if '.optional()' in expression else ''))
            if c == '}':
                return fields
            begin = pos + 1
        elif c in '({[':
            level += 1
        elif c in ')}]':
            level -= 1
    raise ValueError(schema)


def catalog():
    filename, js = renderer(R / 'app.asar')
    digest = sha256(js.encode()).hexdigest()
    if digest != '02297e64bc62ac229bcb29e96e618f47157860f05c350683f8769230e1437eba':
        raise ValueError('Unexpected renderer. Review the new string builders first.')
    # Use only the description constants and two tiny formatters from the
    # reviewed renderer. Never initialize the UI, registry, schema or RPC.
    constants = [js[js.index(left):js.index(right, js.index(left))] for left, right in [
        ('var oE=`Acts on the Browser', ',hRt={'),
        ('var cE=`Generate new UUIDs', ',JRt=jh('),
        ('var gE=`It acts on your own', ',fzt={'),
        ('var vE=`It fails while Conductor', 'var xzt={'),
        ("var xBt={P0:", ",SBt=/"),
        ("var{P0:IBt", ",zBt={"),
    ]]
    expressions, records = [], {}
    for method, name in registry(js).items():
        i = js.index('toolName:`' + name + '`')
        fields = js[i:js.index(',inputSchema:', i)].split('description:', 1)[1]
        symbol = js[i:].split('inputSchema:', 1)[1].split(',', 1)[0]
        expressions.append(json.dumps(name) + ':{description:' + fields + '}')
        records[name] = dict(method=method, keys=keys(js, i, symbol), rendererCharacter=i)
    program = ';'.join(constants) + ';({' + ','.join(expressions) + '})'
    vm = """const vm = require('node:vm')
const src = require('node:fs').readFileSync(0,'utf8')
const result = vm.runInNewContext(src, Object.create(null),
    {timeout:1000,contextCodeGeneration:{strings:false,wasm:false}})
process.stdout.write(JSON.stringify(result))"""
    raw = subprocess.run(['node', '-e', vm], input=program, text=True, check=True,
                         stdout=subprocess.PIPE, timeout=8)
    for name, text in json.loads(raw.stdout).items():
        records[name].update(text)
    snapshots = {'ordinary': load(OUT/'ordinary-tools.json'),
                 'manager': load(ROLES/'manager-tools.json'), 'worker': load(ROLES/'worker-tools.json')}
    for role, descriptions in snapshots.items():
        for name, body in descriptions.items():
            if name not in records:
                records[name] = dict(method=None, description=body, keys=EXTRAS[name].split())
            item = records[name]
            proposed = item.get('conductorDescription', item['description']) if role == 'manager' else item['description']
            item.setdefault('observed', []).append(role)
            if proposed != body and not (body.endswith('…') and proposed.startswith(body[:-1])):
                item.setdefault('differences', {})[role] = body
    print(len(records), 'tools,', sum('differences' in rec for rec in records.values()),
          'with wording differences beyond truncation')
    save('tools.json', dict(renderer=filename, sha256=digest,
         samples=[role for role, sample in snapshots.items() if sample], tools=records))


def metadata():
    path = Path.home() / 'Library/Application Support/com.conductor.app/conductor.db'
    db = sqlite3.connect(path.as_uri() + '?mode=ro', uri=True)
    tables = ('repos projects project_repositories workspaces workspace_checkouts workspace_links '
              'workspace_pull_requests pull_requests commit_checks review_comments sessions session_state '
              'session_events session_messages_inbox session_message_inbox_state session_transcript_state '
              'session_transcript_messages attachments assets workspace_temporary_resources '
              'local_conductors local_conductor_worker_loadouts local_conductor_worker_loadout_models '
              'local_conductor_message_workers local_conductor_decisions local_conductor_decision_options '
              'local_conductor_decision_workers local_conductor_signals').split()
    result = {}
    try:
        db.execute('PRAGMA query_only=ON')
        for table in tables:
            columns = db.execute('SELECT name,type,pk FROM pragma_table_info(?)', (table,)).fetchall()
            if not columns:
                raise ValueError(table)
            unique = [row[0] for row in db.execute('SELECT name FROM pragma_index_list(?) WHERE "unique"=1', (table,))]
            result[table] = dict(columns={n: t for n, t, _ in columns},
                                 primaryKey=[n for n, _, p in sorted(columns,key=lambda r:r[2]) if p],
                                 unique=[[n for n, in db.execute('SELECT name FROM pragma_index_info(?)', (idx,))]
                                         for idx in unique])
    finally:
        db.close()
    print(len(result), 'table definitions, no data rows')
    save('schema.json', result)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--schema', action='store_true', help='Read selected SQLite schema metadata')
    args = parser.parse_args()
    OUT.mkdir(parents=True, exist_ok=True)
    catalog()
    if args.schema:
        metadata()
