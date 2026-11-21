#!/usr/bin/env python3
"""The e710 tests for tests/proto-compat/proto-compat.py.

Plain asserts and a main: no test framework. It ends with status 0 and
prints `e710 tests ok`. Run it with

    python3 tests/proto-compat/test_proto_compat.py

CONTRACTS-7.md section 6.4 and card E710 say what it covers.
"""
import base64
import json
import os
import shutil
import struct
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))


def _script():
    # The lead moves the script to scripts/ when it merges. Look there first.
    moved = os.path.join(ROOT, "scripts", "proto-compat.py")
    if os.path.exists(moved):
        return moved
    return os.path.join(HERE, "proto-compat.py")


SCRIPT = _script()
FIXTURES = os.path.join(ROOT, "tests", "fixtures", "protocol", "v1")
FROZEN = os.path.join(FIXTURES, "pitwall.proto")
SESSION = os.path.join(FIXTURES, "session.jsonl")
PATCH = os.path.join(ROOT, "tasks", "C7-proto.patch")
NEW_PROTO = os.path.join(ROOT, "proto", "pitwall", "v1", "pitwall.proto")


def run(*args):
    return subprocess.run([sys.executable, SCRIPT, *args],
                          capture_output=True, text=True)


def frozen_text():
    with open(FROZEN, encoding="utf-8") as handle:
        return handle.read()


def write_text(tmp, name, text):
    path = os.path.join(tmp, name)
    with open(path, "w", encoding="utf-8") as handle:
        handle.write(text)
    return path


def write_edited(tmp, text):
    return write_text(tmp, "edited.proto", text)


def breaking_texts(tmp, name, old_text, new_text):
    old = write_text(tmp, name + "_old.proto", old_text)
    new = write_text(tmp, name + "_new.proto", new_text)
    return run("breaking", "--old", old, "--new", new)


def frames_text(name, schema_text, frames, direction):
    with tempfile.TemporaryDirectory() as tmp:
        schema = write_text(tmp, name + ".proto", schema_text)
        path = os.path.join(tmp, name + ".bin")
        write_records(path, frames)
        return run("frames", "--schema", schema, "--from", direction, path)


# --- small protobuf wire encoders, to build the frames of the tests ---------

def varint(value):
    out = bytearray()
    while True:
        b = value & 0x7F
        value >>= 7
        if value:
            out.append(b | 0x80)
        else:
            out.append(b)
            return bytes(out)


def tag(number, wt):
    return varint((number << 3) | wt)


def ld(number, payload):
    return tag(number, 2) + varint(len(payload)) + payload


def scalar(number, value):
    return tag(number, 0) + varint(value)


def msg_frame(body):
    return b"\x01" + body


def terminal_frame(flags=1, stream=0, epoch=0, offset=0, payload=b"\x08"):
    return struct.pack("<BBHIQ", 2, flags, stream, epoch, offset) + payload


def write_records(path, frames):
    with open(path, "wb") as handle:
        for frame in frames:
            handle.write(struct.pack("<I", len(frame)))
            handle.write(frame)


def session_frames(direction):
    frames = []
    with open(SESSION, encoding="utf-8") as handle:
        for line in handle:
            record = json.loads(line)
            if record["dir"] == direction:
                frames.append(base64.b64decode(record["frame"]))
    return frames


# a schema for the checks the frozen schema cannot reach: it has no nested
# message, no repeated message and no map.
DEEP_PROTO = """\
syntax = "proto3";
package td;

message ClientMessage {
  oneof body {
    Top top = 1;
  }
}

message Top {
  Node node = 1;
  repeated Node nodes = 2;
  Colour colour = 3;
  repeated Colour colours = 4;
  map<string, int32> m = 5;
  Deep deep = 6;
  string text = 7;
  int32 num = 8;
}

message Node {
  Node child = 1;
  int32 leaf = 2;
}

message Deep {
  Mid mid = 1;
}

message Mid {
  int32 x = 1;
  Colour c = 2;
}

enum Colour {
  COLOUR_UNSPECIFIED = 0;
  COLOUR_RED = 1;
}
"""

