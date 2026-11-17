// Proves the Theme page of Settings: node tests/theme/customize.mjs
// The flush tab has a line on both sides and a full line under the tabs, a theme brings its own gap or line between panels, the page switches it,
// the gap slider moves the panels, a color and a code color reach the app, all of it survives a reload, and Reset gives
// the theme back. Exits with code 1 on any failure. The dev server must run on PORT (4318).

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
page.on("console", (message) => message.type() === "error" && !message.text().includes("404") && errors.push(message.text()));

await page.goto(`http://localhost:${port}/?bare`, { waitUntil: "networkidle", timeout: 120000 });
await page.evaluate(() => {
    localStorage.clear();
    localStorage.setItem("pitwall-themes.variant", "cursor");
});
await page.reload({ waitUntil: "networkidle" });
await page.waitForSelector(".dv-groupview");
await page.waitForTimeout(600);

const lines = () => page.evaluate(() => document.querySelector(".dv-graphite")?.classList.contains("dv-lines"));
// The space between the chat and the panel on its right: two groups side by side, the smallest gap between them.
const gap = () =>
    page.evaluate(() => {
        const boxes = [...document.querySelectorAll(".dv-groupview")].map((group) => group.getBoundingClientRect());
        const gaps = boxes.flatMap((a) => boxes.filter((b) => b.left >= a.right - 1 && b.top < a.bottom && b.bottom > a.top).map((b) => Math.round(b.left - a.right)));
        return Math.min(...gaps);
    });
const accent = () => page.evaluate(() => document.documentElement.style.getPropertyValue("--theme-accent"));
const openTheme = async () => {
    await page.keyboard.press("Meta+Comma");
    await page.locator('nav[aria-label="Settings sections"] button', { hasText: "Theme" }).click();
    await page.waitForTimeout(250);
};
const closeSettings = async () => {
    await page.keyboard.press("Escape");
    await page.waitForTimeout(300);
};
const typeColor = async (label, color) => {
    const field = page.getByLabel(`${label}, as a color code`);
    await field.fill(color);
    await field.press("Enter");
};

const shadow = await page.evaluate(() => getComputedStyle(document.querySelector(".dv-tab.dv-active-tab")).boxShadow);
check(/1px 0px 0px 0px/.test(shadow) && /-1px 0px 0px 0px/.test(shadow), `the flush tab in front has a line on both sides (${shadow})`);
check(await lines(), "Cursor keeps its panels flush, with a line between them");
// The line under the tabs: drawn by the tab bar, and the tab in front stops above it instead of covering it.
const tabLine = () =>
    page.evaluate(() => {
        const head = document.querySelector(".dv-tabs-and-actions-container");
        const tab = head.querySelector(".dv-tab.dv-active-tab");
        const shadow = getComputedStyle(head).boxShadow;
        return { drawn: shadow.includes("-1px") && !shadow.startsWith("rgba(0, 0, 0, 0)"), above: tab.getBoundingClientRect().bottom <= head.getBoundingClientRect().bottom - 1 };
    });
const bar = () => page.evaluate(() => Math.round(document.querySelector(".dv-tabs-and-actions-container").getBoundingClientRect().height));
check((await bar()) === 35, `flush tabs sit in a compact 35 px bar (${await bar()})`);
const under = await tabLine();
check(under.drawn && under.above, `a full line runs under the tabs, below the tab in front (${JSON.stringify(under)})`);
check((await gap()) === 0, "flush panels touch");

// Depth: the work (a chat) is lit, the frame around it (Workspaces, the tab bars) steps back, and a flush tab in front opens into its panel.
const surfaces = () =>
    page.evaluate(() => {
        const fill = (element) => element && getComputedStyle(element).backgroundColor;
        const work = document.querySelector('[data-surface="work"]')?.closest(".dv-groupview");
        return {
            work: fill(work?.querySelector(".dv-content-container")),
            frame: fill(document.querySelector('[data-demo="panel-workspaces"]')?.closest(".dv-content-container")),
            bar: fill(work?.querySelector(".dv-tabs-and-actions-container")),
            tab: fill(work?.querySelector(".dv-tab.dv-active-tab")),
        };
    });
