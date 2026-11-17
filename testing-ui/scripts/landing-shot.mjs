// Screenshots of the landing page at chosen moments of its tour.
//   node scripts/landing-shot.mjs <variant> [--at hero:0,approve:0.1,approve:0.9] [--theme clay] [--size 1512x945] [--wait 2200] [--free]
// Each moment is <chapter>:<progress 0..1 through its pinned scroll>. Without --at: the start, middle and end of every chapter.
// Writes shots/landing/<variant>[-<theme>]-<chapter>-<percent>[-<width>].png and prints the page errors.
// The dev server must run on PORT (4318 by default).

import { chromium } from "/Users/marclamy/.local/share/pw/node_modules/playwright/index.mjs";
import { mkdirSync } from "node:fs";

const [variant, ...rest] = process.argv.slice(2);
if (!variant) throw new Error("Usage: node scripts/landing-shot.mjs <variant> [--at chapter:progress,...] [--theme id] [--size WxH] [--wait ms] [--free]");
const option = (name) => {
    const at = rest.indexOf(`--${name}`);
    return at >= 0 ? rest[at + 1] : null;
};
const port = process.env.PORT ?? "4318";
const [width, height] = (option("size") ?? "1512x945").split("x").map(Number);
const theme = option("theme");
const wait = Number(option("wait") ?? 2200);
const out = new URL("../shots/landing/", import.meta.url);
mkdirSync(out, { recursive: true });

const browser = await chromium.launch({ channel: "chrome" });
const context = await browser.newContext({ deviceScaleFactor: 1, viewport: { width, height } });
if (theme) await context.addInitScript((id) => window.localStorage.setItem("pitwall-themes.variant", id), theme);
const tab = await context.newPage();
const errors = [];
tab.on("pageerror", (error) => errors.push(error.message));
tab.on("console", (message) => message.type() === "error" && !message.location()?.url?.includes("favicon") && errors.push(message.text()));

await tab.goto(`http://localhost:${port}/landing?v=${variant}&bare`, { waitUntil: "networkidle" });
// The app in its frame answers when its bridge is up.
await tab.waitForFunction(() => document.querySelector("iframe")?.contentWindow?.__demo, null, { timeout: 90000 });
await tab.waitForTimeout(1200);

let moments = (option("at") ?? "").split(",").filter(Boolean).map((item) => item.split(":"));
if (!moments.length) {
    const ids = await tab.evaluate(() => [...document.querySelectorAll("[data-chapter]")].map((element) => element.dataset.chapter));
    moments = ids.flatMap((id) => [[id, "0"], [id, "0.5"], [id, "0.97"]]);
}

if (rest.includes("--free")) {
    await tab.getByRole("button", { name: /try it yourself/i }).first().click();
    await tab.waitForTimeout(1200);
    await tab.screenshot({ path: new URL(`${variant}-free.png`, out).pathname });
    // Back to the tour for the moments that follow.
    await tab.keyboard.press("Escape");
    await tab.waitForTimeout(900);
}

for (const [chapter, progress] of moments) {
    const found = await tab.evaluate(
        ([id, p]) => {
            const box = document.querySelector("[data-tour-scroller]");
            const section = document.querySelector(`[data-chapter="${id}"]`);
            if (!box || !section) return false;
            const top = section.getBoundingClientRect().top - box.getBoundingClientRect().top + box.scrollTop;
            box.scrollTop = top + Number(p) * Math.max(1, section.offsetHeight - box.clientHeight) + 2;
            return true;
        },
        [chapter, progress],
    );
    if (!found) {
        console.log(`no chapter "${chapter}"`);
        continue;
    }
    await tab.waitForTimeout(wait);
    const file = new URL(`${variant}${theme ? `-${theme}` : ""}-${chapter}-${String(Math.round(Number(progress) * 100)).padStart(3, "0")}${width === 1512 ? "" : `-${width}`}.png`, out);
    await tab.screenshot({ path: file.pathname });
    console.log(file.pathname);
}
await browser.close();
if (errors.length) {
    console.log(`\npage errors (${errors.length}):`);
    for (const error of [...new Set(errors)].slice(0, 20)) console.log(`  ${error}`);
}
