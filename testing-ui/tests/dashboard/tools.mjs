// Proves the Tools page of the Dashboard: node tests/dashboard/tools.mjs [--theme clay] [--shots]
// Command-line tools: a missing tool installs from its cell, "Only the differences" hides the rows that agree, a step
// removed from the plan is skipped, "Run plan" really fills the gaps of This Mac, and a login opens from its cell.
// MCP servers: a mark turns a server on for one agent and the row becomes "On everywhere", the block gives its marks
// back under the pointer, "Move to the hub", "Log in" and "Try again" work, and the Mac can be changed.
// --shots also writes shots/dashboard/tools-<moment>[-<theme>].png. Exits with code 1 on any failure.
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
if (theme) await context.addInitScript((id) => window.localStorage.setItem("bastion-themes.variant", id), theme);
const tab = await context.newPage();
const errors = [];
tab.on("pageerror", (error) => errors.push(error.message));
tab.on("console", (message) => message.type() === "error" && !message.location()?.url?.includes("favicon") && errors.push(message.text()));
const shot = async (name) => shots && (await tab.screenshot({ path: new URL(`../../shots/dashboard/tools-${name}${theme ? `-${theme}` : ""}${width === 1512 ? "" : `-${width}`}.png`, import.meta.url).pathname }));
const cell = (tool, mac) => tab.locator(`[data-tool="${tool}"] td[data-mac="${mac}"]`);
const row = (server) => tab.locator(`[data-server="${server}"]`);

await tab.goto(`http://localhost:${port}/dashboard?page=tools&bare`, { waitUntil: "networkidle" });
await tab.waitForSelector('[data-demo="tools-table"]');
await tab.waitForTimeout(900);

// 1. The table: the tools of the projects first, one block for a tool that is the same everywhere.
const table = tab.locator('[data-demo="tools-table"]');
check((await table.locator("tbody th[scope=colgroup]").first().innerText()) === "Used by your projects", 'the group "Used by your projects" comes first');
check((await table.locator(".tools-same").count()) >= 4, "a tool that is the same on every Mac shows one block");
check((await cell("supabase", "work").innerText()).includes("Not installed"), "Supabase is not installed on Work Mac");

// 2. Install from the cell.
await cell("supabase", "work").hover();
await tab.waitForTimeout(250);
await shot("cell-hover");
await cell("supabase", "work").getByRole("button").click();
const seen = (source, what) => tab.waitForFunction(source, null, { timeout: 4000, polling: 50 }).then(() => true, () => false).then((ok) => check(ok, what));
await seen(() => document.querySelector('[data-tool="supabase"] td[data-mac="work"]')?.textContent?.includes("Installing"), "Install: the cell says it installs");
await tab.waitForFunction(() => document.querySelector('[data-tool="supabase"] td[data-mac="work"]')?.textContent?.includes("2.58.5"), null, { timeout: 8000 });
check((await cell("supabase", "work").innerText()).includes("Not logged in"), "then it shows the version, not logged in: a login is never copied");

// 3. Only the differences.
const rows = () => table.locator("tbody tr[data-tool]").count();
const all = await rows();
await tab.locator('[data-demo="tools-only-gaps"]').locator("xpath=ancestor::label").click();
await tab.waitForTimeout(300);
check((await rows()) < all && (await table.locator(".tools-same").count()) === 0, "Only the differences hides the rows that agree");
await shot("only-differences");
await tab.locator('[data-demo="tools-only-gaps"]').locator("xpath=ancestor::label").click();
await tab.waitForTimeout(300);
check((await rows()) === all, "and brings them back");

// 4. The plan: remove a step to skip a tool, then run it.
const plan = tab.locator('[data-demo="tools-match"]');
const steps = () => plan.locator("ol > li").count();
check((await steps()) === 5, "the plan lists the 5 gaps of This Mac");
await plan.locator("ol > li", { hasText: "Codex" }).hover();
await plan.getByRole("button", { name: /Remove .*Codex/ }).click();
await tab.waitForTimeout(500);
check((await steps()) === 4, "a removed step leaves the plan");
await shot("plan");
await plan.getByRole("button", { name: "Run plan" }).click();
await seen(() => document.querySelector('[data-demo="tools-table"] td[data-mac="this"][data-state="busy"]') !== null, "Run plan: a cell of This Mac installs");
await tab.waitForTimeout(500);
await shot("plan-running");
await tab.waitForFunction(() => /Done in/.test(document.querySelector('[data-demo="tools-match"]')?.textContent ?? ""), null, { timeout: 30000 });
check((await plan.innerText()).includes("This Mac has the 4 tools you kept"), "the plan says what This Mac now has");
check((await cell("uv", "this").count()) === 0 || (await cell("uv", "this").innerText()).includes("0.9.7"), "the gaps are filled: uv is on This Mac");
check((await cell("gh", "this").count()) === 0, "GitHub is the same on every Mac now, one block");
check((await cell("codex", "this").innerText()).includes("Not installed"), "the skipped tool was left alone");
await tab.waitForTimeout(400);
await shot("plan-done");

