// Proves the Usage page of the Dashboard: node tests/dashboard/usage.mjs [--theme clay] [--shots] [--size 900x900]
// The account cards switch between the 5-hour window and the week, an account becomes the one of new chats, the spend
// switches between today and the week (the total, the models and the workspaces follow), a waiting chat is disarmed by
// its own switch, the longest wait and the setting change what the chats do at the reset, and "Continue on account b"
// asks first, then takes the chat off the list.
// --shots also writes shots/dashboard/usage-<moment>[-<theme>].png. Exits with code 1 on any failure.
// The dev server must run on PORT (4318).

import { chromium } from "/Users/marclamy/.local/share/pw/node_modules/playwright/index.mjs";

const args = process.argv.slice(2);
const option = (name) => (args.includes(`--${name}`) ? args[args.indexOf(`--${name}`) + 1] : null);
const theme = option("theme");
const shots = args.includes("--shots");
const [width, height] = (option("size") ?? "1512x945").split("x").map(Number);
const port = process.env.PORT ?? "4318";
const failures = [];
const check = (ok, what) => {
    console.log(`${ok ? "ok  " : "FAIL"} ${what}`);
    if (!ok) failures.push(what);
};

const browser = await chromium.launch({ channel: "chrome" });
const context = await browser.newContext({ deviceScaleFactor: 1, viewport: { width, height } });
if (theme) await context.addInitScript((id) => window.localStorage.setItem("pitwall-themes.variant", id), theme);
const tab = await context.newPage();
const errors = [];
tab.on("pageerror", (error) => errors.push(error.message));
tab.on("console", (message) => message.type() === "error" && !message.location()?.url?.includes("favicon") && errors.push(message.text()));
const shot = async (name) => shots && (await tab.screenshot({ path: new URL(`../../shots/dashboard/usage-${name}${theme ? `-${theme}` : ""}${width === 1512 ? "" : `-${width}`}.png`, import.meta.url).pathname }));
const text = (selector) => tab.locator(selector).first().innerText();
// Scrolls the page's own scroller (the window itself never scrolls) until the block is near the top of it.
const scrollTo = (selector) =>
    tab.locator(selector).first().evaluate((node) => {
        const box = node.closest("[data-dashboard-page]");
        box.scrollTop += node.getBoundingClientRect().top - box.getBoundingClientRect().top - 24;
    });

await tab.goto(`http://localhost:${port}/dashboard?page=usage&bare`, { waitUntil: "networkidle" });
await tab.waitForSelector('[data-demo="usage-accounts"]');
// The meters count up when they come into view: wait until a card reads the number given.
const reads = (index, number) =>
    tab
        .waitForFunction(([at, value]) => new RegExp(`(^|\\D)${value}\\s*of 100 %`).test(document.querySelectorAll('[data-demo="usage-accounts"] > section.ui-umc')[at]?.innerText ?? ""), [index, number], { timeout: 6000 })
        .then(() => true, () => false);

// 1. The accounts: three cards, the 5-hour window first.
const cards = tab.locator('[data-demo="usage-accounts"] > section.ui-umc');
check((await cards.count()) === 3, "one card for each Claude account");
check(await reads(0, 21), "account b has used 21% of its 5-hour window, as the Overview says");
check((await cards.nth(1).innerText()).includes("Fable this week"), "account a shows its Fable limit");

// 2. Switch the window to the week: every card follows.
await cards.nth(0).getByRole("radio", { name: "Week" }).click();
check(await reads(0, 38), "Week: account b shows 38% of its week");
check(await reads(1, 17), "and account a follows with 17%");
check((await cards.nth(0).innerText()).includes("resets Friday at 9:00 AM"), "the card says when the week resets");
await shot("week");
await cards.nth(1).getByRole("radio", { name: "5 hours" }).click();
check(await reads(0, 21), "5 hours again");

