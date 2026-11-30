// The map of Grok Bot: it turns the accessibility tree that `agent-desktop snapshot` prints into
// what the mirror draws. It finds controls by role, name and the app's own DOM ids, never by position,
// so a small change of layout in Grok Bot does not break it. Checked against Grok Bot 1.0.1 (14 Nov 2026).
// No imports: the page uses its types, the API route uses its functions.

export type AxNode = {
    role?: string;
    name?: string;
    value?: string;
    states?: string[];
    available_actions?: string[];
    ref_id?: string;
    native_id?: { kind: string; value: string };
    bounds?: { x: number; y: number; width: number; height: number };
    children?: AxNode[];
};

export type Envelope = { ok: boolean; data?: unknown; error?: { code: string; message: string; suggestion?: string } };

/** What a control of Grok Bot is called and where it sits. Enough to find it again in a fresh tree. */
export type Target = { ref: string; role: string; name: string };

export type Bot = Target & { label: string; preview: string; unread: boolean; badge: string; open: boolean };
export type Section = Target & { label: string; expanded: boolean; bots: Bot[] };

export type Run = { kind: "text" | "strong" | "code"; text: string } | { kind: "link"; text: string; target: Target };
export type Block =
    | { kind: "p"; runs: Run[] }
    | { kind: "ul"; items: Run[][] }
    // Anything clickable that holds more than a line of text: a file, a card, a preview. Each text is one line.
    | { kind: "card"; lines: string[]; target: Target | null; image: string };
export type Entry =
    | { kind: "day"; id: string; text: string }
    | { kind: "message"; id: string; author: string; mine: boolean; time: string; blocks: Block[]; more: Target | null }
    | { kind: "event"; id: string; text: string; time: string; target: Target | null };

export type DetailRow =
    | { kind: "switch"; target: Target; title: string; detail: string; on: boolean }
    | { kind: "button"; target: Target; title: string; detail: string }
    | { kind: "choice"; target: Target; title: string; value: string };
export type DetailList = { title: string; rows: DetailRow[]; actions: Target[] };

export type Control = Target & {
    label: string;
    named: boolean;
    area: string;
    group: string;
    value: string;
    states: string[];
    actions: string[];
    risky: boolean;
};

export type Grok = {
    ok: true;
    readMs: number;
    at: number;
    snapshot: string;
    pinned: Bot[];
    sections: Section[];
    sidebar: { search: Target | null; newBot: Target | null; account: (Target & { expanded: boolean }) | null; connect: Target | null; update: Target | null };
    menus: { title: string; items: Target[] }[];
    open: { name: string; details: (Target & { expanded: boolean }) | null; share: Target | null };
    entries: Entry[];
    status: string;
    composer: {
        prompt: Target | null;
        draft: string;
        send: Target | null;
        stop: Target | null;
        actions: Target | null;
        voiceInput: Target | null;
        voiceChat: Target | null;
    };
    details: {
        close: Target | null;
        tabs: (Target & { selected: boolean })[];
        lists: DetailList[];
        extra: Target[];
    } | null;
    controls: Control[];
    /** Shapes the map did not know, shown as plain text. A non-empty list means the map needs a look. */
    unmapped: string[];
};

export type GrokError = { ok: false; code: string; message: string };

// Small tree helpers ------------------------------------------------------------------------

const kids = (node: AxNode) => node.children ?? [];
const nid = (node: AxNode) => node.native_id?.value ?? "";
const target = (node: AxNode): Target => ({ ref: node.ref_id ?? "", role: node.role ?? "", name: node.name ?? "" });
const maybe = (node: AxNode | undefined): Target | null => (node?.ref_id ? target(node) : null);

function find(node: AxNode, test: (n: AxNode) => boolean): AxNode | undefined {
    if (test(node)) return node;
    for (const child of kids(node)) {
        const hit = find(child, test);
        if (hit) return hit;
    }
    return undefined;
}

