// Proves the Habits page of the Dashboard: node tests/dashboard/habits.mjs [--theme clay] [--shots]
// Five habits show with their next run and how the last one ended, one runs at the start, a click shows a habit with its
// task and its last runs, Run now starts a run that ends with what it made, the switch pauses and resumes a habit,
// Skip leaves one run out, and "New habit" walks the four steps and adds the habit to the list.
// --shots also writes shots/dashboard/habits-<moment>[-<theme>].png. Exits with code 1 on any failure.
// The dev server must run on PORT (4318). A run started by hand takes 24 seconds: the script waits for it.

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
if (theme) await context.addInitScript((id) => window.localStorage.setItem("bastion-themes.variant", id), theme);
const tab = await context.newPage();
const errors = [];
tab.on("pageerror", (error) => errors.push(error.message));
tab.on("console", (message) => message.type() === "error" && !message.text().includes("404") && errors.push(message.text()));
const shot = async (name) => {
    if (!shots) return;
    await tab.waitForTimeout(450);
    await tab.screenshot({ path: new URL(`../../shots/dashboard/habits-${name}${theme ? `-${theme}` : ""}.png`, import.meta.url).pathname });
};
const page = tab.locator('[data-demo="habits-list"]');
const row = (id) => page.locator(`[data-asch-row="${id}"]`);
const line = (id) => page.locator(".ui-asch-row", { has: tab.locator(`[data-asch-row="${id}"]`) });
const panel = page.locator(".ui-asch-panel");
const toast = async () => (await tab.locator("[role=status]").allInnerTexts()).join(" | ");
const settle = () => tab.waitForTimeout(500);

await tab.goto(`http://localhost:${port}/dashboard?page=habits&bare`, { waitUntil: "networkidle" });
await page.waitFor();
await tab.waitForTimeout(1200);

// 1. The habits, the one that runs, and the three the owner asked for.
check((await page.locator("[data-asch-row]").count()) === 5, "five habits show");
const all = await page.locator(".ui-asch-rows").innerText();
check(["Errors, from PostHog", "Database speed, on Postgres", "Security check"].every((name) => all.includes(name)), "the three ready habits are there: errors, database speed, security");
const says = (await page.locator(".ui-asch-say").innerText()).replace(/\s+/g, " ");
check(says.includes("Running now") && says.includes("Errors, from PostHog"), "Errors, from PostHog runs right now");
check((await panel.innerText()).includes("2 draft PRs with proof"), "the habit in front shows what its last runs made");
check(!(await page.innerText()).includes("€"), "no price in another currency shows");
await shot("start");

// 2. A click shows a habit: its task, its next runs, its last runs.
await row("database").click();
await settle();
const shown = await panel.innerText();
check(shown.includes("Database speed, on Postgres") && shown.includes("hypopg") && shown.includes("Nothing found"), "a click shows the habit with its task and its last runs");

// 3. Run now: it runs, then ends with what it made.
await panel.getByRole("button", { name: "Run now" }).click();
await settle();
check((await toast()).includes("Database speed, on Postgres runs now on Home Mac"), "Run now starts a run on Home Mac");
check(await panel.getByRole("button", { name: "Running now" }).isDisabled(), "the button says it runs");
await shot("running");
await tab.waitForFunction(() => [...document.querySelectorAll("[role=status]")].some((node) => node.textContent?.includes("ended")), null, { timeout: 40_000 });
check((await toast()).includes("Database speed, on Postgres ended. 1 draft PR"), "the run ends, and a toast says what it made");
check((await panel.locator(".ui-asch-hist").first().innerText()).includes("an index for the members of a group"), "what it made is on top of the last runs");
await shot("ended");

// 4. Pause and resume, from the switch of a line.
const pauses = line("security").getByRole("switch");
await pauses.click();
await settle();
check((await pauses.getAttribute("aria-checked")) === "false" && (await line("security").innerText()).includes("Paused"), "the switch pauses the habit");
check((await toast()).includes("Paused Security check"), "a toast says it is paused");
await pauses.click();
await settle();
check((await pauses.getAttribute("aria-checked")) === "true" && (await toast()).includes("Security check is on again"), "the switch turns it on again");

// 5. Skip one run.
await row("security").click();
await settle();
await panel.getByRole("button", { name: /^Skip/ }).first().click();
await settle();
check((await panel.locator(".ui-asch-run").first().innerText()).includes("Skipped") && (await toast()).includes("Skipped one run of Security check"), "Skip leaves one run out");

// 6. A new habit, in four steps.
await page.getByRole("button", { name: "New habit" }).click();
const dialog = tab.getByRole("dialog", { name: "New habit" });
await dialog.waitFor();
await settle();
await shot("new");
await dialog.getByRole("radio", { name: /Slow pages/ }).click();
await dialog.getByRole("button", { name: "Continue" }).click();
await settle();
check((await dialog.getByLabel("Name").inputValue()) === "Slow pages", "a ready task fills the name and the words");
await shot("new-words");
await dialog.getByRole("button", { name: "Continue" }).click();
await settle();
await shot("new-rules");
await dialog.getByRole("button", { name: "Continue" }).click();
await settle();
check((await dialog.innerText()).includes("Before the weekly reset"), "the review sums up the habit");
await shot("new-review");
await dialog.getByRole("button", { name: "Create habit" }).click();
await tab.waitForTimeout(900);
check((await page.locator("[data-asch-row]").count()) === 6 && (await toast()).includes("New habit: Slow pages"), "Create habit adds it to the list");
check((await panel.innerText()).includes("Slow pages"), "the new habit comes in front");
await shot("created");

check(errors.length === 0, `no page error${errors.length ? `: ${[...new Set(errors)].slice(0, 3).join(" / ")}` : ""}`);
await browser.close();
if (failures.length) {
    console.log(`\n${failures.length} failed`);
    process.exit(1);
}
console.log("\nall passed");
