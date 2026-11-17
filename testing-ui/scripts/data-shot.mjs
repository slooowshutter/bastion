// Screenshots of a Data page: every variant, every state asked, at the two window sizes of the brief.
//   node scripts/data-shot.mjs <page> [--variants a,b] [--states review,join] [--sizes 1512x945,1728x1117] [--picker]
// Writes shots/data/<page>/<variant>[-<state>]-<width>.png and prints the page errors.
// The dev server must run (the workspace Run button, or PORT=55000 npm run dev).

import { chromium } from "/Users/marclamy/.local/share/pw/node_modules/playwright/index.mjs";
import { mkdirSync } from "node:fs";

const [page, ...rest] = process.argv.slice(2);
if (!page) throw new Error("Usage: node scripts/data-shot.mjs <page> [--variants a,b] [--states s1,s2] [--sizes 1512x945] [--picker]");
const option = (name) => {
    const at = rest.indexOf(`--${name}`);
    return at >= 0 ? rest[at + 1] : null;
};
const port = process.env.PORT ?? "55000";
const base = `http://localhost:${port}/data/${page}`;
const sizes = (option("sizes") ?? "1512x945,1728x1117").split(",").map((size) => size.split("x").map(Number));
const states = (option("states") ?? "").split(",").filter(Boolean);
const picker = rest.includes("--picker");
const out = new URL(`../shots/data/${page}/`, import.meta.url);
mkdirSync(out, { recursive: true });

const browser = await chromium.launch({ channel: "chrome" });
const context = await browser.newContext({ deviceScaleFactor: 1 });
const tab = await context.newPage();
const errors = [];
tab.on("pageerror", (error) => errors.push(error.message));
tab.on("console", (message) => message.type() === "error" && !message.location()?.url?.includes("favicon") && errors.push(message.text()));

// The variants come from the page itself: its picker lists them.
await tab.setViewportSize({ width: sizes[0][0], height: sizes[0][1] });
await tab.goto(base, { waitUntil: "networkidle" });
const listed = await tab.evaluate(async () => {
    const button = document.querySelector('[aria-haspopup="listbox"]');
    button?.click();
    await new Promise((resolve) => setTimeout(resolve, 200));
    return [...document.querySelectorAll('[role="option"] .font-medium')].map((element) => element.textContent);
});
const variants = (option("variants") ?? "").split(",").filter(Boolean);
const ids = variants.length ? variants : ["a", "b", "c", "d", "e"];
console.log(`variants in the picker: ${listed.join(", ")}`);

for (const [width, height] of sizes) {
    await tab.setViewportSize({ width, height });
    for (const variant of ids) {
        for (const state of states.length ? states : [null]) {
            const url = `${base}?variant=${variant}${state ? `&state=${state}` : ""}${picker ? "" : "&bare"}`;
            await tab.goto(url, { waitUntil: "networkidle" });
            await tab.waitForTimeout(600);
            const file = new URL(`${variant}${state ? `-${state}` : ""}-${width}.png`, out);
            await tab.screenshot({ path: file.pathname });
            console.log(file.pathname);
        }
    }
}
await browser.close();
if (errors.length) {
    console.log(`\npage errors (${errors.length}):`);
    for (const error of [...new Set(errors)].slice(0, 20)) console.log(`  ${error}`);
}
