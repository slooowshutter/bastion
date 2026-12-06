//! Acceptance tests of card E1301: the finder of the database browser and
//! the frame of its commands (CONTRACTS-13.md sections 2, 3.1, 3.2 and 9).
//!
//! Most tests run the finder on real folders in a temp folder. The last
//! ones go through a whole engine. Every value here is made up; no test
//! reads an env file of the owner, and none reaches a driver (cards E1302
//! and E1303).

mod common;

use std::fmt::Write as _;
use std::path::PathBuf;
use std::sync::{Arc, Mutex};

use bastion_core::limits::{DATA_ENV_FILES_MAX, DATA_FILTER_VALUE_MAX_BYTES, DATA_FILTERS_MAX, DATA_SQL_MAX_BYTES, FILE_READ_MAX_BYTES};
use bastion_net::devices::CLI_DEVICE_ID;
use bastion_protocol::ids::new_id;
use bastion_protocol::pb;
use bastion_protocol::pb::command::Body;
use bastion_protocol::pb::command_result::Result as Outcome;
use bastion_protocol::pb::{DataKind, DataTag, ErrorCode, WorkspaceState};
use bastion_store::ProjectRow;
use bastion_term::registry::{Caller, Upper};
use bastion_work::data::finder;
use common::engine_world::EngineWorld;
use common::write;
use prost::Message;
use sha2::{Digest, Sha256};
use tracing::field::{Field, Visit};
use tracing::span::{Attributes, Id, Record};
use tracing::{Event, Metadata, Subscriber};

/// The folder of a workspace of a plain folder, in a temp folder.
struct Folder {
    _dir: tempfile::TempDir,
    /// A folder beside the workspace, outside it.
    outside: PathBuf,
    ws: PathBuf,
    project: ProjectRow,
}

impl Folder {
    fn new() -> Folder {
        let dir = tempfile::tempdir().expect("temp dir");
        let top = std::fs::canonicalize(dir.path()).expect("resolve");
        let ws = top.join("ws");
        let outside = top.join("outside");
        std::fs::create_dir_all(&ws).expect("the workspace");
        std::fs::create_dir_all(&outside).expect("a folder outside");
        Folder {
            project: ProjectRow {
                project_id: "22222222-2222-4222-8222-222222222222".into(),
                name: "app".into(),
                organization_id: "00000000-0000-4000-8000-000000000001".into(),
                kind: pb::ProjectKind::Folder,
                origin_url: String::new(),
                main_path: ws.to_string_lossy().into_owned(),
                settings: pb::ProjectSettings {
                    rebuildable: vec!["dist".into()],
                    ..Default::default()
                },
                branch_prefix: String::new(),
                created_ms: 1,
                chief: false,
            },
            _dir: dir,
            outside,
            ws,
        }
    }

    fn write(&self, path: &str, text: &str) {
        write(&self.ws.join(path), text);
    }

    /// A real SQLite file with one table.
    fn sqlite(&self, path: &str) {
        let place = self.ws.join(path);
        std::fs::create_dir_all(place.parent().expect("a parent")).expect("folders");
        let db = rusqlite::Connection::open(&place).expect("a SQLite file");
        db.execute_batch("CREATE TABLE t (id INTEGER PRIMARY KEY, name TEXT); INSERT INTO t (name) VALUES ('x');")
            .expect("a table");
    }

    fn find(&self) -> pb::DataConnectionList {
        finder::find(&self.ws, &self.project).answer()
    }
}

fn addresses(list: &pb::DataConnectionList) -> Vec<&str> {
    list.connections.iter().map(|c| c.address.as_str()).collect()
}

/// Each source as `path:key`.
fn sources(connection: &pb::DataConnection) -> Vec<String> {
    connection.sources.iter().map(|s| format!("{}:{}", s.path, s.key)).collect()
}

fn tags(list: &pb::DataConnectionList) -> Vec<(&str, DataTag)> {
    list.connections
        .iter()
        .map(|c| (c.name.as_str(), DataTag::try_from(c.tag).expect("a tag")))
        .collect()
}

fn id_of(parts: &[&str]) -> String {
    Sha256::digest(parts.join("\0").as_bytes())
        .iter()
        .take(8)
        .map(|b| format!("{b:02x}"))
        .collect()
}

// ------------------------------------------------------- 2.1 which files

