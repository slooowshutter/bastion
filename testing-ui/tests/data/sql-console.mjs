// Proves the SQL console works: typing opens the menu in each slot of 12.7, the keys move and take a row, Escape
// closes, the underline offers its fix, a run gives rows with their time, EXPLAIN draws the plan, Stop cancels,
// "Ask in words" writes SQL into the editor, the dialect switch changes the words and the quoting, and all five
// variants open with the menu. Exits with 1 on any failure.
//   node tests/data/sql-console.mjs

import { chromium } from "/Users/marclamy/.local/share/pw/node_modules/playwright/index.mjs";

const base = `http://localhost:${process.env.PORT ?? "55000"}/data/sql-console`;
const browser = await chromium.launch({ channel: "chrome" });
const page = await (await browser.newContext({ viewport: { width: 1512, height: 945 } })).newPage();
const errors = [];
page.on("pageerror", (error) => errors.push(error.message));
const failures = [];
const check = (ok, what) => {
    console.log(`${ok ? "ok  " : "FAIL"} ${what}`);
    if (!ok) failures.push(what);
};

const editor = () => page.locator('textarea[aria-label="SQL"]');
const options = () => page.locator('[role="listbox"][aria-label="Suggestions"] [role="option"]');
const optionTexts = async () => (await options().allInnerTexts()).map((text) => text.replace(/\s+/g, " ").trim());
const selected = async () => ((await page.locator('[role="listbox"] [role="option"][aria-selected="true"]').first().innerText().catch(() => "")) || "").replace(/\s+/g, " ").trim();
const value = () => editor().inputValue();
const pause = (ms = 160) => page.waitForTimeout(ms);

async function open(variant, state) {
    await page.goto(`${base}?variant=${variant}${state ? `&state=${state}` : ""}&bare`, { waitUntil: "load", timeout: 240_000 });
    await page.waitForSelector('textarea[aria-label="SQL"]', { timeout: 240_000 });
    await pause(400);
}
async function clear() {
    await editor().click();
    await page.keyboard.press("Meta+A");
    await page.keyboard.press("Backspace");
}
async function type(text) {
    await editor().pressSequentially(text, { delay: 12 });
    await pause();
}
async function pickDialect(name) {
    await page.getByRole("button", { name: /^Dialect: / }).click();
    await page.getByRole("menuitem", { name: new RegExp(`^${name}`) }).click();
    await pause(250);
}

// Typing, and the menu in each slot ---------------------------------------------------------------------------------
await open("a", "results");
await clear();
await type("SELECT * FROM ");
check((await options().count()) > 0 && (await optionTexts())[0].startsWith("fights"), "after FROM: the menu opens by itself, the table used most first");
await type("fi");
const learnedFirst = (await optionTexts())[0];
check(learnedFirst.startsWith("fight_members"), "the letters fi rank fight_members first, the owner's last pick for them");
check((await page.locator('[role="listbox"]').locator("xpath=../..").innerText()).includes("You picked it the last time you typed fi"), "a quiet hint says why it comes first");
await page.keyboard.press("ArrowDown");
await pause(80);
const second = await selected();
await page.keyboard.press("ArrowUp");
await pause(80);
check(second !== "" && second !== (await selected()), "down and up move through the menu");
await page.keyboard.press("Tab");
await pause();
check((await value()).startsWith("SELECT * FROM fight_members "), "Tab takes the selected row");
check((await options().count()) === 0, "the menu closes after the pick");

await type("fm JOIN ");
const joins = await optionTexts();
check(joins[0]?.includes(" ON fm.fight_id ") || joins[0]?.includes("ON f.id = fm.fight_id"), `after JOIN: a table with its whole ON first (${joins[0]})`);
await page.keyboard.press("Enter");
await pause();
check((await value()).includes("JOIN fights f ON f.id = fm.fight_id"), "Return takes the join and writes the whole ON");

await type("WHERE f.");
const columns = await optionTexts();
check(columns.length > 5 && columns.some((text) => text.startsWith("status")) && !columns.some((text) => text.startsWith("username") || text.startsWith("role")), "after f.: only the columns of fights");
await page.keyboard.press("Escape");
await pause();
check((await options().count()) === 0, "Escape closes the menu");
await page.keyboard.press("Backspace");
await page.keyboard.press("Backspace");
await page.keyboard.press("Control+Space");
await pause();
check((await page.locator('[role="listbox"] [title="Indexed: a filter on it is fast"]').count()) > 0, "in WHERE, ctrl-Space opens the menu and indexed columns carry their mark");
await page.keyboard.press("Escape");
await type(" f.status = ");
check((await optionTexts())[0]?.startsWith("'active'"), "after status =: the values, the one the owner filters on first");
await page.keyboard.press("Enter");
await pause();
check((await value()).includes("f.status = 'active'"), "Return writes the value");

await clear();
await type("SELECT date_trunc(");
check((await page.getByRole("tooltip").innerText()).includes("date_trunc(field text"), "inside a function: its signature shows");
check((await optionTexts())[0]?.startsWith("'day'"), "inside date_trunc: the fields it takes come first");
await page.keyboard.press("Escape");

