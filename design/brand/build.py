#!/usr/bin/env python3
"""Export the Bastion SVGs in svg/ to png/ and ico/.

Needs rsvg-convert and ImageMagick (brew install librsvg imagemagick).
Run from anywhere: python3 design/brand/build.py

Rule from the brand sheet: the full mark from 64 px, the small mark up to 48 px.
App icons at 64 px and under swap in the small mark (the mark is then 46 px or less).
"""
import re
import shutil
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent
SVG, PNG, ICO = ROOT / "svg", ROOT / "png", ROOT / "ico"
INK = "#171717"  # the dark ink of favicon.svg and the light app icon


def src(name, ink=INK):
    return (SVG / name).read_text().replace("currentColor", ink)


def mark_path(name):
    return re.search(r' d="([^"]+)"', (SVG / name).read_text()).group(1)


FULL, SMALL = mark_path("bastion-mark.svg"), mark_path("bastion-mark-small.svg")


def small_mark(svg):
    assert FULL in svg
    return svg.replace(FULL, SMALL)


def full_bleed(svg):
    # iOS and apple-touch-icon want an opaque square; the system rounds the corners.
    svg = re.sub(r'<path fill="url\(#bg\)" d="[^"]+"/>', '<rect width="1024" height="1024" fill="url(#bg)"/>', svg)
    return re.sub(r'<path stroke="[^"]+" stroke-opacity="[^"]+" stroke-width="3" d="[^"]+" transform="[^"]+"/>', "", svg)


def render(svg, out, width=None, height=None):
    out.parent.mkdir(parents=True, exist_ok=True)
    size = (["-w", str(width)] if width else []) + (["-h", str(height)] if height else [])
    subprocess.run(["rsvg-convert", "-f", "png", *size, "-o", str(out)], input=svg.encode(), check=True)
    return out


def ico(pngs, out):
    out.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(["magick", *map(str, pngs), str(out)], check=True)


def main():
    for d in (PNG, ICO):
        shutil.rmtree(d, ignore_errors=True)

    # Marks: dark ink and white, small silhouette up to 48 px.
    for suffix in ("", "-white"):
        for s in (16, 24, 32, 48):
            render(src(f"bastion-mark-small{suffix}.svg"), PNG / "mark" / f"bastion-mark{suffix}-{s}.png", s)
        for s in (64, 128, 256, 512, 1024):
            render(src(f"bastion-mark{suffix}.svg"), PNG / "mark" / f"bastion-mark{suffix}-{s}.png", s)

    # App icons: rounded tile (macOS, Windows, web) and full-bleed square (iOS, apple-touch-icon).
    tiles = {}
    for suffix in ("", "-light"):
        svg = src(f"bastion-app-icon{suffix}.svg")
        for s in (16, 24, 32, 48, 64):
            tiles[suffix, s] = render(small_mark(svg), PNG / "app-icon" / f"bastion-app-icon{suffix}-{s}.png", s)
        for s in (128, 256, 512, 1024):
            tiles[suffix, s] = render(svg, PNG / "app-icon" / f"bastion-app-icon{suffix}-{s}.png", s)
        render(full_bleed(svg), PNG / "app-icon" / f"bastion-app-icon{suffix}-ios-1024.png", 1024)
    render(full_bleed(src("bastion-app-icon.svg")), PNG / "apple-touch-icon.png", 180)

    # Lockups.
    for suffix in ("", "-white"):
        render(src(f"bastion-lockup{suffix}.svg"), PNG / "lockup" / f"bastion-lockup{suffix}.png", 1600)
        render(src(f"bastion-lockup-stacked{suffix}.svg"), PNG / "lockup" / f"bastion-lockup-stacked{suffix}.png", height=960)

    # ICO: favicon is the bare small mark, like favicon.svg in light mode; the app ico is the dark tile.
    ico([PNG / "mark" / f"bastion-mark-{s}.png" for s in (16, 32, 48)], ICO / "favicon.ico")
    ico([tiles["", s] for s in (16, 24, 32, 48, 64, 128, 256)], ICO / "bastion.ico")


if __name__ == "__main__":
    main()
