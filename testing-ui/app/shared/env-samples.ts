// The env files of the fake projects, to try the env view (app/variants/v11-env.tsx). Every value is fake.
// Each one tries a way people write them: headings and notes (.env.local), a template with placeholders
// (.env.example), what `vercel env pull` writes, sorted and quoted with no heading (.env.production),
// `export` lines (voice agent) and a bare list (blend). The keys match the Data area's connections.

/** FitFight's web app: the files every FitFight branch has. */
export const fitfightEnv: Record<string, string> = {
    "web/.env.local": `# FitFight web, on this Mac. Each workspace gets a copy (Files to copy: .env*).
# Never commit it: .gitignore has .env*.local.

# App
NEXT_PUBLIC_APP_URL=http://localhost:3000
LOG_LEVEL=debug # info in production
CRON_SECRET=cron_FAKE-7f3c9a1e5b2d8f4a6c0e9b1d
INVITES_PER_HOUR=40

# Supabase, the local stack (supabase start)
NEXT_PUBLIC_SUPABASE_URL=http://127.0.0.1:54321
NEXT_PUBLIC_SUPABASE_ANON_KEY=eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJyb2xlIjoiYW5vbiIsImZha2UiOnRydWV9.FAKE-signature-anon-00000000
SUPABASE_SERVICE_ROLE_KEY=eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJyb2xlIjoic2VydmljZV9yb2xlIiwiZmFrZSI6dHJ1ZX0.FAKE-signature-service-0000
DATABASE_URL=postgresql://postgres:postgres@127.0.0.1:54322/postgres

# Cache, rate limits and jobs
UPSTASH_REDIS_REST_URL=https://eu1-stirring-falcon-41822.upstash.io
UPSTASH_REDIS_REST_TOKEN=AaPeASQgFAKE00000000000000000000000000000000000000
REDIS_URL=rediss://default:FAKEpassword0000@eu1-stirring-falcon-41822.upstash.io:6379
QSTASH_URL=https://qstash.upstash.io
QSTASH_TOKEN=eyJVc2VySUQiOiJGQUtFIiwiUGFzc3dvcmQiOiJGQUtFIn0=
# Signs the calls QStash makes to /api/jobs. Two keys, so one can rotate.
QSTASH_CURRENT_SIGNING_KEY=sig_FAKE-current-000000000000000000
QSTASH_NEXT_SIGNING_KEY=sig_FAKE-next-000000000000000000000

# Group pictures and exports
R2_ACCOUNT_ID=7d1c3f0a9b2e4d5f8a6c1b0e9d8f7a6c
R2_ACCESS_KEY_ID=FAKE0000000000000000F3QA
R2_SECRET_ACCESS_KEY=FAKE-r2-secret-000000000000000000000000000000000
R2_BUCKET=fitfight-group-images
R2_PUBLIC_URL=https://images.fitfight.app

# Raw step data and search
MONGODB_URI=mongodb+srv://ingest:FAKEpassword@fitfight-raw.x7qpl.mongodb.net/fitfight_raw?retryWrites=true&w=majority
QDRANT_URL=https://3f9c1a2e-7b44-4d0e-9a1d-5c2b8e6f0a13.eu-central-1-0.aws.cloud.qdrant.io:6333
QDRANT_API_KEY=FAKE-qdrant-000000000000000000000000000
GOOGLE_APPLICATION_CREDENTIALS=./secrets/analytics-reader.json
BIGQUERY_DATASET=fitfight_analytics

# AI coach
OPENAI_API_KEY=sk-proj-FAKE-000000000000000000000000000000000000000
OPENAI_MODEL=gpt-5-mini
ANTHROPIC_API_KEY=sk-ant-api03-FAKE-0000000000000000000000000000000

# Strava
STRAVA_CLIENT_ID=118204
STRAVA_CLIENT_SECRET=FAKE00000000000000000000000000000000000ab
STRAVA_WEBHOOK_VERIFY_TOKEN=fitfight-local

# Payments, test mode
STRIPE_SECRET_KEY=sk_test_FAKE-51PqRs-000000000000000000000000000000000
NEXT_PUBLIC_STRIPE_PUBLISHABLE_KEY=pk_test_FAKE-51PqRs-0000000000000000000000000000000
# STRIPE_WEBHOOK_SECRET=whsec_FAKE-000000000000000000000000000 # only with stripe listen

# Push to the iPhone app
APNS_KEY_ID=FAKE7Q2K9M
APNS_TEAM_ID=FAKE4R8T2N
APNS_PRIVATE_KEY="-----BEGIN PRIVATE KEY-----
MIGTAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBHkwdwIBAQQgFAKEFAKEFAKEFAKE
FAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKEoAoGCCqGSM49AwEHoUQDQgAEFAKEFAKE
FAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKE
-----END PRIVATE KEY-----"

# Product analytics and errors
NEXT_PUBLIC_POSTHOG_KEY=phc_FAKE000000000000000000000000000000000000
NEXT_PUBLIC_POSTHOG_HOST=https://eu.i.posthog.com
SENTRY_DSN=https://FAKE0000000000000000000000000000@o4508123.ingest.de.sentry.io/4508124
SENTRY_AUTH_TOKEN=sntrys_FAKE-000000000000000000000000000

# To try the app on the phone over Wi-Fi. Set again, so this one wins.
NEXT_PUBLIC_APP_URL=http://fitfight.local:3000
`,
    "web/.env.example": `# FitFight web: every variable the app reads. Copy it to .env.local and fill it in.
# Placeholders only. Never a real key in this file.

# App
NEXT_PUBLIC_APP_URL=http://localhost:3000
LOG_LEVEL=info
CRON_SECRET=
INVITES_PER_HOUR=40

# Supabase: supabase start prints these
NEXT_PUBLIC_SUPABASE_URL=http://127.0.0.1:54321
NEXT_PUBLIC_SUPABASE_ANON_KEY=
SUPABASE_SERVICE_ROLE_KEY=
DATABASE_URL=postgresql://postgres:postgres@127.0.0.1:54322/postgres

# Cache, rate limits and jobs (Upstash console)
UPSTASH_REDIS_REST_URL=
UPSTASH_REDIS_REST_TOKEN=
REDIS_URL=
QSTASH_URL=https://qstash.upstash.io
QSTASH_TOKEN=
QSTASH_CURRENT_SIGNING_KEY=
QSTASH_NEXT_SIGNING_KEY=

# Group pictures and exports (Cloudflare R2)
R2_ACCOUNT_ID=
R2_ACCESS_KEY_ID=
R2_SECRET_ACCESS_KEY=
R2_BUCKET=fitfight-group-images
R2_PUBLIC_URL=https://images.fitfight.app

# Raw step data and search
MONGODB_URI=
QDRANT_URL=
QDRANT_API_KEY=
GOOGLE_APPLICATION_CREDENTIALS=./secrets/analytics-reader.json
BIGQUERY_DATASET=fitfight_analytics

# AI coach
OPENAI_API_KEY=
OPENAI_MODEL=gpt-5-mini
ANTHROPIC_API_KEY=

# Strava: strava.com/settings/api
STRAVA_CLIENT_ID=
STRAVA_CLIENT_SECRET=
STRAVA_WEBHOOK_VERIFY_TOKEN=

# Payments: the test keys of the Stripe dashboard
STRIPE_SECRET_KEY=sk_test_...
STRIPE_WEBHOOK_SECRET=whsec_...
NEXT_PUBLIC_STRIPE_PUBLISHABLE_KEY=pk_test_...

# Email: invites and the weekly results
RESEND_API_KEY=re_...
EMAIL_FROM="FitFight <fights@fitfight.app>"

# Push to the iPhone app
APNS_KEY_ID=
APNS_TEAM_ID=
APNS_PRIVATE_KEY=

# Product analytics and errors
NEXT_PUBLIC_POSTHOG_KEY=
NEXT_PUBLIC_POSTHOG_HOST=https://eu.i.posthog.com
SENTRY_DSN=
SENTRY_AUTH_TOKEN=
`,
    // As vercel env pull writes it: sorted by name, every value quoted, the line breaks of a value written as \n.
    "web/.env.production": `# Created by Vercel CLI
ANTHROPIC_API_KEY="sk-ant-api03-FAKE-prod-000000000000000000000000000"
APNS_KEY_ID="FAKE7Q2K9M"
APNS_PRIVATE_KEY="-----BEGIN PRIVATE KEY-----\\nMIGTAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBHkwdwIBAQQgFAKEFAKEFAKEFAKE\\nFAKEFAKEFAKEFAKEFAKEFAKEFAKEFAKEoAoGCCqGSM49AwEHoUQDQgAEFAKEFAKE\\n-----END PRIVATE KEY-----"
APNS_TEAM_ID="FAKE4R8T2N"
AWS_ACCESS_KEY_ID="AKIAIOSFODNN7EXAMPLE"
AWS_REGION="eu-west-3"
AWS_SECRET_ACCESS_KEY="FAKE/wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY"
BIGQUERY_DATASET="fitfight_analytics"
CRON_SECRET="cron_FAKE-prod-000000000000000000000"
DATABASE_URL="postgresql://postgres.qkzxjrbmhwtvplefgnsa:FAKEpassword@aws-0-eu-central-1.pooler.supabase.com:6543/postgres?pgbouncer=true"
DIRECT_URL="postgresql://postgres.qkzxjrbmhwtvplefgnsa:FAKEpassword@db.qkzxjrbmhwtvplefgnsa.supabase.co:5432/postgres"
ELASTIC_API_KEY="FAKE00000000000000000000Rw=="
ELASTIC_CLOUD_ID="fitfight-search:ZXVyb3BlLXdlc3QxLmdjcC5jbG91ZC5lcy5pbyRGQUtFJEZBS0U="
EXPORTS_BUCKET="fitfight-exports"
GOOGLE_APPLICATION_CREDENTIALS="./secrets/analytics-reader.json"
INVITES_PER_HOUR="40"
LOG_LEVEL="info"
MONGODB_URI="mongodb+srv://ingest:FAKEprod@fitfight-raw.x7qpl.mongodb.net/fitfight_raw?retryWrites=true&w=majority"
NEXT_PUBLIC_APP_URL="https://fitfight.app"
NEXT_PUBLIC_POSTHOG_HOST="https://eu.i.posthog.com"
NEXT_PUBLIC_POSTHOG_KEY="phc_FAKE000000000000000000000000000000000000"
NEXT_PUBLIC_STRIPE_PUBLISHABLE_KEY="pk_live_FAKE-51PqRs-0000000000000000000000000000000"
NEXT_PUBLIC_SUPABASE_ANON_KEY="eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJyb2xlIjoiYW5vbiIsInByb2QiOnRydWV9.FAKE-signature-prod-anon-0000"
NEXT_PUBLIC_SUPABASE_URL="https://qkzxjrbmhwtvplefgnsa.supabase.co"
OPENAI_API_KEY="sk-proj-FAKE-prod-00000000000000000000000000000000000"
QDRANT_API_KEY="FAKE-qdrant-prod-000000000000000000000000"
QDRANT_URL="https://3f9c1a2e-7b44-4d0e-9a1d-5c2b8e6f0a13.eu-central-1-0.aws.cloud.qdrant.io:6333"
QSTASH_CURRENT_SIGNING_KEY="sig_FAKE-prod-current-0000000000000"
QSTASH_NEXT_SIGNING_KEY="sig_FAKE-prod-next-000000000000000000"
QSTASH_TOKEN="eyJVc2VySUQiOiJGQUtFLVBST0QiLCJQYXNzd29yZCI6IkZBS0UifQ=="
QSTASH_URL="https://qstash.upstash.io"
R2_ACCESS_KEY_ID="FAKE0000000000000000F3QA"
R2_ACCOUNT_ID="7d1c3f0a9b2e4d5f8a6c1b0e9d8f7a6c"
R2_BUCKET="fitfight-group-images"
R2_PUBLIC_URL="https://images.fitfight.app"
R2_SECRET_ACCESS_KEY="FAKE-r2-prod-secret-0000000000000000000000000000"
REDIS_URL="rediss://default:FAKEprod0000@eu1-stirring-falcon-41822.upstash.io:6379"
RESEND_API_KEY="re_FAKE-prod-0000000000000000000000000"
SENTRY_AUTH_TOKEN="sntrys_FAKE-prod-0000000000000000000000"
SENTRY_DSN="https://FAKE0000000000000000000000000000@o4508123.ingest.de.sentry.io/4508124"
SQS_DLQ_URL="https://sqs.eu-west-3.amazonaws.com/418295730061/fitfight-exports-dlq"
STRAVA_CLIENT_ID="118204"
STRAVA_CLIENT_SECRET="FAKE00000000000000000000000000000000prod"
STRAVA_WEBHOOK_VERIFY_TOKEN="FAKE-prod-verify-0000000000"
STRIPE_SECRET_KEY="sk_live_FAKE-51PqRs-000000000000000000000000000000000"
STRIPE_WEBHOOK_SECRET="whsec_FAKE-prod-000000000000000000000000"
SUPABASE_SERVICE_ROLE_KEY="eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJyb2xlIjoic2VydmljZV9yb2xlIiwicHJvZCI6dHJ1ZX0.FAKE-signature-prod-service"
UPSTASH_REDIS_REST_TOKEN="AaPeASQgFAKEprod000000000000000000000000000000000"
UPSTASH_REDIS_REST_URL="https://eu1-stirring-falcon-41822.upstash.io"
VERCEL="1"
VERCEL_ENV="production"
VERCEL_GIT_COMMIT_REF="main"
VERCEL_URL=""
`,
};

