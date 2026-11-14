#!/usr/bin/env python3
"""The check of the schema and of frames against a frozen schema.

CONTRACTS-7.md section 6.4. Three commands, standard library only:

    proto-compat.py breaking --old <proto> --new <proto>
    proto-compat.py frames --schema <proto> --from client|host <file>
    proto-compat.py selftest

`breaking` runs `protoc --descriptor_set_out` for each schema and reads the
descriptor set with the small decoder below. It fails (status 1) for every
thing that the new schema takes away or changes. `frames` reads records of
CONTRACTS.md 2.3 and decodes each message frame with the schema: an unknown
field number, an unknown enum value, a wrong wire type or bytes left over is
a finding, with the frame number and the field path. A terminal frame is
checked by its header only. `selftest` builds small schemas and frames in a
temp folder and checks that each kind of break and of unknown is found.

Findings go to standard error, one line each. Status: 0 none, 1 a finding,
2 a wrong use.
"""
import os
import struct
import subprocess
import sys
import tempfile

# protobuf field types (descriptor.proto, FieldDescriptorProto.Type)
T_DOUBLE = 1
T_FLOAT = 2
T_INT64 = 3
T_UINT64 = 4
T_INT32 = 5
T_FIXED64 = 6
T_FIXED32 = 7
T_BOOL = 8
T_STRING = 9
T_GROUP = 10
T_MESSAGE = 11
T_BYTES = 12
T_UINT32 = 13
T_ENUM = 14
T_SFIXED32 = 15
T_SFIXED64 = 16
T_SINT32 = 17
T_SINT64 = 18

TYPE_NAME = {
    T_DOUBLE: "double", T_FLOAT: "float", T_INT64: "int64",
    T_UINT64: "uint64", T_INT32: "int32", T_FIXED64: "fixed64",
    T_FIXED32: "fixed32", T_BOOL: "bool", T_STRING: "string",
    T_GROUP: "group", T_MESSAGE: "message", T_BYTES: "bytes",
    T_UINT32: "uint32", T_ENUM: "enum", T_SFIXED32: "sfixed32",
    T_SFIXED64: "sfixed64", T_SINT32: "sint32", T_SINT64: "sint64",
}

# the wire type of each scalar, and the types that can be packed
WIRE = {
    T_DOUBLE: 1, T_FLOAT: 5, T_INT64: 0, T_UINT64: 0, T_INT32: 0,
    T_FIXED64: 1, T_FIXED32: 5, T_BOOL: 0, T_STRING: 2, T_GROUP: 3,
    T_MESSAGE: 2, T_BYTES: 2, T_UINT32: 0, T_ENUM: 0, T_SFIXED32: 5,
    T_SFIXED64: 1, T_SINT32: 0, T_SINT64: 0,
}
KNOWN_WIRE = frozenset(WIRE.values())
PACKABLE = frozenset(
    t for t in WIRE if t not in (T_STRING, T_BYTES, T_MESSAGE, T_GROUP)
)

L_REPEATED = 3
L_REQUIRED = 2

MAX_FRAME = 1_048_576
MAX_TERMINAL = 65_536
MAX_DEPTH = 64

# the option fields whose addition comes with no change on the wire.
# `deprecated` is the one the lead named; `packed` and `allow_alias` are the
# only other additions that are wire-neutral (CONTRACTS-7.md 6.4).
DEPRECATED_OPTION = {"file": 23, "message": 3, "field": 3, "enum": 3}
WIRE_NEUTRAL_OPTION = {("field", 2), ("enum", 2)}

# google.protobuf.Edition, for the text of a syntax finding
EDITION_NAME = {0: "unknown", 998: "proto2", 999: "proto3", 1000: "2023",
                1001: "2024"}


class CompatError(Exception):
    """A wrong use, or a schema that protoc cannot read."""


class FrameError(Exception):
    """One finding in a frame: a field path and a reason."""

    def __init__(self, path, reason):
        super().__init__(reason)
        self.path = path
        self.reason = reason


# ------------------------------------------------------------------ wire form

def read_varint(data, pos):
    result = 0
    shift = 0
    while True:
        if pos >= len(data):
            raise CompatError("a varint is cut")
        b = data[pos]
        pos += 1
        if shift == 63 and b > 1:
            raise CompatError("a varint is too long")
        result |= (b & 0x7F) << shift
        if not (b & 0x80):
            return result, pos
        shift += 7
        if shift >= 70:
            raise CompatError("a varint is too long")


def iter_fields(data):
    """Yields (number, wire_type, value) for one encoded message."""
    pos = 0
    n = len(data)
    while pos < n:
        tag, pos = read_varint(data, pos)
        number = tag >> 3
        wt = tag & 7
        if number == 0:
            raise CompatError("a field number is 0")
        if wt == 0:
            value, pos = read_varint(data, pos)
        elif wt == 1:
            if pos + 8 > n:
                raise CompatError("a fixed64 is cut")
            value = data[pos:pos + 8]
            pos += 8
        elif wt == 2:
            length, pos = read_varint(data, pos)
            if pos + length > n:
                raise CompatError("a length runs past the end")
            value = data[pos:pos + length]
            pos += length
        elif wt == 5:
            if pos + 4 > n:
                raise CompatError("a fixed32 is cut")
            value = data[pos:pos + 4]
            pos += 4
        else:
            raise CompatError("a wire type %d is not known" % wt)
        yield number, wt, value


