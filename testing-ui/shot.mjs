// Screenshots of one design. Needs `npm run dev` in another shell.
//   node shot.mjs v03          -> shots/v03-chat.png, -code, -search, -files, -model, -wide
//   node shot.mjs v03 chat     -> only that state
// Each design is alone on /preview/<id>, so a broken file of another design cannot break yours.
// Uses the Playwright of design/explorer, so this folder has no extra dependency.
import { chromium } from "../design/explorer/node_modules/playwright/index.mjs";
import { mkdirSync } from "node:fs";

const [id, only] = process.argv.slice(2);
if (!id) {
    console.log("usage: node shot.mjs <id> [state]");
    process.exit(1);
}
mkdirSync("shots", { recursive: true });
const browser = await chromium.launch({ channel: "chrome" });

const click = async (page, selector) => {
    const target = page.locator(selector).first();
    if ((await target.count()) === 0) return console.log(`${id}: nothing matches ${selector}`);
    await target.click({ timeout: 3000 }).catch((error) => console.log(`${id}: could not click ${selector}: ${error.message.split("\n")[0]}`));
};

const states = {
    chat: { size: [1512, 945] },
    code: { size: [1512, 945], act: (page) => click(page, '[title^="Open web/lib/scoring/score-fight.ts at line 15"]') },
    search: { size: [1512, 945], act: (page) => page.keyboard.press("Meta+Shift+F") },
    files: { size: [1512, 945], act: (page) => click(page, '[data-shot="files"]') },
    checks: { size: [1512, 945], act: (page) => click(page, '[data-shot="checks"]') },
    model: { size: [1512, 945], act: (page) => click(page, '[data-shot="model"]') },
    wide: { size: [1728, 1117] },
};

for (const [name, state] of Object.entries(states)) {
    if (only && only !== name) continue;
    const page = await browser.newPage({ viewport: { width: state.size[0], height: state.size[1] }, deviceScaleFactor: 2 });
    page.on("pageerror", (error) => console.log(`${id} ${name}: page error: ${error.message}`));
    page.on("console", (message) => {
        if (message.type() === "error" && !message.text().includes("404")) console.log(`${id} ${name}: console error: ${message.text().slice(0, 300)}`);
    });
    page.on("response", (response) => {
        if (response.status() >= 400 && !response.url().endsWith("favicon.ico")) console.log(`${id} ${name}: ${response.status()} ${response.url()}`);
    });
    await page.goto(`http://localhost:4318/preview/${id}`, { waitUntil: "networkidle", timeout: 120000 });
    await page.evaluate(() => localStorage.clear());
    await page.reload({ waitUntil: "networkidle", timeout: 120000 });
    await page.waitForTimeout(600);
    if (state.act) await state.act(page);
    await page.waitForTimeout(600);
    await page.screenshot({ path: `shots/${id}-${name}.png` });
    await page.close();
    console.log(`shots/${id}-${name}.png`);
}
await browser.close();
