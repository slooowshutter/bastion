import { classify } from "./env-detect";

// An env file, read the way dotenv reads it, then put in order: each variable with the service it belongs to,
// whether the file has `#` headings or not. The view is app/variants/v11-env.tsx.

/** `.env`, `.env.local`, `web/.env.production`, `.env.example`, `prod.env`. */
export const isEnvFile = (path: string) => /(?:^|\/)(?:\.env(?:\.[\w.-]+)?|[\w.-]+\.env)$/.test(path);

/** A template checked in with placeholders, as `.env.example`: its values are not secrets. */
export const isEnvTemplate = (path: string) => /\.(?:example|sample|template|dist|defaults)$/.test(path);

export type EnvVar = {
    /** The line of the key, from 1. */
    line: number;
    /** Its last line: a quoted value may run over several. */
    end: number;
    key: string;
    /** Without its quotes. A double-quoted value may hold line breaks. */
    value: string;
    /** The comment that goes with it: the lines just above it inside its block, and the end of its own line. */
    note: string;
    /** `# KEY=value`: written down, but the app does not read it. */
    commented: boolean;
    /** The `#` heading of its block, "" above the first one. */
    section: string;
    /** A later line sets the same key, and the later line wins. */
    replacedAt?: number;
};

export type EnvSection = { title: string; detail: string };

const ASSIGN = /^[ \t]*(?:export[ \t]+)?([A-Za-z_][A-Za-z0-9_.-]*)[ \t]*=[ \t]*(.*)$/;
// A line that is off: `# STRIPE_WEBHOOK_SECRET=whsec_…`. Upper case only, so prose with an "=" stays prose.
const OFF = /^[ \t]*#[ \t]*(?:export[ \t]+)?([A-Z_][A-Z0-9_]*)=(.*)$/;
const COMMENT = /^[ \t]*#/;