/** The voice agent: `export` on each line, so the shell can source it too, and no heading. */
export const voiceEnv = `export PORT=8080
export PUBLIC_URL=https://calls.voice-agent.fr
export TWILIO_ACCOUNT_SID=ACFAKE00000000000000000000000000
export TWILIO_AUTH_TOKEN=FAKE0000000000000000000000000000
export TWILIO_PHONE_NUMBER=+33970000000
export DEEPGRAM_API_KEY=FAKE00000000000000000000000000000000000ab
export DEEPGRAM_MODEL=nova-3 # French and English in one stream
export ELEVENLABS_API_KEY=sk_FAKE000000000000000000000000000000000000000
export ELEVENLABS_VOICE_FR=FAKEvoiceFR000000000
export ELEVENLABS_VOICE_EN=FAKEvoiceEN000000000
export OPENAI_API_KEY=sk-proj-FAKE-voice-000000000000000000000000000
export DATABASE_URL=postgresql://voice:FAKEpassword@51.159.10.42:5432/calls?sslmode=require
export SCW_ACCESS_KEY=SCWFAKE0000000000000
export SCW_SECRET_KEY=FAKE0000-0000-0000-0000-000000000000
export SCW_DEFAULT_PROJECT_ID=FAKE0000-1111-2222-3333-444444444444
export SCW_DEFAULT_REGION=fr-par
export COCKPIT_URL=https://FAKE0000-1111-2222-3333-444444444444.metrics.cockpit.fr-par.scw.cloud
export COCKPIT_TOKEN=FAKE-cockpit-000000000000000000000000000
export GRIB_CACHE_DIR=./data/grib
export GRIB_SOURCE=https://nomads.ncep.noaa.gov/pub/data/nccf/com/gfs/prod
export CALLER_LOG=off # never log a caller's number
`;

/** Blend: a bare list, in the order it was typed. */
export const blendEnv = `DATABASE_URL=postgres://blend:FAKEpassword@10.0.0.12:5432/blend
GPU_URL=http://gpu-1.internal:8188
STRIPE_SECRET_KEY=sk_test_FAKE-blend-0000000000000000000000000
GPU_TOKEN=FAKE-gpu-0000000000000000000000
WORKER_CONCURRENCY=4
S3_ENDPOINT=https://s3.fr-par.scw.cloud
FAL_KEY=FAKE0000-0000-0000-0000-000000000000:FAKE0000000000000000000000000000
LEASE_SECONDS=120
S3_BUCKET=blend-renders
STRIPE_WEBHOOK_SECRET=whsec_FAKE-blend-000000000000000000
S3_ACCESS_KEY_ID=SCWFAKE0000000000000
REPLICATE_API_TOKEN=r8_FAKE00000000000000000000000000000000
S3_SECRET_ACCESS_KEY=FAKE0000-0000-0000-0000-000000000000
RESEND_API_KEY=re_FAKE-blend-00000000000000000
SENTRY_DSN=https://FAKE00000000000000000000000000@o4508999.ingest.de.sentry.io/4509000
NODE_ENV=development
PORT=3001
`;
