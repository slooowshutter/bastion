#!/usr/bin/env python3
"""The tests of tests/codex-stream/test_replay.py, for the recordings of
`opencode acp`. No real agent runs. Run with:

    python3 -m unittest discover -s tests/opencode-acp -p 'test_*.py'
"""

import importlib.util
import os
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SPEC = importlib.util.spec_from_file_location(
    "codex_test_replay", os.path.join(HERE, "..", "codex-stream", "test_replay.py"))
codex = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(codex)


class AcpReplayCase(codex.ReplayCase):
    agent = os.path.join(HERE, "replay_agent.py")
    folder = os.path.join(HERE, "..", "fixtures", "opencode-acp")
    scenarios = os.path.join(HERE, "scenarios")
    turn = "session/prompt"


if __name__ == "__main__":
    unittest.main()
