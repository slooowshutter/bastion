// The proof that the structure page works: move between the parts of a table, follow a foreign key in and out, copy
// the CREATE statement, see the migration that is not applied yet and a table without a primary key, in all five variants.
//   node tests/data/sql-structure.mjs        (the dev server runs on port 55000)

import { chromium } from "/Users/marclamy/.local/share/pw/node_modules/playwright/index.mjs";

const base = `http://localhost:${process.env.PORT ?? "55000"}/data/sql-structure`;
const browser = await chromium.launch({ channel: "chrome" });
const context = await browser.newContext({ viewport: { width: 1512, height: 945 }, permissions: ["clipboard-read", "clipboard-write"] });
const tab = await context.newPage();
tab.setDefaultTimeout(60_000);
const errors = [];
tab.on("pageerror", (error) => errors.push(error.message));
let failures = 0;

async function step(name, run) {
    try {
        await run();
        console.log(`ok    ${name}`);
    } catch (error) {
        failures++;
        console.log(`FAIL  ${name}\n      ${String(error.message ?? error).split("\n")[0]}`);
    }
}
const open = async (variant, state) => {
    await tab.goto(`${base}?variant=${variant}${state ? `&state=${state}` : ""}&bare`, { waitUntil: "commit", timeout: 300_000 });
    await tab.getByRole("tablist", { name: "View of the table" }).or(tab.getByText("Enum in public")).first().waitFor({ timeout: 300_000 });
};
const see = (text) => tab.getByText(text, { exact: false }).first().waitFor({ state: "visible" });
const main = () => tab.locator("main");

// A, the reading view: the outline moves between the parts, a foreign key opens the other table, Back returns.
await step("A: the outline moves to keys, indexes, checks, triggers and policies", async () => {
    await open("a");
    for (const part of ["Keys", "Indexes", "Checks", "Triggers", "Policies"]) {
        await tab.getByRole("navigation", { name: "Parts of the table" }).getByRole("button", { name: part }).click();
        await tab.waitForTimeout(250);
        const current = await tab.getByRole("navigation", { name: "Parts of the table" }).locator('[aria-current="true"]').innerText();
        if (!current.startsWith(part)) throw new Error(`the outline shows ${current}, not ${part}`);
    }
    await see("Members read their fights");
    await see("Signed-in people can read the rows where");
    await see("Pointed at by");
    await see("fights_status_ends_at_idx");
    await see("Goal positive");
});
await step("A: a foreign key out opens profiles, a key in opens fight_members, Back returns", async () => {
    await open("a", "keys");
    await main().getByRole("button", { name: /^profiles\.id/ }).first().click();
    await tab.locator("h2", { hasText: /^profiles$/ }).waitFor();
    await tab.getByRole("button", { name: "Back" }).click();
    await tab.locator("h2", { hasText: /^fights$/ }).waitFor();
    await main().getByRole("button", { name: /^fight_members\.fight_id/ }).first().click();
    await tab.locator("h2", { hasText: /^fight_members$/ }).waitFor();
});
await step("A: copy the CREATE statement from the SQL view", async () => {
    await open("a");
    await tab.getByRole("tab", { name: "SQL" }).click();
    await see("CREATE statement");
    await main().getByRole("button", { name: "Copy", exact: true }).click();
    await see("Copied the CREATE statement of fights");
    const copied = await tab.evaluate(() => navigator.clipboard.readText());
    if (!copied.startsWith("CREATE TABLE public.fights (")) throw new Error(`the clipboard holds: ${copied.slice(0, 60)}`);
    if (!copied.includes('CREATE POLICY "Members read their fights"')) throw new Error("the statement has no policy");
});
await step("A: daily_totals shows the migration that is not applied yet", async () => {
    await open("a");
    await tab.getByRole("navigation", { name: "Schemas" }).getByRole("button", { name: /daily_totals/ }).click();
    await see("The migration of this workspace is not applied yet");
    await see("Not applied yet");
    await main().getByRole("button", { name: "Show the migration" }).click();
    await see("ADD COLUMN source text NOT NULL DEFAULT");
});
await step("A: webhook_events_log has no primary key and row level security off", async () => {
    await open("a");
    await tab.getByRole("navigation", { name: "Schemas" }).getByRole("button", { name: /webhook_events_log/ }).click();
    await see("No primary key");
    await see("The grid shows its rows read only");
    await see("Row level security is off");
});

