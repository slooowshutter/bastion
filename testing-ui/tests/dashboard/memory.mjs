// Proves the Memory page of the Dashboard: node tests/dashboard/memory.mjs [--theme clay] [--shots]
// The memories show by kind (rules, facts, decisions, briefs, ideas), the search really filters them, a click opens a
// memory with where it came from and which agents used it, its words are edited in place, Forget removes it and Undo
// brings it back, a guess is kept, Remember adds one, and an agent at work recalls a memory while the page is open.
// --shots also writes shots/dashboard/memory-<moment>[-<theme>].png. Exits with code 1 on any failure.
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
if (theme) await context.addInitScript((id) => window.localStorage.setItem("pitwall-themes.variant", id), theme);
const tab = await context.newPage();
const errors = [];
tab.on("pageerror", (error) => errors.push(error.message));
tab.on("console", (message) => message.type() === "error" && !message.text().includes("404") && errors.push(message.text()));
const shot = async (name) => {
    if (!shots) return;
    await tab.waitForTimeout(450);
    await tab.screenshot({ path: new URL(`../../shots/dashboard/memory-${name}${theme ? `-${theme}` : ""}.png`, import.meta.url).pathname });
};
const page = tab.locator('[data-demo="memory-list"]');
const row = (id) => page.locator(`[data-key="r:${id}"]`);
const rows = () => page.locator(".ui-amem-row").count();
const panel = page.locator(".ui-amem-panel");
const search = page.getByRole("searchbox", { name: "Search the memory" });
const saved = async () => Number((await page.locator(".ui-amem-title__n").innerText()).trim());
const settle = () => tab.waitForTimeout(600);

await tab.goto(`http://localhost:${port}/dashboard?page=memory&bare`, { waitUntil: "networkidle" });
await page.waitFor();
await tab.waitForTimeout(1200);

// 1. By kind, with the owner's rules first.
const heads = await page.locator(".ui-amem-ghead").allInnerTexts();
check(["Rules", "Facts", "Decisions", "Briefs", "Ideas"].every((kind, index) => heads[index]?.includes(kind)), "the memories show by kind: rules, facts, decisions, briefs, ideas");
const before = await saved();
check(before === 31 && (await rows()) === 31, "31 memories are saved");
check((await panel.locator("textarea").inputValue()).includes("production quality"), "the first rule is in front");
check((await panel.innerText()).includes("Reviewer of Conductor IDE rebuild"), "it says which agents used it");
await shot("start");

// 2. The search really filters.
await search.fill("commit");
await settle();
check((await rows()) === 1 && (await row("commit").count()) === 1, "the search for commit leaves the one rule about git commit");
await shot("search");
await search.fill("fitfight");
await settle();
const found = await rows();
check(found >= 4 && found < 12, `the search for fitfight finds the memories about it (${found})`);
await search.fill("");
await settle();
check((await rows()) === 31, "an empty search shows them all again");

// 3. Open one: where it came from, and who used it and when.
await row("ties").click();
await settle();
const ties = await panel.innerText();
check(ties.includes("Two members tie for first") && ties.includes("Third. 1, 1, 3."), "a decision shows the question and the owner's answer");
check(ties.includes("Test writer of Standings tie-break") && ties.includes("Wrote 2 tests for a tie") && /minutes ago/.test(ties), "it shows which agents used it, for what and when");
await shot("open");

// 4. Edit its words in place.
const words = panel.locator("textarea");
await words.fill("In FitFight, tied members share a rank: 1, 1, 3");
await words.press("Enter");
await settle();
check((await row("ties").innerText()).includes("tied members share a rank"), "the words of a memory are edited in place");

// 5. Forget it, bring it back, forget it for good.
await panel.getByRole("button", { name: "Forget" }).click();
await settle();
check((await row("ties").count()) === 0 && (await saved()) === before - 1, "Forget removes the memory and lowers the count");
await shot("forget");
await page.locator(".ui-amem-toast").getByRole("button", { name: "Undo" }).click();
await settle();
check((await row("ties").count()) === 1 && (await saved()) === before, "Undo brings it back");
await row("cap").click();
await settle();
await panel.getByRole("button", { name: "Forget" }).click();
await tab.waitForTimeout(900);
check((await row("cap").count()) === 0 && (await saved()) === before - 1, "a forgotten memory stays out");

// 6. A guess of an agent waits until it is kept.
await page.getByRole("tab", { name: /Guessed/ }).click();
await settle();
check((await rows()) === 3, "three guesses wait");
await shot("guessed");
await row("guess-models").click();
await settle();
await panel.getByRole("button", { name: "Keep", exact: true }).click();
await settle();
await page.getByRole("tab", { name: "Saved" }).click();
await settle();
check((await row("guess-models").count()) === 1 && (await saved()) === before, "Keep saves the guess with the others");

// 7. Remember something new.
await page.getByRole("button", { name: "Remember" }).first().click();
await page.getByPlaceholder("Tell Chief something to remember…").fill("Screenshots are checked in Graphite, Midnight, Clay and Affect");
await tab.keyboard.press("Enter");
await settle();
check((await saved()) === before + 1 && (await page.innerText()).includes("Screenshots are checked in Graphite"), "Remember adds a rule");

// 8. An agent at work recalls a memory: its count goes up.
const uses = () => row("quality").locator(".ui-amem-row__uses").innerText();
const first = await uses();
await tab.waitForFunction((was) => document.querySelector('[data-key="r:quality"] .ui-amem-row__uses')?.textContent !== was, first, { timeout: 70_000 }).catch(() => null);
check((await uses()) !== first, `an agent at work recalls the first rule: ${first.trim()} becomes ${(await uses()).trim()}`);

check(errors.length === 0, `no page error${errors.length ? `: ${[...new Set(errors)].slice(0, 3).join(" / ")}` : ""}`);
await browser.close();
if (failures.length) {
    console.log(`\n${failures.length} failed`);
    process.exit(1);
}
console.log("\nall passed");
