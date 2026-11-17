// The states a screenshot can open the console in (`?state=`): the text of the editor with its caret (‸), whether the
// menu is open, which pane shows, and what ran before. Every text is a real FitFight query.

import { consoleHistory, dialects, people } from "../../data";
import type { DialectId } from "./logic";

export type Pane = "results" | "plan" | "history";
export type Preset = {
    dialect: DialectId;
    /** The editor, with ‸ where the caret is. */
    text: string;
    menu: boolean;
    pane: Pane;
    /** What ran before the page opened: the first statement, or its EXPLAIN. */
    ran: "first" | "explain" | "problem" | null;
    /** A statement that is running when the page opens. */
    running?: boolean;
    ask?: string;
    /** The underline's card is open. */
    problem?: boolean;
};

/** The query the owner ran last (the history's first entry): the members of each active fight. */
export const standings = consoleHistory[0].sql;
const after = (text: string) => `${standings}\n\n${text}`;

export const presets: Record<string, Preset> = {
    join: { dialect: "postgres", text: after("SELECT p.username, sum(dt.steps) AS steps\nFROM daily_totals dt\nJOIN ‸"), menu: true, pane: "results", ran: "first" },
    start: { dialect: "postgres", text: after("‸"), menu: true, pane: "results", ran: "first" },
    from: { dialect: "postgres", text: after("SELECT *\nFROM fi‸"), menu: true, pane: "results", ran: "first" },
    member: { dialect: "postgres", text: after("SELECT f.‸\nFROM fights f\nWHERE f.status = 'active';"), menu: true, pane: "results", ran: "first" },
    where: { dialect: "postgres", text: after("SELECT f.name, fm.user_id, fm.last_sync_day\nFROM fights f\nJOIN fight_members fm ON fm.fight_id = f.id\nWHERE ‸"), menu: true, pane: "results", ran: "first" },
    value: { dialect: "postgres", text: after("SELECT f.name, f.ends_at\nFROM fights f\nWHERE f.status = ‸"), menu: true, pane: "results", ran: "first" },
    signature: { dialect: "postgres", text: after("SELECT date_trunc('week', ‸) AS week, count(*)\nFROM fights\nGROUP BY 1\nORDER BY 1;"), menu: true, pane: "results", ran: "first" },
    star: { dialect: "postgres", text: after("SELECT *‸\nFROM fights f\nJOIN fight_members fm ON fm.fight_id = f.id;"), menu: true, pane: "results", ran: "first" },
    didyoumean: { dialect: "postgres", text: after(`SELECT *\nFROM fight_member\nWHERE user_id = '${people[0].id}';‸`), menu: false, pane: "results", ran: "problem", problem: true },
    ask: { dialect: "postgres", text: after("‸"), menu: false, pane: "results", ran: "first", ask: "Who walked the most this week" },
    results: { dialect: "postgres", text: `${standings}‸`, menu: false, pane: "results", ran: "first" },
    explain: { dialect: "postgres", text: `${standings}‸`, menu: false, pane: "plan", ran: "explain" },
    history: { dialect: "postgres", text: `${standings}‸`, menu: false, pane: "history", ran: "first" },
    running: { dialect: "postgres", text: after("SELECT id, name, note\nFROM strava_activities\nWHERE note ILIKE '%knee%'\n   OR raw->>'type' = 'TrailRun'\nORDER BY start_date DESC;‸"), menu: false, pane: "results", ran: "first", running: true },
    mysql: { dialect: "mysql", text: "SELECT `name`, COUNT(*) AS `members`\nFROM `fights` f\nJOIN ‸", menu: true, pane: "results", ran: null },
    sqlite: { dialect: "sqlite", text: `${sample("sqlite")}\n\nP‸`, menu: true, pane: "results", ran: null },
    sqlserver: { dialect: "sqlserver", text: "SELECT ‸\nFROM dbo.[fights] AS f\nJOIN dbo.[fight_members] AS fm ON fm.[fight_id] = f.[id]\nGROUP BY f.[name];", menu: true, pane: "results", ran: null },
    bigquery: { dialect: "bigquery", text: "SELECT event_name, COUNT(*) AS events\nFROM `fitfight-analytics.product.‸`\nWHERE DATE(event_timestamp) BETWEEN '2026-11-01' AND '2026-11-15'\nGROUP BY event_name\nORDER BY events DESC;", menu: true, pane: "results", ran: null },
    snowflake: { dialect: "snowflake", text: "SELECT e.payload:‸, COUNT(*) AS events\nFROM FITFIGHT.PRODUCT.EVENTS e\nWHERE e.EVENT_DATE >= DATEADD(day, -14, CURRENT_DATE)\nGROUP BY 1;", menu: true, pane: "results", ran: null },
    clickhouse: { dialect: "clickhouse", text: "SELECT event_name, count() AS events\nFROM product.events ‸", menu: true, pane: "results", ran: null },
    duckdb: { dialect: "duckdb", text: "FROM '‸", menu: true, pane: "results", ran: null },
};

export function sample(dialect: DialectId): string {
    return dialects.find((item) => item.id === dialect)?.sample ?? "";
}

/** The text each dialect's editor starts with: its sample, the caret at the end. */
export function startText(dialect: DialectId): string {
    return `${sample(dialect)}‸`;
}
