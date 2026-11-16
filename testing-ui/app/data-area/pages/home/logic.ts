// The Data home's own knowledge: the kinds of store and how they group, the order of the files the engine reads (12.11
// question 3), what a pasted address is (12.1), how a secret is masked (12.9), and what a connection reports once it
// connects. Everything here is derived from data.ts, deterministically.

import { connections, type AgentTag, type Connection, type StoreKind, type Tag } from "../../data";

// Kinds ----------------------------------------------------------------------------------------------------------

/** The word for each kind, as its maker names it. */
export const kindWord: Record<StoreKind, string> = {
    postgres: "Postgres",
    s3: "S3",
    redis: "Redis",
    bigquery: "BigQuery",
    mongodb: "MongoDB",
    dynamodb: "DynamoDB",
    firestore: "Firestore",
    meilisearch: "Meilisearch",
    elasticsearch: "Elasticsearch",
    qdrant: "Qdrant",
    sqs: "SQS",
    kafka: "Kafka",
};

/** The families of 12.2 and 12.8, in the order of the spec: Postgres, Redis, buckets, then the other kinds. */
export type Family = "sql" | "redis" | "buckets" | "warehouses" | "documents" | "search" | "vectors" | "queues";
export const families: { id: Family; name: string; kinds: StoreKind[] }[] = [
    { id: "sql", name: "Postgres", kinds: ["postgres"] },
    { id: "redis", name: "Redis", kinds: ["redis"] },
    { id: "buckets", name: "Buckets", kinds: ["s3"] },
    { id: "warehouses", name: "Warehouses", kinds: ["bigquery"] },
    { id: "documents", name: "Documents", kinds: ["mongodb", "dynamodb", "firestore"] },
    { id: "search", name: "Search", kinds: ["meilisearch", "elasticsearch"] },
    { id: "vectors", name: "Vectors", kinds: ["qdrant"] },
    { id: "queues", name: "Queues and streams", kinds: ["sqs", "kafka"] },
];
export const familyOf = (kind: StoreKind): Family => families.find((family) => family.kinds.includes(kind))?.id ?? "sql";

/**
 * The order of the files (12.11, question 3): the ones the dev command loads first (`.env.local`, then
 * `.env.development`, then `.env`), then what the project starts itself (`compose.yaml`), then the other configs,
 * then the files of other machines. Production files come last: they are listed, never opened by themselves.
 */
const fileRank = [".env.local", ".env.development", ".env", "compose.yaml", "docker-compose.yml", "serverless.yml", "firebase.json", ".env.staging", ".env.production", "Keychain"];
export const rankOfFile = (file: string) => {
    const at = fileRank.indexOf(file);
    return at < 0 ? fileRank.length - 2.5 : at;
};
export const byFileOrder = (a: Connection, b: Connection) => rankOfFile(a.source.file) - rankOfFile(b.source.file) || a.name.localeCompare(b.name);

/** The files the engine read, in that order, with how many connections each gave. */
export function filesOf(list: Connection[]): { file: string; count: number; production: boolean }[] {
    const counts = new Map<string, number>();
    for (const connection of list) counts.set(connection.source.file, (counts.get(connection.source.file) ?? 0) + 1);
    return [...counts.entries()].sort((a, b) => rankOfFile(a[0]) - rankOfFile(b[0])).map(([file, count]) => ({ file, count, production: /prod/i.test(file) }));
}

/** The maker beside the name, only when it says something the name does not ("fitfight", "Supabase Postgres"). */
export function makerOf(connection: Connection): string | null {
    const words = (text: string) =>
        new Set(
            text
                .toLowerCase()
                .split(/[^a-z0-9]+/)
                .filter((word) => word.length > 1),
        );
    const name = words(connection.name);
    for (const word of words(connection.product)) if (name.has(word)) return null;
    return connection.product;
}