NESTED_OLD = """\
syntax = "proto3";
package nn;
message Outer {
  message Nested { int32 a = 1; }
  enum NE { NE_UNSPECIFIED = 0; NE_ONE = 1; }
  Nested n = 1;
  NE e = 2;
}
"""

NESTED_NEW = """\
syntax = "proto3";
package nn;
message Outer {
  int32 n = 1;
  int32 e = 2;
}
"""


# --- the tests ---------------------------------------------------------------

def test_selftest():
    result = run("selftest")
    assert result.returncode == 0, result.stderr
    assert result.stdout.splitlines()[-1] == "e710_selftest ok", result.stdout


def test_breaking_current_is_additive():
    result = run("breaking", "--old", FROZEN, "--new", NEW_PROTO)
    assert result.returncode == 0, result.stderr


def test_breaking_patch_is_additive():
    with tempfile.TemporaryDirectory() as tmp:
        # The patch of C7 is made on the frozen schema of version 1, so a
        # later part that adds to proto/ cannot break this test.
        os.makedirs(os.path.join(tmp, "proto", "pitwall", "v1"))
        shutil.copyfile(FROZEN, os.path.join(tmp, "proto", "pitwall", "v1", "pitwall.proto"))
        with open(PATCH, encoding="utf-8") as handle:
            patched = subprocess.run(
                ["patch", "-p1", "-d", tmp], stdin=handle,
                capture_output=True, text=True)
        assert patched.returncode == 0, patched.stdout + patched.stderr
        new = os.path.join(tmp, "proto", "pitwall", "v1", "pitwall.proto")
        result = run("breaking", "--old", FROZEN, "--new", new)
        assert result.returncode == 0, result.stderr


# (name, edits, the text that must be named)
BREAKS = [
    ("message gone",
     [("message TerminalRemoved {\n  string terminal_id = 1;\n}\n\n", ""),
      ("    TerminalRemoved terminal_removed = 4;",
       "    Removed terminal_removed = 4;")],
     "message TerminalRemoved is gone"),
    ("enum gone",
     [("enum TerminalState {\n  TERMINAL_STATE_UNSPECIFIED = 0;\n"
       "  TERMINAL_STATE_STARTING = 1;\n  TERMINAL_STATE_RUNNING = 2;\n"
       "  TERMINAL_STATE_EXITED = 3;\n}\n\n", ""),
      ("  TerminalState state = 4;", "  int32 state = 4;")],
     "enum TerminalState is gone"),
    ("field gone", [("  uint32 queued = 14;\n", "")],
     "field Chat.queued is gone"),
    ("enum value gone", [("  REJECT_CODE_REVOKED = 2;\n", "")],
     "enum value RejectCode.REJECT_CODE_REVOKED is gone"),
    ("field number changed",
     [("  uint32 queued = 14;\n", "  uint32 queued = 24;\n")],
     "field Chat.queued changed number from 14 to 24"),
    ("field name changed",
     [("  uint32 queued = 14;\n", "  uint32 queued2 = 14;\n")],
     "field Chat.14 changed name from queued to queued2"),
    ("field type changed",
     [("  uint32 queued = 14;\n", "  uint64 queued = 14;\n")],
     "field Chat.queued changed type from uint32 to uint64"),
    ("field type name changed",
     [("    Chat chat_upserted = 11;", "    Removed chat_upserted = 11;")],
     "field HostEvent.chat_upserted changed type name from Chat to Removed"),
    ("enum field type name changed",
     [("  SessionState state = 9;\n", "  RejectCode state = 9;\n")],
     "field Chat.state changed type name from SessionState to RejectCode"),
    ("field label changed",
     [("  uint32 queued = 14;\n", "  repeated uint32 queued = 14;\n")],
     "field Chat.queued changed label from singular to repeated"),
    ("field becomes optional",
     [("  uint32 queued = 14;\n", "  optional uint32 queued = 14;\n")],
     "field Chat.queued changed label from singular to optional"),
    ("field json_name changed",
     [("  uint32 queued = 14;\n",
       '  uint32 queued = 14 [json_name = "other"];\n')],
     "field Chat.queued changed json_name from queued to other"),
    ("field moved to another oneof",
     [("message ClientMessage {\n  oneof body {\n    Hello hello = 1;\n",
       "message ClientMessage {\n  oneof first {\n    Hello hello = 1;\n  }\n"
       "  oneof body {\n")],
     "field ClientMessage.hello changed oneof from body to first"),
    ("enum value number changed",
     [("  REJECT_CODE_REVOKED = 2;\n", "  REJECT_CODE_REVOKED = 5;\n")],
     "enum value RejectCode.REJECT_CODE_REVOKED changed number from 2 to 5"),
    ("enum value name changed",
     [("  REJECT_CODE_REVOKED = 2;\n", "  REJECT_CODE_REMOVED = 2;\n")],
     "enum value RejectCode.2 changed name from REJECT_CODE_REVOKED "
     "to REJECT_CODE_REMOVED"),
    ("package changed",
     [("package pitwall.v1;", "package pitwall.v2;")],
     "package changed from pitwall.v1 to pitwall.v2"),
    ("file option changed",
     [('option swift_prefix = "PW";', 'option swift_prefix = "PX";')],
     "file option"),
    ("file option added",
     [('option swift_prefix = "PW";',
       'option swift_prefix = "PW";\noption java_package = "x";')],
     "file option"),
]


