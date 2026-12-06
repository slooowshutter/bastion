// Proves the live pages of Dashboard, Artifacts: node tests/dashboard/artifacts.mjs [--theme clay] [--shots]
// The thumbnails of live pages show real numbers, a live page opens with what it reads beside it and every call it
// made, turning a read off makes the page say so and Bastion offers to turn it on, a page of the agents reads them, a
// page of pull requests opens a workspace, the switch holds across reloads, and a page that only shows (no reads) has
// no panel. --shots also writes shots/dashboard/artifacts-<moment>[-<theme>].png. Exits with code 1 on any failure.
// The dev server must run on PORT (4318).

import { chromium } from "/Users/marclamy/.local/share/pw/node_modules/playwright/index.mjs";

const args = process.argv.slice(2);
const option = (name) => (args.includes(`--${name}`) ? args[args.indexOf(`--${name}`) + 1] : null);
const theme = option("theme");
const shots = args.includes("--shots");
const port = process.env.PORT ?? "4318";
const failures = [];
const check = (ok, what) => {
    console.log(`${ok ? "ok  " : "FAIL"} ${what}`);
    if (!ok) failures.push(what);
};

const browser = await chromium.launch({ channel: "chrome" });
const context = await browser.newContext({ deviceScaleFactor: 1, viewport: { width: 1512, height: 945 } });
// The script runs in every frame: an artifact's closed frame has no storage, so only the window sets the theme.
await context.addInitScript((id) => {
    if (window.top !== window) return;
    // A fresh start once; a reload keeps what the test turned off.
    if (!window.sessionStorage.getItem("artifacts-test")) {
        window.sessionStorage.setItem("artifacts-test", "1");
        window.localStorage.removeItem("testing-ui.artifact-reads.off");
        window.localStorage.removeItem("testing-ui.artifacts.saved");
    }
    if (id) window.localStorage.setItem("bastion-themes.variant", id);
}, theme);
const tab = await context.newPage();
const errors = [];
tab.on("pageerror", (error) => errors.push(error.message));
tab.on("console", (message) => message.type() === "error" && !message.text().includes("404") && errors.push(message.text()));
const shot = async (name) => {
    if (!shots) return;
    await tab.waitForTimeout(500);
    await tab.screenshot({ path: new URL(`../../shots/dashboard/artifacts-${name}${theme ? `-${theme}` : ""}.png`, import.meta.url).pathname });
};
const viewer = tab.getByRole("dialog");
const page = viewer.frameLocator("iframe").first();
const panel = viewer.locator('[data-demo="artifact-reads"]');
const tile = (id) => tab.locator(`[data-dashboard-page="artifacts"] [data-artifact="${id}"]`);
const openTile = async (id) => {
    await tile(id).getByRole("button", { name: /^Open/ }).first().click();
    await viewer.waitFor();
};
const close = async () => {
    await viewer.getByRole("button", { name: "Close" }).click();
    await viewer.waitFor({ state: "detached" });
};
const toast = async () => (await tab.locator("[role=status]").allInnerTexts()).join(" | ");
const waitText = (locator, text) => locator.filter({ hasText: text }).first().waitFor({ timeout: 8000 }).catch(() => {});

await tab.goto(`http://localhost:${port}/dashboard?page=artifacts&bare`, { waitUntil: "networkidle" });

// The thumbnails of live pages read Bastion too.
const thumb = tile("fitfight-glance").frameLocator("iframe");
await waitText(thumb.locator("#people"), "2,410");
check((await thumb.locator("#people").innerText()) === "2,410", "the thumbnail of FitFight at a glance shows 2,410 people, read from Production");
check((await tile("fitfight-glance").innerText()).includes("Live"), "a live page says Live on its tile");
await shot("grid");

// A live page at full size, with what it reads beside it.
await openTile("fitfight-glance");
await waitText(page.locator("#people"), "2,410");
check((await page.locator("#people").innerText()) === "2,410", "at full size it counts 2,410 people");
check((await page.locator("#active").innerText()) === "90", "and 90 fights going on");
check((await page.locator(".month").count()) === 12, "and draws 12 months of sign ups");
check((await panel.innerText()).includes("fitfight on Production"), "beside it: it reads fitfight on Production");
await tab.waitForTimeout(300);
check((await panel.locator("ol li").count()) === 3, "and the 3 calls it made");
check((await panel.locator("ol li").first().innerText()).includes("select"), "each call shows its query");
await shot("glance");

// Turned off: the page says why, Bastion offers to turn it on.
await panel.getByRole("switch").click();
await waitText(page.locator("#when"), "may not read");
check((await page.locator("#when").innerText()).includes("may not read fitfight on Production"), "turned off, the page says it may not read Production");
await tab.waitForTimeout(300);
check((await panel.locator("ol li").count()) === 3 && (await panel.locator("ol li").first().innerText()).includes("Refused"), "its 3 new calls are refused, the old ones are gone");
check((await panel.getByRole("alert").innerText()).includes("asked for fitfight on Production, which you turned off"), "Bastion says what it asked for");
await shot("refused");
await close();
await tab.reload({ waitUntil: "networkidle" });
await waitText(tile("fitfight-glance").frameLocator("iframe").locator("#when"), "may not read");
check((await tile("fitfight-glance").frameLocator("iframe").locator("#when").innerText()).includes("may not read"), "the switch holds after a reload, in the thumbnail too");
await openTile("fitfight-glance");
await panel.getByRole("alert").waitFor({ timeout: 8000 }).catch(() => {});
await panel.getByRole("alert").getByRole("button", { name: "Turn it on" }).click();
await waitText(page.locator("#people"), "2,410");
check((await page.locator("#people").innerText()) === "2,410", "Turn it on: the page reads again");
check((await panel.getByRole("alert").count()) === 0, "and the alert leaves");
await close();

// The agents, and a pull request that opens its workspace.
await openTile("agents-today");
await page.locator("#rows tr").first().waitFor({ timeout: 8000 }).catch(() => {});
check((await page.locator("#rows tr").count()) >= 5, "Agents today lists the agents that cost something today");
check((await page.locator("#total").innerText()).startsWith("$"), "and adds up what they cost");
await shot("agents");
await close();
await openTile("review-queue");
await page.locator(".row").first().waitFor({ timeout: 8000 }).catch(() => {});
check((await page.locator(".row").count()) === 3, "Waiting for review lists the 3 pull requests in review");
await page.locator(".row").first().click();
await waitText(page.locator(".row").first(), "Opened in Bastion");
check((await page.locator(".row").first().innerText()).includes("Opened in Bastion"), "a click opens the workspace");
check((await toast()).includes("Opened the workspace"), "Bastion says which workspace it opened");
await shot("review");
await close();

// A page that only shows has no panel.
await openTile("schema");
await tab.waitForTimeout(400);
check((await panel.count()) === 0, "a page that reads nothing has no panel beside it");
await close();

check(errors.length === 0, `no page error${errors.length ? `: ${[...new Set(errors)].slice(0, 3).join(" | ")}` : ""}`);
await browser.close();
if (failures.length) {
    console.log(`\n${failures.length} failed`);
    process.exit(1);
}
console.log("\nall passed");