#[test]
fn e1301_env_files_are_read_and_the_others_are_not() {
    let f = Folder::new();
    f.write(".env", "A_URL=postgres://a@h1.example.com/d\n");
    f.write(".env.local", "B_URL=postgres://b@h2.example.com/d\n");
    f.write("apps/web/.env.development", "C_URL=postgres://c@h3.example.com/d\n");
    for (index, name) in [
        ".env.example",
        ".env.sample",
        ".env.template",
        ".env.dist",
        ".env.production.example",
        ".envrc",
        "app.env",
        "env",
        "node_modules/pkg/.env",
        "apps/web/node_modules/x/.env.local",
        "dist/.env",
        ".git/.env",
    ]
    .iter()
    .enumerate()
    {
        f.write(name, &format!("URL=postgres://x{index}@skip.example.com/d\n"));
    }
    // Links are not followed: a folder and a file outside the workspace.
    write(&f.outside.join(".env"), "URL=postgres://out@outside.example.com/d\n");
    std::os::unix::fs::symlink(&f.outside, f.ws.join("linked")).expect("a link to a folder");
    std::os::unix::fs::symlink(f.outside.join(".env"), f.ws.join(".env.link")).expect("a link to a file");

    let found = f.find();
    assert_eq!(
        addresses(&found),
        [
            "postgres://a@h1.example.com:5432/d",
            "postgres://b@h2.example.com:5432/d",
            "postgres://c@h3.example.com:5432/d",
        ]
    );
    assert_eq!(sources(&found.connections[0]), [".env:A_URL"]);
    assert_eq!(sources(&found.connections[2]), ["apps/web/.env.development:C_URL"]);
    assert!(!found.cut);
}

#[test]
fn e1301_sqlite_files_are_kept_by_their_first_bytes() {
    let f = Folder::new();
    f.sqlite("data/app.db");
    f.sqlite("cache/store.sqlite3");
    f.sqlite("Upper.DB3");
    f.sqlite("x.sqlite");
    f.write("notes.db", "not a database at all, only text\n");
    f.write("empty.db", "");
    f.write("short.sqlite", "SQLite format 3");
    f.sqlite("node_modules/pkg/cache.db");
    std::fs::copy(f.ws.join("data/app.db"), f.ws.join("data/app.db-wal")).expect("a copy");
    std::os::unix::fs::symlink(f.ws.join("data/app.db"), f.ws.join("link.db")).expect("a link");

    let found = f.find();
    let paths = ["Upper.DB3", "cache/store.sqlite3", "data/app.db", "x.sqlite"];
    assert_eq!(addresses(&found), paths);
    for (connection, path) in found.connections.iter().zip(paths) {
        assert_eq!(connection.kind, DataKind::Sqlite as i32);
        assert_eq!(connection.name, path.rsplit('/').next().expect("a name"));
        assert_eq!(connection.tag, DataTag::Local as i32);
        assert_eq!(sources(connection), [format!("{path}:")]);
        assert_eq!(connection.connection_id, id_of(&["sqlite", path]));
    }
}

#[test]
fn e1301_a_hostile_dot_env_beside_its_env_files_costs_one_quick_read() {
    // A `.env` of the read limit whose one value is `${` again and again,
    // beside the most env files that the finder reads: each `${` once cost a
    // search to the end of the value, and `.env` was read again for each
    // `.env.*` (minutes; now one pass).
    let f = Folder::new();
    f.write(".env", &format!("A={}\n", "${".repeat((FILE_READ_MAX_BYTES as usize - 3) / 2)));
    for index in 1..DATA_ENV_FILES_MAX {
        f.write(
            &format!(".env.{index:02}"),
            &format!("URL=postgres://u{index:02}@h.example.com/d\n"),
        );
    }
    let started = std::time::Instant::now();
    let found = f.find();
    let took = started.elapsed();
    // 0.13 s alone; a quadratic finder took minutes. Room for a loaded gate.
    assert!(took < std::time::Duration::from_secs(20), "{took:?}");
    assert_eq!(found.connections.len(), DATA_ENV_FILES_MAX - 1);
}

// ------------------------------------------------- 2.3 Postgres connections

#[test]
fn e1301_a_url_under_any_key_and_a_driver_in_its_scheme() {
    let f = Folder::new();
    f.write(
        ".env",
        "beta2_URL=postgres://beta:made-up-1@beta.example.com:5433/beta\n\
         OLD_POSTGRES_URL=postgresql+asyncpg://old@old.example.com/legacy\n\
         SOMETHING=POSTGRESQL://upper@upper.example.com/u\n\
         NOT_A_DB=https://example.com/postgres://x@y/z\n\
         MYSQL=mysql://m@mysql.example.com/d\n\
         SPACED= postgres://spaced@spaced.example.com/d \n",
    );
    let found = f.find();
    assert_eq!(
        addresses(&found),
        [
            "postgres://beta:••••@beta.example.com:5433/beta",
            "postgres://old@old.example.com:5432/legacy",
            "postgres://upper@upper.example.com:5432/u",
            "postgres://spaced@spaced.example.com:5432/d",
        ]
    );
    let names: Vec<&str> = found.connections.iter().map(|c| c.name.as_str()).collect();
    assert_eq!(names, ["beta", "legacy", "u", "d"]);
    assert!(found.connections.iter().all(|c| c.kind == DataKind::Postgres as i32));
}

