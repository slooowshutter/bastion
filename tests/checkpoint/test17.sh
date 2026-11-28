#!/bin/bash
# Test 17 of ARCHITECTURE.md section 16, by hand: a checkpoint of a
# repository of 50,000 files under 300 ms, and its restore. It takes about a
# minute to make the files. Run it on a quiet Mac: it measures time.
set -euo pipefail
cd "$(dirname "$0")/../../engine"
uptime
cargo test --release -q -p bastion-work --test lead_test17 -- --ignored --nocapture