function findAll(node: AxNode, test: (n: AxNode) => boolean, out: AxNode[] = []): AxNode[] {
    if (test(node)) out.push(node);
    for (const child of kids(node)) findAll(child, test, out);
    return out;
}

/** The visible text under a node, in reading order. */
function text(node: AxNode): string {
    if (node.role === "statictext") return node.name ?? "";
    return kids(node).map(text).join("");
}

const is = (role: string, name?: string | RegExp) => (n: AxNode) =>
    n.role === role && (name === undefined || (typeof name === "string" ? n.name === name : name.test(n.name ?? "")));

// Buttons that change the account, install, delete, or hide the window the mirror reads. The mirror asks before it clicks them.
const RISKY = /^(Log out|Add account|Install|Update\b.*|Delete\b.*|Remove\b.*|Archive\b.*)$/;

// The sidebar ------------------------------------------------------------------------------

function readBot(node: AxNode, openName: string): Bot {
    const texts = kids(node).filter(is("statictext"));
    const label = texts[0]?.name ?? (node.name ?? "").replace(/, Unread activity$/, "");
    const badge = kids(node).find(is("image"))?.name ?? "";
    return {
        ...target(node),
        label,
        preview: texts[1]?.name ?? "",
        unread: kids(node).some(is("status", "Unread activity")) || /, Unread activity$/.test(node.name ?? ""),
        badge,
        open: label === openName,
    };
}

function readSidebar(bots: AxNode, openName: string) {
    const pinnedGroup = find(bots, is("group", "Pinned Bots"));
    const pinned = pinnedGroup ? kids(pinnedGroup).filter(is("button")).map((n) => readBot(n, openName)) : [];
    const sections: Section[] = [];
    const list = find(bots, is("group", "Bot list"));
    // A section is a header button followed by the group that holds its list. "Hidden Bots" is one more section.
    const walk = (node: AxNode) => {
        const children = kids(node);
        children.forEach((child, index) => {
            if (child.role === "button" && child.ref_id && !find(child, is("statictext")) && node !== pinnedGroup) {
                const body = children[index + 1];
                const botNodes = body ? findAll(body, (n) => n.role === "button" && !!find(n, is("statictext"))) : [];
                sections.push({
                    ...target(child),
                    label: child.name ?? "",
                    expanded: child.states?.includes("expanded") ?? false,
                    bots: botNodes.map((n) => readBot(n, openName)),
                });
            } else if (child !== pinnedGroup && child.role !== "button") walk(child);
        });
    };
    if (list) walk(list);
    return { pinned, sections };
}

// The conversation ---------------------------------------------------------------------------

