// What this page shows, derived from data.ts: the eight things one can send to the agent (one per kind of store),
// what the agent receives for each (12.4, the same plain text as the code tag of 11.3), and the two chats where an
// agent asks to run a read-only query (question 4 of 12.11).

import {
    activeFightersPerDay,
    agentQueryApprovals,
    agentTags,
    bullJobs,
    bullQueue,
    connectionById,
    connectionSettings,
    createStatement,
    eventPartitions,
    keyValue,
    mapPoints,
    modelVendor,
    noteGroups,
    notableKeys,
    personById,
    pgRows,
    pgTables,
    previewFiles,
    signedLink,
    webhookDocument,
    webhookShape,
    type AgentTag,
    type Connection,
    type PgTable,
    type Row,
} from "../../data";

// The eight sources -------------------------------------------------------------------------------------------------

export type SourceId = "structure" | "rows" | "redis-key" | "object" | "job" | "chart" | "shape" | "points";
export const sourceIds: SourceId[] = ["structure", "rows", "redis-key", "object", "job", "chart", "shape", "points"];
export type RowsFrom = "local" | "production";

export type Source = {
    id: SourceId;
    /** The kind of store, in the words of the Data tab's sidebar. */
    store: string;
    connection: Connection;
    /** What it is, in a few words: "The structure of fights". */
    title: string;
    /** Where it sits, for a breadcrumb: the connection, then the path inside it. */
    path: string[];
    /** One quiet fact under the title. */
    fact: string;
    tag: AgentTag;
};

const tagOf = (kind: AgentTag["kind"]) => agentTags.find((tag) => tag.kind === kind) as AgentTag;
const conn = (id: string) => connectionById.get(id) as Connection;

export const fightsTable = pgTables.find((table) => table.name === "fights") as PgTable;
export const membersTable = pgTables.find((table) => table.name === "fight_members") as PgTable;
export const sessionKey = notableKeys[0];
export const sessionValue = (() => {
    const value = keyValue(sessionKey.name);
    return value.type === "hash" ? value : { type: "hash" as const, fields: [] as [string, string][], total: 0 };
})();
export const avatarFile = previewFiles.find((file) => file.id === "image") as (typeof previewFiles)[number];
export const failedJob = bullJobs.failed[0];
export const queue = bullQueue;
export const eventTimeField = webhookShape().find((field) => field.path === "event_time") as ReturnType<typeof webhookShape>[number];
export const launchDay = eventPartitions.findIndex((partition) => partition.note);

/** The rows the owner selected: the first 20 of fight_members, from Local or from Production. */
export function selectedRows(from: RowsFrom): Row[] {
    return pgRows("fight_members", 0, 20, from).rows;
}
export const usernameOf = (id: unknown) => personById.get(String(id))?.username ?? String(id);

/** The 33 documents where event_time came as a string: the orange part of the Schema bar (12.8.2). */
export const stringDocuments = Array.from({ length: 33 }, (_, i) => webhookDocument(7 + i * 33));

/** The lasso on the vector map: the 38 points nearest the middle of the injury notes. */
export const lasso = (() => {
    const group = noteGroups.findIndex((item) => item.id === "injury");
    const [cx, cy] = noteGroups[group].center;
    const points = mapPoints()
        .filter((point) => point.group === group && point.text && !point.duplicateOf && !point.broken)
        .map((point) => ({ point, distance: Math.hypot(point.x - (cx + 0.035), point.y - (cy - 0.02)) }))
        .sort((a, b) => a.distance - b.distance)
        .slice(0, 38)
        .map((entry) => entry.point);
    // A hand-drawn loop around them: the farthest point in each of 24 directions, a little outside.
    const mx = points.reduce((sum, point) => sum + point.x, 0) / points.length;
    const my = points.reduce((sum, point) => sum + point.y, 0) / points.length;
    const loop = Array.from({ length: 24 }, (_, i) => {
        const angle = (i / 24) * Math.PI * 2;
        const reach = Math.max(...points.map((point) => {
            const dx = point.x - mx;
            const dy = point.y - my;
            const along = dx * Math.cos(angle) + dy * Math.sin(angle);
            return along;
        }));
        const wobble = 1.18 + 0.06 * Math.sin(i * 2.3);
        return [mx + Math.cos(angle) * Math.max(0.012, reach) * wobble, my + Math.sin(angle) * Math.max(0.012, reach) * wobble] as [number, number];
    });
    return { points, loop, center: [mx, my] as [number, number], group };
})();

