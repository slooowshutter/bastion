// Proves the organized view of env files: node tests/env/env-view.mjs
// .env.local opens organized: grouped by service, secrets hidden until a click, the keys .env.example has and it lacks,
// a commented-out line, a key set twice. Filter, Headings, a click on a line number (Raw at that line), the Raw switch
// kept across a reload, the Live tag of .env.production. The "+": a key added to a group, a new variable that makes its
// own group, a missing key set, a new heading, each written into the file where it belongs. Exits with code 1 on any failure. The dev server must run on PORT (4318).

import { chromium } from "/Users/marclamy/.local/share/pw/node_modules/playwright/index.mjs";

const port = process.env.PORT ?? "4318";
const failures = [];
const check = (ok, what) => {
    console.log(`${ok ? "ok  " : "FAIL"} ${what}`);
    if (!ok) failures.push(what);
};

const browser = await chromium.launch({ channel: "chrome" });
const page = await browser.newPage({ viewport: { width: 1512, height: 945 } });
const errors = [];
page.on("pageerror", (error) => errors.push(error.message));

await page.goto(`http://localhost:${port}/?bare`, { waitUntil: "networkidle", timeout: 120000 });
await page.evaluate(() => localStorage.removeItem("testing-ui.env.view"));
await page.reload({ waitUntil: "networkidle" });
await page.waitForSelector(".dv-groupview");
await page.waitForTimeout(600);

const open = async (name) => {
    await page.keyboard.press("Meta+p");
    await page.waitForTimeout(250);
    await page.keyboard.type(name);
    await page.waitForTimeout(250);
    await page.keyboard.press("Enter");
    await page.waitForTimeout(700);
};
const view = page.locator("[data-env-view]");
const row = (key) => view.locator(`[data-key="${key}"]`).first();
const groups = () => view.locator("[data-env-group]").evaluateAll((all) => all.map((group) => group.getAttribute("data-env-group")));

await open(".env.local");
check((await view.count()) === 1, "an env file opens organized");
const summary = await view.locator("[data-env-summary]").innerText();
check(/41 variables in \d+ services · 2 missing from \.env\.example/.test(summary), `the summary counts and names the template: "${summary}"`);
const names = await groups();
check(names[0] === "App" && names.at(-1) === "Other", `App first, Other last: ${names.join(", ")}`);
check(["Supabase", "Postgres", "Redis", "Upstash QStash", "Cloudflare R2", "Stripe", "Sentry"].every((name) => names.includes(name)), "each service has its group");
check((await view.locator('[data-env-group="Supabase"] [data-key]').count()) === 3, "the Supabase keys are together");

const secret = await row("STRIPE_SECRET_KEY").innerText();
check(secret.includes("sk_test_••••") && !secret.includes("FAKE-51PqRs"), "a secret shows its kind, not its value");
await row("STRIPE_SECRET_KEY").getByRole("button", { name: "Show the value of STRIPE_SECRET_KEY" }).click();
check((await row("STRIPE_SECRET_KEY").innerText()).includes("sk_test_FAKE-51PqRs"), "a click shows the value");
check((await row("DATABASE_URL").innerText()).includes("postgresql://postgres:••••@127.0.0.1:54322"), "an address keeps its shape, its password hidden");
check((await row("STRIPE_WEBHOOK_SECRET").innerText()).includes("Commented out"), "a line that starts with # is marked off");
check((await view.locator('[data-key="NEXT_PUBLIC_APP_URL"][data-line="5"]').innerText()).includes("Replaced"), "a key set again is marked replaced");
check((await row("NEXT_PUBLIC_SUPABASE_URL").innerText()).includes("Public"), "a NEXT_PUBLIC_ key is marked public");
const missing = await row("RESEND_API_KEY").innerText();
check(missing.includes("Not set") && missing.includes("Missing"), "a key of .env.example that is not here shows as missing");
check((await row("LOG_LEVEL").innerText()).includes("info in production"), "the comment at the end of a line shows under its key");

await view.getByLabel("Filter the variables").fill("stripe");
check((await groups()).join() === "Stripe", "the filter keeps what matches");
await view.getByLabel("Filter the variables").fill("");

await view.getByRole("radio", { name: "Headings" }).click();
check((await groups()).includes("Supabase, the local stack (supabase start)"), "Headings groups by the file's own # lines");
await view.getByRole("radio", { name: "Services" }).click();

await row("DATABASE_URL").getByTitle("Show line 14 in the file").click();
await page.waitForTimeout(500);
check((await view.count()) === 0 && (await page.getByRole("radio", { name: "Raw" }).getAttribute("aria-checked")) === "true", "a line number opens the raw text");
check((await page.locator(".dv-content-container [data-row]").filter({ hasText: "DATABASE_URL=postgresql" }).count()) > 0, "the raw text is there");

await page.reload({ waitUntil: "networkidle" });
await page.waitForTimeout(600);
await open(".env.local");
check((await view.count()) === 1, "a jump to a line is not a choice: the next file opens organized");
await page.getByRole("radio", { name: "Raw" }).click();
await page.reload({ waitUntil: "networkidle" });
await page.waitForTimeout(600);
await open(".env.example");
check((await view.count()) === 0, "the Raw switch is kept for the next env file");
await page.getByRole("radio", { name: "Organized" }).click();
await page.waitForTimeout(300);
check((await view.locator("[data-env-summary]").innerText()).includes("a template, values shown"), "a template shows its values");

