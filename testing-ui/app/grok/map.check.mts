// The one check of the map: a small tree in the shape Grok Bot 1.0.1 prints, and what the mirror must read from it.
// Run: node --experimental-strip-types app/grok/map.check.mts
import assert from "node:assert/strict";
import { findTarget, mergeEntries, readGrok, scrollTargets, type AxNode, type Entry } from "./map.ts";

const t = (name: string): AxNode => ({ role: "statictext", name, value: name });
const btn = (name: string, ref: string, children: AxNode[] = [], extra: Partial<AxNode> = {}): AxNode => ({ role: "button", name, ref_id: ref, available_actions: ["Click"], children, ...extra });

const tree: AxNode = {
    role: "window",
    name: "Grok Bot",
    children: [
        {
            role: "group",
            children: [
                {
                    role: "complementary",
                    name: "Bots",
                    children: [
                        btn("New Bot", "@s:e1"),
                        {
                            role: "group",
                            name: "Bot list",
                            children: [
                                { role: "group", name: "Pinned Bots", children: [btn("Big Bro, Main Bot", "@s:e2", [{ role: "image", name: "Main Bot" }, t("Big Bro")])] },
                                btn("General", "@s:e3", [], { states: ["expanded"] }),
                                { role: "group", children: [{ role: "list", ref_id: "@s:e4", children: [btn("News, Unread activity", "@s:e5", [t("News"), t("Whenever you're ready."), { role: "status", name: "Unread activity" }])] }] },
                            ],
                        },
                        { role: "combobox", name: "Marc Lamy", ref_id: "@s:e6", states: ["expanded"], available_actions: ["Click", "Expand", "Collapse"] },
                        { role: "group", name: "Account", ref_id: "@s:e7", children: [{ role: "menuitem", name: "Log out", ref_id: "@s:e8", available_actions: ["Click"] }] },
                    ],
                },
                {
                    role: "main",
                    name: "Big Bro",
                    children: [
                        { role: "heading", name: "Big Bro", native_id: { kind: "ax_dom_identifier", value: "sand-conversation-heading" } },
                        {
                            role: "log",
                            name: "Conversation transcript",
                            children: [
                                {
                                    role: "group",
                                    children: [
                                        { role: "group", children: [t("Today 12:14 AM")] },
                                        {
                                            role: "article",
                                            name: "Big Bro 12:14:40 AM",
                                            children: [
                                                {
                                                    role: "article",
                                                    children: [
                                                        { role: "group", children: [t("Big Bro")] },
                                                        {
                                                            role: "group",
                                                            children: [
                                                                { role: "group", children: [{ role: "group", children: [t("Studio Lamy.")] }, t(" It is in "), { role: "group", children: [t("docs/TODO.md")] }, { role: "link", name: "Grok home", ref_id: "@s:e9", children: [t("Grok home")] }] },
                                                                { role: "list", ref_id: "@s:e10", children: [{ role: "group", children: [{ role: "unknown", value: "• " }, t("Monday has 25.")] }] },
                                                            ],
                                                        },
                                                    ],
                                                },
                                                { role: "group", name: "12:14:40 AM", native_id: { kind: "ax_dom_identifier", value: "sand-entry-1-timestamp" }, children: [t("12:14 AM")] },
                                            ],
                                        },
                                    ],
                                },
                            ],
                        },
                        { role: "form", children: [{ role: "textfield", name: "Prompt", value: "draft\n", ref_id: "@s:e11", available_actions: ["Click", "TypeText"] }, btn("Send message", "@s:e12")] },
                    ],
                },
                {
                    role: "complementary",
                    name: "Conversation details",
                    native_id: { kind: "ax_dom_identifier", value: "sand-conversation-details" },
                    children: [
                        btn("Close", "@s:e13"),
                        { role: "radiobutton", name: "Activity", ref_id: "@s:e14", states: ["selected"], available_actions: ["Click"] },
                        {
                            role: "tabpanel",
                            name: "Activity",
                            children: [
                                {
                                    role: "list",
                                    name: "Upcoming",
                                    ref_id: "@s:e15",
                                    children: [
                                        {
                                            role: "group",
                                            children: [
                                                { role: "group", children: [{ role: "group", native_id: { kind: "ax_dom_identifier", value: "_r_1_-name" }, children: [t("Task status digest")] }, { role: "group", native_id: { kind: "ax_dom_identifier", value: "_r_1_-schedule" }, children: [t("Every 12 hours")] }] },
                                                { role: "switch", name: "Pause Task status digest, Every 12 hours", value: "1", ref_id: "@s:e16", available_actions: ["Toggle"] },
                                            ],
                                        },
                                    ],
                                },
                            ],
                        },
                    ],
                },
            ],
        },
        btn("Close", "@s:e17"),
    ],
};

