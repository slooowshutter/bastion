// Reference screenshots of design 15 for the Mac app (IMPLEMENTATION.md, S0.9).
// Usage: npm run dev (in another shell), then: node shot-v15.mjs
// Output: ../reference/*.png at 1512x945 points, 2x pixels.
import { chromium } from "playwright";
const out = "../reference";
const browser = await chromium.launch({ channel: "chrome" });
const page = await browser.newPage({ viewport: { width: 1512, height: 945 }, deviceScaleFactor: 2 });
const open = async () => {
    await page.goto("http://localhost:4317/test/ide?v=v15&bare", { waitUntil: "networkidle" });
    await page.waitForTimeout(700);
};
await open();
await page.screenshot({ path: `${out}/v15-chat.png` });
for (const tool of ["Terminal", "Files", "Changes", "Checks"]) {
    await open();
    await page.getByRole("navigation", { name: "Tools" }).getByRole("button", { name: tool, exact: true }).click();
    await page.waitForTimeout(500);
    await page.screenshot({ path: `${out}/v15-drawer-${tool.toLowerCase()}.png` });
}
await open();
await page.getByRole("button", { name: "Show all workspaces" }).click();
await page.waitForTimeout(500);
await page.screenshot({ path: `${out}/v15-rail-open.png` });
await browser.close();
console.log("done");
