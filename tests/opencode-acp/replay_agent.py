#!/usr/bin/env python3
"""Plays one recorded scenario of tests/fixtures/opencode-acp as if it were
`opencode acp` on stdio. For the tests of the engine: no real agent runs.

    replay_agent.py --fixture <name> [--process N] [--loop] [--die-after N] [--deaf] [flags of the agent...]

It is the player of tests/codex-stream/replay_agent.py; read its first lines
for the rules. Here `--loop` repeats the last recorded `session/prompt`, and
the notification `session/cancel` of a recording is waited for.
"""

import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "codex-stream"))

from replay_agent import main  # noqa: E402

if __name__ == "__main__":
    main(fixtures=os.path.join(HERE, "..", "fixtures", "opencode-acp"), loop_method="session/prompt")