/** Where a store lives: on the machine of the workspace (a local host or a compose service), or with a cloud. */
export function placeOf(connection: Connection, machine: string): string {
    if (connection.tag === "local") return connection.product.includes("Docker") || connection.source.file.startsWith("compose") ? `Docker on ${machine}` : machine;
    const product = connection.product;
    if (/Supabase/.test(product)) return "Supabase";
    if (/Amazon|DynamoDB|AWS/.test(product) || connection.address.includes("amazonaws")) return "Amazon Web Services";
    if (/BigQuery|Firestore/.test(product)) return "Google Cloud";
    if (/Cloudflare/.test(product)) return "Cloudflare";
    if (/Elastic/.test(product)) return "Elastic Cloud";
    if (/Atlas/.test(product)) return "MongoDB Atlas";
    if (/Qdrant/.test(product)) return "Qdrant Cloud";
    if (/Scaleway/.test(product)) return "Scaleway";
    return product;
}

/** The port of an address, for "Waiting for localhost:5433". */
export const portOf = (address: string) => address.match(/:(\d{2,5})(?:\/|,|$)/)?.[1] ?? "";

// What a connection reports once it connects ------------------------------------------------------------------------

/**
 * The server and the one fact of the connections that have not connected yet in data.ts, as they report once started,
 * given a password, or added. Derived here; they belong in data.ts next to their connection.
 */
export const reached: Record<string, { server: string; summary: string }> = {
    "pg-test": { server: "PostgreSQL 17.4", summary: "9 tables, 2 views" },
    "redis-local": { server: "Valkey 8.1", summary: "3,140 keys" },
    "pg-preview": { server: "PostgreSQL 17.2", summary: "9 tables, 2 views" },
    added: { server: "PostgreSQL 17.4", summary: "9 tables, 2 views" },
};

/** What a connection added by hand reports once it connects, by its kind: the first connect reads the server (12.1). */
export const addedReach: Record<StoreKind, { server: string; summary: string }> = {
    postgres: { server: "PostgreSQL 17.4", summary: "9 tables, 2 views" },
    redis: { server: "Redis 7.4", summary: "48,210 keys" },
    s3: { server: "S3-compatible", summary: "1 bucket" },
    bigquery: { server: "EU multi-region", summary: "1 dataset" },
    mongodb: { server: "MongoDB 8.0", summary: "3 collections" },
    dynamodb: { server: "eu-west-3", summary: "1 table" },
    firestore: { server: "Native mode", summary: "4 collections" },
    meilisearch: { server: "Meilisearch 1.12", summary: "2 indexes" },
    elasticsearch: { server: "Elasticsearch 8.17", summary: "4 indexes" },
    qdrant: { server: "Qdrant 1.13", summary: "1 collection" },
    sqs: { server: "eu-west-3", summary: "1 queue" },
    kafka: { server: "Kafka 3.9", summary: "4 topics" },
};

/** The rule of each tag for edits, in the words of 12.1. */
export const tagRule: Record<Tag, string> = {
    local: "Edits on, and they wait for ⌘S.",
    remote: "Edits off until you turn them on.",
    production: "Edits off. Turning them on asks again each time it opens.",
};

/** A failed connection, as a tag for the chat: the agent reads the error and fixes the address in its file (12.4). */
export function failureTag(connection: Connection): AgentTag {
    return { kind: "query", label: `${connection.name}: could not connect`, detail: `The server's error, and the key ${connection.source.key} of ${connection.source.file}` };
}

/** What a person might paste that is not an address: a host and a port with no kind in front. */
export const unrecognisedSample = "db.fitfight-replica.internal:5432/fitfight";

/** What `docker compose up -d <service>` prints in the terminal, line by line (12.11, question 5). */
export function composeLines(service: string): string[] {
    const container = `fitfight-${service}-1`;
    return [`Container ${container}  Creating`, `Container ${container}  Created`, `Container ${container}  Starting`, `Container ${container}  Started`];
}
/** The terminal the Start button opens in the workspace. */
export const startTerminal = "docker";

// Secrets (12.9) -------------------------------------------------------------------------------------------------

