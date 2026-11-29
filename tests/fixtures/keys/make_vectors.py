#!/usr/bin/env python3
"""Makes tests/fixtures/keys/vectors.json (CONTRACTS-7.md 3.3).

Python 3, standard library only. The keys and the signatures come from
OpenSSL; this script builds the inputs, computes the pair key and the HMACs,
turns DER signatures into r || s, and writes the file. Neither the Rust nor
the Swift code makes the vectors that test it (decision D27).

Run in a work folder, with OpenSSL 3 or later:

    for k in host device; do
      openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 \
        -pkeyopt ec_param_enc:named_curve -out $k.pem
      openssl pkcs8 -topk8 -nocrypt -in $k.pem -outform DER -out $k.p8
      openssl pkey -in $k.pem -pubout -outform DER -out $k.pub.der
      openssl pkey -in $k.pem -pubout -out $k.pub.pem
      openssl ec -in $k.pem -outform DER -out $k.ec.der
    done
    python3 make_vectors.py inputs
    for row in pair_result host_proof reject; do
      openssl dgst -sha256 -sign host.pem -out $row.der $row.bin
      python3 make_vectors.py sig $row.der
      openssl dgst -sha256 -verify host.pub.pem -signature $row.re.der $row.bin
    done
    openssl dgst -sha256 -sign device.pem -out device_proof.der device_proof.bin
    python3 make_vectors.py sig device_proof.der
    openssl dgst -sha256 -verify device.pub.pem -signature device_proof.re.der device_proof.bin
    # Step 7: sign host_proof again until `short` says yes, then keep it.
    until openssl dgst -sha256 -sign host.pem -out short.der host_proof.bin &&
          python3 make_vectors.py short short.der; do :; done
    openssl dgst -sha256 -verify host.pub.pem -signature short.re.der host_proof.bin
    python3 make_vectors.py write vectors.json
"""

import hashlib
import hmac
import ipaddress
import json
import sys

# The fixed values of the vectors (CONTRACTS-7.md 3.3).
CODE = "K7QDM2XR9FTP"
TYPED = "k7qd-m2xr-9ftp"
HOST_ID = "3f2b8c1e-5d4a-4e6f-9b7c-2a1d0e9f8c7b"
DEVICE_ID = "9c4e7a2b-1f3d-4b5a-8e6c-7d2f1a0b3c4e"
CLIENT_NONCE = bytes.fromhex("6a1f0c9e3b7d25a48e60f1c2d3b4a5968778695a4b3c2d1e0f1a2b3c4d5e6f70")
HOST_NONCE = bytes.fromhex("e4d3c2b1a09f8e7d6c5b4a39281706f5e4d3c2b1a09f8e7d6c5b4a3928170605")
EXPIRES_MS = 1794400600000
ADDRESSES = ["100.64.0.1", "fd7a:115c:a1e0::1"]
NAME = "Marc\u2019s iPhone"
HOST_NAME = "Marc\u2019s Mac mini"
KIND = 1  # DEVICE_KIND_PHONE
OUTCOME = 1  # PAIR_OUTCOME_ALLOWED
REJECT_CODE = 1  # REJECT_CODE_UNKNOWN_DEVICE

ALPHABET = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"
CODE_CHARS = 12
ADDRESSES_MAX = 8
NAME_MAX = 40
SIGNED_ROWS = ["pair_result", "host_proof", "device_proof", "reject"]


def fail(text):
    sys.exit("make_vectors.py: " + text)


def read(path):
    with open(path, "rb") as f:
        return f.read()


def write_bytes(path, data):
    with open(path, "wb") as f:
        f.write(data)


def read_code(text):
    """The reading rule of CONTRACTS-7.md 4.2."""
    code = text.upper().replace("-", "").replace(" ", "")
    code = code.replace("O", "0").replace("I", "1").replace("L", "1")
    if len(code) != CODE_CHARS or any(c not in ALPHABET for c in code):
        return None
    return code


