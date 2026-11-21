// Proves the warehouse page works: the tree of project, dataset and table with size, rows and badges; the nested
// STRUCT as a tree; the free preview; typing or picking dates makes the cost line and the partition strip follow;
// a run above the cap asks first; and the five variants.
//   node tests/data/warehouse-table.mjs

import { chromium } from "/Users/marclamy/.local/share/pw/node_modules/playwright/index.mjs";

const base = `http://localhost:${process.env.PORT ?? "55000"}/data/warehouse-table`;
const browser = await chromium.launch({ channel: "chrome" });
const tab = await browser.newPage({ viewport: { width: 1512, height: 945 } });
// Generous: the dev server compiles on demand, and other pages are being built beside this one.
tab.setDefaultTimeout(120_000);
const errors = [];
tab.on("pageerror", (error) => errors.push(error.message));
const failures = [];
const check = (ok, what) => {
    console.log(`${ok ? "ok  " : "FAIL"} ${what}`);
    if (!ok) failures.push(what);
};

const cost = () => tab.locator('[data-shot="cost-line"] p').first().innerText();
const kept = () => tab.locator('[data-shot="partition-strip"]').first().getAttribute("data-kept");
const editor = () => tab.getByRole("textbox", { name: "Query" });
const settle = () => tab.waitForTimeout(450);
const open = async (variant, state) => {
    await tab.goto(`${base}?variant=${variant}${state ? `&state=${state}` : ""}&bare`, { waitUntil: "load", timeout: 180_000 });
    await tab.locator('[aria-label="Tables"], nav[aria-label="Table"]').first().waitFor({ state: "attached" });
    await tab.waitForTimeout(300);
};
const showQuery = async () => {
    const queryTab = tab.getByRole("tab", { name: "Query" });
    if (await queryTab.count()) await queryTab.click();
};

// A: everything, in detail -------------------------------------------------------------------------------------------
await open("a");
const events = tab.locator('[data-table="events"]').first();
const row = await events.innerText();
check(row.includes("390 GB") && row.includes("971.5 M rows") && row.includes("Partitioned") && row.includes("Clustered"), `tree: events shows size, rows and badges (${row.replace(/\n/g, " | ")})`);
check(await tab.getByText("fitfight-analytics", { exact: true }).first().isVisible(), "tree: the project is the root");
check((await tab.locator('[data-table="webhooks"]').innerText()).includes("Partitioned"), "tree: raw_strava.webhooks is there, partitioned");

check((await cost()).includes("This query reads 4.2 GB, about 3 cents"), `cost line on open: ${await cost()}`);
check((await kept()) === "7", "strip: 7 days lit on open");

// Typing: a whole new query, key by key.
await editor().click();
await tab.keyboard.press("Meta+A");
await tab.keyboard.press("Backspace");
await settle();
check((await cost()).startsWith("Type a query"), "cost line: empty editor asks for a query");
await tab.keyboard.type("SELECT event_name, COUNT(*) AS events\nFROM `fitfight-analytics.product.events`\nWHERE DATE(event_timestamp) BETWEEN '2026-11-01' AND '2026-11-15'\nGROUP BY event_name", { delay: 2 });
await settle();
const typed = await cost();
check(/This query reads 3\.\d GB, about 2 cents/.test(typed), `typing: the cost line follows (${typed})`);
check((await kept()) === "15", `typing: 15 days lit (${await kept()})`);

// Changing a date in the WHERE.
const sql = await editor().inputValue();
await editor().fill(sql.replace("'2026-11-01'", "'2026-10-01'"));
await settle();
check((await kept()) === "46", `editing a date: 46 days lit (${await kept()})`);
const wider = await cost();
check(wider !== typed && wider.includes("This query reads"), `editing a date: the cost line follows (${wider})`);

// Dragging across the strip writes the dates.
const strip = tab.locator('[data-shot="partition-strip"]').first();
const box = await strip.boundingBox();
const x = (index) => box.x + ((index + 0.5) / 90) * box.width;
await tab.mouse.move(x(60), box.y + box.height - 4);
await tab.mouse.down();
await tab.mouse.move(x(70), box.y + box.height - 4, { steps: 6 });
await tab.mouse.up();
await settle();
check((await kept()) === "11", `strip drag: 11 days lit (${await kept()})`);
check(/BETWEEN '2026-10-17' AND '2026-10-27'/.test(await editor().inputValue()), "strip drag: the WHERE holds the picked days");

// A typo: the dry run says so, and its fix works.
await editor().fill((await editor().inputValue()).replace("GROUP BY event_name", "GROUP BY event_nam"));
await settle();
check((await cost()).includes("Unrecognized name: event_nam"), `typo: ${await cost()}`);
await tab.getByRole("button", { name: "Use event_name" }).click();
await settle();
check((await cost()).includes("This query reads"), "typo: Use event_name fixes it");

// A write on a read-only connection.
await editor().fill("DELETE FROM `fitfight-analytics.product.events` WHERE DATE(event_timestamp) < '2026-09-01'");
await settle();
check((await cost()).includes("DELETE, so it is not sent"), "read only: a DELETE is refused");
check(await tab.getByRole("button", { name: /^Run/ }).isDisabled(), "read only: Run is off");