/** The address with its password masked: `postgresql://readonly:••••@db.example.com:5432/app`. */
export function maskAddress(address: string): string {
    return address.replace(/^([a-z][a-z0-9+.-]*:\/\/[^:/@\s]+):([^@\s]+)@/i, "$1:••••@");
}

/** Whether an address of data.ts carries no password at all (the reason it needs one). */
export const hasNoPassword = (address: string) => /:\/\/[^:/@\s]+@/.test(address);

// A pasted address (12.1, "Add a connection") -------------------------------------------------------------------------

export type Recognised = {
    kind: StoreKind;
    product: string;
    user: string | null;
    host: string;
    port: string;
    database: string | null;
    tls: boolean;
    /** The address as the app shows it, the password masked. */
    masked: string;
    /** Whether the address carried a password, to keep in the Keychain. */
    secret: boolean;
    tag: Tag;
    /** Why that tag, in a short sentence. */
    why: string;
    /** A name to start with: the database, or the host when the database name is taken. */
    name: string;
};

const localHosts = ["localhost", "127.0.0.1", "0.0.0.0", "::1", "[::1]", "host.docker.internal"];
/** The services of compose.yaml, which count as Local (12.1). */
const composeServices = ["postgres", "postgres-test", "db", "redis", "meilisearch", "redpanda", "minio"];

/** The tag of a host, by the rule of 12.1: a local host or a compose service is Local, `prod` in the name is Production, anything else Remote. */
export function tagOfHost(host: string): { tag: Tag; why: string } {
    const bare = host.toLowerCase();
    if (localHosts.includes(bare)) return { tag: "local", why: `${host} is this machine.` };
    if (composeServices.includes(bare)) return { tag: "local", why: `${host} is a service of compose.yaml.` };
    if (/prod/.test(bare)) return { tag: "production", why: `The host has “prod” in its name.` };
    return { tag: "remote", why: `${host} is another machine.` };
}