// 3. The account of new chats.
await cards.nth(2).getByRole("button", { name: "Use for new chats" }).click();
await tab.waitForTimeout(500);
check((await cards.nth(2).innerText()).includes("New chats start here"), "Use for new chats: account c takes the new chats");

// 4. The period of the spend.
await scrollTo('[data-demo="usage-models"]');
const models = '[data-demo="usage-models"]';
const spendOf = async () => (await text(models)).match(/\$[\d,.]+/)?.[0];
const day = await spendOf();
await tab.locator(models).getByRole("radio", { name: "Week" }).click();
await tab.waitForTimeout(1400);
const week = await spendOf();
check(day !== week && week === "$318.40", `the spend switches from today (${day}) to the week (${week})`);
check((await text('[data-demo="usage-spend"]')).includes("This week by workspace"), "the workspaces follow the period");
await shot("spend-week");
await tab.locator(models).getByRole("radio", { name: "Today" }).click();
await tab.waitForTimeout(1200);
check((await text('[data-demo="usage-spend"]')).includes("Today by workspace"), "and come back to today");

// 5. Chats that wait for a reset.
await scrollTo('[data-demo="usage-waiting"]');
const waitingBox = tab.locator('[data-demo="usage-waiting"]');
const order = tab.locator('[data-demo^="usage-order"]:visible');
const waits = waitingBox.locator("[data-wait]");
check((await waits.count()) === 2, "two chats wait for the Fable reset of account a");
check((await waits.nth(0).innerText()).includes("Continues Thursday at 6:01 PM"), "the oldest continues one minute after the reset");
check((await waits.nth(1).innerText()).includes("30 seconds later"), "the next one 30 seconds later");
await shot("waiting");

// its own switch
await waits.nth(1).locator(".ui-swc__row").click();
await tab.waitForTimeout(300);
check((await waits.nth(1).innerText()).includes("Waits for you"), "a chat's own switch off: it waits for you");
await waits.nth(1).locator(".ui-swc__row").click();
await tab.waitForTimeout(300);

// the longest wait
await waitingBox.getByRole("radio", { name: "24 hours" }).click();
await tab.waitForTimeout(400);
check((await waits.nth(0).innerText()).includes("the reset is too far"), "Longest wait 24 hours: a reset in 4 days waits for you");
await shot("longest-wait");
await waitingBox.getByRole("radio", { name: "Any" }).click();
await tab.waitForTimeout(400);
check((await waits.nth(0).innerText()).includes("Continues Thursday"), "Any: they continue by themselves again");

// the setting
await waitingBox.locator(".ui-crdc__action .ui-swc__row").click();
await tab.waitForTimeout(400);
check((await waits.nth(0).innerText()).includes("Waits for you") && (await waits.nth(1).innerText()).includes("Waits for you"), "Continue at the reset off: every chat waits for you");
await waitingBox.locator(".ui-crdc__action .ui-swc__row").click();
await tab.waitForTimeout(400);

// another account, after a question
await waits.nth(0).getByRole("button", { name: "Continue on account b" }).click();
await tab.waitForTimeout(300);
check((await waits.nth(0).innerText()).includes("no cache"), "Continue on account b asks first, with what it costs");
await shot("confirm");
await waits.nth(0).getByRole("button", { name: "Continue", exact: true }).click();
await tab.waitForTimeout(400);
check((await waits.count()) === 1, "Continue: the chat goes on and leaves the list");
check((await text('[data-demo="usage-summary"]')).includes("1 chat of account a waits"), "the sentence on top follows");

// the switch of accounts
await order.locator(".ui-swc__row").click();
await tab.waitForTimeout(300);
check((await order.innerText()).includes("stays on its account"), "Switch accounts at the limit off: the card says what that means");
await shot("after");

check(errors.length === 0, `no page error${errors.length ? `: ${[...new Set(errors)].slice(0, 3).join(" / ")}` : ""}`);
await browser.close();
if (failures.length) {
    console.log(`\n${failures.length} failed`);
    process.exit(1);
}
console.log("\nall passed");