// Above the cap: the run asks first.
await editor().fill("SELECT *\nFROM `fitfight-analytics.product.events`\nWHERE DATE(event_timestamp) >= '2026-11-09'\nLIMIT 100");
await settle();
check((await cost()).includes("35.2 GB") && (await cost()).includes("Above your cap of 10 GB"), `over cap: ${await cost()}`);
await editor().press("Meta+Enter");
const ask = tab.getByRole("dialog", { name: /Run a query that reads 35.2 GB/ });
check(await ask.isVisible(), "over cap: cmd-Return asks first");
await tab.getByRole("button", { name: "Run once, up to 36 GB" }).click();
await tab.locator('[data-shot="run-line"]', { hasText: "Read 35.2 GB" }).waitFor({ timeout: 8000 });
check(true, "over cap: after yes, it runs and says what it read");

// Under the cap, a run starts at once; the same query again comes from the cache.
await editor().fill("SELECT DATE(event_timestamp) AS day, COUNT(*) AS events\nFROM `fitfight-analytics.product.events`\nWHERE DATE(event_timestamp) >= '2026-11-13'\nGROUP BY day\nORDER BY day");
await settle();
await tab.getByRole("button", { name: /^Run/ }).click();
await tab.locator('[data-shot="run-line"]', { hasText: "3 rows" }).waitFor({ timeout: 8000 });
check((await tab.getByRole("row").count()) === 4, "run: 3 days come back, with the header");
await tab.getByRole("button", { name: /^Run/ }).click();
await tab.locator('[data-shot="run-line"]', { hasText: "From cache, free" }).waitFor({ timeout: 8000 });
check(true, "run again: from cache, free");

// The nested STRUCT, as a tree.
await tab.getByRole("tab", { name: "Schema" }).click();
check(await tab.locator('[data-field="device.os"]').isVisible(), "schema: device opens on its fields");
check(await tab.locator('[data-field="params.value.int_value"]').isVisible(), "schema: params.value, two levels down");
await tab.getByRole("button", { name: "Fold device" }).click();
check((await tab.locator('[data-field="device.os"]').count()) === 0, "schema: folding device hides its fields");
await tab.getByRole("button", { name: "Open device" }).click();
check(await tab.locator('[data-field="device.model"]').isVisible(), "schema: opening it again shows them");

// The free preview.
await tab.getByRole("tab", { name: "Preview" }).click();
check(await tab.getByText("Free preview.").isVisible(), "preview: says it is free");
check((await tab.getByRole("row").count()) === 13, `preview: 12 rows and the header (${await tab.getByRole("row").count()})`);
check(await tab.getByRole("columnheader", { name: /device\.model/ }).isVisible(), "preview: the STRUCT's fields as columns");

// Another table opens on its preview, for free.
await tab.locator('[data-table="fights"]').click();
check((await tab.getByRole("tab", { name: "Preview" }).getAttribute("aria-selected")) === "true", "tree: a table opens on the free preview");

// The five variants ------------------------------------------------------------------------------------------------
const facts = {
    b: async () => {
        await tab.getByRole("button", { name: /Table events, pick another/ }).click();
        const text = await tab.getByRole("menu").innerText();
        await tab.keyboard.press("Escape");
        return text;
    },
    c: async () => (await tab.locator('[data-table="events"]').innerText()) + ((await tab.locator('[data-table="events"] [aria-label="Partitioned by day"]').count()) ? " Partitioned" : "") + ((await tab.locator('[data-table="events"] [aria-label="Clustered"]').count()) ? " Clustered" : ""),
    d: async () => facts.b(),
    e: async () => {
        await tab.locator('[data-table="events"]').hover();
        const text = await tab.locator('[data-shot="table-card"]').innerText();
        await tab.mouse.move(700, 600);
        return text;
    },
};
for (const variant of ["b", "c", "d", "e"]) {
    await open(variant);
    const text = await facts[variant]();
    check(/390 GB/.test(text) && /(971.5 M|971,546,314)/.test(text) && text.includes("Partitioned") && text.includes("Clustered"), `${variant}: the tree shows events with size, rows and badges`);
    await showQuery();
    check((await cost()).includes("This query reads 4.2 GB, about 3 cents"), `${variant}: the cost line`);
    check((await kept()) === "7", `${variant}: 7 days lit`);
    await editor().fill((await editor().inputValue()).replace("'2026-11-09'", "'2026-11-01'"));
    await settle();
    check((await kept()) === "15" && !(await cost()).includes("4.2 GB"), `${variant}: a new date moves the strip and the cost (${await cost()})`);
    await editor().fill("SELECT * FROM `fitfight-analytics.product.events`");
    await settle();
    check((await cost()).includes("Above your cap") && (await kept()) === "90", `${variant}: SELECT * lights every day, above the cap`);
    await tab.getByRole("button", { name: /^Run/ }).click();
    const asked = tab.getByRole(variant === "b" || variant === "d" ? "alertdialog" : "dialog", { name: /Run a query that reads/ });
    check(await asked.isVisible(), `${variant}: the run asks first`);
    await tab.getByRole("button", { name: "Cancel" }).click();
    check((await asked.count()) === 0, `${variant}: Cancel closes the ask`);
    if (variant === "c") {
        await tab.locator('[data-field="device.model"] button').last().click();
        check((await editor().inputValue()).includes("device.model"), "c: a click on a field adds it to the query");
    }
}

// Every state opens without an error.
for (const variant of ["a", "b", "c", "d", "e"])
    for (const state of ["preview", "schema", "over-cap", "ask", "result", "error", "read-only", "view"]) {
        await open(variant, state);
    }
check(true, "every state of every variant opened");

await browser.close();
check(errors.length === 0, `no page errors${errors.length ? `: ${[...new Set(errors)].slice(0, 5).join(" / ")}` : ""}`);
console.log(failures.length ? `\n${failures.length} failed` : "\nall passed");
process.exit(failures.length ? 1 : 0);
