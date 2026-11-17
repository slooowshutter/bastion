// Proves the landing page's tour: node tests/landing/tour.mjs [variant]
// One scroll is one step (a wheel over the app or the text, a long trackpad push, a key), the whole page steps through with no error, the pointer's click
// really answers the approval, a click by the visitor reaches the app, the controls can be taken and given back, and a
// theme picked on the page reaches the app. Exits with code 1 on any failure. The dev server must run on PORT (4318).

import { chromium } from "/Users/marclamy/.local/share/pw/node_modules/playwright/index.mjs";

const variant = process.argv[2] ?? "keynote";
const port = process.env.PORT ?? "4318";
const failures = [];
const check = (ok, what) => {
    console.log(`${ok ? "ok  " : "FAIL"} ${what}`);
    if (!ok) failures.push(what);
};

const browser = await chromium.launch({ channel: "chrome" });
const context = await browser.newContext({ deviceScaleFactor: 1, viewport: { width: 1512, height: 945 } });
const tab = await context.newPage();
const errors = [];
tab.on("pageerror", (error) => errors.push(error.message));
tab.on("console", (message) => message.type() === "error" && !message.location()?.url?.includes("favicon") && errors.push(message.text()));

await tab.goto(`http://localhost:${port}/landing?v=${variant}&bare`, { waitUntil: "networkidle" });
await tab.waitForFunction(() => document.querySelector("iframe")?.contentWindow?.__demo, null, { timeout: 90000 });
await tab.waitForTimeout(1500);

const scrollTop = () => tab.evaluate(() => document.querySelector("[data-tour-scroller]").scrollTop);
const inApp = (fn, arg) => tab.evaluate(([source, value]) => new Function("doc", "arg", `return (${source})(doc, arg)`)(document.querySelector("iframe").contentDocument, value), [fn.toString(), arg]);
const goTo = (id, p) =>
    tab.evaluate(
        ([chapter, progress]) => {
            const box = document.querySelector("[data-tour-scroller]");
            const section = document.querySelector(`[data-chapter="${chapter}"]`);
            const top = section.getBoundingClientRect().top - box.getBoundingClientRect().top + box.scrollTop;
            box.scrollTop = top + progress * Math.max(1, section.offsetHeight - box.clientHeight) + 2;
        },
        [id, p],
    );

// The page moves in steps: one scroll goes to the next beat and no further, however long or hard the scroll was.
const toTop = async () => {
    await tab.evaluate(() => (document.querySelector("[data-tour-scroller]").scrollTop = 0));
    await tab.waitForTimeout(500);
};
const settle = () => tab.waitForTimeout(1700);
const frameBox = await tab.evaluate(() => {
    const plate = document.querySelector("[data-tour-plate]").getBoundingClientRect();
    return { x: plate.left + plate.width / 2, y: Math.min(window.innerHeight - 40, plate.top + 120) };
});

// 1. One push of the wheel over the app is one step.
await tab.mouse.move(frameBox.x, frameBox.y);
await tab.mouse.wheel(0, 120);
await settle();
const oneStep = await scrollTop();
check(oneStep > 100, "one push of the wheel over the app moves the page one step");
await tab.waitForTimeout(600);
check(Math.abs((await scrollTop()) - oneStep) < 3, "and the page rests there");

// 1a. A long push (a trackpad sends dozens of events, then a fading tail) is still one step.
await toTop();
for (const delta of [8, 30, 70, 110, 120, 110, 90, 70, 50, 36, 26, 18, 12, 8, 5, 3]) {
    await tab.mouse.wheel(0, delta);
    await tab.waitForTimeout(28);
}
await settle();
check(Math.abs((await scrollTop()) - oneStep) < 3, "a long push with its tail is one step too, not several");

// 1b. A second push, once the first has landed, is the next step. A push back returns.
await tab.mouse.wheel(0, 120);
await settle();
const twoSteps = await scrollTop();
check(twoSteps > oneStep + 100, "a second push goes one step further");
await tab.mouse.wheel(0, -120);
await settle();
check(Math.abs((await scrollTop()) - oneStep) < 3, "a push back returns one step");

// 1c. The wheel over the page's own text and navigation steps too.
for (const [x, y, what] of [[756, 300, "the headline"], [756, 24, "the navigation"]]) {
    await toTop();
    await tab.mouse.move(x, y);
    await tab.mouse.wheel(0, 240);
    await settle();
    check(Math.abs((await scrollTop()) - oneStep) < 3, `the wheel over ${what} moves the page one step`);
}