def fields_of(data):
    result = {}
    for number, wt, value in iter_fields(data):
        result.setdefault(number, []).append((wt, value))
    return result


def first_bytes(fields, number):
    for wt, value in fields.get(number, ()):
        if wt == 2:
            return value
    return None


def first_string(fields, number):
    raw = first_bytes(fields, number)
    if raw is None:
        return ""
    return raw.decode("utf-8", "replace")


def first_int(fields, number, default):
    for wt, value in fields.get(number, ()):
        if wt == 0:
            return value
    return default


def first_bool(fields, number):
    return bool(first_int(fields, number, 0))


def to_int32(value):
    """The low 32 bits of a varint as a signed int32 (an enum number)."""
    number = value & 0xFFFFFFFF
    if number >= 0x80000000:
        number -= 0x100000000
    return number


# ---------------------------------------------------------------- descriptors

class Field:
    __slots__ = ("number", "name", "json_name", "type", "type_name", "label",
                 "oneof_index", "proto3_optional", "ref", "repeated",
                 "default_value", "options")

    @property
    def wire_name(self):
        return self.json_name or self.name


class Msg:
    def __init__(self, full, local):
        self.full = full
        self.local = local
        self.fields = []
        self.by_num = {}
        self.by_name = {}
        self.oneofs = []
        self.nested = []
        self.enums = []
        self.options = {}


class Enum:
    def __init__(self, full, local):
        self.full = full
        self.local = local
        self.values = []
        self.by_num = {}
        self.by_name = {}
        self.options = {}


class FileModel:
    def __init__(self, package, syntax, edition):
        self.package = package
        self.syntax = syntax
        self.edition = edition
        self.options = {}
        self.messages = []
        self.enums = []
        self.by_local = {}
        self.enum_by_local = {}
        self.by_full = {}
        self.enum_by_full = {}

    def envelope(self, name):
        message = self.by_local.get(name)
        if message is None:
            raise CompatError("the schema has no message %s" % name)
        return message


def parse_options(data):
    """An options message as {field number: [(wire type, value), ...]}."""
    if data is None:
        return {}
    result = {}
    for number, wt, value in iter_fields(data):
        result.setdefault(number, []).append((wt, value))
    return result


def parse_field(data):
    fields = fields_of(data)
    field = Field()
    field.name = first_string(fields, 1)
    field.number = first_int(fields, 3, 0)
    field.label = first_int(fields, 4, 1)
    field.type = first_int(fields, 5, 0)
    field.type_name = first_string(fields, 6)
    field.default_value = first_string(fields, 7)
    field.options = parse_options(first_bytes(fields, 8))
    field.oneof_index = first_int(fields, 9, -1)
    field.json_name = first_string(fields, 10)
    field.proto3_optional = first_bool(fields, 17)
    field.repeated = field.label == L_REPEATED
    field.ref = None
    return field


def parse_enum_value(data):
    fields = fields_of(data)
    return first_string(fields, 1), first_int(fields, 2, 0)


def parse_enum(data):
    fields = fields_of(data)
    return {
        "name": first_string(fields, 1),
        "values": [parse_enum_value(v) for _, v in fields.get(2, ())],
        "options": parse_options(first_bytes(fields, 3)),
    }


def parse_message(data):
    fields = fields_of(data)
    return {
        "name": first_string(fields, 1),
        "fields": [parse_field(f) for _, f in fields.get(2, ())],
        "nested": [parse_message(n) for _, n in fields.get(3, ())],
        "enums": [parse_enum(e) for _, e in fields.get(4, ())],
        "oneofs": [first_string(fields_of(o), 1) for _, o in fields.get(8, ())],
        "options": parse_options(first_bytes(fields, 7)),
    }


def parse_file(data):
    fields = fields_of(data)
    return {
        "name": first_string(fields, 1),
        "package": first_string(fields, 2),
        "messages": [parse_message(m) for _, m in fields.get(4, ())],
        "enums": [parse_enum(e) for _, e in fields.get(5, ())],
        "options": parse_options(first_bytes(fields, 8)),
        "syntax": first_string(fields, 12),
        "edition": first_int(fields, 14, 0),
    }


def parse_file_set(data):
    return [parse_file(value) for number, wt, value in iter_fields(data)
            if number == 1 and wt == 2]


