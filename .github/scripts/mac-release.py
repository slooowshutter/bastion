#!/usr/bin/env python3
"""The number and the feed of a release of the Mac app (CONTRACTS-25.md 1.3, 2.6).

  mac-release.py number                           reads tag names on standard input, one a line, and
                                                  prints N: the highest `mac-<digits>` plus one, or 1
  mac-release.py appcast <N> <notes> <signature>  prints appcast.xml. <notes> is the file of the
                                                  release's notes, <signature> what `sign_update`
                                                  printed: sparkle:edSignature="..." length="..."
  mac-release.py selftest

The standard library only: the workflow runs it before anything is installed.
"""
import email.utils
import os
import re
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET

REPO = "https://github.com/slooowshutter/bastion"
SPARKLE = "http://www.andymatuschak.org/xml-namespaces/sparkle"
# LSMinimumSystemVersion, in the three parts that Sparkle asks for.
MINIMUM_SYSTEM = "14.0.0"


class ReleaseError(Exception):
    """A reason to stop the release. It is printed as it is."""


def number(tags):
    """N: the highest `mac-<digits>` among `tags`, plus one. 1 when there is none."""
    found = [int(m.group(1)) for tag in tags if (m := re.fullmatch(r"mac-([0-9]+)", tag.strip()))]
    return max(found, default=0) + 1


def signature(printed):
    """The EdDSA signature and the length of the archive, from what `sign_update` printed."""
    signed = re.search(r'sparkle:edSignature="([^"]+)"', printed)
    if not signed:
        raise ReleaseError("sign_update printed no sparkle:edSignature")
    length = re.search(r'(?<![:\w])length="([0-9]+)"', printed)
    if not length:
        raise ReleaseError("sign_update printed no length")
    return signed.group(1), length.group(1)


def appcast(n, notes, printed, now=None):
    """The feed of `mac-<n>`, as UTF-8 bytes: one RSS channel with one item.

    `now` is the time of the run in seconds; the current time when it is None.
    """
    if not re.fullmatch(r"[1-9][0-9]*", str(n)):
        raise ReleaseError(f"the number {n!r} is not a positive integer")
    edsignature, length = signature(printed)

    def sparkle(name):
        return f"{{{SPARKLE}}}{name}"

    ET.register_namespace("sparkle", SPARKLE)
    rss = ET.Element("rss", {"version": "2.0"})
    channel = ET.SubElement(rss, "channel")
    ET.SubElement(channel, "title").text = "Bastion for Mac"
    item = ET.SubElement(channel, "item")
    ET.SubElement(item, "title").text = f"Bastion {n}"
    ET.SubElement(item, "pubDate").text = email.utils.formatdate(now, usegmt=True)
    ET.SubElement(item, sparkle("version")).text = str(n)
    ET.SubElement(item, sparkle("shortVersionString")).text = str(n)
    ET.SubElement(item, sparkle("minimumSystemVersion")).text = MINIMUM_SYSTEM
    ET.SubElement(item, sparkle("fullReleaseNotesLink")).text = f"{REPO}/releases/tag/mac-{n}"
    # XML text, not CDATA: a note may hold "]]>".
    ET.SubElement(item, "description", {sparkle("format"): "plain-text"}).text = notes
    ET.SubElement(
        item,
        "enclosure",
        {
            "url": f"{REPO}/releases/download/mac-{n}/Bastion-{n}.zip",
            "length": length,
            "type": "application/octet-stream",
            sparkle("edSignature"): edsignature,
        },
    )
    ET.indent(rss)
    return ET.tostring(rss, encoding="utf-8", xml_declaration=True) + b"\n"


def main(argv):
    command = argv[1] if len(argv) > 1 else ""
    try:
        if command == "number" and len(argv) == 2:
            print(number(sys.stdin.read().splitlines()))
        elif command == "appcast" and len(argv) == 5:
            with open(argv[3], encoding="utf-8") as file:
                notes = file.read()
            sys.stdout.buffer.write(appcast(argv[2], notes, argv[4]))
        elif command == "selftest" and len(argv) == 2:
            return selftest()
        else:
            print(__doc__, file=sys.stderr)
            return 2
    except (ReleaseError, OSError) as error:
        print(f"mac-release.py: {error}", file=sys.stderr)
        return 1
    return 0


