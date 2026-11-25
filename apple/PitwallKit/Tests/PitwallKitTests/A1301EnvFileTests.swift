import Foundation
import Testing

@testable import PitwallKit

// Card A1301. The reader of env files against the web's own cases: testing-ui/app/shared/env-file.ts and
// env-detect.ts, and the checks of testing-ui/tests/env/env-view.mjs. Every expected value here is what the web's
// code answers for the same text (run with Node on 22 Nov). The values are made up.

/// The web's `web/.env.local` of FitFight (app/shared/env-samples.ts).
let a1301Local = #"""
    # FitFight web, on this Mac. Each workspace gets a copy (Files to copy: .env*).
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

    """#

/// The web's `web/.env.example` of FitFight.
let a1301Example = #"""
    # FitFight web: every variable the app reads. Copy it to .env.local and fill it in.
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

    """#

/// What the web reads as dotenv does: the cases of `parseEnv` and `readValue`.
private let a1301Edge = #"""
    # ==== Edge cases ====
    # what the parser must read as dotenv does
    export EXPORTED=yes
    QUOTED="two words" # a note
    SINGLE='it''s'
    MULTI="line one
    line two
    line three"
    BACKTICK=`tick
    tock`
    ESCAPED="a\nb \"q\""
    UNCLOSED="never closed
    NEXT=after
    SPACED   =   value with spaces   # trailing note
    NOHASH=abc#def
    EMPTY=
    DUP=first
    DUP=second
    # DUP=third
    #OFF_KEY=value
    # lower=prose stays prose
    garbage line without equals

    ## Second heading
    # detail of the heading
    # more detail

    # a doc line
    DOCUMENTED=1

    """#

private func a1301Var(_ vars: [EnvVar], _ key: String, line: Int? = nil) throws -> EnvVar {
    try #require(vars.first { $0.key == key && (line == nil || $0.line == line) }, "no \(key)")
}

@Test func a1301_parseEnvReadsAsDotenvDoes() throws {
    let (vars, sections) = EnvFile.parseEnv(a1301Edge)
    #expect(sections == [
        EnvSection(title: "Edge cases", detail: "what the parser must read as dotenv does"),
        EnvSection(title: "Second heading", detail: "detail of the heading more detail"),
        EnvSection(title: "a doc line", detail: ""),
    ])
    // `export`, a quoted value with a comment after it, single quotes that stop at the first quote.
    #expect(try a1301Var(vars, "EXPORTED") == EnvVar(line: 3, end: 3, key: "EXPORTED", value: "yes", section: "Edge cases"))
    #expect(try a1301Var(vars, "QUOTED") == EnvVar(line: 4, end: 4, key: "QUOTED", value: "two words", note: "a note", section: "Edge cases"))
    #expect(try a1301Var(vars, "SINGLE").value == "it")
    // Double quotes and backticks run over several lines; the escapes of double quotes are read.
    #expect(try a1301Var(vars, "MULTI") == EnvVar(line: 6, end: 8, key: "MULTI", value: "line one\nline two\nline three", section: "Edge cases"))
    #expect(try a1301Var(vars, "BACKTICK") == EnvVar(line: 9, end: 10, key: "BACKTICK", value: "tick\ntock", section: "Edge cases"))
    #expect(try a1301Var(vars, "ESCAPED").value == "a\nb \"q\"")
    // A quote that never closes is the value as written, and the next line is a key again.
    #expect(try a1301Var(vars, "UNCLOSED").value == "\"never closed")
    #expect(try a1301Var(vars, "NEXT").line == 13)
    // " #" starts a comment; a "#" inside a word does not.
    #expect(try a1301Var(vars, "SPACED") == EnvVar(line: 14, end: 14, key: "SPACED", value: "value with spaces", note: "trailing note", section: "Edge cases"))
    #expect(try a1301Var(vars, "NOHASH").value == "abc#def")
    #expect(try a1301Var(vars, "EMPTY").value == "")
    // The last key wins; a commented-out line is off and replaces nothing.
    #expect(try a1301Var(vars, "DUP", line: 17).replacedAt == 18)
    #expect(try a1301Var(vars, "DUP", line: 18).replacedAt == nil)
    let off = try a1301Var(vars, "DUP", line: 19)
    #expect(off.commented && off.value == "third")
    #expect(try a1301Var(vars, "OFF_KEY").commented)
    // Prose with an "=" in lower case stays prose, and a line the parser does not understand is left out.
    #expect(!vars.contains { $0.key == "lower" || $0.key.contains("garbage") })
    // A comment after a blank line heads a block.
    #expect(try a1301Var(vars, "DOCUMENTED").section == "a doc line")
    #expect(vars.map(\.line) == [3, 4, 5, 6, 9, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 29])
}

@Test func a1301_parseEnvReadsEveryLineEnd() {
    let vars = EnvFile.parseEnv("CRLF=one\r\nCR=two\rLAST=three\r\n").vars
    #expect(vars.map(\.key) == ["CRLF", "CR", "LAST"])
    #expect(vars.map(\.line) == [1, 2, 3])
    #expect(vars.map(\.value) == ["one", "two", "three"])
}

@Test func a1301_theCommentAboveAKeyIsItsNote() throws {
    let vars = EnvFile.parseEnv(a1301Local).vars
    #expect(try a1301Var(vars, "QSTASH_CURRENT_SIGNING_KEY").note == "Signs the calls QStash makes to /api/jobs. Two keys, so one can rotate.")
    #expect(try a1301Var(vars, "LOG_LEVEL").note == "info in production")
    let webhook = try a1301Var(vars, "STRIPE_WEBHOOK_SECRET")
    #expect(webhook.commented && webhook.note == "only with stripe listen" && webhook.line == 53)
    #expect(try a1301Var(vars, "NEXT_PUBLIC_APP_URL", line: 5).replacedAt == 71)
    #expect(try a1301Var(vars, "APNS_PRIVATE_KEY").end == 62)
}

@Test func a1301_shownMasksAsTheWebDoes() throws {
    let vars = EnvFile.parseEnv(a1301Local).vars
    func shown(_ key: String) throws -> EnvShown { EnvFile.shown(try a1301Var(vars, key), template: false) }
    // An address keeps everything but its password.
    #expect(try shown("DATABASE_URL") == EnvShown(text: "postgresql://postgres:••••@127.0.0.1:54322/postgres", hidden: true, lines: 1))
    #expect(try shown("REDIS_URL").text == "rediss://default:••••@eu1-stirring-falcon-41822.upstash.io:6379")
    // A key keeps only the kind it says.
    #expect(try shown("STRIPE_SECRET_KEY") == EnvShown(text: "sk_test_••••", hidden: true, lines: 1))
    #expect(try shown("CRON_SECRET").text == "cron_••••")
    #expect(try shown("OPENAI_API_KEY").text == "sk-proj-••••")
    #expect(try shown("NEXT_PUBLIC_SUPABASE_ANON_KEY").text == "••••")
    #expect(try shown("UPSTASH_REDIS_REST_TOKEN").text == "••••")
    #expect(try shown("R2_SECRET_ACCESS_KEY").text == "••••")
    // A PEM block says its kind and its lines.
    #expect(try shown("APNS_PRIVATE_KEY") == EnvShown(text: "private key ••••", hidden: true, lines: 5))
    // A Sentry DSN: the user of the address is the secret.
    #expect(try shown("SENTRY_DSN").text == "https://••••@o4508123.ingest.de.sentry.io/4508124")
    // What is not a secret shows.
    #expect(try shown("UPSTASH_REDIS_REST_URL") == EnvShown(text: "https://eu1-stirring-falcon-41822.upstash.io", hidden: false, lines: 1))
    #expect(try shown("R2_BUCKET").hidden == false)
    #expect(try shown("GOOGLE_APPLICATION_CREDENTIALS").hidden == false)
    #expect(try shown("STRAVA_CLIENT_ID").text == "118204")
    #expect(try shown("APNS_TEAM_ID").hidden == false)
    #expect(try shown("APNS_KEY_ID").hidden)
    // A masked text never holds the secret part of the value.
    for item in vars {
        let view = EnvFile.shown(item, template: false)
        if view.hidden, !item.value.contains("://") { #expect(!view.text.contains(item.value), "\(item.key) shows its value") }
    }
}

@Test func a1301_shownKeepsTheWebsPrefixAndItsOtherRules() {
    func shown(_ key: String, _ value: String, template: Bool = false) -> EnvShown {
        EnvFile.shown(EnvVar(line: 1, end: 1, key: key, value: value), template: template)
    }
    #expect(shown("STRIPE_SECRET_KEY", "sk_test_51HFAKE0000000000000000000000").text == "sk_test_••••")
    #expect(shown("SB", "sb_secret_FAKE00000000000000000000").text == "sb_secret_••••")
    // The prefix shows only when it is at most half of the value.
    #expect(shown("TOKEN", "abc_def_ghi_j1").text == "••••")
    // A secret query parameter of an address, a password with an "@" written as %40.
    #expect(shown("PG", "postgres://user:p%40ss@db.example.com:5432/app?sslmode=require&password=hunter2")
        == EnvShown(text: "postgres://user:••••@db.example.com:5432/app?sslmode=require&password=••••", hidden: true, lines: 1))
    #expect(shown("URL", "https://api.example.com/v1?key=FAKE123&x=1").text == "https://api.example.com/v1?key=••••&x=1")
    // A value that looks like a token is masked under any key; a domain, a path, a flag or a number is not.
    #expect(shown("TOKENISH", "abcdefghij1234567890XYZ").text == "••••")
    #expect(shown("HOST", "api12345678901234567.example.com").hidden == false)
    #expect(shown("SECRET_FILE", "./secrets/file.json").hidden == false)
    #expect(shown("PASSWORD_ON", "TRUE").hidden == false)
    #expect(shown("RETRY_AFTER", "3.14").hidden == false)
    #expect(shown("API_KEY", "${OTHER_KEY}").hidden == false)
    #expect(shown("API_KEY", "") == EnvShown(text: "", hidden: false, lines: 1))
    #expect(shown("API_KEY", "short").text == "••••")
    // A template's values are placeholders: never masked, its first line shown.
    #expect(shown("STRIPE_SECRET_KEY", "sk_test_...", template: true) == EnvShown(text: "sk_test_...", hidden: false, lines: 1))
    #expect(shown("APNS_PRIVATE_KEY", "-----BEGIN PRIVATE KEY-----\nFAKE\n-----END PRIVATE KEY-----", template: true)
        == EnvShown(text: "-----BEGIN PRIVATE KEY-----", hidden: false, lines: 3))
    #expect(EnvFile.isLiveKey("sk_live_FAKE") && EnvFile.isLiveKey("pk_live_FAKE") && !EnvFile.isLiveKey("sk_test_FAKE"))
    #expect(EnvFile.isPublic("NEXT_PUBLIC_X") && EnvFile.isPublic("VITE_X") && !EnvFile.isPublic("PUBLIC_X"))
}

/// CONTRACTS-13.md 5.1 (a) and (b): where the web's masks leak, the app masks more. The values are made up.
@Test func a1301_shownIsStricterThanTheWebWhereTheWebLeaks() {
    func shown(_ key: String, _ value: String) -> EnvShown {
        EnvFile.shown(EnvVar(line: 1, end: 1, key: key, value: value), template: false)
    }
    let host = "db.example.com:5432/app"
    // (a) The password runs to the last "@" before "?" or "#": a "/" or an "@" in it is masked whole.
    #expect(shown("DATABASE_URL", "postgres://app:FAKE/pw@\(host)") == EnvShown(text: "postgres://app:••••@\(host)", hidden: true, lines: 1))
    #expect(shown("DATABASE_URL", "postgres://app:FAKE@pw@\(host)").text == "postgres://app:••••@\(host)")
    #expect(shown("DATABASE_URL", "postgres://app:FA/KE@p/w@\(host)?sslmode=require").text == "postgres://app:••••@\(host)?sslmode=require")
    #expect(shown("DATABASE_URL", "postgres://app:FAKE%40pw@\(host)").text == "postgres://app:••••@\(host)")
    // With a ":" before the first "@", the password runs to the last "@" of the value: a "?" or a "#" in it too.
    #expect(shown("DATABASE_URL", "postgres://app:FA#KE@\(host)").text == "postgres://app:••••@\(host)")
    #expect(shown("DATABASE_URL", "postgres://app:FA?KE@\(host)").text == "postgres://app:••••@\(host)")
    #expect(shown("DATABASE_URL", "postgres://u:p@ss?x@h/db") == EnvShown(text: "postgres://u:••••@h/db", hidden: true, lines: 1))
    #expect(shown("DATABASE_URL", "postgres://u:p#w@h/db").text == "postgres://u:••••@h/db")
    #expect(shown("DATABASE_URL", "postgres://u:p@ss#x@h/db").text == "postgres://u:••••@h/db")
    // No password: an "@" in a query stays shown.
    #expect(shown("CALLBACK_URL", "https://h/p?email=a@b.com") == EnvShown(text: "https://h/p?email=a@b.com", hidden: false, lines: 1))
    // A user with no password keeps its shape; under a secret key the user is the secret (a Sentry DSN).
    #expect(shown("DATABASE_URL", "postgres://app@\(host)") == EnvShown(text: "postgres://app@\(host)", hidden: false, lines: 1))
    #expect(shown("DATABASE_URL", "postgres://\(host)") == EnvShown(text: "postgres://\(host)", hidden: false, lines: 1))
    #expect(shown("SENTRY_DSN", "https://abc@o1.ingest.sentry.io/1") == EnvShown(text: "https://••••@o1.ingest.sentry.io/1", hidden: true, lines: 1))
    #expect(shown("ERRORS_URL", "https://abc@o1.ingest.sentry.io/1") == EnvShown(text: "https://abc@o1.ingest.sentry.io/1", hidden: false, lines: 1))
    // An "@" in a query, after the address's own part, is not a password.
    #expect(shown("CALLBACK_URL", "https://api.example.com/v1?to=team@example.com").hidden == false)
    // (c) A value of several lines is masked whole, a trailing line break included: the URL rules read one line.
    #expect(shown("DATABASE_URL", "postgres://u:FAKE@h/db\n") == EnvShown(text: "••••", hidden: true, lines: 2))
    #expect(shown("DATABASE_URL", "postgres://u:FAKE@h/db\nsecond") == EnvShown(text: "••••", hidden: true, lines: 2))
    #expect(shown("SERVICE_JSON", "{\"type\": \"FAKE\",\n\"id\": 1}") == EnvShown(text: "••••", hidden: true, lines: 2))
    // A line separator that is not "\n" never stops the URL rule.
    #expect(shown("DATABASE_URL", "postgres://u:FA\u{2028}KE@h/db").text == "postgres://u:••••@h/db")
    #expect(shown("DATABASE_URL", "postgres://u:FA\rKE@h/db").text == "postgres://u:••••@h/db")
    // (b) A secret key's number is masked; its flag and its path are not; a number under another key is not.
    #expect(shown("REDIS_PASSWORD", "123456") == EnvShown(text: "••••", hidden: true, lines: 1))
    #expect(shown("TOKEN_TTL", "3.14").hidden)
    #expect(shown("AUTH_ENABLED", "true") == EnvShown(text: "true", hidden: false, lines: 1))
    #expect(shown("SECRET_FILE", "./secrets/file.json").hidden == false)
    #expect(shown("DB_PORT", "5432") == EnvShown(text: "5432", hidden: false, lines: 1))
}

@Test func a1301_missingKeysAgainstTheTemplate() {
    let vars = EnvFile.parseEnv(a1301Local).vars
    let missing = EnvFile.missingFrom(vars, template: EnvFile.parseEnv(a1301Example).vars)
    #expect(missing.map(\.key) == ["RESEND_API_KEY", "EMAIL_FROM"])
    #expect(missing.map(\.line) == [55, 56])
    #expect(missing.allSatisfy { $0.missing && $0.section == "Email: invites and the weekly results" })
    // A key this file has commented out is not missing; a line the template has commented out is not asked for.
    #expect(!missing.contains { $0.key == "STRIPE_WEBHOOK_SECRET" })
    let template = EnvFile.parseEnv("A=\n# B=\nC=\n").vars
    #expect(EnvFile.missingFrom(EnvFile.parseEnv("C=1\n").vars, template: template).map(\.key) == ["A"])
}

@Test func a1301_templateOfAndIsEnvFile() {
    let paths = ["web/.env.local", "web/.env.example", "web/.env.production", ".env", ".env.sample", "api/.env.local.example", "api/.env.local", "api/.env.dist"]
    #expect(EnvFile.templateOf("web/.env.local", paths: paths) == "web/.env.example")
    #expect(EnvFile.templateOf("web/.env.production", paths: paths) == "web/.env.example")
    #expect(EnvFile.templateOf(".env", paths: paths) == ".env.sample")
    #expect(EnvFile.templateOf("api/.env.local", paths: paths) == "api/.env.local.example")
    #expect(EnvFile.templateOf("web/.env.example", paths: paths) == nil)
    #expect(EnvFile.templateOf("x/.env", paths: paths) == nil)
    for path in [".env", ".env.local", "web/.env.production", ".env.example", "prod.env", "x.env"] {
        #expect(EnvFile.isEnvFile(path), "\(path)")
    }
    for path in ["env", ".envrc", "a/b.env.bak", "dotenv", ".env."] {
        #expect(!EnvFile.isEnvFile(path), "\(path)")
    }
    #expect(EnvFile.isEnvTemplate(".env.example") && EnvFile.isEnvTemplate("web/.env.sample") && !EnvFile.isEnvTemplate(".env.local"))
}

@Test func a1301_keyFromWritesWhatPeopleType() {
    #expect(EnvFile.keyFrom("stripe secret-key") == "STRIPE_SECRET_KEY")
    #expect(EnvFile.keyFrom("Stripe Price ID") == "STRIPE_PRICE_ID")
    #expect(EnvFile.keyFrom("  9lives cat") == "_9LIVES_CAT")
    #expect(EnvFile.keyFrom("é-x y") == "_X_Y")
    #expect(EnvFile.keyFrom("a--b__c") == "A_B__C")
    #expect(EnvFile.keyFrom("123") == "")
    #expect(EnvFile.keyFrom("ß") == "SS")
}

@Test func a1301_groupByServiceOrdersTheWebsSample() throws {
    let vars = EnvFile.parseEnv(a1301Local).vars
    let missing = EnvFile.missingFrom(vars, template: EnvFile.parseEnv(a1301Example).vars)
    let groups = EnvFile.groupByService(vars + missing)
    // The web's check: "41 variables in 19 services · 2 missing from .env.example".
    #expect(vars.filter { !$0.commented }.count == 41)
    #expect(groups.filter { $0.id != "other" }.count == 19)
    #expect(groups.map(\.name) == [
        "App", "Supabase", "Postgres", "Redis", "Upstash QStash", "Cloudflare R2", "MongoDB", "Qdrant", "Google Cloud", "BigQuery", "OpenAI",
        "Anthropic", "Strava", "Stripe", "Apple push", "PostHog", "Sentry", "Resend", "Email", "Other",
    ])
    let supabase = try #require(groups.first { $0.name == "Supabase" })
    #expect(supabase.rows.map(\.key) == ["NEXT_PUBLIC_SUPABASE_URL", "NEXT_PUBLIC_SUPABASE_ANON_KEY", "SUPABASE_SERVICE_ROLE_KEY"])
    #expect(supabase.family == EnvFamily(name: "Backends", color: .hex(0xFFAE6B)))
    #expect(try #require(groups.first { $0.name == "Redis" }).rows.map(\.key) == ["UPSTASH_REDIS_REST_URL", "UPSTASH_REDIS_REST_TOKEN", "REDIS_URL"])
    #expect(try #require(groups.first { $0.name == "App" }).family == EnvFamily(name: "", color: .soft))
    #expect(try #require(groups.first { $0.name == "Other" }).rows.map(\.key) == ["INVITES_PER_HOUR"])
    #expect(try #require(groups.first { $0.name == "Resend" }).rows.allSatisfy(\.missing))
    #expect(EnvFile.prefixOf(supabase.rows) == "SUPABASE_")
    #expect(EnvFile.prefixOf(try #require(groups.first { $0.name == "Stripe" }).rows) == "STRIPE_")
    #expect(EnvFile.prefixOf(try #require(groups.first { $0.name == "App" }).rows) == "")
}

@Test func a1301_groupByServiceNamesTheEngineAndTheStrays() throws {
    let text = """
        COCKPIT_URL=https://x.example
        COCKPIT_TOKEN=FAKE
        GPU_URL=http://gpu
        GPU_TOKEN=FAKE
        X_ONE=1
        SUPABASE_DIRECT_DB_URL=postgresql://postgres:FAKE@db.abcd.supabase.co:5432/postgres
        DIRECT_URL="postgresql://postgres.abcd:FAKE@db.abcd.supabase.co:5432/postgres"

        """
    let groups = EnvFile.groupByService(EnvFile.parseEnv(text).vars)
    #expect(groups.map(\.name) == ["Cockpit", "GPU", "Supabase", "Other"])
    let supabase = try #require(groups.first { $0.name == "Supabase" })
    #expect(supabase.rows.map(\.engine) == ["Postgres", "Postgres"])
    #expect(groups.last?.rows.map(\.key) == ["X_ONE"])
}

@Test func a1301_groupBySectionKeepsTheFilesHeadings() {
    let (vars, sections) = EnvFile.parseEnv(a1301Local)
    let missing = EnvFile.missingFrom(vars, template: EnvFile.parseEnv(a1301Example).vars)
    let groups = EnvFile.groupBySection(vars + missing, sections)
    #expect(groups.first?.name == "App")
    #expect(groups.contains { $0.name == "Supabase, the local stack (supabase start)" })
    #expect(groups.last?.name == "Missing here" && groups.last?.rows.count == 2)
    #expect(EnvFile.groupBySection(EnvFile.parseEnv("A=1\n").vars, []).map(\.name) == ["Top of the file"])
}

@Test func a1301_placeForSaysWhereAKeyLands() {
    let vars = EnvFile.parseEnv(a1301Local).vars
    let stripe = EnvFile.placeFor(vars, key: "STRIPE_PRICE_ID")
    #expect(stripe.group.name == "Stripe" && stripe.after == 53 && !stripe.isNew)
    let loops = EnvFile.placeFor(vars, key: "LOOPS_API_KEY")
    #expect(loops.group.name == "Loops" && loops.after == nil && loops.isNew)
    let app = EnvFile.placeFor(vars, key: "LOG_LEVEL")
    #expect(app.group.id == "app" && app.after == 71 && !app.isNew)
    // A stray that shares its first word with another stray makes a group of that word.
    let invites = EnvFile.placeFor(vars, key: "INVITES_TOTAL")
    #expect(invites.group.id == "word:INVITES" && invites.group.name == "Invites" && invites.after == 8 && invites.isNew)
    let other = EnvFile.placeFor(vars, key: "ZED")
    #expect(other.group.id == "other" && other.after == 8 && !other.isNew)
}

@Test func a1301_addVariableWritesTheOneLineWhereTheWebPutsIt() {
    let stripe = EnvFile.addVariable(a1301Local, line: EnvFile.envLine(key: "STRIPE_PRICE_ID", value: "price_1QFAKE"), after: 53)
    #expect(stripe.line == 54)
    var lines = a1301Local.components(separatedBy: "\n")
    lines.insert("STRIPE_PRICE_ID=price_1QFAKE", at: 53)
    #expect(stripe.text == lines.joined(separator: "\n"))
    let loops = EnvFile.addVariable(a1301Local, line: EnvFile.envLine(key: "LOOPS_API_KEY", value: "FAKE loops 123"), heading: "Loops")
    #expect(loops.line == 74)
    #expect(loops.text == a1301Local + "\n# Loops\nLOOPS_API_KEY=\"FAKE loops 123\"\n")
    #expect(EnvFile.addVariable("", line: "A=1") == (text: "A=1\n", line: 1))
    #expect(EnvFile.addVariable("A=1", line: "B=2", heading: "H") == (text: "A=1\n\n# H\nB=2\n", line: 4))
    #expect(EnvFile.addVariable("A=1\n\n\n", line: "B=2") == (text: "A=1\nB=2\n", line: 2))
    #expect(EnvFile.addVariable("A=1\nC=3", line: "B=2", after: 1) == (text: "A=1\nB=2\nC=3", line: 2))
    #expect(EnvFile.envLine(key: "K", value: "plain") == "K=plain")
    #expect(EnvFile.envLine(key: "K", value: "two words") == #"K="two words""#)
    #expect(EnvFile.envLine(key: "K", value: "a#b") == #"K="a#b""#)
    #expect(EnvFile.envLine(key: "K", value: #"say "hi""#) == #"K="say \"hi\"""#)
    #expect(EnvFile.envLine(key: "K", value: "") == "K=")
}

/// Each branch of env-detect.ts with its own example, in the web's order: the example and the branch's kind and way.
private let a1301Branches: [(String, String, String)] = [
    ("image: postgres:latest", "postgres", "config"),
    ("image: mysql:latest", "mysql", "config"),
    ("image: mssql/server:latest", "sqlserver", "config"),
    ("image: oracle-xe:latest", "oracle", "config"),
    ("image: mongo:latest", "mongodb", "config"),
    ("image: redis:latest", "redis", "config"),
    ("image: memcached:latest", "memcached", "config"),
    ("image: clickhouse:latest", "clickhouse", "config"),
    ("image: cassandra:latest", "cassandra", "config"),
    ("image: neo4j:latest", "neo4j", "config"),
    ("image: couchbase:latest", "couchbase", "config"),
    ("image: couchdb:latest", "couchdb", "config"),
    ("image: arangodb:latest", "arangodb", "config"),
    ("image: rethinkdb:latest", "rethinkdb", "config"),
    ("image: elasticsearch:latest", "elasticsearch", "config"),
    ("image: opensearch:latest", "opensearch", "config"),
    ("image: meilisearch:latest", "meilisearch", "config"),
    ("image: typesense:latest", "typesense", "config"),
    ("image: qdrant:latest", "qdrant", "config"),
    ("image: weaviate:latest", "weaviate", "config"),
    ("image: chroma:latest", "chroma", "config"),
    ("image: milvus:latest", "milvus", "config"),
    ("image: influxdb:latest", "influxdb", "config"),
    ("image: questdb:latest", "questdb", "config"),
    ("image: surrealdb:latest", "surrealdb", "config"),
    ("image: edgedb:latest", "edgedb", "config"),
    ("image: libsql-server:latest", "sqlite", "config"),
    ("image: pocketbase:latest", "pocketbase", "config"),
    ("image: minio:latest", "s3", "config"),
    ("image: localstack:latest", "aws", "config"),
    ("image: dynamodb-local:latest", "dynamodb", "config"),
    ("image: azurite:latest", "azure_storage", "config"),
    ("image: fake-gcs-server:latest", "gcs", "config"),
    ("image: azure-cosmos-emulator:latest", "cosmosdb", "config"),
    ("image: etcd:latest", "etcd", "config"),
    ("image: consul:latest", "consul", "config"),
    ("image: rabbitmq:latest", "rabbitmq", "config"),
    ("image: kafka:latest", "kafka", "config"),
    ("image: nats:latest", "nats", "config"),
    ("image: mosquitto:latest", "mqtt", "config"),
    ("image: pulsar:latest", "pulsar", "config"),
    ("provider = \"postgresql\"", "postgres", "config"),
    ("provider = \"mysql2\"", "mysql", "config"),
    ("provider = \"sqlite3\"", "sqlite", "config"),
    ("provider = \"mssql\"", "sqlserver", "config"),
    ("provider = \"oracledb\"", "oracle", "config"),
    ("provider = \"mongo\"", "mongodb", "config"),
    ("QSTASH_URL=https://qstash.upstash.io", "ignore", "host"),
    ("ELASTIC_APM_SERVER_URL=https://apm.example.com", "ignore", "key"),
    ("DATABASE_URL=postgres://app:secret@localhost:5432/app", "postgres", "scheme"),
    ("WAREHOUSE_URL=redshift://admin:secret@cluster.abc.us-east-1.redshift.amazonaws.com:5439/dev", "redshift", "scheme"),
    ("DATABASE_URL=mysql://root:secret@127.0.0.1:3306/app", "mysql", "scheme"),
    ("DATABASE_URL=sqlserver://localhost:1433;database=app", "sqlserver", "scheme"),
    ("ORACLE_URL=jdbc:oracle:thin:@//db.example.com:1521/ORCL", "oracle", "scheme"),
    ("DATABASE_URL=sqlite:///./app.db", "sqlite", "scheme"),
    ("DUCKDB_URL=md:analytics", "duckdb", "scheme"),
    ("SPRING_DATASOURCE_URL=jdbc:h2:mem:testdb", "h2", "scheme"),
    ("MONGODB_URI=mongodb+srv://app:secret@cluster0.abcde.mongodb.net/app", "mongodb", "scheme"),
    ("REDIS_URL=rediss://default:secret@eu1-x.upstash.io:6379", "redis", "scheme"),
    ("MEMCACHE_URL=memcached://localhost:11211", "memcached", "scheme"),
    ("CLICKHOUSE_URL=clickhouse://default:@localhost:9000/default", "clickhouse", "scheme"),
    ("CASSANDRA_URL=cassandra://localhost:9042/app", "cassandra", "scheme"),
    ("NEO4J_URI=neo4j+s://abcd1234.databases.neo4j.io", "neo4j", "scheme"),
    ("COUCHBASE_URL=couchbases://cb.abc.cloud.couchbase.com", "couchbase", "scheme"),
    ("COUCH_URL=couchdb://admin:secret@localhost:5984", "couchdb", "scheme"),
    ("ARANGO_URL=arangodb://root@localhost:8529", "arangodb", "scheme"),
    ("RETHINK_URL=rethinkdb://localhost:28015/app", "rethinkdb", "scheme"),
    ("SEARCH_URL=elasticsearch://elastic:secret@localhost:9200", "elasticsearch", "scheme"),
    ("SEARCH_URL=opensearch://admin:secret@localhost:9200", "opensearch", "scheme"),
    ("SEARCH_URL=meilisearch://localhost:7700", "meilisearch", "scheme"),
    ("SEARCH_URL=typesense://localhost:8108", "typesense", "scheme"),
    ("METRICS_URL=influxdb://localhost:8086/metrics", "influxdb", "scheme"),
    ("SURREAL_URL=surrealdb://localhost:8000", "surrealdb", "scheme"),
    ("EDGEDB_DSN=edgedb://edgedb@localhost:5656/main", "edgedb", "scheme"),
    ("WAREHOUSE_URL=snowflake://user:secret@org-account/db/schema?warehouse=wh", "snowflake", "scheme"),
    ("WAREHOUSE_URL=bigquery://my-project/my_dataset", "bigquery", "scheme"),
    ("WAREHOUSE_URL=databricks://token:dapi123@adb-1.azuredatabricks.net:443/default", "databricks", "scheme"),
    ("TRINO_URL=trino://user@trino.example.com:443/hive", "trino", "scheme"),
    ("DRUID_URL=druid://localhost:8082/druid/v2/sql", "druid", "scheme"),
    ("ATHENA_URL=awsathena+rest://athena.us-east-1.amazonaws.com:443/default", "athena", "scheme"),
    ("HIVE_URL=hive://localhost:10000/default", "hive", "scheme"),
    ("DB2_URL=db2://db2inst1:secret@localhost:50000/sample", "db2", "scheme"),
    ("HANA_URL=hana://user:secret@hana.example.com:443", "hana", "scheme"),
    ("TD_URL=teradatasql://user:secret@td.example.com", "teradata", "scheme"),
    ("VERTICA_URL=vertica://dbadmin@localhost:5433/vmart", "vertica", "scheme"),
    ("FB_URL=firebird://sysdba:masterkey@localhost/employee", "firebird", "scheme"),
    ("ETCD_URL=etcd://localhost:2379", "etcd", "scheme"),
    ("CONSUL_URL=consul://localhost:8500", "consul", "scheme"),
    ("LANCEDB_URI=db://my-project", "lancedb", "scheme"),
    ("DATABASE_URL=prisma://accelerate.prisma-data.net/?api_key=abc", "prisma_accelerate", "scheme"),
    ("TABLE_URL=dynamodb://us-east-1/users", "dynamodb", "scheme"),
    ("EXPORTS_PATH=s3://my-exports/2026/", "s3", "scheme"),
    ("EXPORTS_PATH=gs://my-exports/2026/", "gcs", "scheme"),
    ("LAKE_PATH=abfss://lake@acct.dfs.core.windows.net/raw", "azure_storage", "scheme"),
    ("CLOUDINARY_URL=cloudinary://123:secret@my-cloud", "cloudinary", "scheme"),
    ("UPLOAD_URL=sftp://deploy@files.example.com:22/uploads", "files", "scheme"),
    ("AMQP_URL=amqps://user:secret@rabbit.cloudamqp.com/vhost", "rabbitmq", "scheme"),
    ("BROKER_URL=stomp://localhost:61613", "activemq", "scheme"),
    ("KAFKA_URL=kafka+ssl://broker.example.com:9093", "kafka", "scheme"),
    ("NATS_URL=nats://localhost:4222", "nats", "scheme"),
    ("MQTT_URL=mqtts://broker.hivemq.cloud:8883", "mqtt", "scheme"),
    ("PULSAR_URL=pulsar+ssl://pulsar.example.com:6651", "pulsar", "scheme"),
    ("QUEUE_URL=sqs://us-east-1/jobs", "sqs", "scheme"),
    ("BUS_URL=sb://my-ns.servicebus.windows.net/", "servicebus", "scheme"),
    ("QUEUE_URL=beanstalk://localhost:11300", "beanstalkd", "scheme"),
    ("PG_DSN=host=localhost port=5432 dbname=app user=app", "postgres", "format"),
    ("MYSQL_DSN=app:secret@tcp(127.0.0.1:3306)/app?parseTime=true", "mysql", "format"),
    ("ODBC_DSN=Driver={PostgreSQL Unicode};Server=localhost;Database=app;", "postgres", "format"),
    ("ODBC_DSN=Driver={MySQL ODBC 8.0 Driver};Server=localhost;Database=app;", "mysql", "format"),
    ("ODBC_DSN=Driver={ODBC Driver 18 for SQL Server};Server=tcp:x.database.windows.net,1433;", "sqlserver", "format"),
    ("ODBC_DSN=Driver={SnowflakeDSIIDriver};Server=org-acct.snowflakecomputing.com;", "snowflake", "format"),
    ("ODBC_DSN=Driver={Oracle in OraClient19Home1};Dbq=ORCL;", "oracle", "format"),
    ("ODBC_DSN=Driver={IBM DB2 ODBC DRIVER};Database=sample;", "db2", "format"),
    ("DB_DSN=mysql:host=localhost;dbname=app;charset=utf8mb4", "mysql", "format"),
    ("DB_DSN=pgsql:host=localhost;port=5432;dbname=app", "postgres", "format"),
    ("DB_DSN=sqlsrv:Server=localhost;Database=app", "sqlserver", "format"),
    ("DB_DSN=oci:dbname=//localhost:1521/ORCL", "oracle", "format"),
    ("DB_DSN=firebird:dbname=localhost:/var/lib/firebird/app.fdb", "firebird", "format"),
    ("ConnectionStrings__Default=Data Source=app.db", "sqlite", "format"),
    ("COSMOS_CONNECTION_STRING=AccountEndpoint=https://acct.documents.azure.com:443/;AccountKey=abc==;", "cosmosdb", "format"),
    ("AZURE_STORAGE_CONNECTION_STRING=DefaultEndpointsProtocol=https;AccountName=acct;AccountKey=abc==;EndpointSuffix=core.windows.net", "azure_storage", "format"),
    ("SERVICEBUS_CONNECTION=Endpoint=sb://ns.servicebus.windows.net/;SharedAccessKeyName=Root;SharedAccessKey=abc=", "servicebus", "format"),
    ("ConnectionStrings__Db=Host=localhost;Port=5432;Database=app;Username=app;Password=secret", "postgres", "format"),
    ("ConnectionStrings__Db=Data Source=.\\SQLEXPRESS;Initial Catalog=App;Integrated Security=True", "sqlserver", "format"),
    ("ConnectionStrings__Db=Server=tcp:app.database.windows.net,1433;Database=app;", "sqlserver", "format"),
    ("ConnectionStrings__Db=Server=localhost;Database=app;Uid=app;Pwd=secret;", "db", "format"),
    ("QDB_CLIENT_CONF=http::addr=localhost:9000;", "questdb", "format"),
    ("INSTANCE_UNIX_SOCKET=/cloudsql/my-project:europe-west1:main", "db", "format"),
    ("SUPABASE_S3_ENDPOINT=https://abcd.supabase.co/storage/v1/s3", "s3", "host"),
    ("SUPABASE_DB_HOST=db.abcd.supabase.co", "postgres", "host"),
    ("NEXT_PUBLIC_SUPABASE_URL=https://abcd.supabase.co", "supabase", "host"),
    ("UPSTASH_VECTOR_REST_URL=https://happy-cat-12345-us1-vector.upstash.io", "upstash_vector", "host"),
    ("UPSTASH_SEARCH_REST_URL=https://happy-cat-12345-us1-search.upstash.io", "upstash_search", "host"),
    ("KAFKA_REST_URL=https://happy-cat-12345-eu1-kafka.upstash.io", "kafka", "host"),
    ("DB_HOST=db-postgresql-nyc3-12345-do-user-1-0.b.db.ondigitalocean.com", "postgres", "host"),
    ("DB_HOST=db-mysql-nyc3-12345-do-user-1-0.b.db.ondigitalocean.com", "mysql", "host"),
    ("CACHE_HOST=db-valkey-nyc3-12345-do-user-1-0.b.db.ondigitalocean.com", "redis", "host"),
    ("MONGO_HOST=db-mongodb-nyc3-12345.mongo.ondigitalocean.com", "mongodb", "host"),
    ("SEARCH_HOST=db-opensearch-nyc3-12345-do-user-1-0.b.db.ondigitalocean.com", "opensearch", "host"),
    ("KAFKA_HOST=db-kafka-nyc3-12345-do-user-1-0.b.db.ondigitalocean.com", "kafka", "host"),
    ("PG_HOST=pg-1a2b3c4d-myproject.a.aivencloud.com", "postgres", "host"),
    ("MYSQL_HOST=mysql-1a2b3c4d-myproject.a.aivencloud.com", "mysql", "host"),
    ("CACHE_HOST=valkey-1a2b3c4d-myproject.a.aivencloud.com", "redis", "host"),
    ("KAFKA_HOST=kafka-1a2b3c4d-myproject.a.aivencloud.com", "kafka", "host"),
    ("SEARCH_HOST=opensearch-1a2b3c4d-myproject.a.aivencloud.com", "opensearch", "host"),
    ("CH_HOST=clickhouse-1a2b3c4d-myproject.a.aivencloud.com", "clickhouse", "host"),
    ("CASS_HOST=cassandra-1a2b3c4d-myproject.a.aivencloud.com", "cassandra", "host"),
    ("INFLUX_HOST=influx-1a2b3c4d-myproject.a.aivencloud.com", "influxdb", "host"),
    ("KV_REST_API_URL=https://eu1-happy-cat-12345.upstash.io", "redis", "host"),
    ("beta2_HOST=ep-cool-dawn-123456-pooler.us-east-1.aws.neon.tech", "postgres", "host"),
    ("DATABASE_HOST=aws.connect.psdb.cloud", "mysql", "host"),
    ("SQL_SERVER=app.database.windows.net", "sqlserver", "host"),
    ("MONGO_HOST=cluster0.abcde.mongodb.net", "mongodb", "host"),
    ("COSMOS_ENDPOINT=https://acct.documents.azure.com:443/", "cosmosdb", "host"),
    ("TURSO_DATABASE_URL=https://app-marc.aws-eu-west-1.turso.io", "sqlite", "host"),
    ("CLICKHOUSE_HOST=https://abc123.eu-west-1.aws.clickhouse.cloud:8443", "clickhouse", "host"),
    ("ASTRA_DB_API_ENDPOINT=https://abc-us-east1.apps.astra.datastax.com", "cassandra", "host"),
    ("GRAPH_URL=https://abcd1234.databases.neo4j.io", "neo4j", "host"),
    ("CB_HOST=cb.abc.cloud.couchbase.com", "couchbase", "host"),
    ("COUCH_URL=https://acct.cloudant.com", "couchdb", "host"),
    ("ARANGO_URL=https://abc.arangodb.cloud:8529", "arangodb", "host"),
    ("ELASTIC_NODE=https://my-deploy.es.us-central1.gcp.cloud.es.io:443", "elasticsearch", "host"),
    ("SEARCH_ENDPOINT=https://search-app-abc.us-east-1.es.amazonaws.com", "opensearch", "host"),
    ("MEILI_HOST=https://ms-abc123.lon.meilisearch.io", "meilisearch", "host"),
    ("SEARCH_HOST=abc.a1.typesense.net", "typesense", "host"),
    ("SEARCH_HOST=ABC123-dsn.algolia.net", "algolia", "host"),
    ("QDRANT_URL=https://abc.eu-central-1-0.aws.cloud.qdrant.io:6333", "qdrant", "host"),
    ("INDEX_HOST=https://docs-abc.svc.aped-4627-b74a.pinecone.io", "pinecone", "host"),
    ("VECTOR_URL=https://abc.c0.europe-west3.gcp.weaviate.cloud", "weaviate", "host"),
    ("VECTOR_HOST=api.trychroma.com", "chroma", "host"),
    ("VECTOR_URI=https://in03-abc.serverless.gcp-us-west1.cloud.zilliz.com", "milvus", "host"),
    ("VECTOR_URL=https://gcp-us-central1.turbopuffer.com", "turbopuffer", "host"),
    ("VECTOR_URL=https://my-db.us-east-1.api.lancedb.com", "lancedb", "host"),
    ("VESPA_ENDPOINT=https://abc.vespa-app.cloud", "vespa", "host"),
    ("METRICS_URL=https://eu-central-1-1.aws.cloud2.influxdata.com", "influxdb", "host"),
    ("TABLE_ENDPOINT=https://dynamodb.eu-west-3.amazonaws.com", "dynamodb", "host"),
    ("NEXT_PUBLIC_FIREBASE_DATABASE_URL=https://app-default-rtdb.firebaseio.com", "firestore", "host"),
    ("NEXT_PUBLIC_FIREBASE_STORAGE_BUCKET=app.firebasestorage.app", "gcs", "host"),
    ("S3_ENDPOINT=https://abc123.r2.cloudflarestorage.com", "s3", "host"),
    ("AZURE_BLOB_URL=https://acct.blob.core.windows.net/uploads", "azure_storage", "host"),
    ("BLOB_BASE_URL=https://abc.public.blob.vercel-storage.com", "vercel_blob", "host"),
    ("MEDIA_URL=https://res.cloudinary.com/my-cloud", "cloudinary", "host"),
    ("FILES_URL=https://abc.ufs.sh", "uploadthing", "host"),
    ("BUNNY_STORAGE_HOST=storage.bunnycdn.com", "bunny_storage", "host"),
    ("NEXT_PUBLIC_CONVEX_URL=https://happy-cat-123.convex.cloud", "convex", "host"),
    ("FAUNA_ENDPOINT=https://db.fauna.com", "fauna", "host"),
    ("GRAPHQL_URL=https://app.hasura.app/v1/graphql", "hasura", "host"),
    ("APPWRITE_ENDPOINT=https://cloud.appwrite.io/v1", "appwrite", "host"),
    ("PB_URL=https://app.pockethost.io", "pocketbase", "host"),
    ("NHOST_BACKEND_URL=https://abc.eu-central-1.nhost.run", "nhost", "host"),
    ("INSTANT_API=https://api.instantdb.com", "instantdb", "host"),
    ("SNOWFLAKE_HOST=org-acct.snowflakecomputing.com", "snowflake", "host"),
    ("DATABRICKS_HOST=https://adb-123.4.azuredatabricks.net", "databricks", "host"),
    ("BQ_ENDPOINT=https://bigquery.googleapis.com", "bigquery", "host"),
    ("WAREHOUSE_HOST=cluster.abc.us-east-1.redshift.amazonaws.com", "redshift", "host"),
    ("ATHENA_ENDPOINT=https://athena.eu-west-1.amazonaws.com", "athena", "host"),
    ("ACCELERATE_URL=https://accelerate.prisma-data.net", "prisma_accelerate", "host"),
    ("BROKER_HOST=rabbit.rmq.cloudamqp.com", "rabbitmq", "host"),
    ("KAFKA_BOOTSTRAP=pkc-abc.eu-west-1.aws.confluent.cloud:9092", "kafka", "host"),
    ("JOBS_QUEUE=https://sqs.eu-west-3.amazonaws.com/123456789012/jobs", "sqs", "host"),
    ("BUS_HOST=ns.servicebus.windows.net", "servicebus", "host"),
    ("NATS_HOST=connect.ngs.global", "nats", "host"),
    ("BROKER=abc.s1.eu.hivemq.cloud", "mqtt", "host"),
    ("PUBSUB_ENDPOINT=https://pubsub.googleapis.com", "pubsub", "host"),
    ("SUPABASE_URL=http://127.0.0.1:54321", "supabase", "port"),
    ("DB_HOST=localhost:5432", "postgres", "port"),
    ("WAREHOUSE=warehouse.example.com:5439", "redshift", "port"),
    ("DB_ADDR=127.0.0.1:3306", "mysql", "port"),
    ("SQL_ADDR=localhost:1433", "sqlserver", "port"),
    ("ORA_ADDR=localhost:1521", "oracle", "port"),
    ("MONGO_ADDR=localhost:27017", "mongodb", "port"),
    ("CACHE_ADDR=localhost:6379", "redis", "port"),
    ("CACHE_SERVERS=localhost:11211", "memcached", "port"),
    ("CH_ADDR=http://localhost:8123", "clickhouse", "port"),
    ("CONTACT_POINTS=localhost:9042", "cassandra", "port"),
    ("GRAPH_ADDR=localhost:7687", "neo4j", "port"),
    ("COUCH_ADDR=http://localhost:5984", "couchdb", "port"),
    ("CB_ADDR=localhost:8091", "couchbase", "port"),
    ("ARANGO_ADDR=http://localhost:8529", "arangodb", "port"),
    ("RETHINK_ADDR=localhost:28015", "rethinkdb", "port"),
    ("SEARCH_ADDR=http://localhost:9200", "elasticsearch", "port"),
    ("SEARCH_ADDR=http://localhost:7700", "meilisearch", "port"),
    ("SEARCH_ADDR=http://localhost:8108", "typesense", "port"),
    ("VECTOR_ADDR=http://localhost:6333", "qdrant", "port"),
    ("VECTOR_ADDR=localhost:19530", "milvus", "port"),
    ("METRICS_ADDR=http://localhost:8086", "influxdb", "port"),
    ("ETCD_ENDPOINTS=http://localhost:2379", "etcd", "port"),
    ("CONSUL_ADDR=localhost:8500", "consul", "port"),
    ("BROKER_ADDR=localhost:5672", "rabbitmq", "port"),
    ("KAFKA_BROKERS=localhost:9092,localhost:9093", "kafka", "port"),
    ("BUS_ADDR=localhost:4222", "nats", "port"),
    ("BROKER_ADDR=localhost:1883", "mqtt", "port"),
    ("PULSAR_ADDR=localhost:6650", "pulsar", "port"),
    ("RDS_HOSTNAME=app.abc123.eu-west-3.rds.amazonaws.com", "db", "host"),
    ("MY_KEY=AKIAIOSFODNN7EXAMPLE", "aws", "token"),
    ("SB_KEY=sb_secret_abc123", "supabase", "token"),
    ("BLOB_TOKEN=vercel_blob_rw_abc_123", "vercel_blob", "token"),
    ("DB_PASS=pscale_pw_abc123", "mysql", "token"),
    ("NEON_KEY=napi_abcdefghijklmnopqrstuvwxyz", "postgres", "token"),
    ("VECTOR_KEY=pcsk_abc_123", "pinecone", "token"),
    ("DEPLOY_KEY=prod:happy-cat-123|eyJ2abc", "convex", "token"),
    ("GCP_SA='{\"type\":\"service_account\",\"project_id\":\"app\"}'", "gcp", "token"),
    ("DATABASE_URL=file:./dev.db", "sqlite", "path"),
    ("WAREHOUSE=./data/analytics.duckdb", "duckdb", "path"),
    ("AWS_ENDPOINT_URL_DYNAMODB=http://localhost:8000", "dynamodb", "key"),
    ("AWS_ENDPOINT_URL_S3=http://localhost:9000", "s3", "key"),
    ("AWS_SECRET_ACCESS_KEY=wJalrXUtnFEMI", "aws", "key"),
    ("SUPABASE_SERVICE_ROLE_KEY=eyJhbGciOi", "supabase", "key"),
    ("CONVEX_DEPLOYMENT=dev:happy-cat-123", "convex", "key"),
    ("HASURA_GRAPHQL_ADMIN_SECRET=secret", "hasura", "key"),
    ("APPWRITE_PROJECT_ID=abc123", "appwrite", "key"),
    ("POCKETBASE_URL=http://127.0.0.1:8090", "pocketbase", "key"),
    ("NHOST_SUBDOMAIN=abc", "nhost", "key"),
    ("NEXT_PUBLIC_INSTANT_APP_ID=abc-123", "instantdb", "key"),
    ("FAUNA_SECRET=fnAbc", "fauna", "key"),
    ("PRISMA_ACCELERATE_URL=${ACCELERATE}", "prisma_accelerate", "key"),
    ("XATA_BRANCH=main", "postgres", "key"),
    ("NEON_PROJECT_ID=cool-dawn-123456", "postgres", "key"),
    ("PLANETSCALE_ORG=marc", "mysql", "key"),
    ("TURSO_AUTH_TOKEN=eyJhbGci", "sqlite", "key"),
    ("DB_PATH=/var/data/app", "sqlite", "key"),
    ("MOTHERDUCK_TOKEN=eyJhbGci", "duckdb", "key"),
    ("KV_NAMESPACE_ID=abc123", "cloudflare_kv", "key"),
    ("UPSTASH_VECTOR_REST_TOKEN=abc", "upstash_vector", "key"),
    ("UPSTASH_SEARCH_REST_TOKEN=abc", "upstash_search", "key"),
    ("CLOUD_REDIS_PASSWORD=secret", "redis", "key"),
    ("MEMCACHIER_PASSWORD=secret", "memcached", "key"),
    ("MONGO_INITDB_ROOT_PASSWORD=secret", "mongodb", "key"),
    ("COSMOS_KEY=abc==", "cosmosdb", "key"),
    ("AZURE_STORAGE_ACCOUNT=acct", "azure_storage", "key"),
    ("BLOB_READ_WRITE_TOKEN=${BLOB}", "vercel_blob", "key"),
    ("CLOUDINARY_API_SECRET=abc", "cloudinary", "key"),
    ("UPLOADTHING_TOKEN=eyJhcGlLZXk", "uploadthing", "key"),
    ("BUNNY_STORAGE_ZONE=uploads", "bunny_storage", "key"),
    ("NEXT_PUBLIC_FIREBASE_PROJECT_ID=app-123", "firestore", "key"),
    ("GCS_BUCKET=uploads", "gcs", "key"),
    ("GOOGLE_APPLICATION_CREDENTIALS=./service-account.json", "gcp", "key"),
    ("DYNAMODB_TABLE=users", "dynamodb", "key"),
    ("ELASTIC_CLOUD_ID=my-deploy:dXMtY2VudHJhbDE", "elasticsearch", "key"),
    ("OPENSEARCH_INITIAL_ADMIN_PASSWORD=secret", "opensearch", "key"),
    ("MEILI_MASTER_KEY=abc", "meilisearch", "key"),
    ("TYPESENSE_ADMIN_API_KEY=abc", "typesense", "key"),
    ("NEXT_PUBLIC_ALGOLIA_APP_ID=ABC123", "algolia", "key"),
    ("QDRANT_API_KEY=abc", "qdrant", "key"),
    ("PINECONE_INDEX=docs", "pinecone", "key"),
    ("WEAVIATE_API_KEY=abc", "weaviate", "key"),
    ("CHROMA_DATABASE=main", "chroma", "key"),
    ("MILVUS_TOKEN=root:Milvus", "milvus", "key"),
    ("LANCEDB_API_KEY=sk_abc", "lancedb", "key"),
    ("TURBOPUFFER_API_KEY=tpuf_abc", "turbopuffer", "key"),
    ("VESPA_ENDPOINT=${VESPA}", "vespa", "key"),
    ("ASTRA_DB_APPLICATION_TOKEN=AstraCS:abc", "cassandra", "key"),
    ("NEO4J_PASSWORD=secret", "neo4j", "key"),
    ("COUCHBASE_BUCKET=app", "couchbase", "key"),
    ("COUCHDB_PASSWORD=secret", "couchdb", "key"),
    ("ARANGO_ROOT_PASSWORD=secret", "arangodb", "key"),
    ("RETHINKDB_HOST=localhost", "rethinkdb", "key"),
    ("SURREAL_NS=app", "surrealdb", "key"),
    ("EDGEDB_INSTANCE=marc/app", "edgedb", "key"),
    ("ETCD_ENDPOINTS=${ETCD}", "etcd", "key"),
    ("CONSUL_HTTP_TOKEN=abc", "consul", "key"),
    ("INFLUX_ORG=marc", "influxdb", "key"),
    ("QUESTDB_HOST=localhost", "questdb", "key"),
    ("CLICKHOUSE_PASSWORD=secret", "clickhouse", "key"),
    ("SNOWFLAKE_WAREHOUSE=compute_wh", "snowflake", "key"),
    ("BIGQUERY_DATASET=analytics", "bigquery", "key"),
    ("DATABRICKS_HTTP_PATH=/sql/1.0/warehouses/abc", "databricks", "key"),
    ("REDSHIFT_WORKGROUP=default", "redshift", "key"),
    ("ATHENA_WORKGROUP=primary", "athena", "key"),
    ("TRINO_CATALOG=hive", "trino", "key"),
    ("DRUID_BROKER_URL=${DRUID}", "druid", "key"),
    ("HIVE_HOST=localhost", "hive", "key"),
    ("DB2INST1_PASSWORD=secret", "db2", "key"),
    ("HANA_HOST=hana.example.com", "hana", "key"),
    ("TERADATA_HOST=td.example.com", "teradata", "key"),
    ("VERTICA_HOST=localhost", "vertica", "key"),
    ("FIREBIRD_DATABASE=employee", "firebird", "key"),
    ("RABBITMQ_DEFAULT_PASS=secret", "rabbitmq", "key"),
    ("KAFKA_BROKERS=${KAFKA}", "kafka", "key"),
    ("NATS_CREDS=/etc/nats/user.creds", "nats", "key"),
    ("MQTT_BROKER=${BROKER}", "mqtt", "key"),
    ("PULSAR_SERVICE_URL=${PULSAR}", "pulsar", "key"),
    ("SQS_QUEUE_URL=${QUEUE}", "sqs", "key"),
    ("SERVICEBUS_NAMESPACE=ns", "servicebus", "key"),
    ("PUBSUB_EMULATOR_HOST=localhost:8085", "pubsub", "key"),
    ("ACTIVEMQ_BROKER_URL=${MQ}", "activemq", "key"),
    ("BEANSTALKD_HOST=localhost", "beanstalkd", "key"),
    ("SFTP_HOST=files.example.com", "files", "key"),
    ("R2_ACCOUNT_ID=abc123", "s3", "key"),
    ("STORAGE_ENDPOINT=http://localhost:9000", "s3", "key"),
    ("EXPORTS_BUCKET=my-exports", "s3", "key"),
    ("MSSQL_SA_PASSWORD=Secret123!", "sqlserver", "key"),
    ("MSSQL_HOST=localhost", "sqlserver", "key"),
    ("SQLAZURECONNSTR_Default=${CONN}", "sqlserver", "key"),
    ("MYSQLCONNSTR_Default=${CONN}", "mysql", "key"),
    ("POSTGRESQLCONNSTR_Default=${CONN}", "postgres", "key"),
    ("ORACLE_SERVICE_NAME=ORCLPDB1", "oracle", "key"),
    ("TNS_ADMIN=/opt/oracle/wallet", "oracle", "key"),
    ("MYSQL_ROOT_PASSWORD=secret", "mysql", "key"),
    ("PGPASSWORD=secret", "postgres", "key"),
    ("MYPLAYGROUND_POSTGRES_USER=default", "postgres", "key"),
    ("INSTANCE_CONNECTION_NAME=proj:europe-west1:main", "db", "key"),
    ("beta2_DATABASE=verceldb", "db", "key"),
    ("SPRING_DATASOURCE_USERNAME=app", "db", "key"),
    ("DSN=${DSN}", "db", "key"),
]

@Test func a1301_everyBranchOfTheWebsRegexFindsItsOwnExample() {
    #expect(EnvDetect.branches.count == 345)
    #expect(a1301Branches.count == EnvDetect.branches.count)
    for (index, (line, kind, via)) in a1301Branches.enumerated() {
        let hit = EnvDetect.classify(line)
        #expect(hit?.kind == kind && hit?.via == via, "branch \(index): \(line) gave \(hit.map { "\($0.kind)/\($0.via)" } ?? "nothing")")
        #expect(EnvDetect.sources[index].kind == kind && EnvDetect.sources[index].via == via, "branch \(index) is not in the web's order")
    }
    // A line that no branch knows, and one that QStash's branch keeps out of the data stores.
    #expect(EnvDetect.classify("GREETING=hello") == nil)
    #expect(EnvDetect.classify("QSTASH_URL=https://qstash.upstash.io")?.kind == "ignore")
}
