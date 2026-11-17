# Bastion brand

The star fort after Vauban's plan of Neuf-Brisach (1698). `sheet.png` shows the whole set.

- `svg/`: the sources. `bastion-mark.svg`, `bastion-mark-small.svg` and the two dark lockups use `currentColor`; the `-white` files are white; `favicon.svg` follows the system theme.
- `png/mark/`: the mark at 16 to 1024 px, dark ink `#171717` and white. 48 px and under use the small mark.
- `png/app-icon/`: the dark and light app icon tile, 16 to 1024 px, plus `-ios-1024` (opaque square for the App Store; iOS rounds the corners).
- `png/apple-touch-icon.png`: 180 px, opaque, for the web.
- `png/lockup/`: horizontal and stacked, dark and white.
- `ico/favicon.ico`: small mark, 16, 32 and 48 px. `ico/bastion.ico`: the dark tile, 16 to 256 px, for Windows.

Web head:

```html
<link rel="icon" href="/favicon.ico" sizes="48x48">
<link rel="icon" href="/favicon.svg" type="image/svg+xml">
<link rel="apple-touch-icon" href="/apple-touch-icon.png">
```

Edit the SVGs, then run `python3 design/brand/build.py` to export the PNG and ICO files again (needs `rsvg-convert` and `magick`).