def test_breaking_finds_each_break():
    base = frozen_text()
    with tempfile.TemporaryDirectory() as tmp:
        for name, edits, expected in BREAKS:
            text = base
            for find, replace in edits:
                assert find in text, "the edit of %r does not apply" % name
                text = text.replace(find, replace, 1)
            new = write_edited(tmp, text)
            result = run("breaking", "--old", FROZEN, "--new", new)
            assert result.returncode == 1, (
                "%s: status %d, %s" % (name, result.returncode, result.stderr))
            assert expected in result.stderr, (
                "%s: %r not in %r" % (name, expected, result.stderr))


def test_breaking_new_oneof_before_an_old_one_passes():
    text = frozen_text().replace(
        "message ClientMessage {\n  oneof body {",
        "message ClientMessage {\n  oneof extra {\n    Ping extra_ping = 20;\n"
        "  }\n  oneof body {")
    with tempfile.TemporaryDirectory() as tmp:
        new = write_edited(tmp, text)
        result = run("breaking", "--old", FROZEN, "--new", new)
        assert result.returncode == 0, result.stderr


# The breaks that need a schema that proto3 cannot hold: a second syntax, a
# default, or an option other than deprecated.
ROUND2_BREAKS = [
    ("syntax proto3 to proto2",
     'syntax = "proto3";\npackage ss;\nmessage A {\n  int32 a = 1;\n}\n',
     'syntax = "proto2";\npackage ss;\nmessage A {\n  optional int32 a = 1;\n}\n',
     "syntax changed from proto3 to proto2"),
    ("syntax proto3 to editions",
     'syntax = "proto3";\npackage se;\nmessage A {\n  int32 a = 1;\n}\n',
     'edition = "2023";\npackage se;\nmessage A {\n  int32 a = 1'
     ' [features.field_presence = IMPLICIT];\n}\n',
     "syntax changed from proto3 to editions/2023"),
    ("default changed",
     'syntax = "proto2";\npackage sd;\nmessage A {\n  optional int32 a = 1;\n}\n',
     'syntax = "proto2";\npackage sd;\nmessage A {\n  optional int32 a = 1'
     ' [default = 5];\n}\n',
     "field A.a changed default from  to 5"),
    ("message option removed",
     'syntax = "proto3";\npackage sm;\nmessage A {\n'
     '  option deprecated = true;\n  int32 a = 1;\n}\n',
     'syntax = "proto3";\npackage sm;\nmessage A {\n  int32 a = 1;\n}\n',
     "message A option"),
    ("field option removed",
     'syntax = "proto3";\npackage sf;\nmessage A {\n'
     '  int32 a = 1 [deprecated = true];\n}\n',
     'syntax = "proto3";\npackage sf;\nmessage A {\n  int32 a = 1;\n}\n',
     "field A.a option"),
    ("enum option removed",
     'syntax = "proto3";\npackage sn;\nenum E {\n'
     '  option deprecated = true;\n  E_UNSPECIFIED = 0;\n}\n',
     'syntax = "proto3";\npackage sn;\nenum E {\n  E_UNSPECIFIED = 0;\n}\n',
     "enum E option"),
]


