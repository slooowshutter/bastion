// Proves the rows page works: the filter bar and its SQL switch, the row panel and the rows that point to it, cell edits,
// a new row and a deleted one, "Review N changes" with the exact SQL and cmd-S, a read-only table refusing edits,
// the red border of Production, and the five variants. Exits with 1 on any failure or page error.
//   node tests/data/sql-rows.mjs

import { chromium } from "/Users/marclamy/.local/share/pw/node_modules/playwright/index.mjs";

const base = `http://localhost:${process.env.PORT ?? "55000"}/data/sql-rows`;
const browser = await chromium.launch({ channel: "chrome" });
const page = await browser.newPage({ viewport: { width: 1512, height: 945 } });
page.setDefaultTimeout(30_000);
const errors = [];
page.on("pageerror", (error) => errors.push(error.message));
const failures = [];
const check = (ok, what) => {
    console.log(`${ok ? "ok  " : "FAIL"} ${what}`);
    if (!ok) failures.push(what);
};
// The dev server is shared by every page of the Data area and can be slow: wait for the grid, try again on a timeout.
const open = async (query) => {
    for (let attempt = 1; ; attempt++) {
        const before = errors.length;
        try {
            await page.goto(`${base}?${query}&bare`, { waitUntil: "domcontentloaded", timeout: 240_000 });
            await page.waitForSelector('[role="grid"]', { timeout: 240_000 });
            await page.waitForTimeout(500);
            return;
        } catch (error) {
            if (attempt === 3) throw error;
            // A chunk that timed out on the busy server is not an error of the page: forget it and load again.
            errors.length = before;
            console.log(`     (the page was slow to open, try ${attempt + 1})`);
        }
    }
};
const cell = (key, column) => page.locator(`[role="row"][data-key="${key}"] [data-column="${column}"]`);
const visibleColumn = (column) => page.$$eval(`[role="row"][data-key] [data-column="${column}"]`, (cells) => cells.map((item) => item.textContent?.trim() ?? ""));
const mod = process.platform === "darwin" ? "Meta" : "Control";