#[test]
fn e1301_the_libpq_set_of_a_file_is_one_connection() {
    let f = Folder::new();
    f.write(
        ".env.local",
        "PGHOST=db.internal.example.com\nPGPORT=6000\nPGUSER=svc\nPGPASSWORD=made-up-2\nPGDATABASE=orders\nPGSSLMODE=require\n",
    );
    f.write("socket/.env", "PGUSER=me\nPGHOST=/var/run/postgresql\n");
    let found = f.find();
    assert_eq!(
        addresses(&found),
        [
            "postgres://svc:••••@db.internal.example.com:6000/orders",
            "postgres://me@[/var/run/postgresql]:5432/me",
        ]
    );
    assert_eq!(sources(&found.connections[0]), [".env.local:PGHOST"]);
    assert_eq!(tags(&found), [("orders", DataTag::Remote), ("me", DataTag::Local)]);
}

#[test]
fn e1301_a_local_supabase_from_its_config_with_and_without_a_port() {
    let f = Folder::new();
    f.write(
        "supabase/config.toml",
        "project_id = \"shop\"\n\n[api]\nport = 54321\n\n[db]\nport = 54329\nmajor_version = 15\n\n[db.pooler]\nport = 54339\n",
    );
    f.write(
        "services/api/supabase/config.toml",
        "[api]\nport = 54321\n\n[db]\nmajor_version = 15\n",
    );
    f.write(".env", "DATABASE_URL=postgresql://postgres:postgres@127.0.0.1:54322/postgres\n");
    let found = f.find();
    assert_eq!(
        addresses(&found),
        [
            "postgres://postgres:••••@127.0.0.1:54322/postgres",
            "postgres://postgres:••••@127.0.0.1:54329/postgres",
        ]
    );
    assert_eq!(
        sources(&found.connections[0]),
        [".env:DATABASE_URL", "services/api/supabase/config.toml:"]
    );
    assert_eq!(sources(&found.connections[1]), ["supabase/config.toml:"]);
    assert!(found.connections.iter().all(|c| c.tag == DataTag::Local as i32));
}

/// The lines that `bastion_work` logs while `run` runs on this thread.
///
/// `tracing` keeps whether a log line is wanted once for each process, and
/// a thread of another test that reaches the same line at the same moment
/// can keep "never" for it. So only the one test that reads the log here
/// reaches the lines it checks: an address that does not read, a file above
/// the read limit.
fn logs_of(run: impl FnOnce()) -> String {
    #[derive(Clone, Default)]
    struct Lines(Arc<Mutex<String>>);
    struct Text<'a>(&'a mut String);
    impl Visit for Text<'_> {
        fn record_str(&mut self, field: &Field, value: &str) {
            let _ = write!(self.0, " {}={value}", field.name());
        }
        fn record_debug(&mut self, field: &Field, value: &dyn std::fmt::Debug) {
            let _ = write!(self.0, " {}={value:?}", field.name());
        }
    }
    impl Subscriber for Lines {
        fn enabled(&self, _metadata: &Metadata<'_>) -> bool {
            true
        }
        fn new_span(&self, span: &Attributes<'_>) -> Id {
            span.record(&mut Text(&mut self.0.lock().expect("lock")));
            Id::from_u64(1)
        }
        fn record(&self, _span: &Id, values: &Record<'_>) {
            values.record(&mut Text(&mut self.0.lock().expect("lock")));
        }
        fn record_follows_from(&self, _span: &Id, _follows: &Id) {}
        fn event(&self, event: &Event<'_>) {
            let mut lines = self.0.lock().expect("lock");
            lines.push('\n');
            event.record(&mut Text(&mut lines));
        }
        fn enter(&self, _span: &Id) {}
        fn exit(&self, _span: &Id) {}
    }
    let lines = Lines::default();
    tracing::subscriber::with_default(lines.clone(), run);
    lines.0.lock().expect("lock").clone()
}

#[test]
fn e1301_what_does_not_read_is_skipped_and_no_value_is_in_the_log() {
    let f = Folder::new();
    f.write(
        ".env",
        "BAD_PORT_URL=postgres://user:made-up-hunter2@host.example.com:notaport/db\n\
         NO_USER_URL=postgres://:made-up-nouser@host.example.com/db\n\
         GOOD_URL=postgres://ok:made-up-good@ok.example.com/d\n\
         API_KEY=made-up-sk-live-123\n\
         BAD_SLASH_URL=postgres://u:made-up/sl@sh@h:notaport/db\n",
    );
    // The libpq set with no user.
    f.write("nouser/.env", "PGHOST=nouser.example.com\nPGPASSWORD=made-up-libpq\nPGDATABASE=d\n");
    // An env file above the read limit.
    let mut big = String::from("BIG_URL=postgres://big:made-up-in-a-big-file@big.example.com/d\n");
    while big.len() as u64 <= FILE_READ_MAX_BYTES {
        big.push_str("# a line to fill the file past the limit of one read\n");
    }
    f.write(".env.huge", &big);
    let mut found = None;
    let logs = logs_of(|| found = Some(f.find()));
    let found = found.expect("the finder ran");
    assert_eq!(addresses(&found), ["postgres://ok:••••@ok.example.com:5432/d"]);
    // The log names the file and the key, and why.
    for line in [
        "path=.env key=BAD_PORT_URL error=the port is not a number",
        "path=.env key=NO_USER_URL error=the address has no user",
        "path=.env key=BAD_SLASH_URL error=the port is not a number",
        "path=nouser/.env key=PGHOST error=the address has no user",
        "path=.env.huge",
    ] {
        assert!(logs.contains(line), "{line} is not in the log: {logs}");
    }
    for value in [
        "made-up-hunter2",
        "notaport",
        "made-up-nouser",
        "made-up-good",
        "made-up-sk-live-123",
        "made-up-libpq",
        "made-up-in-a-big-file",
        "made-up/",
        "sl@sh",
    ] {
        assert!(!logs.contains(value), "{value} is in the log: {logs}");
    }
}