def public_key(name):
    """The 65 bytes at the end of the 91-byte DER of step 3."""
    der = read(name + ".pub.der")
    if len(der) != 91:
        fail(f"{name}.pub.der is {len(der)} bytes, not 91")
    key = der[-65:]
    if key[0] != 0x04:
        fail(f"{name}.pub.der does not end with an uncompressed point")
    return key


def scalar(name):
    """The 32 bytes after `30 77 02 01 01 04 20` (step 4)."""
    der = read(name + ".ec.der")
    prefix = bytes.fromhex("30770201010420")
    if not der.startswith(prefix):
        fail(f"{name}.ec.der does not start with {prefix.hex()}")
    return der[len(prefix):len(prefix) + 32]


def ident(text):
    data = text.encode("ascii")
    if len(data) != 36:
        fail(f"{text} is not 36 bytes")
    return data


def block_a(addresses):
    if not 1 <= len(addresses) <= ADDRESSES_MAX:
        fail("1 to 8 addresses")
    out = bytes([len(addresses)])
    for text in addresses:
        packed = ipaddress.ip_address(text).packed
        out += bytes([len(packed)]) + packed
    return out


def block_n(text):
    if not 1 <= len(text) <= NAME_MAX:
        fail(f"the name {text!r} is not 1 to 40 characters")
    data = text.encode("utf-8")
    return bytes([len(data)]) + data


def domain(text, length):
    data = text.encode("ascii")
    if len(data) != length:
        fail(f"the domain {text} is not {length} bytes")
    return data


def build_inputs():
    host_key = public_key("host")
    device_key = public_key("device")
    if len(CLIENT_NONCE) != 32 or len(HOST_NONCE) != 32:
        fail("a nonce is 32 bytes")
    if read_code(TYPED) != CODE:
        fail("the typed code does not read as the code")
    pair_key_input = domain("bastion-v2-pair-key", 19) + CODE.encode("ascii")
    rows = {
        "request_proof": domain("bastion-v2-pair-request", 23)
        + ident(DEVICE_ID)
        + bytes([KIND])
        + device_key
        + CLIENT_NONCE
        + block_n(NAME),
        "pending_proof": domain("bastion-v2-pair-pending", 23)
        + ident(HOST_ID)
        + host_key
        + ident(DEVICE_ID)
        + device_key
        + CLIENT_NONCE
        + HOST_NONCE
        + EXPIRES_MS.to_bytes(8, "big")
        + block_a(ADDRESSES)
        + block_n(HOST_NAME),
        "cancel_proof": domain("bastion-v2-pair-cancel", 22)
        + ident(HOST_ID)
        + ident(DEVICE_ID)
        + CLIENT_NONCE
        + HOST_NONCE,
        "pair_result": domain("bastion-v2-pair-result", 22)
        + ident(HOST_ID)
        + ident(DEVICE_ID)
        + device_key
        + CLIENT_NONCE
        + HOST_NONCE
        + bytes([OUTCOME]),
        "host_proof": domain("bastion-v2-host-proof", 21)
        + ident(HOST_ID)
        + CLIENT_NONCE
        + HOST_NONCE
        + block_a(ADDRESSES),
        "device_proof": domain("bastion-v2-device-proof", 23)
        + ident(HOST_ID)
        + host_key
        + ident(DEVICE_ID)
        + CLIENT_NONCE
        + HOST_NONCE,
        "reject": domain("bastion-v2-reject", 17)
        + ident(HOST_ID)
        + CLIENT_NONCE
        + HOST_NONCE
        + bytes([REJECT_CODE]),
    }
    return pair_key_input, rows


def der_length(data, at):
    first = data[at]
    if first < 0x80:
        return first, at + 1
    count = first & 0x7F
    return int.from_bytes(data[at + 1:at + 1 + count], "big"), at + 1 + count


