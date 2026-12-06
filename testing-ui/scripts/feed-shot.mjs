// Screenshots of the Feed tab of a workspace, in one of its designs.
//   node scripts/feed-shot.mjs <design> [--workspace strava] [--theme clay] [--filter agents] [--scroll 600] [--size 1512x945]
// Writes shots/feed/<design>[-<workspace>][-<theme>][-<filter>]-tab.png (the tab at its usual width, in the window)
// and ...-max.png (the tab alone on the whole window, after a double click on it), and prints the page errors.
// Designs: timeline, log, cards, by-chat, report, lanes. The dev server must run on PORT (4318 by default).

import { chromium } from "/Users/marclamy/.local/share/pw/node_modules/playwright/index.mjs";
import { mkdirSync } from "node:fs";

const [design, ...rest] = process.argv.slice(2);
if (!design || design.startsWith("--")) throw new Error("Usage: node scripts/feed-shot.mjs <design> [--workspace <id>] [--theme <id>] [--filter <id>] [--scroll <px>] [--size WxH]");
const option = (name) => {
    const at = rest.indexOf(`--${name}`);
    return at >= 0 ? rest[at + 1] : null;
};
const port = process.env.PORT ?? "4318";
const [width, height] = (option("size") ?? "1512x945").split("x").map(Number);
const workspace = option("workspace");
const theme = option("theme");
const filter = option("filter");
const scroll = Number(option("scroll") ?? 0);
const out = new URL("../shots/feed/", import.meta.url);
mkdirSync(out, { recursive: true });
const name = [design, workspace, theme, filter, scroll ? `at${scroll}` : null].filter(Boolean).join("-");

const browser = await chromium.launch({ channel: "chrome" });
const context = await browser.newContext({ viewport: { width, height }, deviceScaleFactor: 2 });
await context.addInitScript(
    ([id, themeId]) => {
        // Also runs in the sandboxed frames of artifacts, which have no storage.
        if (window !== window.top) return;
        window.localStorage.setItem("workspace-feed.variant", id);
        if (themeId) window.localStorage.setItem("bastion-themes.variant", themeId);
    },
    [design, theme],
);
const tab = await context.newPage();
const errors = [];
tab.on("pageerror", (error) => errors.push(error.message));
tab.on("console", (message) => {
    if (message.type() === "error" && !message.text().includes("404")) errors.push(message.text().slice(0, 300));
});
await tab.goto(`http://localhost:${port}/?show=feed`, { waitUntil: "load" });
if (workspace) {
    await tab.locator(`[data-demo="ws-${workspace}"]`).first().click();
    await tab.evaluate(() => window.__dock?.openFeed());
}
const feed = tab.locator('[data-demo="feed"]').first();
await feed.waitFor({ timeout: 15000 });
if (filter)
    await tab
        .getByRole("tab", { name: new RegExp(`^${filter}`, "i") })
        .first()
        .click();
const scrollFeed = async () => {
    if (!scroll) return;
    await feed.evaluate((root, by) => {
        const scroller = [root, ...root.querySelectorAll("*")].find((element) => element.scrollHeight > element.clientHeight + 4 && getComputedStyle(element).overflowY !== "visible");
        if (scroller) scroller.scrollTop = by;
    }, scroll);
};
await scrollFeed();
await tab.waitForTimeout(700);
await tab.screenshot({ path: new URL(`${name}-tab.png`, out).pathname });
await tab.locator('[data-demo="tab-feed"]').first().dblclick();
await tab.waitForTimeout(700);
await scrollFeed();
await tab.screenshot({ path: new URL(`${name}-max.png`, out).pathname });
console.log(`shots/feed/${name}-tab.png, shots/feed/${name}-max.png`);
if (errors.length) console.log(`Page errors:\n${errors.join("\n")}`);
await browser.close();
