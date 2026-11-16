// Proves the vector map works: hover a point, click one and see its 10 neighbors, zoom and pan, lasso points and see
// the list, color by date, filter by payload, Find similar with ranked hits and the histogram, and all five variants.
//   node tests/data/vectors-map.mjs        (the dev server runs on port 55000)

import { chromium } from "/Users/marclamy/.local/share/pw/node_modules/playwright/index.mjs";

const base = `http://localhost:${process.env.PORT ?? "55000"}/data/vectors-map`;
const browser = await chromium.launch({ channel: "chrome" });
const page = await browser.newPage({ viewport: { width: 1512, height: 945 } });
page.setDefaultTimeout(30_000);
const errors = [];
page.on("pageerror", (error) => errors.push(error.message));
page.on("console", (message) => message.type() === "error" && !message.text().includes("favicon") && errors.push(message.text()));
let failed = false;
const check = (ok, what) => {
    console.log(`${ok ? "ok  " : "FAIL"} ${what}`);
    if (!ok) failed = true;
};

const open = async (query) => {
    await page.goto(`${base}?${query}&bare`, { waitUntil: "load", timeout: 180_000 });
    await page.locator('[data-shot="vector-map"]').waitFor();
    await page.waitForTimeout(500);
};
const label = async (group) => {
    const box = await page.locator(`[data-group="${group}"]`).boundingBox();
    if (!box) throw new Error(`no label for ${group}`);
    return { x: box.x + box.width / 2, y: box.y + box.height / 2 };
};

try {
    await open("variant=a");
    const map = page.locator('[data-shot="vector-map"]');

    // Hover a point: its text comes in a tooltip.
    const swims = await label("swims");
    await page.mouse.move(swims.x, swims.y + 18);
    await page.waitForTimeout(250);
    const tip = page.locator('[role="tooltip"]');
    check((await tip.isVisible()) && (await tip.innerText()).length > 20, `hover shows the note: "${(await tip.innerText()).split("\n")[0].slice(0, 60)}"`);

    // Click it: its payload and 10 nearest neighbors, with scores.
    await page.mouse.click(swims.x, swims.y + 18);
    await page.getByText("10 nearest neighbors").waitFor();
    const scores = await page.locator('section[aria-label="Nearest neighbors"] li').allInnerTexts();
    check(scores.length === 10 && scores.every((row) => /0\.\d{3}/.test(row)), `click lists 10 neighbors with scores (${scores.length})`);
    await page.keyboard.press("Escape");
    await map.focus();
    await page.keyboard.press("Escape");

    // Zoom at a place, then pan: the group names move with the map.
    const before = [await label("swims"), await label("hikes")];
    await page.mouse.move(swims.x, swims.y);
    for (let i = 0; i < 4; i++) await page.mouse.wheel(0, -120);
    await page.waitForTimeout(700);
    const after = [await label("swims"), await label("hikes")];
    const spread = (pair) => Math.hypot(pair[0].x - pair[1].x, pair[0].y - pair[1].y);
    check(spread(after) > spread(before) * 1.5, `wheel zooms in (names ${Math.round(spread(before))} px apart, then ${Math.round(spread(after))} px)`);
    const start = await label("swims");
    await page.mouse.move(700, 500);
    await page.mouse.down();
    await page.mouse.move(640, 460, { steps: 6 });
    await page.mouse.move(580, 420, { steps: 6 });
    await page.mouse.up();
    await page.waitForTimeout(200);
    const moved = await label("swims");
    check(Math.abs(moved.x - start.x + 120) < 3 && Math.abs(moved.y - start.y + 80) < 3, `drag pans by the drag (${Math.round(moved.x - start.x)}, ${Math.round(moved.y - start.y)})`);
    await page.getByRole("button", { name: "Fit the whole map" }).click();
    await page.waitForTimeout(400);

    // Lasso: draw around the race days and see their list.
    await page.getByRole("button", { name: /Draw a lasso/ }).click();
    const race = await label("race-days");
    await page.mouse.move(race.x - 40, race.y - 30);
    await page.mouse.down();
    for (let turn = 0; turn <= 24; turn++) {
        const angle = (turn / 24) * Math.PI * 2 - Math.PI * 0.8;
        await page.mouse.move(race.x + Math.cos(angle) * 50, race.y + Math.sin(angle) * 36);
    }
    await page.mouse.up();
    const heading = page.getByText(/points? in the lasso/);
    await heading.waitFor();
    const rows = await page.locator('[aria-label="Points in the lasso"] [role="listitem"]').count();
    check(rows > 3, `lasso lists its points: "${await heading.innerText()}", ${rows} rows drawn`);
    await page.getByRole("button", { name: "Clear the lasso" }).click();

    // Color by date: the gradient replaces the sports.
    await page.getByRole("button", { name: "Color by sport_type" }).click();
    await page.getByRole("menuitem", { name: /^date/ }).click();
    check(await page.getByRole("button", { name: "Color by date" }).isVisible(), "color by date");
    check(await page.getByRole("slider", { name: /Dates of the notes/ }).isVisible(), "the date strip carries the gradient");
    await page.getByRole("button", { name: "Color by date" }).click();
    await page.getByRole("menuitem", { name: /^sport_type/ }).click();

    // Filter by payload: sport_type = Run fades the rest.
    await page.getByRole("button", { name: "Show only Run" }).click();
    const filter = page.getByRole("status").filter({ hasText: "sport_type = Run" });
    check(await filter.isVisible(), `filter by payload: "${(await filter.innerText()).replace(/\s+/g, " ")}"`);
    await page.getByRole("button", { name: "Clear the filter" }).click();

    // Find similar from the sentence: ranked hits, and the histogram that shows the gap.
    const field = page.getByRole("textbox", { name: "Find similar to a sentence" });
    await field.fill("knee pain after long runs");
    await field.press("Enter");
    const hits = page.locator('ol[aria-label="The 10 hits"] li');
    await hits.first().waitFor();
    check((await hits.count()) === 10, `Find similar ranks 10 hits, the first: "${(await hits.first().innerText()).split("\n")[1]}"`);
    const caption = await page.locator("figure figcaption").innerText();
    check(/stand clear/.test(caption), `the histogram reads the gap: "${caption}"`);

    // The five variants: each draws the map and answers a search.
    for (const variant of ["a", "b", "c", "d", "e"]) {
        await open(`variant=${variant}`);
        const name = await page.evaluate(() => document.title);
        const input = page.getByRole("textbox", { name: "Find similar to a sentence" });
        await input.fill("open water swim");
        await input.press("Enter");
        await page.locator('ol[aria-label="The 10 hits"] li').first().waitFor();
        const count = await page.locator('ol[aria-label="The 10 hits"] li').count();
        check(count === 10, `variant ${variant} draws the map and finds 10 hits (${name})`);
    }
} catch (error) {
    check(false, String(error).split("\n")[0]);
}

const unique = [...new Set(errors)];
check(unique.length === 0, `no page errors${unique.length ? `: ${unique.slice(0, 3).join(" | ")}` : ""}`);
await browser.close();
process.exit(failed ? 1 : 0);