await clear();
await type("SELECT * FROM fight_member WHERE ");
await page.keyboard.press("Escape");
await pause(200);
const card = page.getByRole("status").filter({ hasText: "Did you mean" });
check((await card.count()) > 0, "an unknown table is underlined, with Did you mean");
await card.getByRole("button", { name: "Use fight_members" }).click();
await pause();
check((await value()).includes("FROM fight_members WHERE"), "the fix writes the right name");

// Running, EXPLAIN, history, Stop, Ask in words ---------------------------------------------------------------------
await open("a", "results");
await editor().click();
await page.keyboard.press("Meta+End");
await page.keyboard.press("Meta+Enter");
await page.waitForSelector("text=/\\d+ rows in /", { timeout: 5000 }).catch(() => null);
check((await page.locator("text=/\\d+ rows in \\d/").count()) > 0 && (await page.locator('[role="grid"] [role="row"]').count()) > 2, "cmd-Return runs the statement: rows, with the time it took");
await page.keyboard.press("Meta+E");
await page.waitForSelector("text=to run", { timeout: 5000 }).catch(() => null);
check((await page.locator("text=The slowest step").count()) > 0, "EXPLAIN draws the plan, its slowest step marked");
await page.getByRole("tab", { name: "History" }).click();
await pause();
check((await page.locator("text=Today 18:31").count()) > 0, "the history lists the runs");

await open("a", "running");
await page.waitForSelector("text=/Running, /", { timeout: 5000 }).catch(() => null);
await page.getByRole("button", { name: "Stop" }).first().click();
await pause(250);
check((await page.locator("text=Stopped").count()) > 0, "Stop cancels a long run");

await open("a", "results");
await editor().click();
await page.keyboard.press("Meta+K");
await page.getByRole("textbox", { name: "Ask in words" }).fill("Who walked the most this week");
await page.keyboard.press("Enter");
await page.getByRole("button", { name: "Put in the editor" }).waitFor({ timeout: 5000 });
await page.getByRole("button", { name: "Put in the editor" }).click();
await pause();
const asked = await value();
check(asked.includes("sum(dt.steps)") && (await page.locator("text=/\\d+ rows in /").count()) > 0, "Ask in words writes SQL into the editor, and it does not run");

// The dialects: their words and their quoting -----------------------------------------------------------------------
await pickDialect("MySQL");
check((await value()).includes("`fights`"), "MySQL: the editor speaks MySQL, with backticks");
await editor().click();
await page.keyboard.press("Meta+End");
await type("\n\nSELECT * FROM `fights` f JOIN ");
check((await optionTexts())[0]?.includes("`fight_members` fm ON fm.`fight_id` = f.`id`"), "MySQL: the join is quoted with backticks");
await page.keyboard.press("Escape");
await pickDialect("SQL Server");
await clear();
await type("SELECT ");
await page.keyboard.press("Control+Space");
await pause();
check((await optionTexts())[0]?.startsWith("TOP (20)"), "SQL Server: TOP comes first after SELECT");
await page.keyboard.press("Escape");
await clear();
await type("SELECT * FROM dbo.[fights] f JOIN ");
check((await optionTexts())[0]?.includes("dbo.[fight_members] AS fm ON fm.[fight_id] = f.[id]"), "SQL Server: names in brackets");
await page.keyboard.press("Escape");
await pickDialect("ClickHouse");
await clear();
await type("SELECT count() FROM product.events F");
check((await optionTexts())[0]?.startsWith("FINAL"), "ClickHouse: FINAL after the table");
await page.keyboard.press("Escape");
await pickDialect("BigQuery");
await clear();
await type("SELECT event_name FROM `fitfight-analytics.product.");
check((await optionTexts()).some((text) => text.startsWith("events")) && (await page.locator("text=/This query reads /").count()) > 0, "BigQuery: completes the dataset's tables, and the dry run says what it reads");
await page.keyboard.press("Escape");
await pickDialect("DuckDB");
await clear();
await type("FROM '");
check((await optionTexts())[0]?.startsWith("'exports/2026/11/daily-totals-*.parquet'"), "DuckDB: a file is a table");
await page.keyboard.press("Escape");
await pickDialect("PostgreSQL");
check((await value()).includes("sum(dt.steps)"), "back to Postgres: its query is still there");

// The five variants -------------------------------------------------------------------------------------------------
for (const variant of ["a", "b", "c", "d", "e"]) {
    await open(variant, "join");
    const first = (await optionTexts())[0] ?? "";
    check(first.startsWith("profiles p ON p.id = dt.user_id"), `variant ${variant}: opens with the menu after JOIN`);
    await page.keyboard.press("ArrowDown");
    await page.keyboard.press("Escape");
    await pause();
    check((await options().count()) === 0, `variant ${variant}: the keys work`);
}

await browser.close();
if (errors.length) {
    console.log(`\npage errors (${errors.length}):`);
    for (const error of [...new Set(errors)].slice(0, 10)) console.log(`  ${error}`);
}
if (failures.length || errors.length) {
    console.log(`\n${failures.length} failed`);
    process.exit(1);
}
console.log("\nall passed");
