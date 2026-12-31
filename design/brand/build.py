#!/usr/bin/env python3
"""Build or verify the Headland exports using librsvg and ImageMagick."""
import argparse
import json
import subprocess
from pathlib import Path
from xml.etree import ElementTree

ElementTree.register_namespace("", "http://www.w3.org/2000/svg")

ROOT = Path(__file__).resolve().parent
SVG, PNG, ICO = ROOT / "svg", ROOT / "png", ROOT / "ico"
WEB = ROOT.parents[1] / "testing-ui/app"
MAC = ROOT.parents[1] / "apple/MacApp/Sources"
PHONE = ROOT.parents[1] / "apple/PhoneApp"
COMPOSER = MAC / "BastionApp/AppIcon.icon"
SIZES = (16, 24, 32, 48, 64, 128, 256, 512, 1024)


def render(svg, size, *, stacked=False, opaque=False):
    png = subprocess.check_output(
        ["rsvg-convert", "-h" if stacked else "-w", str(size)], input=svg.encode()
    )
    if opaque:
        png = subprocess.check_output(
            ["magick", "png:-", "-alpha", "off", "-strip", "PNG24:-"], input=png
        )
    return png


def lockup(mark, lettering, stacked):
    if stacked:
        box = 'viewBox="0 0 71.76 84.48" width="215.28" height="253.45"'
        tile = "translate(8.28 0) scale(.552)"
        word = "translate(0 67.23) scale(.6109) translate(-74.5 -18.32)"
    else:
        box = 'viewBox="0 0 187.56 55.2" width="750.23" height="220.8"'
        tile = "scale(.552)"
        word = "translate(-4.4 -4.4)"
    return (f'<svg xmlns="http://www.w3.org/2000/svg" {box} role="img" aria-label="Bastion">\n'
            f'<g transform="{tile}">{mark}</g>\n'
            f'<g transform="{word}">{lettering}</g>\n</svg>\n')


def sheet(mark, horizontal, stacked):
    def row(y, background, ink):
        return (f'<g transform="translate(0 {y})" color="{ink}">'
                f'<rect width="1200" height="360" fill="{background}"/>'
                f'<g transform="translate(60 60) scale(2.4)">{mark}</g>'
                f'<g transform="translate(365 112) scale(.66)">{horizontal}</g>'
                f'<g transform="translate(935 54)">{stacked}</g></g>')

    return ('<svg xmlns="http://www.w3.org/2000/svg" width="1200" height="720">'
            + row(0, "#faf8f4", "#171717") + row(360, "#171717", "#fff") + "</svg>")


def export(write):
    source = (SVG / "bastion-mark.svg").read_text()
    tile = ElementTree.fromstring(source)
    background = tile.find("{*}rect")
    if background is None:
        raise ValueError("The Bastion tile needs a solid background rectangle")
    color = bytes.fromhex(background.attrib["fill"].removeprefix("#"))
    fill = "srgb:" + ",".join(f"{channel / 255:.5f}" for channel in (*color, 255))
    if json.loads((COMPOSER / "icon.json").read_text())["fill"] != {"solid": fill}:
        raise ValueError(f"Set the Icon Composer background to {fill}")

    # Keep the existing download paths. Every standalone mark is the original tile.
    for name in ("bastion-mark-white", "bastion-mark-small", "bastion-mark-small-white",
                 "bastion-app-icon", "bastion-app-icon-light", "favicon"):
        write(SVG / f"{name}.svg", source.encode())
    write(WEB / "icon.svg", source.encode())
    for size in SIZES:
        png = render(source, size)
        for name in ("mark/bastion-mark", "mark/bastion-mark-white",
                     "app-icon/bastion-app-icon", "app-icon/bastion-app-icon-light"):
            write(PNG / f"{name}-{size}.png", png)
        if size == 1024:
            # At the sun's lowest point the gap below the castle must be apricot.
            gap = subprocess.check_output(
                ["magick", "png:-", "-crop", "1x1+512+694", "-depth", "8", "rgb:-"],
                input=png,
            )
            if gap != color:
                raise ValueError("The sun must stay behind the castle in bastion-mark.svg")
            write(MAC / "BastionMacUI/Resources/bastion-mark.png", png)
        if size == 128:
            write(PHONE / "Sources/BastionPhoneUI/Resources/bastion-mark.png", png)

    # Apple masks the square. Icon Composer supplies its own solid background.
    background.attrib.pop("rx")
    square = ElementTree.tostring(tile, encoding="unicode")
    tile.remove(background)
    tile.attrib.update(width="1024", height="1024")
    write(COMPOSER / "Assets/bastion-mark.svg", ElementTree.tostring(tile, encoding="utf-8"))
    ios = render(square, 1024, opaque=True)
    for suffix in ("", "-light"):
        write(PNG / f"app-icon/bastion-app-icon{suffix}-ios-1024.png", ios)
    write(PHONE / "App/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png", ios)
    touch = render(square, 180, opaque=True)
    write(PNG / "apple-touch-icon.png", touch)
    write(WEB / "apple-icon.png", touch)

    mark = source[source.index("<rect "):source.index("</svg>")]
    text = (SVG / "bastion-wordmark.svg").read_text()
    lettering = text[text.index("<path "):text.index("</svg>")]
    horizontal = lockup(mark, lettering, False)
    stacked = lockup(mark, lettering, True)
    for layout, svg in (("", horizontal), ("-stacked", stacked)):
        for suffix, ink in (("", "currentColor"), ("-white", "#fff")):
            name = f"bastion-lockup{layout}{suffix}"
            logo = svg.replace("currentColor", ink)
            write(SVG / f"{name}.svg", logo.encode())
            png = render(logo.replace("currentColor", "#171717"), 960 if layout else 1600,
                         stacked=bool(layout))
            write(PNG / f"lockup/{name}.png", png)
    write(ROOT / "sheet.png", render(sheet(mark, horizontal, stacked), 1200))

    for name, sizes in (("favicon", (16, 32, 48)), ("bastion", SIZES[:7])):
        files = [PNG / f"mark/bastion-mark-{size}.png" for size in sizes]
        ico = subprocess.check_output(["magick", *files, "ico:-"])
        write(ICO / f"{name}.ico", ico)
        if name == "favicon":
            write(WEB / "favicon.ico", ico)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="Fail on missing or stale exports.")
    args = parser.parse_args()

    def write(path, data):
        if path.is_file() and path.read_bytes() == data:
            return
        if args.check:
            raise SystemExit(f"Missing or stale asset: {path}")
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)

    export(write)


if __name__ == "__main__":
    main()