// ---------------------------------------------------------------- 2.4 merging

#[test]
fn e1301_the_keys_that_vercel_writes_for_one_database_are_one_connection() {
    let f = Folder::new();
    let pooled = "postgres://default:made-up-vercel@ep-quiet-sky-a1b2c3-pooler.us-east-1.aws.neon.tech:5432/verceldb";
    let direct = "postgres://default:made-up-vercel@ep-quiet-sky-a1b2c3.us-east-1.aws.neon.tech:5432/verceldb";
    f.write(
        ".env.local",
        &format!(
            "# Created by Vercel CLI\n\
             POSTGRES_DATABASE=\"verceldb\"\n\
             POSTGRES_HOST=\"ep-quiet-sky-a1b2c3-pooler.us-east-1.aws.neon.tech\"\n\
             POSTGRES_PASSWORD=\"made-up-vercel\"\n\
             POSTGRES_PRISMA_URL=\"{pooled}?pgbouncer=true&connect_timeout=15&sslmode=require\"\n\
             POSTGRES_URL=\"{pooled}?sslmode=require\"\n\
             POSTGRES_URL_NON_POOLING=\"{direct}?sslmode=require\"\n\
             POSTGRES_URL_NO_SSL=\"{pooled}\"\n\
             POSTGRES_USER=\"default\"\n"
        ),
    );
    f.write(".env.development.local", &format!("DATABASE_URL=\"{pooled}?sslmode=require\"\n"));
    let found = f.find();
    assert_eq!(
        addresses(&found),
        ["postgres://default:••••@ep-quiet-sky-a1b2c3.us-east-1.aws.neon.tech:5432/verceldb"]
    );
    assert_eq!(
        sources(&found.connections[0]),
        [
            ".env.development.local:DATABASE_URL",
            ".env.local:POSTGRES_PRISMA_URL",
            ".env.local:POSTGRES_URL",
            ".env.local:POSTGRES_URL_NON_POOLING",
            ".env.local:POSTGRES_URL_NO_SSL",
        ]
    );
    assert_eq!(found.connections[0].tag, DataTag::Remote as i32);
    assert_eq!(
        found.connections[0].connection_id,
        id_of(&[
            "postgres",
            "ep-quiet-sky-a1b2c3.us-east-1.aws.neon.tech",
            "5432",
            "verceldb",
            "default"
        ])
    );
}

#[test]
fn e1301_a_neon_pooler_alone_stays_and_the_same_host_in_another_case_is_one() {
    let f = Folder::new();
    f.write(
        ".env",
        "POOLED=postgres://u:made-up-3@ep-lone-9-pooler.eu-central-1.aws.neon.tech/neondb\n\
         UPPER=postgres://app@DB.Example.COM/shop\n\
         LOWER=postgres://app:made-up-4@db.example.com:5432/shop\n\
         OTHER_USER=postgres://reader@db.example.com/shop\n",
    );
    let found = f.find();
    assert_eq!(
        addresses(&found),
        [
            "postgres://u:••••@ep-lone-9-pooler.eu-central-1.aws.neon.tech:5432/neondb",
            "postgres://app@DB.Example.COM:5432/shop",
            "postgres://reader@db.example.com:5432/shop",
        ]
    );
    assert_eq!(sources(&found.connections[1]), [".env:UPPER", ".env:LOWER"]);
}