// 2. The keys: an arrow is one step, End and Home are the two ends.
await tab.evaluate(() => {
    window.focus();
    document.activeElement?.blur?.();
});
await toTop();
await tab.keyboard.press("ArrowDown");
await settle();
check(Math.abs((await scrollTop()) - oneStep) < 3, "the down arrow is one step");
await tab.keyboard.press("End");
await settle();
const total = await tab.evaluate(() => document.querySelector("[data-tour-scroller]").scrollHeight);
check((await scrollTop()) > total - 1200, "End goes to the foot of the page");
await tab.keyboard.press("Home");
await settle();
check((await scrollTop()) < 50, "Home goes back to the top");

// 2b. Every step, from the top to the foot, with no error on the way.
let steps = 0;
for (let before = -1; steps < 90; steps++) {
    const at = await scrollTop();
    if (at === before) break;
    before = at;
    await tab.keyboard.press("ArrowDown");
    await tab.waitForTimeout(1450);
}
check(steps > 40 && (await scrollTop()) > total - 1200, `the whole page in steps (${steps - 1} of them)`);
await toTop();

// 3. The pointer's click answers the approval.
await goTo("approve", 0.1);
await tab.waitForTimeout(1500);
check(await inApp((doc) => !!doc.querySelector("[data-demo='allow']")), "the approval waits again when the chapter comes back");
await goTo("approve", 0.55);
await tab.waitForTimeout(900);
await goTo("approve", 0.9);
await tab.waitForTimeout(3200);
check(await inApp((doc) => !doc.querySelector("[data-demo='allow']")), "the pointer clicked Allow");

// 4. A click by the visitor reaches the app.
await goTo("dock", 0.05);
await tab.waitForTimeout(1800);
const target = await tab.evaluate(() => {
    const frame = document.querySelector("iframe");
    const tabEl = frame.contentDocument.querySelector("[data-demo='tab-checks']");
    if (!tabEl) return null;
    const inside = tabEl.getBoundingClientRect();
    const world = frame.getBoundingClientRect();
    const scale = world.width / frame.offsetWidth;
    const x = world.left + (inside.left + inside.width / 2) * scale;
    const y = world.top + (inside.top + inside.height / 2) * scale;
    // Only when the tab shows through the look's opening on the app, and the frame itself is what is under that point.
    const plate = document.querySelector("[data-tour-plate]").getBoundingClientRect();
    const shown = x > plate.left + 4 && x < plate.right - 4 && y > plate.top + 4 && y < plate.bottom - 4;
    return shown && document.elementFromPoint(x, y) === frame ? { x, y } : null;
});
if (target) {
    await tab.mouse.click(target.x, target.y);
    await tab.waitForTimeout(500);
    check(await inApp((doc) => !!doc.querySelector("[data-demo='panel-checks']")?.offsetWidth), "a click on the Checks tab of the app opens it");
} else {
    console.log("skip the Checks tab is not on screen in this look at this moment");
}

// 5. The controls, taken and given back.
const take = tab.getByRole("button", { name: /try it yourself/i }).first();
if (await take.count()) {
    await take.click();
    await tab.waitForTimeout(1100);
    check(await tab.evaluate(() => document.querySelector("iframe").contentWindow.__demo.free === true), "Try it yourself hands the wheel to the app");
    await tab.keyboard.press("Escape");
    await tab.waitForTimeout(700);
    check(await tab.evaluate(() => document.querySelector("iframe").contentWindow.__demo.free === false), "Esc gives it back");
} else {
    check(false, "a button named Try it yourself exists");
}

// 6. A theme picked on the page reaches the app.
await goTo("themes", 0.2);
await tab.waitForTimeout(1500);
const swatch = tab.getByRole("radio", { name: "Clay" }).first();
if (await swatch.count()) {
    await swatch.click();
    await tab.waitForTimeout(700);
    const colors = await tab.evaluate(() => [getComputedStyle(document.documentElement).getPropertyValue("--theme-window"), getComputedStyle(document.querySelector("iframe").contentDocument.documentElement).getPropertyValue("--theme-window")]);
    check(colors[0].trim() === "#1d1715" && colors[1].trim() === "#1d1715", "the Clay swatch re-themes the page and the app");
    await tab.getByRole("radio", { name: "Cursor" }).first().click();
} else {
    check(false, "the theme swatches are on the themes chapter");
}

await browser.close();
if (errors.length) {
    console.log(`\npage errors (${errors.length}):`);
    for (const error of [...new Set(errors)].slice(0, 20)) console.log(`  ${error}`);
}
check(errors.length === 0, "no page error");
process.exit(failures.length ? 1 : 0);
