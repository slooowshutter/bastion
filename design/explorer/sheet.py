# Contact sheet of all designs: python3 sheet.py -> shots/all.png
from PIL import Image, ImageDraw, ImageFont
import re, sys
suffix = sys.argv[1] if len(sys.argv) > 1 else ""
names = re.findall(r'id: "(v\d+)", name: "([^"]+)"', open("app/test/ide/variants/index.ts").read())
cols, w, h = 4, 756, 472
font = ImageFont.truetype("/System/Library/Fonts/SFNS.ttf", 22)
sheet = Image.new("RGB", (cols * (w + 24) + 24, ((len(names) + cols - 1) // cols) * (h + 64) + 24), "#0b0b0c")
draw = ImageDraw.Draw(sheet)
for i, (vid, name) in enumerate(names):
    x, y = 24 + (i % cols) * (w + 24), 24 + (i // cols) * (h + 64)
    try:
        im = Image.open(f"shots/{vid}{suffix}.png").convert("RGB").resize((w, h), Image.LANCZOS)
        sheet.paste(im, (x, y + 36))
    except FileNotFoundError:
        pass
    draw.text((x, y + 4), f"{i + 1}. {name}", fill="#e6e6ea", font=font)
sheet.save(f"shots/all{suffix}.png")
print(f"shots/all{suffix}.png", sheet.size)