// The tree says "this is a group inside a paragraph" for both bold words and inline code.
// ponytail: a run with no space that looks like a path or a name is code, anything else is bold.
// Upgrade path: Plan B of TODO 29 (the page itself over the debug port) knows the real tag.
const looksLikeCode = (s: string) => !/\s/.test(s.trim()) && /[./_\-@#:]|[a-z][A-Z]/.test(s);

// The reading of a message is generic on purpose: Grok Bot changes often, so any shape the map does not know
// is still shown, as plain text or as a card, and noted in `unmapped`. Nothing in a message is dropped.

const INLINE = new Set(["statictext", "link", "unknown"]);
const clickable = (n: AxNode) => !!n.ref_id && (n.available_actions ?? []).includes("Click");
const texts = (n: AxNode) => findAll(n, is("statictext")).map((t) => (t.name ?? "").trim()).filter(Boolean);

/** A group that only holds text, links and short inline groups reads as one line of prose. */
function isInline(n: AxNode): boolean {
    return kids(n).every((c) => INLINE.has(c.role ?? "") || (c.role === "button" && texts(c).length <= 1) || (c.role === "group" && !c.ref_id && kids(c).every((g) => g.role === "statictext")));
}

function card(n: AxNode): Block {
    return { kind: "card", lines: texts(n).length ? texts(n) : [n.name ?? ""], target: maybe(n), image: findAll(n, is("image")).map((i) => i.name ?? "").find(Boolean) ?? "" };
}

function runs(node: AxNode, unmapped: string[]): Run[] {
    const out: Run[] = [];
    for (const child of kids(node)) {
        if (child.role === "statictext") out.push({ kind: "text", text: child.name ?? "" });
        else if ((child.role === "link" || child.role === "button") && child.ref_id) out.push({ kind: "link", text: text(child) || (child.name ?? ""), target: target(child) });
        else if (child.role === "unknown") continue;
        else if (child.role === "group" && kids(child).every((g) => g.role === "statictext")) {
            const inner = text(child);
            if (inner) out.push({ kind: looksLikeCode(inner) ? "code" : "strong", text: inner });
        } else {
            if (child.role !== "group") unmapped.push(`${child.role} inside a line`);
            out.push(...runs(child, unmapped));
            if (!kids(child).length && child.name) out.push({ kind: "text", text: child.name });
        }
    }
    return out;
}

function blocks(nodes: AxNode[], unmapped: string[]): Block[] {
    const out: Block[] = [];
    let loose: Run[] = [];
    const flush = () => {
        if (loose.some((r) => r.text.trim())) out.push({ kind: "p", runs: loose });
        loose = [];
    };
    for (const child of nodes) {
        const role = child.role ?? "";
        if (role === "statictext") loose.push({ kind: "text", text: child.name ?? "" });
        else if (role === "unknown") continue;
        else if ((role === "link" || role === "button") && child.ref_id && texts(child).length <= 1 && !find(child, is("image")))
            loose.push({ kind: "link", text: text(child) || (child.name ?? ""), target: target(child) });
        else if (clickable(child) || role === "image") {
            flush();
            out.push(card(child));
        } else if (role === "list") {
            flush();
            out.push({ kind: "ul", items: kids(child).map((item) => runs(item, unmapped)).filter((r) => r.length) });
        } else if ((role === "group" || role === "paragraph" || role === "heading") && kids(child).length && isInline(child)) {
            flush();
            const r = runs(child, unmapped);
            if (r.length) out.push({ kind: "p", runs: role === "heading" ? r.map((x) => (x.kind === "text" ? { ...x, kind: "strong" } : x)) : r });
        } else if (kids(child).length) {
            // A container the map does not know: read what is inside it.
            if (!["group", "article", "paragraph", "heading", "section", "generic"].includes(role)) unmapped.push(role);
            flush();
            out.push(...blocks(kids(child), unmapped));
        } else if (child.name) {
            unmapped.push(role);
            loose.push({ kind: "text", text: child.name });
        }
    }
    flush();
    return out;
}

// "Big Bro 7:07:26 PM" or "Messaged Bastion TODO 7:07:50 PM": the row's name ends with its time.
const withoutTime = (name: string) => name.replace(/\s+\d{1,2}:\d{2}(:\d{2})?\s*[AP]M$/i, "").trim();

function readEntries(log: AxNode, botName: string, unmapped: string[]): Entry[] {
    const rows = kids(log).length === 1 && kids(log)[0].role === "group" ? kids(kids(log)[0]) : kids(log);
    return rows.flatMap((row, index): Entry[] => {
        const stamp = kids(row).find((n) => nid(n).endsWith("-timestamp"));
        const id = stamp ? nid(stamp) : `row-${index}-${text(row).slice(0, 40)}`;
        const time = stamp ? text(stamp) : "";
        if (row.role !== "article") {
            const day = text(row).trim();
            return day ? [{ kind: "day", id: `day-${day}`, text: day }] : [];
        }
        const inner = find(row, (n) => n !== row && n.role === "article");
        if (inner) {
            // The author is in the row's name. Grok Bot shows it again only on the first of several messages in a row.
            const author = withoutTime(row.name ?? "") || botName;
            const parts = kids(inner).filter((n, i) => !(i === 0 && text(n).trim() === author) && !(n.role === "button" && n.name === "Show more"));
            return [{
                kind: "message",
                id,
                author,
                mine: author === "You",
                time,
                blocks: blocks(parts, unmapped),
                more: maybe(kids(inner).find(is("button", "Show more"))),
            }];
        }
        const body = kids(row).filter((n) => n !== stamp);
        const open = find({ children: body }, (n) => n.role === "button" && !!n.ref_id);
        const lead = findAll({ children: body }, is("statictext")).map((n) => n.name).filter((t) => t && t !== open?.name).join(" ");
        const what = (open?.name ?? "").replace(/^Open exchange with /, "");
        return [{ kind: "event", id, text: [lead, what].filter(Boolean).join(" ") || withoutTime(row.name ?? "") || botName, time, target: maybe(open) }];
    });
}

// The details column -------------------------------------------------------------------------

function detailRow(node: AxNode): DetailRow[] {
    const control = find(node, (n) => !!n.ref_id && ["switch", "button", "combobox"].includes(n.role ?? ""));
    if (!control) return [];
    if (control.role === "switch") {
        // The switch says "Pause <name>, <schedule>". The group next to it holds the two parts on their own.
        const name = find(node, (n) => nid(n).endsWith("-name"));
        const schedule = find(node, (n) => nid(n).endsWith("-schedule"));
        return [{
            kind: "switch",
            target: target(control),
            title: name ? text(name) : (control.name ?? "").replace(/^Pause /, ""),
            detail: schedule ? text(schedule) : "",
            on: control.value === "1" || (control.states?.includes("checked") ?? false),
        }];
    }
    if (control.role === "combobox") {
        const label = findAll(node, is("statictext")).find((n) => n.name === control.name)?.name ?? control.name ?? "";
        return [{ kind: "choice", target: target(control), title: label, value: control.value || text(control) || "" }];
    }
    const texts = findAll(node, is("statictext"))
        .filter((n) => !find(control, (c) => c === n) || control.name === "")
        .map((n) => n.name ?? "");
    const own = findAll(control, is("statictext")).map((n) => n.name ?? "");
    const title = own[0] ?? texts[0] ?? control.name ?? "";
    const detail = (own.length > 1 ? own.slice(1) : texts.filter((t) => t !== title)).filter((t) => t !== "·" && t !== "#").join(" ").trim();
    return [{ kind: "button", target: target(control), title: title || (control.name ?? ""), detail }];
}

function readDetails(panel: AxNode): NonNullable<Grok["details"]> {
    const tabs = findAll(panel, (n) => n.role === "radiobutton" && !!n.ref_id).map((n) => ({
        ...target(n),
        selected: n.states?.includes("selected") ?? n.value === "1",
    }));
    const tabpanel = find(panel, is("tabpanel"));
    const lists: DetailList[] = tabpanel
        ? findAll(tabpanel, (n) => n.role === "list" && !!n.name).map((list) => ({
              title: list.name ?? "",
              // A button next to the list, like "Hide" beside Suggested, belongs to its header.
              actions: kids(find(tabpanel, (n) => kids(n).includes(list)) ?? list).filter((n) => n.role === "button" && !!n.ref_id).map(target),
              rows: kids(list).flatMap((row) => {
                  // A Coding row holds two buttons: the agent and its PR. Keep both as one row and its PR link.
                  const buttons = findAll(row, (n) => n.role === "button" && !!n.ref_id);
                  if (buttons.length > 1 && !find(row, is("switch"))) {
                      const all = findAll(row, is("statictext")).map((n) => n.name ?? "");
                      const title = all[0] ?? buttons[0].name ?? "";
                      return [
                          { kind: "button" as const, target: target(buttons[0]), title, detail: all.slice(1).filter((t) => t !== "·" && t !== "#" && !/^\d+$/.test(t)).join(" ") },
                          ...buttons.slice(1).map((b) => ({ kind: "button" as const, target: target(b), title: b.name ?? "", detail: "" })),
                      ];
                  }
                  return detailRow(row);
              }),
          }))
        : [];
    const inLists = new Set(lists.flatMap((l) => [...l.rows.map((r) => r.target.ref), ...l.actions.map((a) => a.ref)]));
    const extra = tabpanel
        ? findAll(tabpanel, (n) => !!n.ref_id && n.role === "button" && !inLists.has(n.ref_id ?? "")).map(target)
        : [];
    return { close: maybe(find(panel, is("button", "Close"))), tabs, lists, extra };
}

// Every control, for the "All controls" panel ------------------------------------------------

const QUIET = new Set(["SetFocus", "ScrollTo", "RightClick"]);
const SUBAREA = new Set(["list", "tablist", "tabpanel", "dialog", "menu", "group"]);

function readControls(root: AxNode): Control[] {
    const out: Control[] = [];
    const walk = (node: AxNode, area: string, group: string) => {
        let here = area;
        let sub = group;
        if (node.role === "complementary" && node.name === "Bots") [here, sub] = ["Sidebar", ""];
        else if (node.role === "main") [here, sub] = ["Conversation", ""];
        else if (node.role === "complementary") [here, sub] = ["Details", ""];
        else if (node.role === "log") sub = "Messages";
        else if (node.role === "form") sub = "Prompt";
        else if (node.name && SUBAREA.has(node.role ?? "") && (!node.ref_id || node.role === "list") && node.name !== "Grok Bot") sub = node.name;
        const actions = (node.available_actions ?? []).filter((a) => !QUIET.has(a));
        if (node.ref_id && actions.length && !(actions.length === 1 && actions[0] === "Select")) {
            const window = here === "" && node.role === "button";
            out.push({
                ...target(node),
                label: node.name || "",
                named: !!node.name,
                area: window ? "Window" : here || "App",
                group: sub,
                value: node.value ?? "",
                states: node.states ?? [],
                actions,
                risky: (window && node.name === "Close") || (["button", "menuitem"].includes(node.role ?? "") && RISKY.test(node.name ?? "")),
            });
        }
        for (const child of kids(node)) walk(child, here, sub);
    };
    walk(root, "", "");
    return out;
}

// The whole read -------------------------------------------------------------------------------

export function readGrok(data: { snapshot_id?: string; tree?: AxNode }, readMs: number): Grok | GrokError {
    const tree = data.tree;
    if (!tree) return { ok: false, code: "EMPTY_TREE", message: "agent-desktop returned no tree." };
    const bots = find(tree, is("complementary", "Bots"));
    const main = find(tree, is("main"));
    if (!bots || !main) return { ok: false, code: "MAP_BROKEN", message: "The tree has no bot list or no conversation. Grok Bot may have changed its layout." };

    const unmapped: string[] = [];
    const heading = find(main, (n) => nid(n) === "sand-conversation-heading") ?? find(main, is("heading"));
    const openName = heading?.name || main.name || "";
    const { pinned, sections } = readSidebar(bots, openName);
    const log = find(main, is("log"));
    const form = find(main, is("form")) ?? main;
    const prompt = find(form, is("textfield", "Prompt"));
    const panel = find(tree, (n) => nid(n) === "sand-conversation-details") ?? find(tree, is("complementary", "Conversation details"));
    const account = find(bots, (n) => n.role === "combobox" && !!n.ref_id);
    const details = find(main, is("button", "View conversation details"));

    // Open menus live in the tree only while they are open: the account menu and the composer menu.
    const menus = findAll(tree, (n) => n.role === "group" && !!n.name && !!find(n, is("menuitem")))
        .filter((n, _, all) => !all.some((o) => o !== n && find(n, (c) => c === o)))
        .map((n) => ({ title: n.name ?? "", items: findAll(n, (c) => !!c.ref_id && (c.role === "menuitem" || c.role === "button")).map(target) }));

    const status = findAll(tree, (n) => n.role === "status" && nid(n) === "" && !find(bots, (b) => b === n))
        .map(text)
        .filter(Boolean)
        .join(" ");

    return {
        ok: true,
        readMs,
        at: Date.now(),
        snapshot: data.snapshot_id ?? "",
        pinned,
        sections,
        sidebar: {
            search: maybe(find(bots, is("button", "Search"))),
            newBot: maybe(find(bots, is("button", "New Bot"))),
            account: account ? { ...target(account), expanded: account.states?.includes("expanded") ?? false } : null,
            connect: maybe(find(bots, is("button", "Connect apps"))),
            update: maybe(find(bots, is("button", /^Update/))),
        },
        menus,
        open: {
            name: openName,
            details: details ? { ...target(details), expanded: details.states?.includes("expanded") ?? false } : null,
            share: maybe(find(main, is("combobox", "Share"))),
        },
        entries: log ? readEntries(log, openName, unmapped) : [],
        status,
        composer: {
            prompt: maybe(prompt),
            draft: (prompt?.value ?? "").replace(/\n$/, ""),
            send: maybe(find(form, (n) => n.role === "button" && /^Send/.test(n.name ?? ""))),
            stop: maybe(find(main, (n) => n.role === "button" && /^Stop/.test(n.name ?? ""))),
            actions: maybe(find(form, is("combobox", "Composer actions"))),
            voiceInput: maybe(find(form, is("button", "Start voice input"))),
            voiceChat: maybe(find(form, is("button", "Start voice chat"))),
        },
        details: panel ? readDetails(panel) : null,
        controls: readControls(tree),
        unmapped: [...new Set(unmapped)],
    };
}

/**
 * Joins what Grok Bot shows now with what the mirror read before. Grok Bot keeps only about 10 entries in its tree,
 * and drops the newest ones when it scrolls up, so the history is the sum of the reads. The fresh read wins where both
 * have an entry. With no shared entry, the fresh read goes before the history if it came from a scroll up (`older`),
 * and replaces it otherwise (another chat, or Grok Bot jumped).
 */
export function mergeEntries(history: Entry[], fresh: Entry[], older: boolean): Entry[] {
    const ids = new Set(fresh.map((e) => e.id));
    const first = history.findIndex((e) => ids.has(e.id));
    if (first < 0) return older ? [...fresh, ...history] : fresh;
    let last = first;
    history.forEach((e, i) => ids.has(e.id) && (last = i));
    return [...history.slice(0, first), ...fresh, ...history.slice(last + 1).filter((e) => !ids.has(e.id))];
}

/** What a scroll of the chat can act on: the scroll area around the transcript, its first entry, and a point near its top (with bounds). */
export function scrollTargets(tree: AxNode): { area: string | null; first: string | null; point: { x: number; y: number } | null } {
    const log = find(tree, is("log"));
    if (!log) return { area: null, first: null, point: null };
    let area: AxNode | undefined;
    const walk = (node: AxNode): boolean => {
        if (node === log) return true;
        for (const child of kids(node)) if (walk(child)) {
            if (!area && node.ref_id) area = node;
            return true;
        }
        return false;
    };
    walk(tree);
    const b = log.bounds;
    const point = b && b.width > 0 && b.height > 0 ? { x: Math.round(b.x + b.width / 2), y: Math.round(b.y + Math.min(120, b.height / 2)) } : null;
    return { area: area?.ref_id ?? null, first: find(log, (n) => !!n.ref_id)?.ref_id ?? null, point };
}

/** Finds a control again in a fresh tree, by role and name. Used when a ref went stale. */
export function findControl(tree: AxNode, role: string, name: string): AxNode | undefined {
    return find(tree, (n) => n.role === role && (n.name ?? "") === name && !!n.ref_id);
}

export const findTarget = (tree: AxNode, role: string, name: string) => findControl(tree, role, name)?.ref_id ?? null;

/** The one control with this role and name that is safe to act on again after its ref went stale: none when two
 *  controls share the role and the name, or when the control found logs out, installs, deletes or hides the window
 *  (the same rule as `risky`). So a stale ref never lands on another control than the one the caller checked. */
export function findSafeTarget(tree: AxNode, role: string, name: string): string | null {
    const same = readControls(tree).filter((c) => c.role === role && c.name === name);
    return same.length === 1 && !same[0].risky ? same[0].ref : null;
}