// B, the working grid: a tab for each part, up and down move, Return follows a key.
await step("B: tabs move between columns, keys, indexes, checks, triggers and policies", async () => {
    await open("b");
    const expect = { Columns: "created_by", Keys: "Pointed at by", Indexes: "fights_status_ends_at_idx", Checks: "fights_goal_positive", Triggers: "No trigger runs on this table.", Policies: "The creator edits a fight" };
    for (const [part, text] of Object.entries(expect)) {
        await tab.getByRole("tablist", { name: "Parts of the table" }).getByRole("tab", { name: new RegExp(`^${part}`) }).click();
        await see(text);
    }
    await tab.getByRole("tablist", { name: "Parts of the table" }).getByRole("tab", { name: /^Keys/ }).click();
    await tab.getByLabel("Keys of fights").focus();
    await tab.keyboard.press("ArrowDown");
    await tab.getByRole("complementary", { name: "Inspector" }).getByText("Foreign key, out").waitFor();
    await tab.keyboard.press("ArrowDown");
    await tab.getByRole("complementary", { name: "Inspector" }).getByText("Foreign key, in").waitFor();
    await tab.keyboard.press("ArrowUp");
    await tab.keyboard.press("Enter");
    await tab.getByRole("button", { name: /Open another object, now profiles/ }).waitFor();
});
await step("B: the migration strip and the column it adds", async () => {
    await open("b", "migration");
    await see("The migration of this workspace is not applied yet");
    await tab.getByRole("row").filter({ hasText: "Not applied yet" }).click();
    await tab.getByRole("complementary", { name: "Inspector" }).getByText("Column, from the migration").waitFor();
});

// C, side by side: pointing at a part lights its lines, a click on a line picks the part.
await step("C: a policy, a check and a key light their lines in the statement", async () => {
    await open("c");
    const statement = tab.getByRole("region", { name: "CREATE statement" });
    for (const label of ["Members read their fights", "fights_goal_positive", "the key created_by"]) {
        // The row's own click area, away from the links it holds.
        await main().getByRole("button", { name: `Show the lines of ${label}` }).click({ position: { x: 8, y: 8 } });
        await statement.locator('[data-lit="true"]').first().waitFor();
        const said = await statement.locator("h3 + span").innerText();
        if (!/^Lines? \d/.test(said)) throw new Error(`the statement says "${said}" for ${label}`);
    }
    await statement.locator("[data-line]", { hasText: "CONSTRAINT fights_dates_in_order" }).click();
    await main().locator('[data-owner="check:fights_dates_in_order"] button[aria-pressed="true"]').waitFor();
});

// D, by column: a column opens what touches it, the statement opens in a sheet.
await step("D: a column opens its keys, a policy shows its columns, SQL opens the sheet", async () => {
    await open("d");
    await see("Pointed at by");
    await main().getByRole("button", { name: /^created_by/ }).click();
    await see("Stops that row from being deleted");
    await tab.getByRole("button", { name: "Show its 2 columns" }).first().click();
    await tab.getByRole("tab", { name: "SQL" }).click();
    await tab.getByRole("dialog", { name: "The CREATE statement of fights" }).waitFor();
    await tab.keyboard.press("Escape");
    await tab.getByRole("dialog").waitFor({ state: "detached" });
});

// E, the briefing: notes first, the folded parts open in place.
await step("E: the notes, and the folded parts open one by one", async () => {
    await open("e", "vector");
    await see("Worth knowing");
    await see("was never used");
    for (const part of ["Keys", "Checks", "Triggers", "Policies"]) {
        await main().locator("[data-section] > button", { hasText: part }).first().click();
    }
    await see("After each insert or delete, Postgres runs");
    await see("Athletes read their own activities");
});

await step("Production: the red tag, and Send to agent asks first", async () => {
    await open("a", "production");
    await tab.getByText("Production").first().waitFor();
    await main().getByRole("button", { name: "Send to agent" }).click();
    await tab.getByRole("dialog", { name: "Send Production data to the agent?" }).waitFor();
    await tab.getByRole("button", { name: "Cancel" }).click();
});

// Every variant opens in the states that matter, Production with its tag.
for (const variant of ["a", "b", "c", "d", "e"]) {
    await step(`${variant.toUpperCase()}: opens on fights, on a table without a key, on the migration and on Production`, async () => {
        await open(variant);
        await see("fights");
        await open(variant, "nokey");
        await see("No primary key");
        await open(variant, "migration");
        await see("The migration of this workspace is not applied yet");
        await open(variant, "production");
        await tab.getByText("Production").first().waitFor();
        await open(variant, "enum");
        await see("'finished'");
    });
}

await browser.close();
if (errors.length) {
    failures++;
    console.log(`\npage errors (${errors.length}):`);
    for (const error of [...new Set(errors)].slice(0, 10)) console.log(`  ${error}`);
}
console.log(failures ? `\n${failures} failed` : "\nall passed");
process.exit(failures ? 1 : 0);