def test_breaking_round2_finds_each_break():
    with tempfile.TemporaryDirectory() as tmp:
        for name, old_text, new_text, expected in ROUND2_BREAKS:
            result = breaking_texts(tmp, name.replace(" ", "_"),
                                    old_text, new_text)
            assert result.returncode == 1, (
                "%s: status %d, %s" % (name, result.returncode, result.stderr))
            assert expected in result.stderr, (
                "%s: %r not in %r" % (name, expected, result.stderr))


def test_breaking_new_deprecated_option_passes():
    old = ('syntax = "proto3";\npackage sa;\n'
           'message A {\n  int32 a = 1;\n}\n')
    new = ('syntax = "proto3";\npackage sa;\n'
           'message A {\n  option deprecated = true;\n'
           '  int32 a = 1 [deprecated = true];\n}\n')
    with tempfile.TemporaryDirectory() as tmp:
        result = breaking_texts(tmp, "deprecated", old, new)
        assert result.returncode == 0, result.stderr


def test_breaking_packed_false_passes():
    old = ('syntax = "proto3";\npackage sp;\n'
           'message A {\n  repeated int32 a = 1;\n}\n')
    new = ('syntax = "proto3";\npackage sp;\n'
           'message A {\n  repeated int32 a = 1 [packed = false];\n}\n')
    with tempfile.TemporaryDirectory() as tmp:
        result = breaking_texts(tmp, "packed", old, new)
        assert result.returncode == 0, result.stderr


def test_breaking_allow_alias_is_a_set_of_pairs():
    old = ('syntax = "proto3";\npackage aa;\nenum E {\n'
           '  option allow_alias = true;\n  E_UNSPECIFIED = 0;\n'
           '  E_ONE = 1;\n  E_UNO = 1;\n}\n')
    new = ('syntax = "proto3";\npackage aa;\nenum E {\n'
           '  option allow_alias = true;\n  E_UNSPECIFIED = 0;\n'
           '  E_UNO = 1;\n  E_ONE = 1;\n}\n')
    base = ('syntax = "proto3";\npackage aa;\nenum E {\n'
            '  E_UNSPECIFIED = 0;\n  E_ONE = 1;\n}\n')
    alias = ('syntax = "proto3";\npackage aa;\nenum E {\n'
             '  option allow_alias = true;\n  E_UNSPECIFIED = 0;\n'
             '  E_ONE = 1;\n  E_UNO = 1;\n}\n')
    with tempfile.TemporaryDirectory() as tmp:
        order = breaking_texts(tmp, "alias_order", old, new)
        assert order.returncode == 0, order.stderr
        added = breaking_texts(tmp, "alias_added", base, alias)
        assert added.returncode == 0, added.stderr


def test_breaking_nested_message_is_seen():
    with tempfile.TemporaryDirectory() as tmp:
        result = breaking_texts(tmp, "nested", NESTED_OLD, NESTED_NEW)
        assert result.returncode == 1, result.stderr
        assert "message Outer.Nested is gone" in result.stderr, result.stderr
        assert "enum Outer.NE is gone" in result.stderr, result.stderr
        # one line for each finding
        assert result.stderr.count("Outer.Nested is gone") == 1, result.stderr
        assert result.stderr.count("Outer.NE is gone") == 1, result.stderr


def test_breaking_enum_type_name_changed():
    old = ('syntax = "proto3";\npackage m3;\n'
           'enum A { A_UNSPECIFIED = 0; }\n'
           'enum B { B_UNSPECIFIED = 0; }\n'
           'message M { A x = 1; }\n')
    new = old.replace("message M { A x = 1; }", "message M { B x = 1; }")
    with tempfile.TemporaryDirectory() as tmp:
        result = breaking_texts(tmp, "enum_type", old, new)
        assert result.returncode == 1, result.stderr
        assert "changed type name from A to B" in result.stderr, result.stderr


def test_frames_client_and_host_pass():
    with tempfile.TemporaryDirectory() as tmp:
        for direction in ("client", "host"):
            path = os.path.join(tmp, direction + ".bin")
            write_records(path, session_frames(direction))
            result = run("frames", "--schema", FROZEN, "--from", direction, path)
            assert result.returncode == 0, result.stderr


