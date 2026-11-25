// Proves the Security page of Home: node tests/dashboard/security.mjs [--shots]
// The page list counts in red the holes to fix now; the groups come in the order of TODO.md 54 (exploited, then
// reached, then EPSS, then severity); the exploited row opens on its CISA callout; "Fix all" opens a draft PR for each
// and takes along what the same update closes; "Fix in both" does one package in two projects; Ignore, Merge and the
// watch switch move rows where they belong. --shots also writes shots/dashboard/security-<moment>.png.
// Exits with code 1 on any failure. The dev server must run on PORT (4318).

import { chromium } from "/Users/marclamy/.local/share/pw/node_modules/playwright/index.mjs";

const shots = process.argv.includes("--shots");
const port = process.env.PORT ?? "4318";
const failures = [];
const check = (ok, what) => {
    console.log(`${ok ? "ok  " : "FAIL"} ${what}`);
    if (!ok) failures.push(what);
};

const browser = await chromium.launch({ channel: "chrome" });
const open = async (width) => {
    const context = await browser.newContext({ deviceScaleFactor: 2, viewport: { width, height: 945 } });
    await context.addInitScript(() => window.localStorage.setItem("testing-ui.layout", "notion"));
    const tab = await context.newPage();
    const errors = [];
    tab.on("pageerror", (error) => errors.push(error.message));
    tab.on("console", (message) => message.type() === "error" && !message.text().includes("404") && errors.push(message.text()));
    await tab.goto(`http://localhost:${port}/dashboard?page=security&bare`, { waitUntil: "networkidle" });
    await tab.locator('[data-dashboard-page="security"]').waitFor();
    await tab.waitForTimeout(900);
    return { tab, errors, context };
};
const shot = async (tab, name) => {
    if (!shots) return;
    await tab.waitForTimeout(450);
    await tab.screenshot({ path: new URL(`../../shots/dashboard/security-${name}.png`, import.meta.url).pathname });
};

const { tab, errors, context } = await open(1512);
const page = tab.locator('[data-dashboard-page="security"]');
const row = (id) => page.locator(`[data-alert="${id}"]`);
const groupIds = (label) => page.locator(`section:has(> button:has-text("${label}")) [data-alert]`).evaluateAll((rows) => rows.map((item) => item.dataset.alert));
const badge = () => tab.locator('[data-demo="dash-nav-security"]').getAttribute("aria-label");
const settle = () => tab.waitForTimeout(400);

// 1. The count and the order.
check((await badge()) === "Security, 2 to fix now", "the page list counts 2 holes to fix now, in red");
check((await groupIds("Act now")).join() === "pitlane-next,fitfight-next", "Act now: the exploited one first, then critical and reached");
check((await groupIds("This week")).join() === "voice-ws,fitfight-sharp", "This week: reached, by the chance of an exploit");
check((await groupIds("Not reached")).join() === "pitlane-ws,bastion-postcss,voice-axios", "Not reached, by the chance of an exploit");
check((await groupIds("In review")).join() === "blend-hono", "In review: the hono PR");
check((await page.locator('section:has(> button:has-text("Done")) > button').getAttribute("aria-expanded")) === "false", "Done starts folded");
const top = await page.locator('[data-demo="security-top"]').boundingBox();
check(top !== null && top.y < 200, "the page opens at its top");
await shot(tab, "page");

// 2. The exploited row is open, with CISA's callout and the real advisory.
const pitlane = await row("pitlane-next").innerText();
check(pitlane.includes("Exploited in the wild") && pitlane.includes("CVE-2025-55182") && pitlane.includes("GHSA-9qr9-h5gf-34mp"), "the exploited row opens on CISA's callout and the advisory");
check(pitlane.includes("higher than 99.9% of all CVEs"), "the EPSS rank reads right");
check(pitlane.includes("And 30 more"), "35 advisories: 5 listed, 30 counted");
await row("pitlane-next").scrollIntoViewIfNeeded();
await shot(tab, "exploited");

