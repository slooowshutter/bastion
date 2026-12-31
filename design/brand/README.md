# Bastion brand

[Headland in Apricot](svg/bastion-mark.svg) is the original, full-color icon for
Bastion. Use that SVG for Conductor and other project icons. Use the
[1024 px PNG](png/app-icon/bastion-app-icon-1024.png) where SVG is unsupported.

![Headland and the Bastion wordmark on light and dark backgrounds](sheet.png)

## Exports

Edit the mark in `svg/bastion-mark.svg`. The lettering for horizontal and stacked
logos comes from `svg/bastion-wordmark.svg`. With `rsvg-convert` and ImageMagick
available, run these from the repository root.

```sh
python3 design/brand/build.py
python3 design/brand/build.py --check
```

The check regenerates each asset in memory and reports the first missing or
changed file. Use the same renderer versions for byte-for-byte checks.

- The Mac app uses an Icon Composer layer on an Apricot background. The iPhone
  and web touch icons are opaque squares. Apple applies the corner masks.
- The Apple UI packages use rounded PNGs in app views. The Mac command-line
  build also uses this image in the Dock.
- The web app uses `testing-ui/app/icon.svg`, `favicon.ico` and `apple-icon.png`.
  The ICO contains 16, 32 and 48 px images. The Windows ICO includes sizes
  through 256 px.
- The old small, white and light icon filenames all serve the same full-color
  artwork. Only the lettering changes color in the white logo lockups.