def test_terminal_frame_is_checked_by_header_only():
    with tempfile.TemporaryDirectory() as tmp:
        path = os.path.join(tmp, "term.bin")
        # the payload is a lone tag byte: it would not decode as a message
        write_records(path, [terminal_frame(flags=1, payload=b"\x08")])
        result = run("frames", "--schema", FROZEN, "--from", "client", path)
        assert result.returncode == 0, result.stderr


def _bad_case(name, direction, frames, expected):
    with tempfile.TemporaryDirectory() as tmp:
        path = os.path.join(tmp, "bad.bin")
        write_records(path, frames)
        result = run("frames", "--schema", FROZEN, "--from", direction, path)
        assert result.returncode == 1, (
            "%s: status %d, %s" % (name, result.returncode, result.stderr))
        assert "frame 2" in result.stderr, (name, result.stderr)
        assert expected in result.stderr, (name, expected, result.stderr)


def test_frames_unknown_field_number():
    good = msg_frame(ld(1, ld(6, b"")))  # a hello with no resume
    bad = msg_frame(ld(1, scalar(99, 1)))
    _bad_case("unknown field", "client", [good, bad], "hello.99")


def test_frames_unknown_enum_value():
    good = msg_frame(ld(1, ld(6, b"")))
    bad = msg_frame(ld(2, scalar(1, 99)))  # reject.code = 99
    _bad_case("unknown enum", "host", [good, bad], "reject.code")


def test_frames_wrong_wire_type():
    good = msg_frame(ld(1, ld(6, b"")))
    bad = msg_frame(scalar(1, 1))  # hello is a message, not a varint
    _bad_case("wrong wire type", "client", [good, bad], "hello")


def test_frames_bytes_left_over():
    good = msg_frame(ld(1, ld(6, b"")))
    bad = msg_frame(tag(1, 2) + varint(9) + scalar(2, 7))
    _bad_case("bytes left over", "client", [good, bad], "hello")


def test_frames_non_utf8_string():
    good = msg_frame(ld(1, ld(6, b"")))
    bad = msg_frame(ld(1, ld(2, b"\xff\xfe")))  # hello.build is a string
    _bad_case("not utf-8", "client", [good, bad], "not UTF-8")


def test_frames_empty_body():
    result = frames_text("empty", DEEP_PROTO, [msg_frame(b"")], "client")
    assert result.returncode == 1, result.stderr
    assert "an envelope with no body" in result.stderr, result.stderr


def test_frames_deep_unknown_field():
    frames = [msg_frame(ld(1, ld(6, ld(1, scalar(99, 1)))))]
    result = frames_text("deep3", DEEP_PROTO, frames, "client")
    assert result.returncode == 1, result.stderr
    assert "top.deep.mid.99" in result.stderr, result.stderr


def test_frames_unknown_in_second_repeated_message():
    frames = [msg_frame(ld(1, ld(2, scalar(2, 5)) + ld(2, scalar(99, 1))))]
    result = frames_text("repeated", DEEP_PROTO, frames,
                         "client")
    assert result.returncode == 1, result.stderr
    assert "top.nodes.99" in result.stderr, result.stderr


def test_frames_packed_enum_unknown():
    frames = [msg_frame(ld(1, ld(4, varint(1) + varint(77))))]
    result = frames_text("packedenum", DEEP_PROTO, frames,
                         "client")
    assert result.returncode == 1, result.stderr
    assert "top.colours" in result.stderr, result.stderr


def test_frames_enum_unknown_below_depth_2():
    frames = [msg_frame(ld(1, ld(6, ld(1, scalar(2, 77)))))]
    result = frames_text("enum2", DEEP_PROTO, frames, "client")
    assert result.returncode == 1, result.stderr
    assert "top.deep.mid.c" in result.stderr, result.stderr


def test_frames_nested_deeper_than_64_is_one_finding():
    body = b""
    for _ in range(200):
        body = ld(1, body)
    result = frames_text("tooldeep", DEEP_PROTO,
                         [msg_frame(ld(1, body))], "client")
    assert result.returncode == 1, result.stderr
    assert "nesting too deep" in result.stderr, result.stderr
    assert "Traceback" not in result.stderr, result.stderr
    assert result.stderr.count("frame 1") == 1, result.stderr


