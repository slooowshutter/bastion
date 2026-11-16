// node test.js: every branch catches its own example, and the lines below give the right kind.
const { branches, classify } = require("./patterns.js");

const fails = [];

// 1. No dead branch: each example must hit its own branch, not an earlier one.
for (const b of branches) {
    const hit = classify(b.eg);
    if (!hit || hit.name !== b.name) fails.push(`${b.name}: "${b.eg}" hit ${hit ? hit.name : "nothing"}`);
}

// 2. Lines from real projects, and the kind each must give (null: no data store).
const cases = [
    ["DATABASE_URL=postgresql://postgres:pw@db.abcd.supabase.co:5432/postgres", "postgres"],
    ["SUPABASE_DIRECT_DB_URL=postgresql://postgres:pw@db.abcd.supabase.co:5432/postgres", "postgres"],
    ["OLD_POSTGRES_URL=postgres://default:pw@ep-x-pooler.us-east-1.aws.neon.tech:5432/verceldb", "postgres"],
    ["beta2_URL_NON_POOLING=postgres://default:pw@ep-x.us-east-1.aws.neon.tech:5432/verceldb", "postgres"],
    ["authdrizzle_PRISMA_URL=postgres://default:pw@ep-x-pooler.aws.neon.tech/verceldb?pgbouncer=true", "postgres"],
    ["MYPLAYGROUND_POSTGRES_PASSWORD=abc", "postgres"],
    ["RAW_SQL_USER_POSTGRES_USERNAME=reader", "postgres"],
    ["POSTGRES_DEV_TEST_USER=default", "postgres"],
    ["export PGHOST=localhost", "postgres"],
    ['  "DATABASE_URL": "postgres://app@localhost/app",', "postgres"],
    ["      - DATABASE_URL=postgres://app:pw@db:5432/app", "postgres"],
    ["spring.datasource.url: jdbc:postgresql://localhost:5432/app", "postgres"],
    ["SPRING_R2DBC_URL=r2dbc:pool:postgresql://localhost/app", "postgres"],
    ["DATABASE_URL=postgresql+asyncpg://app:pw@localhost/app", "postgres"],
    ['DATABASE_URL="prisma+postgres://accelerate.prisma-data.net/?api_key=x"', "postgres"],
    ["DB_CONNECTION=pgsql", "postgres"],
    ["DATABASE_URL=${SUPABASE_DB_URL}", "db"],
    ["DB_HOST=127.0.0.1", "db"],
    ["DATABASE_HOST=aws.connect.psdb.cloud", "mysql"],
    ["REDIS_URL=redis://localhost:6379", "redis"],
    ["KV_URL=rediss://default:pw@x.upstash.io:6379", "redis"],
    ["UPSTASH_REDIS_REST_URL=https://eu1-x.upstash.io", "redis"],
    ["EU_UPSTASH_REDIS_REST_TOKEN=AX4kAAIjcDE", "redis"],
    ["KV_REST_API_READ_ONLY_TOKEN=Ag4k", "redis"],
    ["CLOUD_REDIS_URL=redis-12345.c1.us-east-1-3.ec2.redns.redis-cloud.com:12345", "redis"],
    ["CLOUD_REDIS_PASSWORD=pw", "redis"],
    ["CHROMA_HOST=api.trychroma.com", "chroma"],
    ["CHROMA_DATABASE=main", "chroma"],
    ["NEXT_PUBLIC_SUPABASE_URL=https://abcd.supabase.co", "supabase"],
    ["NEXT_PUBLIC_SUPABASE_ANON_KEY=eyJhbGci", "supabase"],
    ["SUPABASE_SECRET_KEY=sb_secret_abc", "supabase"],
    ["SUPABASE_TEST_SERVICE_KEY=abc", "supabase"],
    ["MONGODB_URI=mongodb+srv://u:pw@c0.x.mongodb.net/app?retryWrites=true", "mongodb"],
    ["AWS_REGION=eu-west-3", "aws"],
    ["S3_BUCKET=uploads", "s3"],
    ["R2_SECRET_ACCESS_KEY=abc", "s3"],
    ["CLOUDFLARE_R2_ENDPOINT=https://abc.r2.cloudflarestorage.com", "s3"],
    ["image: postgres:16-alpine", "postgres"],
    ["    image: pgvector/pgvector:pg16", "postgres"],
    ["    image: docker.elastic.co/elasticsearch/elasticsearch:8.15.0", "elasticsearch"],
    ["    image: mcr.microsoft.com/mssql/server:2022-latest", "sqlserver"],
    ["    image: redis/redis-stack:latest", "redis"],
    ['  provider = "postgresql"', "postgres"],
    ['  dialect: "sqlite",', "sqlite"],
    ["DATABASE_URL=file:./prisma/dev.db", "sqlite"],
    ["DATABASE_URL=libsql://app-marc.turso.io", "sqlite"],
    ["# DATABASE_URL=postgres://commented", null],
    ["NEXT_PUBLIC_POSTHOG_HOST=https://us.i.posthog.com", null],
    ["POSTHOG_HOST=https://eu.i.posthog.com", null],
    ["NEXT_PUBLIC_APP_URL=http://localhost:3000", null],
    ["FITFIGHT_APP_URL=https://fitfight.app", null],
    ["STRIPE_REDIRECT_URL=https://fitfight.app/billing", null],
    ["NGROK_URL=https://abc.ngrok-free.app", null],
    ["VERCEL_AI_GATEWAY_BASE_URL=https://ai-gateway.vercel.sh/v1", null],
    ["SENTRY_DSN=https://abc@o1.ingest.sentry.io/2", "ignore"],
    ["QSTASH_URL=https://qstash.upstash.io", "ignore"],
    ["SUPABASE_CRON_WEBHOOK_SECRET=abc", null],
    ["OPENAI_API_KEY=sk-abc", null],
    ["STRIPE_SECRET_KEY=sk_live_abc", null],
    ["NODE_ENV=production", null],
    ["PORT=5432", null],
    ["GOOGLE_CLIENT_SECRET=abc", null],
    ["NEXTAUTH_URL=http://localhost:3000", null],
    ["PGADMIN_DEFAULT_EMAIL=me@example.com", null],
    ["      - pgdata:/var/lib/postgresql/data", null],
    ["FAKEDB_PASSWORD=abc", "db"],
    ["MYDATABASE_HOST=10.0.0.4", "db"],
    ["DATABASE_URL=", null],
    ['DATABASE_URL=""', null],
];
for (const [line, want] of cases) {
    const hit = classify(line);
    const got = hit ? hit.kind : null;
    if (got !== want) fails.push(`"${line}" gave ${got} (${hit ? hit.name : "-"}), want ${want}`);
}

if (fails.length) {
    console.error(fails.join("\n"));
    console.error(`\n${fails.length} failed`);
    process.exit(1);
}
console.log(`ok: ${branches.length} branches each catch their example, ${cases.length} real lines give the right kind`);