export function sourceOf(id: SourceId, rowsFrom: RowsFrom = "local"): Source {
    switch (id) {
        case "structure":
            return { id, store: "Postgres", connection: conn("pg-local"), title: "The structure of fights", path: ["public", "fights", "Structure"], fact: `${fightsTable.columns.length} columns, ${fightsTable.indexes.length} indexes, ${fightsTable.policies.length} policies`, tag: tagOf("structure") };
        case "rows": {
            const tag = tagOf("rows");
            return {
                id,
                store: "Postgres",
                connection: conn(rowsFrom === "production" ? "pg-prod" : "pg-local"),
                title: "20 rows of fight_members",
                path: ["public", "fight_members", "Rows"],
                fact: "Selected in the grid",
                tag: rowsFrom === "production" ? { ...tag, detail: "As a Markdown table, from Production" } : tag,
            };
        }
        case "redis-key":
            return { id, store: "Redis", connection: conn("redis-upstash"), title: sessionKey.name, path: ["db0", "session", sessionKey.name], fact: `A hash of ${sessionValue.total} fields`, tag: tagOf("redis-key") };
        case "object":
            return { id, store: "Bucket", connection: conn("r2-media"), title: avatarFile.name, path: [avatarFile.from, "avatars", avatarFile.name], fact: "image/png, 82 KB", tag: tagOf("object") };
        case "job":
            return { id, store: "Queue", connection: conn("redis-upstash"), title: `Job ${failedJob.id} failed`, path: [queue.name, "Failed", failedJob.id], fact: `${failedJob.name}, ${failedJob.attempts} of ${failedJob.maxAttempts} tries`, tag: tagOf("job") };
        case "chart":
            return { id, store: "Warehouse", connection: conn("bigquery"), title: "Active fighters per day", path: ["product", "events", "Chart"], fact: `A line of ${activeFightersPerDay.length} days`, tag: tagOf("chart") };
        case "shape":
            return { id, store: "Documents", connection: conn("mongo"), title: "event_time, 3 percent strings", path: ["strava_webhooks_raw", "Schema", "event_time"], fact: `${stringDocuments.length} documents where it is a string`, tag: tagOf("shape") };
        case "points":
            return { id, store: "Vectors", connection: conn("qdrant"), title: `${lasso.points.length} points in a lasso`, path: ["activity_notes", "Map", "Lasso"], fact: "Injury notes, with their payloads", tag: tagOf("points") };
    }
}

// What the agent receives (12.4): plain text, the same for Claude Code, Codex and OpenCode ------------------------------

const where = (connection: Connection) => `${connection.name} (${connection.tag === "production" ? "Production" : connection.tag === "remote" ? "Remote" : "Local"}, ${connection.source.file} · ${connection.source.key})`;
const fence = (lang: string, body: string) => `\`\`\`${lang}\n${body}\n\`\`\``;
const markdownTable = (columns: string[], rows: string[][]) =>
    [`| ${columns.join(" | ")} |`, `| ${columns.map(() => "---").join(" | ")} |`, ...rows.map((row) => `| ${row.join(" | ")} |`)].join("\n");
const cell = (value: unknown) => (value === null || value === undefined ? "NULL" : typeof value === "object" ? JSON.stringify(value) : String(value));