def test_frames_varint_overflow():
    frames = [msg_frame(ld(1, tag(8, 0) + b"\xff" * 9 + b"\x7f"))]
    result = frames_text("varint", DEEP_PROTO, frames,
                         "client")
    assert result.returncode == 1, result.stderr
    assert "top.num" in result.stderr, result.stderr


def test_frames_enum_varint_wraps_to_int32():
    frames = [msg_frame(ld(1, tag(3, 0) + varint((1 << 32) + 1)))]
    result = frames_text("enumwrap", DEEP_PROTO, frames, "client")
    assert result.returncode == 0, result.stderr


NEG_PROTO = """\
syntax = "proto3";
package neg;
message ClientMessage {
  oneof body {
    Thing thing = 1;
  }
}
message Thing {
  Colour c = 1;
}
enum Colour {
  COLOUR_UNSPECIFIED = 0;
  COLOUR_NEG = -1;
}
"""


def test_frames_negative_enum_value():
    good = msg_frame(ld(1, tag(1, 0) + varint((1 << 64) - 1)))  # -1
    bad = msg_frame(ld(1, tag(1, 0) + varint((1 << 64) - 2)))  # -2
    ok = frames_text("negative", NEG_PROTO, [good], "client")
    assert ok.returncode == 0, ok.stderr
    result = frames_text("negative2", NEG_PROTO, [bad], "client")
    assert result.returncode == 1, result.stderr
    assert "thing.c" in result.stderr, result.stderr


def test_frames_terminal_host_input_flag():
    with tempfile.TemporaryDirectory() as tmp:
        path = os.path.join(tmp, "term.bin")
        write_records(path, [terminal_frame(flags=1)])
        result = run("frames", "--schema", FROZEN, "--from", "host", path)
        assert result.returncode == 1, result.stderr
        assert "input flag" in result.stderr, result.stderr


def test_frames_terminal_client_offset_must_be_zero():
    with tempfile.TemporaryDirectory() as tmp:
        path = os.path.join(tmp, "term.bin")
        write_records(path, [terminal_frame(flags=1, offset=5)])
        result = run("frames", "--schema", FROZEN, "--from", "client", path)
        assert result.returncode == 1, result.stderr
        assert "offset" in result.stderr, result.stderr


def test_frames_record_length_stops_the_reading():
    with tempfile.TemporaryDirectory() as tmp:
        path = os.path.join(tmp, "records.bin")
        good = msg_frame(ld(1, ld(6, b"")))
        with open(path, "wb") as handle:
            handle.write(struct.pack("<I", 0))
            handle.write(struct.pack("<I", len(good)) + good)
        result = run("frames", "--schema", FROZEN, "--from", "client", path)
        assert result.returncode == 1, result.stderr
        assert result.stderr.count("frame ") == 1, result.stderr


def test_cut_frame_never_crashes():
    with tempfile.TemporaryDirectory() as tmp:
        path = os.path.join(tmp, "cut.bin")
        # a record whose length runs past the end of the file
        with open(path, "wb") as handle:
            handle.write(struct.pack("<I", 100) + b"\x01\x08")
        result = run("frames", "--schema", FROZEN, "--from", "client", path)
        assert result.returncode == 1, result.stderr
        assert "Traceback" not in result.stderr, result.stderr

        # a frame whose protobuf is cut inside a length
        with open(path, "wb") as handle:
            handle.write(struct.pack("<I", 2) + b"\x01\x08")
        result = run("frames", "--schema", FROZEN, "--from", "client", path)
        assert result.returncode == 1, result.stderr
        assert "Traceback" not in result.stderr, result.stderr


def test_wrong_use_is_status_2():
    assert run("breaking").returncode == 2
    assert run("breaking", "--old", "a", "--new", "b", "--new", "c").returncode == 2
    assert run("selftest", "extra").returncode == 2
    assert run("frames", "--schema", "a", "--from", "client").returncode == 2


def main():
    tests = [value for name, value in sorted(globals().items())
             if name.startswith("test_") and callable(value)]
    for test in tests:
        test()
    print("e710 tests ok")
    return 0


if __name__ == "__main__":
    sys.exit(main())