try {
    // The filter bar ---------------------------------------------------------------------------------------------------
    await open("variant=a");
    await page.getByRole("button", { name: "Filter", exact: true }).click();
    await page.getByRole("button", { name: "Column" }).first().click();
    await page.getByRole("menuitem", { name: /^city/ }).click();
    await page.getByLabel("Value").first().fill("Paris");
    await page.getByLabel("Value").first().press("Enter");
    await page.waitForTimeout(300);
    let cities = await visibleColumn("city");
    check(cities.length > 5 && cities.every((city) => city === "Paris"), `filter bar: city = Paris keeps ${cities.length} rows, all in Paris`);
    check(await page.getByText(/rows match/).first().isVisible(), "the count says how many rows match");

    // Its SQL switch: the rows become a WHERE that can be edited by hand.
    await page.getByRole("switch", { name: "Write the filter as SQL" }).click();
    const where = page.getByLabel("WHERE, written by hand");
    check((await where.inputValue()).includes("WHERE city = 'Paris'"), "the SQL switch shows WHERE city = 'Paris'");
    await where.fill("WHERE town = 'Lyon'");
    await where.press(`${mod}+Enter`);
    check(await page.getByRole("alert").filter({ hasText: 'column "town" does not exist' }).isVisible(), "a wrong column gets Postgres's own error");
    await where.fill("WHERE city = 'Lyon' AND club IS NOT NULL");
    await where.press(`${mod}+Enter`);
    await page.waitForTimeout(300);
    cities = await visibleColumn("city");
    const clubs = await visibleColumn("club");
    check(cities.length > 0 && cities.every((city) => city === "Lyon") && clubs.every((club) => club !== "NULL"), `the hand-written WHERE keeps ${cities.length} rows in Lyon with a club`);
    await page.getByRole("button", { name: "Clear", exact: true }).click();

    // The row panel and the rows that point to it -----------------------------------------------------------------------
    await cell("r0", "username").click();
    const panel = page.getByRole("complementary", { name: "The selected row" });
    check(await panel.getByText("Rows that point here").isVisible(), "a row opens in the panel with the rows that point to it");
    const fightsLink = panel.getByRole("button", { name: /fights/ }).first();
    const fightsText = (await fightsLink.textContent()) ?? "";
    await fightsLink.click();
    await page.waitForTimeout(400);
    const creators = await visibleColumn("created_by");
    const count = Number(fightsText.match(/\d+/)?.[0] ?? -1);
    check((await page.locator("h2").first().textContent()) === "fights" && creators.length === count, `"${fightsText.replace(/by.*/, "").trim()}" opens fights filtered to the ${creators.length} rows that point here`);

    // Edits: a changed cell, a new row, a deleted row --------------------------------------------------------------------
    await page.getByRole("navigation", { name: "Schemas" }).getByRole("button", { name: /^profiles/ }).click();
    await cell("r1", "display_name").dblclick();
    await page.getByLabel("Edit display_name").fill("Tom K.");
    await page.getByLabel("Edit display_name").press("Enter");
    check((await page.locator('[role="row"][data-key="r1"]').getAttribute("data-status")) === "changed", "an edited cell waits for cmd-S, in yellow");

    await page.getByRole("button", { name: "Add row" }).click();
    await page.getByLabel("Edit id").fill("4b1f0e2a-77c3-4d1e-9a52-0c6e3f8d2b71");
    await page.getByLabel("Edit id").press("Tab");
    await page.getByRole("grid").press("Enter");
    await page.getByLabel("Edit username").fill("nadia_okafor");
    await page.getByLabel("Edit username").press("Enter");
    check((await page.locator('[role="row"][data-status="new"]').count()) === 1, "Add row puts a new row in green");

    await cell("r3", "username").click();
    await page.getByRole("grid").press("Backspace");
    check((await page.locator('[role="row"][data-key="r3"]').getAttribute("data-status")) === "deleted", "Backspace marks a row deleted, struck through in red");

    await page.getByRole("button", { name: "Review 3 changes" }).click();
    const sheet = page.getByRole("dialog", { name: "Review 3 changes" });
    // The blocks of the sheet, one statement each, read as one text.
    const sql = (await sheet.locator("[data-review-sql] pre").allTextContents()).join("\n").replace(/\s+/g, " ");
    check(
        sql.startsWith("BEGIN;") &&
            sql.includes("UPDATE public.profiles SET display_name = 'Tom K.' WHERE id = '") &&
            sql.includes("INSERT INTO public.profiles (id, username) VALUES ('4b1f0e2a-77c3-4d1e-9a52-0c6e3f8d2b71', 'nadia_okafor');") &&
            sql.includes("DELETE FROM public.profiles WHERE id = '") &&
            sql.endsWith("COMMIT;"),
        "Review 3 changes shows the exact SQL in one transaction",
    );
    await page.keyboard.press(`${mod}+s`);
    await page.getByText("Saved 3 changes in one transaction").waitFor({ timeout: 5_000 });
    check((await page.locator('[role="row"][data-status]').count()) === 0, "cmd-S sends it all: nothing waits any more");
    check((await cell("r1", "display_name").textContent())?.trim() === "Tom K.", "the saved value stays in the grid");

    // A read-only table refuses edits ------------------------------------------------------------------------------------
    await page.getByRole("navigation", { name: "Schemas" }).getByRole("button", { name: /^webhook_events_log/ }).click();
    await cell("r1", "aspect_type").dblclick();
    check(await page.getByRole("alert").filter({ hasText: "no primary key" }).isVisible(), "a table without a primary key says why it is read only");
    check((await page.getByLabel("Edit aspect_type").count()) === 0, "and opens no editor");
    await page.getByRole("grid").press("Backspace");
    check((await page.locator('[role="row"][data-status]').count()) === 0, "and deletes nothing");

    // Production: the red border ---------------------------------------------------------------------------------------
    await page.getByRole("button", { name: /Switch connection/ }).click();
    await page.getByRole("menuitem", { name: /\.env\.production/ }).click();
    await page.waitForTimeout(400);
    const framed = await page.evaluate(() => [...document.querySelectorAll("div[aria-hidden]")].some((element) => getComputedStyle(element).boxShadow.includes("229, 133, 123") && element.getBoundingClientRect().width > 800));
    check(framed, "the Production connection puts a red border around the page");
    await page.getByRole("navigation", { name: "Schemas" }).getByRole("button", { name: /^profiles/ }).click();
    check(await page.getByText("Edits are off", { exact: true }).isVisible(), "its edits start off");
    await cell("r1", "display_name").dblclick();
    check(await page.getByRole("alert").filter({ hasText: "Edits are off on Production" }).isVisible(), "and a Production cell refuses an edit until they are turned on");

    // The five variants -------------------------------------------------------------------------------------------------
    const marks = {
        a: () => page.getByRole("complementary", { name: "The selected row" }).isVisible(),
        b: () => page.getByRole("navigation", { name: "Where" }).isVisible(),
        c: () => page.getByText("Row 1,").isVisible(),
        d: () => page.getByRole("tablist", { name: "Open tables" }).isVisible(),
        e: () => page.getByRole("complementary", { name: "Inspector" }).isVisible(),
    };
    for (const variant of ["a", "b", "c", "d", "e"]) {
        await open(`variant=${variant}`);
        check(await marks[variant](), `variant ${variant} draws its own layout`);
        await cell("r2", "display_name").dblclick();
        await page.getByLabel("Edit display_name").fill("Jules B.");
        await page.getByLabel("Edit display_name").press("Enter");
        check(await page.getByRole("button", { name: /Review 1 change/ }).first().isVisible(), `variant ${variant}: an edit offers its review`);
    }
} catch (error) {
    failures.push(error instanceof Error ? error.message.split("\n")[0] : String(error));
    console.log(`FAIL ${failures[failures.length - 1]}`);
}

await browser.close();
for (const error of errors) console.log(`page error: ${error}`);
if (failures.length || errors.length) {
    console.log(`\n${failures.length} failed, ${errors.length} page errors`);
    process.exit(1);
}
console.log("\nAll passed");