await open(".env.production");
check((await row("STRIPE_SECRET_KEY").innerText()).includes("Live"), "a live payment key is marked");
check((await view.locator('[data-env-group="Supabase"] [data-key="DIRECT_URL"]').innerText()).includes("Postgres"), "a Postgres address under Supabase says Postgres");

// The "+" ---------------------------------------------------------------------------------------------
await page.reload({ waitUntil: "networkidle" });
await page.waitForTimeout(600);
await open(".env.local");
// The raw text of the file, as lines. The editor draws only the rows in view, so it is read from the top, then from the bottom.
const raw = async () => {
    await page.getByRole("radio", { name: "Raw" }).click();
    await page.waitForTimeout(300);
    const editor = page.locator(".dv-content-container").filter({ has: page.getByRole("radiogroup", { name: "Show the file" }) }).locator(".overflow-auto").first();
    const lines = [];
    for (const to of [0, 1e6]) {
        await editor.evaluate((el, y) => el.scrollTo(0, y), to);
        await page.waitForTimeout(200);
        const rows = await editor.locator("[data-row]").evaluateAll((all) => all.map((row) => [Number(row.children[0].textContent), row.children[1].textContent]));
        for (const [n, text] of rows) lines[n - 1] = text;
    }
    await page.getByRole("radio", { name: "Organized" }).click();
    await page.waitForTimeout(300);
    return lines;
};
const stripe = view.locator('[data-env-group="Stripe"]');
await stripe.scrollIntoViewIfNeeded();
await stripe.hover();
await stripe.getByRole("button", { name: "Add a variable to Stripe" }).click();
check((await view.getByLabel("Key", { exact: true }).inputValue()) === "STRIPE_", "a group's + starts the key with the group's prefix");
await page.keyboard.type("price id");
await page.keyboard.press("Tab");
await page.keyboard.type("price_1QFAKE");
await page.keyboard.press("Enter");
await page.waitForTimeout(400);
check((await view.locator('[data-env-group="Stripe"] [data-key="STRIPE_PRICE_ID"]').count()) === 1, "the new key is in its group");
let lines = await raw();
check(lines[53] === "STRIPE_PRICE_ID=price_1QFAKE", `it is written under the group's last line, as line 54: ${lines[53]}`);

await view.getByRole("button", { name: "Add a variable", exact: true }).click();
await page.keyboard.type("LOG_LEVEL");
check((await view.locator("[data-env-draft]").innerText()).includes("Already on line 6") && (await view.getByRole("button", { name: "Add", exact: true }).isDisabled()), "a key the file sets already is refused");
await view.getByLabel("Key", { exact: true }).fill("");
await page.keyboard.type("loops api key");
await page.keyboard.press("Tab");
await page.keyboard.type("FAKE loops 123");
check((await view.locator("[data-env-lands]").innerText()).includes("New group") && (await view.locator("[data-env-lands]").innerText()).includes("Loops"), "the form says where a key lands, and that it makes a new group");
await page.keyboard.press("Enter");
await page.waitForTimeout(400);
check((await view.locator('[data-env-group="Loops"] [data-key="LOOPS_API_KEY"]').count()) === 1, "a new service makes its group");
lines = await raw();
check(lines.slice(-3).join(" | ") === ' | # Loops | LOOPS_API_KEY="FAKE loops 123"', `a new group goes at the end under its heading, quoted when needed: ${lines.slice(-3).join(" | ")}`);

const resend = view.locator('[data-key="RESEND_API_KEY"]');
await resend.scrollIntoViewIfNeeded();
await resend.getByRole("button", { name: "Set RESEND_API_KEY" }).click();
await page.keyboard.type("re_FAKE_123");
await page.keyboard.press("Enter");
await page.waitForTimeout(400);
check((await view.locator("[data-env-summary]").innerText()).includes("1 missing"), "a missing key once set is missing no more");
lines = await raw();
check(lines.at(-2) === "# Email: invites and the weekly results" && lines.at(-1) === "RESEND_API_KEY=re_FAKE_123", `it goes under the template's heading for it: ${lines.slice(-2).join(" | ")}`);

await view.getByRole("radio", { name: "Headings" }).click();
await view.getByRole("button", { name: "Add a heading", exact: true }).click();
await page.keyboard.type("Feature flags");
await page.keyboard.press("Tab");
await page.keyboard.type("feature group chat");
await page.keyboard.press("Tab");
await page.keyboard.type("true");
await page.keyboard.press("Escape");
check((await view.locator("[data-env-draft]").count()) === 0, "Escape closes the form, nothing written");
await view.getByRole("button", { name: "Add a heading", exact: true }).click();
await page.keyboard.type("Feature flags");
await page.keyboard.press("Tab");
await page.keyboard.type("feature group chat");
await page.keyboard.press("Tab");
await page.keyboard.type("true");
await page.keyboard.press("Enter");
await page.waitForTimeout(400);
check((await view.locator('[data-env-group="Feature flags"] [data-key="FEATURE_GROUP_CHAT"]').count()) === 1, "a new heading is a new group");
await view.getByRole("radio", { name: "Services" }).click();

check(errors.length === 0, `no page error${errors.length ? `: ${errors.join(" | ")}` : ""}`);
await page.evaluate(() => localStorage.removeItem("testing-ui.env.view"));
await browser.close();
if (failures.length) {
    console.log(`\n${failures.length} failed`);
    process.exit(1);
}
console.log("\nall passed");