const layered = await surfaces();
check(layered.work !== layered.frame && layered.bar === layered.frame, `the chat is lit and the frame steps back (${JSON.stringify(layered)})`);
check(layered.tab === layered.work, `the flush tab in front takes the color of its chat (${layered.tab})`);

await openTheme();
await page.getByRole("radio", { name: "Gap", exact: true }).click();
await page.waitForTimeout(300);
check(!(await lines()), "Gap takes the lines away");
check((await gap()) === 8, `the panels move 8 px apart (${await gap()})`);

const slider = page.getByRole("slider", { name: "Gap" });
await slider.focus();
for (let step = 0; step < 4; step++) await slider.press("ArrowRight");
await page.waitForTimeout(300);
check((await gap()) === 16, `the slider moves them 16 px apart (${await gap()})`);

await page.getByRole("switch", { name: "Line under tabs" }).click();
await page.waitForTimeout(200);
check(!(await tabLine()).drawn, "the line under the tabs can be turned off");
await page.getByRole("switch", { name: "Line under tabs" }).click();

await typeColor("Accent", "#ff3366");
check((await accent()) === "#ff3366", `a typed accent reaches the app (${await accent()})`);
await typeColor("Accent", "tomato");
check((await accent()) === "#ff6347", `a color name reads too (${await accent()})`);

await typeColor("Variables", "#ff0000");
await page.waitForTimeout(400);
await closeSettings();
const red = () =>
    page.evaluate(() => [...document.querySelectorAll("#v11-root .dv-content-container span")].filter((span) => span.children.length === 0 && span.textContent === "value").map((span) => getComputedStyle(span).color));
check((await red()).includes("rgb(255, 0, 0)"), `the variables of the code turn red (${(await red()).slice(0, 3)})`);

await page.reload({ waitUntil: "networkidle" });
await page.waitForSelector(".dv-groupview");
await page.waitForTimeout(600);
check(!(await lines()) && (await gap()) === 16, "the gap and its size survive a reload");
check((await accent()) === "#ff6347", "the accent survives a reload");
check((await red()).includes("rgb(255, 0, 0)"), "the code color survives a reload");

await openTheme();
await page.getByRole("button", { name: "Reset Cursor" }).first().click();
await page.getByRole("button", { name: "Reset code colors" }).click();
await page.waitForTimeout(400);
await closeSettings();
check(await lines(), "Reset gives Cursor its lines back");
check((await accent()) === "#3ba3f5", `and its own accent (${await accent()})`);
check(!(await red()).includes("rgb(255, 0, 0)"), "and the code its own colors");

// One button on the Theme page gives everything on it back: the theme as it was made, and the code colors.
await openTheme();
const resetAll = page.getByRole("button", { name: "Reset to defaults" });
check(await resetAll.isDisabled(), "Reset to defaults waits while nothing is changed");
await page.getByRole("radio", { name: "Gap", exact: true }).click();
const depth = page.getByRole("slider", { name: "Depth" });
await depth.focus();
await depth.press("Home");
await typeColor("Variables", "#ff0000");
await page.waitForTimeout(400);
const flat = await surfaces();
check(flat.work === flat.frame, `Depth at Flat makes the chat and the frame one color (${JSON.stringify(flat)})`);
check((await page.getByText(/Cursor, 3 changes/).count()) === 1, "the page counts the 3 changes");
await resetAll.click();
await page.waitForTimeout(400);
check(await resetAll.isDisabled(), "and after Reset to defaults nothing is changed");
await closeSettings();
const back = await surfaces();
check((await lines()) && back.work !== back.frame && !(await red()).includes("rgb(255, 0, 0)"), "Reset to defaults gives back the lines, the depth and the code colors");

await page.evaluate(() => localStorage.setItem("pitwall-themes.variant", "graphite"));
await page.reload({ waitUntil: "networkidle" });
await page.waitForSelector(".dv-groupview");
await page.waitForTimeout(600);
check(!(await lines()) && (await gap()) === 8, "Graphite brings its own 8 px gap");
check((await bar()) === 44, `and its floating tabs keep a 44 px bar (${await bar()})`);

check(errors.length === 0, `no page errors${errors.length ? `: ${errors.join(" | ")}` : ""}`);
await browser.close();
if (failures.length) {
    console.log(`\n${failures.length} failed`);
    process.exit(1);
}
console.log("\nall passed");