#[test]
fn e1301_a_supabase_pooler_and_its_direct_address_are_one_and_the_direct_is_kept() {
    let f = Folder::new();
    f.write(
        ".env",
        "DATABASE_URL=postgresql://postgres.abcdefghijklmnopqrst:made-up-supa@aws-0-eu-central-1.pooler.supabase.com:6543/postgres?pgbouncer=true\n\
         DIRECT_URL=postgresql://postgres:made-up-supa@db.abcdefghijklmnopqrst.supabase.co:5432/postgres\n\
         SESSION_URL=postgresql://postgres.abcdefghijklmnopqrst:made-up-supa@aws-0-eu-central-1.pooler.supabase.com:5432/postgres\n\
         OTHER_URL=postgresql://postgres.zyxwvutsrqponmlkjihg:made-up-other@aws-0-eu-central-1.pooler.supabase.com:6543/postgres\n",
    );
    let found = f.find();
    assert_eq!(
        addresses(&found),
        [
            "postgres://postgres:••••@db.abcdefghijklmnopqrst.supabase.co:5432/postgres",
            "postgres://postgres.zyxwvutsrqponmlkjihg:••••@aws-0-eu-central-1.pooler.supabase.com:6543/postgres",
        ]
    );
    assert_eq!(
        sources(&found.connections[0]),
        [".env:DATABASE_URL", ".env:DIRECT_URL", ".env:SESSION_URL"]
    );
}

// ------------------------------------------------- 2.6 tags, 2.7 what leaves

#[test]
fn e1301_the_tags_production_local_and_remote() {
    let f = Folder::new();
    f.write(".env.production", "DATABASE_URL=postgres://u@localhost/prodfile\n");
    f.write(
        ".env",
        "PROD_DATABASE_URL=postgres://u@db.cloud.example.com/prodkey\n\
         LOCALHOST=postgres://u@LocalHost:5432/localname\n\
         LOOPBACK=postgres://u@127.0.0.1/loopback\n\
         SIX=postgres://u@[::1]/six\n\
         SOCKET=postgres://u@/socket?host=/tmp\n\
         CLOUD=postgres://u@ep-x.us-east-2.aws.neon.tech/cloud\n",
    );
    f.sqlite("data/app.db");
    f.sqlite("backups/prod.sqlite");
    let found = f.find();
    assert_eq!(
        tags(&found),
        [
            ("prodkey", DataTag::Production),
            ("localname", DataTag::Local),
            ("loopback", DataTag::Local),
            ("six", DataTag::Local),
            ("socket", DataTag::Local),
            ("cloud", DataTag::Remote),
            ("prodfile", DataTag::Production),
            ("prod.sqlite", DataTag::Production),
            ("app.db", DataTag::Local),
        ]
    );
}

#[test]
fn e1301_postgres_comes_in_walk_order_then_sqlite_in_path_order() {
    let f = Folder::new();
    f.sqlite("a.db");
    f.write("b/.env", "SECOND=postgres://u@second.example.com/d\n");
    f.write("a/.env", "FIRST=postgres://u@first.example.com/d\n");
    f.write("c/.env", "THIRD=postgres://u@first.example.com/d\n");
    f.sqlite("0.sqlite");
    let found = f.find();
    assert_eq!(
        addresses(&found),
        [
            "postgres://u@first.example.com:5432/d",
            "postgres://u@second.example.com:5432/d",
            "0.sqlite",
            "a.db",
        ]
    );
    assert_eq!(sources(&found.connections[0]), ["a/.env:FIRST", "c/.env:THIRD"]);
}

/// The text of every field of the answer that a client sees, and its
/// encoded bytes.
fn leaves(list: &pb::DataConnectionList) -> (Vec<String>, Vec<u8>) {
    let mut texts = Vec::new();
    for connection in &list.connections {
        texts.extend([
            connection.connection_id.clone(),
            connection.name.clone(),
            connection.address.clone(),
        ]);
        for source in &connection.sources {
            texts.extend([source.path.clone(), source.key.clone()]);
        }
    }
    (texts, list.encode_to_vec())
}

#[test]
fn e1301_a_password_with_a_raw_slash_at_question_mark_or_hash_is_read_whole_and_never_leaves() {
    // CONTRACTS-13.md 3.4: with a password (a `:` before the first `@`),
    // the user part runs to the last `@` of the URL; the password is after
    // its first `:`. Each URL alone in its workspace: all name the same
    // database.
    for (url, parts) in [
        ("postgres://u:pa/ss@h:5432/db", &["pa/ss", "pa/", "/ss"][..]),
        ("postgres://u:p@ss@h/db", &["p@ss", "p@", "@ss"][..]),
        ("postgres://u:p%40ss@h/db", &["p@ss", "p%40ss", "%40", "40ss", "@ss"][..]),
        (
            "postgres://u:a/b@c@h:5432/db?sslmode=require#frag",
            &["a/b@c", "a/b", "b@c", "frag", "sslmode"][..],
        ),
        ("postgres://u:p@ss?x@h/db", &["p@ss?x", "p@ss", "ss?x", "?x"][..]),
        ("postgres://u:p#w@h/db", &["p#w", "p#", "#w"][..]),
    ] {
        let f = Folder::new();
        f.write(".env", &format!("DATABASE_URL={url}\n"));
        let found = f.find();
        // Host h, port 5432, database db, user u.
        assert_eq!(addresses(&found), ["postgres://u:••••@h:5432/db"], "{url}");
        assert_eq!(found.connections[0].name, "db", "{url}");
        assert_eq!(
            found.connections[0].connection_id,
            id_of(&["postgres", "h", "5432", "db", "u"]),
            "{url}"
        );
        assert_eq!(sources(&found.connections[0]), [".env:DATABASE_URL"], "{url}");
        let (texts, bytes) = leaves(&found);
        for part in parts {
            assert!(!texts.iter().any(|text| text.contains(part)), "{part} of {url} leaves: {texts:?}");
            assert!(
                !bytes.windows(part.len()).any(|window| window == part.as_bytes()),
                "{part} of {url} is in the bytes"
            );
        }
    }
}

