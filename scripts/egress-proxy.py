#!/usr/bin/env python3
"""The one way out of the sandbox of a builder (scripts/builder.sb).

A builder cannot open a connection to the internet: its sandbox allows only
this machine. Its HTTPS goes through this proxy, which listens on loopback and
passes CONNECT requests to the hosts of ALLOWED and to nothing else. So a
builder reaches the model service, and cannot send data anywhere else.

    scripts/egress-proxy.py <port> <log file>
"""
import asyncio
import sys
import time

ALLOWED = {("openrouter.ai", 443)}


def log(path, text):
    with open(path, "a") as out:
        out.write(f"{time.strftime('%Y-%m-%dT%H:%M:%S')} {text}\n")


async def pipe(reader, writer):
    try:
        while data := await reader.read(65536):
            writer.write(data)
            await writer.drain()
    except (ConnectionError, asyncio.CancelledError):
        pass
    finally:
        writer.close()


async def handle(reader, writer, log_path):
    try:
        head = await asyncio.wait_for(reader.readuntil(b"\r\n\r\n"), timeout=10)
        parts = head.split(b"\r\n", 1)[0].decode("latin-1").split()
        method, target = (parts + ["", ""])[:2]
        host, _, port = target.rpartition(":")
        key = (host.lower(), int(port) if port.isdigit() else 0)
        if method != "CONNECT" or key not in ALLOWED:
            log(log_path, f"REFUSED {method} {target}")
            writer.write(b"HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n")
            await writer.drain()
            writer.close()
            return
        up_reader, up_writer = await asyncio.open_connection(*key)
        writer.write(b"HTTP/1.1 200 Connection Established\r\n\r\n")
        await writer.drain()
        await asyncio.gather(pipe(reader, up_writer), pipe(up_reader, writer))
    except Exception as error:  # one bad connection must not stop the proxy
        log(log_path, f"error {type(error).__name__}: {error}")
        writer.close()


async def main():
    port, log_path = int(sys.argv[1]), sys.argv[2]
    server = await asyncio.start_server(lambda r, w: handle(r, w, log_path), "127.0.0.1", port)
    log(log_path, f"listening on 127.0.0.1:{port}, allowed: {sorted(ALLOWED)}")
    async with server:
        await server.serve_forever()


if __name__ == "__main__":
    asyncio.run(main())