// 5. A login from its cell.
await cell("vercel", "this").getByRole("button").click();
await tab.waitForFunction(() => document.querySelector('[data-tool="vercel"] td[data-mac="this"]')?.textContent?.includes("Logged in"), null, { timeout: 8000 });
check(true, "Log in from a cell: Vercel is logged in on This Mac");

// 5b. A tool no Mac has: one block, and one click installs it on every Mac.
const aws = tab.locator('[data-tool="aws"]');
await aws.scrollIntoViewIfNeeded();
check((await aws.innerText()).includes("Not installed on any Mac"), "a tool no Mac has shows one block");
await aws.getByRole("button", { name: "Install aws on every Mac" }).click();
await tab.waitForFunction(() => document.querySelectorAll('[data-tool="aws"] td[data-mac]').length === 3 && document.querySelector('[data-tool="aws"]')?.textContent?.includes("2.31.8"), null, { timeout: 8000 });
check((await aws.locator("td[data-mac]").count()) === 3, "Install on every Mac: AWS is on the three Macs, each waiting for its login");
await tab.waitForTimeout(300);
await shot("installed-everywhere");

// 6. MCP servers.
await tab.getByRole("tab", { name: /MCP servers/ }).click();
await tab.waitForSelector('[data-demo="mcp-table"]');
await tab.waitForTimeout(500);
const mcp = tab.locator('[data-demo="mcp-table"]');
const blocks = () => mcp.locator(".mcp-cells[data-everywhere]").count();
check((await mcp.locator("tbody tr").count()) === 7, "the MCP table has one row for each server of Home Mac");
check((await blocks()) === 2, 'two servers are "On everywhere", as one block each');
await shot("mcp");

await row("supabase").getByRole("button", { name: "Supabase for Codex" }).click();
await tab.waitForTimeout(300);
check((await blocks()) === 3, "turned on for Codex, Supabase becomes On everywhere");
await row("github").hover();
await tab.waitForTimeout(300);
await shot("mcp-hover");
await row("github").getByRole("button", { name: "GitHub for Cursor" }).click();
await tab.waitForTimeout(300);
check((await blocks()) === 2 && (await row("github").getByRole("button", { name: "GitHub for Cursor" }).getAttribute("aria-pressed")) === "false", "under the pointer the block gives its marks back: GitHub is off for Cursor");

await row("context7").getByRole("button", { name: "Move to the hub" }).click();
await tab.waitForTimeout(300);
check((await row("context7").innerText()).includes("Hub") && (await row("context7").locator(".mcp-cells[data-everywhere]").count()) === 1, "Move to the hub: Context7 is on everywhere");

await row("linear").getByRole("button", { name: "Log in" }).click();
await tab.waitForFunction(() => document.querySelector('[data-server="linear"]')?.textContent?.includes("Connected"), null, { timeout: 8000 });
check((await row("linear").innerText()).includes("23"), "Log in: Linear is connected and gives 23 tools");
await row("figma").getByRole("button", { name: "Try again" }).click();
await tab.waitForFunction(() => document.querySelector('[data-server="figma"]')?.textContent?.includes("Connected"), null, { timeout: 8000 });
check(true, "Try again: Figma is connected");
check((await row("figma").locator('[data-cell="never"]').count()) === 1, "Codex cannot use Figma's server: not possible");
await tab.mouse.move(10, 400);
await tab.waitForTimeout(300);
await shot("mcp-after");

// 7. Another Mac.
await mcp.page().getByRole("combobox", { name: "The Mac whose servers show" }).click();
await tab.getByRole("option", { name: /Work Mac/ }).click();
await tab.waitForTimeout(400);
check((await mcp.locator("tbody tr").count()) === 4, "Work Mac has its own servers");
await shot("mcp-work");

check(errors.length === 0, `no page error${errors.length ? `: ${[...new Set(errors)].slice(0, 3).join(" / ")}` : ""}`);
await browser.close();
if (failures.length) {
    console.log(`\n${failures.length} failed`);
    process.exit(1);
}
console.log("\nall passed");
