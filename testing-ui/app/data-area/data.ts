// The Data area's fake content, all of it: one file, so the five variants of a page always show the same thing.
// FitFight, made believable: its Postgres (Supabase), its buckets, its Upstash Redis, its BigQuery warehouse, the raw
// Strava webhooks in MongoDB, its Meilisearch, the Qdrant collection of activity notes, and its queues.
// Everything is generated from fixed seeds, so every reload and every screenshot shows the same rows.
// Big sets (objects, keys, documents, points) are made on demand by a function, never held all at once.

// Seeds and time -----------------------------------------------------------------------------------------------

/** A small seeded random (mulberry32): the same numbers on every reload. */
export function seeded(seed: number): () => number {
    let state = seed >>> 0;
    return () => {
        state = (state + 0x6d2b79f5) | 0;
        let t = Math.imul(state ^ (state >>> 15), 1 | state);
        t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
        return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
    };
}

/** A number from a string, to seed per key. */
export function hash(text: string): number {
    let h = 2166136261;
    for (let i = 0; i < text.length; i++) h = Math.imul(h ^ text.charCodeAt(i), 16777619);
    return h >>> 0;
}

const pick = <T,>(random: () => number, list: readonly T[]): T => list[Math.floor(random() * list.length) % list.length];
const between = (random: () => number, low: number, high: number) => low + random() * (high - low);
const int = (random: () => number, low: number, high: number) => Math.floor(between(random, low, high + 1));
/** A normal number (Box-Muller), for clouds of points and natural spreads. */
function normal(random: () => number): number {
    const u = Math.max(random(), 1e-9);
    return Math.sqrt(-2 * Math.log(u)) * Math.cos(2 * Math.PI * random());
}

/** "Now" for the content: Sunday 15 November 2026, 18:42 in Paris. Countdowns start from the real moment a page opens. */
export const NOW = Date.parse("2026-11-15T17:42:00Z");
const DAY = 86_400_000;
const iso = (ms: number) => new Date(ms).toISOString();
const dayKey = (ms: number) => iso(ms).slice(0, 10);

function uuid(random: () => number): string {
    const hex = (n: number) => Array.from({ length: n }, () => Math.floor(random() * 16).toString(16)).join("");
    return `${hex(8)}-${hex(4)}-4${hex(3)}-${pick(random, ["8", "9", "a", "b"])}${hex(3)}-${hex(12)}`;
}

// The people of FitFight ----------------------------------------------------------------------------------------

const firstNames = [
    "Léa", "Hugo", "Camille", "Lucas", "Chloé", "Louis", "Manon", "Gabriel", "Inès", "Arthur", "Jade", "Jules", "Sarah", "Adam", "Zoé", "Nathan",
    "Alice", "Paul", "Emma", "Tom", "Lina", "Théo", "Clara", "Raphaël", "Nina", "Malo", "Anaïs", "Yanis", "Margaux", "Victor", "Élise", "Samir",
    "Aïcha", "Mehdi", "Priya", "Kenji", "Sofia", "Marco", "Ana", "Lukas", "Freya", "Oscar", "Maya", "Diego", "Ingrid", "Tariq", "Hana", "Noor",
    "Julien", "Bastien", "Romane", "Océane", "Rad", "Bérénice", "Mathis", "Capucine", "Idris", "Solène", "Wen", "Amara",
] as const;
const lastNames = [
    "Martin", "Bernard", "Dubois", "Thomas", "Robert", "Richard", "Petit", "Durand", "Leroy", "Moreau", "Simon", "Laurent", "Lefèvre", "Michel",
    "Garcia", "David", "Bertrand", "Roux", "Vincent", "Fournier", "Morel", "Girard", "André", "Mercier", "Dupont", "Lambert", "Bonnet", "François",
    "Martinez", "Nguyen", "Benali", "Haddad", "Okafor", "Rossi", "Silva", "Kowalski", "Jensen", "Müller", "Tanaka", "Kim", "Patel", "Costa",
    "Ferreira", "O'Brien", "Lindqvist", "Novak", "Moreno", "Fontaine", "Chevalier", "Garnier", "Faure", "Rousseau", "Blanc", "Perrin", "Le Gall",
] as const;

export type City = { name: string; country: string; timeZone: string; lat: number; lon: number };
export const cities: City[] = [
    { name: "Paris", country: "France", timeZone: "Europe/Paris", lat: 48.8566, lon: 2.3522 },
    { name: "Lyon", country: "France", timeZone: "Europe/Paris", lat: 45.764, lon: 4.8357 },
    { name: "Marseille", country: "France", timeZone: "Europe/Paris", lat: 43.2965, lon: 5.3698 },
    { name: "Bordeaux", country: "France", timeZone: "Europe/Paris", lat: 44.8378, lon: -0.5792 },
    { name: "Nantes", country: "France", timeZone: "Europe/Paris", lat: 47.2184, lon: -1.5536 },
    { name: "Lille", country: "France", timeZone: "Europe/Paris", lat: 50.6292, lon: 3.0573 },
    { name: "Toulouse", country: "France", timeZone: "Europe/Paris", lat: 43.6047, lon: 1.4442 },
    { name: "Annecy", country: "France", timeZone: "Europe/Paris", lat: 45.8992, lon: 6.1294 },
    { name: "Geneva", country: "Switzerland", timeZone: "Europe/Zurich", lat: 46.2044, lon: 6.1432 },
    { name: "Brussels", country: "Belgium", timeZone: "Europe/Brussels", lat: 50.8503, lon: 4.3517 },
    { name: "Barcelona", country: "Spain", timeZone: "Europe/Madrid", lat: 41.3874, lon: 2.1686 },
    { name: "Lisbon", country: "Portugal", timeZone: "Europe/Lisbon", lat: 38.7223, lon: -9.1393 },
    { name: "London", country: "United Kingdom", timeZone: "Europe/London", lat: 51.5072, lon: -0.1276 },
    { name: "Berlin", country: "Germany", timeZone: "Europe/Berlin", lat: 52.52, lon: 13.405 },
    { name: "Amsterdam", country: "Netherlands", timeZone: "Europe/Amsterdam", lat: 52.3676, lon: 4.9041 },
    { name: "Montreal", country: "Canada", timeZone: "America/Toronto", lat: 45.5019, lon: -73.5674 },
    { name: "New York", country: "United States", timeZone: "America/New_York", lat: 40.7128, lon: -74.006 },
    { name: "Da Nang", country: "Vietnam", timeZone: "Asia/Ho_Chi_Minh", lat: 16.0544, lon: 108.2022 },
];
const cityWeights = [30, 9, 6, 5, 4, 4, 4, 3, 3, 3, 3, 2, 4, 3, 2, 2, 2, 1];

export const clubs = [
    "Paris Running Club", "Canal Saint-Martin Runners", "Belleville Cycle Club", "Lyon Trail Gang", "Calanques Trail Marseille", "Bordeaux Triathlon",
    "Annecy Lake Swimmers", "Nantes Night Runners", "Lille Métropole Athlé", "Toulouse Vélo Rose", "Geneva Lakeside Striders", "Brussels Bike Kitchen",
    "Barcelona Beach Runners", "Lisbon Hills Collective", "London Fields Run Crew", "Berlin Tempelhof Joggers", "Amsterdam Canal Cyclists",
    "Mont-Royal Runners", "Prospect Park Track Club", "Han River Sunrise Club",
] as const;

export const sportTypes = ["Run", "Ride", "Swim", "Walk", "Hike", "WeightTraining", "TrailRun", "VirtualRide", "Yoga"] as const;
export type SportType = (typeof sportTypes)[number];

function weighted<T>(random: () => number, list: readonly T[], weights: readonly number[]): T {
    const total = weights.reduce((sum, w) => sum + w, 0);
    let at = random() * total;
    for (let i = 0; i < list.length; i++) {
        at -= weights[i];
        if (at <= 0) return list[i];
    }
    return list[list.length - 1];
}

const bioStarts = [
    "Running since 2019, mostly before work along the canal.",
    "Former swimmer turned cyclist. I count steps because my office has no stairs worth climbing.",
    "Training for my first marathon (Paris, April).",
    "Dad of two, I walk the kids to school and that is my whole training plan.",
    "Trail runner, happiest above 1,500 m.",
    "Physiotherapist. I will tell you to stretch.",
    "Coming back from a knee injury, slowly.",
    "Here for the trash talk.",
    "I bike to work every day, rain or not, and I want the steps to count too.",
    "Night shift nurse: my runs happen at strange hours.",
] as const;
const bioEnds = [
    " Ask me about the best croissant on any 10 km loop in Paris.",
    " Usually last in the standings on Mondays, first on Sundays.",
    " Strava is the only social network I open.",
    " If I lose a fight, I bake for the whole group.",
    " Currently: 42 km a week, aiming for 60.",
    "",
    "",
] as const;

export type Person = {
    id: string;
    username: string;
    displayName: string;
    city: City;
    club: string | null;
    sports: SportType[];
    bio: string | null;
    createdAt: string;
    stravaAthleteId: number | null;
    avatarKey: string | null;
};