export function payloadOf(id: SourceId, rowsFrom: RowsFrom = "local"): string {
    const source = sourceOf(id, rowsFrom);
    switch (id) {
        case "structure":
            return `The structure of the table \`fights\` on ${where(source.connection)}:\n\n${fence("sql", createStatement(fightsTable))}`;
        case "rows": {
            const columns = membersTable.columns.map((column) => column.name);
            const rows = selectedRows(rowsFrom).map((row) => columns.map((column) => cell(row[column])));
            return `20 rows of \`fight_members\` on ${where(source.connection)}:\n\n${markdownTable(columns, rows)}`;
        }
        case "redis-key":
            return `The key \`${sessionKey.name}\` of ${where(source.connection)}: a hash of ${sessionValue.total} fields, ${fmtBytes(sessionKey.bytes)}, it expires in 14 days.\n\n${fence("", sessionValue.fields.map(([field, value]) => `${field.padEnd(16)}${value}`).join("\n"))}`;
        case "object":
            return `The object \`${avatarFile.path}\` in the bucket ${avatarFile.from} of ${where(source.connection)}: ${avatarFile.type}, ${fmtBytes(avatarFile.size)}, ${avatarFile.width} by ${avatarFile.height}.\n\nA link signed for 1 hour:\n${signedLink(avatarFile.from, avatarFile.path, 3600)}`;
        case "job":
            return `Job ${failedJob.id} of the BullMQ queue \`${queue.name}\` on ${where(source.connection)} failed after ${failedJob.attempts} of ${failedJob.maxAttempts} tries.\n\nIts error:\n${failedJob.error}\n\nIts stack:\n${fence("", failedJob.stack.join("\n"))}\n\nIts data:\n${fence("json", JSON.stringify(failedJob.data, null, 2))}`;
        case "chart":
            return `A chart from ${where(source.connection)}: active fighters per day, a line.\n\nThe query:\n${fence("sql", chartSql)}\n\nIts ${activeFightersPerDay.length} rows:\n${markdownTable(["day", "active_fighters"], activeFightersPerDay.map((row) => [row.day, String(row.active_fighters)]))}`;
        case "shape": {
            const types = eventTimeField.types.map((type) => `${type.type} in ${(type.share * 100).toFixed(1)} percent`).join(", ");
            return `The field \`event_time\` of the collection \`strava_webhooks_raw\` on ${where(source.connection)}, from a sample of 1,000 documents: present in every document, ${types}.\n\nThe ${stringDocuments.length} documents where it is a string:\n${fence("json", stringDocuments.map((doc) => JSON.stringify(doc)).join("\n"))}`;
        }
        case "points":
            return `${lasso.points.length} points of the collection \`activity_notes\` on ${where(source.connection)}, picked with a lasso on the map, with their payloads:\n\n${markdownTable(
                ["id", "athlete_id", "sport_type", "date", "distance_km", "text"],
                lasso.points.map((point) => [String(point.id), String(point.athleteId), point.sport, point.date.slice(0, 10), point.distanceKm.toFixed(1), point.text]),
            )}`;
    }
}

function fmtBytes(n: number) {
    return n < 1024 ? `${n} bytes` : `${Math.round(n / 1024)} KB`;
}

/** Roughly four characters a token, the rule of thumb of the model vendors. */
export const tokensOf = (text: string) => Math.round(text.length / 4);

export const chartSql = `SELECT DATE(event_timestamp) AS day,\n       COUNT(DISTINCT user_id) AS active_fighters\nFROM \`fitfight-analytics.product.events\`\nWHERE DATE(event_timestamp) >= '${activeFightersPerDay[0].day}'\nGROUP BY day\nORDER BY day;`;

// The read-only queries of the agents, and the two chats where they ask (question 4 of 12.11) -------------------------------

export type ApprovalId = "local" | "warehouse" | "production";
export type Answer = "pending" | "allowed" | "always" | "denied";