def build_model(file_desc):
    model = FileModel(file_desc["package"], file_desc["syntax"],
                      file_desc["edition"])
    model.options = file_desc["options"]

    def add_message(parsed, prefix):
        full = prefix + parsed["name"]
        local = _local(full, model.package)
        msg = Msg(full, local)
        msg.oneofs = list(parsed["oneofs"])
        msg.options = parsed["options"]
        for field in parsed["fields"]:
            msg.fields.append(field)
            msg.by_num[field.number] = field
            msg.by_name[field.name] = field
        model.by_full[full] = msg
        model.by_local[local] = msg
        model.messages.append(msg)
        for nested in parsed["nested"]:
            msg.nested.append(add_message(nested, full + "."))
        for enum in parsed["enums"]:
            msg.enums.append(add_enum(enum, full + "."))
        return msg

    def add_enum(parsed, prefix):
        full = prefix + parsed["name"]
        local = _local(full, model.package)
        enum = Enum(full, local)
        enum.options = parsed["options"]
        for name, number in parsed["values"]:
            number = to_int32(number)
            enum.values.append((name, number))
            enum.by_num[number] = name
            enum.by_name[name] = number
        model.enum_by_full[full] = enum
        model.enum_by_local[local] = enum
        model.enums.append(enum)
        return enum

    base = model.package + "." if model.package else ""
    for parsed in file_desc["messages"]:
        add_message(parsed, base)
    for parsed in file_desc["enums"]:
        add_enum(parsed, base)

    for msg in model.messages:
        for field in msg.fields:
            if field.type == T_MESSAGE:
                field.ref = model.by_full.get(field.type_name.lstrip("."))
                if field.ref is None:
                    raise CompatError(
                        "the type %s is not in the schema; a schema must be "
                        "one file" % field.type_name)
            elif field.type == T_ENUM:
                field.ref = model.enum_by_full.get(field.type_name.lstrip("."))
                if field.ref is None:
                    raise CompatError(
                        "the enum %s is not in the schema; a schema must be "
                        "one file" % field.type_name)
    return model


def _local(full, package):
    if package and full.startswith(package + "."):
        return full[len(package) + 1:]
    return full


def descriptor_bytes(proto):
    proto = os.path.abspath(proto)
    folder = os.path.dirname(proto)
    name = os.path.basename(proto)
    with tempfile.TemporaryDirectory() as tmp:
        out = os.path.join(tmp, "descriptor.bin")
        done = subprocess.run(
            ["protoc", "--descriptor_set_out=" + out, "-I", folder, name],
            capture_output=True,
        )
        if done.returncode != 0:
            raise CompatError(
                "protoc failed on %s: %s"
                % (proto, done.stderr.decode("utf-8", "replace").strip()))
        with open(out, "rb") as handle:
            return handle.read()


def load_model(proto):
    files = parse_file_set(descriptor_bytes(proto))
    if not files:
        raise CompatError("the descriptor set of %s is empty" % proto)
    return build_model(files[0])


def syntax_name(model):
    if model.syntax == "editions":
        return "editions/%s" % EDITION_NAME.get(model.edition, model.edition)
    return model.syntax or "proto2"


# ------------------------------------------------------------- breaking check

def label_of(field):
    if field.repeated:
        return "repeated"
    if field.proto3_optional:
        return "optional"
    if field.label == L_REQUIRED:
        return "required"
    return "singular"


def oneof_of(msg, field):
    if field.oneof_index < 0 or field.proto3_optional:
        return ""
    if field.oneof_index >= len(msg.oneofs):
        return ""
    return msg.oneofs[field.oneof_index]


def local_type(field, model):
    if field.type not in (T_MESSAGE, T_ENUM):
        return ""
    return _local(field.type_name.lstrip("."), model.package)


def allowed_new_option(context, number):
    if DEPRECATED_OPTION.get(context) == number:
        return True
    return (context, number) in WIRE_NEUTRAL_OPTION


def compare_options(context, where, old_options, new_options, findings):
    for number in old_options:
        if number not in new_options:
            findings.append("%s option %d is removed" % (where, number))
        elif new_options[number] != old_options[number]:
            findings.append("%s option %d is changed" % (where, number))
    for number in new_options:
        if number not in old_options and not allowed_new_option(context, number):
            findings.append("%s option %d is new" % (where, number))