#[test]
fn e1301_what_leaves_holds_no_password_and_the_same_database_keeps_its_id() {
    let f = Folder::new();
    let secrets = ["made-up-pass-one", "made-up-pass-two", "made-up-token", "made-up-libpq"];
    f.write(
        ".env",
        "WITH=postgres://app:made-up-pass-one@db.example.com:6543/shop?sslmode=require&options=endpoint%3Dx\n\
         WITHOUT=postgres://reader@db.example.com/shop?application_name=x\n\
         SOCKET=postgresql://me:made-up-pass-two@/mine?host=/var/run/postgresql\n\
         TOKEN=made-up-token\n",
    );
    f.write("libpq/.env", "PGHOST=pg.example.com\nPGUSER=lib\nPGPASSWORD=made-up-libpq\n");
    let found = f.find();
    assert_eq!(
        addresses(&found),
        [
            "postgres://app:••••@db.example.com:6543/shop",
            "postgres://reader@db.example.com:5432/shop",
            "postgres://me:••••@[/var/run/postgresql]:5432/mine",
            "postgres://lib:••••@pg.example.com:5432/lib",
        ]
    );
    let printed = format!("{found:?}");
    let bytes = found.encode_to_vec();
    for secret in secrets {
        assert!(!printed.contains(secret), "{secret} in {printed}");
        assert!(
            !bytes.windows(secret.len()).any(|window| window == secret.as_bytes()),
            "{secret} in the bytes"
        );
    }
    assert!(
        !printed.contains("sslmode") && !printed.contains("application_name"),
        "no query string: {printed}"
    );
    // The same database gets the same ID in two runs, also with another
    // password, and the ID is the one of 2.7.
    assert_eq!(
        found.connections[0].connection_id,
        id_of(&["postgres", "db.example.com", "6543", "shop", "app"])
    );
    f.write(".env", "WITH=postgres://app:made-up-changed@DB.example.com:6543/shop\n");
    let again = f.find();
    assert_eq!(again.connections[0].connection_id, found.connections[0].connection_id);
    assert_eq!(f.find(), again);
}

// ------------------------------------------------------------- the commands

/// A plain folder `home/Code/<name>` opened in the engine: its one workspace.
async fn plain_workspace(w: &EngineWorld, name: &str, files: &[(&str, &str)]) -> (String, PathBuf) {
    let folder = w.top.join("home/Code").join(name);
    std::fs::create_dir_all(&folder).expect("the folder");
    for (path, text) in files {
        write(&folder.join(path), text);
    }
    let project = w.open(&folder).await;
    (w.only_workspace(&project.project_id).workspace_id, folder)
}

fn list_body(workspace_id: &str) -> Body {
    Body::ListDataConnections(pb::ListDataConnections {
        workspace_id: workspace_id.into(),
    })
}

/// The six commands that name a workspace and a connection, with good
/// arguments.
fn connection_bodies(workspace_id: &str, connection_id: &str) -> Vec<Body> {
    let (workspace_id, connection_id) = (workspace_id.to_string(), connection_id.to_string());
    vec![
        Body::ReadDataSchema(pb::ReadDataSchema {
            workspace_id: workspace_id.clone(),
            connection_id: connection_id.clone(),
            refresh: false,
        }),
        Body::ReadDataStructure(pb::ReadDataStructure {
            workspace_id: workspace_id.clone(),
            connection_id: connection_id.clone(),
            namespace: "public".into(),
            name: "users".into(),
        }),
        Body::ReadDataRows(pb::ReadDataRows {
            workspace_id: workspace_id.clone(),
            connection_id: connection_id.clone(),
            run_id: new_id(),
            namespace: "public".into(),
            name: "users".into(),
            filters: vec![pb::DataFilter {
                column: "name".into(),
                op: pb::DataFilterOp::Contains as i32,
                value: "a".into(),
            }],
            ..Default::default()
        }),
        Body::RunDataQuery(pb::RunDataQuery {
            workspace_id: workspace_id.clone(),
            connection_id: connection_id.clone(),
            run_id: new_id(),
            sql: "select 1".into(),
        }),
        Body::ReadDataCell(pb::ReadDataCell {
            workspace_id: workspace_id.clone(),
            connection_id: connection_id.clone(),
            run_id: new_id(),
            namespace: "public".into(),
            name: "users".into(),
            column: "bio".into(),
            key: vec!["1".into()],
        }),
    ]
}