function makePeople(count: number, seed: number): Person[] {
    const random = seeded(seed);
    const taken = new Set<string>();
    return Array.from({ length: count }, (_, index) => {
        const first = pick(random, firstNames);
        const last = pick(random, lastNames);
        let username = `${first}${last}`
            .normalize("NFD")
            .replace(/[̀-ͯ']/g, "")
            .replace(/\s/g, "")
            .toLowerCase()
            .slice(0, 14);
        if (taken.has(username)) username = `${username}${int(random, 2, 99)}`;
        taken.add(username);
        const city = weighted(random, cities, cityWeights);
        const sportCount = random() < 0.45 ? 1 : random() < 0.75 ? 2 : 3;
        const sports = Array.from(new Set(Array.from({ length: sportCount }, () => weighted(random, sportTypes, [40, 22, 8, 14, 5, 6, 6, 3, 2]))));
        const created = NOW - int(random, 2, 900) * DAY - int(random, 0, 86_000) * 1000;
        const hasBio = random() < 0.7;
        const long = random() < 0.12;
        const bio = hasBio
            ? pick(random, bioStarts) +
              pick(random, bioEnds) +
              (long
                  ? " I started using FitFight when my office ran a step challenge in 2025, and it turned into a weekly thing with my running club: every Monday we start a new fight, the loser picks the café for Sunday's long run, and the winner gets to choose the route. We have done the Promenade Plantée, the Bois de Vincennes loop, the Canal de l'Ourcq out to Pantin and back, and once, by mistake, a 31 km tour of every bridge on the Seine."
                  : "")
            : null;
        return {
            id: uuid(random),
            username,
            displayName: `${first} ${last}`,
            city,
            club: random() < 0.68 ? pick(random, clubs) : null,
            sports,
            bio,
            createdAt: iso(created),
            stravaAthleteId: random() < 0.75 ? 4_100_000 + Math.floor(random() * 120_000_000) : null,
            avatarKey: random() < 0.82 ? `avatars/${uuid(random)}.${random() < 0.9 ? "png" : "jpg"}` : null,
            ...(index === 0 ? { displayName: "Marc Lamy", username: "marc", city: cities[0], club: "Paris Running Club" } : {}),
        };
    });
}

/** The 240 profiles of the Postgres tables. The first one is the owner. */
export const people: Person[] = makePeople(240, 7);
/** The 2,410 fighters of the search index: the profiles first, then the rest of the app's users. */
let allFighters: Person[] | null = null;
export function fighters(): Person[] {
    allFighters ??= [...people, ...makePeople(2_170, 77)];
    return allFighters;
}

// Fights ---------------------------------------------------------------------------------------------------------

export type FightStatus = "draft" | "active" | "finished" | "cancelled";
export type Fight = {
    id: string;
    name: string;
    status: FightStatus;
    metric: "steps" | "distance" | "active_minutes";
    goal: number | null;
    sport: SportType | null;
    timeZone: string;
    startsAt: string;
    endsAt: string;
    createdBy: string;
    createdAt: string;
    loserAction: string | null;
    memberIds: string[];
};

const fightNames = [
    "November step battle", "Office 10k a day", "Canal runners: December", "Family walking league", "Sunday long run ladder", "Lunch break walkers",
    "Marathon block, week 9", "Dry January, wet feet", "Team Belleville vs Team Bastille", "The stairs at work count", "Commute by bike",
    "Advent steps", "Couch to 5k, together", "Trail club winter series", "Pool lengths in December", "Strava TOS test fight", "New parents, slow steps",
    "Night shift steps", "Ski season prep", "Morning before coffee", "Biggest week of the year", "Half marathon training", "Climb every hill in Lyon",
    "The 50+ challenge", "Bern vs the world", "Walk to Lisbon (virtually)", "Ride to the sea", "Kids to school, on foot", "Rest days are a lie",
    "Spring is coming", "Velotaf du mois", "Run streak: 30 days", "Weekday 8,000", "Yoga and steps", "Engineering vs Design", "Rainy season run club",
] as const;
const loserActions = ["Brings croissants on Friday", "Picks the café for the long run", "Buys the first round", "Runs the next race in a costume", "Cleans the bikes", null, null] as const;

export const fights: Fight[] = (() => {
    const random = seeded(11);
    return Array.from({ length: 64 }, (_, index) => {
        const name = index < fightNames.length ? fightNames[index] : `${pick(random, fightNames)} ${int(random, 2, 4)}`;
        const startsOffset = int(random, -140, 21);
        const length = pick(random, [7, 7, 14, 14, 21, 30, 30, 31]);
        const starts = NOW + startsOffset * DAY - (NOW % DAY) - 3_600_000;
        const ends = starts + length * DAY;
        const status: FightStatus = random() < 0.05 ? "cancelled" : starts > NOW ? "draft" : ends < NOW ? "finished" : "active";
        const size = random() < 0.08 ? int(random, 30, 64) : int(random, 2, 14);
        const members = new Set<string>();
        const owner = index % 9 === 0 ? people[0].id : pick(random, people).id;
        members.add(owner);
        while (members.size < size) members.add(pick(random, people).id);
        const metric = weighted(random, ["steps", "distance", "active_minutes"] as const, [70, 22, 8]);
        return {
            id: uuid(random),
            name,
            status,
            metric,
            goal: random() < 0.35 ? null : metric === "steps" ? pick(random, [8_000, 10_000, 12_000, 70_000, 100_000]) : metric === "distance" ? pick(random, [50, 100, 200]) : 300,
            sport: metric === "distance" ? weighted(random, ["Run", "Ride", "Swim"] as const, [6, 3, 1]) : null,
            timeZone: pick(random, ["Europe/Paris", "Europe/Paris", "Europe/Paris", "Europe/London", "America/New_York", "Asia/Ho_Chi_Minh"]),
            startsAt: iso(starts),
            endsAt: iso(ends),
            createdBy: owner,
            createdAt: iso(starts - int(random, 1, 9) * DAY),
            loserAction: pick(random, loserActions),
            memberIds: [...members],
        };
    });
})();

export const personById = new Map(people.map((person) => [person.id, person]));
export const fightById = new Map(fights.map((fight) => [fight.id, fight]));

// Connections: everything the engine found in this workspace ------------------------------------------------------

/** Local is green, Remote orange, Production red (with a red border around the whole screen). Spec 12.1. */
export type Tag = "local" | "remote" | "production";
export type StoreKind = "postgres" | "s3" | "redis" | "bigquery" | "mongodb" | "dynamodb" | "firestore" | "meilisearch" | "elasticsearch" | "qdrant" | "sqs" | "kafka";
export type ConnectionState =
    | { kind: "connected" }
    | { kind: "not-running"; service: string; command: string }
    | { kind: "needs-password"; user: string; host: string }
    | { kind: "failed"; error: string; hint: string };

export type Connection = {
    id: string;
    name: string;
    kind: StoreKind;
    /** What the store is, as its maker names it. */
    product: string;
    /** What the server said at the first connect (12.1). Empty until it has connected once. */
    server: string;
    tag: Tag;
    /** Where it came from: the file and the key, shown in grey as `.env.local · DATABASE_URL`. */
    source: { file: string; key: string };
    /** The address with the secret masked (12.9). */
    address: string;
    state: ConnectionState;
    /** Edits on or off. Remote and Production start off. */
    edits: boolean;
    /** One short fact for the home: "9 tables", "1,204,000 keys". */
    summary: string;
    /** The Data page this connection opens on. */
    page: string;
};

export const connections: Connection[] = [
    {
        id: "pg-local",
        name: "fitfight",
        kind: "postgres",
        product: "Supabase Postgres",
        server: "PostgreSQL 17.4",
        tag: "local",
        source: { file: ".env.local", key: "DATABASE_URL" },
        address: "postgresql://postgres:••••@127.0.0.1:54322/postgres",
        state: { kind: "connected" },
        edits: true,
        summary: "9 tables, 2 views",
        page: "sql-rows",
    },
    {
        id: "pg-prod",
        name: "fitfight",
        kind: "postgres",
        product: "Supabase Postgres",
        server: "PostgreSQL 17.4",
        tag: "production",
        source: { file: ".env.production", key: "DIRECT_URL" },
        address: "postgresql://postgres.qkzxjrbmhwtvplefgnsa:••••@db.qkzxjrbmhwtvplefgnsa.supabase.co:5432/postgres",
        state: { kind: "connected" },
        edits: false,
        summary: "9 tables, 1.3 M activities",
        page: "sql-rows",
    },
    {
        id: "pg-test",
        name: "fitfight_test",
        kind: "postgres",
        product: "Postgres in Docker",
        server: "",
        tag: "local",
        source: { file: "compose.yaml", key: "postgres-test" },
        address: "postgresql://fitfight:••••@localhost:5433/fitfight_test",
        state: { kind: "not-running", service: "postgres-test", command: "docker compose up -d postgres-test" },
        edits: true,
        summary: "",
        page: "sql-rows",
    },
    {
        id: "pg-preview",
        name: "fitfight_preview",
        kind: "postgres",
        product: "Neon",
        server: "",
        tag: "remote",
        source: { file: ".env.development", key: "POSTGRES_URL" },
        address: "postgresql://fitfight_app@ep-quiet-meadow-a2x7k1pq.eu-central-1.aws.neon.tech/fitfight",
        state: { kind: "needs-password", user: "fitfight_app", host: "ep-quiet-meadow-a2x7k1pq.eu-central-1.aws.neon.tech" },
        edits: false,
        summary: "",
        page: "sql-rows",
    },
    {
        id: "pg-staging",
        name: "fitfight_staging",
        kind: "postgres",
        product: "Postgres on Scaleway",
        server: "",
        tag: "remote",
        source: { file: ".env.staging", key: "DATABASE_URL" },
        address: "postgresql://app:••••@51.159.27.104:5432/fitfight",
        state: {
            kind: "failed",
            error: 'no pg_hba.conf entry for host "82.65.14.201", user "app", database "fitfight", no encryption',
            hint: "The server refuses connections without TLS. Add sslmode=require to the address in .env.staging.",
        },
        edits: false,
        summary: "",
        page: "sql-rows",
    },
    {
        id: "r2-media",
        name: "Cloudflare R2",
        kind: "s3",
        product: "Cloudflare R2",
        server: "S3-compatible",
        tag: "remote",
        source: { file: ".env.local", key: "R2_ACCOUNT_ID" },
        address: "https://7d1c3f0a9b2e4d5f8a6c1b0e9d8f7a6c.r2.cloudflarestorage.com, key ••••F3QA",
        state: { kind: "connected" },
        edits: false,
        summary: "2 buckets",
        page: "bucket",
    },
    {
        id: "s3-exports",
        name: "AWS S3",
        kind: "s3",
        product: "Amazon S3",
        server: "eu-west-3",
        tag: "production",
        source: { file: ".env.production", key: "EXPORTS_BUCKET" },
        address: "https://s3.eu-west-3.amazonaws.com, key ••••7KQM",
        state: { kind: "connected" },
        edits: false,
        summary: "fitfight-exports, versions on",
        page: "bucket",
    },
    {
        id: "redis-upstash",
        name: "Upstash Redis",
        kind: "redis",
        product: "Upstash",
        server: "Redis 7.4",
        tag: "remote",
        source: { file: ".env.local", key: "UPSTASH_REDIS_REST_URL" },
        address: "rediss://default:••••@eu1-stirring-falcon-41822.upstash.io:6379",
        state: { kind: "connected" },
        edits: false,
        summary: "1,204,000 keys, 1 queue",
        page: "redis-keys",
    },
    {
        id: "redis-local",
        name: "redis",
        kind: "redis",
        product: "Valkey in Docker",
        server: "",
        tag: "local",
        source: { file: "compose.yaml", key: "redis" },
        address: "redis://localhost:6379",
        state: { kind: "not-running", service: "redis", command: "docker compose up -d redis" },
        edits: true,
        summary: "",
        page: "redis-keys",
    },
    {
        id: "bigquery",
        name: "fitfight-analytics",
        kind: "bigquery",
        product: "BigQuery",
        server: "EU multi-region",
        tag: "remote",
        source: { file: ".env.local", key: "GOOGLE_APPLICATION_CREDENTIALS" },
        address: "analytics-reader@fitfight-analytics.iam.gserviceaccount.com",
        state: { kind: "connected" },
        edits: false,
        summary: "2 datasets, 412 GB",
        page: "warehouse-table",
    },
    {
        id: "mongo",
        name: "fitfight_raw",
        kind: "mongodb",
        product: "MongoDB Atlas",
        server: "MongoDB 8.0, M10",
        tag: "remote",
        source: { file: ".env.local", key: "MONGODB_URI" },
        address: "mongodb+srv://ingest:••••@fitfight-raw.x7qpl.mongodb.net/fitfight_raw",
        state: { kind: "connected" },
        edits: false,
        summary: "3 collections",
        page: "documents",
    },
    {
        id: "dynamo",
        name: "fitfight-push-tokens",
        kind: "dynamodb",
        product: "DynamoDB",
        server: "eu-west-3",
        tag: "remote",
        source: { file: "serverless.yml", key: "PushTokensTable" },
        address: "arn:aws:dynamodb:eu-west-3:418295730061:table/fitfight-push-tokens",
        state: { kind: "connected" },
        edits: false,
        summary: "2,914 items",
        page: "documents",
    },
    {
        id: "firestore",
        name: "fitfight-legacy",
        kind: "firestore",
        product: "Firestore",
        server: "Native mode",
        tag: "remote",
        source: { file: "firebase.json", key: "projectId" },
        address: "projects/fitfight-legacy/databases/(default)",
        state: { kind: "connected" },
        edits: false,
        summary: "4 collections",
        page: "documents",
    },
    {
        id: "meili",
        name: "meilisearch",
        kind: "meilisearch",
        product: "Meilisearch",
        server: "Meilisearch 1.12",
        tag: "local",
        source: { file: "compose.yaml", key: "meilisearch" },
        address: "http://localhost:7700, search key ••••a91f",
        state: { kind: "connected" },
        edits: true,
        summary: "2 indexes",
        page: "search",
    },
    {
        id: "elastic",
        name: "fitfight-search",
        kind: "elasticsearch",
        product: "Elastic Cloud",
        server: "Elasticsearch 8.17, 3 nodes",
        tag: "production",
        source: { file: ".env.production", key: "ELASTIC_CLOUD_ID" },
        address: "https://fitfight-search.es.europe-west1.gcp.cloud.es.io, key ••••Rw==",
        state: { kind: "connected" },
        edits: false,
        summary: "4 indexes, 1 yellow",
        page: "search",
    },
    {
        id: "qdrant",
        name: "Qdrant Cloud",
        kind: "qdrant",
        product: "Qdrant",
        server: "Qdrant 1.13",
        tag: "remote",
        source: { file: ".env.local", key: "QDRANT_URL" },
        address: "https://3f9c1a2e-7b44-4d0e-9a1d-5c2b8e6f0a13.eu-central-1-0.aws.cloud.qdrant.io:6333",
        state: { kind: "connected" },
        edits: false,
        summary: "activity_notes, 48,000 points",
        page: "vectors-map",
    },
    {
        id: "sqs",
        name: "strava-webhooks-dlq",
        kind: "sqs",
        product: "Amazon SQS",
        server: "eu-west-3",
        tag: "production",
        source: { file: ".env.production", key: "SQS_DLQ_URL" },
        address: "https://sqs.eu-west-3.amazonaws.com/418295730061/strava-webhooks-dlq",
        state: { kind: "connected" },
        edits: false,
        summary: "37 dead letters",
        page: "queues",
    },
    {
        id: "kafka",
        name: "redpanda",
        kind: "kafka",
        product: "Redpanda",
        server: "Redpanda 24.3",
        tag: "local",
        source: { file: "compose.yaml", key: "redpanda" },
        address: "localhost:19092",
        state: { kind: "connected" },
        edits: true,
        summary: "4 topics, 1 consumer lags",
        page: "queues",
    },
];

export const connectionById = new Map(connections.map((connection) => [connection.id, connection]));
/** The pasted address of "Add a connection", as the owner would paste it. */
export const pastedAddress = "postgresql://readonly:hunter2@db.fitfight-replica.internal:5432/fitfight";

// Postgres: the schema --------------------------------------------------------------------------------------------

export type Cell = string | number | boolean | null | { [key: string]: unknown } | unknown[];
export type Row = Record<string, Cell>;

export type PgColumn = {
    name: string;
    type: string;
    nullable: boolean;
    default?: string;
    comment?: string;
    /** The table and column a foreign key points to. */
    references?: { table: string; column: string; onDelete?: "cascade" | "set null" | "restrict" };
    /** What the cells hold, when the grid should show more than text (16.4). */
    holds?: "storage-key" | "base64-image" | "vector";
};
export type PgIndex = { name: string; columns: string[]; unique: boolean; method: "btree" | "gin" | "hnsw" | "brin"; definition: string; bytes: number; scans: number };
export type PgPolicy = { name: string; command: "SELECT" | "INSERT" | "UPDATE" | "DELETE" | "ALL"; roles: string[]; using?: string; check?: string };
export type PgTable = {
    schema: string;
    name: string;
    kind: "table" | "view" | "materialized view";
    comment?: string;
    columns: PgColumn[];
    primaryKey: string[] | null;
    indexes: PgIndex[];
    checks: { name: string; expression: string }[];
    triggers: { name: string; timing: "BEFORE" | "AFTER"; events: string[]; function: string }[];
    policies: PgPolicy[];
    rls: boolean;
    /** Postgres's own estimate (pg_class.reltuples), per connection. */
    estimate: { local: number; production: number };
    /** Size on disk, table plus indexes plus TOAST, in bytes. */
    bytes: { local: number; production: number };
    /** The code of the repository that names this table (12.7, point 4). Empty: no code names it. */
    usedIn: string[];
    /** For a view: its query. */
    definition?: string;
};

const ts = "timestamp with time zone";
export const pgEnums = [
    { schema: "public", name: "fight_status", labels: ["draft", "active", "finished", "cancelled"] },
    { schema: "public", name: "fight_metric", labels: ["steps", "distance", "active_minutes"] },
    { schema: "public", name: "member_role", labels: ["owner", "admin", "member"] },
];

export const pgTables: PgTable[] = [
    {
        schema: "public",
        name: "profiles",
        kind: "table",
        comment: "One row per person, made by the auth trigger at sign up.",
        columns: [
            { name: "id", type: "uuid", nullable: false, references: { table: "auth.users", column: "id", onDelete: "cascade" } },
            { name: "username", type: "text", nullable: false, comment: "Unique, lowercase, shown in standings" },
            { name: "display_name", type: "text", nullable: true },
            { name: "avatar_url", type: "text", nullable: true, comment: "Storage key in the avatars bucket", holds: "storage-key" },
            { name: "bio", type: "text", nullable: true },
            { name: "city", type: "text", nullable: true },
            { name: "time_zone", type: "text", nullable: false, default: "'Europe/Paris'::text", comment: "IANA name, used for the civil day of each sync" },
            { name: "club", type: "text", nullable: true },
            { name: "strava_connected", type: "boolean", nullable: false, default: "false" },
            { name: "preferences", type: "jsonb", nullable: false, default: "'{}'::jsonb" },
            { name: "created_at", type: ts, nullable: false, default: "now()" },
            { name: "updated_at", type: ts, nullable: false, default: "now()" },
        ],
        primaryKey: ["id"],
        indexes: [
            { name: "profiles_pkey", columns: ["id"], unique: true, method: "btree", definition: "CREATE UNIQUE INDEX profiles_pkey ON public.profiles USING btree (id)", bytes: 32_768, scans: 2_481_204 },
            { name: "profiles_username_key", columns: ["username"], unique: true, method: "btree", definition: "CREATE UNIQUE INDEX profiles_username_key ON public.profiles USING btree (username)", bytes: 24_576, scans: 61_877 },
        ],
        checks: [{ name: "profiles_username_format", expression: "username ~ '^[a-z0-9_]{3,24}$'" }],
        triggers: [{ name: "profiles_set_updated_at", timing: "BEFORE", events: ["UPDATE"], function: "set_updated_at()" }],
        policies: [
            { name: "Profiles are visible to every signed-in person", command: "SELECT", roles: ["authenticated"], using: "true" },
            { name: "People update their own profile", command: "UPDATE", roles: ["authenticated"], using: "(auth.uid() = id)", check: "(auth.uid() = id)" },
        ],
        rls: true,
        estimate: { local: 240, production: 2_410 },
        bytes: { local: 196_608, production: 2_850_816 },
        usedIn: ["web/lib/supabase/queries/fights-supabase-query.ts", "web/app/api/v1/profiles/route.ts", "ios/FitFight/Profile/ProfileStore.swift"],
    },
    {
        schema: "public",
        name: "fights",
        kind: "table",
        comment: "A challenge between friends, with its rule and its dates.",
        columns: [
            { name: "id", type: "uuid", nullable: false, default: "gen_random_uuid()" },
            { name: "name", type: "text", nullable: true },
            { name: "status", type: "fight_status", nullable: false, default: "'draft'::fight_status" },
            { name: "metric", type: "fight_metric", nullable: false, default: "'steps'::fight_metric" },
            { name: "goal", type: "integer", nullable: true, comment: "Daily goal; null means the most steps wins" },
            { name: "sport", type: "text", nullable: true },
            { name: "time_zone", type: "text", nullable: false, default: "'Europe/Paris'::text" },
            { name: "starts_at", type: ts, nullable: false },
            { name: "ends_at", type: ts, nullable: false },
            { name: "loser_action", type: "text", nullable: true },
            { name: "settings", type: "jsonb", nullable: false, default: "'{}'::jsonb" },
            { name: "created_by", type: "uuid", nullable: false, references: { table: "profiles", column: "id", onDelete: "restrict" } },
            { name: "created_at", type: ts, nullable: false, default: "now()" },
        ],
        primaryKey: ["id"],
        indexes: [
            { name: "fights_pkey", columns: ["id"], unique: true, method: "btree", definition: "CREATE UNIQUE INDEX fights_pkey ON public.fights USING btree (id)", bytes: 16_384, scans: 904_112 },
            { name: "fights_status_ends_at_idx", columns: ["status", "ends_at"], unique: false, method: "btree", definition: "CREATE INDEX fights_status_ends_at_idx ON public.fights USING btree (status, ends_at)", bytes: 16_384, scans: 44_018 },
            { name: "fights_created_by_idx", columns: ["created_by"], unique: false, method: "btree", definition: "CREATE INDEX fights_created_by_idx ON public.fights USING btree (created_by)", bytes: 16_384, scans: 3_212 },
        ],
        checks: [
            { name: "fights_goal_positive", expression: "goal IS NULL OR goal > 0" },
            { name: "fights_dates_in_order", expression: "ends_at > starts_at" },
        ],
        triggers: [],
        policies: [
            { name: "Members read their fights", command: "SELECT", roles: ["authenticated"], using: "(is_fight_member(id) OR (created_by = auth.uid()))" },
            { name: "The creator edits a fight", command: "UPDATE", roles: ["authenticated"], using: "(created_by = auth.uid())" },
            { name: "Anyone signed in starts a fight", command: "INSERT", roles: ["authenticated"], check: "(created_by = auth.uid())" },
        ],
        rls: true,
        estimate: { local: 64, production: 640 },
        bytes: { local: 106_496, production: 1_015_808 },
        usedIn: ["web/lib/supabase/queries/fights-supabase-query.ts", "web/lib/fights/join-fight.ts", "web/app/api/v1/fights/[id]/standings/route.ts"],
    },
    {
        schema: "public",
        name: "fight_members",
        kind: "table",
        columns: [
            { name: "fight_id", type: "uuid", nullable: false, references: { table: "fights", column: "id", onDelete: "cascade" } },
            { name: "user_id", type: "uuid", nullable: false, references: { table: "profiles", column: "id", onDelete: "cascade" } },
            { name: "role", type: "member_role", nullable: false, default: "'member'::member_role" },
            { name: "joined_at", type: ts, nullable: false, default: "now()" },
            { name: "last_sync_day", type: "date", nullable: true, comment: "The civil day of the member's last sync, in the fight's time zone" },
        ],
        primaryKey: ["fight_id", "user_id"],
        indexes: [
            { name: "fight_members_pkey", columns: ["fight_id", "user_id"], unique: true, method: "btree", definition: "CREATE UNIQUE INDEX fight_members_pkey ON public.fight_members USING btree (fight_id, user_id)", bytes: 57_344, scans: 3_418_872 },
            { name: "fight_members_user_id_idx", columns: ["user_id"], unique: false, method: "btree", definition: "CREATE INDEX fight_members_user_id_idx ON public.fight_members USING btree (user_id)", bytes: 32_768, scans: 712_009 },
        ],
        checks: [],
        triggers: [],
        policies: [{ name: "Members see the members of their fights", command: "SELECT", roles: ["authenticated"], using: "is_fight_member(fight_id)" }],
        rls: true,
        estimate: { local: 612, production: 9_120 },
        bytes: { local: 155_648, production: 1_867_776 },
        usedIn: ["web/lib/supabase/queries/fights-supabase-query.ts", "web/lib/fights/join-fight.ts", "web/lib/fights/limits.ts", "web/lib/notifications/notify-members.ts"],
    },
    {
        schema: "public",
        name: "strava_athletes",
        kind: "table",
        comment: "The Strava account behind a profile. Tokens live in Vault, not here.",
        columns: [
            { name: "athlete_id", type: "bigint", nullable: false },
            { name: "user_id", type: "uuid", nullable: false, references: { table: "profiles", column: "id", onDelete: "cascade" } },
            { name: "scope", type: "text", nullable: false, default: "'read,activity:read_all'::text" },
            { name: "token_expires_at", type: ts, nullable: false },
            { name: "connected_at", type: ts, nullable: false, default: "now()" },
            { name: "deauthorized_at", type: ts, nullable: true },
            { name: "summary", type: "jsonb", nullable: true, comment: "What Strava returned at connect: name, city, premium" },
        ],
        primaryKey: ["athlete_id"],
        indexes: [
            { name: "strava_athletes_pkey", columns: ["athlete_id"], unique: true, method: "btree", definition: "CREATE UNIQUE INDEX strava_athletes_pkey ON public.strava_athletes USING btree (athlete_id)", bytes: 16_384, scans: 1_288_310 },
            { name: "strava_athletes_user_id_key", columns: ["user_id"], unique: true, method: "btree", definition: "CREATE UNIQUE INDEX strava_athletes_user_id_key ON public.strava_athletes USING btree (user_id)", bytes: 16_384, scans: 92_118 },
        ],
        checks: [],
        triggers: [],
        policies: [{ name: "People read their own Strava link", command: "SELECT", roles: ["authenticated"], using: "(user_id = auth.uid())" }],
        rls: true,
        estimate: { local: 181, production: 1_806 },
        bytes: { local: 98_304, production: 802_816 },
        usedIn: ["web/lib/strava/webhook.ts", "web/lib/strava/connect.ts"],
    },
    {
        schema: "public",
        name: "strava_activities",
        kind: "table",
        comment: "Activities synced from Strava, with the note the athlete wrote. The embedding feeds the activity_notes search.",
        columns: [
            { name: "id", type: "bigint", nullable: false, comment: "Strava's activity id" },
            { name: "athlete_id", type: "bigint", nullable: false, references: { table: "strava_athletes", column: "athlete_id", onDelete: "cascade" } },
            { name: "user_id", type: "uuid", nullable: false, references: { table: "profiles", column: "id", onDelete: "cascade" } },
            { name: "sport_type", type: "text", nullable: false },
            { name: "name", type: "text", nullable: false },
            { name: "start_date", type: ts, nullable: false },
            { name: "distance_m", type: "numeric(9,1)", nullable: false },
            { name: "moving_time_s", type: "integer", nullable: false },
            { name: "steps", type: "integer", nullable: true, comment: "Estimated from cadence for runs and walks" },
            { name: "note", type: "text", nullable: true, comment: "The athlete's own description" },
            { name: "embedding", type: "vector(1536)", nullable: true, comment: "text-embedding-3-small of the note", holds: "vector" },
            { name: "raw", type: "jsonb", nullable: true, comment: "Strava's payload; dropped after the Strava terms change" },
        ],
        primaryKey: ["id"],
        indexes: [
            { name: "strava_activities_pkey", columns: ["id"], unique: true, method: "btree", definition: "CREATE UNIQUE INDEX strava_activities_pkey ON public.strava_activities USING btree (id)", bytes: 30_408_704, scans: 4_022_918 },
            { name: "strava_activities_user_start_idx", columns: ["user_id", "start_date"], unique: false, method: "btree", definition: "CREATE INDEX strava_activities_user_start_idx ON public.strava_activities USING btree (user_id, start_date DESC)", bytes: 44_302_336, scans: 1_904_551 },
            { name: "strava_activities_embedding_idx", columns: ["embedding"], unique: false, method: "hnsw", definition: "CREATE INDEX strava_activities_embedding_idx ON public.strava_activities USING hnsw (embedding vector_cosine_ops) WITH (m = 16, ef_construction = 64)", bytes: 2_431_647_744, scans: 18_204 },
            { name: "strava_activities_raw_gin", columns: ["raw"], unique: false, method: "gin", definition: "CREATE INDEX strava_activities_raw_gin ON public.strava_activities USING gin (raw jsonb_path_ops)", bytes: 401_604_608, scans: 0 },
        ],
        checks: [{ name: "strava_activities_distance_not_negative", expression: "distance_m >= 0" }],
        triggers: [{ name: "strava_activities_daily_total", timing: "AFTER", events: ["INSERT", "DELETE"], function: "sync_daily_total()" }],
        policies: [{ name: "Athletes read their own activities", command: "SELECT", roles: ["authenticated"], using: "(user_id = auth.uid())" }],
        rls: true,
        estimate: { local: 48_210, production: 1_284_331 },
        bytes: { local: 412_090_368, production: 11_811_160_064 },
        usedIn: ["web/lib/strava/webhook.ts", "web/lib/strava/daily-total.ts", "web/lib/search/activity-notes.ts"],
    },
    {
        schema: "public",
        name: "daily_totals",
        kind: "table",
        comment: "One row per person and civil day. Written only by upsert_daily_total().",
        columns: [
            { name: "user_id", type: "uuid", nullable: false, references: { table: "profiles", column: "id", onDelete: "cascade" } },
            { name: "day", type: "date", nullable: false },
            { name: "steps", type: "integer", nullable: false, default: "0" },
            { name: "distance_m", type: "numeric(9,1)", nullable: false, default: "0" },
            { name: "activities", type: "integer", nullable: false, default: "0" },
            { name: "updated_at", type: ts, nullable: false, default: "now()" },
        ],
        primaryKey: ["user_id", "day"],
        indexes: [
            { name: "daily_totals_pkey", columns: ["user_id", "day"], unique: true, method: "btree", definition: "CREATE UNIQUE INDEX daily_totals_pkey ON public.daily_totals USING btree (user_id, day)", bytes: 999_424, scans: 6_120_447 },
            { name: "daily_totals_day_brin", columns: ["day"], unique: false, method: "brin", definition: "CREATE INDEX daily_totals_day_brin ON public.daily_totals USING brin (day)", bytes: 24_576, scans: 12_009 },
        ],
        checks: [{ name: "daily_totals_steps_not_negative", expression: "steps >= 0" }],
        triggers: [],
        policies: [{ name: "Fight members read each other's totals", command: "SELECT", roles: ["authenticated"], using: "((user_id = auth.uid()) OR shares_a_fight(user_id))" }],
        rls: true,
        estimate: { local: 21_904, production: 412_380 },
        bytes: { local: 2_252_800, production: 41_082_880 },
        usedIn: ["web/lib/strava/daily-total.ts", "web/lib/scoring/score-fight.ts", "web/lib/admin/daily-stats.ts"],
    },
    {
        schema: "public",
        name: "group_images",
        kind: "table",
        comment: "The cover image of a fight. Old rows keep a small thumbnail inline, as base64.",
        columns: [
            { name: "group_id", type: "uuid", nullable: false, references: { table: "fights", column: "id", onDelete: "cascade" } },
            { name: "original_path", type: "text", nullable: false, holds: "storage-key" },
            { name: "sizes", type: "jsonb", nullable: false, default: "'{}'::jsonb" },
            { name: "thumbnail", type: "text", nullable: true, comment: "Legacy: a data URL written by the iOS app before 2.4", holds: "base64-image" },
            { name: "uploaded_by", type: "uuid", nullable: true, references: { table: "profiles", column: "id", onDelete: "set null" } },
            { name: "created_at", type: ts, nullable: false, default: "now()" },
        ],
        primaryKey: ["group_id"],
        indexes: [{ name: "group_images_pkey", columns: ["group_id"], unique: true, method: "btree", definition: "CREATE UNIQUE INDEX group_images_pkey ON public.group_images USING btree (group_id)", bytes: 16_384, scans: 88_441 }],
        checks: [],
        triggers: [],
        policies: [{ name: "Members see the cover of their fights", command: "SELECT", roles: ["authenticated"], using: "is_fight_member(group_id)" }],
        rls: true,
        estimate: { local: 41, production: 402 },
        bytes: { local: 524_288, production: 5_480_448 },
        usedIn: ["web/lib/groups/group-image.ts"],
    },
    {
        schema: "public",
        name: "webhook_events_log",
        kind: "table",
        comment: "Every Strava webhook as it arrived. Append only, no key: kept for the replay tests.",
        columns: [
            { name: "received_at", type: ts, nullable: false, default: "now()" },
            { name: "aspect_type", type: "text", nullable: false },
            { name: "object_type", type: "text", nullable: false },
            { name: "object_id", type: "bigint", nullable: false },
            { name: "owner_id", type: "bigint", nullable: false },
            { name: "payload", type: "jsonb", nullable: false },
            { name: "processed", type: "boolean", nullable: false, default: "false" },
        ],
        primaryKey: null,
        indexes: [{ name: "webhook_events_log_received_at_idx", columns: ["received_at"], unique: false, method: "brin", definition: "CREATE INDEX webhook_events_log_received_at_idx ON public.webhook_events_log USING brin (received_at)", bytes: 24_576, scans: 211 }],
        checks: [],
        triggers: [],
        policies: [],
        rls: false,
        estimate: { local: 9_812, production: 3_412_880 },
        bytes: { local: 6_053_888, production: 2_018_115_584 },
        usedIn: [],
    },
    {
        schema: "public",
        name: "fight_standings",
        kind: "view",
        columns: [
            { name: "fight_id", type: "uuid", nullable: true },
            { name: "user_id", type: "uuid", nullable: true },
            { name: "username", type: "text", nullable: true },
            { name: "steps", type: "bigint", nullable: true },
            { name: "rank", type: "bigint", nullable: true },
        ],
        primaryKey: null,
        indexes: [],
        checks: [],
        triggers: [],
        policies: [],
        rls: false,
        estimate: { local: 612, production: 9_120 },
        bytes: { local: 0, production: 0 },
        usedIn: ["web/app/api/v1/fights/[id]/standings/route.ts"],
        definition:
            "SELECT fm.fight_id,\n    fm.user_id,\n    p.username,\n    COALESCE(sum(dt.steps), 0::bigint) AS steps,\n    rank() OVER (PARTITION BY fm.fight_id ORDER BY COALESCE(sum(dt.steps), 0::bigint) DESC) AS rank\n   FROM fight_members fm\n     JOIN fights f ON f.id = fm.fight_id\n     JOIN profiles p ON p.id = fm.user_id\n     LEFT JOIN daily_totals dt ON dt.user_id = fm.user_id AND dt.day >= (f.starts_at AT TIME ZONE f.time_zone)::date AND dt.day <= (f.ends_at AT TIME ZONE f.time_zone)::date\n  GROUP BY fm.fight_id, fm.user_id, p.username;",
    },
    {
        schema: "public",
        name: "weekly_leaderboard",
        kind: "materialized view",
        columns: [
            { name: "week", type: "date", nullable: true },
            { name: "user_id", type: "uuid", nullable: true },
            { name: "steps", type: "bigint", nullable: true },
            { name: "place", type: "bigint", nullable: true },
        ],
        primaryKey: null,
        indexes: [{ name: "weekly_leaderboard_week_place_idx", columns: ["week", "place"], unique: true, method: "btree", definition: "CREATE UNIQUE INDEX weekly_leaderboard_week_place_idx ON public.weekly_leaderboard USING btree (week, place)", bytes: 81_920, scans: 9_412 }],
        checks: [],
        triggers: [],
        policies: [],
        rls: false,
        estimate: { local: 3_120, production: 58_211 },
        bytes: { local: 270_336, production: 4_997_120 },
        usedIn: ["web/app/api/v1/leaderboard/route.ts"],
        definition:
            "SELECT date_trunc('week'::text, day::timestamp with time zone)::date AS week,\n    user_id,\n    sum(steps) AS steps,\n    rank() OVER (PARTITION BY (date_trunc('week'::text, day::timestamp with time zone)) ORDER BY (sum(steps)) DESC) AS place\n   FROM daily_totals\n  GROUP BY (date_trunc('week'::text, day::timestamp with time zone)), user_id\nWITH DATA;",
    },
];

export const pgFunctions = [
    { schema: "public", name: "upsert_daily_total", args: "p_user_id uuid, p_day date, p_steps integer, p_distance_m numeric", returns: "void", language: "plpgsql", doc: "Adds an activity to the person's total for that civil day, or makes the row." },
    { schema: "public", name: "remove_activity_from_total", args: "user_id uuid, activity_id bigint", returns: "void", language: "plpgsql", doc: "Takes a deleted activity out of its day's total." },
    { schema: "public", name: "people_synced_per_day", args: "since timestamp with time zone, time_zone text", returns: "TABLE(day date, count bigint)", language: "sql", doc: "How many people synced each day, for the admin charts." },
    { schema: "public", name: "fights_started_per_day", args: "since timestamp with time zone, time_zone text", returns: "TABLE(day date, count bigint)", language: "sql", doc: "How many fights started each day, for the admin charts." },
    { schema: "public", name: "is_fight_member", args: "fight uuid", returns: "boolean", language: "sql", doc: "True when the signed-in person is in the fight. Used by the RLS policies." },
    { schema: "public", name: "shares_a_fight", args: "other uuid", returns: "boolean", language: "sql", doc: "True when the signed-in person and the other one are in a fight together." },
    { schema: "public", name: "set_updated_at", args: "", returns: "trigger", language: "plpgsql", doc: "Sets updated_at to now() before an update." },
    { schema: "public", name: "sync_daily_total", args: "", returns: "trigger", language: "plpgsql", doc: "Calls upsert_daily_total or remove_activity_from_total when an activity comes or goes." },
];
export const pgSequences = [{ schema: "public", name: "invite_code_seq", last: 18_412, increment: 1 }];

/** The other schemas of a Supabase database. The system ones hide behind a toggle (12.2). */
export const pgOtherSchemas = [
    { name: "auth", tables: [["users", 240], ["sessions", 512], ["refresh_tokens", 3_204], ["identities", 410], ["mfa_factors", 12]] as [string, number][] },
    { name: "storage", tables: [["buckets", 2], ["objects", 3_118], ["migrations", 26]] as [string, number][] },
    { name: "realtime", tables: [["messages", 0], ["subscription", 6]] as [string, number][] },
    { name: "supabase_migrations", tables: [["schema_migrations", 31]] as [string, number][] },
    { name: "extensions", tables: [] as [string, number][] },
];
export const pgSystemSchemas = ["pg_catalog", "information_schema", "pg_toast"];
export const pgExtensions = ["pgcrypto", "uuid-ossp", "vector", "pg_stat_statements", "pg_graphql"];

/** The agent's diff has this migration, not applied to the Local database yet (12.4). */
export const pendingMigration = {
    file: "supabase/migrations/20261115083000_daily_totals_source.sql",
    table: "daily_totals",
    sql: "ALTER TABLE public.daily_totals\n    ADD COLUMN source text NOT NULL DEFAULT 'strava';\n\nCOMMENT ON COLUMN public.daily_totals.source IS 'strava, healthkit or manual';",
    branch: "bern/strava-tos",
};

/** The `CREATE TABLE` of a table, as `pg_dump` would write it (12.2, the SQL view). */
export function createStatement(table: PgTable): string {
    const name = `${table.schema}.${table.name}`;
    if (table.kind !== "table") return `CREATE ${table.kind === "view" ? "VIEW" : "MATERIALIZED VIEW"} ${name} AS\n ${table.definition ?? ""}`;
    const lines = table.columns.map((column) => `    ${column.name} ${column.type}${column.default ? ` DEFAULT ${column.default}` : ""}${column.nullable ? "" : " NOT NULL"}`);
    if (table.primaryKey) lines.push(`    CONSTRAINT ${table.name}_pkey PRIMARY KEY (${table.primaryKey.join(", ")})`);
    for (const column of table.columns) {
        if (!column.references) continue;
        const target = column.references.table.includes(".") ? column.references.table : `public.${column.references.table}`;
        lines.push(`    CONSTRAINT ${table.name}_${column.name}_fkey FOREIGN KEY (${column.name}) REFERENCES ${target}(${column.references.column})${column.references.onDelete ? ` ON DELETE ${column.references.onDelete.toUpperCase()}` : ""}`);
    }
    for (const check of table.checks) lines.push(`    CONSTRAINT ${check.name} CHECK (${check.expression})`);
    const parts = [`CREATE TABLE ${name} (\n${lines.join(",\n")}\n);`];
    for (const index of table.indexes) if (!index.name.endsWith("_pkey") && !index.name.endsWith("_key")) parts.push(`${index.definition};`);
    if (table.comment) parts.push(`COMMENT ON TABLE ${name} IS '${table.comment.replace(/'/g, "''")}';`);
    for (const column of table.columns) if (column.comment) parts.push(`COMMENT ON COLUMN ${name}.${column.name} IS '${column.comment.replace(/'/g, "''")}';`);
    for (const trigger of table.triggers) parts.push(`CREATE TRIGGER ${trigger.name} ${trigger.timing} ${trigger.events.join(" OR ")} ON ${name} FOR EACH ROW EXECUTE FUNCTION ${trigger.function};`);
    if (table.rls) parts.push(`ALTER TABLE ${name} ENABLE ROW LEVEL SECURITY;`);
    for (const policy of table.policies)
        parts.push(`CREATE POLICY "${policy.name}" ON ${name} FOR ${policy.command} TO ${policy.roles.join(", ")}${policy.using ? ` USING ${policy.using}` : ""}${policy.check ? ` WITH CHECK ${policy.check}` : ""};`);
    return parts.join("\n\n");
}

/** Foreign keys that point into a table, for the structure view and the row panel ("12 fights"). */
export function foreignKeysIn(tableName: string): { table: string; column: string }[] {
    return pgTables.flatMap((table) => table.columns.filter((column) => column.references?.table === tableName).map((column) => ({ table: table.name, column: column.name })));
}

/** A real 72x48 PNG, stored inline in group_images.thumbnail by the old iOS app (16.4). */
export const inlineThumbnail = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAEgAAAAwCAIAAAA9/qu8AAABzElEQVR42u3S+0dDYRzH8c8f1F+Q/oL+gtTSRRdddNFFbbWttqWLLrqoprVaUyKRSCQSiUQiI5FIZJboH6gfDsdxdnb2fJ/zPDunx3j92Pl8n/eEn/1aJeE7XackfO35lIRsql5J+NxtUBI+ko1Kwvt2k5LwlmhWEl63WpSEl3irkvC82aYkZDbalYSn9Q7v+M3s5OObwuNap0dYVmk41vCw2uUFNlUa6iDuV7pdV7RKQ9rE3XKP6xjDSJu4Xep1HWMYaRM3i32uYwwjbeJ6od91jGGkTVzND7iOMYy0icu5QdcxhpE2cTE75AVFq6iDOJ8Z9gibKo41nE2PeIdlFd8UTqdGS6zaV2ND1BWcxPylYd9j4vwcjqMB2UhJRk6O4igyLhV3lY7vLg4ngpI4TzKiXsdBOCSD2CoN6QHQvkmHwqLISDJifAaM36SCkw7JrmJ/J0zfJMci+SoqqwrR/0bs020u2j9VB8vdRCCqsTlgeUxqkuVF/akmcH5DYB73ubg/ZgIhSc7bSFdyuaxJ/iAEVnHnsQcUUiTMeRK1jRRAugjhSYWOsf/8Qi5CeExpAoqC7ACpr+cP88jPLyzsHwWI/1csh5XDymEs/gATF1vIww8omQAAAABJRU5ErkJggg==";

// The notes athletes write on their activities: in strava_activities.note, and the points of activity_notes ------------

export type NoteGroup = { id: string; name: string; sport: SportType; center: [number, number]; spread: [number, number]; tilt: number; share: number; distance: [number, number]; templates: string[][] };

/** The groups of the vector map (12.8.4), with how their notes are written. Each note picks one piece of each list. */
export const noteGroups: NoteGroup[] = [
    {
        id: "long-runs",
        name: "Long runs",
        sport: "Run",
        center: [-0.42, 0.18],
        spread: [0.16, 0.1],
        tilt: 0.5,
        share: 0.19,
        distance: [16, 34],
        templates: [
            ["Long run along the Seine,", "Sunday long run with the club,", "Easy long run out to the Bois de Vincennes,", "Long run on the canal towpath,", "Big loop through the parks,", "Slow long run with Camille,"],
            ["held 5:20 per km until the last 3 km.", "legs heavy after 18 km but finished strong.", "negative split, last 5 km at marathon pace.", "fueled every 40 minutes this time.", "drizzle the whole way, nobody else out.", "kept the heart rate in zone 2 almost all of it."],
            ["", " Need better socks.", " Feels like the marathon block is working.", " Coffee at the end was earned.", " Right calf tight at the end."],
        ],
    },
    {
        id: "intervals",
        name: "Intervals and track",
        sport: "Run",
        center: [-0.08, 0.52],
        spread: [0.1, 0.08],
        tilt: -0.3,
        share: 0.13,
        distance: [7, 14],
        templates: [
            ["6 x 800 m on the track,", "10 x 400 m at the stadium,", "Tempo run, 3 x 2 km,", "Hill repeats on Montmartre,", "Fartlek in the park,", "5 x 1 km at 10 km pace,"],
            ["90 s jog between.", "200 m floats between.", "all under 4:00 per km.", "in the wind, splits all over the place.", "kept good form to the end.", "felt smooth until the last one."],
            [" Last two were hard.", " Felt fast today.", " Coach says hold back next week.", "", " Lungs burning, in a good way."],
        ],
    },
    {
        id: "recovery-rides",
        name: "Recovery rides",
        sport: "Ride",
        center: [0.46, 0.34],
        spread: [0.14, 0.11],
        tilt: 0.2,
        share: 0.15,
        distance: [15, 55],
        templates: [
            ["Easy spin on the canal,", "Recovery ride to Saint-Germain,", "Coffee ride with the club,", "Short ride after work,", "Gentle loop on the gravel bike,"],
            ["heart rate under 130 the whole way.", "big gear, low cadence, no hurry.", "flat and calm, legs coming back.", "stopped twice for photos.", "tailwind home for once."],
            ["", " Exactly what the legs needed.", " Bike needs a new chain.", " Sun came out at the end."],
        ],
    },
    {
        id: "strength",
        name: "Strength sessions",
        sport: "WeightTraining",
        center: [0.18, -0.46],
        spread: [0.1, 0.08],
        tilt: 0.0,
        share: 0.12,
        distance: [0, 0],
        templates: [
            ["Leg day:", "Gym before work:", "Strength for runners:", "Core and hips:", "Upper body:"],
            ["squats 5x5 at 80 kg, lunges, calf raises.", "deadlifts, single-leg bridges, planks.", "kettlebell circuit, 4 rounds.", "step-ups and Copenhagen planks.", "pull-ups and push-ups, 5 sets each."],
            ["", " Physio's program, week 3.", " Glutes will hurt tomorrow.", " New PR on the squat."],
        ],
    },
    {
        id: "swims",
        name: "Swims",
        sport: "Swim",
        center: [0.62, -0.18],
        spread: [0.08, 0.1],
        tilt: 0.6,
        share: 0.08,
        distance: [1, 4],
        templates: [
            ["Pool session, 2 km,", "Open water swim at the lake,", "Technique session,", "Masters swim,", "Easy swim after the run,"],
            ["10 x 100 m at 1:45.", "water at 16 degrees.", "catch-up and fist drills, then 400 m easy.", "the lane was packed.", "breathing on both sides most of it."],
            ["", " Goggles fogged again.", " Shoulder fine today.", " Wetsuit season is over."],
        ],
    },
    {
        id: "race-days",
        name: "Race days",
        sport: "Run",
        center: [-0.62, -0.12],
        spread: [0.07, 0.06],
        tilt: 0.0,
        share: 0.05,
        distance: [5, 42.2],
        templates: [
            ["Paris half marathon,", "Race day at the 10 km de Paris Centre,", "Lyon urban trail,", "Marathon de Bordeaux,", "Parkrun at Bushy Park,"],
            ["new PR.", "went out too fast, held on.", "crowd was amazing at the finish.", "legs gave out in the last 3 km.", "third in my age group."],
            ["", " Medal on the fridge.", " Never again (until next year).", " Recovery week now."],
        ],
    },
    {
        id: "injury",
        name: "Injury notes",
        sport: "Run",
        center: [-0.38, -0.36],
        spread: [0.08, 0.07],
        tilt: -0.4,
        share: 0.04,
        distance: [2, 18],
        templates: [
            ["Knee pain after the long run,", "IT band tight again on the left side,", "Shin splints flaring up,", "Achilles sore in the morning,", "Pain on the outside of the knee after 12 km,", "Hip pain on the downhills,"],
            ["stopped at 14 km.", "walked the last kilometer.", "cut the run short.", "booked the physio for Tuesday.", "icing tonight.", "two rest days, then easy."],
            ["", " Probably too much too soon.", " New shoes might be the cause.", " Foam roller every evening this week."],
        ],
    },
    {
        id: "walks",
        name: "Walks and commutes",
        sport: "Walk",
        center: [0.08, 0.02],
        spread: [0.16, 0.12],
        tilt: 0.1,
        share: 0.16,
        distance: [2, 9],
        templates: [
            ["Walk to the office,", "Kids to school and back,", "Lunch walk around the block,", "Evening walk with the dog,", "Walked home from the station,", "Errands on foot,"],
            ["to catch up on steps for the fight.", "11,200 steps by noon.", "rain, but the standings wait for nobody.", "took the long way past the river.", "a podcast and 7 km.", "slow, but it counts."],
            ["", " Back in first place.", " Bern is catching up.", " Stairs instead of the lift all day."],
        ],
    },
    {
        id: "hikes",
        name: "Hikes",
        sport: "Hike",
        center: [-0.12, -0.7],
        spread: [0.09, 0.06],
        tilt: 0.3,
        share: 0.05,
        distance: [6, 24],
        templates: [
            ["Hike in the Calanques,", "Mont Salève from Geneva,", "Forest of Fontainebleau,", "Day hike above Annecy,", "Sintra loop,"],
            ["900 m of climbing.", "fog on top, sun below.", "bouldering stops on the way.", "lake views the whole descent.", "lost the trail twice."],
            ["", " Sandwich at the summit.", " Knees not happy on the way down.", " Back next month."],
        ],
    },
];

const noteGroupWeights = noteGroups.map((group) => group.share);

/** One activity note, by index: the same index always gives the same note. */
export function activityNote(index: number): { group: NoteGroup; text: string; sport: SportType; distanceKm: number; date: string; athleteIndex: number } {
    const random = seeded(index * 2654435761 + 17);
    const group = weighted(random, noteGroups, noteGroupWeights);
    const text = group.templates.map((slot) => pick(random, slot)).join(" ").replace(/\s+/g, " ").trim();
    const distanceKm = group.distance[1] === 0 ? 0 : Math.round(between(random, group.distance[0], group.distance[1]) * 10) / 10;
    const sport: SportType = group.id === "recovery-rides" && random() < 0.2 ? "VirtualRide" : group.id === "long-runs" && random() < 0.15 ? "TrailRun" : group.sport;
    const date = NOW - Math.floor(Math.pow(random(), 1.6) * 720 * DAY) - int(random, 0, 86_399) * 1000;
    return { group, text, sport, distanceKm, date: iso(date), athleteIndex: int(random, 0, 239) };
}

// Postgres: the rows ----------------------------------------------------------------------------------------------

const preferences = (random: () => number) => ({
    units: random() < 0.85 ? "metric" : "imperial",
    notifications: { dailySummary: random() < 0.6, fightEnds: true, overtaken: random() < 0.8 },
    weekStartsOn: random() < 0.9 ? "monday" : "sunday",
    ...(random() < 0.2 ? { beta: ["group-images", "healthkit-sync"] } : {}),
});

function profileRow(person: Person, random: () => number): Row {
    return {
        id: person.id,
        username: person.username,
        display_name: random() < 0.94 ? person.displayName : null,
        avatar_url: person.avatarKey,
        bio: person.bio,
        city: person.city.name,
        time_zone: person.city.timeZone,
        club: person.club,
        strava_connected: person.stravaAthleteId !== null,
        preferences: preferences(random),
        created_at: person.createdAt,
        updated_at: iso(Math.min(NOW, Date.parse(person.createdAt) + int(random, 0, 300) * DAY)),
    };
}

function fightRow(fight: Fight, random: () => number): Row {
    return {
        id: fight.id,
        name: fight.name,
        status: fight.status,
        metric: fight.metric,
        goal: fight.goal,
        sport: fight.sport,
        time_zone: fight.timeZone,
        starts_at: fight.startsAt,
        ends_at: fight.endsAt,
        loser_action: fight.loserAction,
        settings: { visibility: random() < 0.8 ? "members" : "link", reminders: random() < 0.7 ? ["20:00"] : [], allowLateSync: random() < 0.5, maxMembers: fight.memberIds.length > 14 ? null : 50 },
        created_by: fight.createdBy,
        created_at: fight.createdAt,
    };
}

const memberRows: Row[] = (() => {
    const random = seeded(23);
    return fights.flatMap((fight) =>
        fight.memberIds.map((userId) => ({
            fight_id: fight.id,
            user_id: userId,
            role: userId === fight.createdBy ? "owner" : random() < 0.08 ? "admin" : "member",
            joined_at: iso(Date.parse(fight.createdAt) + int(random, 0, 72) * 3_600_000),
            last_sync_day: fight.status === "draft" ? null : random() < 0.06 ? null : dayKey(Math.min(NOW, Date.parse(fight.endsAt)) - int(random, 0, 2) * DAY),
        })),
    );
})();

function activityRow(index: number): Row {
    const note = activityNote(index);
    const random = seeded(index * 977 + 5);
    const person = people[note.athleteIndex];
    const athleteId = person.stravaAthleteId ?? 4_100_000 + note.athleteIndex * 37;
    const meters = Math.round(note.distanceKm * 1000 * 10) / 10;
    const pace = note.group.sport === "Ride" ? 95 : note.group.sport === "Swim" ? 110 * 10 : note.group.sport === "Walk" ? 720 : 330;
    const moving = note.distanceKm === 0 ? int(random, 1_800, 4_200) : Math.round(note.distanceKm * pace * between(random, 0.85, 1.2));
    const names: Record<string, string[]> = { Run: ["Morning Run", "Lunch Run", "Evening Run", "Night Run"], Ride: ["Morning Ride", "Afternoon Ride", "Evening Ride"], Swim: ["Morning Swim", "Pool Swim"], Walk: ["Morning Walk", "Afternoon Walk", "Evening Walk"], WeightTraining: ["Weight Training"], Hike: ["Afternoon Hike", "Morning Hike"] };
    const name = random() < 0.3 ? note.text.split(/[,:.]/)[0] : pick(random, names[note.group.sport] ?? ["Activity"]);
    const vector = Array.from({ length: 4 }, () => Math.round(normal(random) * 400) / 10000);
    return {
        id: 12_400_000_000 + index * 7 + int(random, 0, 6),
        athlete_id: athleteId,
        user_id: person.id,
        sport_type: note.sport,
        name,
        start_date: note.date,
        distance_m: meters,
        moving_time_s: moving,
        steps: note.group.sport === "Run" || note.group.sport === "Walk" || note.group.sport === "Hike" ? Math.round(meters * between(random, 1.25, 1.45)) : null,
        note: random() < 0.04 ? null : note.text,
        embedding: random() < 0.03 ? null : `[${vector.join(",")},…]`,
        raw: random() < 0.55 ? null : { resource_state: 2, type: note.sport, average_heartrate: Math.round(between(random, 118, 172)), max_heartrate: Math.round(between(random, 160, 194)), elev_high: Math.round(between(random, 30, 420)), kudos_count: int(random, 0, 41), map: { summary_polyline: "u{~vFvyys@fS]PeA~@oCjBkDdCiC" } },
    };
}

function dailyTotalRow(index: number): Row {
    const random = seeded(index * 131 + 3);
    const person = people[index % people.length];
    const day = NOW - (NOW % DAY) - Math.floor(index / people.length) * DAY;
    const weekend = [0, 6].includes(new Date(day).getUTCDay());
    return {
        user_id: person.id,
        day: dayKey(day),
        steps: Math.round(between(random, 2_400, weekend ? 21_000 : 15_500)),
        distance_m: Math.round(between(random, 1_500, 16_000) * 10) / 10,
        activities: int(random, 0, 3),
        updated_at: iso(day + int(random, 18, 23) * 3_600_000),
    };
}

function webhookRow(index: number): Row {
    const random = seeded(index * 389 + 9);
    const aspect = weighted(random, ["create", "update", "delete"] as const, [77, 19, 4]);
    const objectType = random() < 0.96 ? "activity" : "athlete";
    const received = NOW - index * 61_000 - int(random, 0, 50_000);
    const owner = pick(random, people).stravaAthleteId ?? 41_822_311;
    const objectId = objectType === "athlete" ? owner : 12_400_000_000 + int(random, 0, 337_000) * 7;
    const payload: Row[string] = {
        aspect_type: aspect,
        event_time: Math.floor(received / 1000) - int(random, 0, 4),
        object_id: objectId,
        object_type: objectType,
        owner_id: owner,
        subscription_id: 284_105,
        updates: aspect === "update" ? (objectType === "athlete" ? { authorized: "false" } : pick(random, [{ title: "Morning Run with Léa" }, { type: "Ride" }, { private: "true" }])) : {},
    };
    return { received_at: iso(received), aspect_type: aspect, object_type: objectType, object_id: objectId, owner_id: owner, payload, processed: index > 3 || random() < 0.5 };
}

function groupImageRow(index: number): Row {
    const fight = fights[index];
    const random = seeded(index * 53 + 1);
    const base = `group-images/${fight.id}`;
    return {
        group_id: fight.id,
        original_path: `${base}/original.jpg`,
        sizes: { thumb: `${base}/thumb-160.webp`, card: `${base}/card-640.webp`, cover: `${base}/cover-1600.webp` },
        thumbnail: index % 3 === 0 ? inlineThumbnail : null,
        uploaded_by: random() < 0.9 ? fight.createdBy : null,
        created_at: iso(Date.parse(fight.createdAt) + int(random, 1, 40) * 3_600_000),
    };
}

/** Rows of a table, from `offset`, `limit` at a time (the grid asks 200 at a time). Production has more rows of the same kind. */
export function pgRows(tableName: string, offset = 0, limit = 200, connection: "local" | "production" = "local"): { rows: Row[]; total: number } {
    const table = pgTables.find((item) => item.name === tableName);
    if (!table) return { rows: [], total: 0 };
    const total = table.estimate[connection];
    const range = Array.from({ length: Math.max(0, Math.min(limit, total - offset)) }, (_, i) => offset + i);
    const random = seeded(hash(tableName) + offset);
    const shift = connection === "production" ? 100_000 : 0;
    switch (tableName) {
        case "profiles":
            return { rows: range.map((i) => profileRow(i < people.length ? people[i] : fighters()[i % fighters().length], random)), total };
        case "fights":
            return { rows: range.map((i) => fightRow(fights[i % fights.length], random)), total };
        case "fight_members":
            return { rows: range.map((i) => memberRows[i % memberRows.length]), total };
        case "strava_athletes": {
            const linked = people.filter((person) => person.stravaAthleteId !== null);
            return {
                rows: range.map((i) => {
                    const person = linked[i % linked.length];
                    const connected = Date.parse(person.createdAt) + int(random, 0, 40) * DAY;
                    return {
                        athlete_id: person.stravaAthleteId,
                        user_id: person.id,
                        scope: random() < 0.92 ? "read,activity:read_all" : "read,activity:read",
                        token_expires_at: iso(NOW + int(random, -3, 6) * 3_600_000),
                        connected_at: iso(connected),
                        deauthorized_at: random() < 0.05 ? iso(connected + int(random, 20, 200) * DAY) : null,
                        summary: { firstname: person.displayName.split(" ")[0], city: person.city.name, premium: random() < 0.3, follower_count: int(random, 0, 840) },
                    };
                }),
                total,
            };
        }
        case "strava_activities":
            return { rows: range.map((i) => activityRow(i + shift)), total };
        case "daily_totals":
            return { rows: range.map((i) => dailyTotalRow(i + shift)), total };
        case "group_images":
            return { rows: range.map((i) => groupImageRow(i % fights.length)), total };
        case "webhook_events_log":
            return { rows: range.map((i) => webhookRow(i + shift)), total };
        case "weekly_leaderboard":
            return {
                rows: range.map((i) => {
                    const week = NOW - (NOW % DAY) - (new Date(NOW).getUTCDay() + 6) % 7 * DAY - Math.floor(i / 52) * 7 * DAY;
                    return { week: dayKey(week), user_id: people[(i * 7) % people.length].id, steps: 140_000 - (i % 52) * 1_900 - int(seeded(i), 0, 900), place: (i % 52) + 1 };
                }),
                total,
            };
        case "fight_standings":
            return {
                rows: range.map((i) => {
                    const member = memberRows[i % memberRows.length];
                    const steps = int(seeded(i + 4), 18_000, 180_000);
                    return { fight_id: member.fight_id, user_id: member.user_id, username: personById.get(String(member.user_id))?.username ?? null, steps, rank: (i % 7) + 1 };
                }),
                total,
            };
        default:
            return { rows: [], total };
    }
}

/** What Postgres keeps about each column's values (pg_stats): the values that come most, and how often (12.7, point 3). */
export const pgCommonValues: Record<string, { value: string; share: number }[]> = {
    "fights.status": [
        { value: "active", share: 0.41 },
        { value: "finished", share: 0.47 },
        { value: "cancelled", share: 0.07 },
        { value: "draft", share: 0.05 },
    ],
    "fights.metric": [
        { value: "steps", share: 0.71 },
        { value: "distance", share: 0.21 },
        { value: "active_minutes", share: 0.08 },
    ],
    "fights.time_zone": [
        { value: "Europe/Paris", share: 0.68 },
        { value: "Europe/London", share: 0.11 },
        { value: "America/New_York", share: 0.09 },
        { value: "Asia/Ho_Chi_Minh", share: 0.04 },
    ],
    "fight_members.role": [
        { value: "member", share: 0.84 },
        { value: "owner", share: 0.11 },
        { value: "admin", share: 0.05 },
    ],
    "strava_activities.sport_type": [
        { value: "Run", share: 0.38 },
        { value: "Walk", share: 0.17 },
        { value: "Ride", share: 0.15 },
        { value: "WeightTraining", share: 0.12 },
        { value: "Swim", share: 0.08 },
        { value: "Hike", share: 0.05 },
    ],
    "profiles.city": [
        { value: "Paris", share: 0.33 },
        { value: "Lyon", share: 0.09 },
        { value: "Marseille", share: 0.06 },
        { value: "London", share: 0.05 },
    ],
    "profiles.time_zone": [
        { value: "Europe/Paris", share: 0.73 },
        { value: "Europe/London", share: 0.05 },
    ],
    "webhook_events_log.aspect_type": [
        { value: "create", share: 0.78 },
        { value: "update", share: 0.18 },
        { value: "delete", share: 0.04 },
    ],
};

// Completion: what the owner really uses (12.7, point 4) ------------------------------------------------------------

/** How the owner's past queries used each name on this project. `uses` is the weight after halving every 14 days. */
export const learnedUse = {
    /** What the owner picked last for the same letters. */
    lastPick: { f: "fights", fi: "fight_members", fm: "fight_members", p: "profiles", d: "daily_totals", st: "status", s: "steps", u: "user_id", co: "count", da: "date_trunc", "'a": "'active'" } as Record<string, string>,
    tables: { fights: { uses: 41.2, last: "yesterday" }, fight_members: { uses: 33.8, last: "yesterday" }, profiles: { uses: 28.1, last: "2 days ago" }, daily_totals: { uses: 19.4, last: "today" }, strava_activities: { uses: 11.9, last: "today" }, group_images: { uses: 2.6, last: "3 weeks ago" }, strava_athletes: { uses: 1.4, last: "a month ago" }, webhook_events_log: { uses: 0.3, last: "in August" } } as Record<string, { uses: number; last: string }>,
    columns: { "fights.status": 22.4, "fights.ends_at": 14.1, "fights.name": 12.9, "fight_members.user_id": 18.2, "fight_members.fight_id": 17.6, "profiles.username": 15.3, "daily_totals.steps": 16.8, "daily_totals.day": 15.1, "strava_activities.start_date": 8.2, "strava_activities.sport_type": 6.4, "fights.created_at": 4.4 } as Record<string, number>,
    functions: { count: 30.1, date_trunc: 12.6, sum: 11.2, now: 9.8, coalesce: 6.1, jsonb_build_object: 1.2 } as Record<string, number>,
    values: { "fights.status": { active: 9, finished: 3 } } as Record<string, Record<string, number>>,
    /** Reads per table since the server started (pg_stat_user_tables): busy tables come before forgotten ones. */
    appReads: { fight_members: 3_418_872, daily_totals: 6_120_447, profiles: 2_481_204, fights: 904_112, strava_activities: 4_022_918, strava_athletes: 1_288_310, group_images: 88_441, webhook_events_log: 211 } as Record<string, number>,
};

export type HistoryEntry = { sql: string; ranAt: string; ms: number; rows: number | null; by: "owner" | "agent"; error?: string };
/** The console history of the Local connection, newest first. */
export const consoleHistory: HistoryEntry[] = [
    { sql: "SELECT f.name, count(*) AS members\nFROM fights f\nJOIN fight_members fm ON fm.fight_id = f.id\nWHERE f.status = 'active'\nGROUP BY f.name\nORDER BY members DESC;", ranAt: "Today 18:31", ms: 14, rows: 26, by: "owner" },
    { sql: "SELECT day, sum(steps) FROM daily_totals WHERE day >= now() - interval '14 days' GROUP BY day ORDER BY day;", ranAt: "Today 18:12", ms: 38, rows: 15, by: "owner" },
    { sql: "SELECT count(*) FROM strava_activities WHERE note IS NULL;", ranAt: "Today 17:58", ms: 211, rows: 1, by: "agent" },
    { sql: "SELECT * FROM fight_members WHERE last_sync_day IS NULL;", ranAt: "Today 16:40", ms: 6, rows: 31, by: "owner" },
    { sql: "SELECT id, name, ends_at FROM fights WHERE status = 'active' AND ends_at < now();", ranAt: "Yesterday 22:14", ms: 4, rows: 3, by: "owner" },
    { sql: "SELECT username, sum(steps) FROM daily_totals dt JOIN profiles p ON p.id = dt.user_id GROUP BY username ORDER BY 2 DESC LIMIT 10;", ranAt: "Yesterday 21:03", ms: 52, rows: 10, by: "owner" },
    { sql: "SELECT * FROM fight_member WHERE user_id = 'f3a1…';", ranAt: "Yesterday 21:01", ms: 2, rows: null, by: "owner", error: 'relation "fight_member" does not exist' },
    { sql: "EXPLAIN ANALYZE SELECT * FROM fight_standings WHERE fight_id = '4c1e9b2a-7d10-4f3b-9a55-0e2d1f6c8b77';", ranAt: "Friday 15:40", ms: 41, rows: 18, by: "agent" },
    { sql: "SELECT date_trunc('week', created_at) AS week, count(*) FROM fights GROUP BY 1 ORDER BY 1;", ranAt: "Thursday 10:22", ms: 9, rows: 21, by: "owner" },
];

/** The plan Postgres gives for the standings query, for EXPLAIN drawn as a plan (12.2 console). */
export const explainPlan = {
    sql: "SELECT f.name, count(*) AS members\nFROM fights f\nJOIN fight_members fm ON fm.fight_id = f.id\nWHERE f.status = 'active'\nGROUP BY f.name\nORDER BY members DESC;",
    totalMs: 1.94,
    planningMs: 0.31,
    nodes: [
        { id: 1, parent: null, op: "Sort", detail: "Sort key: (count(*)) DESC", rows: 26, estimate: 26, ms: 1.94, loops: 1 },
        { id: 2, parent: 1, op: "HashAggregate", detail: "Group key: f.name", rows: 26, estimate: 26, ms: 1.88, loops: 1 },
        { id: 3, parent: 2, op: "Hash Join", detail: "Hash cond: (fm.fight_id = f.id)", rows: 247, estimate: 251, ms: 1.61, loops: 1 },
        { id: 4, parent: 3, op: "Seq Scan", detail: "on fight_members fm", rows: 612, estimate: 612, ms: 0.42, loops: 1 },
        { id: 5, parent: 3, op: "Hash", detail: "Buckets: 1024", rows: 26, estimate: 27, ms: 0.09, loops: 1 },
        { id: 6, parent: 5, op: "Index Scan", detail: "using fights_status_ends_at_idx on fights f, Index cond: (status = 'active'::fight_status)", rows: 26, estimate: 27, ms: 0.07, loops: 1 },
    ],
};

// SQL dialects (12.7, point 2): one word list per dialect, never one list for all ----------------------------------

export type SqlFunction = { name: string; args: string; returns: string; doc: string };
export type Dialect = {
    id: "postgres" | "mysql" | "sqlite" | "sqlserver" | "bigquery" | "snowflake" | "clickhouse" | "duckdb";
    name: string;
    /** How a name with odd letters is quoted. */
    quote: [string, string];
    /** How the FitFight tables are named here. */
    tableName: (table: string) => string;
    starts: string[];
    keywords: string[];
    types: string[];
    functions: SqlFunction[];
    /** What only this dialect has, each with a line that says what it does. */
    extras: { text: string; doc: string }[];
    /** A query that shows the dialect at its most itself. */
    sample: string;
};

export const dialects: Dialect[] = [
    {
        id: "postgres",
        name: "PostgreSQL",
        quote: ['"', '"'],
        tableName: (table) => table,
        starts: ["SELECT", "WITH", "UPDATE", "INSERT INTO", "DELETE FROM", "EXPLAIN ANALYZE"],
        keywords: ["FROM", "WHERE", "JOIN", "LEFT JOIN", "ON", "GROUP BY", "ORDER BY", "LIMIT", "OFFSET", "HAVING", "RETURNING", "ILIKE", "ON CONFLICT", "DISTINCT ON", "LATERAL", "FILTER", "INTERVAL"],
        types: ["uuid", "text", "integer", "bigint", "numeric", "boolean", "date", "timestamptz", "jsonb", "vector"],
        functions: [
            { name: "count", args: "expression", returns: "bigint", doc: "The number of rows, or of non-null values." },
            { name: "sum", args: "expression", returns: "numeric", doc: "The sum of the values." },
            { name: "avg", args: "expression", returns: "numeric", doc: "The average of the values." },
            { name: "coalesce", args: "value, ...", returns: "same as the values", doc: "The first argument that is not null." },
            { name: "now", args: "", returns: "timestamptz", doc: "The start time of the current transaction." },
            { name: "date_trunc", args: "field text, source timestamptz, time_zone text", returns: "timestamptz", doc: "Truncates a time to the field: 'day', 'week', 'month'." },
            { name: "to_char", args: "value timestamptz, format text", returns: "text", doc: "Formats a time or a number as text." },
            { name: "jsonb_build_object", args: "VARIADIC \"any\"", returns: "jsonb", doc: "Builds a JSON object from keys and values." },
            { name: "jsonb_agg", args: "expression", returns: "jsonb", doc: "Collects the values into a JSON array." },
            { name: "string_agg", args: "value text, delimiter text", returns: "text", doc: "Joins the values with the delimiter." },
            { name: "generate_series", args: "start timestamptz, stop timestamptz, step interval", returns: "SETOF timestamptz", doc: "A row for each step from start to stop." },
            { name: "gen_random_uuid", args: "", returns: "uuid", doc: "A random version 4 UUID." },
            { name: "upsert_daily_total", args: "p_user_id uuid, p_day date, p_steps integer, p_distance_m numeric", returns: "void", doc: "This project's: adds an activity to its day's total." },
        ],
        extras: [
            { text: "::date", doc: "A cast" },
            { text: "->>", doc: "A JSON field, as text" },
            { text: "RETURNING *", doc: "The rows a write changed" },
            { text: "ON CONFLICT (user_id, day) DO UPDATE", doc: "An upsert on the primary key" },
        ],
        sample: "SELECT f.name, count(*) FILTER (WHERE fm.role = 'admin') AS admins\nFROM fights f\nJOIN fight_members fm ON fm.fight_id = f.id\nWHERE f.settings->>'visibility' = 'link'\nGROUP BY f.name;",
    },
    {
        id: "mysql",
        name: "MySQL",
        quote: ["`", "`"],
        tableName: (table) => table,
        starts: ["SELECT", "WITH", "UPDATE", "INSERT INTO", "DELETE FROM", "SHOW"],
        keywords: ["FROM", "WHERE", "JOIN", "LEFT JOIN", "ON", "GROUP BY", "ORDER BY", "LIMIT", "HAVING", "ON DUPLICATE KEY UPDATE", "STRAIGHT_JOIN", "USE INDEX", "REGEXP"],
        types: ["CHAR(36)", "VARCHAR(255)", "INT", "BIGINT", "DECIMAL(9,1)", "TINYINT(1)", "DATE", "DATETIME", "JSON"],
        functions: [
            { name: "COUNT", args: "expr", returns: "BIGINT", doc: "The number of rows, or of non-null values." },
            { name: "IFNULL", args: "expr1, expr2", returns: "same as the arguments", doc: "expr2 when expr1 is null." },
            { name: "DATE_FORMAT", args: "date, format", returns: "VARCHAR", doc: "Formats a date: '%Y-%m-%d'." },
            { name: "JSON_EXTRACT", args: "json_doc, path, ...", returns: "JSON", doc: "A value at a path: '$.visibility'." },
            { name: "GROUP_CONCAT", args: "expr ORDER BY ... SEPARATOR str", returns: "TEXT", doc: "Joins the values of a group." },
            { name: "NOW", args: "", returns: "DATETIME", doc: "The current date and time." },
        ],
        extras: [
            { text: "LIMIT 200, 50", doc: "Offset first, then the count" },
            { text: "ON DUPLICATE KEY UPDATE steps = VALUES(steps)", doc: "An upsert" },
            { text: "`fight_members`", doc: "Backticks quote a name" },
        ],
        sample: "SELECT `name`, COUNT(*) AS `members`\nFROM `fights` f\nJOIN `fight_members` fm ON fm.`fight_id` = f.`id`\nGROUP BY `name`\nLIMIT 0, 20;",
    },
    {
        id: "sqlite",
        name: "SQLite",
        quote: ['"', '"'],
        tableName: (table) => table,
        starts: ["SELECT", "WITH", "UPDATE", "INSERT INTO", "DELETE FROM", "PRAGMA"],
        keywords: ["FROM", "WHERE", "JOIN", "LEFT JOIN", "ON", "GROUP BY", "ORDER BY", "LIMIT", "OFFSET", "GLOB", "INSERT OR REPLACE", "WITHOUT ROWID"],
        types: ["INTEGER", "TEXT", "REAL", "BLOB", "NUMERIC"],
        functions: [
            { name: "count", args: "X", returns: "INTEGER", doc: "The number of rows, or of non-null values." },
            { name: "ifnull", args: "X, Y", returns: "any", doc: "Y when X is null." },
            { name: "strftime", args: "format, time-value, modifier, ...", returns: "TEXT", doc: "Formats a time: '%Y-%m-%d'." },
            { name: "datetime", args: "time-value, modifier, ...", returns: "TEXT", doc: "A time as 'YYYY-MM-DD HH:MM:SS'." },
            { name: "json_extract", args: "X, P1, ...", returns: "any", doc: "A value at a JSON path." },
            { name: "group_concat", args: "X, Y", returns: "TEXT", doc: "Joins the values, with Y between them." },
        ],
        extras: [
            { text: "PRAGMA table_info(fights)", doc: "The columns of a table" },
            { text: "PRAGMA foreign_keys = ON", doc: "Foreign keys are off by default" },
            { text: "date('now', '-14 days')", doc: "Dates are text, changed by modifiers" },
        ],
        sample: "SELECT name, count(*) AS members\nFROM fights f\nJOIN fight_members fm ON fm.fight_id = f.id\nWHERE f.ends_at > datetime('now')\nGROUP BY name;",
    },
    {
        id: "sqlserver",
        name: "SQL Server",
        quote: ["[", "]"],
        tableName: (table) => `dbo.${table}`,
        starts: ["SELECT", "WITH", "UPDATE", "INSERT INTO", "DELETE FROM", "MERGE"],
        keywords: ["TOP", "FROM", "WHERE", "JOIN", "LEFT JOIN", "ON", "GROUP BY", "ORDER BY", "OFFSET", "FETCH NEXT", "OUTPUT", "CROSS APPLY", "WITH (NOLOCK)"],
        types: ["UNIQUEIDENTIFIER", "NVARCHAR(MAX)", "INT", "BIGINT", "DECIMAL(9,1)", "BIT", "DATE", "DATETIMEOFFSET"],
        functions: [
            { name: "COUNT", args: "expression", returns: "int", doc: "The number of rows, or of non-null values." },
            { name: "ISNULL", args: "check_expression, replacement_value", returns: "same as the first", doc: "The replacement when the first is null." },
            { name: "DATEADD", args: "datepart, number, date", returns: "same as date", doc: "Adds a number of days, hours, minutes." },
            { name: "DATEDIFF", args: "datepart, startdate, enddate", returns: "int", doc: "The number of boundaries crossed." },
            { name: "FORMAT", args: "value, format, culture", returns: "nvarchar", doc: "Formats with a .NET format string." },
            { name: "STRING_AGG", args: "expression, separator", returns: "nvarchar", doc: "Joins the values of a group." },
            { name: "SYSDATETIMEOFFSET", args: "", returns: "datetimeoffset", doc: "The current time with its offset." },
        ],
        extras: [
            { text: "SELECT TOP (20)", doc: "The first rows, instead of LIMIT" },
            { text: "OUTPUT inserted.*", doc: "The rows a write changed" },
            { text: "[fight_members]", doc: "Brackets quote a name" },
        ],
        sample: "SELECT TOP (20) f.[name], COUNT(*) AS members\nFROM dbo.[fights] AS f\nJOIN dbo.[fight_members] AS fm ON fm.[fight_id] = f.[id]\nGROUP BY f.[name]\nORDER BY members DESC;",
    },
    {
        id: "bigquery",
        name: "BigQuery",
        quote: ["`", "`"],
        tableName: (table) => `\`fitfight-analytics.product.${table}\``,
        starts: ["SELECT", "WITH", "DECLARE", "CREATE TEMP TABLE", "MERGE"],
        keywords: ["FROM", "WHERE", "JOIN", "LEFT JOIN", "ON", "GROUP BY", "ORDER BY", "LIMIT", "QUALIFY", "UNNEST", "STRUCT", "ARRAY", "EXCEPT", "REPLACE", "WINDOW", "_PARTITIONDATE"],
        types: ["STRING", "INT64", "FLOAT64", "NUMERIC", "BOOL", "DATE", "TIMESTAMP", "STRUCT", "ARRAY", "JSON"],
        functions: [
            { name: "COUNT", args: "expression", returns: "INT64", doc: "The number of rows, or of non-null values." },
            { name: "COUNTIF", args: "expression", returns: "INT64", doc: "The number of rows where it is true." },
            { name: "APPROX_COUNT_DISTINCT", args: "expression", returns: "INT64", doc: "Distinct values, estimated, much cheaper." },
            { name: "DATE_TRUNC", args: "date_expression, date_part", returns: "DATE", doc: "Truncates a date: DAY, WEEK, MONTH." },
            { name: "TIMESTAMP_TRUNC", args: "timestamp_expression, date_time_part, time_zone", returns: "TIMESTAMP", doc: "Truncates a timestamp in a time zone." },
            { name: "SAFE_CAST", args: "expression AS typename", returns: "typename", doc: "A cast that gives NULL instead of an error." },
            { name: "SAFE_DIVIDE", args: "X, Y", returns: "FLOAT64", doc: "X / Y, or NULL when Y is zero." },
            { name: "DATE_SUB", args: "date_expression, INTERVAL int64 date_part", returns: "DATE", doc: "Subtracts days, weeks or months." },
        ],
        extras: [
            { text: "`fitfight-analytics.product.events`", doc: "Project, dataset and table, in backticks" },
            { text: "UNNEST(params) AS p", doc: "A repeated field as rows" },
            { text: "QUALIFY ROW_NUMBER() OVER (...) = 1", doc: "Filters on a window function" },
            { text: "WHERE DATE(event_timestamp) >= '2026-11-01'", doc: "Keeps only those partitions: cheaper" },
        ],
        sample: "SELECT event_name, COUNT(*) AS events\nFROM `fitfight-analytics.product.events`\nWHERE DATE(event_timestamp) BETWEEN '2026-11-01' AND '2026-11-15'\nGROUP BY event_name\nORDER BY events DESC;",
    },
    {
        id: "snowflake",
        name: "Snowflake",
        quote: ['"', '"'],
        tableName: (table) => `FITFIGHT.PRODUCT.${table.toUpperCase()}`,
        starts: ["SELECT", "WITH", "UPDATE", "INSERT INTO", "MERGE INTO", "SHOW"],
        keywords: ["FROM", "WHERE", "JOIN", "LEFT JOIN", "ON", "GROUP BY", "ORDER BY", "LIMIT", "QUALIFY", "LATERAL FLATTEN", "SAMPLE", "AT", "BEFORE"],
        types: ["VARCHAR", "NUMBER(38,0)", "FLOAT", "BOOLEAN", "DATE", "TIMESTAMP_TZ", "VARIANT", "OBJECT", "ARRAY"],
        functions: [
            { name: "COUNT", args: "expr", returns: "NUMBER", doc: "The number of rows, or of non-null values." },
            { name: "IFF", args: "condition, expr1, expr2", returns: "any", doc: "expr1 when the condition is true, else expr2." },
            { name: "DATEADD", args: "date_or_time_part, value, date_or_time_expr", returns: "same as the date", doc: "Adds days, hours or months." },
            { name: "FLATTEN", args: "INPUT => expr, PATH => str", returns: "TABLE", doc: "A VARIANT array as rows." },
            { name: "PARSE_JSON", args: "expr", returns: "VARIANT", doc: "Text to a VARIANT." },
            { name: "OBJECT_CONSTRUCT", args: "key1, value1, ...", returns: "OBJECT", doc: "Builds an object from keys and values." },
        ],
        extras: [
            { text: "payload:device:os::string", doc: "A path inside a VARIANT, then a cast" },
            { text: "QUALIFY ROW_NUMBER() OVER (...) = 1", doc: "Filters on a window function" },
            { text: "AT(OFFSET => -3600)", doc: "The table as it was an hour ago" },
        ],
        sample: "SELECT e.payload:device:os::string AS os, COUNT(*) AS events\nFROM FITFIGHT.PRODUCT.EVENTS e\nWHERE e.EVENT_DATE >= DATEADD(day, -14, CURRENT_DATE)\nGROUP BY os;",
    },
    {
        id: "clickhouse",
        name: "ClickHouse",
        quote: ["`", "`"],
        tableName: (table) => `product.${table}`,
        starts: ["SELECT", "WITH", "INSERT INTO", "SHOW", "OPTIMIZE TABLE"],
        keywords: ["FROM", "FINAL", "PREWHERE", "WHERE", "ARRAY JOIN", "GROUP BY", "ORDER BY", "LIMIT", "LIMIT BY", "SETTINGS", "SAMPLE", "WITH TOTALS"],
        types: ["UUID", "String", "LowCardinality(String)", "UInt32", "Int64", "Float64", "Date", "DateTime64(3)", "Array(String)", "Nullable(String)"],
        functions: [
            { name: "count", args: "", returns: "UInt64", doc: "The number of rows." },
            { name: "countIf", args: "cond", returns: "UInt64", doc: "The number of rows where it is true." },
            { name: "uniqExact", args: "x", returns: "UInt64", doc: "The exact number of distinct values." },
            { name: "toStartOfDay", args: "time, timezone", returns: "DateTime", doc: "Rounds down to the start of the day." },
            { name: "groupArray", args: "x", returns: "Array", doc: "Collects the values into an array." },
            { name: "arrayJoin", args: "arr", returns: "element", doc: "One row per element of the array." },
            { name: "quantile", args: "level)(expr", returns: "Float64", doc: "An approximate quantile: quantile(0.95)(x)." },
        ],
        extras: [
            { text: "FINAL", doc: "Merges rows of a ReplacingMergeTree before reading" },
            { text: "PREWHERE event_date >= today() - 14", doc: "Reads that column first, then the rest" },
            { text: "SETTINGS max_bytes_to_read = 10000000000", doc: "The cost cap, sent with the query" },
        ],
        sample: "SELECT event_name, count() AS events\nFROM product.events FINAL\nPREWHERE event_date >= today() - 14\nGROUP BY event_name\nORDER BY events DESC\nLIMIT 10;",
    },
    {
        id: "duckdb",
        name: "DuckDB",
        quote: ['"', '"'],
        tableName: (table) => table,
        starts: ["FROM", "SELECT", "WITH", "SUMMARIZE", "DESCRIBE", "PIVOT"],
        keywords: ["SELECT", "WHERE", "JOIN", "ON", "GROUP BY ALL", "ORDER BY ALL", "LIMIT", "EXCLUDE", "REPLACE", "QUALIFY", "USING SAMPLE", "ASOF JOIN"],
        types: ["UUID", "VARCHAR", "INTEGER", "BIGINT", "DOUBLE", "BOOLEAN", "DATE", "TIMESTAMPTZ", "STRUCT", "LIST", "MAP"],
        functions: [
            { name: "count", args: "arg", returns: "BIGINT", doc: "The number of rows, or of non-null values." },
            { name: "read_parquet", args: "path VARCHAR, hive_partitioning BOOLEAN", returns: "TABLE", doc: "Reads Parquet files, globs allowed." },
            { name: "read_csv", args: "path VARCHAR, header BOOLEAN", returns: "TABLE", doc: "Reads CSV files, with the types guessed." },
            { name: "date_trunc", args: "part VARCHAR, timestamp TIMESTAMPTZ", returns: "TIMESTAMPTZ", doc: "Truncates a time to the part." },
            { name: "list_aggregate", args: "list LIST, name VARCHAR", returns: "any", doc: "Runs an aggregate on a list." },
            { name: "strftime", args: "timestamp TIMESTAMPTZ, format VARCHAR", returns: "VARCHAR", doc: "Formats a time." },
        ],
        extras: [
            { text: "FROM 'exports/*.parquet'", doc: "A file is a table" },
            { text: "SELECT * EXCLUDE (raw, embedding)", doc: "Every column but these" },
            { text: "GROUP BY ALL", doc: "Groups by every column that is not an aggregate" },
        ],
        sample: "FROM 'exports/2026/11/daily-totals-*.parquet'\nSELECT * EXCLUDE (updated_at)\nWHERE steps > 20000\nORDER BY ALL;",
    },
];

// S3 and every S3-compatible store (12.5) --------------------------------------------------------------------------

export type StorageClass = "STANDARD" | "STANDARD_IA" | "GLACIER" | "DEEP_ARCHIVE";
export type S3Object = {
    key: string;
    size: number;
    modified: string;
    etag: string;
    type: string;
    storageClass: StorageClass;
    /** The owner's own `x-amz-meta-*` fields. */
    meta?: Record<string, string>;
    cacheControl?: string;
    tags?: Record<string, string>;
    /** A file the testing UI can really show, in `public/data-area/`. */
    preview?: string;
    /** The type does not match the extension: shown in orange (12.5). */
    wrongType?: boolean;
};
export type Bucket = {
    connection: string;
    name: string;
    region: string;
    versions: boolean;
    public: boolean;
    publicUrl?: string;
    created: string;
    /** For the bucket panel, when the store answers it. */
    cors: { origins: string[]; methods: string[]; headers: string[]; maxAge: number }[];
    lifecycle?: string;
    approxObjects: number;
    approxBytes: number;
};

export const buckets: Bucket[] = [
    {
        connection: "r2-media",
        name: "fitfight-media",
        region: "auto (Western Europe)",
        versions: false,
        public: true,
        publicUrl: "https://media.fitfight.app",
        created: "2025-03-02T09:14:00Z",
        cors: [{ origins: ["https://fitfight.app", "https://*.fitfight.app", "http://localhost:3000"], methods: ["GET", "PUT", "HEAD"], headers: ["content-type", "x-amz-meta-*"], maxAge: 3600 }],
        approxObjects: 16_524,
        approxBytes: 9_812_004_311,
    },
    {
        connection: "r2-media",
        name: "fitfight-uploads",
        region: "auto (Western Europe)",
        versions: false,
        public: false,
        created: "2025-06-18T16:40:00Z",
        cors: [{ origins: ["https://fitfight.app"], methods: ["PUT", "POST"], headers: ["*"], maxAge: 600 }],
        lifecycle: "Delete objects under incoming/ after 2 days",
        approxObjects: 318,
        approxBytes: 2_411_903_884,
    },
    {
        connection: "s3-exports",
        name: "fitfight-exports",
        region: "eu-west-3 (Paris)",
        versions: true,
        public: false,
        created: "2024-11-30T11:02:00Z",
        cors: [],
        lifecycle: "To Glacier after 180 days, Deep Archive after 2 years",
        approxObjects: 4_206,
        approxBytes: 188_302_118_912,
    },
];

/** The image files the testing UI ships, so a preview shows a real picture (in public/data-area/). */
export const previewAssets = {
    avatars: ["/data-area/avatar-1.jpg", "/data-area/avatar-2.jpg", "/data-area/avatar-3.jpg", "/data-area/avatar-4.jpg", "/data-area/avatar-5.jpg", "/data-area/avatar-6.jpg"],
    cover: "/data-area/group-cover.jpg",
    route: "/data-area/route-map.png",
    video: "/data-area/route-replay.webm",
    pdf: "/data-area/standings-report-2026-10.pdf",
};

const etag = (random: () => number) => Array.from({ length: 32 }, () => Math.floor(random() * 16).toString(16)).join("");

/** The flat key list of a bucket, made on demand and sorted by name, as S3 keeps it. */
const keyCache = new Map<string, S3Object[]>();
function bucketKeys(bucket: string): S3Object[] {
    const cached = keyCache.get(bucket);
    if (cached) return cached;
    const random = seeded(hash(bucket));
    const objects: S3Object[] = [];
    const add = (key: string, size: number, type: string, extra: Partial<S3Object> = {}) =>
        objects.push({ key, size, modified: iso(NOW - Math.floor(Math.pow(random(), 1.4) * 400 * DAY)), etag: etag(random), type, storageClass: "STANDARD", ...extra });
    if (bucket === "fitfight-media") {
        const owners = fighters();
        for (let i = 0; i < 2_412; i++) {
            const person = owners[i % owners.length];
            const key = person.avatarKey ?? `avatars/${uuid(random)}.png`;
            const jpg = key.endsWith(".jpg");
            add(key, int(random, 18_000, 142_000), jpg ? "image/jpeg" : "image/png", { cacheControl: "public, max-age=31536000, immutable", meta: { "uploaded-by": person.id, "original-name": jpg ? "IMG_4412.jpg" : "avatar.png" }, preview: previewAssets.avatars[i % previewAssets.avatars.length] });
        }
        // The wrong content type: uploaded by an old Android build with no type.
        const wrong = objects.find((object) => object.key === people[3].avatarKey) ?? objects[3];
        wrong.type = "application/octet-stream";
        wrong.wrongType = true;
        wrong.meta = { "uploaded-by": people[3].id, "original-name": "image" };
        for (const fight of fights) {
            const base = `group-images/${fight.id}`;
            add(`${base}/original.jpg`, int(random, 1_200_000, 6_400_000), "image/jpeg", { preview: previewAssets.cover, meta: { "uploaded-by": fight.createdBy } });
            add(`${base}/thumb-160.webp`, int(random, 6_000, 14_000), "image/webp", { preview: previewAssets.cover, cacheControl: "public, max-age=31536000, immutable" });
            add(`${base}/card-640.webp`, int(random, 40_000, 90_000), "image/webp", { preview: previewAssets.cover, cacheControl: "public, max-age=31536000, immutable" });
            add(`${base}/cover-1600.webp`, int(random, 180_000, 420_000), "image/webp", { preview: previewAssets.cover, cacheControl: "public, max-age=31536000, immutable" });
            if (random() < 0.2) add(`${base}/intro.mp4`, int(random, 8_000_000, 64_000_000), "video/mp4", { preview: previewAssets.video });
        }
        for (let i = 0; i < 12_408; i++) add(`tmp/resize-cache/${String(i).padStart(5, "0")}-${etag(random).slice(0, 8)}.webp`, int(random, 4_000, 90_000), "image/webp", { cacheControl: "no-store" });
        add("routes/12403318842.png", 284_112, "image/png", { preview: previewAssets.route });
        add(".well-known/apple-app-site-association", 412, "application/json");
        add("og/default.png", 88_204, "image/png", { preview: previewAssets.cover });
    } else if (bucket === "fitfight-uploads") {
        for (let i = 0; i < 300; i++) add(`incoming/${dayKey(NOW - int(random, 0, 1) * DAY)}/${uuid(random)}.heic`, int(random, 1_400_000, 4_800_000), "image/heic");
        add("season-recap/2026/recap-master.mov", 1_284_220_102, "video/quicktime");
        for (let i = 0; i < 17; i++) add(`support/${uuid(random)}.zip`, int(random, 200_000, 9_000_000), "application/zip");
    } else if (bucket === "fitfight-exports") {
        for (let day = 0; day < 60; day++) {
            const date = dayKey(NOW - day * DAY);
            const [y, m] = date.split("-");
            add(`exports/${y}/${m}/daily-totals-${date}.csv`, int(random, 1_800_000, 2_300_000), "text/csv", { meta: { "rows": String(int(random, 21_000, 24_000)), "made-by": "nightly-export" } });
            add(`exports/${y}/${m}/daily-totals-${date}.parquet`, int(random, 380_000, 520_000), "application/vnd.apache.parquet", { meta: { "made-by": "nightly-export" } });
        }
        add("exports/2026/10/standings-report-2026-10.pdf", 1_204_331, "application/pdf", { preview: previewAssets.pdf });
        add("exports/2026/10/standings-report-2026-10.json", 4_812_004, "application/json");
        for (let month = 1; month <= 12; month++) add(`exports/2025/${String(month).padStart(2, "0")}/activities-2025-${String(month).padStart(2, "0")}.parquet`, int(random, 4e8, 9e8), "application/vnd.apache.parquet", { storageClass: "GLACIER" });
        for (let week = 0; week < 40; week++) add(`backups/postgres/fitfight-${dayKey(NOW - (week + 1) * 7 * DAY)}.dump`, int(random, 3.2e9, 4.1e9), "application/octet-stream", { storageClass: week > 30 ? "DEEP_ARCHIVE" : week > 8 ? "GLACIER" : "STANDARD_IA" });
        add("README.txt", 1_402, "text/plain");
    }
    objects.sort((a, b) => (a.key < b.key ? -1 : 1));
    keyCache.set(bucket, objects);
    return objects;
}

/** The first key at or after `text`, by binary search on the sorted list. */
function lowerBound(all: S3Object[], text: string): number {
    let low = 0;
    let high = all.length;
    while (low < high) {
        const mid = (low + high) >> 1;
        if (all[mid].key < text) low = mid + 1;
        else high = mid;
    }
    return low;
}

/** One S3 listing request: the keys and "folders" of one level under the prefix, 1,000 at most, and a token for more (12.5). */
export function listObjects(bucket: string, prefix = "", token = 0, pageSize = 1000): { folders: string[]; objects: S3Object[]; next: number | null } {
    const all = bucketKeys(bucket);
    const folders: string[] = [];
    const objects: S3Object[] = [];
    let index = token || lowerBound(all, prefix);
    while (index < all.length && folders.length + objects.length < pageSize && all[index].key.startsWith(prefix)) {
        const rest = all[index].key.slice(prefix.length);
        const slash = rest.indexOf("/");
        if (slash >= 0) {
            const folder = prefix + rest.slice(0, slash + 1);
            folders.push(folder);
            index = lowerBound(all, `${folder}\uffff`);
        } else {
            objects.push(all[index]);
            index++;
        }
    }
    return { folders, objects, next: index < all.length && all[index].key.startsWith(prefix) ? index : null };
}

/** Everything under a prefix, for "Get info" on a folder (12.5): it counts as it walks. */
export function objectsUnder(bucket: string, prefix: string): S3Object[] {
    return bucketKeys(bucket).filter((object) => object.key.startsWith(prefix));
}

/** The versions of a key in a bucket with versions on, newest first, with a delete marker where one was made. */
export function objectVersions(key: string): { versionId: string; modified: string; size: number; latest: boolean; deleteMarker: boolean }[] {
    const random = seeded(hash(key));
    const count = key.endsWith(".pdf") ? 4 : key.includes("daily-totals") ? 2 : 1;
    return Array.from({ length: count + (key.includes("2026-11-0") ? 1 : 0) }, (_, i) => ({
        versionId: Array.from({ length: 32 }, () => "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._"[int(random, 0, 63)]).join(""),
        modified: iso(NOW - (i * 3 + 1) * DAY - int(random, 0, 50_000) * 1000),
        size: i === 0 && key.includes("2026-11-0") ? 0 : int(random, 1_100_000, 2_300_000),
        latest: i === 0,
        deleteMarker: i === 0 && key.includes("2026-11-0"),
    }));
}

/** Uploads going on now, the big one in parts (above 64 MB, 12.5). */
export const uploads = [
    { name: "season-recap-2026-final.mov", size: 1_884_220_102, parts: 29, partsDone: 17, failedPart: 12, speed: "8.4 MB/s", destination: "fitfight-uploads/season-recap/2026/" },
    { name: "club-photos-november.zip", size: 214_800_331, parts: 4, partsDone: 4, failedPart: null, speed: "", destination: "fitfight-uploads/support/" },
    { name: "cover-annecy.jpg", size: 3_402_118, parts: 1, partsDone: 0, failedPart: null, speed: "6.1 MB/s", destination: "fitfight-media/group-images/" },
];

/** A move of a folder: a copy then a delete, key by key (12.5). */
export const runningMove = { from: "tmp/resize-cache/", to: "archive/resize-cache-2026-11/", total: 12_408, done: 4_812 };

export function signedLink(bucket: string, key: string, seconds: number): string {
    const random = seeded(hash(bucket + key + seconds));
    const host = bucket === "fitfight-exports" ? "fitfight-exports.s3.eu-west-3.amazonaws.com" : `7d1c3f0a9b2e4d5f8a6c1b0e9d8f7a6c.r2.cloudflarestorage.com/${bucket}`;
    return `https://${host}/${key}?X-Amz-Algorithm=AWS4-HMAC-SHA256&X-Amz-Credential=AKIA••••7KQM%2F20261115%2Fauto%2Fs3%2Faws4_request&X-Amz-Date=20261115T174200Z&X-Amz-Expires=${seconds}&X-Amz-SignedHeaders=host&X-Amz-Signature=${etag(random)}${etag(random)}`;
}

// Redis (12.6): an Upstash Redis with 1,204,000 keys --------------------------------------------------------------

export type RedisType = "string" | "hash" | "list" | "set" | "zset" | "stream" | "ReJSON-RL";
export type RedisKeyRow = { name: string; type: RedisType; /** seconds left when the walk read it; null: no lifetime */ ttl: number | null; bytes: number };

export const redisServer = {
    version: "Redis 7.4.1",
    host: "Upstash, eu-west-1, TLS",
    mode: "standalone",
    uptimeDays: 41,
    memory: { used: 222_712_311, peak: 241_009_442, max: 268_435_456, policy: "allkeys-lru", fragmentation: 1.07 },
    /** What allkeys-lru means, in words. */
    policyNote: "When memory is full, Redis drops the keys used least recently, of any kind, lifetime or not.",
    hits: 41_820_112,
    misses: 2_573_841,
    opsPerSecond: 412,
    clients: { connected: 38, blocked: 4, maxClients: 1000 },
    databases: [
        { db: 0, keys: 1_204_000, withTtl: 912_340, avgTtlSeconds: 3_810 },
        { db: 1, keys: 48_210, withTtl: 48_210, avgTtlSeconds: 840 },
    ],
    /** The slow log, newest first. Microseconds, as Redis gives them. */
    slowlog: [
        { id: 18_442, at: "18:39:12", micros: 48_211, command: "ZREVRANGE leaderboard:fight:4c1e9b2a 0 -1 WITHSCORES", client: "10.0.3.18:51022 standings-api" },
        { id: 18_441, at: "18:36:55", micros: 31_870, command: "HGETALL session:8f2c1a7e09b44d1c", client: "10.0.3.11:40112 web" },
        { id: 18_440, at: "18:31:02", micros: 27_004, command: "EVALSHA 3f2a9c… 8 bull:strava-sync:wait bull:strava-sync:active …", client: "10.0.4.7:60288 worker" },
        { id: 18_439, at: "18:22:47", micros: 22_515, command: "SMEMBERS strava:dedupe:2026-11-15", client: "10.0.4.7:60288 worker" },
        { id: 18_438, at: "18:04:19", micros: 19_880, command: "XRANGE events:activity - + COUNT 5000", client: "10.0.5.2:33410 analytics-sink" },
        { id: 18_437, at: "17:58:33", micros: 16_402, command: "SCAN 0 MATCH cache:fight:* COUNT 10000", client: "10.0.3.11:40112 web" },
        { id: 18_436, at: "17:41:08", micros: 12_118, command: "JSON.GET cache:fight:9a03f1c2:standings $", client: "10.0.3.18:51022 standings-api" },
    ],
    /** "Find big keys": the memory of each prefix, after a walk of every key (12.6). */
    prefixes: [
        { prefix: "session:", keys: 493_640, bytes: 135_854_510 },
        { prefix: "cache:", keys: 336_120, bytes: 46_791_380 },
        { prefix: "bull:", keys: 108_380, bytes: 20_044_118 },
        { prefix: "ratelimit:", keys: 216_720, bytes: 11_135_615 },
        { prefix: "events:", keys: 1, bytes: 6_681_369 },
        { prefix: "strava:", keys: 30, bytes: 1_336_273 },
        { prefix: "leaderboard:", keys: 640, bytes: 668_136 },
        { prefix: "presence:", keys: 48_468, bytes: 200_910 },
        { prefix: "flags", keys: 1, bytes: 1_204 },
    ],
};

const redisFamilies: { prefix: string; weight: number; type: RedisType; ttl: [number, number] | null; bytes: [number, number] }[] = [
    { prefix: "session:", weight: 41, type: "hash", ttl: [600, 2_592_000], bytes: [180, 420] },
    { prefix: "cache:profile:", weight: 18, type: "string", ttl: [60, 3_600], bytes: [400, 1_800] },
    { prefix: "cache:fight:", weight: 10, type: "ReJSON-RL", ttl: [30, 900], bytes: [600, 8_000] },
    { prefix: "ratelimit:api:", weight: 12, type: "string", ttl: [1, 60], bytes: [48, 64] },
    { prefix: "ratelimit:strava:", weight: 6, type: "string", ttl: [10, 900], bytes: [48, 64] },
    { prefix: "bull:strava-sync:", weight: 9, type: "hash", ttl: null, bytes: [600, 2_600] },
    { prefix: "presence:fight:", weight: 4, type: "set", ttl: [30, 300], bytes: [90, 400] },
];
const familyWeights = redisFamilies.map((family) => family.weight);

/** The keys that every walk finds, the ones the views of each type show (12.6). */
export const notableKeys: RedisKeyRow[] = [
    { name: "session:8f2c1a7e09b44d1c", type: "hash", ttl: 1_209_311, bytes: 412 },
    { name: "cache:profile:" + people[0].id, type: "string", ttl: 2_744, bytes: 1_204 },
    { name: "cache:fight:9a03f1c2:standings", type: "ReJSON-RL", ttl: 284, bytes: 6_912 },
    { name: "cache:fight:9a03f1c2:summary.gz", type: "string", ttl: 284, bytes: 811 },
    { name: "cache:og:fight:9a03f1c2.png", type: "string", ttl: 86_400, bytes: 88_204 },
    { name: "ratelimit:strava:app:15min", type: "string", ttl: 241, bytes: 56 },
    { name: "ratelimit:strava:app:day", type: "string", ttl: 22_918, bytes: 56 },
    { name: "leaderboard:fight:9a03f1c2", type: "zset", ttl: null, bytes: 1_342 },
    { name: "leaderboard:fight:4c1e9b2a", type: "zset", ttl: null, bytes: 4_810 },
    { name: "events:activity", type: "stream", ttl: null, bytes: 6_681_369 },
    { name: "strava:dedupe:2026-11-15", type: "set", ttl: 172_800, bytes: 44_120 },
    { name: "notify:outbox", type: "list", ttl: null, bytes: 18_442 },
    { name: "flags", type: "hash", ttl: null, bytes: 1_204 },
    { name: "bull:strava-sync:meta", type: "hash", ttl: null, bytes: 220 },
    { name: "bull:strava-sync:wait", type: "list", ttl: null, bytes: 14_211 },
    { name: "bull:strava-sync:active", type: "list", ttl: null, bytes: 96 },
    { name: "bull:strava-sync:delayed", type: "zset", ttl: null, bytes: 4_812 },
    { name: "bull:strava-sync:failed", type: "zset", ttl: null, bytes: 1_204 },
    { name: "bull:strava-sync:completed", type: "zset", ttl: null, bytes: 31_118 },
    { name: "bull:strava-sync:events", type: "stream", ttl: null, bytes: 412_002 },
    { name: "bull:strava-sync:184213", type: "hash", ttl: null, bytes: 2_412 },
];

/** One batch of the walk (SCAN, 1,000 keys a batch): never KEYS * (12.6). The cursor is how many keys were read. */
export function scanKeys(cursor: number, count = 1000, db = 0): { keys: RedisKeyRow[]; cursor: number; total: number } {
    const total = redisServer.databases[db]?.keys ?? 0;
    const keys: RedisKeyRow[] = cursor === 0 ? [...notableKeys] : [];
    for (let i = cursor; i < Math.min(total, cursor + count) - (cursor === 0 ? notableKeys.length : 0); i++) {
        const random = seeded(i * 7919 + db * 104_729 + 1);
        const family = weighted(random, redisFamilies, familyWeights);
        const id =
            family.prefix === "session:" || family.prefix === "cache:profile:"
                ? uuid(random).replace(/-/g, "").slice(0, 16)
                : family.prefix === "cache:fight:"
                  ? `${uuid(random).slice(0, 8)}:${pick(random, ["standings", "members", "summary"])}`
                  : family.prefix === "ratelimit:api:"
                    ? `${int(random, 2, 223)}.${int(random, 0, 255)}.${int(random, 0, 255)}.${int(random, 1, 254)}`
                    : family.prefix === "ratelimit:strava:"
                      ? `athlete:${4_100_000 + int(random, 0, 120_000_000)}`
                      : family.prefix === "bull:strava-sync:"
                        ? String(int(random, 80_000, 184_000))
                        : uuid(random).slice(0, 8);
        keys.push({ name: family.prefix + id, type: family.type, ttl: family.ttl ? int(random, family.ttl[0], family.ttl[1]) : null, bytes: int(random, family.bytes[0], family.bytes[1]) });
    }
    const next = Math.min(total, cursor + count);
    return { keys, cursor: next >= total ? 0 : next, total };
}

export type RedisValue =
    | { type: "string"; encoding: "text" | "json" | "number" | "gzip" | "msgpack" | "png"; text: string; bytes: number; decoded?: string }
    | { type: "hash"; fields: [string, string][]; total: number }
    | { type: "list"; items: string[]; total: number }
    | { type: "set"; members: string[]; total: number }
    | { type: "zset"; members: [string, number][]; total: number }
    | { type: "stream"; entries: { id: string; fields: [string, string][] }[]; total: number; groups: { name: string; consumers: number; pending: number; lag: number; lastDelivered: string }[] }
    | { type: "ReJSON-RL"; json: unknown };

/** The value of a key, read the way its type is read: a page of 200 for the big ones (12.6). */
export function keyValue(name: string): RedisValue {
    const random = seeded(hash(name));
    const fight = fights[1];
    const members = fight.memberIds.map((id) => personById.get(id)?.username ?? id);
    if (name.startsWith("session:"))
        return {
            type: "hash",
            total: 14,
            fields: [
                ["user_id", people[0].id],
                ["created_at", "2026-11-01T08:12:44.120Z"],
                ["last_seen_at", "2026-11-15T17:38:02.511Z"],
                ["device", "iPhone16,2"],
                ["app_version", "2.9.1 (418)"],
                ["ip", "82.65.14.201"],
                ["user_agent", "FitFight/418 CFNetwork/3826.400.120 Darwin/25.1.0"],
                ["locale", "fr-FR"],
                ["time_zone", "Europe/Paris"],
                ["csrf", "0f1c8e2a9b7d4e61"],
                ["refresh_family", "rf_4a1b9c2d"],
                ["mfa", "false"],
                ["strava_linked", "true"],
                ["scopes", "read,activity:read_all"],
            ],
        };
    if (name.startsWith("cache:profile:"))
        return { type: "string", encoding: "json", bytes: 1_204, text: JSON.stringify({ id: people[0].id, username: "marc", displayName: "Marc Lamy", city: "Paris", club: "Paris Running Club", avatar: people[0].avatarKey, fights: { active: 3, won: 12, lost: 9 }, cachedAt: "2026-11-15T17:16:04Z" }) };
    if (name.endsWith(":summary.gz"))
        return { type: "string", encoding: "gzip", bytes: 811, text: "1f8b 0800 0000 0000 0003 ad54 5b6f db36 147e 2fd0 ff20 f839 0bea 3b29 f6d6 ad5b 875e 9022 c5b0 0778 2869 5a52 9622 952b", decoded: JSON.stringify({ fightId: "9a03f1c2", leader: members[0], gapSteps: 2_418, endsIn: "2 days", members: members.length }, null, 2) };
    if (name.endsWith(".png")) return { type: "string", encoding: "png", bytes: 88_204, text: "8950 4e47 0d0a 1a0a 0000 000d 4948 4452 0000 04b0 0000 0276 0806 0000 00" };
    if (name.startsWith("ratelimit:")) return { type: "string", encoding: "number", bytes: 56, text: name.endsWith("day") ? "21844" : "583" };
    if (name.startsWith("cache:fight:"))
        return {
            type: "ReJSON-RL",
            json: { fightId: "9a03f1c2", name: fight.name, endsAt: fight.endsAt, metric: fight.metric, standings: members.slice(0, 6).map((username, index) => ({ rank: index + 1, username, steps: 148_211 - index * int(random, 3_000, 9_000), tiedWith: 0, syncedToday: random() < 0.8 })), updatedAt: "2026-11-15T17:37:41Z" },
        };
    if (name.startsWith("leaderboard:"))
        return { type: "zset", total: members.length, members: members.map((username, index) => [username, 148_211 - index * 6_408 - int(random, 0, 900)] as [string, number]) };
    if (name === "events:activity")
        return {
            type: "stream",
            total: 482_118,
            entries: Array.from({ length: 40 }, (_, i) => ({
                id: `${NOW - i * 7_211}-${i % 3}`,
                fields: [
                    ["kind", pick(random, ["activity.created", "activity.created", "activity.updated", "activity.deleted"])],
                    ["activity_id", String(12_403_318_842 - i * 17)],
                    ["user_id", pick(random, people).id],
                    ["steps", String(int(random, 900, 22_000))],
                ] as [string, string][],
            })),
            groups: [
                { name: "standings-updater", consumers: 2, pending: 1_842, lag: 12_904, lastDelivered: `${NOW - 1_441_000}-0` },
                { name: "search-indexer", consumers: 1, pending: 0, lag: 0, lastDelivered: `${NOW}-0` },
                { name: "analytics-sink", consumers: 1, pending: 12, lag: 37, lastDelivered: `${NOW - 21_000}-1` },
            ],
        };
    if (name.startsWith("strava:dedupe:")) return { type: "set", total: 3_118, members: Array.from({ length: 200 }, (_, i) => String(12_403_318_842 - i * 31)) };
    if (name.startsWith("presence:")) return { type: "set", total: 4, members: members.slice(0, 4) };
    if (name === "notify:outbox")
        return { type: "list", total: 211, items: Array.from({ length: 30 }, (_, i) => JSON.stringify({ to: pick(random, people).id, kind: pick(random, ["overtaken", "fight-ends-soon", "daily-summary"]), fightId: fight.id, queuedAt: iso(NOW - i * 41_000) })) };
    if (name === "flags")
        return { type: "hash", total: 9, fields: [["group-images", "on"], ["healthkit-sync", "beta:12%"], ["tie-break-v2", "off"], ["strava-tos-mode", "totals-only"], ["new-onboarding", "on"], ["android-widgets", "off"], ["kudos", "on"], ["weekly-email", "on"], ["maintenance", "off"]] };
    if (name.endsWith(":meta")) return { type: "hash", total: 4, fields: [["opts.maxLenEvents", "10000"], ["version", "bullmq:5.34.2"], ["paused", "0"], ["concurrency", "6"]] };
    if (name.endsWith(":wait") || name.endsWith(":active")) return { type: "list", total: name.endsWith(":wait") ? 1_284 : 6, items: Array.from({ length: name.endsWith(":wait") ? 200 : 6 }, (_, i) => String(184_400 + i)) };
    if (name.includes("bull:strava-sync:") && /:\d+$/.test(name)) {
        const job = bullJobs.failed[0];
        return { type: "hash", total: 11, fields: [["name", job.name], ["data", JSON.stringify(job.data)], ["opts", '{"attempts":5,"backoff":{"type":"exponential","delay":2000},"removeOnComplete":1000}'], ["timestamp", String(Date.parse(job.addedAt))], ["processedOn", String(Date.parse(job.addedAt) + 1_204)], ["finishedOn", String(Date.parse(job.addedAt) + 64_118)], ["attemptsMade", String(job.attempts)], ["failedReason", job.error], ["stacktrace", JSON.stringify(job.stack)], ["returnvalue", "null"], ["atm", String(job.attempts)]] };
    }
    if (name.endsWith(":delayed") || name.endsWith(":failed") || name.endsWith(":completed"))
        return { type: "zset", total: name.endsWith(":failed") ? 37 : name.endsWith(":delayed") ? 212 : 1_000, members: Array.from({ length: 20 }, (_, i) => [String(184_213 - i * 13), NOW - i * 60_000] as [string, number]) };
    return { type: "string", encoding: "text", bytes: 64, text: "1" };
}

/** Pub/Sub: the channels the app publishes on, and the messages as they arrive, by order (12.6, Live). */
export const pubsubChannels = ["standings:*", "notifications", "bull:strava-sync:events"];
export function pubsubMessage(index: number): { channel: string; at: number; message: string } {
    const random = seeded(index * 31 + 7);
    const fight = pick(random, fights.slice(0, 12));
    const person = pick(random, people);
    const kind = weighted(random, ["standings", "notifications", "bull"] as const, [6, 2, 3]);
    if (kind === "standings") return { channel: `standings:${fight.id.slice(0, 8)}`, at: index, message: JSON.stringify({ user: person.username, steps: int(random, 1_000, 24_000), rank: int(random, 1, 8) }) };
    if (kind === "notifications") return { channel: "notifications", at: index, message: JSON.stringify({ to: person.username, kind: pick(random, ["overtaken", "fight-ends-soon"]), fight: fight.name }) };
    return { channel: "bull:strava-sync:events", at: index, message: JSON.stringify({ event: pick(random, ["completed", "completed", "active", "failed"]), jobId: String(184_420 + index) }) };
}

/** MONITOR: every command, live. Local only, because it slows the server a lot (12.6). */
export function monitorLine(index: number): string {
    const random = seeded(index * 17 + 3);
    const time = (1_731_692_520 + index * 0.137).toFixed(6);
    const commands = [
        `"HGETALL" "session:${uuid(random).replace(/-/g, "").slice(0, 16)}"`,
        `"INCR" "ratelimit:api:82.65.14.${int(random, 2, 250)}"`,
        `"EXPIRE" "ratelimit:api:82.65.14.${int(random, 2, 250)}" "60"`,
        `"JSON.GET" "cache:fight:9a03f1c2:standings" "$"`,
        `"ZINCRBY" "leaderboard:fight:9a03f1c2" "${int(random, 200, 4_000)}" "${pick(random, people).username}"`,
        `"XADD" "events:activity" "*" "kind" "activity.created" "activity_id" "${12_403_318_842 + index}"`,
        `"EVALSHA" "3f2a9c41d0e8" "8" "bull:strava-sync:wait" "bull:strava-sync:active"`,
    ];
    return `${time} [0 10.0.3.${int(random, 2, 40)}:${int(random, 30_000, 60_000)}] ${pick(random, commands)}`;
}

/** The help of each command, as the server gives it (COMMAND DOCS), for the console (12.6). */
export const redisCommands = [
    { name: "GET", args: "key", summary: "Returns the string value of a key.", group: "string", write: false, since: "1.0.0", complexity: "O(1)" },
    { name: "SET", args: "key value [NX | XX] [GET] [EX seconds | PX milliseconds | KEEPTTL]", summary: "Sets the string value of a key, ignoring its type. The key is created if it doesn't exist.", group: "string", write: true, since: "1.0.0", complexity: "O(1)" },
    { name: "GETRANGE", args: "key start end", summary: "Returns a substring of the string stored at a key.", group: "string", write: false, since: "2.4.0", complexity: "O(N)" },
    { name: "INCR", args: "key", summary: "Increments the integer value of a key by one.", group: "string", write: true, since: "1.0.0", complexity: "O(1)" },
    { name: "HGET", args: "key field", summary: "Returns the value of a field in a hash.", group: "hash", write: false, since: "2.0.0", complexity: "O(1)" },
    { name: "HGETALL", args: "key", summary: "Returns all fields and values in a hash.", group: "hash", write: false, since: "2.0.0", complexity: "O(N)" },
    { name: "HSCAN", args: "key cursor [MATCH pattern] [COUNT count] [NOVALUES]", summary: "Iterates over fields and values of a hash.", group: "hash", write: false, since: "2.8.0", complexity: "O(1) for every call. O(N) for a complete iteration." },
    { name: "HSET", args: "key field value [field value ...]", summary: "Creates or modifies the value of a field in a hash.", group: "hash", write: true, since: "2.0.0", complexity: "O(1) for each field/value pair added" },
    { name: "LRANGE", args: "key start stop", summary: "Returns a range of elements from a list.", group: "list", write: false, since: "1.0.0", complexity: "O(S+N)" },
    { name: "LLEN", args: "key", summary: "Returns the length of a list.", group: "list", write: false, since: "1.0.0", complexity: "O(1)" },
    { name: "SSCAN", args: "key cursor [MATCH pattern] [COUNT count]", summary: "Iterates over members of a set.", group: "set", write: false, since: "2.8.0", complexity: "O(1) for every call. O(N) for a complete iteration." },
    { name: "SMEMBERS", args: "key", summary: "Returns all members of a set.", group: "set", write: false, since: "1.0.0", complexity: "O(N)" },
    { name: "ZRANGE", args: "key start stop [BYSCORE | BYLEX] [REV] [LIMIT offset count] [WITHSCORES]", summary: "Returns members in a sorted set within a range of indexes.", group: "sorted-set", write: false, since: "1.2.0", complexity: "O(log(N)+M)" },
    { name: "ZINCRBY", args: "key increment member", summary: "Increments the score of a member in a sorted set.", group: "sorted-set", write: true, since: "1.2.0", complexity: "O(log(N))" },
    { name: "XREVRANGE", args: "key end start [COUNT count]", summary: "Returns the messages from a stream within a range of IDs, in reverse order.", group: "stream", write: false, since: "5.0.0", complexity: "O(N)" },
    { name: "XINFO GROUPS", args: "key", summary: "Returns a list of the consumer groups of a stream.", group: "stream", write: false, since: "5.0.0", complexity: "O(1)" },
    { name: "XPENDING", args: "key group [[IDLE min-idle-time] start end count [consumer]]", summary: "Returns the information and entries from a stream consumer group's pending entries list.", group: "stream", write: false, since: "5.0.0", complexity: "O(N)" },
    { name: "JSON.GET", args: "key [INDENT indent] [NEWLINE newline] [SPACE space] [path [path ...]]", summary: "Gets the value at one or more paths in JSON serialized form.", group: "json", write: false, since: "1.0.0", complexity: "O(N)" },
    { name: "TTL", args: "key", summary: "Returns the expiration time in seconds of a key.", group: "generic", write: false, since: "1.0.0", complexity: "O(1)" },
    { name: "TYPE", args: "key", summary: "Determines the type of value stored at a key.", group: "generic", write: false, since: "1.0.0", complexity: "O(1)" },
    { name: "SCAN", args: "cursor [MATCH pattern] [COUNT count] [TYPE type]", summary: "Iterates over the key names in the database.", group: "generic", write: false, since: "2.8.0", complexity: "O(1) for every call. O(N) for a complete iteration." },
    { name: "MEMORY USAGE", args: "key [SAMPLES count]", summary: "Estimates the memory usage of a key.", group: "server", write: false, since: "4.0.0", complexity: "O(N) where N is the number of samples." },
    { name: "UNLINK", args: "key [key ...]", summary: "Asynchronously deletes one or more keys.", group: "generic", write: true, since: "4.0.0", complexity: "O(1) for each key removed." },
    { name: "EXPIRE", args: "key seconds [NX | XX | GT | LT]", summary: "Sets the expiration time of a key in seconds.", group: "generic", write: true, since: "1.0.0", complexity: "O(1)" },
    { name: "INFO", args: "[section [section ...]]", summary: "Returns information and statistics about the server.", group: "server", write: false, since: "1.0.0", complexity: "O(1)" },
    { name: "FLUSHDB", args: "[ASYNC | SYNC]", summary: "Removes all keys from the current database.", group: "server", write: true, since: "1.0.0", complexity: "O(N)" },
    { name: "KEYS", args: "pattern", summary: "Returns all key names that match a pattern.", group: "generic", write: false, since: "1.0.0", complexity: "O(N)" },
];

export const redisConsoleHistory = [
    { command: "HGETALL session:8f2c1a7e09b44d1c", at: "18:36" },
    { command: "TTL ratelimit:strava:app:15min", at: "18:30" },
    { command: "ZRANGE leaderboard:fight:9a03f1c2 0 9 REV WITHSCORES", at: "18:12" },
    { command: "XINFO GROUPS events:activity", at: "17:55" },
    { command: "MEMORY USAGE events:activity", at: "17:54" },
];

// Queues and streams (12.6 job queues, 12.8.5) --------------------------------------------------------------------

export type BullJob = { id: string; name: string; data: Record<string, unknown>; addedAt: string; attempts: number; maxAttempts: number; state: "waiting" | "active" | "delayed" | "completed" | "failed"; progress?: number; runAt?: string; tookMs?: number; error: string; stack: string[] };

const failedStack = [
    "TypeError: Cannot read properties of undefined (reading 'summary_polyline')",
    "    at saveActivity (/app/web/lib/strava/webhook.ts:41:44)",
    "    at handleEvent (/app/web/lib/strava/webhook.ts:22:15)",
    "    at async Worker.processJob (/app/web/jobs/strava-sync.ts:58:9)",
    "    at async Worker.retryIfFailed (/app/node_modules/bullmq/dist/cjs/classes/worker.js:584:24)",
];

/** The BullMQ queue `strava-sync`, found by itself inside the Upstash Redis (12.6). */
export const bullQueue = {
    name: "strava-sync",
    library: "BullMQ 5.34",
    prefix: "bull:strava-sync",
    counts: { waiting: 1_284, active: 6, delayed: 212, completed: 98_421, failed: 37 },
    /** Jobs finished per minute over the last hour, to draw the flow. */
    throughput: Array.from({ length: 60 }, (_, i) => Math.round(38 + 14 * Math.sin(i / 7) + (i > 44 ? -24 : 0) + seeded(i)() * 9)),
};

export const bullJobs: Record<BullJob["state"], BullJob[]> = (() => {
    const random = seeded(99);
    const job = (state: BullJob["state"], i: number): BullJob => {
        const person = pick(random, people);
        const name = weighted(random, ["sync-activity", "sync-athlete", "replay-webhook"] as const, [85, 10, 5]);
        return {
            id: String(184_213 - i * (state === "completed" ? 1 : 7) - (state === "waiting" ? 400 : 0)),
            name,
            data: name === "sync-athlete" ? { athleteId: person.stravaAthleteId, userId: person.id, reason: "deauthorize" } : { activityId: 12_403_318_842 - i * 13, athleteId: person.stravaAthleteId ?? 41_822_311, aspect: pick(random, ["create", "create", "update"]), eventTime: Math.floor((NOW - i * 60_000) / 1000) },
            addedAt: iso(NOW - i * 47_000 - int(random, 0, 30_000)),
            attempts: state === "failed" ? 5 : state === "delayed" ? int(random, 1, 4) : state === "active" ? 1 : int(random, 1, 2),
            maxAttempts: 5,
            state,
            progress: state === "active" ? int(random, 10, 90) : undefined,
            runAt: state === "delayed" ? iso(NOW + int(random, 20, 900) * 1000) : undefined,
            tookMs: state === "completed" ? int(random, 180, 2_400) : undefined,
            error: "",
            stack: [],
        };
    };
    const failed = Array.from({ length: 37 }, (_, i) => job("failed", i));
    failed[0] = {
        ...failed[0],
        id: "184213",
        name: "sync-activity",
        data: { activityId: 12_403_318_842, athleteId: 48_213_377, aspect: "create", eventTime: 1_763_227_311, private: true },
        error: "Cannot read properties of undefined (reading 'summary_polyline')",
        stack: failedStack,
    };
    failed.forEach((item, i) => {
        if (i === 0) return;
        const kind = i % 4;
        item.error = kind === 0 ? "StravaApiError: 429 Too Many Requests: Rate Limit Exceeded (15-minute limit 600)" : kind === 1 ? "StravaApiError: 404 Record Not Found: activity 12403318831 was deleted before the sync" : kind === 2 ? "Cannot read properties of undefined (reading 'summary_polyline')" : "StravaApiError: 401 Authorization Error: invalid access token for athlete 41822311";
        item.stack = kind === 2 ? failedStack : [`${item.error.split(":")[0]}: ${item.error.split(": ").slice(1).join(": ")}`, "    at stravaFetch (/app/web/lib/strava/client.ts:88:11)", "    at async fetchActivity (/app/web/lib/strava/client.ts:121:18)", "    at async handleEvent (/app/web/lib/strava/webhook.ts:18:22)"];
    });
    return {
        waiting: Array.from({ length: 40 }, (_, i) => job("waiting", i)),
        active: Array.from({ length: 6 }, (_, i) => job("active", i)),
        delayed: Array.from({ length: 30 }, (_, i) => job("delayed", i)),
        completed: Array.from({ length: 40 }, (_, i) => job("completed", i)),
        failed,
    };
})();

/** The SQS dead-letter queue of the Strava webhooks: what failed 5 times (12.8.5). */
export const sqsQueue = {
    name: "strava-webhooks-dlq",
    source: "strava-webhooks",
    maxReceiveCount: 5,
    visible: 37,
    inFlight: 0,
    oldestAge: "3 days",
    retention: "14 days",
    sourceDepth: [4, 2, 6, 11, 3, 0, 0, 1, 9, 14, 6, 2],
    messages: Array.from({ length: 37 }, (_, i) => {
        const random = seeded(i * 13 + 2);
        const owner = pick(random, people);
        const sent = NOW - (3 * DAY - i * 6_900_000);
        return {
            id: uuid(random),
            sentAt: iso(sent),
            receiveCount: 5,
            attributes: { "ApproximateFirstReceiveTimestamp": String(sent + 2_000), "SenderId": "AROAWDL3QZ5J7EXAMPLE:strava-webhook-lambda", "MessageGroupId": "-", "x-fitfight-attempts": "5" },
            body: { aspect_type: i % 5 === 0 ? "update" : "create", event_time: Math.floor(sent / 1000), object_id: 12_402_118_000 + i * 97, object_type: "activity", owner_id: owner.stravaAthleteId ?? 41_822_311, subscription_id: 284_105, updates: i % 5 === 0 ? { private: "true" } : {} },
            error: i % 3 === 0 ? "Lambda timed out after 30.00 seconds" : "StravaApiError: 429 Too Many Requests",
        };
    }),
};

/** The Kafka topics on the local Redpanda, and the lag of each consumer group, a point a minute over the last hour. */
export const kafka = {
    brokers: "localhost:19092",
    topics: [
        { name: "activity-events", partitions: 6, replication: 1, retention: "7 days", messagesPerMinute: 410, bytes: 1_204_331_008 },
        { name: "standings-updates", partitions: 3, replication: 1, retention: "1 day", messagesPerMinute: 120, bytes: 88_201_334 },
        { name: "notifications", partitions: 1, replication: 1, retention: "3 days", messagesPerMinute: 14, bytes: 4_811_220 },
        { name: "_schemas", partitions: 1, replication: 1, retention: "forever", messagesPerMinute: 0, bytes: 18_432 },
    ],
    consumers: [
        { group: "standings-updater", topic: "activity-events", members: 2, lag: Array.from({ length: 60 }, (_, i) => Math.round(i < 22 ? 80 + seeded(i + 1)() * 60 : 120 + Math.pow(i - 21, 2.1) * 6.1)), state: "Stable" },
        { group: "search-indexer", topic: "activity-events", members: 1, lag: Array.from({ length: 60 }, (_, i) => Math.round(seeded(i + 61)() * 40)), state: "Stable" },
        { group: "analytics-sink", topic: "activity-events", members: 1, lag: Array.from({ length: 60 }, (_, i) => Math.round(260 + 60 * Math.sin(i / 5) + seeded(i + 121)() * 40)), state: "Stable" },
    ],
    partitionLag: [
        { partition: 0, lag: 2_418 },
        { partition: 1, lag: 2_610 },
        { partition: 2, lag: 2_201 },
        { partition: 3, lag: 2_904 },
        { partition: 4, lag: 1_288 },
        { partition: 5, lag: 3_481 },
    ],
    messages: Array.from({ length: 24 }, (_, i) => {
        const random = seeded(i * 71 + 4);
        const person = pick(random, people);
        return {
            partition: i % 6,
            offset: 4_812_004 - i * 3,
            at: iso(NOW - i * 2_400),
            key: person.id,
            headers: { "content-type": "application/json", source: "strava-webhook", "trace-id": uuid(random).slice(0, 16) },
            value: { kind: pick(random, ["activity.created", "activity.created", "activity.updated"]), activityId: 12_403_318_842 - i * 11, userId: person.id, steps: int(random, 900, 22_000), day: dayKey(NOW) },
        };
    }),
};

// BigQuery: the analytics warehouse (12.8.1) ----------------------------------------------------------------------

export type WarehouseField = { name: string; type: string; mode: "NULLABLE" | "REQUIRED" | "REPEATED"; description?: string; fields?: WarehouseField[] };
export type WarehouseTable = { dataset: string; name: string; kind: "table" | "view"; rows: number; bytes: number; modified: string; partitionedBy?: string; clusteredBy?: string[]; description: string; schema: WarehouseField[]; query?: string };

/** On-demand price of BigQuery in the EU: $6.25 per TiB read, the first TiB of each month free. */
export const pricePerTiB = 6.25;
export const costCapBytes = 10 * 1024 ** 3;

const eventFields: WarehouseField[] = [
    { name: "event_timestamp", type: "TIMESTAMP", mode: "REQUIRED", description: "When the app logged it, UTC" },
    { name: "event_name", type: "STRING", mode: "REQUIRED", description: "screen_view, fight_started, sync_completed, ..." },
    { name: "user_pseudo_id", type: "STRING", mode: "REQUIRED" },
    { name: "user_id", type: "STRING", mode: "NULLABLE", description: "The profile id, once signed in" },
    { name: "fight_id", type: "STRING", mode: "NULLABLE" },
    { name: "session_id", type: "STRING", mode: "NULLABLE" },
    {
        name: "device",
        type: "RECORD",
        mode: "NULLABLE",
        fields: [
            { name: "os", type: "STRING", mode: "NULLABLE" },
            { name: "os_version", type: "STRING", mode: "NULLABLE" },
            { name: "model", type: "STRING", mode: "NULLABLE" },
            { name: "app_version", type: "STRING", mode: "NULLABLE" },
            { name: "locale", type: "STRING", mode: "NULLABLE" },
        ],
    },
    {
        name: "params",
        type: "RECORD",
        mode: "REPEATED",
        fields: [
            { name: "key", type: "STRING", mode: "NULLABLE" },
            {
                name: "value",
                type: "RECORD",
                mode: "NULLABLE",
                fields: [
                    { name: "string_value", type: "STRING", mode: "NULLABLE" },
                    { name: "int_value", type: "INTEGER", mode: "NULLABLE" },
                    { name: "double_value", type: "FLOAT", mode: "NULLABLE" },
                ],
            },
        ],
    },
    { name: "geo", type: "RECORD", mode: "NULLABLE", fields: [{ name: "country", type: "STRING", mode: "NULLABLE" }, { name: "city", type: "STRING", mode: "NULLABLE" }] },
];

/** The partitions of `events`, one per day over the last 90 days: lower on weekends, a spike on the 3.0 launch. */
export const eventPartitions: { day: string; bytes: number; rows: number; note?: string }[] = Array.from({ length: 90 }, (_, i) => {
    const time = NOW - (89 - i) * DAY;
    const day = dayKey(time);
    const random = seeded(i + 900);
    const weekday = new Date(time).getUTCDay();
    const growth = 1 + i / 160;
    const weekend = weekday === 0 ? 0.62 : weekday === 6 ? 0.7 : 1;
    const launch = day === "2026-10-06" ? 2.6 : day === "2026-10-07" ? 1.7 : day === "2026-10-08" ? 1.3 : 1;
    const bytes = Math.round(3.9e9 * growth * weekend * launch * between(random, 0.93, 1.07));
    return { day, bytes, rows: Math.round(bytes / 431), note: day === "2026-10-06" ? "FitFight 3.0 launch" : undefined };
});

export const warehouseTables: WarehouseTable[] = [
    { dataset: "product", name: "events", kind: "table", rows: eventPartitions.reduce((sum, p) => sum + p.rows, 0), bytes: eventPartitions.reduce((sum, p) => sum + p.bytes, 0), modified: "Today 18:40", partitionedBy: "DATE(event_timestamp)", clusteredBy: ["event_name"], description: "Every event the apps log. Partitioned by day, kept 90 days.", schema: eventFields },
    {
        dataset: "product",
        name: "sessions",
        kind: "table",
        rows: 41_802_114,
        bytes: 6_120_441_331,
        modified: "Today 06:02",
        partitionedBy: "DATE(started_at)",
        description: "One row per app session, built each night from events.",
        schema: [
            { name: "session_id", type: "STRING", mode: "REQUIRED" },
            { name: "user_id", type: "STRING", mode: "NULLABLE" },
            { name: "started_at", type: "TIMESTAMP", mode: "REQUIRED" },
            { name: "seconds", type: "INTEGER", mode: "NULLABLE" },
            { name: "screens", type: "STRING", mode: "REPEATED" },
        ],
    },
    {
        dataset: "product",
        name: "daily_active_fighters",
        kind: "view",
        rows: 0,
        bytes: 0,
        modified: "12 Oct",
        description: "People who opened a fight or synced on a day.",
        schema: [
            { name: "day", type: "DATE", mode: "NULLABLE" },
            { name: "active_fighters", type: "INTEGER", mode: "NULLABLE" },
        ],
        query: "SELECT DATE(event_timestamp, 'Europe/Paris') AS day,\n       COUNT(DISTINCT user_id) AS active_fighters\nFROM `fitfight-analytics.product.events`\nWHERE event_name IN ('fight_opened', 'sync_completed')\n  AND user_id IS NOT NULL\nGROUP BY day",
    },
    {
        dataset: "product",
        name: "fights",
        kind: "table",
        rows: 640,
        bytes: 211_402,
        modified: "Today 06:00",
        description: "A copy of the Postgres fights table, each night.",
        schema: [
            { name: "id", type: "STRING", mode: "REQUIRED" },
            { name: "name", type: "STRING", mode: "NULLABLE" },
            { name: "status", type: "STRING", mode: "REQUIRED" },
            { name: "sport", type: "STRING", mode: "NULLABLE" },
            { name: "starts_at", type: "TIMESTAMP", mode: "REQUIRED" },
            { name: "members", type: "INTEGER", mode: "NULLABLE" },
        ],
    },
    {
        dataset: "raw_strava",
        name: "webhooks",
        kind: "table",
        rows: 3_412_880,
        bytes: 1_904_004_118,
        modified: "Today 18:41",
        partitionedBy: "DATE(received_at)",
        description: "The Strava webhooks, streamed from the API.",
        schema: [
            { name: "received_at", type: "TIMESTAMP", mode: "REQUIRED" },
            { name: "payload", type: "JSON", mode: "REQUIRED" },
        ],
    },
];

/** The free preview of `events` (12.8.1): no query, no cost. */
export const eventsPreview: Row[] = Array.from({ length: 12 }, (_, i) => {
    const random = seeded(i * 5 + 300);
    const person = pick(random, people);
    const ios = random() < 0.7;
    const name = pick(random, ["screen_view", "fight_opened", "sync_completed", "screen_view", "notification_opened", "fight_started"]);
    return {
        event_timestamp: iso(NOW - i * 3_100),
        event_name: name,
        user_pseudo_id: uuid(random).replace(/-/g, "").slice(0, 20),
        user_id: random() < 0.9 ? person.id : null,
        fight_id: name.startsWith("fight") ? pick(random, fights).id : null,
        session_id: String(1_731_692_000 + int(random, 0, 9_999)),
        device: { os: ios ? "iOS" : "Android", os_version: ios ? "26.1" : "15", model: ios ? pick(random, ["iPhone16,2", "iPhone17,1", "iPhone15,4"]) : pick(random, ["Pixel 9", "SM-S928B"]), app_version: pick(random, ["3.0.2", "3.0.2", "3.0.1", "2.9.8"]), locale: pick(random, ["fr-FR", "fr-FR", "en-GB", "en-US"]) },
        params: name === "screen_view" ? [{ key: "screen", value: { string_value: pick(random, ["standings", "fight", "profile", "home"]), int_value: null, double_value: null } }, { key: "engagement_ms", value: { string_value: null, int_value: int(random, 900, 41_000), double_value: null } }] : [{ key: "steps", value: { string_value: null, int_value: int(random, 300, 4_200), double_value: null } }],
        geo: { country: person.city.country, city: person.city.name },
    };
});

/** A result that makes a good line: people active each day, last 90 days. */
export const activeFightersPerDay = eventPartitions.map((partition, i) => ({ day: partition.day, active_fighters: Math.round((partition.bytes / 3.9e9) * 1_310 + seeded(i + 4_000)() * 60) }));
/** A result that makes good bars: fights started by sport, last 90 days. */
export const fightsBySport = [
    { sport: "Steps (any)", fights: 412 },
    { sport: "Run", fights: 138 },
    { sport: "Ride", fights: 51 },
    { sport: "Walk", fights: 22 },
    { sport: "Swim", fights: 11 },
    { sport: "Hike", fights: 6 },
];

/** The stages of the last run, left to right (12.8.1, the plan). */
export const queryStages = [
    { id: "S00", name: "Input", detail: "Reads events, 15 partitions, columns event_name and user_id", ms: 2_184, rowsIn: 148_204_118, rowsOut: 41_812_004, bytes: 4_512_331_204, spilled: false },
    { id: "S01", name: "Aggregate", detail: "Partial COUNT(DISTINCT user_id) by day", ms: 3_912, rowsIn: 41_812_004, rowsOut: 1_204_112, bytes: 98_411_220, spilled: true },
    { id: "S02", name: "Repartition", detail: "Shuffle by day", ms: 611, rowsIn: 1_204_112, rowsOut: 1_204_112, bytes: 98_411_220, spilled: false },
    { id: "S03", name: "Aggregate", detail: "Final count by day", ms: 402, rowsIn: 1_204_112, rowsOut: 15, bytes: 412, spilled: false },
    { id: "S04", name: "Output", detail: "Sort by day", ms: 38, rowsIn: 15, rowsOut: 15, bytes: 412, spilled: false },
];

export type WarehouseJob = { id: string; by: string; sql: string; status: "done" | "failed" | "cancelled" | "running"; at: string; ms: number; bytesBilled: number; cached: boolean; error?: string };
export const warehouseJobs: WarehouseJob[] = (() => {
    const random = seeded(4_242);
    const sqls = [
        "SELECT DATE(event_timestamp) AS day, COUNT(DISTINCT user_id) FROM `fitfight-analytics.product.events` WHERE DATE(event_timestamp) >= '2026-11-01' GROUP BY day",
        "SELECT sport, COUNT(*) AS fights FROM `fitfight-analytics.product.fights` WHERE starts_at >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 90 DAY) GROUP BY sport",
        "SELECT device.app_version, COUNT(*) FROM `fitfight-analytics.product.events` WHERE event_name = 'sync_failed' AND DATE(event_timestamp) = CURRENT_DATE() GROUP BY 1",
        "SELECT * FROM `fitfight-analytics.product.daily_active_fighters` ORDER BY day DESC LIMIT 30",
        "SELECT p.key, COUNT(*) FROM `fitfight-analytics.product.events`, UNNEST(params) AS p WHERE DATE(event_timestamp) >= '2026-10-01' GROUP BY 1",
    ];
    const by = ["Marc", "Marc", "Marc", "Claude (Tie-break rule)", "Claude (Admin charts)", "Scheduled: nightly sessions"];
    return Array.from({ length: 48 }, (_, i) => {
        const cached = random() < 0.22;
        const big = i === 7;
        return {
            id: `bquxjob_${uuid(random).replace(/-/g, "").slice(0, 12)}`,
            by: pick(random, by),
            sql: big ? "SELECT * FROM `fitfight-analytics.product.events`" : pick(random, sqls),
            status: big ? "cancelled" : random() < 0.06 ? "failed" : "done",
            at: iso(NOW - i * 5.2 * 3_600_000 - int(random, 0, 3_000_000)),
            ms: cached ? int(random, 80, 300) : int(random, 900, 14_000),
            bytesBilled: cached || big ? 0 : Math.round(between(random, 0.2, 9.8) * 1024 ** 3),
            cached,
            error: undefined,
        } as WarehouseJob;
    });
})();
warehouseJobs[3] = { ...warehouseJobs[3], status: "failed", error: "Unrecognized name: event_nam; Did you mean event_name? at [1:58]", bytesBilled: 0 };

// Documents (12.8.2): MongoDB, DynamoDB, Firestore ------------------------------------------------------------------

export const mongoCollections = [
    { name: "strava_webhooks_raw", documents: 4_812, bytes: 18_204_331, avgDocBytes: 3_783 },
    { name: "athlete_snapshots", documents: 2_118, bytes: 9_411_002, avgDocBytes: 4_443 },
    { name: "dead_letters", documents: 37, bytes: 141_204, avgDocBytes: 3_816 },
];

const objectIdAt = (index: number, time: number) => `${Math.floor(time / 1000).toString(16)}${(0x4f1a2b + index * 7_919).toString(16).padStart(10, "0").slice(-10)}${(index * 31).toString(16).padStart(6, "0").slice(-6)}`;

/** One document of strava_webhooks_raw, by index: Strava's payload as it arrived, with the drift the Schema picture shows. */
export function webhookDocument(index: number): Record<string, unknown> {
    const random = seeded(index * 6_007 + 11);
    const received = NOW - index * 53_000 - int(random, 0, 40_000);
    const note = activityNote(index + 9_000);
    const person = people[note.athleteIndex];
    const aspect = weighted(random, ["create", "update", "delete"] as const, [77, 19, 4]);
    // 3 percent: event_time came as a string, from the replay script that read the payload from a CSV.
    const eventSeconds = Math.floor(received / 1000) - int(random, 0, 3);
    const eventTime = index % 33 === 7 ? String(eventSeconds) : eventSeconds;
    const city = person.city;
    const doc: Record<string, unknown> = {
        _id: { $oid: objectIdAt(index, received) },
        aspect_type: aspect,
        event_time: eventTime,
        object_id: 12_403_318_842 - index * 13,
        object_type: "activity",
        owner_id: person.stravaAthleteId ?? 41_822_311,
        subscription_id: 284_105,
        received_at: { $date: iso(received) },
    };
    if (aspect === "update") doc.updates = pick(random, [{ title: note.text.split(",")[0] }, { type: note.sport }, { private: "true" }, { title: "Morning Run", type: "Run" }]);
    if (aspect !== "delete") {
        const hasLatLng = note.group.sport !== "WeightTraining" && random() < 0.86;
        doc.activity = {
            name: note.text.split(/[,:.]/)[0],
            sport_type: note.sport,
            distance: Math.round(note.distanceKm * 1000 * 10) / 10,
            moving_time: int(random, 900, 9_000),
            start_date: { $date: note.date },
            ...(hasLatLng ? { start_latlng: [Math.round((city.lat + normal(random) * 0.04) * 10_000) / 10_000, Math.round((city.lon + normal(random) * 0.05) * 10_000) / 10_000] } : {}),
            ...(random() < 0.9 ? { map: { id: `a${12_403_318_842 - index * 13}`, summary_polyline: "u{~vFvyys@fS]PeA~@oCjBkDdCiC~@q@" } } : {}),
            average_heartrate: random() < 0.7 ? Math.round(between(random, 118, 172) * 10) / 10 : null,
        };
    }
    const failed = random() < 0.05;
    doc.processing = { status: failed ? "failed" : aspect === "delete" ? "skipped" : "done", attempts: failed ? 5 : 1, ...(failed ? { error: "Cannot read properties of undefined (reading 'summary_polyline')" } : {}), took_ms: int(random, 40, 900) };
    return doc;
}

export type ShapeField = { path: string; presence: number; types: { type: string; share: number; count: number }[]; values: { kind: "histogram"; buckets: { label: string; count: number }[] } | { kind: "top"; values: { value: string; count: number }[] } | { kind: "timeline"; days: { day: string; count: number }[] } | { kind: "map"; points: [number, number][] } | { kind: "none" } };

/** The Schema picture of strava_webhooks_raw: every field of a sample of 1,000 documents, with its types and values. */
let shapeCache: ShapeField[] | null = null;
export function webhookShape(): ShapeField[] {
    if (shapeCache) return shapeCache;
    const sample = Array.from({ length: 1000 }, (_, i) => webhookDocument(i));
    const paths = new Map<string, { count: number; types: Map<string, number>; values: unknown[] }>();
    const typeOf = (value: unknown) => (value === null ? "null" : Array.isArray(value) ? "array" : typeof value === "object" && value !== null && "$date" in value ? "date" : typeof value === "object" && value !== null && "$oid" in value ? "objectId" : typeof value === "number" ? (Number.isInteger(value) ? "int" : "double") : typeof value);
    const walk = (doc: Record<string, unknown>, prefix: string) => {
        for (const [key, value] of Object.entries(doc)) {
            const path = prefix + key;
            const entry = paths.get(path) ?? { count: 0, types: new Map<string, number>(), values: [] as unknown[] };
            entry.count++;
            const type = typeOf(value);
            entry.types.set(type, (entry.types.get(type) ?? 0) + 1);
            entry.values.push(value);
            paths.set(path, entry);
            if (type === "object") walk(value as Record<string, unknown>, `${path}.`);
        }
    };
    sample.forEach((doc) => walk(doc, ""));
    shapeCache = [...paths.entries()].map(([path, entry]) => {
        const types = [...entry.types.entries()].map(([type, count]) => ({ type, count, share: count / entry.count })).sort((a, b) => b.count - a.count);
        const main = types[0].type;
        let values: ShapeField["values"] = { kind: "none" };
        if (path.endsWith("start_latlng")) values = { kind: "map", points: entry.values.filter(Array.isArray) as [number, number][] };
        else if (main === "date") {
            const counts = new Map<string, number>();
            for (const value of entry.values) {
                const day = String((value as { $date: string }).$date).slice(0, 10);
                counts.set(day, (counts.get(day) ?? 0) + 1);
            }
            values = { kind: "timeline", days: [...counts.entries()].sort().map(([day, count]) => ({ day, count })) };
        } else if (main === "int" || main === "double") {
            const numbers = entry.values.filter((value): value is number => typeof value === "number");
            const min = Math.min(...numbers);
            const max = Math.max(...numbers);
            const step = (max - min) / 12 || 1;
            const buckets = Array.from({ length: 12 }, (_, i) => ({ label: `${Math.round(min + i * step)}`, count: 0 }));
            for (const n of numbers) buckets[Math.min(11, Math.floor((n - min) / step))].count++;
            values = { kind: "histogram", buckets };
        } else if (main === "string" || main === "bool" || main === "boolean") {
            const counts = new Map<string, number>();
            for (const value of entry.values) counts.set(String(value), (counts.get(String(value)) ?? 0) + 1);
            values = { kind: "top", values: [...counts.entries()].sort((a, b) => b[1] - a[1]).slice(0, 6).map(([value, count]) => ({ value, count })) };
        }
        return { path, presence: entry.count / sample.length, types, values };
    });
    return shapeCache;
}

/** The aggregation of three stages, each with what it outputs (12.8.2). */
export const aggregation = [
    { stage: "$match", body: '{ "processing.status": "failed" }', output: 48, preview: [webhookDocument(24), webhookDocument(61)] },
    { stage: "$group", body: '{ "_id": "$owner_id", "failures": { "$sum": 1 }, "last": { "$max": "$received_at" } }', output: 19, preview: [{ _id: 48_213_377, failures: 9, last: { $date: iso(NOW - 3_600_000) } }, { _id: 41_822_311, failures: 6, last: { $date: iso(NOW - 9 * 3_600_000) } }] },
    { stage: "$sort", body: '{ "failures": -1 }', output: 19, preview: [{ _id: 48_213_377, failures: 9, last: { $date: iso(NOW - 3_600_000) } }, { _id: 41_822_311, failures: 6, last: { $date: iso(NOW - 9 * 3_600_000) } }, { _id: 88_102_947, failures: 4, last: { $date: iso(NOW - 26 * 3_600_000) } }] },
];

export const mongoIndexes = [
    { name: "_id_", keys: '{ "_id": 1 }', ops: 18_204, since: "28 Oct", bytes: 184_320 },
    { name: "received_at_-1", keys: '{ "received_at": -1 }', ops: 4_412, since: "28 Oct", bytes: 102_400 },
    { name: "owner_id_1_event_time_-1", keys: '{ "owner_id": 1, "event_time": -1 }', ops: 1_208, since: "28 Oct", bytes: 221_184 },
    { name: "processing.status_1", keys: '{ "processing.status": 1 }', ops: 211, since: "28 Oct", bytes: 61_440 },
    { name: "object_id_1", keys: '{ "object_id": 1 }', ops: 0, since: "28 Oct", bytes: 143_360 },
];
export const mongoExplain = { query: '{ "activity.sport_type": "TrailRun" }', stage: "COLLSCAN", docsExamined: 4_812, returned: 61, ms: 18, hint: "No index on activity.sport_type: the query reads every document." };

/** DynamoDB: the push tokens, by user and device (12.8.2). */
export const dynamoTable = {
    name: "fitfight-push-tokens",
    partitionKey: { name: "user_id", type: "S" },
    sortKey: { name: "device_id", type: "S" },
    indexes: [{ name: "by-token", partitionKey: "token", projection: "KEYS_ONLY", items: 2_914 }],
    items: 2_914,
    bytes: 1_204_118,
    capacity: "On demand",
    scanReadUnits: 148,
};
export function dynamoItems(userIndex: number): Record<string, unknown>[] {
    const person = people[userIndex % people.length];
    const random = seeded(userIndex * 41 + 9);
    return Array.from({ length: int(random, 1, 3) }, (_, i) => {
        const ios = i === 0 ? random() < 0.75 : random() < 0.5;
        return {
            user_id: person.id,
            device_id: ios ? `ios-${uuid(random).slice(0, 8).toUpperCase()}` : `android-${uuid(random).slice(0, 8)}`,
            token: ios ? Array.from({ length: 64 }, () => "0123456789abcdef"[int(random, 0, 15)]).join("") : `f${uuid(random).replace(/-/g, "").slice(0, 21)}:APA91b${uuid(random).replace(/-/g, "")}`,
            platform: ios ? "ios" : "android",
            app_version: pick(random, ["3.0.2", "3.0.1", "2.9.8"]),
            locale: person.city.country === "France" ? "fr-FR" : "en-GB",
            updated_at: iso(NOW - int(random, 0, 40) * DAY),
            ...(random() < 0.1 ? { invalid_since: iso(NOW - int(random, 1, 9) * DAY) } : {}),
        };
    });
}

/** Firestore: the old app's clubs, with members as a sub-collection (12.8.2, the columns). */
export const firestore = {
    collections: [
        { name: "clubs", documents: clubs.length },
        { name: "users_legacy", documents: 1_804 },
        { name: "invites", documents: 412 },
        { name: "app_config", documents: 3 },
    ],
    clubs: clubs.map((name, i) => {
        const random = seeded(i * 97 + 1);
        const members = people.filter((person) => person.club === name);
        return {
            id: name.toLowerCase().normalize("NFD").replace(/[̀-ͯ]/g, "").replace(/[^a-z0-9]+/g, "-").replace(/(^-|-$)/g, ""),
            fields: { name, city: cities.find((city) => name.includes(city.name))?.name ?? "Paris", founded: 2015 + int(random, 0, 10), visibility: random() < 0.7 ? "public" : "invite-only", owner: { __ref: `users_legacy/${(members[0] ?? people[i]).id}` }, createdAt: { __timestamp: iso(NOW - int(random, 300, 1_400) * DAY) }, tags: ["running", random() < 0.4 ? "trail" : "road"] },
            members: members.slice(0, 40).map((person) => ({ id: person.id, fields: { displayName: person.displayName, role: random() < 0.1 ? "captain" : "member", joinedAt: { __timestamp: person.createdAt } } })),
            subcollections: ["members", "events"],
        };
    }),
};

// Search (12.8.3): the app's Meilisearch, and an Elasticsearch in production ----------------------------------------

export const meiliIndexes = [
    { uid: "fighters", documents: 2_410, bytes: 3_204_118, updated: "Today 18:12", primaryKey: "id" },
    { uid: "fights", documents: 640, bytes: 412_004, updated: "Today 18:40", primaryKey: "id" },
];
export const meiliSettings = {
    rankingRules: ["words", "typo", "proximity", "attribute", "sort", "exactness"],
    searchableAttributes: ["name", "username", "club", "city", "bio"],
    filterableAttributes: ["city", "club", "sports"],
    sortableAttributes: ["created_at"],
    synonyms: { run: ["jog", "running"], bike: ["ride", "cycling", "vélo"], swim: ["swimming", "nage"], marathon: ["42k"] } as Record<string, string[]>,
    stopWords: ["the", "a", "de", "la", "le", "les", "du", "des", "et"],
    typoTolerance: { enabled: true, oneTypo: 5, twoTypos: 9, disableOnAttributes: ["username"] },
    /** The setting of "Compare": the same search with bio before name. */
    alternative: { searchableAttributes: ["bio", "name", "username", "club", "city"] },
};
export type FighterDoc = { id: string; name: string; username: string; city: string; club: string | null; sports: string[]; bio: string | null; created_at: string };
export function fighterDocs(): FighterDoc[] {
    return fighters().map((person) => ({ id: person.id, name: person.displayName, username: person.username, city: person.city.name, club: person.club, sports: person.sports, bio: person.bio, created_at: person.createdAt }));
}
export const searchExamples = ["canal runners", "trail lyon", "marathon paris", "canal runers", "swim annecy"];

export const elasticIndexes = [
    { name: "fights-v3", health: "green" as const, docs: 640, bytes: 1_204_331, primaries: 1, replicas: 1, unassigned: 0 },
    { name: "fighters-v7", health: "yellow" as const, docs: 2_410, bytes: 6_811_204, primaries: 3, replicas: 1, unassigned: 1, why: "1 replica of shard 2 is unassigned: the allocation filter keeps it off node es-2, and the other nodes already hold that shard." },
    { name: "activity-notes-2026.11", health: "green" as const, docs: 112_418, bytes: 88_204_118, primaries: 2, replicas: 1, unassigned: 0 },
    { name: ".kibana_8.17.0_001", health: "green" as const, docs: 1_211, bytes: 4_120_331, primaries: 1, replicas: 1, unassigned: 0, hidden: true },
];
export const elasticNodes = [
    { name: "es-0", role: "master, data", heap: 0.61, disk: 0.48, shards: 6 },
    { name: "es-1", role: "data", heap: 0.54, disk: 0.51, shards: 6 },
    { name: "es-2", role: "data", heap: 0.43, disk: 0.39, shards: 4 },
];
/** Elasticsearch's own `_explain` of one hit, as its tree (12.8.3). */
export const elasticExplain = {
    query: "canal runners",
    doc: "Canal Saint-Martin Runners",
    score: 11.842,
    tree: {
        value: 11.842,
        description: "sum of:",
        details: [
            { value: 7.211, description: 'weight(club:canal in 412) [PerFieldSimilarity], result of:', details: [{ value: 7.211, description: "score(freq=1.0), computed as boost * idf * tf from:", details: [{ value: 2.2, description: "boost" }, { value: 4.019, description: "idf, computed as log(1 + (N - n + 0.5) / (n + 0.5)) from: n = 41, N = 2410" }, { value: 0.816, description: "tf, computed as freq / (freq + k1 * (1 - b + b * dl / avgdl))" }] }] },
            { value: 4.631, description: 'weight(club:runners in 412) [PerFieldSimilarity], result of:', details: [{ value: 4.631, description: "score(freq=1.0), computed as boost * idf * tf from:", details: [{ value: 2.2, description: "boost" }, { value: 2.581, description: "idf: n = 182, N = 2410" }, { value: 0.816, description: "tf" }] }] },
        ],
    },
};

// Vectors (12.8.4): the Qdrant collection activity_notes ------------------------------------------------------------

export const qdrantCollection = {
    name: "activity_notes",
    points: 48_000,
    status: "green" as const,
    optimizerStatus: "ok",
    vectors: [
        { name: "note", size: 1536, distance: "Cosine", model: "text-embedding-3-small", foundIn: "web/lib/search/activity-notes.ts" },
        { name: "title", size: 384, distance: "Cosine", model: "all-MiniLM-L6-v2", foundIn: "workers/embed-titles.py" },
    ],
    payloadIndexes: [
        { field: "athlete_id", type: "integer", points: 48_000 },
        { field: "sport_type", type: "keyword", points: 48_000 },
        { field: "date", type: "datetime", points: 48_000 },
        { field: "distance_km", type: "float", points: 47_212 },
    ],
    shards: 2,
    replication: 1,
    segments: 8,
    diskBytes: 631_242_752,
    ramBytes: 310_378_496,
    hnsw: { m: 16, efConstruct: 100 },
    quantization: "Scalar, int8",
    /** The fast search against the exact one, on 100 sample points (12.8.4). */
    quality: { samples: 100, k: 10, found: 97, ef: 128, exactMs: 41.2, fastMs: 3.1, worst: [{ id: 30_412, found: 7 }, { id: 8_118, found: 8 }, { id: 41_007, found: 8 }] },
    sample: 20_000,
};

export type MapPoint = { id: number; x: number; y: number; group: number; sport: SportType; date: string; distanceKm: number; athleteId: number; text: string; duplicateOf?: number; broken?: "empty-text" | "zero-vector" | "no-source" };

/** The 20,000 sampled points of activity_notes, placed on the map with a fixed seed: the same picture on every reload. */
let mapCache: MapPoint[] | null = null;
export function mapPoints(): MapPoint[] {
    if (mapCache) return mapCache;
    const random = seeded(20_000);
    const points: MapPoint[] = [];
    for (let i = 0; i < 20_000 - 214; i++) {
        const note = activityNote(i);
        const group = noteGroups.indexOf(note.group);
        const scatter = random() < 0.035;
        const [cx, cy] = note.group.center;
        const [sx, sy] = note.group.spread;
        const u = normal(random) * sx;
        const v = normal(random) * sy;
        const cos = Math.cos(note.group.tilt);
        const sin = Math.sin(note.group.tilt);
        const x = scatter ? between(random, -0.95, 0.95) : cx + u * cos - v * sin;
        const y = scatter ? between(random, -0.9, 0.9) : cy + u * sin + v * cos;
        const person = people[note.athleteIndex];
        points.push({ id: 100_000 + i * 2 + 1, x, y, group, sport: note.sport, date: note.date, distanceKm: note.distanceKm, athleteId: person.stravaAthleteId ?? 41_822_311, text: note.text });
    }
    // 214 near duplicates: the webhook replay synced some activities twice, so the same note is stored again.
    for (let d = 0; d < 214; d++) {
        const original = points[Math.floor(random() * points.length)];
        points.push({ ...original, id: 900_000 + d, x: original.x + normal(random) * 0.0015, y: original.y + normal(random) * 0.0015, duplicateOf: original.id });
    }
    // Empty and broken points.
    [12, 4_081, 7_302, 9_944, 13_007, 15_550, 18_211].forEach((index) => (points[index] = { ...points[index], text: "", broken: "empty-text" }));
    [2_222, 16_016, 19_001].forEach((index) => (points[index] = { ...points[index], broken: "zero-vector", x: 0.004, y: -0.002 }));
    [5_150, 11_211, 14_141, 17_717, 3_333].forEach((index) => (points[index] = { ...points[index], broken: "no-source" }));
    mapCache = points;
    return points;
}

/** The search of the map, as a sentence, embedded with the project's model (12.8.4). */
export const vectorSearch = { text: "knee pain after long runs", model: "text-embedding-3-small", key: ".env.local · OPENAI_API_KEY", at: [-0.39, -0.2] as [number, number] };

/** The exact cosine score between two places of the map, made to agree with what the map shows: close points score high. */
export function similarity(a: { x: number; y: number }, b: { x: number; y: number }, salt = 0): number {
    const distance = Math.hypot(a.x - b.x, a.y - b.y);
    const noise = (seeded(Math.floor((a.x + b.x) * 1e6) + salt)() - 0.5) * 0.02;
    return Math.max(0.05, Math.min(0.999, 0.93 - distance * 1.15 + noise));
}

/** The searches the app logged this week, placed on the same map. Some land where no note is: the holes. */
export const appQueries = [
    { text: "knee pain after long runs", x: -0.39, y: -0.21, count: 41 },
    { text: "shin splints what to do", x: -0.36, y: -0.33, count: 18 },
    { text: "how to pace a half marathon", x: -0.55, y: -0.05, count: 22 },
    { text: "track workout ideas", x: -0.07, y: 0.5, count: 15 },
    { text: "easy ride heart rate", x: 0.42, y: 0.31, count: 9 },
    { text: "strength routine for runners", x: 0.16, y: -0.42, count: 27 },
    { text: "open water swim cold", x: 0.63, y: -0.21, count: 6 },
    { text: "what to eat before a long run", x: -0.78, y: 0.62, count: 33, hole: true },
    { text: "sleep and recovery", x: 0.82, y: 0.78, count: 19, hole: true },
    { text: "running with a stroller", x: 0.84, y: -0.74, count: 7, hole: true },
    { text: "hike near Geneva", x: -0.1, y: -0.68, count: 4 },
    { text: "walk to work steps", x: 0.06, y: 0.04, count: 12 },
];

/** A `vector` column in Postgres gets a Vectors tab (12.8.4). */
export const pgvector = { table: "strava_activities", column: "embedding", dimensions: 1536, withVector: 1_246_018, rows: 1_284_331, index: "strava_activities_embedding_idx", method: "HNSW", distance: "Cosine (vector_cosine_ops)", m: 16, efConstruction: 64, bytes: 2_431_647_744 };

// Files, for the viewer of section 16 ------------------------------------------------------------------------------

const csvRows = Array.from({ length: 120 }, (_, i) => dailyTotalRow(i));
export const sampleCsv = ["user_id,day,steps,distance_m,activities,updated_at", ...csvRows.map((row) => [row.user_id, row.day, row.steps, row.distance_m, row.activities, row.updated_at].join(","))].join("\n");
export const sampleJson = JSON.stringify(
    {
        report: "standings",
        month: "2026-10",
        generatedAt: "2026-11-01T03:12:44Z",
        fights: fights.slice(0, 3).map((fight) => ({ id: fight.id, name: fight.name, status: fight.status, members: fight.memberIds.length, standings: fight.memberIds.slice(0, 4).map((id, index) => ({ rank: index + 1, user: personById.get(id)?.username, steps: 212_000 - index * 14_211 })) })),
    },
    null,
    2,
);
export const sampleText = "FitFight exports\n================\n\nNightly jobs write here at 03:00 Paris time.\n\nexports/YYYY/MM/daily-totals-YYYY-MM-DD.csv     one row per person and day\nexports/YYYY/MM/daily-totals-YYYY-MM-DD.parquet the same, for the warehouse\nexports/YYYY/MM/standings-report-YYYY-MM.pdf    the monthly report sent to clubs\nbackups/postgres/                               weekly pg_dump, kept 2 years\n\nOld exports move to Glacier after 180 days. Ask before restoring one: it takes hours.\n";

export type PreviewFile = { id: string; name: string; path: string; kind: "image" | "video" | "pdf" | "json" | "csv" | "parquet" | "text" | "base64-image" | "big"; type: string; size: number; src?: string; text?: string; width?: number; height?: number; seconds?: number; pages?: number; from: string };
export const previewFiles: PreviewFile[] = [
    { id: "image", name: "a3f9e1c2.png", path: "avatars/a3f9e1c2-5b7d-4e8a-9c1f-2d6b8e0f4a71.png", kind: "image", type: "image/png", size: 82_118, src: previewAssets.avatars[0], width: 640, height: 640, from: "fitfight-media" },
    { id: "video", name: "intro.mp4", path: "group-images/4c1e9b2a/intro.mp4", kind: "video", type: "video/mp4", size: 18_204_331, src: previewAssets.video, width: 1280, height: 720, seconds: 12, from: "fitfight-media" },
    { id: "pdf", name: "standings-report-2026-10.pdf", path: "exports/2026/10/standings-report-2026-10.pdf", kind: "pdf", type: "application/pdf", size: 1_204_331, src: previewAssets.pdf, pages: 3, from: "fitfight-exports" },
    { id: "json", name: "standings-report-2026-10.json", path: "exports/2026/10/standings-report-2026-10.json", kind: "json", type: "application/json", size: 4_812_004, text: sampleJson, from: "fitfight-exports" },
    { id: "csv", name: "daily-totals-2026-11-14.csv", path: "exports/2026/11/daily-totals-2026-11-14.csv", kind: "csv", type: "text/csv", size: 2_118_402, text: sampleCsv, from: "fitfight-exports" },
    { id: "parquet", name: "daily-totals-2026-11-14.parquet", path: "exports/2026/11/daily-totals-2026-11-14.parquet", kind: "parquet", type: "application/vnd.apache.parquet", size: 441_207, from: "fitfight-exports" },
    { id: "text", name: "README.txt", path: "README.txt", kind: "text", type: "text/plain", size: 1_402, text: sampleText, from: "fitfight-exports" },
    { id: "base64", name: "thumbnail", path: "group_images.thumbnail, row 1", kind: "base64-image", type: "image/png", size: 517, text: inlineThumbnail, width: 72, height: 48, from: "Postgres, Local" },
    { id: "big", name: "backup-events-2026-10.ndjson", path: "exports/2026/10/backup-events-2026-10.ndjson", kind: "big", type: "application/x-ndjson", size: 1_811_204_331, text: Array.from({ length: 60 }, (_, i) => JSON.stringify(eventsPreview[i % eventsPreview.length])).join("\n"), from: "fitfight-exports" },
];
/** The rows of the Parquet export, read with its schema, for the grid. */
export const parquetSchema = [
    { name: "user_id", type: "BYTE_ARRAY (UTF8)" },
    { name: "day", type: "INT32 (DATE)" },
    { name: "steps", type: "INT32" },
    { name: "distance_m", type: "DOUBLE" },
    { name: "activities", type: "INT32" },
    { name: "updated_at", type: "INT64 (TIMESTAMP_MICROS)" },
];
export const parquetRows = csvRows;

// With the agents (12.4) ------------------------------------------------------------------------------------------

export type AgentTag = { kind: "structure" | "rows" | "redis-key" | "object" | "job" | "chart" | "shape" | "points" | "query"; label: string; detail: string };
export const agentTags: AgentTag[] = [
    { kind: "structure", label: "fights: structure", detail: "The CREATE statement, 13 columns, 3 indexes, 3 policies" },
    { kind: "rows", label: "fight_members: 20 rows", detail: "As a Markdown table, from Local" },
    { kind: "redis-key", label: "session:8f2c1a7e: hash, 14 fields", detail: "From Upstash Redis" },
    { kind: "object", label: "avatars/a3f9e1c2.png", detail: "image/png, 82 KB, a link signed for 1 hour" },
    { kind: "job", label: "strava-sync job 184213: failed", detail: "Its error, its stack and its data" },
    { kind: "chart", label: "Chart: active fighters per day", detail: "The query and 90 rows" },
    { kind: "shape", label: "strava_webhooks_raw: event_time, 3% strings", detail: "The shape of the field and 33 documents" },
    { kind: "points", label: "activity_notes: 38 points", detail: "A lasso on the map, with their payloads" },
];
/** The vendor of the model of the workspace, named before Production rows go to it (12.4). */
export const modelVendor = { model: "Opus 5.5", vendor: "Anthropic" };
/** An agent asks to run a read-only query; the chat shows this card (question 4 of 12.11). */
export const agentQueryApprovals = [
    { chat: "Why do Strava jobs fail?", connection: "pg-local", sql: "SELECT id, sport_type, raw->'map' IS NULL AS no_map\nFROM strava_activities\nWHERE raw->>'private' = 'true'\nORDER BY start_date DESC\nLIMIT 50;", rows: 50, cost: null as string | null },
    { chat: "Admin charts", connection: "bigquery", sql: "SELECT DATE(event_timestamp) AS day, COUNT(DISTINCT user_id) AS active\nFROM `fitfight-analytics.product.events`\nWHERE DATE(event_timestamp) >= '2026-08-17'\nGROUP BY day ORDER BY day;", rows: 90, cost: "reads 4.2 GB, about 3 cents" as string | null },
    { chat: "Why do Strava jobs fail?", connection: "pg-prod", sql: "SELECT count(*) FROM strava_activities WHERE raw->>'private' = 'true';", rows: 1, cost: null as string | null },
];

// Connection settings (12.1, 12.7, 12.8) --------------------------------------------------------------------------

export const connectionSettings: Record<string, { readOnlyUser?: string; readOnlySource?: string; costCap?: number; splitter?: string; nameGroups?: boolean; learned?: { tables: number; columns: number; values: number; since: string }; timeout?: number }> = {
    "pg-local": { readOnlyUser: "fitfight_readonly", readOnlySource: ".env.local · DATABASE_READONLY_URL", learned: { tables: 8, columns: 41, values: 12, since: "28 Oct" }, timeout: 30 },
    "pg-prod": { readOnlyUser: "fitfight_readonly", readOnlySource: ".env.production · DATABASE_READONLY_URL", learned: { tables: 6, columns: 22, values: 0, since: "3 Nov" }, timeout: 30 },
    "redis-upstash": { readOnlyUser: "KV_REST_API_READ_ONLY_TOKEN", readOnlySource: ".env.local · KV_REST_API_READ_ONLY_TOKEN", splitter: ":" },
    bigquery: { readOnlyUser: "analytics-reader (BigQuery Data Viewer)", costCap: 10 * 1024 ** 3, learned: { tables: 3, columns: 9, values: 2, since: "6 Nov" } },
    qdrant: { readOnlyUser: "read-only API key", readOnlySource: ".env.local · QDRANT_READ_ONLY_KEY", nameGroups: true },
    mongo: { readOnlyUser: "ingest_reader", readOnlySource: ".env.local · MONGODB_READONLY_URI" },
    meili: { readOnlyUser: "search key", readOnlySource: ".env.local · MEILI_SEARCH_KEY" },
};
