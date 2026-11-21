# python shot.py: screenshots of the playground in its main states, plus any page errors.
import sys, pathlib
from playwright.sync_api import sync_playwright

page_url = pathlib.Path(__file__).with_name("playground.html").resolve().as_uri()
states = {
    "1-found": "",
    "2-compose": "sample=1",
    "3-stacks": "sample=2",
    "4-selected": "line=9&branch=postgres_scheme",
    "5-patterns": "tab=patterns&branch=redis_host&line=19",
    "6-full": "tab=full",
    "7-menu": "menu=1",
    "8-every": "sample=3",
}
with sync_playwright() as p:
    b = p.chromium.launch()
    for size in [(1512, 945), (1100, 800)]:
        ctx = b.new_context(viewport={"width": size[0], "height": size[1]}, device_scale_factor=2, color_scheme="dark")
        pg = ctx.new_page()
        errors = []
        pg.on("pageerror", lambda e: errors.append(str(e)))
        pg.on("console", lambda m: errors.append(m.text) if m.type == "error" else None)
        for name, h in states.items():
            if size[0] != 1512 and name not in ("1-found", "5-patterns"):
                continue
            pg.goto(page_url + "#" + h)
            pg.reload()
            pg.wait_for_timeout(250)
            pg.screenshot(path=f"shots/{name}-{size[0]}.png")
        print(size, "errors:", errors or "none")
    b.close()
