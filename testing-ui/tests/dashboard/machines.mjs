// Proves the Machines page of the Dashboard: node tests/dashboard/machines.mjs [--theme clay] [--shots]
// A click on a Mac shows it in depth, Keep awake turns off and on and the card says what that means, "Run them here"
// moves the Mac of new workspaces, "Set up this Mac" walks its steps, installs the missing tools and stops on the logins,
// "Log in" ends it, "Make it a server" makes it one, and an allowed command can be removed.
// --shots also writes shots/dashboard/machines-<moment>[-<theme>].png. Exits with code 1 on any failure.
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
tab.on("console", (message) => message.type() === "error" && !message.location()?.url?.includes("favicon") && errors.push(message.text()));
const shot = async (name) => shots && (await tab.screenshot({ path: new URL(`../../shots/dashboard/machines-${name}${theme ? `-${theme}` : ""}.png`, import.meta.url).pathname }));
const text = (selector) => tab.locator(selector).first().innerText();
const toast = async () => (await tab.locator("[role=status]").allInnerTexts()).join(" | ");

await tab.goto(`http://localhost:${port}/dashboard?page=machines&bare`, { waitUntil: "networkidle" });
await tab.waitForSelector('[data-demo="machines-list"]');
await tab.waitForTimeout(900);

// 1. The list: three Macs, Home Mac in depth.
check((await tab.locator('[data-demo="machines-list"] [data-mac]').count()) === 3, "the list shows three Macs");
check((await text('[data-demo="machines-facts"]')).includes("Home Mac"), "Home Mac is shown in depth at first");
check((await text('[data-demo="machines-allow"]')).includes("npm test"), "its allow list holds the commands always allowed on it");

// 2. Keep awake off on Home Mac: the card warns that it can sleep while agents work. Then on again.
const home = tab.locator('[data-mac="home"]');
await home.locator(".ui-swc__row").click();
await tab.waitForTimeout(300);
check((await home.innerText()).includes("It can sleep while"), "Keep awake off: the card says the Mac can sleep while agents work");
check(/can now sleep/.test(await toast()), "a toast says what Keep awake off means");
await shot("awake-off");
await home.locator(".ui-swc__row").click();
await tab.waitForTimeout(300);
check((await home.innerText()).includes("Kept awake while agents work"), "Keep awake on again");

// 3. Remove an allowed command.
const allowed = tab.locator('[data-demo="machines-allow"] li');
const before = await allowed.count();
await allowed.first().hover();
await allowed.first().getByRole("button").click();
await tab.waitForTimeout(200);
check((await allowed.count()) === before - 1, "Remove takes a command off the allow list");

// 4. This Mac in depth: not ready, no server.
await tab.locator('[data-mac="this"]').getByRole("button", { name: "This Mac" }).click();
await tab.waitForTimeout(400);
const facts = '[data-demo="machines-facts"]';
check((await text(facts)).includes("MacBook Air"), "a click on This Mac shows it in depth");
check(/Not yet: 5 tools/.test(await text(facts)), "This Mac is not ready as a server: 5 tools are missing");
await shot("this-before");

// 5. New workspaces run on This Mac.
await tab.locator('[data-demo="machines-new-here"]').click();
await tab.waitForTimeout(200);
check((await tab.locator('[data-mac="this"]').innerText()).includes("New workspaces"), "Run them here: This Mac takes the new workspaces");
check(!(await home.innerText()).includes("New workspaces"), "and Home Mac no longer does");

// 6. Open a terminal.
await tab.locator('[data-demo="machines-terminal"]').click();
await tab.waitForTimeout(200);
check(/Opened a terminal on This Mac/.test(await toast()), "Open a terminal says where it opened");

// 7. Set up this Mac: the trail runs, then waits for the logins.
await tab.locator('[data-demo="machines-setup-run"]').click();
await tab.waitForTimeout(1500);
check((await tab.locator('[data-demo="machines-setup"] [data-state="running"], [data-demo="machines-setup"] [aria-current="step"]').count()) > 0 || /Asking|Checking|Installing|Copying/.test(await text('[data-demo="machines-setup"]')), "Set up this Mac: a step runs");
await shot("setup-running");
await tab.waitForFunction(() => /Log in/.test(document.querySelector('[data-demo="machines-setup"]')?.textContent ?? "") || /Needs you/.test(document.querySelector('[data-demo="machines-setup"]')?.textContent ?? ""), null, { timeout: 30000 });
await tab.waitForTimeout(500);
check(/not logged in/.test(await text(facts)), "after the steps, only the logins are missing");
await shot("setup-needs-you");

// 8. Log in ends the setup.
const trail = tab.locator('[data-demo="machines-setup"]');
// "Needs you" opens the question, with its answer under it.
if (await trail.getByRole("button", { name: "Log in" }).evaluate((button) => Boolean(button.closest("[inert]")))) await trail.getByRole("button", { name: "Needs you", exact: true }).click();
await tab.waitForTimeout(400);
await shot("setup-question");
await trail.getByRole("button", { name: "Log in" }).click();
await tab.waitForFunction(() => /Ready as a server\s*Yes/.test(document.querySelector('[data-demo="machines-facts"]')?.textContent ?? ""), null, { timeout: 15000 });
check(true, "Log in: This Mac is ready as a server");
check((await text('[data-demo="machines-setup"]')).includes("5/5"), "the trail shows 5 of 5 steps done");
await shot("setup-done");

// 9. Make it a server.
await tab.locator('[data-demo="machines-make-server"]').click();
await tab.waitForTimeout(300);
check((await text(facts)).includes("Server"), "Make it a server: This Mac is a server");
check((await tab.locator('[data-mac="this"]').innerText()).includes("Kept awake"), "and it is kept awake");
check((await tab.locator('[data-demo="machines-make-server"]').count()) === 0, "the button leaves once done");
await shot("server");

check(errors.length === 0, `no page error${errors.length ? `: ${[...new Set(errors)].slice(0, 3).join(" / ")}` : ""}`);
await browser.close();
if (failures.length) {
    console.log(`\n${failures.length} failed`);
    process.exit(1);
}
console.log("\nall passed");
