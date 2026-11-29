#!/usr/bin/env python3
"""Makes the golden frames of CONTRACTS.md section 2.5.

Reads tests/fixtures/frames/src/*.textproto, encodes each with protoc, and
writes tests/fixtures/frames/<name>.bin plus manifest.json. With --check it
writes nothing and fails when a file on disk differs.

protoc is the reference encoder: it is neither the Rust codec nor the Swift
codec, so a golden frame cannot carry a bug of one of them.
"""
import hashlib
import json
import pathlib
import struct
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
FRAMES = ROOT / "tests" / "fixtures" / "frames"
PROTO = "bastion/v1/bastion.proto"

# name, flags, stream, epoch, offset, payload
TERMINAL = [
    ("term_output", 0x00, 7, 3, 44_000_000, b"\x1b[1;32mok\x1b[0m\r\n$ "),
    ("term_output_max", 0x00, 65535, 0xFFFFFFFF, 0xFFFFFFFFFFFF0000, bytes((i * 7) % 251 for i in range(65_520))),
    ("term_input", 0x01, 7, 3, 0, b"ls -la\r"),
    ("term_snapshot", 0x02, 7, 3, 65_520, b"\x1b[H\x1b[2Jhello"),
    ("term_unknown_flag", 0x84, 7, 3, 1, b"x"),
]

# Values that `bastion frames --json` must show, as JSON pointers (card E12).
EXPECT = {
    "client_hello": {"/message/hello/deviceId": "0b9f1c5e-6a1d-4c58-9d0e-2f6f3a7b8c91", "/message/hello/resume/1/position/at": "123456789"},
    "client_ping": {"/message/ping/nonce": "18446744073709551615"},
    "client_command_open": {"/message/command/openTerminal/cols": 120},
    "host_welcome": {"/message/welcome/limits/maxMessageBytes": 1048576, "/message/welcome/hostName": "Home Mac"},
    "host_reject_revoked": {"/message/reject/code": "REJECT_CODE_REVOKED"},
    "host_resume_reset_host": {"/message/resumeReset/host/snapshot/terminals/2/exit/signal": "SIGKILL"},
    "host_stream_error": {"/message/streamError/error/code": "ERROR_CODE_STALE_EPOCH"},
}


def encode(name: str, text: str) -> bytes:
    kind = "ClientMessage" if name.startswith("client_") else "HostMessage"
    done = subprocess.run(
        ["protoc", f"--encode=bastion.v1.{kind}", "-I", str(ROOT / "proto"), PROTO],
        input=text.encode(), capture_output=True, check=False,
    )
    if done.returncode != 0:
        sys.exit(f"{name}: protoc failed: {done.stderr.decode()}")
    return b"\x01" + done.stdout


def main() -> None:
    check = "--check" in sys.argv
    files: dict[str, bytes] = {}
    manifest = []
    for source in sorted((FRAMES / "src").glob("*.textproto")):
        name = source.stem
        text = source.read_text()
        files[f"{name}.bin"] = encode(name, text)
        entry = {
            "file": f"{name}.bin",
            "kind": "message",
            "direction": "client" if name.startswith("client_") else "host",
            "body": text.split()[0],
        }
        if name in EXPECT:
            entry["json"] = EXPECT[name]
        manifest.append(entry)
    for name, flags, stream, epoch, offset, payload in TERMINAL:
        files[f"{name}.bin"] = struct.pack("<BBHIQ", 0x02, flags, stream, epoch, offset) + payload
        manifest.append({
            "file": f"{name}.bin",
            "kind": "terminal",
            "direction": "client" if flags & 0x01 else "host",
            "flags": flags,
            "stream": stream,
            "epoch": epoch,
            "offset": str(offset),
            "payload_len": len(payload),
            "payload_sha256": hashlib.sha256(payload).hexdigest(),
        })
    files["manifest.json"] = (json.dumps(manifest, indent=2) + "\n").encode()

    stale = [name for name, data in files.items() if not (FRAMES / name).exists() or (FRAMES / name).read_bytes() != data]
    extra = [p.name for p in FRAMES.glob("*.bin") if p.name not in files]
    if check:
        if stale or extra:
            sys.exit(f"golden frames are stale: {stale + extra}. Run scripts/gen-golden-frames.py")
        print(f"golden frames: {len(files) - 1} files match")
        return
    for name, data in files.items():
        (FRAMES / name).write_bytes(data)
    for name in extra:
        (FRAMES / name).unlink()
    print(f"wrote {len(files) - 1} frames and manifest.json")


if __name__ == "__main__":
    main()