/** The comment's words, without the `#` and the rules around it (`# ==== Supabase ====`). */
const words = (line: string) => line.replace(/^[ \t]*#+/, "").replace(/^[\s=*~_#-]+|[\s=*~_#-]+$/g, "");

/** One value as dotenv reads it, from the text after `=`: quotes, an end-of-line comment, a quoted value over several lines. */
function readValue(first: string, rest: string[]): { value: string; note: string; used: number } {
    const quote = first[0];
    if (quote === '"' || quote === "'" || quote === "`") {
        let text = first.slice(1);
        let used = 0;
        let close = closing(text, quote);
        // Only double quotes and backticks run over several lines, as in dotenv.
        while (close < 0 && quote !== "'" && used < rest.length) {
            text += `\n${rest[used++]}`;
            close = closing(text, quote);
        }
        if (close < 0) return { value: first, note: "", used: 0 };
        const inner = text.slice(0, close);
        return { value: quote === '"' ? inner.replace(/\\n/g, "\n").replace(/\\"/g, '"') : inner, note: comment(text.slice(close + 1)), used };
    }
    const at = first.search(/[ \t]#/);
    return at < 0 ? { value: first.trim(), note: "", used: 0 } : { value: first.slice(0, at).trim(), note: comment(first.slice(at)), used: 0 };
}

const closing = (text: string, quote: string) => {
    for (let i = 0; i < text.length; i++) {
        if (text[i] === "\\") i++;
        else if (text[i] === quote) return i;
    }
    return -1;
};
const comment = (tail: string) => tail.replace(/^[ \t]*#?[ \t]*/, "").trim();

/** The variables of an env file, in file order, and its `#` headings. */
export function parseEnv(text: string): { vars: EnvVar[]; sections: EnvSection[] } {
    const lines = text.replace(/\r\n?/g, "\n").split("\n");
    const vars: EnvVar[] = [];
    const sections: EnvSection[] = [];
    let section = "";
    let doc: string[] = [];
    // A comment after a blank line (or at the top) heads a block; the comments right under it describe the block.
    let atBlockStart = true;
    let inHeading = false;
    for (let index = 0; index < lines.length; index++) {
        const line = lines[index];
        const off = OFF.exec(line);
        const on = off ? null : ASSIGN.exec(line);
        if (on || off) {
            const [, key, after] = (on ?? off)!;
            const { value, note, used } = readValue(after.trim(), lines.slice(index + 1));
            vars.push({ line: index + 1, end: index + 1 + used, key, value, note: [...doc, note].filter(Boolean).join(" "), commented: Boolean(off), section });
            index += used;
            doc = [];
            atBlockStart = inHeading = false;
        } else if (COMMENT.test(line)) {
            const said = words(line);
            if (!said) continue;
            if (atBlockStart) {
                section = said;
                sections.push({ title: said, detail: "" });
                atBlockStart = false;
                inHeading = true;
            } else if (inHeading) {
                const last = sections[sections.length - 1];
                last.detail = [last.detail, said].filter(Boolean).join(" ");
            } else doc.push(said);
        } else if (!line.trim()) {
            atBlockStart = true;
            inHeading = false;
            doc = [];
        }
    }
    // dotenv keeps the last line that sets a key.
    const last = new Map<string, EnvVar>();
    for (const item of vars) {
        if (item.commented) continue;
        const before = last.get(item.key);
        if (before) before.replacedAt = item.line;
        last.set(item.key, item);
    }
    return { vars, sections };
}

// Services ------------------------------------------------------------------------------------------

export type Family = { name: string; color: string };

// The finder's families and colors (fitfight, env-detect playground), and the ones an app's env file needs beyond data.
const families = {
    app: { name: "", color: "var(--theme-soft, #A9A8A4)" },
    databases: { name: "Databases", color: "#7EB2FF" },
    backends: { name: "Backends", color: "#FFAE6B" },
    caches: { name: "Caches", color: "#FF8A7F" },
    documents: { name: "Documents and graphs", color: "#B993FF" },
    search: { name: "Search", color: "#F2C75C" },
    vectors: { name: "Vectors", color: "#5FD6C6" },
    warehouses: { name: "Warehouses", color: "#A5D46F" },
    files: { name: "Files", color: "#EC9AD8" },
    queues: { name: "Queues and jobs", color: "#9FB0CC" },
    cloud: { name: "Cloud", color: "#CFCFD6" },
    ai: { name: "AI", color: "#C4A7FF" },
    payments: { name: "Payments", color: "#7FD1A8" },
    auth: { name: "Sign-in", color: "#F2D07A" },
    email: { name: "Email", color: "#8FD0FF" },
    messaging: { name: "Messages", color: "#9FB0CC" },
    analytics: { name: "Analytics", color: "#A5D46F" },
    monitoring: { name: "Errors and logs", color: "#FF9F7A" },
    apis: { name: "APIs", color: "#CFCFD6" },
    other: { name: "", color: "var(--theme-faint, #63625E)" },
} satisfies Record<string, Family>;
type FamilyId = keyof typeof families;

// The kinds the regex returns (env-detect.ts), with the finder's names.
const kinds: [FamilyId, string][] = [
    ["databases", "postgres Postgres|mysql MySQL|sqlserver SQL Server|oracle Oracle|sqlite SQLite|duckdb DuckDB|h2 H2|db2 Db2|hana SAP HANA|teradata Teradata|vertica Vertica|firebird Firebird|db Database"],
    ["backends", "supabase Supabase|convex Convex|hasura Hasura|appwrite Appwrite|pocketbase PocketBase|nhost Nhost|instantdb InstantDB|prisma_accelerate Prisma Accelerate"],
    ["caches", "redis Redis|memcached Memcached|cloudflare_kv Cloudflare KV"],
    ["documents", "mongodb MongoDB|cosmosdb Cosmos DB|couchbase Couchbase|couchdb CouchDB|arangodb ArangoDB|rethinkdb RethinkDB|dynamodb DynamoDB|firestore Firebase|cassandra Cassandra|neo4j Neo4j|surrealdb SurrealDB|edgedb EdgeDB|fauna Fauna|etcd etcd|consul Consul"],
    ["search", "elasticsearch Elasticsearch|opensearch OpenSearch|meilisearch Meilisearch|typesense Typesense|algolia Algolia|upstash_search Upstash Search|vespa Vespa"],
    ["vectors", "qdrant Qdrant|pinecone Pinecone|weaviate Weaviate|chroma Chroma|milvus Milvus|lancedb LanceDB|turbopuffer turbopuffer|upstash_vector Upstash Vector"],
    ["warehouses", "clickhouse ClickHouse|snowflake Snowflake|bigquery BigQuery|databricks Databricks|redshift Redshift|athena Athena|trino Trino|druid Druid|hive Hive|influxdb InfluxDB|questdb QuestDB"],
    ["files", "s3 S3 storage|gcs Google Cloud Storage|azure_storage Azure Storage|vercel_blob Vercel Blob|cloudinary Cloudinary|uploadthing UploadThing|bunny_storage Bunny Storage|files File server"],
    ["queues", "rabbitmq RabbitMQ|activemq ActiveMQ|kafka Kafka|nats NATS|mqtt MQTT|pulsar Pulsar|sqs SQS|servicebus Azure Service Bus|pubsub Pub/Sub|beanstalkd Beanstalkd"],
    ["cloud", "aws AWS|gcp Google Cloud"],
];
const kindName = new Map(
    kinds.flatMap(([family, list]) =>
        list.split("|").map((pair) => {
            const space = pair.indexOf(" ");
            return [pair.slice(0, space), { name: pair.slice(space + 1), family }] as const;
        }),
    ),
);

// What the key or the address names, before the data regex: a service that is not a data store, or one whose
// name in the key says more than its address (SUPABASE_DIRECT_DB_URL is Supabase, even though it is a Postgres address).
// ponytail: a list of the common ones. A key that no line names still lands in a group by its first word.
const named: [name: string, family: FamilyId, key: RegExp, host?: RegExp][] = [
    ["Supabase", "backends", /^SUPABASE_/, /\.supabase\.(?:co|com|in)\b/],
    ["Cloudflare R2", "files", /^R2_/, /\.r2\.cloudflarestorage\.com\b/],
    ["Upstash QStash", "queues", /^QSTASH_/, /qstash[\w.-]*\.upstash\.io\b/],
    ["Inngest", "queues", /^INNGEST_/],
    ["Trigger.dev", "queues", /^TRIGGER_/],
    ["Stripe", "payments", /^STRIPE_/],
    ["RevenueCat", "payments", /^REVENUECAT_/],
    ["Lemon Squeezy", "payments", /^LEMON(?:SQUEEZY)?_/],
    ["Paddle", "payments", /^PADDLE_/],
    ["OpenAI", "ai", /^OPENAI_/, /\.openai\.com\b/],
    ["Anthropic", "ai", /^ANTHROPIC_/, /\.anthropic\.com\b/],
    ["Gemini", "ai", /^(?:GEMINI|GOOGLE_GENERATIVE_AI|GOOGLE_AI)_/],
    ["OpenRouter", "ai", /^OPENROUTER_/],
    ["Mistral", "ai", /^MISTRAL_/],
    ["Groq", "ai", /^GROQ_/],
    ["Replicate", "ai", /^REPLICATE_/],
    ["fal", "ai", /^FAL_/],
    ["ElevenLabs", "ai", /^ELEVEN(?:LABS)?_/],
    ["Deepgram", "ai", /^DEEPGRAM_/],
    ["Clerk", "auth", /^CLERK_/],
    ["Auth.js", "auth", /^(?:NEXTAUTH|AUTH)_/],
    ["Better Auth", "auth", /^BETTER_AUTH_/],
    ["Auth0", "auth", /^AUTH0_/],
    ["WorkOS", "auth", /^WORKOS_/],
    ["Sign in with Google", "auth", /^GOOGLE_(?:CLIENT|OAUTH)_/],
    ["Sign in with Apple", "auth", /^APPLE_(?:CLIENT|TEAM|KEY|SERVICE)_/],
    ["Resend", "email", /^RESEND_/],
    ["Postmark", "email", /^POSTMARK_/],
    ["SendGrid", "email", /^SENDGRID_/],
    ["Mailgun", "email", /^MAILGUN_/],
    ["Loops", "email", /^LOOPS_/],
    ["Email", "email", /^(?:SMTP|MAIL|EMAIL)_/],
    ["Twilio", "messaging", /^TWILIO_/],
    ["Apple push", "messaging", /^APNS_/],
    ["Expo push", "messaging", /^EXPO_(?:ACCESS|PUSH)_/],
    ["Slack", "messaging", /^SLACK_/],
    ["Discord", "messaging", /^DISCORD_/],
    ["Telegram", "messaging", /^TELEGRAM_/],
    ["PostHog", "analytics", /^POSTHOG_/, /posthog\.com\b/],
    ["Mixpanel", "analytics", /^MIXPANEL_/],
    ["Plausible", "analytics", /^PLAUSIBLE_/],
    ["Segment", "analytics", /^SEGMENT_/],
    ["Sentry", "monitoring", /^SENTRY_/, /\.sentry\.io\b/],
    ["Datadog", "monitoring", /^(?:DD|DATADOG)_/],
    ["Axiom", "monitoring", /^AXIOM_/],
    ["Better Stack", "monitoring", /^(?:LOGTAIL|BETTERSTACK)_/],
    ["Vercel", "cloud", /^VERCEL(?:_|$)/],
    ["Cloudflare", "cloud", /^(?:CLOUDFLARE|CF)_/],
    ["Scaleway", "cloud", /^SCW_/],
    ["Fly.io", "cloud", /^FLY_/],
    ["GitHub", "apis", /^GITHUB_/],
    ["Strava", "apis", /^STRAVA_/, /strava\.com\b/],
    ["Mapbox", "apis", /^MAPBOX_/],
    ["Google Maps", "apis", /^GOOGLE_MAPS_/],
];

// The app's own settings: where it runs and how it behaves.
const APP = /^(?:APP_\w+|SITE_URL|BASE_URL|PUBLIC_URL|API_URL|ORIGIN|NODE_ENV|ENV|ENVIRONMENT|PORT|HOST|HOSTNAME|LOG_LEVEL|DEBUG|TZ|NEXT_TELEMETRY_DISABLED|SESSION_SECRET|JWT_SECRET|ENCRYPTION_KEY|CRON_SECRET|FEATURE_\w+|FLAG_\w+|RATE_LIMIT_\w+)$/;

/** Keys the browser bundle gets: anyone who opens the site can read them. */
const PUBLIC = /^(?:NEXT_PUBLIC_|EXPO_PUBLIC_|VITE_|REACT_APP_|NUXT_PUBLIC_|GATSBY_)/;
export const isPublic = (key: string) => PUBLIC.test(key);

export type EnvRow = EnvVar & {
    /** In the template, not in this file. Its line is the template's. */
    missing?: boolean;
    /** The data store the address points to, when it is not the group's own name (a Postgres address under Supabase). */
    engine?: string;
};

export type EnvGroup = { id: string; name: string; family: Family; rows: EnvRow[] };

function serviceOf(item: EnvVar): { id: string; name: string; family: FamilyId; engine?: string } {
    const key = item.key.replace(PUBLIC, "");
    const hit = classify(`${item.key}=${item.value.split("\n")[0]}`);
    const kind = hit && hit.kind !== "ignore" ? kindName.get(hit.kind) : undefined;
    const known = named.find(([, , byKey, byHost]) => byKey.test(key) || (byHost && byHost.test(item.value)));
    if (known) {
        const [name, family] = known;
        // The engine is worth a word only when the value is an address of it: a Postgres URL under Supabase.
        const address = hit && ["scheme", "format", "port"].includes(hit.via);
        return { id: name, name, family, engine: kind && address && kind.name !== name ? kind.name : undefined };
    }
    if (kind) return { id: kind.name, name: kind.name, family: kind.family };
    if (APP.test(key)) return { id: "app", name: "App", family: "app" };
    return { id: "", name: "", family: "other" };
}

// GPU stays GPU; COCKPIT reads Cockpit.
const titleCase = (word: string) => (word.length <= 3 ? word : word.charAt(0) + word.slice(1).toLowerCase());

/**
 * The rows by service, in the order the file first names each one. A key that no rule knows joins the others that
 * share its first word (COCKPIT_URL and COCKPIT_TOKEN make "Cockpit"); a key alone goes to "Other", last.
 */
export function groupByService(rows: EnvRow[]): EnvGroup[] {
    const found = rows.map((row) => ({ row, service: serviceOf(row) }));
    const firstWord = (key: string) => key.replace(PUBLIC, "").split("_")[0];
    const words = new Map<string, number>();
    for (const { row, service } of found) if (!service.id) words.set(firstWord(row.key), (words.get(firstWord(row.key)) ?? 0) + 1);
    const groups = new Map<string, EnvGroup>();
    for (const { row, service } of found) {
        let { id, name, family } = service;
        if (!id) {
            const word = firstWord(row.key);
            [id, name, family] = (words.get(word) ?? 0) > 1 && word.length > 1 ? [`word:${word}`, titleCase(word), "other"] : ["other", "Other", "other"];
        }
        const group = groups.get(id) ?? { id, name, family: families[family], rows: [] };
        group.rows.push(service.engine ? { ...row, engine: service.engine } : row);
        groups.set(id, group);
    }
    // The app's own settings first, then each service where the file first names it, the strays last.
    const order = (group: EnvGroup) => (group.id === "app" ? -1 : group.id === "other" ? Infinity : Math.min(...group.rows.map((row) => (row.missing ? 1e6 + row.line : row.line))));
    return [...groups.values()].sort((a, b) => order(a) - order(b));
}

/** The rows by the file's own `#` headings, as written. */
export function groupBySection(rows: EnvRow[], sections: EnvSection[]): EnvGroup[] {
    const detail = new Map(sections.map((section) => [section.title, section.detail]));
    const groups = new Map<string, EnvGroup>();
    for (const row of rows) {
        const id = row.missing ? "missing" : row.section;
        const name = row.missing ? "Missing here" : row.section || "Top of the file";
        const group = groups.get(id) ?? { id, name, family: { name: row.missing ? "" : (detail.get(row.section) ?? ""), color: families.other.color }, rows: [] };
        group.rows.push(row);
        groups.set(id, group);
    }
    return [...groups.values()];
}

/** The keys a template sets that this file does not, so the app may miss them. Lines of the template stay off. */
export function missingFrom(vars: EnvVar[], template: EnvVar[]): EnvRow[] {
    const here = new Set(vars.map((item) => item.key));
    return template.filter((item) => !item.commented && !here.has(item.key)).map((item) => ({ ...item, missing: true }));
}

/** The template next to an env file: `.env.example` beside `.env.local`. */
export function templateOf(path: string, paths: string[]): string | undefined {
    if (isEnvTemplate(path)) return undefined;
    const folder = path.includes("/") ? path.slice(0, path.lastIndexOf("/") + 1) : "";
    const base = path.slice(folder.length);
    const names = [`${base}.example`, ".env.example", ".env.sample", ".env.template", ".env.local.example", ".env.dist"];
    return names.map((name) => folder + name).find((candidate) => paths.includes(candidate));
}

// Writing ------------------------------------------------------------------------------------------

/** A key as it may be written: upper case, words joined by "_" (what people type: "stripe secret-key"). */
export const keyFrom = (typed: string) => typed.toUpperCase().replace(/[\s-]+/g, "_").replace(/[^A-Z0-9_]/g, "").replace(/^[0-9]+/, "");

/** `KEY=value`, quoted when dotenv would read the bare value otherwise (a space, a #, a quote). */
export function envLine(key: string, value: string): string {
    const bare = !/[\s#"'`\\]/.test(value);
    return bare ? `${key}=${value}` : `${key}="${value.replace(/"/g, '\\"')}"`;
}

/**
 * The file with a new variable: under `after` (a line of the file), or at its end, under a new `# heading` when one
 * is given. Returns the line the key landed on.
 */
export function addVariable(text: string, line: string, place: { after?: number; heading?: string }): { text: string; line: number } {
    const lines = text.split("\n");
    const ends = text.endsWith("\n");
    if (ends) lines.pop();
    if (place.after !== undefined) {
        lines.splice(place.after, 0, line);
        return { text: lines.join("\n") + (ends ? "\n" : ""), line: place.after + 1 };
    }
    while (lines.length && !lines[lines.length - 1].trim()) lines.pop();
    if (place.heading) lines.push(...(lines.length ? [""] : []), `# ${place.heading}`);
    lines.push(line);
    return { text: `${lines.join("\n")}\n`, line: lines.length };
}

/** The last line of a group's own variables in the file, to write a new one under it. None for a group of missing keys. */
export const lastLineOf = (rows: EnvRow[]) => {
    const here = rows.filter((row) => !row.missing);
    return here.length ? Math.max(...here.map((row) => row.end)) : undefined;
};

/** The start the keys of a group share, to begin a new key with: "STRIPE_" in Stripe, "SUPABASE_" in Supabase, "" in App. */
export function prefixOf(rows: EnvRow[]): string {
    if (!rows.length) return "";
    // NEXT_PUBLIC_ is set aside, so NEXT_PUBLIC_STRIPE_PUBLISHABLE_KEY still says STRIPE_. It comes back when every key has it.
    const publics = rows.map((row) => PUBLIC.exec(row.key)?.[0] ?? "");
    const shared = publics.every((item) => item === publics[0]) ? publics[0] : "";
    const common = rows
        .map((row) => row.key.replace(PUBLIC, ""))
        .reduce((a, b) => {
            let i = 0;
            while (i < a.length && a[i] === b[i]) i++;
            return a.slice(0, i);
        });
    // Whole words only: STRIPE_, not STRIPE_S.
    const words = common.slice(0, common.lastIndexOf("_") + 1);
    return words ? shared + words : "";
}

/** Where a new key goes in the services view: its group, the line to write it under, and whether the group is new. */
export function placeFor(vars: EnvVar[], key: string, value = ""): { group: EnvGroup; after?: number; isNew: boolean } {
    const known = new Set(groupByService(vars).map((group) => group.id));
    const probe: EnvVar = { line: Number.MAX_SAFE_INTEGER, end: Number.MAX_SAFE_INTEGER, key, value, note: "", commented: false, section: "" };
    const group = groupByService([...vars, probe]).find((item) => item.rows.some((row) => row.line === probe.line))!;
    const rows = group.rows.filter((row) => row.line !== probe.line);
    return { group, after: lastLineOf(rows), isNew: !known.has(group.id) };
}

// Values -------------------------------------------------------------------------------------------

const SECRET_KEY = /(?:^|_)(?:KEY|SECRET|TOKEN|PASSWORD|PASSWD|PASS|PWD|PRIVATE|CREDENTIALS?|SALT|SIGNATURE|SIG|DSN|COOKIE|AUTH|SID)(?:_|$)/i;
const SECRET_PARAM = /([?&](?:password|pass|pwd|token|key|apikey|api_key|secret|sig|signature|auth)=)[^&#\s]+/gi;

/** How a value reads before it is revealed: an address keeps its shape with the password hidden, a key shows only its kind. */
export function shown(row: EnvVar, template: boolean): { text: string; hidden: boolean; lines: number } {
    const value = row.value;
    const lines = value.split("\n").length;
    if (template || !value || value.startsWith("${")) return { text: value.split("\n")[0], hidden: false, lines };
    const pem = /^-----BEGIN ([A-Z ]+)-----/.exec(value);
    if (pem) return { text: `${pem[1].toLowerCase()} ••••`, hidden: true, lines };
    const url = /^([a-z][a-z0-9+.:-]*:\/\/)([^/@\s]*@)?(.*)$/i.exec(value);
    if (url) {
        const [, scheme, auth = "", rest] = url;
        // user:password@ hides the password; a bare user@ in a secret key (a Sentry DSN) is the secret itself.
        const user = auth.includes(":") ? auth.replace(/:[^@]*@$/, ":••••@") : auth && SECRET_KEY.test(row.key) ? "••••@" : auth;
        const text = `${scheme}${user}${rest.replace(SECRET_PARAM, "$1••••")}`;
        return { text, hidden: text !== value, lines };
    }
    if (/^(?:\.{0,2}\/|~\/)/.test(value) || /^(?:true|false|yes|no|on|off|\d+(?:\.\d+)?)$/i.test(value)) return { text: value, hidden: false, lines };
    const tokenish = value.length >= 20 && /\d/.test(value) && /[A-Za-z]/.test(value) && !/\s/.test(value) && !/^[a-z0-9.-]+\.[a-z]{2,}$/.test(value);
    if (!SECRET_KEY.test(row.key) && !tokenish) return { text: value, hidden: false, lines };
    // The kind of a key stays readable when it says it: sk_test_, sb_secret_, vercel_blob_rw_.
    const prefix = /^(?:[a-z]{1,8}[_-]){1,3}/.exec(value)?.[0] ?? "";
    return { text: `${prefix.length <= value.length / 2 ? prefix : ""}••••`, hidden: true, lines };
}

/** A live payment key in a file on a laptop: worth a look. */
export const isLiveKey = (value: string) => /^(?:sk|rk|pk)_live_/.test(value);
