#!/usr/bin/env python3
"""Record `opencode acp` (the Agent Client Protocol: JSON-RPC on stdio, one
message for each line), driven by a scenario of tests/opencode-acp/scenarios.

    record.py --scenario <file.json> --out <folder> [--work <folder>] [--timeout 300]

It is the recorder of tests/codex-stream/record.py: the same scenario format
and the same files. Read its first lines for both.
"""

import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "codex-stream"))

from record import main  # noqa: E402

if __name__ == "__main__":
    sys.exit(main())
