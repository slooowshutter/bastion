// Screenshots of a /phone design: node scripts/phone-shot.mjs p1 [steps.json]
// Shoots the phone alone (?bare). With a steps file (a JSON list of {click|drag|type|wait, ...,"shot":"name"}),
// it acts on the phone and shoots after each step that names a shot. Pictures go to shots/phone/.
import { chromium } from "../../design/explorer/node_modules/playwright/index.mjs";
import { mkdirSync, readFileSync } from "node:fs";

const [id, stepsFile] = process.argv.slice(2);
const port = process.env.PORT ?? 41150;
mkdirSync("shots/phone", { recursive: true });
const browser = await chromium.launch({ channel: "chrome" });
const page = await browser.newPage({ viewport: { width: 520, height: 990 }, deviceScaleFactor: 2 });
page.on("pageerror", (e) => console.log(`page error: ${e.message}`));
page.on("console", (m) => m.type() === "error" && console.log(`console error: ${m.text().slice(0, 300)}`));
await page.goto(`http://localhost:${port}/phone?v=${id}&bare${process.env.MODE === "dark" ? "&mode=dark" : ""}`, { waitUntil: "networkidle" });
await page.waitForTimeout(800);
const screen = page.locator("[data-phone-screen]");
const shoot = async (name) => {
    await screen.screenshot({ path: `shots/phone/${id}${process.env.MODE === "dark" ? "-dark" : ""}-${name}.png` });
    console.log(`shots/phone/${id}${process.env.MODE === "dark" ? "-dark" : ""}-${name}.png`);
};
const steps = stepsFile ? JSON.parse(readFileSync(stepsFile, "utf8")) : [];
if (!steps.length) await shoot("home");
for (const step of steps) {
    try {
        if (step.click) await page.locator(step.click).last().click({ timeout: 3000 });
        if (step.drag) {
            const box = await page.locator(step.drag).first().boundingBox({ timeout: 4000 });
            const y = box.y + box.height / 2, x = box.x + box.width * (step.from ?? 0.5);
            await page.mouse.move(x, y);
            await page.mouse.down();
            for (let i = 1; i <= 12; i++) await page.mouse.move(x + ((step.dx ?? 0) * i) / 12, y + ((step.dy ?? 0) * i) / 12);
            if (!step.hold) await page.mouse.up();
        }
        if (step.type) await page.keyboard.type(step.type);
        if (step.press) await page.keyboard.press(step.press);
        if (step.scroll) await page.locator(step.scroll).first().evaluate((el, dy) => el.scrollBy(0, dy), step.dy ?? 400);
        await page.waitForTimeout(step.wait ?? 500);
        if (step.shot) await shoot(step.shot);
        if (step.hold) await page.mouse.up();
    } catch (e) {
        console.log(`step ${JSON.stringify(step)} failed: ${e.message.split("\n")[0]}`);
    }
}
await browser.close();