// 3. The sizes of fixes: hono's guess and the real Bastion override.
await row("blend-hono").locator("button[aria-expanded]").first().click();
await settle();
const hono = await row("blend-hono").innerText();
check(hono.includes("1 to 3 lines in 1 file") && hono.includes('app.get("/static/*"'), "hono's fix shows its guess and the line it changes");
check(hono.includes("2 lines of code, guessed 1 to 3"), "the PR shows the real count next to the guess");
await row("blend-hono").scrollIntoViewIfNeeded();
await shot(tab, "lines");

// 4. Fix all 2: a draft PR each, the sharp alert rides with FitFight's next, the count drops to 0.
await page.getByRole("button", { name: "Fix all 2" }).click();
await settle();
check((await groupIds("Act now")).length === 0, "Fix all empties Act now");
check((await groupIds("In review")).includes("fitfight-sharp"), "sharp goes along with FitFight's next");
check((await badge()) === null && !(await tab.locator('[data-demo="dash-nav-security"]').innerText()).match(/\d/), "the page list count is gone");
check((await row("pitlane-next").innerText()).includes("Gate running"), "the gate runs");
await tab.waitForTimeout(4600);
check((await row("pitlane-next").innerText()).includes("PR #23 ready"), "the gate passes and the draft PR is ready");
await page.locator('[data-demo="security-top"]').scrollIntoViewIfNeeded();
await shot(tab, "fixing");

// 5. One package, two projects.
await page.getByRole("button", { name: "Fix in both" }).click();
await settle();
const review = await groupIds("In review");
check(review.includes("voice-ws") && review.includes("pitlane-ws"), "Fix in both opens a PR in each project");

// 6. Ignore, with a reason and a date; then Merge.
await row("bastion-postcss").locator("button[aria-expanded]").first().click();
await settle();
await row("bastion-postcss").getByRole("button", { name: "Ignore until…" }).click();
await settle();
await shot(tab, "ignore");
await row("bastion-postcss").getByRole("button", { name: "Ignore", exact: true }).click();
await settle();
check((await groupIds("Not reached")).join() === "voice-axios", "an ignored row leaves Not reached");
// One row opens at a time: open hono again to merge it.
await row("blend-hono").locator("button[aria-expanded]").first().click();
await settle();
await row("blend-hono").getByRole("button", { name: "Merge" }).click();
await settle();
await page.locator('section:has(> button:has-text("Done")) > button').click();
await settle();
const done = await groupIds("Done");
check(done.includes("bastion-postcss") && done.includes("blend-hono"), "Done holds the ignored and the merged");

// 7. Turning off the watch of a project hides it.
await page.locator('[data-demo="security-watched"] [role=switch][aria-label="Watch Pitlane"]').click();
await settle();
check((await page.locator('[data-alert^="pitlane"]').count()) === 0, "a project not watched has no row");
await page.locator('[data-demo="security-watched"]').scrollIntoViewIfNeeded();
await shot(tab, "watched");

check(errors.length === 0, `no error in the console${errors.length ? `: ${errors.join(" | ")}` : ""}`);
await context.close();

// 8. A narrow tab: the fix comes before the advisories.
const narrow = await open(900);
const fix = await narrow.tab.locator('[data-alert="pitlane-next"]').getByRole("button", { name: "Fix it" }).boundingBox();
const list = await narrow.tab.locator('[data-alert="pitlane-next"]').getByRole("heading", { name: "Advisories" }).boundingBox();
check(fix !== null && list !== null && fix.y < list.y, "in a narrow tab, Fix it comes before the advisories");
await shot(narrow.tab, "narrow");
check(narrow.errors.length === 0, "no error in the narrow tab");
await narrow.context.close();

await browser.close();
console.log(failures.length ? `\n${failures.length} failed` : "\nall passed");
process.exit(failures.length ? 1 : 0);