def compare_fields(old_msg, new_msg, old_model, new_model, findings):
    for old in old_msg.fields:
        new = new_msg.by_num.get(old.number)
        if new is None:
            same_name = new_msg.by_name.get(old.name)
            if same_name is not None:
                findings.append(
                    "field %s.%s changed number from %d to %d"
                    % (old_msg.local, old.name, old.number, same_name.number))
            else:
                findings.append(
                    "field %s.%s is gone" % (old_msg.local, old.name))
            continue
        if new.name != old.name:
            findings.append(
                "field %s.%d changed name from %s to %s"
                % (old_msg.local, old.number, old.name, new.name))
        if new.json_name != old.json_name:
            findings.append(
                "field %s.%s changed json_name from %s to %s"
                % (old_msg.local, old.name, old.json_name, new.json_name))
        if new.default_value != old.default_value:
            findings.append(
                "field %s.%s changed default from %s to %s"
                % (old_msg.local, old.name, old.default_value,
                   new.default_value))
        if new.type != old.type:
            findings.append(
                "field %s.%s changed type from %s to %s"
                % (old_msg.local, old.name, TYPE_NAME.get(old.type, old.type),
                   TYPE_NAME.get(new.type, new.type)))
        elif old.type in (T_MESSAGE, T_ENUM):
            if local_type(old, old_model) != local_type(new, new_model):
                findings.append(
                    "field %s.%s changed type name from %s to %s"
                    % (old_msg.local, old.name, local_type(old, old_model),
                       local_type(new, new_model)))
        if label_of(new) != label_of(old):
            findings.append(
                "field %s.%s changed label from %s to %s"
                % (old_msg.local, old.name, label_of(old), label_of(new)))
        if oneof_of(new_msg, new) != oneof_of(old_msg, old):
            findings.append(
                "field %s.%s changed oneof from %s to %s"
                % (old_msg.local, old.name, oneof_of(old_msg, old) or "none",
                   oneof_of(new_msg, new) or "none"))
        compare_options("field", "field %s.%s" % (old_msg.local, old.name),
                        old.options, new.options, findings)


def compare_enums(old_model, old_list, new_model, new_list, findings):
    new_by_local = {e.local: e for e in new_list}
    for old in old_list:
        new = new_by_local.get(old.local)
        if new is None:
            findings.append("enum %s is gone" % old.local)
            continue
        new_pairs = set(new.values)
        for name, number in old.values:
            if (name, number) in new_pairs:
                continue
            if name in new.by_name:
                findings.append(
                    "enum value %s.%s changed number from %d to %d"
                    % (old.local, name, number, new.by_name[name]))
            elif number in new.by_num:
                findings.append(
                    "enum value %s.%d changed name from %s to %s"
                    % (old.local, number, name, new.by_num[number]))
            else:
                findings.append(
                    "enum value %s.%s is gone" % (old.local, name))
        compare_options("enum", "enum %s" % old.local,
                        old.options, new.options, findings)


def compare_messages(old_model, old_list, new_model, new_list, findings):
    new_by_local = {m.local: m for m in new_list}
    for old in old_list:
        new = new_by_local.get(old.local)
        if new is None:
            findings.append("message %s is gone" % old.local)
            continue
        compare_fields(old, new, old_model, new_model, findings)
        compare_options("message", "message %s" % old.local,
                        old.options, new.options, findings)


def check_breaking(old_model, new_model):
    findings = []
    if (old_model.syntax, old_model.edition) != (new_model.syntax,
                                                 new_model.edition):
        findings.append("syntax changed from %s to %s"
                        % (syntax_name(old_model), syntax_name(new_model)))
    if old_model.package != new_model.package:
        findings.append("package changed from %s to %s"
                        % (old_model.package, new_model.package))
    compare_options("file", "file", old_model.options, new_model.options,
                    findings)
    compare_messages(old_model, old_model.messages, new_model,
                     new_model.messages, findings)
    compare_enums(old_model, old_model.enums, new_model, new_model.enums,
                  findings)
    return findings


# --------------------------------------------------------------- frame check

def _read_len(data, pos, path):
    try:
        length, pos = read_varint(data, pos)
    except CompatError:
        raise FrameError(path, "bytes left over or cut")
    if length < 0 or pos + length > len(data):
        raise FrameError(path, "bytes left over or cut")
    return length, pos


def _read_varint(data, pos, path):
    try:
        return read_varint(data, pos)
    except CompatError:
        raise FrameError(path, "bytes left over or cut")


def enum_has(enum, value):
    return to_int32(value) in enum.by_num


def _check_packed(chunk, field, path):
    pos = 0
    expected = WIRE[field.type]
    while pos < len(chunk):
        if expected == 0:
            value, pos = _read_varint(chunk, pos, path + [field.wire_name])
            if field.type == T_ENUM and not enum_has(field.ref, value):
                raise FrameError(path + [field.wire_name],
                                 "unknown enum value")
        elif expected == 1:
            if pos + 8 > len(chunk):
                raise FrameError(path + [field.wire_name],
                                 "bytes left over or cut")
            pos += 8
        elif expected == 5:
            if pos + 4 > len(chunk):
                raise FrameError(path + [field.wire_name],
                                 "bytes left over or cut")
            pos += 4
        else:
            raise FrameError(path + [field.wire_name], "wrong wire type")