def der_to_rs(der):
    """SEQUENCE { INTEGER r, INTEGER s } to r || s, 32 bytes each."""
    if der[0] != 0x30:
        fail("not a DER sequence")
    _, at = der_length(der, 1)
    parts = []
    for _ in range(2):
        if der[at] != 0x02:
            fail("not a DER integer")
        length, at = der_length(der, at + 1)
        value = der[at:at + length]
        at += length
        if len(value) == 33 and value[0] == 0:
            value = value[1:]
        if len(value) > 32:
            fail("an integer longer than 32 bytes")
        parts.append(value.rjust(32, b"\0"))
    return parts[0] + parts[1]


def rs_to_der(rs):
    def integer(value):
        value = value.lstrip(b"\0") or b"\0"
        if value[0] & 0x80:
            value = b"\0" + value
        return bytes([0x02, len(value)]) + value

    body = integer(rs[:32]) + integer(rs[32:])
    return bytes([0x30, len(body)]) + body


def convert(der_path):
    stem = der_path[:-len(".der")]
    rs = der_to_rs(read(der_path))
    write_bytes(stem + ".rs", rs)
    write_bytes(stem + ".re.der", rs_to_der(rs))
    return rs


def main():
    if len(sys.argv) < 2:
        fail("usage: make_vectors.py inputs | sig <row>.der | short <file>.der | write <out.json>")
    step = sys.argv[1]
    if step == "inputs":
        _, rows = build_inputs()
        for row in SIGNED_ROWS:
            write_bytes(row + ".bin", rows[row])
    elif step == "sig":
        convert(sys.argv[2])
    elif step == "short":
        rs = convert(sys.argv[2])
        # r or s below 2^248: its first byte after the padding is 00.
        sys.exit(0 if rs[0] == 0 or rs[32] == 0 else 1)
    elif step == "write":
        pair_key_input, rows = build_inputs()
        pair_key = hashlib.sha256(pair_key_input).digest()
        out = {
            "host": {"pkcs8": read("host.p8").hex(), "scalar": scalar("host").hex(), "public": public_key("host").hex()},
            "device": {
                "pkcs8": read("device.p8").hex(),
                "scalar": scalar("device").hex(),
                "public": public_key("device").hex(),
            },
            "code": CODE,
            "typed": TYPED,
            "host_id": HOST_ID,
            "device_id": DEVICE_ID,
            "client_nonce": CLIENT_NONCE.hex(),
            "host_nonce": HOST_NONCE.hex(),
            "expires_ms": EXPIRES_MS,
            "addresses": ADDRESSES,
            "name": NAME,
            "host_name": HOST_NAME,
            "kind": KIND,
            "outcome": OUTCOME,
            "reject_code": REJECT_CODE,
            "pair_key": {"input": pair_key_input.hex(), "sha256": pair_key.hex()},
        }
        for row in ["request_proof", "pending_proof", "cancel_proof"]:
            tag = hmac.new(pair_key, rows[row], hashlib.sha256).digest()
            out[row] = {"input": rows[row].hex(), "hmac": tag.hex()}
        for row in SIGNED_ROWS:
            rs = read(row + ".rs")
            if len(rs) != 64:
                fail(f"{row}.rs is not 64 bytes")
            out[row] = {"input": rows[row].hex(), "signature": rs.hex()}
        short = read("short.rs")
        if len(short) != 64 or not (short[0] == 0 or short[32] == 0):
            fail("short.rs has no r or s below 2^248")
        out["short_signature"] = {"row": "host_proof", "signature": short.hex()}
        out["host_fingerprint"] = hashlib.sha256(public_key("host")).hexdigest()
        with open(sys.argv[2], "w", encoding="utf-8") as f:
            json.dump(out, f, indent=1)
            f.write("\n")
    else:
        fail("unknown step " + step)


if __name__ == "__main__":
    main()
