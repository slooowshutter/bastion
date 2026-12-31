"""Extract additional local instruction fragments and locate runtime evidence.

All inputs are shipped constants in the pinned Conductor 0.107.0 runtime.
Synthetic path substitutions and grouped fragments are labelled in the output.
"""
from hashlib import sha256
import json
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / '.context/conductor'
BINARY = Path('/Applications/Conductor.app/Contents/Resources/bin/.internal/conductor-runtime')
EXPECTED = 'ca83abe6f8557caaafaab704a483ce95551003bcc86ff0603749c61bbfa0f25a'


def main():
    data = BINARY.read_bytes()
    if sha256(data).hexdigest() != EXPECTED:
        raise ValueError('Unexpected version. Review the byte offsets.')
    fragments = {}
    examples = []

    def text(pos):
        s = re.match(rb'[\t\r\n -~]+', data[pos:pos+1024])[0].decode()
        # This readable span has one printable byte belonging to the next field.
        if pos == 130298016:
            assert s.endswith(':L')
            s = s[:-1]
        fragments[pos] = s
        return s

    def example(name, section, parts, explanation='Shipped literal. Activation can depend on configuration.'):
        examples.append(dict(section=section, name=name, explanation=explanation,
                             offsets=[n for n in parts if isinstance(n, int)],
                             text=''.join(text(n) if isinstance(n, int) else n for n in parts)))

    path = '/example/workspaces/web/alpha'
    example('Worktree introduction', 'Runtime', [
        130265196, 130709712, path, 130709856, 130709988, 130265244, 130077324, '\n',
        130589140, '/example/workspaces', 130589184, 130264968, 'origin/main', 130265020,
        'origin/main', 130265076, 'main`). ', 130077572, 130265140, 130265412, 130077076,
        130785032, path, 130785292, 130265712
    ], 'Reconstruction from separate literals. Example paths, main, punctuation and joins supplied here.')
    example('Multiple checkouts', 'Runtime', [130298016, '\n[checkout list]\n', 130298168,
        '\n', 130298252, '\n', 130298408, '\n', 130077768, '\n', 130298644, '\n', 130298744],
        'Grouped runtime instructions with an example insertion point. Other shared instructions omitted.')
    example('Plain folder', 'Runtime', [130298484])
    example('File attachments', 'Runtime', [130749772, '- [file path]', 130265712],
            'Attachment wrapper with an example path slot.')
    example('Artifact introduction', 'Runtime', [130864380, '[skill path]\n\n', 130864648, '\n[templates]'],
            'Two shipped fragments with synthetic placeholders for the skill and list.')
    example('Workspace browser', 'Runtime', [129977464])
    example('Simulator', 'Runtime', [129977776])
    example('Worker model choice', 'Manager context', [130085420])
    example('Guideline priority', 'Manager context', [130086392])
    example('Limited chat', 'Manager context', [130086276])
    example('New owner', 'Manager context', [130728868, '[manager]', 130728948],
            'A handoff signal with a sample name slot.')
    example('Released worker', 'Manager context', [130086756])

    landmarks = {}
    for token in """ClaudeAgentRunner CodexAgentRunner AcpAgentRunner @cursor/sdk
        session/new session/load session/set_config_option session/prompt session/cancel session/update
        thread/start thread/resume turn/start turn/interrupt turn/steer --resume-session-at
        workspaces.createWorkspace workspaces.readWorktreeCommands workspaces.reduceWorkspaceNotifications
        workspaces.requestWorkspaceArchive workspaces.readArchiveScripts workspaces.reduceWorkspaceArchiveNotifications
        workspaces.planArchivedStorageSweep workspaces.requestWorkspaceRestore workspaces.reduceWorkspaceRestoreNotifications
        workspaceNaming.readNamingPlan sessionPendingMessages.claimSessionDeliveries
        sessionPendingMessages.settleSessionDeliveries sessionEvents.appendSessionEvents
        sendSessionMessage readEnrichmentAndCommentBodies workspacePullRequests.applyPullRequestWrite
        pullRequests.applySnapshots refs/conductor-archive-heads .artifact.json""".split():
        matches = [m.start() for m in re.finditer(re.escape(token.encode()), data) if m.start() >= 129000000]
        if matches:
            landmarks[token] = matches
    result = dict(version='0.107.0', binary=BINARY.name, sha256=EXPECTED, landmarks=landmarks,
                  fragments=fragments, examples=examples)
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT/'runtime.json').write_text(json.dumps(result, ensure_ascii=False, indent=2) + '\n')
    print(len(landmarks), 'runtime landmarks,', len(fragments), 'fragments,', len(examples), 'examples')


if __name__ == '__main__':
    main()