fn stop_body(run_id: &str) -> Body {
    Body::StopDataRun(pb::StopDataRun { run_id: run_id.into() })
}

/// All seven commands.
fn every_body(workspace_id: &str) -> Vec<Body> {
    let mut bodies = vec![list_body(workspace_id)];
    bodies.extend(connection_bodies(workspace_id, "0123456789abcdef"));
    bodies.push(stop_body(&new_id()));
    bodies
}

fn connections_of(outcome: Result<Outcome, pb::Error>) -> pb::DataConnectionList {
    match outcome {
        Ok(Outcome::DataConnections(list)) => list,
        other => panic!("not data_connections: {other:?}"),
    }
}

fn refused(outcome: Result<Outcome, pb::Error>, what: &str) -> pb::Error {
    match outcome {
        Err(error) => error,
        Ok(other) => panic!("{what}: not refused: {other:?}"),
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn e1301_the_engine_lists_the_connections_of_a_workspace_and_keeps_no_result() {
    let w = EngineWorld::new("exit 1").await;
    let (id, folder) = plain_workspace(
        &w,
        "shop",
        &[(".env", "DATABASE_URL=postgres://app:made-up-5@db.example.com/shop\n")],
    )
    .await;
    let list = connections_of(w.run(list_body(&id)).await);
    assert_eq!(addresses(&list), ["postgres://app:••••@db.example.com:5432/shop"]);
    // Not stored: the same command ID again sees the files of now.
    let command_id = new_id();
    assert_eq!(connections_of(w.run_with(&command_id, list_body(&id)).await).connections.len(), 1);
    std::fs::write(folder.join(".env.local"), "OTHER=postgres://u@other.example.com/d\n").expect("write");
    let again = connections_of(w.run_with(&command_id, list_body(&id)).await);
    assert_eq!(again.connections.len(), 2);
    assert!(!format!("{again:?}").contains("made-up-5"));
    // Beside the later commands of its connection, all seven.
    for body in every_body(&id) {
        let what = format!("{body:?}");
        let command = pb::Command {
            command_id: new_id(),
            body: Some(body),
        };
        assert!(Upper::beside(&w.engine, &command), "{what}");
    }
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1301_the_folder_of_a_git_workspace_is_its_worktree() {
    let w = EngineWorld::new("exit 1").await;
    let project = w.project("alpha", "").await;
    let workspace = w.workspace(&project.project_id).await;
    let id = &workspace.workspace_id;
    // The copy list made `.env` (`SECRET=1`): no connection.
    assert_eq!(connections_of(w.run(list_body(id)).await), pb::DataConnectionList::default());
    write(&w.folder(id).join(".env.local"), "DB=postgres://wt@worktree.example.com/d\n");
    write(&w.main("alpha").join(".env.local"), "DB=postgres://main@main.example.com/d\n");
    let list = connections_of(w.run(list_body(id)).await);
    assert_eq!(addresses(&list), ["postgres://wt@worktree.example.com:5432/d"]);
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1301_the_cli_is_refused_with_use_the_app() {
    let w = EngineWorld::new("exit 1").await;
    let (id, _) = plain_workspace(&w, "shop", &[(".env", "DATABASE_URL=postgres://app@db.example.com/shop\n")]).await;
    let cli = Caller {
        device_id: CLI_DEVICE_ID.to_string(),
        local: true,
        connection: 1,
        peer_pid: None,
    };
    for body in every_body(&id) {
        let what = format!("{body:?}");
        let command = pb::Command {
            command_id: new_id(),
            body: Some(body),
        };
        match w.engine.execute_from(command, &cli).await.result {
            Some(Outcome::Error(error)) => assert_eq!(
                (error.code, error.message.as_str()),
                (ErrorCode::FailedPrecondition as i32, "Use the app."),
                "{what}"
            ),
            other => panic!("{what}: {other:?}"),
        }
    }
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1301_a_workspace_that_is_not_ready_is_refused_and_a_stop_needs_none() {
    let w = EngineWorld::new("exit 1").await;
    let (id, _) = plain_workspace(&w, "shop", &[(".env", "DATABASE_URL=postgres://app@db.example.com/shop\n")]).await;
    for state in [WorkspaceState::Archiving, WorkspaceState::Archived, WorkspaceState::Failed] {
        w.set_state(&id, state);
        let mut bodies = vec![list_body(&id)];
        bodies.extend(connection_bodies(&id, "0123456789abcdef"));
        for body in bodies {
            let what = format!("{state:?} {body:?}");
            let error = refused(w.run(body).await, &what);
            assert_eq!(error.code, ErrorCode::FailedPrecondition as i32, "{what}");
        }
        // `stop_data_run` names no workspace: done.
        assert!(matches!(w.run(stop_body(&new_id())).await, Ok(Outcome::Done(_))));
    }
    let error = refused(w.run(list_body(&new_id())).await, "no such workspace");
    assert_eq!(error.code, ErrorCode::NotFound as i32);
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1301_an_unknown_connection_is_not_found_with_the_text_of_the_contract() {
    let w = EngineWorld::new("exit 1").await;
    let (id, _) = plain_workspace(
        &w,
        "shop",
        &[(
            ".env",
            "DATABASE_URL=postgres://app:made-up-6@db.example.com/shop\nKEY=made-up-key\n",
        )],
    )
    .await;
    // Before any list, and after one: the finder runs, and does not know it.
    for listed in [false, true] {
        if listed {
            connections_of(w.run(list_body(&id)).await);
        }
        for body in connection_bodies(&id, "0123456789abcdef") {
            let what = format!("{body:?}");
            let error = refused(w.run(body).await, &what);
            assert_eq!(
                (error.code, error.message.as_str()),
                (
                    ErrorCode::NotFound as i32,
                    "The connection is not in this workspace any more. Refresh the list."
                ),
                "{what}"
            );
            assert!(!error.message.contains("made-up"), "{what}");
        }
    }
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1301_bad_arguments_are_refused_before_any_driver() {
    let w = EngineWorld::new("exit 1").await;
    let (id, _) = plain_workspace(&w, "shop", &[]).await;
    let connection_id = "0123456789abcdef".to_string();
    let rows = |change: &dyn Fn(&mut pb::ReadDataRows)| {
        let mut read = pb::ReadDataRows {
            workspace_id: id.clone(),
            connection_id: connection_id.clone(),
            run_id: new_id(),
            namespace: "public".into(),
            name: "users".into(),
            ..Default::default()
        };
        change(&mut read);
        Body::ReadDataRows(read)
    };
    let filter = |op: pb::DataFilterOp, value: &str| pb::DataFilter {
        column: "name".into(),
        op: op as i32,
        value: value.into(),
    };
    let query = |run_id: &str, sql: &str| {
        Body::RunDataQuery(pb::RunDataQuery {
            workspace_id: id.clone(),
            connection_id: connection_id.clone(),
            run_id: run_id.into(),
            sql: sql.into(),
        })
    };
    let bodies = vec![
        rows(&|r| r.run_id = "not-a-uuid".into()),
        rows(&|r| r.run_id = new_id().to_uppercase()),
        rows(&|r| r.run_id = String::new()),
        rows(&|r| r.filters = vec![filter(pb::DataFilterOp::Equal, "a\0b")]),
        rows(&|r| r.filters = vec![filter(pb::DataFilterOp::Equal, "x"); DATA_FILTERS_MAX + 1]),
        rows(&|r| r.filters = vec![filter(pb::DataFilterOp::Unspecified, "x")]),
        rows(&|r| r.filters = vec![filter(pb::DataFilterOp::Contains, &"v".repeat(DATA_FILTER_VALUE_MAX_BYTES + 1))]),
        query("not-a-uuid", "select 1"),
        query(&new_id(), ""),
        query(&new_id(), "  \n\t "),
        query(&new_id(), "select '\0'"),
        query(&new_id(), &"x".repeat(DATA_SQL_MAX_BYTES + 1)),
        Body::ReadDataCell(pb::ReadDataCell {
            workspace_id: id.clone(),
            connection_id: connection_id.clone(),
            run_id: "0B6C3A52-9D4E-4F1A-8C2B-7E5D6F8A9B01".into(),
            ..Default::default()
        }),
        stop_body("not-a-uuid"),
    ];
    for body in bodies {
        let what: String = format!("{body:?}").chars().take(200).collect();
        let error = refused(w.run(body).await, &what);
        assert_eq!(error.code, ErrorCode::InvalidArgument as i32, "{what}: {}", error.message);
        assert!(!error.message.contains("a\0b"), "{what}");
    }
    w.registry.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn e1301_stop_data_run_of_an_unknown_run_answers_done() {
    let w = EngineWorld::new("exit 1").await;
    for _ in 0..2 {
        assert!(matches!(w.run(stop_body(&new_id())).await, Ok(Outcome::Done(_))));
    }
    w.registry.shutdown().await;
}

#[test]
fn e1301_protocol_1_refuses_every_data_command() {
    for body in every_body(&new_id()) {
        let what = format!("{body:?}");
        let command = pb::Command {
            command_id: new_id(),
            body: Some(body),
        };
        let error = bastion_net::version::check_command(1, &command).expect_err("refused on version 1");
        assert_eq!(
            (error.code, error.message.as_str()),
            (ErrorCode::InvalidArgument, "This command needs protocol 2."),
            "{what}"
        );
        assert!(bastion_net::version::check_command(2, &command).is_ok(), "{what}");
    }
}