def selftest():
    """The cases of tasks/part25.md section 3."""
    bad = []

    def check(label, got, want):
        if got != want:
            bad.append(f"{label}: got {got!r}, want {want!r}")

    def run(*args, stdin=""):
        return subprocess.run([sys.executable, os.path.abspath(__file__), *args], input=stdin, capture_output=True, text=True)

    # The number.
    check("number, no tag", number([]), 1)
    check("number, mixed tags", number(["mac-1", "mac-12", "v40", "mac-x", "mac-007"]), 13)
    done = run("number", stdin="mac-1\nmac-12\nv40\nmac-x\nmac-007\n")
    check("number, from standard input", (done.returncode, done.stdout), (0, "13\n"))

    # The feed: a plain case, through the command line as the workflow runs it.
    printed = 'sparkle:edSignature="c2lnbmF0dXJl+/=" length="61234567"\n'
    moment = 1796137200  # Tue, 01 Dec 2026 15:00:00 GMT
    sp = "{" + SPARKLE + "}"
    with tempfile.TemporaryDirectory() as folder:
        notes_file = os.path.join(folder, "notes.md")
        with open(notes_file, "w", encoding="utf-8") as file:
            file.write("- First change\n- Second change\n")
        done = run("appcast", "13", notes_file, printed)
        check("appcast, status", (done.returncode, done.stderr), (0, ""))
        missing_signature = run("appcast", "13", notes_file, 'length="61234567"')
        check("no signature, status", missing_signature.returncode, 1)
        check("no signature, reason", "no sparkle:edSignature" in missing_signature.stderr, True)
        missing_length = run("appcast", "13", notes_file, 'sparkle:edSignature="c2lnbmF0dXJl"')
        check("no length, status", missing_length.returncode, 1)
        check("no length, reason", "no length" in missing_length.stderr, True)
    try:
        root = ET.fromstring(done.stdout.encode("utf-8"))
    except ET.ParseError as error:
        bad.append(f"appcast, parse: {error}")
        root = ET.Element("rss")
    check("the Sparkle namespace", f'xmlns:sparkle="{SPARKLE}"' in done.stdout, True)
    item = root.find("channel/item")
    if item is None:
        bad.append("appcast: no channel/item")
        item = ET.Element("item")
    check("title", item.findtext("title"), "Bastion 13")
    check("version", item.findtext(sp + "version"), "13")
    check("shortVersionString", item.findtext(sp + "shortVersionString"), "13")
    check("minimumSystemVersion", item.findtext(sp + "minimumSystemVersion"), "14.0.0")
    check("fullReleaseNotesLink", item.findtext(sp + "fullReleaseNotesLink"), f"{REPO}/releases/tag/mac-13")
    description = item.find("description")
    check("description, format", None if description is None else description.get(sp + "format"), "plain-text")
    check("description, text", item.findtext("description"), "- First change\n- Second change\n")
    enclosure = item.find("enclosure")
    attributes = {} if enclosure is None else enclosure.attrib
    check("enclosure, url", attributes.get("url"), f"{REPO}/releases/download/mac-13/Bastion-13.zip")
    check("enclosure, length", attributes.get("length"), "61234567")
    check("enclosure, type", attributes.get("type"), "application/octet-stream")
    check("enclosure, edSignature", attributes.get(sp + "edSignature"), "c2lnbmF0dXJl+/=")
    try:
        email.utils.parsedate_to_datetime(item.findtext("pubDate") or "")
    except (TypeError, ValueError) as error:
        bad.append(f"pubDate is not RFC 2822: {error}")
    fixed = ET.fromstring(appcast(13, "", printed, now=moment)).findtext("channel/item/pubDate")
    check("pubDate, the time of the run", fixed, "Tue, 01 Dec 2026 15:00:00 GMT")

    # Notes that XML must escape come back the same.
    hard = 'Fix <b>bold</b> & "quotes" in ]]> a note\n- second line'
    back = ET.fromstring(appcast(2, hard, printed, now=moment)).findtext("channel/item/description")
    check("notes with <, &, ]]> and a quote", back, hard)

    # The two values of sign_update's line, in either order.
    check("signature", signature(printed), ("c2lnbmF0dXJl+/=", "61234567"))
    check("signature, other order", signature('length="5" sparkle:edSignature="QUJD"'), ("QUJD", "5"))
    for label, text in (("a number that is not one", "x"), ("zero", "0")):
        try:
            appcast(text, "", printed)
            bad.append(f"{label}: no error")
        except ReleaseError:
            pass

    if bad:
        print("mac-release selftest FAILED:\n  " + "\n  ".join(bad))
        return 1
    print("mac-release selftest: every case passed")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
