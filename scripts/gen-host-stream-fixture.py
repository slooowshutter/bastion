#!/usr/bin/env python3
"""Makes tests/fixtures/app/host-stream.records: frames of the `host` stream
as a client gets them, as records (CONTRACTS.md section 2.3). Card A5 replays
them. With --check it writes nothing and fails when the file is stale."""
import pathlib
import struct
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUT = ROOT / "tests" / "fixtures" / "app" / "host-stream.records"

T1 = "3f8a2b1c-4d5e-4f60-8a7b-9c0d1e2f3a4b"
T2 = "5a6b7c8d-9e0f-4a1b-8c2d-3e4f5a6b7c8d"
T3 = "6b7c8d9e-0f1a-4b2c-9d3e-4f5a6b7c8d9e"

def info(tid, title, state, created, extra=""):
    return f'terminal_id: "{tid}" title: "{title}" folder: "~/code" state: {state} epoch: 1 cols: 100 rows: 30 created_ms: {created} {extra}'

STEPS = [
    # 1. The snapshot: two terminals, sequence number 10.
    f'resume_reset {{ handle: 1 epoch: 4 reason: RESET_REASON_SNAPSHOT_ONLY host {{ seq: 10 snapshot {{ terminals {{ {info(T1, "zsh", "TERMINAL_STATE_RUNNING", 1000)} }} terminals {{ {info(T2, "npm test", "TERMINAL_STATE_RUNNING", 2000)} }} }} }} }}',
    # 2. A third terminal, made before the second one by its time: it sorts in the middle.
    f'host_event {{ handle: 1 seq: 11 terminal_upserted {{ {info(T3, "vim", "TERMINAL_STATE_RUNNING", 1500)} }} }}',
    # 3. The second terminal ends with code 1.
    f'host_event {{ handle: 1 seq: 12 terminal_upserted {{ {info(T2, "npm test", "TERMINAL_STATE_EXITED", 2000, "exit { code: 1 }")} }} }}',
    # 4. The same event again: a duplicate.
    f'host_event {{ handle: 1 seq: 12 terminal_upserted {{ {info(T2, "WRONG", "TERMINAL_STATE_RUNNING", 2000)} }} }}',
    # 5. A message that is not of the host stream.
    'pong { nonce: 5 host_time_ms: 6 }',
    # 6. The first terminal is closed.
    f'host_event {{ handle: 1 seq: 13 terminal_removed {{ terminal_id: "{T1}" }} }}',
    # 7. A new title for the third terminal.
    f'host_event {{ handle: 1 seq: 14 terminal_upserted {{ {info(T3, "vim notes.txt", "TERMINAL_STATE_RUNNING", 1500)} }} }}',
    # 8. Number 15 is missing: a gap. Nothing may change.
    f'host_event {{ handle: 1 seq: 16 terminal_removed {{ terminal_id: "{T3}" }} }}',
]

def main():
    data = b""
    for step in STEPS:
        done = subprocess.run(["protoc", "--encode=bastion.v1.HostMessage", "-I", str(ROOT / "proto"), "bastion/v1/bastion.proto"],
                              input=step.encode(), capture_output=True, check=False)
        if done.returncode != 0:
            sys.exit(f"protoc failed for: {step}\n{done.stderr.decode()}")
        frame = b"\x01" + done.stdout
        data += struct.pack("<I", len(frame)) + frame
    if "--check" in sys.argv:
        if not OUT.exists() or OUT.read_bytes() != data:
            sys.exit("host-stream.records is stale. Run scripts/gen-host-stream-fixture.py")
        print("host-stream.records matches")
        return
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_bytes(data)
    print(f"wrote {OUT} ({len(STEPS)} frames, {len(data)} bytes)")

if __name__ == "__main__":
    main()
