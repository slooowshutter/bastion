// Proves the Data home works, in each of its five variants: paste an address into "Add a connection" and see it taken
// apart (with its password masked), add it, Start a connection that is not running, give a password, read a failed
// connection's error and try again, and open a connection. Exits with 1 on any failure or page error.
//   node tests/data/home.mjs

import { chromium } from "/Users/marclamy/.local/share/pw/node_modules/playwright/index.mjs";

const base = `http://localhost:${process.env.PORT ?? "55000"}/data/home`;
const pasted = "postgresql://readonly:hunter2@db.fitfight-replica.internal:5432/fitfight";
const browser = await chromium.launch({ channel: "chrome" });
const page = await browser.newPage({ viewport: { width: 1512, height: 945 } });
const errors = [];
page.on("pageerror", (error) => {
    if (new URL(page.url()).pathname === "/data/home") errors.push(error.message);
});
const failures = [];
const check = (ok, what) => {
    if (!ok) failures.push(what);
    console.log(`${ok ? "ok  " : "FAIL"} ${what}`);
};
const has = async (locator, text, timeout = 20_000) =>
    locator
        .filter({ hasText: text })
        .first()
        .waitFor({ timeout })
        .then(
            () => true,
            () => false,
        );

/** The busy dev server sometimes aborts a navigation: try again. */
async function open(url) {
    for (let attempt = 0; ; attempt++) {
        try {
            await page.goto("about:blank");
            await page.goto(url, { waitUntil: "commit", timeout: 120_000 });
            return;
        } catch (error) {
            if (attempt === 3) throw error;
            await page.waitForTimeout(2000);
        }
    }
}

/** Inspector (d) shows the actions of the selected row only: select it first. */
async function select(variant, name) {
    if (variant !== "d") return;
    await page
        .locator('[role="row"]')
        .filter({ has: page.getByText(name, { exact: true }) })
        .first()
        .click();
}

for (const variant of ["a", "b", "c", "d", "e"]) {
    console.log(`\nvariant ${variant}`);
    await open(`${base}?variant=${variant}&bare`);
    check(
        await page
            .locator(`[data-variant="${variant}"]`)
            .waitFor({ timeout: 180_000 })
            .then(
                () => true,
                () => false,
            ),
        `variant ${variant} is drawn`,
    );

    // Add a connection: paste, see it taken apart, add it.
    const add = page.getByRole("button", { name: "Add a connection" });
    if (await add.count()) await add.first().click();
    await page.getByLabel("Address of the connection").fill(pasted);
    const recognised = page.getByRole("status", { name: "Recognised: Postgres" });
    check(await has(recognised, "db.fitfight-replica.internal:5432"), "the pasted address is recognised: Postgres, its host and port");
    check(await has(recognised, "readonly"), "the user is read from the address");
    check(!(await page.evaluate(() => document.body.innerText.includes("hunter2"))), "the password shows nowhere on the page");
    await page.getByRole("button", { name: "Add connection" }).click();
    check(await has(page.locator('[data-connection="added-1"]'), "fitfight-replica"), "the new connection is in the list");

    // Start a connection that is not running.
    await select(variant, "fitfight_test");
    await page.getByRole("button", { name: "Start fitfight_test" }).click();
    const test = page.locator('[data-connection="pg-test"]');
    check(await has(test, "docker compose up -d postgres-test", 5000), "Start shows its command in a terminal");
    check(await has(test, "Created", 5000), "the terminal output arrives line by line");
    check(await has(test, "9 tables, 2 views"), "the started connection connects");

    // The password ask.
    await select(variant, "fitfight_preview");
    await page.getByRole("button", { name: "Enter password" }).click();
    const password = page.getByLabel("Password of fitfight_app");
    check(await password.isVisible(), "the password is asked for fitfight_app");
    await password.fill("preview-password");
    await password.press("Enter");
    check(await has(page.locator('[data-connection="pg-preview"]'), "9 tables, 2 views"), "the password connects it");

    // A failed connection, with its error, then Try again.
    await select(variant, "fitfight_staging");
    const staging = page.locator('[data-connection="pg-staging"]');
    check(await has(staging, 'no pg_hba.conf entry for host "82.65.14.201"', 3000), "the failed connection shows the server's error");
    check(await has(staging, "sslmode=require", 3000), "and what to do about it");
    await staging.getByRole("button", { name: "Try again" }).click();
    check(await has(staging, "Tried again just now"), "Try again answers");

    // Open a connection.
    if (variant === "d") {
        await select(variant, "fitfight");
        await page.getByRole("button", { name: "Open its tables" }).click();
    } else {
        await page.getByRole("button", { name: "Open fitfight, Supabase Postgres, Local" }).click();
    }
    check(
        await page.waitForURL(/\/data\/sql-rows/, { timeout: 60_000, waitUntil: "commit" }).then(
            () => true,
            () => false,
        ),
        "opening fitfight goes to its tables",
    );
}

await browser.close();
for (const error of new Set(errors)) console.log(`page error: ${error}`);
if (failures.length || errors.length) {
    console.log(`\n${failures.length} failed, ${errors.length} page errors`);
    process.exit(1);
}
console.log("\nall passed");