def decode_message(data, msg, path, depth=0):
    if depth > MAX_DEPTH:
        raise FrameError(path, "nesting too deep")
    seen = set()
    pos = 0
    end = len(data)
    while pos < end:
        try:
            tag, pos = read_varint(data, pos)
        except CompatError:
            raise FrameError(path, "bytes left over or cut")
        number = tag >> 3
        wt = tag & 7
        if number == 0:
            raise FrameError(path, "a field number is 0")
        field = msg.by_num.get(number)
        if field is None:
            raise FrameError(path + [str(number)], "unknown field number")
        seen.add(number)
        expected = WIRE.get(field.type)
        if expected is None:
            raise FrameError(path + [field.wire_name], "unknown field type")
        if wt == 2 and field.repeated and field.type in PACKABLE:
            length, pos = _read_len(data, pos, path + [field.wire_name])
            chunk = data[pos:pos + length]
            pos += length
            _check_packed(chunk, field, path)
            continue
        if wt not in KNOWN_WIRE:
            raise FrameError(path + [field.wire_name],
                             "a wire type %d is not known" % wt)
        if wt != expected:
            raise FrameError(path + [field.wire_name], "wrong wire type")
        if expected == 0:
            value, pos = _read_varint(data, pos, path + [field.wire_name])
            if field.type == T_ENUM and not enum_has(field.ref, value):
                raise FrameError(path + [field.wire_name],
                                 "unknown enum value")
        elif expected == 1:
            if pos + 8 > end:
                raise FrameError(path + [field.wire_name],
                                 "bytes left over or cut")
            pos += 8
        elif expected == 5:
            if pos + 4 > end:
                raise FrameError(path + [field.wire_name],
                                 "bytes left over or cut")
            pos += 4
        elif expected == 2:
            length, pos = _read_len(data, pos, path + [field.wire_name])
            chunk = data[pos:pos + length]
            pos += length
            if field.type == T_MESSAGE:
                decode_message(chunk, field.ref, path + [field.wire_name],
                               depth + 1)
            elif field.type == T_STRING:
                try:
                    chunk.decode("utf-8")
                except UnicodeDecodeError:
                    raise FrameError(path + [field.wire_name], "not UTF-8")
            # bytes hold anything: never decode into them
    return seen


def body_oneof_index(msg):
    for index, name in enumerate(msg.oneofs):
        if name == "body":
            return index
    return -1


def check_frame(frame, direction, model):
    if not frame:
        raise FrameError([], "an empty frame")
    kind = frame[0]
    body = frame[1:]
    if kind == 1:
        name = "ClientMessage" if direction == "client" else "HostMessage"
        envelope = model.envelope(name)
        seen = decode_message(body, envelope, [])
        index = body_oneof_index(envelope)
        if index >= 0:
            has_body = any(
                envelope.by_num.get(number) is not None
                and envelope.by_num[number].oneof_index == index
                and not envelope.by_num[number].proto3_optional
                for number in seen)
            if not has_body:
                raise FrameError([], "an envelope with no body")
    elif kind == 2:
        if len(frame) < 17:
            raise FrameError([], "a terminal frame is under 17 bytes")
        if len(frame) > MAX_TERMINAL:
            raise FrameError([], "a terminal frame is over 65536 bytes")
        flags = frame[1]
        if direction == "client" and not (flags & 1):
            raise FrameError([], "a terminal frame of a client has no input flag")
        if direction == "host" and (flags & 1):
            raise FrameError([], "a terminal frame of a host has the input flag")
        offset = struct.unpack_from("<Q", frame, 8)[0]
        if direction == "client" and (flags & 1) and offset != 0:
            raise FrameError([], "a terminal frame of a client has an offset "
                                 "that is not 0")
    else:
        raise FrameError([], "the frame kind %d is not known" % kind)


def check_frames(model, direction, data):
    findings = []
    pos = 0
    number = 0
    end = len(data)
    while pos < end:
        number += 1
        if pos + 4 > end:
            findings.append((number, "", "a record is cut before its length"))
            break
        length = struct.unpack_from("<I", data, pos)[0]
        pos += 4
        if length < 1 or length > MAX_FRAME:
            findings.append(
                (number, "", "a record length %d is outside 1..1048576" % length))
            break
        if pos + length > end:
            findings.append((number, "", "a record is cut: its length runs past the end"))
            break
        frame = data[pos:pos + length]
        pos += length
        try:
            check_frame(frame, direction, model)
        except FrameError as error:
            findings.append((number, ".".join(error.path), error.reason))
        except RecursionError:
            findings.append((number, "", "nesting too deep"))
    return findings


# ------------------------------------------------------------------ commands

def cmd_breaking(argv):
    old = new = None
    i = 0
    while i < len(argv):
        if argv[i] == "--old" and i + 1 < len(argv):
            if old is not None:
                return usage("breaking: --old given twice")
            old = argv[i + 1]
            i += 2
        elif argv[i] == "--new" and i + 1 < len(argv):
            if new is not None:
                return usage("breaking: --new given twice")
            new = argv[i + 1]
            i += 2
        else:
            return usage("breaking: unknown argument %s" % argv[i])
    if not old or not new:
        return usage("breaking needs --old and --new")
    old_model = load_model(old)
    new_model = load_model(new)
    findings = check_breaking(old_model, new_model)
    for finding in findings:
        print("breaking: %s" % finding, file=sys.stderr)
    return 1 if findings else 0