export type QueryAsk = {
    id: ApprovalId;
    chat: ChatId;
    connection: Connection;
    sql: string;
    rows: number;
    /** For a warehouse: what the dry run says it reads and costs (12.8.1). */
    cost: string | null;
    /** Who the query runs as: the read-only user of the connection (12.3). */
    runsAs: string;
    /** After it ran: its time, and for a warehouse what was billed. */
    took: string;
};

const ask = (index: number) => agentQueryApprovals[index];
export const queryAsks: Record<ApprovalId, QueryAsk> = {
    local: { id: "local", chat: "strava", connection: conn(ask(0).connection), sql: ask(0).sql, rows: ask(0).rows, cost: ask(0).cost, runsAs: connectionSettings["pg-local"].readOnlyUser ?? "", took: "38 ms" },
    warehouse: { id: "warehouse", chat: "admin", connection: conn(ask(1).connection), sql: ask(1).sql, rows: ask(1).rows, cost: ask(1).cost, runsAs: "analytics-reader", took: "2.4 s, 4.2 GB billed" },
    production: { id: "production", chat: "strava", connection: conn(ask(2).connection), sql: ask(2).sql, rows: ask(2).rows, cost: ask(2).cost, runsAs: connectionSettings["pg-prod"].readOnlyUser ?? "", took: "212 ms" },
};

export const capWords = "under the 10 GB cap of this connection";
export const vendorWords = `The result goes to ${modelVendor.vendor}, the vendor of ${modelVendor.model}.`;

const privateInProduction = Math.round(1_284_331 * 0.031);

export type ChatId = "strava" | "admin";
export type ToolCall =
    | { kind: "read"; path: string; lines: string }
    | { kind: "search"; query: string; hits: number }
    | { kind: "query"; sql: string; result: string };
export type Block =
    | { type: "text"; text: string }
    | { type: "thinking"; text: string; seconds: number }
    | { type: "tools"; summary: string; calls: ToolCall[] }
    | { type: "ask"; id: ApprovalId };
export type Message = { id: string; role: "user" | "agent"; time: string; seconds?: number; tags?: AgentTag[]; blocks: Block[] };

export const chatTitles: Record<ChatId, string> = { strava: agentQueryApprovals[0].chat, admin: agentQueryApprovals[1].chat };
export const chatModel = modelVendor.model;

const queryCall = (id: ApprovalId): ToolCall => ({ kind: "query", sql: queryAsks[id].sql.split("\n")[0], result: `${queryAsks[id].rows === 1 ? "1 row" : `${queryAsks[id].rows} rows`}, ${queryAsks[id].took}` });

