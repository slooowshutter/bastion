"""Exercise Conductor's bundled checkpoint script only in a fresh, local scratch repository."""
from hashlib import sha256
from pathlib import Path
from tempfile import TemporaryDirectory
import json
import subprocess

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = Path('/Applications/Conductor.app/Contents/Resources/bin/checkpointer.sh')
EXPECTED = 'b7465b688037c95ec6e565f95337c932fbd1ec6778cd6692abff8e97e36e9432'


def probe():
    if sha256(SCRIPT.read_bytes()).hexdigest() != EXPECTED:
        raise ValueError("The checkpoint script changed. Review before running.")
    scratch = ROOT / '.context/tmp'
    scratch.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(prefix="git-probe-", dir=scratch) as tmp:
        work = Path(tmp).resolve()
        env = dict(HOME=str(work), PATH='/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin',
                   GIT_CONFIG_NOSYSTEM='1', GIT_CONFIG_GLOBAL='/dev/null',
                   GIT_CEILING_DIRECTORIES=str(work.parent), LC_ALL="C")

        def run(*args, expected=0):
            proc = subprocess.run(args, cwd=work, env=env, capture_output=True, text=True, timeout=20)
            if proc.returncode != expected:
                raise RuntimeError((args, proc.returncode, proc.stderr))
            return proc.stdout.strip()

        def git(*args, **kwargs):
            return run('git', *args, **kwargs)

        git('init', '-q', '-b', 'main')
        if Path(git('rev-parse', '--show-toplevel')).resolve() != work:
            raise RuntimeError("Not the isolated fixture")
        git('config', 'user.name', 'Fixture')
        git('config', 'user.email', 'fixture@example.invalid')
        (work / '.gitignore').write_text('ignored\n')
        file = work / 'tracked'
        file.write_text('base\n')
        git('add', '.')
        git('commit', '-qm', 'fixture')
        head = git('rev-parse', 'HEAD')
        file.write_text('staged\n')
        git('add', 'tracked')
        file.write_text('unstaged\n')
        (work / 'new').write_text('new\n')
        (work / 'ignored').write_text('before\n')
        run(SCRIPT, 'save', '--id', 'probe')
        oid = 'refs/conductor-checkpoints/probe'
        result = {
            'save_keeps_head': git('rev-parse', 'HEAD') == head,
            'separate_index_and_worktree': git('show', ':tracked') == 'staged'
                and git('show', oid + ':tracked') == 'unstaged',
            'captures_untracked': git('show', oid + ':new') == 'new',
            'omits_ignored': 'ignored' not in git('ls-tree', '--name-only', oid).splitlines(),
        }
        run(SCRIPT, 'save', '--id', 'probe', expected=1)
        file.write_text('changed\n')
        (work / 'extra').write_text('later\n')
        (work / 'new').unlink()
        (work / 'ignored').write_text('after\n')
        result['delta'] = sorted(run(SCRIPT, 'diff', 'probe', 'current', '--', '--name-only').splitlines())
        git('add', '-A')
        git('commit', '-qm', 'later')
        run(SCRIPT, 'restore', 'probe')
        result.update(
            restore_moves_head=git('rev-parse', 'HEAD') == head,
            restore_index=git('show', ':tracked') == 'staged',
            restore_worktree=file.read_text() == 'unstaged\n',
            restore_untracked=(work / 'new').read_text() == 'new\n' and not (work / 'extra').exists(),
            ignored_left_alone=(work / 'ignored').read_text() == 'after\n',
        )
        changed = file.stat().st_mtime_ns
        run(SCRIPT, 'restore', 'probe')
        result['repeat_preserves_mtime'] = file.stat().st_mtime_ns == changed
        git('add', '-A')
        git('commit', '-qm', 'one side')
        git('switch', '-qc', 'fixture-other', head)
        file.write_text('conflict\n')
        git('commit', '-qam', 'other side')
        git('merge', 'main', expected=1)
        run(SCRIPT, 'save', '--id', 'busy', expected=101)
        result['merge_in_progress'] = 101
        (work / '.git/MERGE_HEAD').unlink()
        run(SCRIPT, 'save', '--id', 'unresolved', expected=102)
        result['unmerged_index'] = 102
        (work / 'nested').mkdir()
        run('/bin/sh', '-c', 'cd nested && exec "$1" save --id ancestor', 'probe', str(SCRIPT), expected=103)
        result['ancestor_repository'] = 103
        if False in result.values() or result['delta'] != ['extra', 'new', 'tracked']:
            raise AssertionError(result)
        return result


if __name__ == '__main__':
    print(json.dumps(probe(), indent=2))