def cmd_frames(argv):
    schema = direction = path = None
    i = 0
    while i < len(argv):
        if argv[i] == "--schema" and i + 1 < len(argv):
            if schema is not None:
                return usage("frames: --schema given twice")
            schema = argv[i + 1]
            i += 2
        elif argv[i] == "--from" and i + 1 < len(argv):
            if direction is not None:
                return usage("frames: --from given twice")
            direction = argv[i + 1]
            i += 2
        elif argv[i].startswith("--"):
            return usage("frames: unknown argument %s" % argv[i])
        elif path is None:
            path = argv[i]
            i += 1
        else:
            return usage("frames: too many files")
    if not schema or direction not in ("client", "host") or not path:
        return usage("frames needs --schema, --from client|host and a file")
    model = load_model(schema)
    with open(path, "rb") as handle:
        data = handle.read()
    findings = check_frames(model, direction, data)
    for number, field_path, reason in findings:
        if field_path:
            print("frame %d: %s: %s" % (number, field_path, reason),
                  file=sys.stderr)
        else:
            print("frame %d: %s" % (number, reason), file=sys.stderr)
    return 1 if findings else 0


def usage(message=None):
    if message:
        print(message, file=sys.stderr)
    print("usage: proto-compat.py breaking --old <proto> --new <proto>",
          file=sys.stderr)
    print("       proto-compat.py frames --schema <proto> --from client|host <file>",
          file=sys.stderr)
    print("       proto-compat.py selftest", file=sys.stderr)
    return 2


# ------------------------------------------------------------------ selftest

BASE_PROTO = """\
syntax = "proto3";
package st;
option swift_prefix = "PW";

message ClientMessage {
  oneof body {
    Inner inner = 1;
    int32 number = 2;
  }
}

message Inner {
  int32 x = 1;
}

message Lone {
  int32 v = 1;
}

message Holder {
  Lone lone = 1;
  Colour colour = 2;
  int32 gone = 3;
  oneof pick {
    Inner a = 4;
    Inner b = 5;
  }
}

enum Colour {
  COLOUR_UNSPECIFIED = 0;
  COLOUR_RED = 1;
}
"""

FRAME_PROTO = """\
syntax = "proto3";
package stf;

message ClientMessage {
  oneof body {
    Thing thing = 1;
  }
}

message Thing {
  Colour colour = 1;
  int32 num = 2;
  repeated int32 nums = 3;
  bytes blob = 4;
  string text = 5;
}

enum Colour {
  COLOUR_UNSPECIFIED = 0;
  COLOUR_RED = 1;
}
"""

# a schema with nesting, repeated messages and maps, for the checks that the
# frozen schema cannot reach (it has no nested type and no map).
DEEP_PROTO = """\
syntax = "proto3";
package stdp;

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
}

enum Colour {
  COLOUR_UNSPECIFIED = 0;
  COLOUR_RED = 1;
}
"""

# name, the edits, the break that must be named
BREAK_CASES = [
    ("message gone",
     [("message Lone {\n  int32 v = 1;\n}\n\n", ""),
      ("  Lone lone = 1;\n", "  int32 lone = 1;\n")],
     "message Lone is gone"),
    ("enum gone",
     [("enum Colour {\n  COLOUR_UNSPECIFIED = 0;\n  COLOUR_RED = 1;\n}\n", ""),
      ("  Colour colour = 2;\n", "  int32 colour = 2;\n")],
     "enum Colour is gone"),
    ("field gone", [("  int32 gone = 3;\n", "")],
     "field Holder.gone is gone"),
    ("enum value gone", [("  COLOUR_RED = 1;\n", "")],
     "enum value Colour.COLOUR_RED is gone"),
    ("field number changed", [("  int32 gone = 3;\n", "  int32 gone = 30;\n")],
     "field Holder.gone changed number from 3 to 30"),
    ("field name changed", [("  int32 gone = 3;\n", "  int32 gone2 = 3;\n")],
     "field Holder.3 changed name from gone to gone2"),
    ("field type changed", [("  int32 gone = 3;\n", "  uint64 gone = 3;\n")],
     "field Holder.gone changed type from int32 to uint64"),
    ("field type name changed", [("  Lone lone = 1;\n", "  Inner lone = 1;\n")],
     "field Holder.lone changed type name from Lone to Inner"),
    ("field label changed", [("  int32 gone = 3;\n",
                              "  repeated int32 gone = 3;\n")],
     "field Holder.gone changed label from singular to repeated"),
    ("field becomes optional", [("  int32 gone = 3;\n",
                                 "  optional int32 gone = 3;\n")],
     "field Holder.gone changed label from singular to optional"),
    ("field moved to another oneof",
     [("message ClientMessage {\n  oneof body {\n    Inner inner = 1;\n",
       "message ClientMessage {\n  oneof first {\n    Inner inner = 1;\n  }\n"
       "  oneof body {\n")],
     "field ClientMessage.inner changed oneof from body to first"),
    ("enum value number changed", [("  COLOUR_RED = 1;\n",
                                    "  COLOUR_RED = 5;\n")],
     "enum value Colour.COLOUR_RED changed number from 1 to 5"),
    ("enum value name changed", [("  COLOUR_RED = 1;\n",
                                  "  COLOUR_BLUE = 1;\n")],
     "enum value Colour.1 changed name from COLOUR_RED to COLOUR_BLUE"),
    ("package changed", [("package st;", "package st2;")],
     "package changed from st to st2"),
    ("file option changed", [('option swift_prefix = "PW";',
                              'option swift_prefix = "PX";')],
     "file option"),
    ("file option removed", [('option swift_prefix = "PW";\n', "")],
     "file option"),
    ("file option added", [('option swift_prefix = "PW";',
                            'option swift_prefix = "PW";\n'
                            'option java_package = "x";')],
     "file option"),
    ("field json_name changed", [("  int32 gone = 3;\n",
                                  '  int32 gone = 3 [json_name = "other"];\n')],
     "changed json_name"),
    ("enum value with allow_alias",
     [("  COLOUR_RED = 1;\n",
       "  option allow_alias = true;\n  COLOUR_RED = 1;\n  COLOUR_ROUGE = 1;\n")],
     ""),
]