const schemes: { pattern: RegExp; kind: StoreKind; product: string; port: string; tls?: boolean }[] = [
    { pattern: /^postgres(?:ql)?:\/\//i, kind: "postgres", product: "Postgres", port: "5432" },
    { pattern: /^rediss:\/\//i, kind: "redis", product: "Redis", port: "6379", tls: true },
    { pattern: /^(?:redis|valkey):\/\//i, kind: "redis", product: "Redis", port: "6379" },
    { pattern: /^mongodb\+srv:\/\//i, kind: "mongodb", product: "MongoDB", port: "27017", tls: true },
    { pattern: /^mongodb:\/\//i, kind: "mongodb", product: "MongoDB", port: "27017" },
    { pattern: /^kafka:\/\//i, kind: "kafka", product: "Kafka", port: "9092" },
];

/** The maker, from the host, when the host says it. */
function productFromHost(kind: StoreKind, host: string, fallback: string): string {
    if (host.endsWith("neon.tech")) return "Neon";
    if (/supabase\.(co|com)$/.test(host)) return "Supabase Postgres";
    if (host.includes("rds.amazonaws.com")) return "Amazon RDS";
    if (host.endsWith("upstash.io")) return "Upstash";
    if (host.endsWith("mongodb.net")) return "MongoDB Atlas";
    if (kind === "postgres" && /\.internal$/.test(host)) return "Postgres";
    return fallback;
}

/** What a pasted address is, or why it is not recognised. Nothing is sent anywhere: it reads the text only. */
export function recognise(text: string, taken: string[] = connections.map((connection) => connection.name)): { ok: true; value: Recognised } | { ok: false; reason: string } | null {
    const address = text.trim();
    if (!address) return null;
    let kind: StoreKind | null = null;
    let product = "";
    let port = "";
    let tls = false;
    for (const scheme of schemes) {
        if (scheme.pattern.test(address)) {
            kind = scheme.kind;
            product = scheme.product;
            port = scheme.port;
            tls = scheme.tls ?? false;
            break;
        }
    }
    let url: URL | null = null;
    try {
        url = new URL(address.replace(/^([a-z0-9+.-]+):\/\//i, "http://"));
    } catch {
        url = null;
    }
    if (!url || !url.hostname) return { ok: false, reason: "This is not an address. Paste one that starts with postgresql://, redis://, rediss:// or mongodb://, or the https address of a bucket or a search server." };
    const host = url.hostname;
    if (!kind && /^https?:\/\//i.test(address)) {
        tls = address.toLowerCase().startsWith("https");
        if (host.endsWith("r2.cloudflarestorage.com")) [kind, product, port] = ["s3", "Cloudflare R2", "443"];
        else if (/^s3[.-]/.test(host) || host.includes(".s3.")) [kind, product, port] = ["s3", "Amazon S3", "443"];
        else if (host.startsWith("sqs.")) [kind, product, port] = ["sqs", "Amazon SQS", "443"];
        else if (host.endsWith("qdrant.io") || url.port === "6333") [kind, product, port] = ["qdrant", "Qdrant", url.port || "6333"];
        else if (host.endsWith("es.io") || host.includes("elastic") || url.port === "9200") [kind, product, port] = ["elasticsearch", "Elasticsearch", url.port || "9200"];
        else if (host.includes("meilisearch") || url.port === "7700") [kind, product, port] = ["meilisearch", "Meilisearch", url.port || "7700"];
        else if (url.port === "9000") [kind, product, port] = ["s3", "MinIO", "9000"];
    }
    if (!kind) return { ok: false, reason: `Not a kind the Data tab opens yet. It opens Postgres, Redis, MongoDB, S3 and every S3-compatible store, Meilisearch, Elasticsearch, Qdrant, SQS and Kafka.` };
    const user = url.username ? decodeURIComponent(url.username) : null;
    const database = kind === "postgres" || kind === "mongodb" ? decodeURIComponent(url.pathname.replace(/^\//, "")) || null : null;
    const { tag, why } = tagOfHost(host);
    const labels = host.split(".");
    const distinct = labels.find((label) => label.length > 3 && !["db", "www", "aws"].includes(label)) ?? labels[0];
    const name = database && !taken.includes(database) ? database : distinct;
    return {
        ok: true,
        value: {
            kind,
            product: productFromHost(kind, host, product),
            user,
            host,
            port: url.port || port,
            database,
            tls: tls || /sslmode=(require|verify)/.test(address),
            masked: maskAddress(address),
            secret: Boolean(url.password),
            tag,
            why,
            name,
        },
    };
}

/** The connection a recognised address becomes, kept in the Keychain of the host (12.1, 12.11 question 8). */
export function connectionFrom(value: Recognised, name: string, tag: Tag): Connection {
    return {
        id: "added",
        name: name.trim() || value.name,
        kind: value.kind,
        product: value.product,
        server: "",
        tag,
        source: { file: "Keychain", key: name.trim() || value.name },
        address: value.masked,
        state: { kind: "connected" },
        edits: tag === "local",
        summary: "",
        page:
            value.kind === "postgres"
                ? "sql-rows"
                : value.kind === "redis"
                  ? "redis-keys"
                  : value.kind === "s3"
                    ? "bucket"
                    : value.kind === "mongodb"
                      ? "documents"
                      : value.kind === "qdrant"
                        ? "vectors-map"
                        : value.kind === "kafka" || value.kind === "sqs"
                          ? "queues"
                          : "search",
    };
}

// Finding one among many ---------------------------------------------------------------------------------------------

/** Whether a connection matches the words typed in the filter: its name, kind, maker, tag, file, key or host. */
export function matches(connection: Connection, query: string): boolean {
    const words = query.toLowerCase().split(/\s+/).filter(Boolean);
    if (!words.length) return true;
    const hay = [connection.name, kindWord[connection.kind], connection.product, connection.server, connection.tag, connection.source.file, connection.source.key, connection.address.replace(/••••/g, "")].join(" ").toLowerCase();
    return words.every((word) => hay.includes(word));
}
