// Usage: node shot.mjs v01 [v02 ...]  -> shots/v01.png (1512x945 at 2x, the 14" MacBook default)
import { chromium } from "playwright";
const ids = process.argv.slice(2);
const browser = await chromium.launch({ channel: "chrome" });
const page = await browser.newPage({ viewport: { width: 1512, height: 945 }, deviceScaleFactor: 2 });
const errors = [];
page.on("pageerror", (error) => errors.push(error.message));
page.on("console", (msg) => { if (msg.type() === "error") errors.push(msg.text()); });
for (const id of ids) {
    await page.goto(`http://localhost:4317/test/ide?v=${id}&bare`, { waitUntil: "networkidle" });
    await page.waitForTimeout(700);
    await page.screenshot({ path: `shots/${id}.png` });
    console.log(`shots/${id}.png`);
}
if (errors.length) console.log("ERRORS:\n" + [...new Set(errors)].join("\n"));
await browser.close();