const g = readGrok({ snapshot_id: "s", tree }, 1);
assert.ok(g.ok);
assert.equal(g.open.name, "Big Bro");
assert.deepEqual(g.pinned.map((b) => [b.label, b.badge, b.open]), [["Big Bro", "Main Bot", true]]);
assert.deepEqual(g.sections.map((s) => [s.label, s.expanded, s.bots.map((b) => [b.label, b.preview, b.unread])]), [["General", true, [["News", "Whenever you're ready.", true]]]]);
assert.deepEqual(g.menus, [{ title: "Account", items: [{ ref: "@s:e8", role: "menuitem", name: "Log out" }] }]);

const [day, message] = g.entries;
assert.deepEqual(day, { kind: "day", id: "day-Today 12:14 AM", text: "Today 12:14 AM" });
assert.ok(message.kind === "message");
assert.equal(message.author, "Big Bro");
assert.equal(message.time, "12:14 AM");
assert.deepEqual(message.blocks, [
    { kind: "p", runs: [{ kind: "strong", text: "Studio Lamy." }, { kind: "text", text: " It is in " }, { kind: "code", text: "docs/TODO.md" }, { kind: "link", text: "Grok home", target: { ref: "@s:e9", role: "link", name: "Grok home" } }] },
    { kind: "ul", items: [[{ kind: "text", text: "Monday has 25." }]] },
]);

assert.equal(g.composer.draft, "draft");
assert.equal(g.composer.send?.ref, "@s:e12");
assert.deepEqual(g.details?.lists[0].rows, [{ kind: "switch", target: { ref: "@s:e16", role: "switch", name: "Pause Task status digest, Every 12 hours" }, title: "Task status digest", detail: "Every 12 hours", on: true }]);

const logOut = g.controls.find((c) => c.name === "Log out");
const windowClose = g.controls.find((c) => c.ref === "@s:e17");
const detailsClose = g.controls.find((c) => c.ref === "@s:e13");
assert.equal(logOut?.risky, true);
assert.deepEqual([windowClose?.area, windowClose?.risky], ["Window", true]);
assert.deepEqual([detailsClose?.area, detailsClose?.risky], ["Details", false]);
assert.equal(findTarget(tree, "switch", "Pause Task status digest, Every 12 hours"), "@s:e16");

// A second message in a row from the same bot has no author line, and holds a file card and a shape the map does not know.
const log2: AxNode = { role: "log", children: [{ role: "group", children: [{
    role: "article",
    name: "Big Bro 1:14:02 AM",
    children: [
        { role: "article", children: [
            { role: "group", ref_id: "@s:e20", available_actions: ["Click"], children: [{ role: "image", name: "File" }, t("poteto-aie-talk-transcript.md"), t("21kB")] },
            { role: "figure", children: [t("A chart")] },
        ] },
        { role: "group", native_id: { kind: "ax_dom_identifier", value: "e2-timestamp" }, children: [t("1:14 AM")] },
    ],
}] }] };
const tree2: AxNode = { ...tree, children: [{ role: "group", children: [tree.children![0].children![0], { role: "main", name: "Big Bro", children: [{ role: "heading", name: "Big Bro" }, log2] }] }] };
const g2 = readGrok({ tree: tree2 }, 1);
assert.ok(g2.ok);
const fileMessage = g2.entries[0];
assert.ok(fileMessage.kind === "message");
assert.equal(fileMessage.author, "Big Bro");
assert.deepEqual(fileMessage.blocks, [
    { kind: "card", lines: ["poteto-aie-talk-transcript.md", "21kB"], target: { ref: "@s:e20", role: "group", name: "" }, image: "File" },
    { kind: "p", runs: [{ kind: "text", text: "A chart" }] },
]);
assert.deepEqual(g2.unmapped, ["figure"]);

assert.deepEqual(scrollTargets(tree), { area: null, first: "@s:e9", point: null });

// The history: Grok Bot scrolled up, so it dropped the newest entries and showed older ones.
const e = (id: string): Entry => ({ kind: "day", id, text: id });
const ids = (list: Entry[]) => list.map((x) => x.id).join(" ");
assert.equal(ids(mergeEntries([e("c"), e("d"), e("e")], [e("a"), e("b"), e("c")], true)), "a b c d e");
assert.equal(ids(mergeEntries([e("a"), e("b"), e("c")], [e("b"), e("c"), e("d")], false)), "a b c d");
assert.equal(ids(mergeEntries([e("c"), e("d")], [e("a"), e("b")], true)), "a b c d");
assert.equal(ids(mergeEntries([e("c"), e("d")], [e("x"), e("y")], false)), "x y");

console.log("map check passed");
