"""Build a readable prompt library, the Conductor page, and a standalone explorer."""
from pathlib import Path
import json

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / '.context/conductor'
TILLY = ROOT / '.context/tilly'
PAGE = ROOT / '.context/artifacts/conductor-bastion'


def load(name):
    return json.loads((OUT / name).read_text())


def collect():
    result = []
    roles = [
        ('manager', 'Manager', 'Static role verified against the recorded manager role.'),
        ('worker-read', 'Read worker', 'Static role verified against two recorded workers.'),
        ('worker-edit', 'Edit worker', 'Static role from the installed runtime. No live editing run.'),
        ('tilly-first-input', 'First input', 'Observed app input with the home path and identifiers removed.'),
    ]
    for file, name, explanation in roles:
        path = TILLY / (file + '.txt')
        if path.exists():
            result.append(dict(section='Roles', name=name, explanation=explanation,
                               text=path.read_text(), locator='tilly/' + path.name))
    runtime = load('runtime.json')
    for item in runtime['examples']:
        result.append(dict(**item, locator='Runtime bytes ' + ', '.join(map(str, item['offsets']))))
    actions = load('action-prompts.json')
    for item in actions['prompts']:
        src = actions['sources'][item['source']]
        start = {'Commit and push': 663694, 'Local commit': 664346}.get(item['name'], src['start'])
        result.append(dict(**item, locator=f"{src['resource']} · byte {start:,}"))
    return result


def main():
    samples = collect()
    tools = load('tools.json')
    schema = load('schema.json') if (OUT/'schema.json').exists() else {}
    body = ['# Conductor 0.107.0 prompt library',
            'Extracted application instructions and example outputs. Sections distinguish observed role text, '
            'reconstructed snippets, and actions rendered with fixture values such as `demo/search` and `origin/main`. '
            'These excerpts are reference material. Some examples ask an agent to perform remote writes.',
            '[Open the offline searchable version](explorer.html)']
    for i, item in enumerate(samples, 1):
        body.extend([f"## {i}. {item['section']} · {item['name']}", item['explanation'],
                     f"Source · {item['locator']}", '`````text\n' + item['text'] + '\n`````'])
    (OUT/'prompts.md').write_text('\n\n'.join(body)+'\n')
    payload = json.dumps(dict(prompts=samples, tools=tools['tools'], roles=tools['samples'], schema=schema),
                         ensure_ascii=False, separators=(',', ':')).replace('<', '\\u003c')
    if len(payload.encode()) > 1_000_000:
        raise ValueError("Too large for the artifact")
    template = (ROOT/'research/explorer.html').read_text()
    PAGE.mkdir(parents=True, exist_ok=True)
    (PAGE/'data.json').write_text(payload)
    (PAGE/'index.html').write_text(template)
    loader = 'import { artifact } from "conductor";\nconst { data } = await artifact.data();'
    assert template.count(loader) == 1
    offline = template.replace(loader, 'const data = ' + payload + ';')
    appearance = """<style>
    :root{color-scheme:light dark;--foreground:light-dark(#202329,#ebebea);--background:light-dark(#fff,#1c1c1e);
    --border:light-dark(#e1e3e8,#383b40);--muted-foreground:light-dark(#626874,#acb2bd);--font-mono:ui-monospace,monospace}
    body{background:var(--background);font-family:system-ui,sans-serif;color:var(--foreground)}
    </style>"""
    (OUT/'explorer.html').write_text(offline.replace('</head>', appearance+'</head>'))
    print(len(samples), 'prompt entries,', len(tools['tools']), 'tools,', len(schema), 'tables')


if __name__ == '__main__':
    main()
