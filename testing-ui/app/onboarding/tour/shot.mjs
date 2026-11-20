// Pictures of the tour: each step at its moment in Graphite, steps 1 and 6 in Cursor and Clay, and the hand-off
// from the Get started tab. A step plays from its start and the page stops at its picture moment (`&shot`).
//   PORT=4350 node app/onboarding/tour/shot.mjs [step] [theme]
// Writes shots/onboarding/tour-<n>-<step>.png and tour-<theme>-<n>-<step>.png at 1512 x 945, and prints the page errors.
// The dev server must run on PORT. Uses the Playwright of design/explorer (`npm ci` there once), as onboarding/shot.mjs.

import { chromium } from "../../../../design/explorer/node_modules/playwright/index.mjs";
import { mkdirSync } from "node:fs";
import { fileURLToPath } from "node:url";

const [onlyStep, onlyTheme] = process.argv.slice(2);
const port = process.env.PORT ?? "4350";
const out = fileURLToPath(new URL("../../../shots/onboarding/", import.meta.url));
mkdirSync(out, { recursive: true });

const steps = ["chat", "changes", "terminal", "editor", "palette", "layout"];
const jobs = [
    { step: 1, mark: "handoff", theme: "graphite", file: "tour-0-get-started.png" },
    ...steps.map((name, index) => ({ step: index + 1, mark: "shot", theme: "graphite", file: `tour-${index + 1}-${name}.png` })),
    ...["cursor", "clay"].flatMap((theme) => [1, 6].map((step) => ({ step, mark: "shot", theme, file: `tour-${theme}-${step}-${steps[step - 1]}.png` }))),
].filter((job) => (!onlyStep || String(job.step) === onlyStep || job.mark === onlyStep) && (!onlyTheme || job.theme === onlyTheme));

const browser = await chromium.launch({ channel: "chrome" });
let failed = 0;
for (const job of jobs) {
    const context = await browser.newContext({ viewport: { width: 1512, height: 945 }, deviceScaleFactor: 1 });
    const page = await context.newPage();
    const tag = `${job.theme} step ${job.step} ${job.mark}`;
    page.on("pageerror", (error) => {
        failed += 1;
        console.log(`${tag}: page error: ${error.message}`);
    });
    page.on("console", (message) => {
        if (message.type() === "error" && !message.location()?.url?.includes("favicon")) {
            failed += 1;
            console.log(`${tag}: console error: ${message.text().slice(0, 300)}`);
        }
    });
    await page.goto(`http://localhost:${port}/onboarding/tour?s=${job.step}&theme=${job.theme}&bare&shot=${job.mark}`, { waitUntil: "networkidle", timeout: 120000 });
    await page.evaluate(() => document.fonts.ready);
    await page.waitForSelector("html[data-tour-shot='ready']", { timeout: 60000 });
    // What still moves at the moment (the card, the ring) settles for as long as the page asks.
    await page.waitForTimeout(Number(await page.evaluate(() => document.documentElement.dataset.tourSettle ?? "700")));
    await page.screenshot({ path: `${out}${job.file}` });
    await context.close();
    console.log(`shots/onboarding/${job.file}`);
}
await browser.close();
process.exit(failed ? 1 : 0);
