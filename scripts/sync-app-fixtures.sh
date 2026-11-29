#!/bin/bash
# Copies the recordings that the fixture mode of the app shows from
# tests/fixtures/recordings into the resources of the app. A Swift package
# takes resources only from its own folder. With --check it copies nothing
# and fails when a copy differs.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
from="$root/tests/fixtures/recordings"
to="$root/apple/MacApp/Sources/BastionMacUI/Resources/Fixtures"
status=0
for name in shell vim htop; do
    for ext in bin json; do
        if [ "${1:-}" = "--check" ]; then
            cmp -s "$from/$name.$ext" "$to/$name.$ext" || { echo "stale app fixture: $name.$ext. Run scripts/sync-app-fixtures.sh" >&2; status=1; }
        else
            cp "$from/$name.$ext" "$to/$name.$ext"
        fi
    done
done
exit $status
