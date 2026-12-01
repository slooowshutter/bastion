// Screenshots of a Dashboard page, alone in its window, in a theme and at the sizes asked.
//   node scripts/dashboard-shot.mjs <page> [--theme clay] [--sizes 1512x945,900x900] [--scroll 800] [--wait 900]
// Writes shots/dashboard/<page>[-<theme>]-<width>[-at<scroll>].png and prints the page errors.
// --scroll moves the page's own scroller down by that many pixels first, to see what is below the fold.
// The dev server must run on PORT (4318 by default).

import { chromium } from "/Users/marclamy/.local/share/pw/node_modules/playwright/index.mjs";
import { mkdirSync } from "node:fs";

const [page, ...rest] = process.argv.slice(2);
if (!page || page.startsWith("--")) throw new Error("Usage: node scripts/dashboard-shot.mjs <page> [--theme <id>] [--sizes 1512x945,900x900] [--scroll 800] [--wait 900]");
const option = (name) => {
    const at = rest.indexOf(`--${name}`);
    return at >= 0 ? rest[at + 1] : null;
};
const port = process.env.PORT ?? "4318";
const theme = option("theme");
const sizes = (option("sizes") ?? "1512x945,900x900").split(",").map((size) => size.split("x").map(Number));
const wait = Number(option("wait") ?? 900);
const scroll = Number(option("scroll") ?? 0);
const out = new URL("../shots/dashboard/", import.meta.url);
mkdirSync(out, { recursive: true });

const browser = await chromium.launch({ channel: "chrome" });
const context = await browser.newContext({ deviceScaleFactor: 1 });
// The theme picker reads its choice from localStorage when the page loads.
if (theme) await context.addInitScript((id) => window.localStorage.setItem("bastion-themes.variant", id), theme);
const tab = await context.newPage();
const errors = [];
tab.on("pageerror", (error) => errors.push(error.message));
tab.on("console", (message) => message.type() === "error" && !message.location()?.url?.includes("favicon") && errors.push(message.text()));

for (const [width, height] of sizes) {
    await tab.setViewportSize({ width, height });
    await tab.goto(`http://localhost:${port}/dashboard?page=${page}&bare`, { waitUntil: "networkidle" });
    await tab.waitForTimeout(wait);
    if (scroll) {
        await tab.evaluate((top) => document.querySelector("[data-dashboard-page]")?.scrollTo({ top }), scroll);
        await tab.waitForTimeout(400);
    }
    const file = new URL(`${page}${theme ? `-${theme}` : ""}-${width}${scroll ? `-at${scroll}` : ""}.png`, out);
    await tab.screenshot({ path: file.pathname });
    console.log(file.pathname);
}
await browser.close();
if (errors.length) {
    console.log(`\npage errors (${errors.length}):`);
    for (const error of [...new Set(errors)].slice(0, 20)) console.log(`  ${error}`);
}
