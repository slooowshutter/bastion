// Pictures of the setup screens: every moment of every variant in Graphite, and one moment of each in Cursor and Clay.
//   PORT=4318 node app/onboarding/shot.mjs [variant] [moment]
// Writes shots/onboarding/<variant>-<n>-<moment>.png and <variant>-<theme>-<moment>.png at 1512 x 945, and prints
// the page errors. The dev server must run on PORT. Uses the Playwright of design/explorer (`npm ci` there once).

import { chromium } from "../../../design/explorer/node_modules/playwright/index.mjs";
import { mkdirSync } from "node:fs";
import { fileURLToPath } from "node:url";

const [onlyVariant, onlyMoment] = process.argv.slice(2);
const port = process.env.PORT ?? "4318";
const out = fileURLToPath(new URL("../../shots/onboarding/", import.meta.url));
mkdirSync(out, { recursive: true });

const variants = ["sheet", "checklist", "stage"];
const moments = ["welcome", "where", "code", "waiting", "paired", "tools", "ready", "project", "chosen"];
const themed = [
    ["cursor", "tools"],
    ["clay", "welcome"],
];

const jobs = variants
    .filter((variant) => !onlyVariant || variant === onlyVariant)
    .flatMap((variant) => [
        ...moments.map((moment, index) => ({ variant, moment, theme: "graphite", file: `${variant}-${index + 1}-${moment}.png` })),
        ...themed.map(([theme, moment]) => ({ variant, moment, theme, file: `${variant}-${theme}-${moment}.png` })),
    ])
    .filter((job) => !onlyMoment || job.moment === onlyMoment);

const browser = await chromium.launch({ channel: "chrome" });
let failed = 0;
for (const job of jobs) {
    const context = await browser.newContext({ viewport: { width: 1512, height: 945 }, deviceScaleFactor: 1 });
    const page = await context.newPage();
    const tag = `${job.variant} ${job.theme} ${job.moment}`;
    page.on("pageerror", (error) => {
        failed += 1;
        console.log(`${tag}: page error: ${error.message}`);
    });
    page.on("console", (message) => {
        if (message.type() === "error" && !message.location()?.url?.includes("favicon")) console.log(`${tag}: console error: ${message.text().slice(0, 300)}`);
    });
    await page.goto(`http://localhost:${port}/onboarding?v=${job.variant}&s=${job.moment}&theme=${job.theme}&bare`, { waitUntil: "networkidle", timeout: 120000 });
    await page.waitForSelector(".ob-root", { timeout: 60000 });
    await page.evaluate(() => document.fonts.ready);
    await page.waitForTimeout(700);
    await page.screenshot({ path: `${out}${job.file}` });
    await context.close();
    console.log(`shots/onboarding/${job.file}`);
}
await browser.close();
process.exit(failed ? 1 : 0);