# old, new, the break that must be named. These need a schema that proto3
# cannot hold (a default, a second syntax).
SCHEMA_BREAKS = [
    ("syntax changed",
     'syntax = "proto3";\npackage ss;\nmessage A {\n  int32 a = 1;\n}\n',
     'syntax = "proto2";\npackage ss;\nmessage A {\n  optional int32 a = 1;\n}\n',
     "syntax changed"),
    ("edition changed",
     'syntax = "proto3";\npackage se;\nmessage A {\n  int32 a = 1;\n}\n',
     'edition = "2023";\npackage se;\nmessage A {\n  int32 a = 1'
     ' [features.field_presence = IMPLICIT];\n}\n',
     "syntax changed"),
    ("default changed",
     'syntax = "proto2";\npackage sd;\nmessage A {\n  optional int32 a = 1;\n}\n',
     'syntax = "proto2";\npackage sd;\nmessage A {\n  optional int32 a = 1'
     ' [default = 5];\n}\n',
     "changed default"),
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


def _write(path, text):
    with open(path, "w", encoding="utf-8") as handle:
        handle.write(text)
    return path


def _selftest_breaking(tmp):
    old_path = _write(os.path.join(tmp, "old.proto"), BASE_PROTO)
    old_model = load_model(old_path)

    additive = BASE_PROTO + "\nmessage Extra {\n  int32 z = 1;\n}\n"
    additive = additive.replace("message Inner {\n  int32 x = 1;\n}",
                                "message Inner {\n  int32 x = 1;\n  string y = 2;\n}")
    new_path = _write(os.path.join(tmp, "additive.proto"), additive)
    if check_breaking(old_model, load_model(new_path)):
        raise AssertionError("selftest: an additive change must pass")

    before = BASE_PROTO.replace(
        "message ClientMessage {\n  oneof body {",
        "message ClientMessage {\n  oneof first {\n    Inner extra = 9;\n  }\n"
        "  oneof body {")
    new_path = _write(os.path.join(tmp, "before.proto"), before)
    if check_breaking(old_model, load_model(new_path)):
        raise AssertionError("selftest: a new oneof before an old one must pass")

    # a new `deprecated` option is allowed, and so is a new `packed = false`
    allowed = BASE_PROTO.replace(
        "enum Colour {",
        "enum Colour {\n  option deprecated = true;").replace(
        "  int32 gone = 3;\n",
        "  int32 gone = 3 [deprecated = true];\n")
    new_path = _write(os.path.join(tmp, "allowed.proto"), allowed)
    if check_breaking(old_model, load_model(new_path)):
        raise AssertionError("selftest: a new deprecated option must pass")

    for name, edits, expected in BREAK_CASES:
        edited = BASE_PROTO
        for find, replace in edits:
            if find not in edited:
                raise AssertionError(
                    "selftest: the case %r does not apply" % name)
            edited = edited.replace(find, replace, 1)
        new_path = _write(os.path.join(tmp, "break.proto"), edited)
        findings = check_breaking(old_model, load_model(new_path))
        if expected == "":
            if findings:
                raise AssertionError(
                    "selftest: %s must pass; got %r" % (name, findings))
            continue
        if not any(expected in finding for finding in findings):
            raise AssertionError(
                "selftest: %s is not found; got %r" % (name, findings))

    for name, old_text, new_text, expected in SCHEMA_BREAKS:
        old = _write(os.path.join(tmp, "s_old.proto"), old_text)
        new = _write(os.path.join(tmp, "s_new.proto"), new_text)
        findings = check_breaking(load_model(old), load_model(new))
        if not any(expected in finding for finding in findings):
            raise AssertionError(
                "selftest: %s is not found; got %r" % (name, findings))


def _frame(body, kind=1):
    return bytes([kind]) + body


def _tag(number, wt):
    return _varint((number << 3) | wt)


def _varint(value):
    out = bytearray()
    while True:
        b = value & 0x7F
        value >>= 7
        if value:
            out.append(b | 0x80)
        else:
            out.append(b)
            return bytes(out)


def _ld(number, payload):
    return _tag(number, 2) + _varint(len(payload)) + payload


def _scalar(number, value):
    return _tag(number, 0) + _varint(value)


def _check_ok(model, frame, direction):
    try:
        check_frame(frame, direction, model)
    except FrameError as error:
        raise AssertionError("selftest: a good frame failed: %s"
                             % error.reason)


def _check_bad(model, frame, direction, expected):
    try:
        check_frame(frame, direction, model)
    except FrameError as error:
        if expected not in ".".join(error.path) + " " + error.reason:
            raise AssertionError("selftest: wanted %r, got %r"
                                 % (expected, error.path + [error.reason]))
        return
    raise AssertionError("selftest: the frame must fail with %r" % expected)


def _selftest_frames(tmp):
    path = _write(os.path.join(tmp, "frames.proto"), FRAME_PROTO)
    model = load_model(path)

    good = _ld(1, _scalar(2, 7))
    _check_ok(model, _frame(good), "client")

    # a packed repeated field is valid, and so is the unpacked form
    packed = _ld(1, _ld(3, _varint(1) + _varint(2) + _varint(3)))
    _check_ok(model, _frame(packed), "client")
    unpacked = _ld(1, _scalar(3, 1) + _scalar(3, 2))
    _check_ok(model, _frame(unpacked), "client")

    # bytes hold anything: bytes that look like a message are not decoded
    blob = _ld(1, _ld(4, b"\x08\x01\x02"))
    _check_ok(model, _frame(blob), "client")

    unknown = _ld(1, _scalar(99, 1))
    _check_bad(model, _frame(unknown), "client", "thing.99")

    bad_enum = _ld(1, _scalar(1, 7))
    _check_bad(model, _frame(bad_enum), "client", "colour")

    # a string that is not UTF-8 is refused, as prost and SwiftProtobuf do
    bad_utf8 = _ld(1, _ld(5, b"\xff"))
    _check_bad(model, _frame(bad_utf8), "client", "not UTF-8")

    wrong_wire = _frame(_scalar(1, 1))
    _check_bad(model, wrong_wire, "client", "wrong wire type")

    cut = _frame(_tag(1, 2) + _varint(9) + _scalar(2, 1))
    _check_bad(model, cut, "client", "bytes left over or cut")

    # an envelope with no body is a bad frame
    _check_bad(model, _frame(b""), "client", "no body")


def _selftest_deep(tmp):
    path = _write(os.path.join(tmp, "deep.proto"), DEEP_PROTO)
    model = load_model(path)

    # depth 3: top.deep.mid.<unknown>
    deep = _ld(1, _ld(6, _ld(1, _scalar(99, 1))))
    _check_bad(model, _frame(deep), "client", "top.deep.mid.99")

    # an unknown field in the second element of a repeated message
    repeated = _ld(1, _ld(2, _scalar(2, 5)) + _ld(2, _scalar(99, 1)))
    _check_bad(model, _frame(repeated), "client", "top.nodes.99")

    # a packed enum with an unknown value
    packed = _ld(1, _ld(4, _varint(1) + _varint(77)))
    _check_bad(model, _frame(packed), "client", "top.colours")

    # an enum value below depth 2, plain
    plain = _ld(1, _scalar(3, 77))
    _check_bad(model, _frame(plain), "client", "top.colour")

    # a nesting deeper than 64 is one finding, not a crash
    body = _varint(0)
    for _ in range(200):
        body = _ld(1, body)
    _check_bad(model, _frame(_ld(1, body)), "client", "nesting too deep")


def selftest():
    with tempfile.TemporaryDirectory() as tmp:
        _selftest_breaking(tmp)
        _selftest_frames(tmp)
        _selftest_deep(tmp)
    print("e710_selftest ok")
    return 0


# ---------------------------------------------------------------------- main

def main(argv):
    if len(argv) < 2:
        return usage()
    command = argv[1]
    try:
        if command == "breaking":
            return cmd_breaking(argv[2:])
        if command == "frames":
            return cmd_frames(argv[2:])
        if command == "selftest":
            if len(argv) > 2:
                return usage("selftest takes no argument")
            return selftest()
        return usage("proto-compat: unknown command %s" % command)
    except CompatError as error:
        print("proto-compat: %s" % error, file=sys.stderr)
        return 2
    except OSError as error:
        print("proto-compat: %s" % error, file=sys.stderr)
        return 2
    except AssertionError as error:
        print("proto-compat: selftest failed: %s" % error, file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