/** The messages of a chat, from what the owner answered. Answers unlock what the agent says next. */
export function scriptOf(chat: ChatId, answers: Record<ApprovalId, Answer>): Message[] {
    if (chat === "admin") {
        const messages: Message[] = [
            { id: "admin-1", role: "user", time: "6:02 PM", tags: [tagOf("chart")], blocks: [{ type: "text", text: "The admin page shows fewer active fighters than this chart. Which one is right?" }] },
            {
                id: "admin-2",
                role: "agent",
                time: "6:03 PM",
                blocks: [
                    { type: "thinking", text: "The admin chart reads Postgres, the warehouse reads the app's events. They may not count the same people.", seconds: 6 },
                    { type: "tools", summary: "2 tool calls", calls: [{ kind: "read", path: "web/lib/admin/daily-stats.ts", lines: "1-42" }, { kind: "search", query: "active_fighters", hits: 3 }] },
                    { type: "text", text: "The admin chart counts people whose Strava synced that day, in [[web/lib/admin/daily-stats.ts:29]]. Your chart counts everyone who opened the app. To compare them day by day, I want to read the last 90 days of `events` in BigQuery." },
                    { type: "ask", id: "warehouse" },
                ],
            },
        ];
        const answer = answers.warehouse;
        if (answer === "allowed" || answer === "always")
            messages.push({
                id: "admin-3",
                role: "agent",
                time: "6:04 PM",
                seconds: 38,
                blocks: [
                    { type: "tools", summary: "Ran a read-only query on fitfight-analytics", calls: [queryCall("warehouse")] },
                    { type: "text", text: "Both are right: they count different people. On a usual day, about one person in five opens the app without a Strava sync that day. They check the standings and leave, so the warehouse counts them and the admin chart does not." },
                    { type: "text", text: "I can rename the admin chart to “People who synced”, so nobody reads it as active fighters." },
                ],
            });
        if (answer === "denied")
            messages.push({
                id: "admin-3",
                role: "agent",
                time: "6:04 PM",
                seconds: 9,
                blocks: [{ type: "text", text: "Then I compare the code only. The admin chart counts syncs, your chart counts app opens, so both are right and the warehouse is always higher. I can rename the admin chart to “People who synced”, so the two never look alike." }],
            });
        return messages;
    }
    const messages: Message[] = [
        { id: "strava-1", role: "user", time: "6:21 PM", tags: [tagOf("job")], blocks: [{ type: "text", text: "This one failed five times in a row. Why?" }] },
        {
            id: "strava-2",
            role: "agent",
            time: "6:24 PM",
            blocks: [
                { type: "thinking", text: "The stack ends in saveActivity, which reads map.summary_polyline. Strava leaves map out of some payloads.", seconds: 8 },
                { type: "tools", summary: "3 tool calls", calls: [{ kind: "read", path: "web/lib/strava/webhook.ts", lines: "1-64" }, { kind: "search", query: "summary_polyline", hits: 6 }, { kind: "read", path: "web/jobs/strava-sync.ts", lines: "40-72" }] },
                { type: "text", text: `Job ${failedJob.id} is activity ${String(failedJob.data.activityId)}, and its data says \`private: true\`. Strava sends a private activity without its \`map\`, so [[web/lib/strava/webhook.ts:41]] reads \`summary_polyline\` of nothing and throws. BullMQ tried five times and gave up, because the payload never changes.` },
                { type: "text", text: "Before I change it, I want to know how many activities are private. This reads them on your Local database." },
                { type: "ask", id: "local" },
            ],
        },
    ];
    const first = answers.local;
    if (first === "denied") {
        messages.push({ id: "strava-3", role: "agent", time: "6:25 PM", seconds: 7, blocks: [{ type: "text", text: "Then I will not read the database. Job 184213 is enough to fix the crash: I will make `map` optional in [[web/lib/strava/webhook.ts:41]] and add a test with a private activity." }] });
        return messages;
    }
    if (first === "pending") return messages;
    messages.push({
        id: "strava-3",
        role: "agent",
        time: "6:25 PM",
        blocks: [
            { type: "tools", summary: "Ran a read-only query on fitfight", calls: [queryCall("local")] },
            { type: "text", text: "All 50 private activities on Local have no `map`, so every one of them fails the same way. The fix is small: treat `map` as optional, and save the activity without its route." },
            { type: "text", text: "Local only holds test people. To size it for real users, I would like to count the private activities on Production. Only the count comes back, one row." },
            { type: "ask", id: "production" },
        ],
    });
    const second = answers.production;
    if (second === "allowed" || second === "always")
        messages.push({
            id: "strava-4",
            role: "agent",
            time: "6:26 PM",
            seconds: 41,
            blocks: [
                { type: "tools", summary: "Ran a read-only query on fitfight, Production", calls: [queryCall("production")] },
                { type: "text", text: `${privateInProduction.toLocaleString("en-US")} of 1,284,331 activities on Production are private, about 3 percent. Each new one fails the same way, five tries each. I will make \`map\` optional in [[web/lib/strava/webhook.ts:41]] and add a test with a private activity.` },
            ],
        });
    if (second === "denied")
        messages.push({ id: "strava-4", role: "agent", time: "6:26 PM", seconds: 6, blocks: [{ type: "text", text: "I will not read Production. The fix does not depend on the number: I will make `map` optional in [[web/lib/strava/webhook.ts:41]] and add a test with a private activity." }] });
    return messages;
}
